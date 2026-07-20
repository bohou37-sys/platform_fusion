function [trackBank, nextTrackId, assignedTrackId, auxiliaryCostSupportCount] = ...
    update_fusion_track_bank(trackBank, nextTrackId, localState, ...
    localCovariance, localSensorId, localTrackId, localType, localSide, ...
    localRcs, localTargetIdentifier, localQuality, currentTime, ...
    sensorNumber, config, auxiliaryMeasurements, sensorConfig)
%UPDATE_FUSION_TRACK_BANK 真实融合中心式的全局航迹预测、关联、更新和起始。
%
% 融合中心开始时航迹库为空。已有全局航迹先与确认局部航迹关联；
% 未分配的确认局部航迹进行跨传感器聚类后，立即登记为系统航迹。
% 光电/ESM/IFF 等辅助上报只修正航迹-航迹关联代价，不更新状态。

trackNumber = numel(trackBank);
localNumber = size(localState, 2);
assignedTrackId = zeros(1, localNumber);
auxiliaryCostSupportCount = zeros(1, sensorNumber);
if nargin < 15 || isempty(auxiliaryMeasurements)
    auxiliaryMeasurements = repmat(native_measurement_template(), 0, 1);
end

%% 1. 预测已有全局航迹
for index = 1:trackNumber
    trackBank(index).updatedThisFrame = false;
    deltaTime = currentTime - trackBank(index).lastTime;
    if deltaTime > 1e-12
        F = [eye(3), deltaTime * eye(3); zeros(3), eye(3)];
        Q = diag([20^2, 20^2, 10^2, 3^2, 3^2, 2^2]) * deltaTime;
        trackBank(index).state = F * trackBank(index).state;
        trackBank(index).covariance = F * trackBank(index).covariance * ...
            F' + Q;
        trackBank(index).lastTime = currentTime;
    end
end

%% 2. 已有全局航迹与局部航迹关联
associationWeight = zeros(trackNumber, localNumber);
if trackNumber > 0 && localNumber > 0
    predictedState = reshape([trackBank.state], 6, trackNumber);
    predictedCovariance = zeros(6, 6, trackNumber);
    for index = 1:trackNumber
        predictedCovariance(:, :, index) = trackBank(index).covariance;
    end
    %这个代价函数只用位置和速度，不用类型、敌我、RCS。
    costMatrix = build_association_cost_simple(predictedState, ...
        predictedCovariance, localState, localCovariance, ...
        config.gateThreshold, config.motionWeight);
    [costMatrix, auxiliaryCostSupportCount] = apply_auxiliary_reports_to_cost( ...
        costMatrix, predictedState, predictedCovariance, localState, ...
        localCovariance, localTargetIdentifier, trackBank, ...
        auxiliaryMeasurements, sensorConfig, config, ...
        auxiliaryCostSupportCount);
    %位置马氏距离 + motionWeight × 速度马氏距离
    [associationWeight, hardTarget] = associate_mda_simple( ...
        predictedState, predictedCovariance, localState, ...
        localCovariance, costMatrix, localSensorId, sensorNumber, ...
        config.missPenalty);

    % 如果按传感器分别关联后，同一全局航迹收到相互冲突的多个标识号，————避免同一目标被不同传感器重复起始成多条系统航迹。
    % 只保留综合权重最高的标识组，其余报告重新进入二次关联。
    for index = 1:trackNumber
        identifierLocalIndex = find(associationWeight(index, :) > 0.01 & ...
            localTargetIdentifier > 0);
        identifierValue = unique(localTargetIdentifier(identifierLocalIndex));
        if numel(identifierValue) <= 1
            continue;
        end
        identifierScore = zeros(size(identifierValue));
        for q = 1:numel(identifierValue)
            sameIdentifierIndex = identifierLocalIndex( ...
                localTargetIdentifier(identifierLocalIndex) == ...
                identifierValue(q));
            identifierScore(q) = sum(associationWeight(index, ...
                sameIdentifierIndex) .* localQuality(sameIdentifierIndex));
        end
        [~, bestIdentifierPosition] = max(identifierScore);
        keepIdentifier = identifierValue(bestIdentifierPosition);
        rejectIndex = identifierLocalIndex( ...
            localTargetIdentifier(identifierLocalIndex) ~= keepIdentifier);
        associationWeight(index, rejectIndex) = 0;
        hardTarget(rejectIndex(hardTarget(rejectIndex) == index)) = 0;
    end

    provisionalIdentifier = [trackBank.targetIdentifier];
    % 先记录主关联已经接收的标识报告，避免后续二次关联把不同标识
    % 临时分配到同一条全局航迹。
    for localIndex = 1:localNumber
        reportedIdentifier = localTargetIdentifier(localIndex);
        if reportedIdentifier <= 0
            continue;
        end
        associatedTrack = find(associationWeight(:, localIndex) > 0.01);
        if isempty(associatedTrack)
            continue;
        end
        [~, bestPosition] = max(associationWeight(associatedTrack, localIndex));
        bestTrack = associatedTrack(bestPosition);
        if provisionalIdentifier(bestTrack) == 0 || ...
                provisionalIdentifier(bestTrack) == reportedIdentifier
            provisionalIdentifier(bestTrack) = reportedIdentifier;
        end
    end

    % 主关联未接受的新传感器局部航迹，先检查历史源航迹连续性，再使用
    % 仅运动学的宽门限进行二次相关。该步骤只用于避免同一目标被不同
    % 传感器重复起始，不使用truthId或目标真实编号。
    for localIndex = 1:localNumber
        if sum(associationWeight(:, localIndex)) > 0.01
            continue;
        end
        sensorId = localSensorId(localIndex);
        candidateTrack = 0;
        reportedIdentifier = localTargetIdentifier(localIndex);

        % 设备上报标识号优先用于保持系统航迹身份连续。这里使用的是
        % ADI/ADS-B报告字段，不是仿真评价truthId。
        if reportedIdentifier > 0
            for index = 1:trackNumber
                if provisionalIdentifier(index) == reportedIdentifier
                    candidateTrack = index;
                    break;
                end
            end
            if candidateTrack == 0
                bestIdentifierDistance = inf;
                for index = 1:trackNumber
                    if provisionalIdentifier(index) ~= 0
                        continue;
                    end
                    distance = norm(localState(1:3, localIndex) - ...
                        trackBank(index).state(1:3));
                    if distance < bestIdentifierDistance && ...
                            distance <= config.identifierAssociationMaximumDistance
                        bestIdentifierDistance = distance;
                        candidateTrack = index;
                    end
                end
            end
        end

        for index = 1:trackNumber
            if candidateTrack > 0
                break;
            end
            if trackBank(index).sourceTrackId(sensorId) == ...
                    localTrackId(localIndex)
                candidateTrack = index;
                break;
            end
        end

        if candidateTrack == 0
            bestDistance = inf;
            for index = 1:trackNumber
                sameSensorIndex = find(localSensorId == sensorId & ...
                    associationWeight(index, :) > 0.01, 1);
                if ~isempty(sameSensorIndex)
                    continue;
                end
                difference = localState(1:3, localIndex) - ...
                    trackBank(index).state(1:3);
                covariance = localCovariance(1:3, 1:3, localIndex) + ...
                    trackBank(index).covariance(1:3, 1:3) + eye(3) * 100^2;
                distance = difference' * (covariance \ difference);
                if distance < bestDistance && ...
                        distance <= config.secondaryGateThreshold
                    bestDistance = distance;
                    candidateTrack = index;
                end
            end
        end

        if candidateTrack > 0
            associationWeight(candidateTrack, localIndex) = 1;
            hardTarget(localIndex) = candidateTrack;
            if reportedIdentifier > 0
                provisionalIdentifier(candidateTrack) = reportedIdentifier;
            end
        end
    end

    for localIndex = 1:localNumber
        if hardTarget(localIndex) > 0
            assignedTrackId(localIndex) = ...
                trackBank(hardTarget(localIndex)).trackId;
        end
    end
end

%% 3. 更新已有全局航迹及其属性
for index = 1:trackNumber
    weight = associationWeight(index, :);
    associatedIndex = find(weight > 0.01);
    if isempty(associatedIndex)
        %如果没有关联：系统航迹本帧失更
        trackBank(index).missCount = trackBank(index).missCount + 1;
        continue;
    end
    %如果有关联，就融合--矩阵加权融合。协方差越小，信息量越大，权重越高
    [trackBank(index).state, trackBank(index).covariance] = ...
        fuse_tracks_simple(trackBank(index).state, ...
        trackBank(index).covariance, localState, localCovariance, ...
        weight);
    trackBank(index).hitCount = trackBank(index).hitCount + 1;
    trackBank(index).missCount = 0;
    trackBank(index).updatedThisFrame = true;
    % 系统航迹来源于确认局部航迹，不再设置系统层二次确认门限。
    trackBank(index).confirmed = true;

    [~, bestPosition] = max(weight(associatedIndex) .* ...
        localQuality(associatedIndex));
    bestLocalIndex = associatedIndex(bestPosition);
    for localIndex = associatedIndex
        sensorId = localSensorId(localIndex);
        trackBank(index).sourceTrackId(sensorId) = localTrackId(localIndex);
    end
    identifierIndex = associatedIndex(localTargetIdentifier(associatedIndex) > 0);
    if ~isempty(identifierIndex)
        [~, identifierPosition] = max(weight(identifierIndex) .* ...
            localQuality(identifierIndex));
        trackBank(index).targetIdentifier = ...
            localTargetIdentifier(identifierIndex(identifierPosition));
    end
    trackBank(index) = update_track_attributes(trackBank(index), ...
        bestLocalIndex, localType, localSide, localRcs, ...
        localTargetIdentifier, localQuality);
end

%% 4. 未关联确认局部航迹聚类并立即登记为系统航迹
%没有匹配到旧系统航迹，可能是新目标，也可能是重复起始。
if localNumber > 0
    unassignedIndex = find(sum(associationWeight, 1) <= 0.01);
else
    unassignedIndex = zeros(1, 0);
end

% 同一时刻批量到达时，优先处理带设备标识号的ADI/ADS-B航迹，其次
% 处理雷达，最后处理低维航迹。这样后续局部航迹可以关联到本帧刚建立
% 的系统航迹，而不会因处理顺序不同重复登记。
if ~isempty(unassignedIndex)
    initiationPriority = 2 * ones(numel(unassignedIndex), 1);
    initiationPriority(localTargetIdentifier(unassignedIndex) > 0) = 0;
    radarMask = localSensorId(unassignedIndex) == 1 & ...
        localTargetIdentifier(unassignedIndex) == 0;
    initiationPriority(radarMask) = 1;
    covarianceScore = zeros(numel(unassignedIndex), 1);
    for q = 1:numel(unassignedIndex)
        covarianceScore(q) = trace(localCovariance(1:3, 1:3, ...
            unassignedIndex(q)));
    end
    [~, initiationOrder] = sortrows([initiationPriority, covarianceScore], ...
        [1, 2]);
    unassignedIndex = unassignedIndex(initiationOrder);
end

while ~isempty(unassignedIndex)
    seedIndex = unassignedIndex(1);

    % 先尝试关联到同一帧前面刚登记的系统航迹。标识号一致时优先；
    % 无标识时使用运动学门控。每个系统航迹同一传感器只接收一条源航迹。
    sameFrameTrack = 0;
    seedSensorId = localSensorId(seedIndex);
    seedIdentifier = localTargetIdentifier(seedIndex);
    if seedIdentifier > 0
        sameFrameTrack = find([trackBank.targetIdentifier] == ...
            seedIdentifier, 1);
    end
    if isempty(sameFrameTrack) || sameFrameTrack == 0
        sameFrameTrack = 0;
        bestDistance = inf;
        for index = trackNumber + 1:numel(trackBank)
            existingSourceId = trackBank(index).sourceTrackId(seedSensorId);
            if existingSourceId ~= 0 && ...
                    existingSourceId ~= localTrackId(seedIndex)
                continue;
            end
            if seedIdentifier > 0 && trackBank(index).targetIdentifier > 0 && ...
                    trackBank(index).targetIdentifier ~= seedIdentifier
                continue;
            end
            difference = localState(1:3, seedIndex) - ...
                trackBank(index).state(1:3);
            covariance = localCovariance(1:3, 1:3, seedIndex) + ...
                trackBank(index).covariance(1:3, 1:3) + eye(3) * 100^2;
            distance = difference' * (covariance \ difference);
            if distance < bestDistance && ...
                    distance <= config.secondaryGateThreshold
                bestDistance = distance;
                sameFrameTrack = index;
            end
        end
    end

    if ~isempty(sameFrameTrack) && sameFrameTrack > 0
        [trackBank(sameFrameTrack).state, ...
         trackBank(sameFrameTrack).covariance] = fuse_tracks_simple( ...
            trackBank(sameFrameTrack).state, ...
            trackBank(sameFrameTrack).covariance, ...
            localState(:, seedIndex), localCovariance(:, :, seedIndex), ...
            1);
        trackBank(sameFrameTrack).sourceTrackId(seedSensorId) = ...
            localTrackId(seedIndex);
        trackBank(sameFrameTrack) = update_track_attributes( ...
            trackBank(sameFrameTrack), seedIndex, localType, localSide, ...
            localRcs, localTargetIdentifier, localQuality);
        assignedTrackId(seedIndex) = trackBank(sameFrameTrack).trackId;
        unassignedIndex(1) = [];
        continue;
    end

    clusterIndex = seedIndex;
    usedSensor = localSensorId(seedIndex);
    remainingIndex = unassignedIndex(2:end);

    for candidateIndex = remainingIndex
        if any(usedSensor == localSensorId(candidateIndex))
            continue;
        end
        if localTargetIdentifier(seedIndex) > 0 && ...
                localTargetIdentifier(candidateIndex) > 0 && ...
                localTargetIdentifier(seedIndex) ~= ...
                localTargetIdentifier(candidateIndex)
            continue;
        end
        difference = localState(1:3, candidateIndex) - ...
            localState(1:3, seedIndex);
        covariance = localCovariance(1:3, 1:3, candidateIndex) + ...
            localCovariance(1:3, 1:3, seedIndex) + eye(3) * 100^2;
        distance = difference' * (covariance \ difference);
        if distance <= config.initiationGateThreshold
            clusterIndex(end + 1) = candidateIndex; %#ok<AGROW>
            usedSensor(end + 1) = localSensorId(candidateIndex); %#ok<AGROW>
        end
    end

    score = zeros(1, numel(clusterIndex));
    for q = 1:numel(clusterIndex)
        localIndex = clusterIndex(q);
        score(q) = trace(localCovariance(1:3, 1:3, localIndex)) / ...
            max(localQuality(localIndex), 0.05);
    end
    [~, bestPosition] = min(score);
    bestLocalIndex = clusterIndex(bestPosition);

    newTrack = fusion_track_template(sensorNumber, config.windowLength);
    newTrack.trackId = nextTrackId;
    newTrack.state = localState(:, bestLocalIndex);
    newTrack.covariance = localCovariance(:, :, bestLocalIndex);
    otherIndex = clusterIndex(clusterIndex ~= bestLocalIndex);
    if ~isempty(otherIndex)
        [newTrack.state, newTrack.covariance] = fuse_tracks_simple( ...
            newTrack.state, newTrack.covariance, localState(:, otherIndex), ...
            localCovariance(:, :, otherIndex), ones(1, numel(otherIndex)));
    end
    newTrack.hitCount = 1;
    newTrack.missCount = 0;
    newTrack.lastTime = currentTime;
    newTrack.updatedThisFrame = true;
    % 输入已经是传感器确认局部航迹，系统层不再重复进行多帧确认。
    newTrack.confirmed = true;
    newTrack = update_track_attributes(newTrack, bestLocalIndex, ...
        localType, localSide, localRcs, localTargetIdentifier, localQuality);
    for localIndex = clusterIndex
        sensorId = localSensorId(localIndex);
        newTrack.sourceTrackId(sensorId) = localTrackId(localIndex);
    end
    identifierIndex = clusterIndex(localTargetIdentifier(clusterIndex) > 0);
    if ~isempty(identifierIndex)
        [~, identifierPosition] = max(localQuality(identifierIndex));
        newTrack.targetIdentifier = ...
            localTargetIdentifier(identifierIndex(identifierPosition));
    end
    trackBank(end + 1, 1) = newTrack; %#ok<AGROW>
    assignedTrackId(clusterIndex) = nextTrackId;
    nextTrackId = nextTrackId + 1;
    unassignedIndex = setdiff(unassignedIndex, clusterIndex, 'stable');
end

%% 5. 合并具有同一设备目标标识号的重复全局航迹
identifierValue = unique([trackBank.targetIdentifier]);
identifierValue = identifierValue(identifierValue > 0);
removeMask = false(1, numel(trackBank));
for q = 1:numel(identifierValue)
    duplicateIndex = find([trackBank.targetIdentifier] == ...
        identifierValue(q) & ~removeMask);
    if numel(duplicateIndex) <= 1
        continue;
    end
    confirmationScore = [trackBank(duplicateIndex).confirmed] * 1e6 + ...
        [trackBank(duplicateIndex).hitCount] * 1e3 + ...
        [trackBank(duplicateIndex).quality];
    [~, keeperPosition] = max(confirmationScore);
    keeperIndex = duplicateIndex(keeperPosition);
    otherIndex = duplicateIndex(duplicateIndex ~= keeperIndex);
    mergeIndex = zeros(1, 0);
    for m = otherIndex
        separation = norm(trackBank(m).state(1:3) - ...
            trackBank(keeperIndex).state(1:3));
        commonSourceNumber = sum(trackBank(m).sourceTrackId > 0 & ...
            trackBank(m).sourceTrackId == ...
            trackBank(keeperIndex).sourceTrackId);
        if separation <= config.identifierMergeMaximumDistance && ...
                commonSourceNumber >= ...
                config.identifierMergeMinimumCommonSource
            mergeIndex(end + 1) = m; %#ok<AGROW>
        else
            % 标识相同但空间不一致，视为标识绑定冲突而不是同一航迹。
            trackBank(m).targetIdentifier = 0;
        end
    end
    if isempty(mergeIndex)
        continue;
    end

    mergeState = reshape([trackBank(mergeIndex).state], 6, numel(mergeIndex));
    mergeCovariance = zeros(6, 6, numel(mergeIndex));
    for m = 1:numel(mergeIndex)
        mergeCovariance(:, :, m) = trackBank(mergeIndex(m)).covariance;
    end
    [trackBank(keeperIndex).state, trackBank(keeperIndex).covariance] = ...
        fuse_tracks_simple(trackBank(keeperIndex).state, ...
        trackBank(keeperIndex).covariance, mergeState, mergeCovariance, ...
        ones(1, numel(mergeIndex)));

    for m = mergeIndex
        sourceMask = trackBank(m).sourceTrackId > 0;
        trackBank(keeperIndex).sourceTrackId(sourceMask) = ...
            trackBank(m).sourceTrackId(sourceMask);
        trackBank(keeperIndex).confirmed = ...
            trackBank(keeperIndex).confirmed || trackBank(m).confirmed;
        trackBank(keeperIndex).hitCount = max( ...
            trackBank(keeperIndex).hitCount, trackBank(m).hitCount);
        trackBank(keeperIndex).missCount = min( ...
            trackBank(keeperIndex).missCount, trackBank(m).missCount);
        assignedTrackId(assignedTrackId == trackBank(m).trackId) = ...
            trackBank(keeperIndex).trackId;
    end
    removeMask(mergeIndex) = true;
end
trackBank = trackBank(~removeMask);

%% 6. 删除长期未更新的全局航迹
if ~isempty(trackBank)
    keepMask = [trackBank.missCount] <= config.maximumMiss;
    trackBank = trackBank(keepMask);
end
end

function [costMatrix, auxiliaryCostSupportCount] = ...
    apply_auxiliary_reports_to_cost(costMatrix, predictedState, ...
    predictedCovariance, localState, localCovariance, localTargetIdentifier, ...
    trackBank, measurements, sensorConfig, config, auxiliaryCostSupportCount)
if isempty(measurements) || isempty(costMatrix)
    return;
end

usedMeasurement = false(1, numel(measurements));
sensorIdList = unique([measurements.sensorId]);
for targetIndex = 1:size(costMatrix, 1)
    for localIndex = 1:size(costMatrix, 2)
        if ~isfinite(costMatrix(targetIndex, localIndex))
            continue;
        end
        adjustment = 0;
        for sensorId = sensorIdList
            measurementIndex = find([measurements.sensorId] == sensorId);
            bestScore = inf;
            bestMeasurementIndex = 0;
            for q = measurementIndex
                measurement = measurements(q);
                if auxiliary_identifier_conflict(trackBank(targetIndex), ...
                        localTargetIdentifier(localIndex), measurement)
                    adjustment = adjustment + ...
                        config.auxiliaryIdentifierConflictPenalty;
                    continue;
                end

                globalDistance = auxiliary_measurement_distance( ...
                    predictedState(:, targetIndex), ...
                    predictedCovariance(:, :, targetIndex), measurement, ...
                    sensorConfig);
                localDistance = auxiliary_measurement_distance( ...
                    localState(:, localIndex), ...
                    localCovariance(:, :, localIndex), measurement, ...
                    sensorConfig);

                if globalDistance <= config.auxiliaryGateThreshold && ...
                        localDistance <= config.auxiliaryGateThreshold
                    pairScore = 0.5 * (globalDistance + localDistance);
                    if pairScore < bestScore
                        bestScore = pairScore;
                        bestMeasurementIndex = q;
                    end
                end
            end
            if bestMeasurementIndex > 0
                support = config.auxiliaryAssociationWeight * ...
                    (1 - min(bestScore / config.auxiliaryGateThreshold, 1));
                adjustment = adjustment - support;
                usedMeasurement(bestMeasurementIndex) = true;
            end
        end
        costMatrix(targetIndex, localIndex) = ...
            max(0, costMatrix(targetIndex, localIndex) + adjustment);
    end
end

for q = find(usedMeasurement)
    sensorId = measurements(q).sensorId;
    auxiliaryCostSupportCount(sensorId) = ...
        auxiliaryCostSupportCount(sensorId) + 1;
end
end

function conflict = auxiliary_identifier_conflict(track, localIdentifier, ...
    measurement)
identifier = measurement.targetIdentifier;
conflict = false;
if identifier <= 0
    return;
end
if track.targetIdentifier > 0 && track.targetIdentifier ~= identifier
    conflict = true;
    return;
end
if localIdentifier > 0 && localIdentifier ~= identifier
    conflict = true;
end
end

function normalizedInnovationSquared = auxiliary_measurement_distance( ...
    state, covariance, measurement, sensorConfig)
sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
[predictedMeasurement, H] = native_measurement_model( ...
    state, measurement.kind, sensorPosition, sensorConfig);
innovation = wrap_innovation( ...
    measurement.z - predictedMeasurement, measurement.angleIndex);
innovationCovariance = regularize_covariance_small( ...
    H * covariance * H' + measurement.R);
normalizedInnovationSquared = innovation' * ...
    robust_symmetric_solve(innovationCovariance, innovation);
end

function track = update_track_attributes(track, localIndex, localType, ...
    localSide, localRcs, localTargetIdentifier, localQuality)
if localType(localIndex) ~= 0
    track.typeValue = localType(localIndex);
end
if localSide(localIndex) ~= -1
    track.sideValue = localSide(localIndex);
end
if ~isnan(localRcs(localIndex))
    track.rcsValue = localRcs(localIndex);
end
if localTargetIdentifier(localIndex) ~= 0
    track.targetIdentifier = localTargetIdentifier(localIndex);
end
track.quality = localQuality(localIndex);
end

function innovation = wrap_innovation(innovation, angleIndex)
for k = angleIndex(:)'
    innovation(k) = atan2(sin(innovation(k)), cos(innovation(k)));
end
end

function covariance = regularize_covariance_small(covariance)
covariance = (covariance + covariance') / 2;
covariance = covariance + eye(size(covariance)) * 1e-9;
end

function solution = robust_symmetric_solve(matrix, rightHandSide)
matrix = regularize_covariance_small(matrix);
solution = matrix \ rightHandSide;
end
