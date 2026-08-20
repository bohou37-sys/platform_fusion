function [trackBank, nextTrackId, assignedTrackId, lowDimMeasurementCache, ...
        associationDiagnostic, radarInitiationCache, localTrackBank] = ...
    update_measurement_fusion_track_bank(trackBank, nextTrackId, ...
    measurements, currentTime, sensorConfig, associationMethod, ...
    updateMethod, config, lowDimMeasurementCache, radarInitiationCache, ...
    localTrackBank)
%UPDATE_MEASUREMENT_FUSION_TRACK_BANK 使用多传感器原始量测更新全局航迹。
% 关联代价在各传感器自身量测空间计算。量测只在航迹起始时转换为
% 六维状态先验；已有航迹始终使用原始z、R和非线性量测模型执行EKF更新。
% truthId只供外层仿真评估使用，本函数不读取该字段参与关联决策。
sensorNumber = numel(sensorConfig.name);
inputMeasurementNumber = numel(measurements);
inputMeasurements = measurements;
assignedTrackId = zeros(1, inputMeasurementNumber);
associationDiagnostic = empty_association_diagnostic(sensorNumber);
trackBank = ensure_lifecycle_fields(trackBank);
[trackBank, droppedTrackIds] = discard_invalid_state_tracks(trackBank);
if ~isempty(droppedTrackIds)
    warning('update_measurement_fusion_track_bank:DiscardInvalidTrack', ...
        'Discarded invalid fusion track state(s): %s.', ...
        mat2str(droppedTrackIds));
end

if nargin < 9 || isempty(lowDimMeasurementCache)
    lowDimMeasurementCache = repmat(native_measurement_template(), 0, 1);
end
if ~isempty(lowDimMeasurementCache) && ...
        any([lowDimMeasurementCache.time] > currentTime + 1e-9)
    lowDimMeasurementCache = repmat(native_measurement_template(), 0, 1);
end
[lowDimMeasurementCache, cachedMeasurements, cachedSourceIndex] = ...
    prepare_low_dimensional_measurement_cache(lowDimMeasurementCache, ...
    currentTime, config);
if isempty(measurements)
    activeMeasurements = cachedMeasurements(:);
else
    activeMeasurements = measurements(:);
    if ~isempty(cachedMeasurements)
        activeMeasurements = [activeMeasurements; cachedMeasurements(:)];
    end
end
measurementNumber = numel(activeMeasurements);
currentSourceIndex = [1:inputMeasurementNumber, ...
    zeros(1, measurementNumber - inputMeasurementNumber)];
cacheSourceIndex = [zeros(1, inputMeasurementNumber), cachedSourceIndex(:)'];
measurements = activeMeasurements;
validMeasurementMask = valid_native_measurement_mask(activeMeasurements, ...
    sensorNumber);
measurements = activeMeasurements(validMeasurementMask);
currentSourceIndex = currentSourceIndex(validMeasurementMask);
cacheSourceIndex = cacheSourceIndex(validMeasurementMask);
measurementNumber = numel(measurements);
assignedActiveTrackId = zeros(1, measurementNumber);
if measurementNumber > 0
    associationDiagnostic.inputCountBySensor = count_measurements_by_sensor( ...
        measurements, sensorNumber);
end
if nargin < 10 || isempty(radarInitiationCache)
    radarInitiationCache = repmat(radar_initiation_cache_template(), 0, 1);
end
if nargin < 11 || isempty(localTrackBank)
    localTrackBank = repmat(platform_local_track_template(), 0, 1);
end
radarInitiationCache = prune_radar_initiation_cache( ...
    radarInitiationCache, currentTime, config);

%% 1. 常速度模型预测
for trackIndex = 1:numel(trackBank)
    if ~config_value(config, 'lowDimOnlyPass', false)
        trackBank(trackIndex).updatedThisFrame = false;
    end
    deltaTime = currentTime - trackBank(trackIndex).lastTime;
    if deltaTime > 1e-12
        F = [eye(3), deltaTime * eye(3); zeros(3), eye(3)];
        positionSigma = config_vector(config, ...
            'processNoisePositionSigma', [20, 20, 10]);
        velocitySigma = config_vector(config, ...
            'processNoiseVelocitySigma', [3, 3, 2]);
        Q = diag([positionSigma.^2, velocitySigma.^2]) * deltaTime;
        trackBank(trackIndex).state = F * trackBank(trackIndex).state;
        trackBank(trackIndex).covariance = F * ...
            trackBank(trackIndex).covariance * F' + Q;
        trackBank(trackIndex).lastTime = currentTime;
    end
end

%% 2. 在原始量测空间关联已有航迹
trackNumberBeforeInitiation = numel(trackBank);
associationWeight = zeros(trackNumberBeforeInitiation, measurementNumber);
hardTarget = zeros(1, measurementNumber);
costMatrix = inf(trackNumberBeforeInitiation, measurementNumber);
mdaDiagnostic = empty_mda_diagnostic();
windowDiagnostic = empty_local_track_window_diagnostic(measurementNumber);
directTrackIndex = zeros(1, measurementNumber);
for measurementIndex = 1:measurementNumber
    windowDiagnostic.pointCount(measurementIndex) = ...
        scalar_struct_value(measurements(measurementIndex), ...
        'localTrackPointCount', 0);
    windowDiagnostic.windowPointCount(measurementIndex) = ...
        scalar_struct_value(measurements(measurementIndex), ...
        'localTrackWindowPointCount', 0);
end
if trackNumberBeforeInitiation > 0 && measurementNumber > 0
    costMatrix = build_native_measurement_cost(trackBank, measurements, ...
            sensorConfig, config);
        [costMatrix, windowDiagnostic, localTrackBank] = ...
            apply_platform_local_track_window_cost(costMatrix, trackBank, ...
            measurements, localTrackBank, currentTime, sensorConfig, config);
        directTrackIndex = windowDiagnostic.forcedTrackIndex;
        [costMatrix, localTrackDiagnostic] = ...
            apply_local_track_continuity_cost(costMatrix, trackBank, ...
            measurements, currentTime, config, sensorNumber);
        associationDiagnostic.localTrackMatchCandidateCountBySensor = ...
            localTrackDiagnostic.matchCandidateCountBySensor;
        associationDiagnostic.localTrackSwitchPenaltyCountBySensor = ...
            localTrackDiagnostic.switchPenaltyCountBySensor;
        associationDiagnostic.localTrackHardRejectCountBySensor = ...
            localTrackDiagnostic.hardRejectCountBySensor;
        associationDiagnostic.localTrackOwnershipRejectCountBySensor = ...
            localTrackDiagnostic.ownershipRejectCountBySensor;
        costMatrix = apply_radar_triggered_eoir_joint_gate( ...
            costMatrix, trackBank, measurements, config);
        costMatrix = block_bearing_only_updates_on_tentative_tracks( ...
            costMatrix, trackBank(1:trackNumberBeforeInitiation), measurements, config);
        costMatrix = restore_confirmed_binding_costs( ...
            costMatrix, directTrackIndex);
        solverCostMatrix = exclude_confirmed_bindings_from_solver( ...
            costMatrix, directTrackIndex, measurements);
        sensorId = [measurements.sensorId];
        associationDiagnostic.gatedCandidateMask = any(isfinite(costMatrix), 1);
        associationDiagnostic.gatedCandidateCountBySensor = ...
            count_candidate_measurements_by_sensor(costMatrix, sensorId, sensorNumber);

    if config_value(config, 'lowDimOnlyPass', false)
        [associationWeight, hardTarget] = associate_unique_measurements( ...
            solverCostMatrix);
    elseif associationMethod == 1
        [associationWeight, hardTarget] = associate_gnn_simple( ...
            solverCostMatrix, sensorId, sensorNumber, config.missPenalty);
    elseif associationMethod == 2
        [associationWeight, hardTarget] = associate_jpda_simple( ...
            solverCostMatrix, sensorId, sensorNumber);
    elseif associationMethod == 3
        associationHistory = zeros(sensorNumber, ...
            trackNumberBeforeInitiation, config.windowLength);
        for trackIndex = 1:trackNumberBeforeInitiation
            associationHistory(:, trackIndex, :) = reshape( ...
                trackBank(trackIndex).associationHistory, sensorNumber, ...
                1, config.windowLength);
        end
        % 原始非协作量测没有持久局部航迹号，只有传感器实际上报的
        % targetIdentifier可用于时间连续性，禁止使用仿真truthId。
        reportIdentifier = zeros(1, measurementNumber);
        for measurementIndex = 1:measurementNumber
            reportIdentifier(measurementIndex) = ...
                measurements(measurementIndex).trackId;
            if ~is_valid_local_track_id(reportIdentifier(measurementIndex))
                reportIdentifier(measurementIndex) = ...
                    measurements(measurementIndex).targetIdentifier;
            end
        end
        [associationWeight, hardTarget, associationHistory] = ...
            associate_mht_window_simple(solverCostMatrix, sensorId, ...
            reportIdentifier, sensorNumber, associationHistory, ...
            config.missPenalty, config.switchPenalty);
        for trackIndex = 1:trackNumberBeforeInitiation
            trackBank(trackIndex).associationHistory = reshape( ...
                associationHistory(:, trackIndex, :), sensorNumber, ...
                config.windowLength);
        end
    else
        [associationWeight, hardTarget, mdaDiagnostic] = ...
            associate_native_measurement_mda( ...
            trackBank(1:trackNumberBeforeInitiation), measurements, ...
            solverCostMatrix, sensorId, sensorNumber, sensorConfig, config);
    end

    [associationWeight, hardTarget] = attach_unique_tentative_radar_tracklets( ...
        associationWeight, hardTarget, trackBank(1:trackNumberBeforeInitiation), ...
        measurements, sensorConfig, config);
    [associationWeight, hardTarget] = ...
        enforce_radar_triggered_eoir_joint_assignment( ...
        associationWeight, hardTarget, measurements, config);
    [associationWeight, hardTarget] = inject_confirmed_binding_assignments( ...
        associationWeight, hardTarget, directTrackIndex);
    associationDiagnostic.directAssignedCountBySensor = ...
        count_boolean_by_sensor(sensorId, directTrackIndex > 0, sensorNumber);

    for measurementIndex = 1:measurementNumber
        if hardTarget(measurementIndex) > 0 && ...
                hardTarget(measurementIndex) <= trackNumberBeforeInitiation
            assignedActiveTrackId(measurementIndex) = ...
                trackBank(hardTarget(measurementIndex)).trackId;
        end
    end
end

%% 3. 使用原始量测更新已有航迹
associationDiagnostic.mda = mdaDiagnostic;
associationDiagnostic = capture_input_gate_diagnostics( ...
    associationDiagnostic, inputMeasurements, measurements, ...
    currentSourceIndex, costMatrix, hardTarget, ...
    trackBank(1:trackNumberBeforeInitiation), config);

for trackIndex = 1:trackNumberBeforeInitiation
    associatedIndex = find(associationWeight(trackIndex, :) > 0.01);
    directAdsbIndex = associatedIndex(arrayfun(@(index) ...
        is_authoritative_adsb_measurement(measurements(index), config), ...
        associatedIndex));
    if ~isempty(directAdsbIndex)
        weights = associationWeight(trackIndex, directAdsbIndex);
        [~, bestIndex] = max(weights);
        trackBank(trackIndex) = apply_adsb_direct_track_update( ...
            trackBank(trackIndex), measurements(directAdsbIndex(bestIndex)), ...
            currentTime, config);
        continue;
    end
    if isempty(associatedIndex)
        if ~is_adsb_direct_track(trackBank(trackIndex), config)
            trackBank(trackIndex) = update_radar_eoir_joint_confirmation( ...
                trackBank(trackIndex), measurements([]), currentTime, config);
        end
        if is_adsb_direct_track(trackBank(trackIndex), config)
            if config_value(config, 'adsbSampledThisFrame', false)
                trackBank(trackIndex).missCount = ...
                    trackBank(trackIndex).missCount + 1;
                if trackBank(trackIndex).missCount > config_value(config, ...
                        'adsbDirectTrackMaximumMiss', 3)
                    trackBank(trackIndex).adsbDirectTrack = false;
                end
            end
            continue;
        end
        if ~config_value(config, 'lowDimOnlyPass', false) && ...
                config_value(config, 'countMissThisFrame', true) && ...
                platform_track_miss_due( ...
                trackBank(trackIndex), config)
            trackBank(trackIndex).missCount = trackBank(trackIndex).missCount + 1;
        end
        continue;
    end
    if is_adsb_direct_track(trackBank(trackIndex), config)
        % ADS-B 锁定航迹拒绝本帧雷达/低维量测的状态更新。
        continue;
    end
    weights = associationWeight(trackIndex, associatedIndex);
    trackBank(trackIndex) = update_track_with_bootstrap_protection( ...
        trackBank(trackIndex), measurements(associatedIndex), weights, ...
        sensorConfig, updateMethod, config);
    trackBank(trackIndex).updatedThisFrame = true;
    if ~config_value(config, 'lowDimOnlyPass', false)
        trackBank(trackIndex) = register_existing_track_lifecycle( ...
            trackBank(trackIndex), measurements(associatedIndex), ...
            currentTime, config);
    end
    if is_adsb_direct_track(trackBank(trackIndex), config)
        % 有效 ADS-B 协同航迹在两次上报间仅预测，不由雷达或低维量测改写。
        continue;
    end
end

%% 4. 使用未关联量测起始航迹，纯方位量测不得独立建立六维航迹
unassignedIndex = find(sum(associationWeight, 1) <= 0.01);
if ~isempty(unassignedIndex)
    priority = 4 * ones(numel(unassignedIndex), 1);
    for q = 1:numel(unassignedIndex)
        m = measurements(unassignedIndex(q));
        if is_kinematic_seed_measurement(m) && m.targetIdentifier > 0
            priority(q) = 0;
        elseif is_kinematic_seed_measurement(m) && ...
                (strcmp(m.kind, 'radar4d') || strcmp(m.kind, 'state6d'))
            priority(q) = 1;
        elseif is_kinematic_seed_measurement(m)
            priority(q) = 2;
        elseif m.targetIdentifier > 0
            priority(q) = 3;
        end
    end
    [~, order] = sort(priority);
    unassignedIndex = unassignedIndex(order);
end

sameFrameNewTrackIndex = zeros(1, 0);
radarReadyCacheIndex = zeros(1, measurementNumber);
localTrackWindowEnabled = config_value(config, ...
    'localTrackWindowEnabled', true);
immediateBindingMask = false(1, measurementNumber);
if ~isempty(unassignedIndex) && ~localTrackWindowEnabled
    [radarInitiationCache, radarReadyCacheIndex] = ...
        update_radar_initiation_cache_globally(radarInitiationCache, ...
        measurements, unassignedIndex, currentTime, config);
end
for q = 1:numel(unassignedIndex)
    measurementIndex = unassignedIndex(q);
    measurement = measurements(measurementIndex);

    if localTrackWindowEnabled
        localEntryIndex = find_platform_local_track_entry( ...
            localTrackBank, measurement.sensorId, measurement.trackId);
        if localEntryIndex <= 0
            windowDiagnostic.decision{measurementIndex} = ...
                '无有效局部批号，禁止起批';
            continue;
        end
        if is_bearing_only_measurement(measurement)
            sameFrameTrack = find_unique_same_frame_new_track( ...
                trackBank, sameFrameNewTrackIndex, measurement, ...
                sensorConfig, config);
            if sameFrameTrack > 0
                trackBank(sameFrameTrack) = ...
                    update_track_with_bootstrap_protection( ...
                    trackBank(sameFrameTrack), measurement, 1, ...
                    sensorConfig, updateMethod, config);
                trackBank(sameFrameTrack).updatedThisFrame = true;
                trackBank(sameFrameTrack) = ...
                    update_track_attributes_from_measurement( ...
                    trackBank(sameFrameTrack), measurement, config, false);
                assignedActiveTrackId(measurementIndex) = ...
                    trackBank(sameFrameTrack).trackId;
                windowDiagnostic.decision{measurementIndex} = ...
                    '纯角度唯一匹配本帧全位置新航迹，仅更新不绑定';
            else
                windowDiagnostic.decision{measurementIndex} = ...
                    '纯角度不能起批且无唯一同帧新航迹';
            end
            continue;
        end
        currentOwnshipPosition = config_vector_column(config, ...
            'currentOwnshipPositionEnu', zeros(3, 1));
        currentOwnshipVelocity = config_vector_column(config, ...
            'currentOwnshipVelocityEnu', zeros(3, 1));
        [initialState, initialCovariance, localTrackReady, ...
            initiationReason, usedPointCount] = ...
            initialize_platform_track_from_local_track( ...
            localTrackBank(localEntryIndex), currentTime, ...
            currentOwnshipPosition, currentOwnshipVelocity, ...
            sensorConfig, config);
        windowDiagnostic.decision{measurementIndex} = initiationReason;
        windowDiagnostic.pointCount(measurementIndex) = ...
            localTrackBank(localEntryIndex).totalPointCount;
        if ~localTrackReady
            continue;
        end
        sameFrameTrack = find_same_frame_new_track(trackBank, ...
            sameFrameNewTrackIndex, measurement, sensorConfig, config);
        if sameFrameTrack > 0
            trackBank(sameFrameTrack) = ...
                update_track_with_native_measurements( ...
                trackBank(sameFrameTrack), measurement, 1, ...
                sensorConfig, updateMethod, config);
            trackBank(sameFrameTrack).updatedThisFrame = true;
            trackBank(sameFrameTrack) = ...
                update_track_attributes_from_measurement( ...
                trackBank(sameFrameTrack), measurement, config, true);
            assignedActiveTrackId(measurementIndex) = ...
                trackBank(sameFrameTrack).trackId;
            immediateBindingMask(measurementIndex) = true;
            windowDiagnostic.decision{measurementIndex} = ...
                '关联本帧刚建立的平台航迹并立即绑定';
            continue;
        end
        if is_near_existing_track(trackBank, ...
                trackNumberBeforeInitiation, measurement, ...
                sensorConfig, config)
            associationDiagnostic.nearExistingSuppressedCountBySensor( ...
                measurement.sensorId) = ...
                associationDiagnostic.nearExistingSuppressedCountBySensor( ...
                measurement.sensorId) + 1;
            windowDiagnostic.decision{measurementIndex} = ...
                '邻近已有平台航迹，抑制重复起批';
            continue;
        end

        newTrack = fusion_track_template(sensorNumber, config.windowLength);
        newTrack.trackId = nextTrackId;
        nextTrackId = nextTrackId + 1;
        newTrack.state = initialState;
        newTrack.covariance = initialCovariance;
        newTrack.lastTime = currentTime;
        newTrack.updatedThisFrame = true;
        newTrack.confirmed = true;
        newTrack.hitCount = usedPointCount;
        newTrack.kinematicHitCount = usedPointCount;
        newTrack.consecutiveKinematicHitCount = usedPointCount;
        newTrack.lastKinematicTime = currentTime;
        newTrack.confirmationStartTime = ...
            localTrackBank(localEntryIndex).firstTime;
        if strcmp(measurement.kind, 'radar4d')
            newTrack = initialize_radar_bootstrap( ...
                newTrack, measurement, config);
        else
            newTrack.velocityInitialized = true;
            newTrack.radarBootstrapActive = false;
        end
        newTrack.adsbDirectTrack = ...
            is_authoritative_adsb_measurement(measurement, config);
        newTrack = append_kinematic_history( ...
            newTrack, currentTime, newTrack.state(1:3));
        newTrack = update_track_attributes_from_measurement( ...
            newTrack, measurement, config, true);
        trackBank(end + 1, 1) = newTrack; %#ok<AGROW>
        sameFrameNewTrackIndex(end + 1) = numel(trackBank); %#ok<AGROW>
        assignedActiveTrackId(measurementIndex) = newTrack.trackId;
        immediateBindingMask(measurementIndex) = true;
        windowDiagnostic.decision{measurementIndex} = ...
            '局部航迹点数满足，新建确认平台航迹';
        associationDiagnostic.initiatedCountBySensor( ...
            measurement.sensorId) = ...
            associationDiagnostic.initiatedCountBySensor( ...
            measurement.sensorId) + 1;
        continue;
    end

    % 已满足五点门限的不同雷达缓存必须各自起批，不能在同一帧
    % 又被通用的“新航迹合并”逻辑合并回一条航迹。
    radarCacheIndex = 0;
    if is_radar_tracklet_measurement(measurement, config)
        radarCacheIndex = radarReadyCacheIndex(measurementIndex);
    end
    sameFrameTrack = 0;
    if ~is_bearing_only_measurement(measurement) && radarCacheIndex <= 0
        sameFrameTrack = find_same_frame_new_track(trackBank, ...
            sameFrameNewTrackIndex, measurement, sensorConfig, config);
    end
    if sameFrameTrack > 0
        if is_authoritative_adsb_measurement(measurement, config)
            trackBank(sameFrameTrack) = apply_adsb_direct_track_update( ...
                trackBank(sameFrameTrack), measurement, currentTime, config);
        else
            trackBank(sameFrameTrack) = update_track_with_native_measurements( ...
                trackBank(sameFrameTrack), measurement, 1, sensorConfig, ...
                updateMethod, config);
            trackBank(sameFrameTrack).updatedThisFrame = true;
            trackBank(sameFrameTrack) = refresh_same_frame_lifecycle( ...
                trackBank(sameFrameTrack), measurement, currentTime, config);
        end
        assignedActiveTrackId(measurementIndex) = ...
            trackBank(sameFrameTrack).trackId;
        continue;
    end

    [initialState, initialCovariance, kinematicCapable] = ...
        initialize_local_track_from_measurement(measurement, sensorConfig);
    if ~kinematicCapable || is_tcas_measurement(measurement, config)
        continue;
    end
    if is_radar_tracklet_measurement(measurement, config)
        if radarCacheIndex <= 0
            continue;
        end
    end
    if ~is_authoritative_adsb_measurement(measurement, config) && ...
            is_near_existing_track(trackBank, trackNumberBeforeInitiation, ...
            measurement, sensorConfig, config)
        associationDiagnostic.nearExistingSuppressedCountBySensor( ...
            measurement.sensorId) = ...
            associationDiagnostic.nearExistingSuppressedCountBySensor( ...
            measurement.sensorId) + 1;
        continue;
    end

    newTrack = fusion_track_template(sensorNumber, config.windowLength);
    newTrack.trackId = nextTrackId;
    nextTrackId = nextTrackId + 1;
    newTrack.state = initialState;
    newTrack.covariance = initialCovariance;
    newTrack.lastTime = currentTime;
    newTrack.updatedThisFrame = true;
    if is_authoritative_adsb_measurement(measurement, config)
        newTrack = apply_adsb_direct_track_update(newTrack, measurement, ...
            currentTime, config);
    else
        newTrack = initialize_radar_bootstrap(newTrack, measurement, config);
        newTrack = update_track_attributes_from_measurement( ...
            newTrack, measurement, config, true);
        newTrack = register_new_track_lifecycle(newTrack, measurement, ...
            currentTime, config);
    end
    trackBank(end + 1, 1) = newTrack; %#ok<AGROW>
    if radarCacheIndex > 0 && radarCacheIndex <= numel(radarInitiationCache)
        radarInitiationCache(radarCacheIndex).hitCount = NaN;
    end
    sameFrameNewTrackIndex(end + 1) = numel(trackBank); %#ok<AGROW>
    assignedActiveTrackId(measurementIndex) = newTrack.trackId;
    associationDiagnostic.initiatedCountBySensor(measurement.sensorId) = ...
        associationDiagnostic.initiatedCountBySensor(measurement.sensorId) + 1;
end
radarInitiationCache = prune_radar_initiation_cache( ...
    radarInitiationCache, currentTime, config);

%% 5. 合并设备标识重复的航迹
[trackBank, assignedActiveTrackId] = merge_duplicate_identifiers( ...
    trackBank, assignedActiveTrackId);
[localTrackBank, bindingDecision] = ...
    update_platform_local_track_bindings(localTrackBank, measurements, ...
    assignedActiveTrackId, trackBank, config);
for measurementIndex = find(immediateBindingMask)
    localTrackBank = bind_platform_local_track(localTrackBank, ...
        measurements(measurementIndex).sensorId, ...
        measurements(measurementIndex).trackId, ...
        assignedActiveTrackId(measurementIndex), ...
        '新建确认平台航迹并立即绑定');
    bindingDecision{measurementIndex} = ...
        '新建确认平台航迹并立即绑定';
end
for measurementIndex = 1:min(numel(bindingDecision), ...
        numel(windowDiagnostic.decision))
    if ~isempty(bindingDecision{measurementIndex})
        windowDiagnostic.decision{measurementIndex} = ...
            bindingDecision{measurementIndex};
    end
end

for measurementIndex = 1:measurementNumber
    sourceIndex = currentSourceIndex(measurementIndex);
    if sourceIndex > 0 && sourceIndex <= inputMeasurementNumber
        assignedTrackId(sourceIndex) = assignedActiveTrackId(measurementIndex);
    end
end
associationDiagnostic.inputAssignedTrackId = assignedTrackId;
associationDiagnostic = capture_local_track_window_diagnostics( ...
    associationDiagnostic, windowDiagnostic, currentSourceIndex, ...
    inputMeasurementNumber);
lowDimMeasurementCache = update_low_dimensional_measurement_cache( ...
    lowDimMeasurementCache, measurements, currentSourceIndex, ...
    cacheSourceIndex, assignedActiveTrackId, currentTime, config);
if measurementNumber > 0
    sensorId = [measurements.sensorId];
    assignedMask = assignedActiveTrackId > 0;
    associationDiagnostic.associatedCountBySensor = ...
        count_boolean_by_sensor(sensorId, assignedMask, sensorNumber);
    candidateMask = associationDiagnostic.gatedCandidateMask;
    if isempty(candidateMask)
        candidateMask = false(1, measurementNumber);
    end
    associationDiagnostic.gateRejectedCountBySensor = ...
        count_boolean_by_sensor(sensorId, ~candidateMask & ~assignedMask, sensorNumber);
    associationDiagnostic.mdaRejectedCountBySensor = ...
        count_boolean_by_sensor(sensorId, candidateMask & ~assignedMask, sensorNumber);
end

%% 6. 删除连续失配次数超限的航迹
if ~isempty(trackBank)
    keep = [trackBank.missCount] <= config.maximumMiss;
    trackBank = trackBank(keep);
end
end

function costMatrix = restore_confirmed_binding_costs( ...
        costMatrix, directTrackIndex)
% 已确认绑定是确定分配关系，不再受后续波门策略改写。
for measurementIndex = find(directTrackIndex > 0)
    trackIndex = directTrackIndex(measurementIndex);
    if trackIndex < 1 || trackIndex > size(costMatrix, 1) || ...
            measurementIndex > size(costMatrix, 2)
        continue;
    end
    costMatrix(:, measurementIndex) = inf;
    costMatrix(trackIndex, measurementIndex) = 0;
end
end

function solverCostMatrix = exclude_confirmed_bindings_from_solver( ...
        costMatrix, directTrackIndex, measurements)
% 确定绑定报告绕过GNN/JPDA/MHT/MDA；求解器只处理尚未绑定的报告。
solverCostMatrix = costMatrix;
directMeasurement = find(directTrackIndex > 0);
solverCostMatrix(:, directMeasurement) = inf;
for measurementIndex = directMeasurement
    trackIndex = directTrackIndex(measurementIndex);
    if trackIndex < 1 || trackIndex > size(solverCostMatrix, 1) || ...
            measurementIndex > numel(measurements)
        continue;
    end
    sensorId = measurements(measurementIndex).sensorId;
    sameSensorUnbound = find([measurements.sensorId] == sensorId & ...
        directTrackIndex <= 0);
    solverCostMatrix(trackIndex, sameSensorUnbound) = inf;
end
end

function [associationWeight, hardTarget] = ...
        inject_confirmed_binding_assignments( ...
        associationWeight, hardTarget, directTrackIndex)
% 求解完成后写回确定绑定，保证它不受元组代价和竞争关系影响。
for measurementIndex = find(directTrackIndex > 0)
    trackIndex = directTrackIndex(measurementIndex);
    if trackIndex < 1 || trackIndex > size(associationWeight, 1) || ...
            measurementIndex > size(associationWeight, 2)
        continue;
    end
    associationWeight(:, measurementIndex) = 0;
    associationWeight(trackIndex, measurementIndex) = 1;
    hardTarget(measurementIndex) = trackIndex;
end
end

function [associationWeight, hardTarget] = ...
        associate_unique_measurements(costMatrix)
targetNumber = size(costMatrix, 1);
measurementNumber = size(costMatrix, 2);
associationWeight = zeros(targetNumber, measurementNumber);
hardTarget = zeros(1, measurementNumber);
for measurementIndex = 1:measurementNumber
    candidate = find(isfinite(costMatrix(:, measurementIndex)));
    if numel(candidate) == 1
        associationWeight(candidate, measurementIndex) = 1;
        hardTarget(measurementIndex) = candidate;
    end
end
end

function [costMatrix, diagnostic] = apply_local_track_continuity_cost( ...
        costMatrix, trackBank, measurements, currentTime, config, sensorNumber)
diagnostic = struct( ...
    'matchCandidateCountBySensor', zeros(1, sensorNumber), ...
    'switchPenaltyCountBySensor', zeros(1, sensorNumber), ...
    'hardRejectCountBySensor', zeros(1, sensorNumber), ...
    'ownershipRejectCountBySensor', zeros(1, sensorNumber));
if isempty(costMatrix) || isempty(trackBank) || isempty(measurements) || ...
        ~config_value(config, 'localTrackContinuityEnabled', true)
    return;
end

maximumAge = config_value(config, ...
    'localTrackBindingMaximumAgeSecond', 2.0);
continuityBonus = config_value(config, 'localTrackContinuityBonus', 8);
switchPenalty = config_value(config, 'localTrackSwitchPenalty', 40);
hardConflictEnabled = config_value(config, ...
    'localTrackHardConflictEnabled', true);
ownershipHardEnabled = config_value(config, ...
    'localTrackOwnershipHardEnabled', true);

for measurementIndex = 1:numel(measurements)
    measurement = measurements(measurementIndex);
    sensorId = measurement.sensorId;
    localTrackId = measurement.trackId;
    if ~is_valid_local_track_id(localTrackId) || sensorId < 1 || ...
            sensorId > sensorNumber
        continue;
    end

    freshOwner = false(1, numel(trackBank));
    for trackIndex = 1:numel(trackBank)
        if sensorId > numel(trackBank(trackIndex).sourceTrackId) || ...
                sensorId > numel(trackBank(trackIndex).sourceTrackLastTime)
            continue;
        end
        freshOwner(trackIndex) = ...
            trackBank(trackIndex).sourceTrackId(sensorId) == localTrackId && ...
            local_track_binding_is_fresh( ...
            trackBank(trackIndex).sourceTrackLastTime(sensorId), ...
            currentTime, maximumAge);
    end
    confirmedOwner = find(freshOwner & [trackBank.confirmed]);
    if ownershipHardEnabled && numel(confirmedOwner) == 1
        rejectIndex = setdiff(find(isfinite(costMatrix(:, measurementIndex))), ...
            confirmedOwner);
        if ~isempty(rejectIndex)
            costMatrix(rejectIndex, measurementIndex) = inf;
            diagnostic.ownershipRejectCountBySensor(sensorId) = ...
                diagnostic.ownershipRejectCountBySensor(sensorId) + ...
                numel(rejectIndex);
        end
    end

    for trackIndex = 1:numel(trackBank)
        if ~isfinite(costMatrix(trackIndex, measurementIndex)) || ...
                sensorId > numel(trackBank(trackIndex).sourceTrackId) || ...
                sensorId > numel(trackBank(trackIndex).sourceTrackLastTime)
            continue;
        end
        boundTrackId = trackBank(trackIndex).sourceTrackId(sensorId);
        if ~is_valid_local_track_id(boundTrackId)
            continue;
        end
        bindingFresh = local_track_binding_is_fresh( ...
            trackBank(trackIndex).sourceTrackLastTime(sensorId), ...
            currentTime, maximumAge);
        if boundTrackId == localTrackId
            costMatrix(trackIndex, measurementIndex) = max(0, ...
                costMatrix(trackIndex, measurementIndex) - continuityBonus);
            diagnostic.matchCandidateCountBySensor(sensorId) = ...
                diagnostic.matchCandidateCountBySensor(sensorId) + 1;
        elseif bindingFresh && hardConflictEnabled && ...
                trackBank(trackIndex).confirmed
            costMatrix(trackIndex, measurementIndex) = inf;
            diagnostic.hardRejectCountBySensor(sensorId) = ...
                diagnostic.hardRejectCountBySensor(sensorId) + 1;
        elseif bindingFresh
            costMatrix(trackIndex, measurementIndex) = ...
                costMatrix(trackIndex, measurementIndex) + switchPenalty;
            diagnostic.switchPenaltyCountBySensor(sensorId) = ...
                diagnostic.switchPenaltyCountBySensor(sensorId) + 1;
        end
    end
end
end

function tf = local_track_binding_is_fresh(lastTime, currentTime, maximumAge)
tf = isnumeric(lastTime) && isscalar(lastTime) && isfinite(lastTime) && ...
    isfinite(currentTime) && currentTime >= lastTime - 1e-9 && ...
    currentTime - lastTime <= maximumAge + 1e-9;
end

function tf = is_valid_local_track_id(value)
tf = isnumeric(value) && isscalar(value) && isfinite(value) && ...
    value > 0 && value == round(value);
end

function trackBank = ensure_lifecycle_fields(trackBank)
% 兼容升级前已经存在于会话中的航迹结构体。
if isempty(trackBank)
    return;
end

sensorNumber = numel(trackBank(1).sourceTrackId);
windowLength = size(trackBank(1).associationHistory, 2);
defaults = fusion_track_template(sensorNumber, windowLength);
fieldNames = {'kinematicHitCount', 'consecutiveKinematicHitCount', ...
    'lastKinematicTime', 'confirmationStartTime', ...
    'radarEoirJointHitCount', 'consecutiveRadarEoirJointHitCount', ...
    'lastRadarEoirJointTime', 'radarEoirJointConfirmationStartTime', ...
    'velocityInitialized', ...
    'radarBootstrapActive', ...
    'adsbDirectTrack', ...
    'kinematicHistoryCount', 'kinematicTimeHistory', ...
    'kinematicPositionHistory', 'sensorAttrs', ...
    'sourceTrackLastTime', 'sourceTrackBindCount', ...
    'pendingSourceTrackId', 'pendingSourceTrackCount', ...
    'recognitionSourceTrackId', 'recognitionSourceTrackLastTime', ...
    'recognitionSourceTrackBindCount', ...
    'pendingRecognitionSourceTrackId', ...
    'pendingRecognitionSourceTrackCount'};
for fieldIndex = 1:numel(fieldNames)
    fieldName = fieldNames{fieldIndex};
    if isfield(trackBank, fieldName)
        continue;
    end
    defaultValue = defaults.(fieldName);
    [trackBank.(fieldName)] = deal(defaultValue);
end
end

function [trackBank, droppedTrackIds] = discard_invalid_state_tracks(trackBank)
% 航迹状态是六维有限向量、协方差是有限6x6矩阵；不满足该契约的条目
% 无法进行预测或原生量测投影，必须在本帧关联前移除。
droppedTrackIds = zeros(1, 0);
if isempty(trackBank)
    return;
end
keepMask = true(1, numel(trackBank));
for trackIndex = 1:numel(trackBank)
    state = trackBank(trackIndex).state;
    covariance = trackBank(trackIndex).covariance;
    validState = isnumeric(state) && numel(state) == 6 && ...
        all(isfinite(state(:)));
    validCovariance = isnumeric(covariance) && ...
        isequal(size(covariance), [6, 6]) && all(isfinite(covariance(:)));
    if validState && validCovariance
        continue;
    end
    keepMask(trackIndex) = false;
    if isfield(trackBank, 'trackId') && ...
            isscalar(trackBank(trackIndex).trackId)
        droppedTrackIds(end + 1) = trackBank(trackIndex).trackId; %#ok<AGROW>
    end
end
trackBank = trackBank(keepMask);
end

function validMask = valid_native_measurement_mask(measurements, sensorNumber)
% 原生量测必须有有效传感器索引及维度一致的 z/R；否则传感器位置会为空，
% 不能进入量测模型或缓存。非法输入保持未分配，不参与航迹起始/更新。
validMask = false(1, numel(measurements));
supportedKinds = {'radar4d', 'range_az_el3d', 'bearing2d', ...
    'azimuth1d', 'range_azimuth2d', 'position3d', 'geodetic3d', 'state6d'};
for measurementIndex = 1:numel(measurements)
    measurement = measurements(measurementIndex);
    sensorId = measurement.sensorId;
    time = measurement.time;
    z = measurement.z;
    R = measurement.R;
    validSensor = isnumeric(sensorId) && isscalar(sensorId) && ...
        isfinite(sensorId) && sensorId == round(sensorId) && ...
        sensorId >= 1 && sensorId <= sensorNumber;
    validTime = isnumeric(time) && isscalar(time) && isfinite(time);
    validKind = ischar(measurement.kind) && ...
        ismember(measurement.kind, supportedKinds);
    validZ = isnumeric(z) && ~isempty(z) && all(isfinite(z(:)));
    validR = isnumeric(R) && isequal(size(R), [numel(z), numel(z)]) && ...
        all(isfinite(R(:)));
    validMask(measurementIndex) = validSensor && validTime && validKind && ...
        validZ && validR;
end
end

function track = register_new_track_lifecycle(track, measurement, ...
    currentTime, config)
if ~is_position_capable_measurement(measurement)
    track.missCount = 1;
    return;
end
track.hitCount = 1;
track.kinematicHitCount = 1;
track.consecutiveKinematicHitCount = 1;
track.lastKinematicTime = currentTime;
track.confirmationStartTime = currentTime;
track.missCount = 0;
track = append_kinematic_history(track, currentTime, track.state(1:3));
track.velocityInitialized = has_direct_velocity_measurement(measurement) && ...
    ~track.radarBootstrapActive;
track = update_confirmation_state(track, config);
end

function diagnostic = empty_association_diagnostic(sensorNumber)
diagnostic = struct( ...
    'inputCountBySensor', zeros(1, sensorNumber), ...
    'gatedCandidateCountBySensor', zeros(1, sensorNumber), ...
    'associatedCountBySensor', zeros(1, sensorNumber), ...
    'directAssignedCountBySensor', zeros(1, sensorNumber), ...
    'initiatedCountBySensor', zeros(1, sensorNumber), ...
    'nearExistingSuppressedCountBySensor', zeros(1, sensorNumber), ...
    'gateRejectedCountBySensor', zeros(1, sensorNumber), ...
    'mdaRejectedCountBySensor', zeros(1, sensorNumber), ...
    'localTrackMatchCandidateCountBySensor', zeros(1, sensorNumber), ...
    'localTrackSwitchPenaltyCountBySensor', zeros(1, sensorNumber), ...
    'localTrackHardRejectCountBySensor', zeros(1, sensorNumber), ...
    'localTrackOwnershipRejectCountBySensor', zeros(1, sensorNumber), ...
    'gatedCandidateMask', false(1, 0), ...
    'inputSensorId', zeros(1, 0), ...
    'inputKind', {cell(1, 0)}, ...
    'inputLocalTrackId', zeros(1, 0), ...
    'inputSourceSensorReportIndex', zeros(1, 0), ...
    'inputSourceDetectionIndex', zeros(1, 0), ...
    'inputCandidateCount', zeros(1, 0), ...
    'inputBestCost', zeros(1, 0), ...
    'inputSecondBestCost', zeros(1, 0), ...
    'inputSelectedCost', zeros(1, 0), ...
    'inputAssignedTrackId', zeros(1, 0), ...
    'inputGateCandidateTrackId', {cell(1, 0)}, ...
    'inputGateCandidateCost', {cell(1, 0)}, ...
    'inputLocalTrackPointCount', zeros(1, 0), ...
    'inputLocalTrackWindowPointCount', zeros(1, 0), ...
    'inputLocalTrackInstantCost', zeros(1, 0), ...
    'inputLocalTrackWindowCost', zeros(1, 0), ...
    'inputLocalTrackFinalCost', zeros(1, 0), ...
    'inputLocalTrackDecision', {cell(1, 0)}, ...
    'mda', empty_mda_diagnostic());
end

function diagnostic = empty_local_track_window_diagnostic( ...
        measurementNumber)
diagnostic = struct( ...
    'pointCount', zeros(1, measurementNumber), ...
    'windowPointCount', zeros(1, measurementNumber), ...
    'instantCost', nan(1, measurementNumber), ...
    'windowCost', nan(1, measurementNumber), ...
    'finalCost', nan(1, measurementNumber), ...
    'forcedTrackIndex', zeros(1, measurementNumber), ...
    'decision', {repmat({''}, 1, measurementNumber)});
end

function association = capture_local_track_window_diagnostics( ...
        association, window, currentSourceIndex, inputNumber)
association.inputLocalTrackPointCount = zeros(1, inputNumber);
association.inputLocalTrackWindowPointCount = zeros(1, inputNumber);
association.inputLocalTrackInstantCost = nan(1, inputNumber);
association.inputLocalTrackWindowCost = nan(1, inputNumber);
association.inputLocalTrackFinalCost = nan(1, inputNumber);
association.inputLocalTrackDecision = repmat({''}, 1, inputNumber);
for activeIndex = 1:numel(currentSourceIndex)
    inputIndex = currentSourceIndex(activeIndex);
    if inputIndex <= 0 || inputIndex > inputNumber || ...
            activeIndex > numel(window.pointCount)
        continue;
    end
    association.inputLocalTrackPointCount(inputIndex) = ...
        window.pointCount(activeIndex);
    association.inputLocalTrackWindowPointCount(inputIndex) = ...
        window.windowPointCount(activeIndex);
    association.inputLocalTrackInstantCost(inputIndex) = ...
        window.instantCost(activeIndex);
    association.inputLocalTrackWindowCost(inputIndex) = ...
        window.windowCost(activeIndex);
    association.inputLocalTrackFinalCost(inputIndex) = ...
        window.finalCost(activeIndex);
    association.inputLocalTrackDecision{inputIndex} = ...
        window.decision{activeIndex};
end
end

function diagnostic = capture_input_gate_diagnostics(diagnostic, ...
        inputMeasurements, activeMeasurements, currentSourceIndex, ...
        costMatrix, hardTarget, trackBank, config)
inputNumber = numel(inputMeasurements);
diagnostic.inputSensorId = zeros(1, inputNumber);
diagnostic.inputKind = cell(1, inputNumber);
diagnostic.inputLocalTrackId = zeros(1, inputNumber);
diagnostic.inputSourceSensorReportIndex = zeros(1, inputNumber);
diagnostic.inputSourceDetectionIndex = zeros(1, inputNumber);
diagnostic.inputCandidateCount = zeros(1, inputNumber);
diagnostic.inputBestCost = nan(1, inputNumber);
diagnostic.inputSecondBestCost = nan(1, inputNumber);
diagnostic.inputSelectedCost = nan(1, inputNumber);
diagnostic.inputAssignedTrackId = zeros(1, inputNumber);
diagnostic.inputGateCandidateTrackId = cell(1, inputNumber);
diagnostic.inputGateCandidateCost = cell(1, inputNumber);
for inputIndex = 1:inputNumber
    measurement = inputMeasurements(inputIndex);
    diagnostic.inputSensorId(inputIndex) = measurement.sensorId;
    diagnostic.inputKind{inputIndex} = measurement.kind;
    diagnostic.inputLocalTrackId(inputIndex) = measurement.trackId;
    diagnostic.inputSourceSensorReportIndex(inputIndex) = ...
        measurement.sourceSensorReportIndex;
    diagnostic.inputSourceDetectionIndex(inputIndex) = ...
        measurement.sourceDetectionIndex;
end
if isempty(costMatrix)
    return;
end
captureDetail = config_value(config, 'associationAnalysisEnabled', true) && ...
    config_value(config, 'associationAnalysisCaptureDetail', false);
trackId = zeros(1, numel(trackBank));
if ~isempty(trackBank)
    trackId = [trackBank.trackId];
end
for activeIndex = 1:numel(activeMeasurements)
    inputIndex = currentSourceIndex(activeIndex);
    if inputIndex <= 0 || inputIndex > inputNumber || ...
            activeIndex > size(costMatrix, 2)
        continue;
    end
    candidateIndex = find(isfinite(costMatrix(:, activeIndex)));
    candidateCost = costMatrix(candidateIndex, activeIndex);
    diagnostic.inputCandidateCount(inputIndex) = numel(candidateIndex);
    if ~isempty(candidateCost)
        sortedCost = sort(candidateCost, 'ascend');
        diagnostic.inputBestCost(inputIndex) = sortedCost(1);
        if numel(sortedCost) >= 2
            diagnostic.inputSecondBestCost(inputIndex) = sortedCost(2);
        end
    end
    selectedTrackIndex = 0;
    if activeIndex <= numel(hardTarget)
        selectedTrackIndex = hardTarget(activeIndex);
    end
    if selectedTrackIndex > 0 && ...
            selectedTrackIndex <= size(costMatrix, 1)
        diagnostic.inputSelectedCost(inputIndex) = ...
            costMatrix(selectedTrackIndex, activeIndex);
    end
    if captureDetail
        diagnostic.inputGateCandidateTrackId{inputIndex} = ...
            trackId(candidateIndex);
        diagnostic.inputGateCandidateCost{inputIndex} = candidateCost(:)';
    end
end
end

function diagnostic = empty_mda_diagnostic()
clusterTemplate = mda_cluster_template();
diagnostic = struct( ...
    'captured', false, ...
    'candidatePairCount', 0, ...
    'clusterCount', 0, ...
    'maximumTrackClusterSize', 0, ...
    'maximumMeasurementClusterSize', 0, ...
    'clusters', repmat(clusterTemplate, 0, 1));
end

function cluster = mda_cluster_template()
cluster = struct( ...
    'clusterIndex', 0, ...
    'solver', '', ...
    'trackId', zeros(1, 0), ...
    'measurementIndex', zeros(1, 0), ...
    'measurementSensorId', zeros(1, 0), ...
    'measurementTime', zeros(1, 0), ...
    'measurementKind', {cell(1, 0)}, ...
    'measurementLocalTrackId', zeros(1, 0), ...
    'measurementSourceSensorReportIndex', zeros(1, 0), ...
    'measurementSourceDetectionIndex', zeros(1, 0), ...
    'candidateMask', false(0, 0), ...
    'costMatrix', zeros(0, 0), ...
    'trackTuple', {cell(1, 0)});
end

function count = count_measurements_by_sensor(measurements, sensorNumber)
if isempty(measurements)
    count = zeros(1, sensorNumber);
    return;
end
count = count_boolean_by_sensor([measurements.sensorId], ...
    true(1, numel(measurements)), sensorNumber);
end

function count = count_candidate_measurements_by_sensor(costMatrix, sensorId, sensorNumber)
candidateMask = any(isfinite(costMatrix), 1);
count = count_boolean_by_sensor(sensorId, candidateMask, sensorNumber);
end

function count = count_boolean_by_sensor(sensorId, mask, sensorNumber)
count = zeros(1, sensorNumber);
for sensorIndex = 1:sensorNumber
    count(sensorIndex) = sum(sensorId == sensorIndex & mask);
end
end

function track = register_existing_track_lifecycle(track, measurements, ...
    currentTime, config)
positionMask = arrayfun(@is_position_capable_measurement, measurements);
if ~any(positionMask)
    % 方位类量测只能辅助更新，不能单独续航、累计确认命中或清零丢失计数。
    % 高频EOIR自身不制造失配；但若本帧已绑定的全位置传感器确实采样
    % 却没有关联成功，仍按该低频传感器的节奏累计一次miss，防止EOIR
    % 变相续航。
    track = update_radar_eoir_joint_confirmation(track, measurements, ...
        currentTime, config);
    if config_value(config, 'countMissThisFrame', true) && ...
            platform_track_miss_due(track, config)
        track.missCount = track.missCount + 1;
    end
    return;
end

maximumGap = config_value(config, ...
    'kinematicConfirmationMaximumGapSecond', 1.5);
if ~isfinite(track.confirmationStartTime)
    track.confirmationStartTime = currentTime;
end
if isfinite(track.lastKinematicTime) && ...
        currentTime - track.lastKinematicTime > 1e-9 && ...
        currentTime - track.lastKinematicTime <= maximumGap
    track.consecutiveKinematicHitCount = ...
        track.consecutiveKinematicHitCount + 1;
elseif ~isfinite(track.lastKinematicTime) || ...
        currentTime - track.lastKinematicTime > 1e-9
    track.consecutiveKinematicHitCount = 1;
    track.confirmationStartTime = currentTime;
end
track.kinematicHitCount = track.kinematicHitCount + 1;
track.hitCount = track.kinematicHitCount;
track.lastKinematicTime = currentTime;
track.missCount = 0;
track = append_kinematic_history(track, currentTime, track.state(1:3));

if track.radarBootstrapActive
    track = update_radar_bootstrap_velocity(track, config);
elseif any(arrayfun(@has_direct_velocity_measurement, measurements(positionMask)))
    track.velocityInitialized = true;
elseif ~track.velocityInitialized
    track = estimate_initial_velocity_from_history(track, config);
end
track = update_radar_eoir_joint_confirmation(track, measurements, ...
    currentTime, config);
track = update_confirmation_state(track, config);
end

function track = refresh_same_frame_lifecycle(track, measurement, ...
    currentTime, config)
if ~is_position_capable_measurement(measurement)
    return;
end
% 同一仿真帧的多传感器量测只算一次时间命中，但用融合后位置刷新历史点。
track = append_kinematic_history(track, currentTime, track.state(1:3));
if track.radarBootstrapActive
    track = update_radar_bootstrap_velocity(track, config);
elseif has_direct_velocity_measurement(measurement)
    track.velocityInitialized = true;
elseif ~track.velocityInitialized && track.kinematicHistoryCount >= 2
    track = estimate_initial_velocity_from_history(track, config);
end
track = update_confirmation_state(track, config);
end

function track = append_kinematic_history(track, currentTime, position)
historyCapacity = size(track.kinematicPositionHistory, 2);
if historyCapacity <= 0
    return;
end
count = min(track.kinematicHistoryCount, historyCapacity);
if count > 0 && ...
        abs(track.kinematicTimeHistory(count) - currentTime) <= 1e-9
    track.kinematicPositionHistory(:, count) = position(:);
    return;
end
if count < historyCapacity
    count = count + 1;
else
    track.kinematicTimeHistory(1:end-1) = ...
        track.kinematicTimeHistory(2:end);
    track.kinematicPositionHistory(:, 1:end-1) = ...
        track.kinematicPositionHistory(:, 2:end);
end
track.kinematicTimeHistory(count) = currentTime;
track.kinematicPositionHistory(:, count) = position(:);
track.kinematicHistoryCount = count;
end

function track = estimate_initial_velocity_from_history(track, config)
count = track.kinematicHistoryCount;
if count < 2
    return;
end
time = track.kinematicTimeHistory(1:count);
position = track.kinematicPositionHistory(:, 1:count);
valid = isfinite(time) & all(isfinite(position), 1);
time = time(valid);
position = position(:, valid);
if track.radarBootstrapActive && ~isempty(time)
    % 起批初段包含“首个高噪声雷达点向EOIR角度约束收敛”的校正瞬态。
    % 若把这段状态校正当成真实位移，三维速度会出现伪切向分量。
    % 总观测跨度满足门限后，速度只拟合最近的稳定尾窗。
    fitWindowSecond = config_value(config, ...
        'radarBootstrapVelocityFitWindowSecond', 2.4);
    if ~isfinite(fitWindowSecond) || fitWindowSecond <= 0
        fitWindowSecond = 2.4;
    end
    tailMask = time >= max(time) - fitWindowSecond - 1e-9;
    if sum(tailMask) >= 2
        time = time(tailMask);
        position = position(:, tailMask);
    end
end
if numel(time) < 2 || max(time) - min(time) <= 1e-6
    return;
end
centeredTime = time - mean(time);
denominator = sum(centeredTime.^2);
if denominator <= eps
    return;
end
estimatedVelocity = position * centeredTime' / denominator;
estimatedSpeed = norm(estimatedVelocity);
if track.radarBootstrapActive
    bootstrapMaximumSpeed = config_value(config, ...
        'radarBootstrapMaximumFitSpeedMeterPerSecond', 800);
    if ~isfinite(bootstrapMaximumSpeed) || bootstrapMaximumSpeed <= 0
        bootstrapMaximumSpeed = 800;
    end
    if ~isfinite(estimatedSpeed) || estimatedSpeed > bootstrapMaximumSpeed
        track.velocityInitialized = false;
        return;
    end
end
maximumSpeed = config_value(config, ...
    'maximumInitialSpeedMeterPerSecond', 1500);
if isfinite(maximumSpeed) && maximumSpeed > 0 && ...
        estimatedSpeed > maximumSpeed
    estimatedVelocity = estimatedVelocity * maximumSpeed / estimatedSpeed;
end
blend = config_value(config, 'initialVelocityBlend', 0.7);
blend = min(max(blend, 0), 1);
track.state(4:6) = (1 - blend) * track.state(4:6) + ...
    blend * estimatedVelocity;
track.velocityInitialized = all(isfinite(track.state(4:6)));
end

function track = initialize_radar_bootstrap(track, measurement, config)
% 单帧 radar4d 只能可靠给出位置和径向速度，不能据此固定三维速度。
if ~strcmp(measurement.kind, 'radar4d')
    return;
end
velocitySigma = config_value(config, 'radarBootstrapVelocitySigma', 600);
if ~isfinite(velocitySigma) || velocitySigma <= 0
    velocitySigma = 600;
end
track.radarBootstrapActive = true;
track.velocityInitialized = false;
track.covariance(1:3, 4:6) = zeros(3);
track.covariance(4:6, 1:3) = zeros(3);
track.covariance(4:6, 4:6) = eye(3) * velocitySigma^2;
end

function track = update_radar_bootstrap_velocity(track, config)
requiredHitCount = config_value(config, ...
    'radarBootstrapPositionHitCount', 5);
if ~isfinite(requiredHitCount) || requiredHitCount < 2
    requiredHitCount = 5;
end
requiredHitCount = round(requiredHitCount);
if track.consecutiveKinematicHitCount < requiredHitCount || ...
        track.kinematicHistoryCount < requiredHitCount
    track.velocityInitialized = false;
    return;
end
minimumSpan = config_value(config, ...
    'radarBootstrapMinimumSpanSecond', 3.0);
if radar_bootstrap_time_span(track) < minimumSpan - 1e-9
    track.velocityInitialized = false;
    return;
end
track = estimate_initial_velocity_from_history(track, config);
track = finish_radar_bootstrap_if_ready(track, config);
end

function track = finish_radar_bootstrap_if_ready(track, config)
if ~track.radarBootstrapActive
    return;
end
requiredHitCount = config_value(config, ...
    'radarBootstrapPositionHitCount', 5);
if ~isfinite(requiredHitCount) || requiredHitCount < 2
    requiredHitCount = 5;
end
requiredHitCount = round(requiredHitCount);
if track.consecutiveKinematicHitCount < requiredHitCount || ...
        track.kinematicHistoryCount < requiredHitCount || ...
        ~track.velocityInitialized || any(~isfinite(track.state(4:6)))
    track.velocityInitialized = false;
    return;
end
minimumSpan = config_value(config, ...
    'radarBootstrapMinimumSpanSecond', 3.0);
if radar_bootstrap_time_span(track) < minimumSpan - 1e-9
    track.velocityInitialized = false;
    return;
end
completedVelocitySigma = config_value(config, ...
    'radarBootstrapCompletedVelocitySigma', 300);
if ~isfinite(completedVelocitySigma) || completedVelocitySigma <= 0
    completedVelocitySigma = 300;
end
track.covariance(1:3, 4:6) = zeros(3);
track.covariance(4:6, 1:3) = zeros(3);
track.covariance(4:6, 4:6) = ...
    eye(3) * completedVelocitySigma^2;
track.radarBootstrapActive = false;
track.velocityInitialized = true;
end

function spanSecond = radar_bootstrap_time_span(track)
count = min(track.kinematicHistoryCount, ...
    numel(track.kinematicTimeHistory));
if count < 2
    spanSecond = 0;
    return;
end
time = track.kinematicTimeHistory(1:count);
time = time(isfinite(time));
if numel(time) < 2
    spanSecond = 0;
else
    spanSecond = max(time) - min(time);
end
end

function track = update_radar_eoir_joint_confirmation(track, measurements, ...
        currentTime, config)
% 仅把“同一雷达帧、同一航迹、雷达4D+EOIR双角度”作为联合确认命中。
% MDA 已保证报告在该帧内为一对一分配；EOIR模糊时已在联合门阶段剔除。
if ~config_value(config, 'radarEoirJointConfirmationEnabled', false) || ...
        ~config_value(config, 'radarTriggeredEoirConfirmationFrame', false) || ...
        is_adsb_direct_track(track, config)
    return;
end
hasRadar = any(arrayfun(@is_radar_measurement, measurements));
hasEoir = any(arrayfun(@is_eoir_bearing_measurement, measurements)) || ...
    any(arrayfun(@is_joint_radar_eoir_measurement, measurements));
if ~(hasRadar && hasEoir)
    track.consecutiveRadarEoirJointHitCount = 0;
    track.radarEoirJointConfirmationStartTime = NaN;
    return;
end
maximumGap = config_value(config, ...
    'radarEoirJointConfirmationMaximumGapSecond', 0.5);
if isfinite(track.lastRadarEoirJointTime) && ...
        currentTime - track.lastRadarEoirJointTime > 1e-9 && ...
        currentTime - track.lastRadarEoirJointTime <= maximumGap
    track.consecutiveRadarEoirJointHitCount = ...
        track.consecutiveRadarEoirJointHitCount + 1;
else
    track.consecutiveRadarEoirJointHitCount = 1;
    track.radarEoirJointConfirmationStartTime = currentTime;
end
track.radarEoirJointHitCount = track.radarEoirJointHitCount + 1;
track.lastRadarEoirJointTime = currentTime;
if ~isfinite(track.radarEoirJointConfirmationStartTime)
    track.radarEoirJointConfirmationStartTime = currentTime;
end
end

function track = update_confirmation_state(track, config)
requiredHitCount = config_value(config, ...
    'confirmationKinematicHitCount', ...
    config_value(config, 'confirmationHitCount', 3));
minimumDurationSecond = config_value(config, ...
    'confirmationMinimumDurationSecond', 2.0);
confirmationDurationSecond = track.lastKinematicTime - ...
    track.confirmationStartTime;
jointConfirmationReady = true;
if config_value(config, 'radarEoirJointConfirmationEnabled', false) && ...
        ~is_adsb_direct_track(track, config)
    jointRequiredHitCount = config_value(config, ...
        'radarEoirJointConfirmationHitCount', 3);
    jointMinimumDurationSecond = config_value(config, ...
        'radarEoirJointConfirmationMinimumDurationSecond', 0.5);
    jointDurationSecond = track.lastRadarEoirJointTime - ...
        track.radarEoirJointConfirmationStartTime;
    jointConfirmationReady = ...
        track.consecutiveRadarEoirJointHitCount >= jointRequiredHitCount && ...
        isfinite(jointDurationSecond) && ...
        jointDurationSecond >= jointMinimumDurationSecond - 1e-9;
end
track.confirmed = track.confirmed || ...
    (track.consecutiveKinematicHitCount >= requiredHitCount && ...
    track.velocityInitialized && isfinite(confirmationDurationSecond) && ...
    confirmationDurationSecond >= minimumDurationSecond - 1e-9 && ...
    jointConfirmationReady);
end

function tf = is_position_capable_measurement(measurement)
tf = any(strcmp(measurement.kind, {'radar4d', 'range_az_el3d', ...
    'position3d', 'geodetic3d', 'state6d'}));
end

function tf = has_direct_velocity_measurement(measurement)
tf = strcmp(measurement.kind, 'state6d');
end

function [trackBank, assignedTrackId] = merge_duplicate_identifiers(trackBank, assignedTrackId)
identifierList = [trackBank.targetIdentifier];
uniqueIdentifier = unique(identifierList(identifierList > 0));
removeMask = false(1, numel(trackBank));
for identifier = uniqueIdentifier
    candidate = find(identifierList == identifier & ~removeMask);
    if numel(candidate) <= 1
        continue;
    end
    directCandidate = candidate(arrayfun(@(index) ...
        is_adsb_direct_track(trackBank(index), struct( ...
        'adsbDirectTrackEnabled', true)), candidate));
    if ~isempty(directCandidate)
        covarianceTrace = arrayfun(@(index) trace( ...
            trackBank(index).covariance(1:3, 1:3)), directCandidate);
        [~, bestDirect] = min(covarianceTrace);
        keepIndex = directCandidate(bestDirect);
        order = [find(candidate == keepIndex, 1), ...
            find(candidate ~= keepIndex)'];
    else
        score = zeros(numel(candidate), 3);
        for q = 1:numel(candidate)
            current = trackBank(candidate(q));
            score(q, :) = [-double(current.confirmed), -current.hitCount, ...
                trace(current.covariance(1:3, 1:3))];
        end
        [~, order] = sortrows(score, [1, 2, 3]);
        keepIndex = candidate(order(1));
    end
    for q = 2:numel(order)
        removeIndex = candidate(order(q));
        removedId = trackBank(removeIndex).trackId;
        assignedTrackId(assignedTrackId == removedId) = ...
            trackBank(keepIndex).trackId;
        trackBank(keepIndex) = merge_source_track_bindings( ...
            trackBank(keepIndex), trackBank(removeIndex));
        trackBank(keepIndex).sensorAttrs = merge_sensor_attrs( ...
            trackBank(keepIndex).sensorAttrs, ...
            trackBank(removeIndex).sensorAttrs);
        trackBank(keepIndex).confirmed = trackBank(keepIndex).confirmed || ...
            trackBank(removeIndex).confirmed;
        trackBank(keepIndex).hitCount = max( ...
            trackBank(keepIndex).hitCount, trackBank(removeIndex).hitCount);
        trackBank(keepIndex).kinematicHitCount = max( ...
            trackBank(keepIndex).kinematicHitCount, ...
            trackBank(removeIndex).kinematicHitCount);
        trackBank(keepIndex).consecutiveKinematicHitCount = max( ...
            trackBank(keepIndex).consecutiveKinematicHitCount, ...
            trackBank(removeIndex).consecutiveKinematicHitCount);
        trackBank(keepIndex).velocityInitialized = ...
            trackBank(keepIndex).velocityInitialized || ...
            trackBank(removeIndex).velocityInitialized;
        trackBank(keepIndex).adsbDirectTrack = ...
            trackBank(keepIndex).adsbDirectTrack || ...
            trackBank(removeIndex).adsbDirectTrack;
        trackBank(keepIndex).quality = max( ...
            trackBank(keepIndex).quality, trackBank(removeIndex).quality);
        removeMask(removeIndex) = true;
    end
end
trackBank(removeMask) = [];
end

function primary = merge_source_track_bindings(primary, secondary)
sensorNumber = min(numel(primary.sourceTrackId), ...
    numel(secondary.sourceTrackId));
for sensorId = 1:sensorNumber
    primaryId = primary.sourceTrackId(sensorId);
    secondaryId = secondary.sourceTrackId(sensorId);
    if ~is_valid_local_track_id(primaryId) && ...
            is_valid_local_track_id(secondaryId)
        primary.sourceTrackId(sensorId) = secondaryId;
        primary.sourceTrackLastTime(sensorId) = ...
            secondary.sourceTrackLastTime(sensorId);
        primary.sourceTrackBindCount(sensorId) = ...
            secondary.sourceTrackBindCount(sensorId);
    elseif primaryId == secondaryId && is_valid_local_track_id(primaryId)
        primary.sourceTrackLastTime(sensorId) = max( ...
            primary.sourceTrackLastTime(sensorId), ...
            secondary.sourceTrackLastTime(sensorId));
        primary.sourceTrackBindCount(sensorId) = max( ...
            primary.sourceTrackBindCount(sensorId), ...
            secondary.sourceTrackBindCount(sensorId));
    end
end
primary = merge_recognition_source_track_bindings(primary, secondary);
end

function primary = merge_recognition_source_track_bindings(primary, secondary)
if ~isfield(primary, 'recognitionSourceTrackId') || ...
        ~isfield(secondary, 'recognitionSourceTrackId')
    return;
end
sensorNumber = min(numel(primary.recognitionSourceTrackId), ...
    numel(secondary.recognitionSourceTrackId));
for sensorId = 1:sensorNumber
    primaryId = primary.recognitionSourceTrackId(sensorId);
    secondaryId = secondary.recognitionSourceTrackId(sensorId);
    primaryTime = primary.recognitionSourceTrackLastTime(sensorId);
    secondaryTime = secondary.recognitionSourceTrackLastTime(sensorId);
    if ~is_valid_local_track_id(primaryId) || ...
            (is_valid_local_track_id(secondaryId) && ...
            (~isfinite(primaryTime) || ...
            (isfinite(secondaryTime) && secondaryTime > primaryTime)))
        primary.recognitionSourceTrackId(sensorId) = secondaryId;
        primary.recognitionSourceTrackLastTime(sensorId) = secondaryTime;
        primary.recognitionSourceTrackBindCount(sensorId) = ...
            secondary.recognitionSourceTrackBindCount(sensorId);
    elseif primaryId == secondaryId && is_valid_local_track_id(primaryId)
        primary.recognitionSourceTrackLastTime(sensorId) = max( ...
            primaryTime, secondaryTime);
        primary.recognitionSourceTrackBindCount(sensorId) = max( ...
            primary.recognitionSourceTrackBindCount(sensorId), ...
            secondary.recognitionSourceTrackBindCount(sensorId));
    end
end
end

function [cache, cachedMeasurements, cachedSourceIndex] = ...
    prepare_low_dimensional_measurement_cache(cache, currentTime, config)
cachedMeasurements = repmat(native_measurement_template(), 0, 1);
cachedSourceIndex = zeros(1, 0);
if isempty(cache) || config_value(config, 'lowDimCacheEnabled', true) == false
    cache = repmat(native_measurement_template(), 0, 1);
    return;
end
maximumAge = config_value(config, 'lowDimCacheMaximumAgeSecond', 2.0);
age = currentTime - [cache.time];
valid = isfinite(age) & age >= -1e-9 & age <= maximumAge;
cache = cache(valid);
if ~isempty(cache)
    bearingOnly = arrayfun(@is_bearing_only_measurement, cache);
    cache = cache(~bearingOnly);
end

if isempty(cache)
    return;
end
ageScale = max(config_value(config, 'lowDimCacheAgeScaleSecond', 1.0), 1e-6);
for index = 1:numel(cache)
    measurement = cache(index);
    ageFactor = max(currentTime - measurement.time, 0);
    inflation = (1 + ageFactor / ageScale)^2;
    measurement.R = measurement.R * inflation;
    measurement.quality = max(0.02, measurement.quality / sqrt(inflation));
    cachedMeasurements(end + 1, 1) = measurement; %#ok<AGROW>
    cachedSourceIndex(end + 1) = index; %#ok<AGROW>
end
end

function cache = update_low_dimensional_measurement_cache(cache, measurements, ...
    currentSourceIndex, cacheSourceIndex, assignedTrackId, currentTime, config)
if config_value(config, 'lowDimCacheEnabled', true) == false
    cache = repmat(native_measurement_template(), 0, 1);
    return;
end
if ~isempty(cache)
    removeMask = false(1, numel(cache));
    for index = 1:numel(measurements)
        cacheIndex = cacheSourceIndex(index);
        if cacheIndex > 0 && cacheIndex <= numel(cache) && ...
                assignedTrackId(index) > 0
            removeMask(cacheIndex) = true;
        end
    end
    cache(removeMask) = [];
end

for index = 1:numel(measurements)
    if currentSourceIndex(index) <= 0 || assignedTrackId(index) > 0
        continue;
    end
    measurement = measurements(index);
    if is_bearing_only_measurement(measurement)
        continue;
    end
    if ~is_low_dimensional_measurement(measurement)
        continue;
    end
    if currentTime - measurement.time < -1e-9
        continue;
    end
    if ~is_duplicate_cached_measurement(cache, measurement)
        cache(end + 1, 1) = measurement; %#ok<AGROW>
    end
end

maximumAge = config_value(config, 'lowDimCacheMaximumAgeSecond', 2.0);
if ~isempty(cache)
    age = currentTime - [cache.time];
    cache = cache(isfinite(age) & age >= -1e-9 & age <= maximumAge);
end
maximumCount = config_value(config, 'lowDimCacheMaximumCount', 200);
if numel(cache) > maximumCount
    [~, order] = sort([cache.time], 'ascend');
    cache = cache(order(end - maximumCount + 1:end));
end
end

function duplicate = is_duplicate_cached_measurement(cache, measurement)
duplicate = false;
for index = 1:numel(cache)
    cachedSensorId = cache(index).sensorId;
    measurementSensorId = measurement.sensorId;
    cachedTime = cache(index).time;
    measurementTime = measurement.time;
    % 缓存条目必须保持单条量测的标量元数据；异常条目不能参与
    % &&/|| 判定，也不能阻止后续有效低维量测写入缓存。
    if ~isscalar(cachedSensorId) || ~isscalar(measurementSensorId) || ...
            ~isscalar(cachedTime) || ~isscalar(measurementTime) || ...
            cachedSensorId ~= measurementSensorId || ...
            ~strcmp(cache(index).kind, measurement.kind) || ...
            abs(cachedTime - measurementTime) > 1e-9 || ...
            numel(cache(index).z) ~= numel(measurement.z)
        continue;
    end
    if norm(cache(index).z(:) - measurement.z(:)) <= 1e-9
        duplicate = true;
        return;
    end
end
end

function sameFrameTrack = find_same_frame_new_track(trackBank, ...
    sameFrameNewTrackIndex, measurement, sensorConfig, config)
sameFrameTrack = 0;
if isempty(trackBank) || isempty(sameFrameNewTrackIndex)
    return;
end
candidate = zeros(1, 0);
sensorId = measurement.sensorId;
for index = sameFrameNewTrackIndex
    if index < 1 || index > numel(trackBank)
        continue;
    end
    if sensorId <= numel(trackBank(index).sourceTrackId) && ...
            trackBank(index).sourceTrackId(sensorId) > 0
        continue;
    end
    candidate(end + 1) = index; %#ok<AGROW>
end
if isempty(candidate)
    return;
end
candidateCost = build_native_measurement_cost(trackBank(candidate), ...
    measurement, sensorConfig, config);
[bestCost, bestPosition] = min(candidateCost(:, 1));
if isfinite(bestCost)
    sameFrameTrack = candidate(bestPosition);
end
end

function sameFrameTrack = find_unique_same_frame_new_track(trackBank, ...
        sameFrameNewTrackIndex, measurement, sensorConfig, config)
sameFrameTrack = 0;
if isempty(trackBank) || isempty(sameFrameNewTrackIndex)
    return;
end
candidate = sameFrameNewTrackIndex( ...
    sameFrameNewTrackIndex >= 1 & ...
    sameFrameNewTrackIndex <= numel(trackBank));
if isempty(candidate)
    return;
end
candidateCost = build_native_measurement_cost( ...
    trackBank(candidate), measurement, sensorConfig, config);
validPosition = find(isfinite(candidateCost(:, 1)));
if numel(validPosition) == 1
    sameFrameTrack = candidate(validPosition);
end
end

function tf = is_near_existing_track(trackBank, trackNumberBeforeInitiation, ...
    measurement, sensorConfig, config)
tf = false;
if trackNumberBeforeInitiation <= 0 || isempty(trackBank)
    return;
end
existingIndex = 1:min(trackNumberBeforeInitiation, numel(trackBank));
looseConfig = config;
looseConfig.gateThreshold = config_value(config, ...
    'secondaryGateThreshold', max(config.gateThreshold, 100));
candidateCost = build_native_measurement_cost(trackBank(existingIndex), ...
    measurement, sensorConfig, looseConfig);
tf = any(isfinite(candidateCost(:, 1)));
end

function [associationWeight, hardTarget] = ...
        attach_unique_tentative_radar_tracklets(associationWeight, hardTarget, ...
        trackBank, measurements, sensorConfig, config)
% 暂态阶段优先保持雷达时间连续性：当原生MDA未选择雷达量测，且该量测
% 在距离/方位/俯仰三维门内只对应一条已有雷达暂态航迹时，补上该关联。
% 径向速度不参与此处的续接门，仅在后续EKF更新中以已设定方差参与。
if ~config_value(config, 'tentativeRadarTrackletEnabled', true) || ...
        isempty(trackBank) || isempty(measurements)
    return;
end
maximumActiveTrack = config_value(config, ...
    'tentativeRadarTrackletMaximumActiveTrack', 6);
if isfinite(maximumActiveTrack) && maximumActiveTrack >= 0 && ...
        numel(trackBank) > maximumActiveTrack
    return;
end
radarSensorId = config_value(config, 'radarSensorId', 1);
radarMeasurementIndex = find(arrayfun(@(measurement) ...
    strcmp(measurement.kind, 'radar4d') && ...
    measurement.sensorId == radarSensorId, measurements));
for measurementIndex = radarMeasurementIndex(:)'
    if hardTarget(measurementIndex) > 0
        continue;
    end
    tentativeMask = ~reshape([trackBank.confirmed], 1, []);
    radarSourceMask = arrayfun(@(track) ...
        radarSensorId <= numel(track.sourceTrackId) && ...
        track.sourceTrackId(radarSensorId) > 0, trackBank(:))';
    candidate = find(tentativeMask & radarSourceMask);
    if isempty(candidate)
        continue;
    end
    candidateCost = tentative_radar_position_cost(trackBank(candidate), ...
        measurements(measurementIndex), sensorConfig, config);
    validMask = isfinite(candidateCost);
    candidate = candidate(validMask);
    candidateCost = candidateCost(validMask);
    if isempty(candidate)
        continue;
    end
    % 同一扫描内一条暂态航迹至多接收一条雷达量测，不能跨目标叠加更新。
    radarUsedByTrack = any(associationWeight(:, radarMeasurementIndex) > 0, 2);
    availableMask = ~radarUsedByTrack(candidate);
    candidate = candidate(availableMask);
    candidateCost = candidateCost(availableMask);
    if isempty(candidate)
        continue;
    end
    if config_value(config, ...
            'tentativeRadarTrackletRequireUniqueCandidate', true) && ...
            numel(candidate) ~= 1
        % 不可分辨时保持模糊，本帧不以贪心最小代价强行续接。
        continue;
    end
    % 仅在MDA未选中该雷达量测时回退。优先续接已积累更多连续雷达
    % 命中的航迹段，再在同等连续性下选原生位置创新最小者，避免同一
    % 目标在若干相近暂态分支之间跳转而永远达不到确认时长。
    continuity = [trackBank(candidate).consecutiveKinematicHitCount]';
    [~, order] = sortrows([-continuity, candidateCost(:)], [1, 2]);
    trackIndex = candidate(order(1));
    associationWeight(trackIndex, measurementIndex) = 1;
    hardTarget(measurementIndex) = trackIndex;
end
end

function cost = tentative_radar_position_cost(trackBank, measurement, ...
        sensorConfig, config)
cost = inf(numel(trackBank), 1);
if ~strcmp(measurement.kind, 'radar4d') || numel(measurement.z) < 3 || ...
        size(measurement.R, 1) < 3
    return;
end
gateThreshold = config_value(config, ...
    'tentativeRadarTrackletGateThreshold', config.gateThreshold);
for index = 1:numel(trackBank)
    track = trackBank(index);
    sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
    [predictedMeasurement, H] = native_measurement_model(track.state, ...
        measurement.kind, sensorPosition, sensorConfig);
    if numel(predictedMeasurement) < 3 || size(H, 1) < 3
        continue;
    end
    innovation = wrap_measurement_innovation( ...
        measurement.z(1:3) - predictedMeasurement(1:3), ...
        measurement.angleIndex(measurement.angleIndex <= 3));
    R = measurement.R(1:3, 1:3);
    [innovation, H, R] = normalize_measurement_system(innovation, ...
        H(1:3, :), R);
    S = H * track.covariance * H' + R;
    nis = innovation' * robust_symmetric_solve(S, innovation);
    if isfinite(nis) && nis <= gateThreshold
        cost(index) = nis;
    end
end
end

function tf = is_kinematic_seed_measurement(measurement)
tf = any(strcmp(measurement.kind, {'radar4d', 'range_az_el3d', ...
    'position3d', 'geodetic3d', 'state6d'}));
end

function tf = is_low_dimensional_measurement(measurement)
tf = any(strcmp(measurement.kind, {'bearing2d', 'azimuth1d', ...
    'range_azimuth2d'}));
end

function costMatrix = block_bearing_only_updates_on_tentative_tracks( ...
        costMatrix, trackBank, measurements, config)
if isempty(costMatrix) || isempty(trackBank) || isempty(measurements)
    return;
end
if ~config_value(config, 'bearingAdmissionEnforced', true)
    return;
end
eligibleMask = arrayfun(@(track) low_dimensional_admission_ready( ...
    track, config), trackBank);
if config_value(config, 'lowDimOnlyPass', false)
    eligibleMask = eligibleMask & [trackBank.updatedThisFrame];
end
for measurementIndex = 1:numel(measurements)
    if is_bearing_only_measurement(measurements(measurementIndex))
        costMatrix(~eligibleMask, measurementIndex) = inf;
        candidate = find(isfinite(costMatrix(:, measurementIndex)));
        if numel(candidate) ~= 1
            costMatrix(:, measurementIndex) = inf;
        end
    end
end
end

function costMatrix = apply_radar_triggered_eoir_joint_gate( ...
        costMatrix, trackBank, measurements, config)
% 雷达触发的联合关联：EOIR 只保留给同一航迹存在雷达候选的情况。
% 精确的方位/俯仰残差随后由MDA联合元组代价计算，避免EOIR脱离距离
% 约束独立选中航迹。
if config_value(config, 'eoirStandaloneMdaEnabled', true) || ...
        ~config_value(config, 'radarTriggeredEoirActive', false) || ...
        isempty(costMatrix) || isempty(trackBank) || isempty(measurements)
    return;
end
radarIndex = find(arrayfun(@is_radar_measurement, measurements));
eoirIndex = find(arrayfun(@is_eoir_bearing_measurement, measurements));
if isempty(radarIndex) || isempty(eoirIndex)
    return;
end
radarCandidateTrack = any(isfinite(costMatrix(:, radarIndex)), 2);
costMatrix(~radarCandidateTrack, eoirIndex) = inf;
ambiguityMargin = config_value(config, ...
    'radarTriggeredEoirAmbiguityMargin', 4);
for measurementIndex = eoirIndex(:)'
    candidateCost = sort(costMatrix(isfinite(costMatrix(:, measurementIndex)), ...
        measurementIndex), 'ascend');
    if numel(candidateCost) >= 2 && ...
            candidateCost(2) - candidateCost(1) < ambiguityMargin
        % 高精度EOIR仍无法区分两个预测航迹时，不把它伪装成确定约束。
        costMatrix(:, measurementIndex) = inf;
    end
end
end

function [associationWeight, hardTarget] = ...
        enforce_radar_triggered_eoir_joint_assignment( ...
        associationWeight, hardTarget, measurements, config)
% 防御性边界：即使后续关联器实现变化，EOIR 也不得脱离同轨雷达
% 分配而单独更新。
if config_value(config, 'eoirStandaloneMdaEnabled', true) || ...
        ~config_value(config, 'radarTriggeredEoirActive', false) || ...
        isempty(associationWeight) || isempty(measurements)
    return;
end
radarIndex = find(arrayfun(@is_radar_measurement, measurements));
eoirIndex = find(arrayfun(@is_eoir_bearing_measurement, measurements));
if isempty(radarIndex) || isempty(eoirIndex)
    return;
end
for trackIndex = 1:size(associationWeight, 1)
    if ~any(associationWeight(trackIndex, radarIndex) > 0.01)
        associationWeight(trackIndex, eoirIndex) = 0;
    end
end
for measurementIndex = eoirIndex(:)'
    assignedTrack = find(associationWeight(:, measurementIndex) > 0.01);
    if isempty(assignedTrack)
        hardTarget(measurementIndex) = 0;
    else
        hardTarget(measurementIndex) = assignedTrack(1);
    end
end
end

function tf = low_dimensional_admission_ready(track, config)
radarSensorId = config_value(config, 'radarSensorId', 1);
requiredHitCount = config_value(config, ...
    'bearingAdmissionMinimumRadarHitCount', 3);
minimumDurationSecond = config_value(config, ...
    'bearingAdmissionMinimumDurationSecond', 0.5);
velocitySigmaMaximum = config_vector(config, ...
    'bearingAdmissionVelocitySigmaMax', [250, 250, 180]);
if radarSensorId < 1 || radarSensorId > numel(track.sourceTrackId) || ...
        track.sourceTrackId(radarSensorId) <= 0 || ...
        track.consecutiveKinematicHitCount < requiredHitCount || ...
        ~track.velocityInitialized || ~isfinite(track.confirmationStartTime) || ...
        ~isfinite(track.lastKinematicTime) || ...
        track.lastKinematicTime - track.confirmationStartTime < ...
        minimumDurationSecond - 1e-9
    tf = false;
    return;
end
velocityCovariance = track.covariance(4:6, 4:6);
velocitySigma = sqrt(max(real(diag(velocityCovariance)), 0));
tf = all(isfinite(velocitySigma)) && ...
    all(velocitySigma(:)' <= velocitySigmaMaximum);
end

function tf = is_bearing_only_measurement(measurement)
tf = any(strcmp(measurement.kind, {'bearing2d', 'azimuth1d'}));
end

function tf = is_eoir_bearing_measurement(measurement)
tf = measurement.sensorId == 2 && strcmp(measurement.kind, 'bearing2d');
end

function tf = is_radar_measurement(measurement)
tf = measurement.sensorId == 1 && strcmp(measurement.kind, 'radar4d');
end

function tf = is_joint_radar_eoir_measurement(measurement)
tf = is_radar_measurement(measurement) && ...
    isfield(measurement, 'jointEoirFused') && ...
    isscalar(measurement.jointEoirFused) && ...
    logical(measurement.jointEoirFused);
end

function tf = is_tcas_measurement(measurement, config)
tcasSensorId = config_value(config, 'tcasSensorId', 5);
tf = strcmp(measurement.kind, 'range_az_el3d') && ...
    measurement.sensorId == tcasSensorId;
end

function value = config_value(config, fieldName, defaultValue)
if isstruct(config) && isfield(config, fieldName) && ~isempty(config.(fieldName))
    value = config.(fieldName);
else
    value = defaultValue;
end
end

function value = scalar_struct_value(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        isnumeric(data.(fieldName)) && isscalar(data.(fieldName)) && ...
        isfinite(data.(fieldName))
    value = double(data.(fieldName));
end
end

function value = config_vector_column(config, fieldName, defaultValue)
value = defaultValue(:);
if isstruct(config) && isfield(config, fieldName) && ...
        isnumeric(config.(fieldName)) && ...
        numel(config.(fieldName)) == numel(defaultValue) && ...
        all(isfinite(config.(fieldName)(:)))
    value = double(config.(fieldName)(:));
end
end

function index = find_platform_local_track_entry( ...
        localTrackBank, sensorId, localTrackId)
index = 0;
if isempty(localTrackBank) || ~isfinite(localTrackId) || ...
        localTrackId <= 0
    return;
end
candidate = find([localTrackBank.sensorId] == sensorId & ...
    [localTrackBank.localTrackId] == localTrackId, 1, 'first');
if ~isempty(candidate)
    index = candidate;
end
end

function tf = platform_track_miss_due(track, config)
% 仅当该航迹已绑定的全维传感器实际采样时累计一次失配。
tf = true;
sampledMask = config_value(config, ...
    'sampledSensorMask', false(1, 6));
if ~(isnumeric(sampledMask) || islogical(sampledMask)) || ...
        numel(sampledMask) < 6
    return;
end
sampledMask = logical(sampledMask(:)');
kinematicMask = false(1, numel(sampledMask));
kinematicMask([1, 4, 5, 6]) = true;
boundMask = false(size(sampledMask));
count = min(numel(track.sourceTrackId), numel(sampledMask));
boundMask(1:count) = track.sourceTrackId(1:count) > 0;
boundKinematic = boundMask & kinematicMask;
if any(boundKinematic)
    tf = any(sampledMask & boundKinematic);
else
    tf = any(sampledMask & kinematicMask);
end
end

function tf = is_authoritative_adsb_measurement(measurement, config)
adsbSensorId = config_value(config, 'adsbSensorId', 6);
tf = config_value(config, 'adsbDirectTrackEnabled', true) && ...
    measurement.sensorId == adsbSensorId && ...
    strcmp(measurement.kind, 'state6d') && ...
    measurement.targetIdentifier > 0;
end

function tf = is_adsb_direct_track(track, config)
tf = config_value(config, 'adsbDirectTrackEnabled', true) && ...
    isfield(track, 'adsbDirectTrack') && logical(track.adsbDirectTrack);
end

function track = apply_adsb_direct_track_update(track, measurement, ...
        currentTime, config)
% 协同ADS-B报告是权威六维状态：直接覆盖，不与雷达作卡尔曼混合。
track.state = measurement.z(:);
track.covariance = regularize_covariance(measurement.R);
track.lastTime = currentTime;
track.updatedThisFrame = true;
track.radarBootstrapActive = false;
track.adsbDirectTrack = true;
track.confirmed = true;
track.velocityInitialized = true;
track.hitCount = max(track.hitCount + 1, 1);
track.kinematicHitCount = max(track.kinematicHitCount + 1, 1);
track.consecutiveKinematicHitCount = max( ...
    track.consecutiveKinematicHitCount + 1, 1);
track.lastKinematicTime = currentTime;
if ~isfinite(track.confirmationStartTime)
    track.confirmationStartTime = currentTime;
end
track.missCount = 0;
track = append_kinematic_history(track, currentTime, track.state(1:3));
track = update_track_attributes_from_measurement( ...
    track, measurement, config, true);
end

function tf = is_radar_tracklet_measurement(measurement, config)
tf = config_value(config, 'radarTrackletInitiationEnabled', true) && ...
    strcmp(measurement.kind, 'radar4d');
end

function cache = prune_radar_initiation_cache(cache, currentTime, config)
if isempty(cache)
    return;
end
maximumAge = config_value(config, ...
    'radarTrackletInitiationMaximumAgeSecond', 1.0);
keep = false(numel(cache), 1);
for index = 1:numel(cache)
    keep(index) = isfinite(cache(index).lastTime) && ...
        isfinite(cache(index).hitCount) && cache(index).hitCount >= 1 && ...
        cache(index).lastTime <= currentTime + 1e-9 && ...
        currentTime - cache(index).lastTime <= maximumAge + 1e-9 && ...
        isstruct(cache(index).measurement) && ...
        isfield(cache(index).measurement, 'z') && ...
        numel(cache(index).measurement.z) >= 3;
end
cache = cache(keep);
end

function [cache, readyCacheIndex] = update_radar_initiation_cache_globally( ...
        cache, measurements, unassignedIndex, currentTime, config)
% 对同一雷达扫描的“历史轨迹段-当前雷达点”做一次全局一对一分配。
% 若某点在统计意义上无法与两个候选轨迹段区分，则本帧保持模糊而不续接。
readyCacheIndex = zeros(1, numel(measurements));
radarIndex = unassignedIndex(arrayfun(@(index) ...
    is_radar_tracklet_measurement(measurements(index), config), ...
    unassignedIndex));
if isempty(radarIndex)
    return;
end
candidateCacheIndex = find([cache.lastTime] < currentTime - 1e-9);
costMatrix = inf(numel(candidateCacheIndex), numel(radarIndex));
for row = 1:numel(candidateCacheIndex)
    for column = 1:numel(radarIndex)
        costMatrix(row, column) = radar_tracklet_continuity_cost( ...
            cache(candidateCacheIndex(row)).measurement, ...
            measurements(radarIndex(column)), currentTime - ...
            cache(candidateCacheIndex(row)).lastTime, config);
    end
end

% 起批阶段即使候选代价接近，也由全局一对一分配继续续接。
% 该策略优先保证 5 点缓存能够形成平台航迹；近距离不可分辨
% 目标允许被合并为同一条起批轨迹，不承诺在起批时拆成多条航迹。

if ~isempty(costMatrix)
    missPenalty = config_value(config, ...
        'radarTrackletInitiationGateThreshold', 100) + 1;
    assignment = global_assignment_simple(costMatrix, missPenalty);
    minimumHitCount = max(1, round(config_value(config, ...
        'radarTrackletInitiationHitCount', 3)));
    for row = 1:numel(assignment)
        column = assignment(row);
        if column <= 0 || ~isfinite(costMatrix(row, column))
            continue;
        end
        cacheIndex = candidateCacheIndex(row);
        measurementIndex = radarIndex(column);
        cache(cacheIndex).measurement = measurements(measurementIndex);
        cache(cacheIndex).hitCount = cache(cacheIndex).hitCount + 1;
        cache(cacheIndex).lastTime = currentTime;
        if cache(cacheIndex).hitCount >= minimumHitCount
            readyCacheIndex(measurementIndex) = cacheIndex;
        end
    end
end

% 没有被全局分配的雷达点各自开始新的待起批轨迹段。
for column = 1:numel(radarIndex)
    measurementIndex = radarIndex(column);
    if any(readyCacheIndex(measurementIndex) > 0) || ...
            any(cache_measurement_matches_time(cache, ...
            measurements(measurementIndex), currentTime))
        continue;
    end
    entry = radar_initiation_cache_template();
    entry.measurement = measurements(measurementIndex);
    entry.hitCount = 1;
    entry.lastTime = currentTime;
    cache(end + 1, 1) = entry; %#ok<AGROW>
end
maximumCount = max(1, round(config_value(config, ...
    'radarTrackletInitiationMaximumCacheCount', 200)));
if numel(cache) > maximumCount
    [~, order] = sort([cache.lastTime], 'ascend');
    cache(order(1:(numel(cache) - maximumCount))) = [];
end
end

function tf = cache_measurement_matches_time(cache, measurement, currentTime)
tf = false;
for index = 1:numel(cache)
    if abs(cache(index).lastTime - currentTime) > 1e-9
        continue;
    end
    candidate = cache(index).measurement;
    if strcmp(candidate.kind, measurement.kind) && ...
            numel(candidate.z) == numel(measurement.z) && ...
            norm(candidate.z(:) - measurement.z(:)) <= 1e-9
        tf = true;
        return;
    end
end
end

function cost = radar_tracklet_continuity_cost(previous, current, deltaTime, config)
cost = inf;
if ~strcmp(previous.kind, 'radar4d') || ~strcmp(current.kind, 'radar4d') || ...
        numel(previous.z) < 4 || numel(current.z) < 4 || ...
        size(previous.R, 1) < 4 || size(current.R, 1) < 4
    return;
end
predicted = previous.z(1:4);
predicted(1) = predicted(1) + max(0, deltaTime) * predicted(4);
innovation = current.z(1:4) - predicted;
innovation = wrap_measurement_innovation(innovation, [2, 3]);
covariance = previous.R(1:4, 1:4) + current.R(1:4, 1:4);
covariance(1, 1) = covariance(1, 1) + ...
    max(0, deltaTime)^2 * previous.R(4, 4);
cost = innovation' * robust_symmetric_solve(covariance, innovation);
gateThreshold = config_value(config, ...
    'radarTrackletInitiationGateThreshold', 100);
if ~isfinite(cost) || cost > gateThreshold
    cost = inf;
end
end

function value = config_vector(config, fieldName, defaultValue)
value = config_value(config, fieldName, defaultValue);
value = value(:)';
if numel(value) ~= numel(defaultValue) || any(~isfinite(value)) || ...
        any(value <= 0)
    value = defaultValue;
end
end

function [associationWeightMatrix, hardTarget, mdaDiagnostic] = ...
        associate_native_measurement_mda( ...
    trackBank, measurements, costMatrix, localSensorId, sensorNumber, ...
    sensorConfig, config)
targetNumber = size(costMatrix, 1);
measurementNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, measurementNumber);
hardTarget = zeros(1, measurementNumber);
mdaDiagnostic = empty_mda_diagnostic();
if targetNumber == 0 || measurementNumber == 0
    return;
end
maxCandidatePerSensor = config_value(config, 'mdaMaxCandidatePerSensor', 3);
maxTuplePerTarget = config_value(config, 'mdaMaxTuplePerTarget', 80);
exactClusterMaximumTarget = config_value(config, ...
    'mdaExactClusterMaximumTarget', 8);
% 只把共享候选量测的航迹放进同一冲突簇。互不共享量测的簇可以独立求解，
% 避免按全场航迹数触发组合爆炸或直接退化成逐传感器分配。
candidateMask = build_native_mda_candidate_mask(costMatrix, ...
    localSensorId, sensorNumber, maxCandidatePerSensor, config);
[trackCluster, measurementCluster] = ...
    build_native_mda_conflict_clusters(candidateMask);
mdaDiagnostic.candidatePairCount = nnz(candidateMask);
mdaDiagnostic.clusterCount = numel(trackCluster);
if ~isempty(trackCluster)
    mdaDiagnostic.maximumTrackClusterSize = max(cellfun(@numel, trackCluster));
    mdaDiagnostic.maximumMeasurementClusterSize = ...
        max(cellfun(@numel, measurementCluster));
end
captureDetail = config_value(config, 'associationAnalysisEnabled', true) && ...
    config_value(config, 'associationAnalysisCaptureDetail', false);

for clusterIndex = 1:numel(trackCluster)
    trackIndex = trackCluster{clusterIndex};
    measurementIndex = measurementCluster{clusterIndex};
    clusterCost = costMatrix(trackIndex, measurementIndex);
    clusterMask = candidateMask(trackIndex, measurementIndex);
    clusterCost(~clusterMask) = inf;
    if numel(trackIndex) <= exactClusterMaximumTarget
        [clusterWeight, clusterHardTarget, tupleDiagnostic] = ...
            solve_native_mda_cluster_exact(trackBank(trackIndex), ...
            measurements(measurementIndex), clusterCost, ...
            localSensorId(measurementIndex), sensorNumber, sensorConfig, ...
            config, maxCandidatePerSensor, maxTuplePerTarget);
        solverName = 'exact';
    else
        % 大冲突簇仍在联合量测元组上分配，只把全局穷举替换成受量测互斥
        % 约束的收益优先近似求解，不再拆成六个彼此独立的Hungarian问题。
        [clusterWeight, clusterHardTarget, tupleDiagnostic] = ...
            solve_native_mda_cluster_greedy(trackBank(trackIndex), ...
            measurements(measurementIndex), clusterCost, ...
            localSensorId(measurementIndex), sensorNumber, sensorConfig, ...
            config, maxCandidatePerSensor, maxTuplePerTarget);
        solverName = 'greedy';
    end
    associationWeightMatrix(trackIndex, measurementIndex) = clusterWeight;
    for localMeasurementIndex = 1:numel(measurementIndex)
        if clusterHardTarget(localMeasurementIndex) > 0
            hardTarget(measurementIndex(localMeasurementIndex)) = ...
                trackIndex(clusterHardTarget(localMeasurementIndex));
        end
    end
    if captureDetail
        tupleDiagnostic = map_tuple_measurement_indices( ...
            tupleDiagnostic, measurementIndex);
        cluster = mda_cluster_template();
        cluster.clusterIndex = clusterIndex;
        cluster.solver = solverName;
        cluster.trackId = [trackBank(trackIndex).trackId];
        cluster.measurementIndex = measurementIndex;
        cluster.measurementSensorId = localSensorId(measurementIndex);
        cluster.measurementTime = [measurements(measurementIndex).time];
        cluster.measurementKind = {measurements(measurementIndex).kind};
        cluster.measurementLocalTrackId = ...
            [measurements(measurementIndex).trackId];
        cluster.measurementSourceSensorReportIndex = ...
            [measurements(measurementIndex).sourceSensorReportIndex];
        cluster.measurementSourceDetectionIndex = ...
            [measurements(measurementIndex).sourceDetectionIndex];
        cluster.candidateMask = clusterMask;
        cluster.costMatrix = clusterCost;
        cluster.trackTuple = tupleDiagnostic;
        mdaDiagnostic.clusters(end + 1, 1) = cluster; %#ok<AGROW>
        mdaDiagnostic.captured = true;
    end
end
end

function candidateMask = build_native_mda_candidate_mask(costMatrix, ...
    localSensorId, sensorNumber, maxCandidatePerSensor, config)
targetNumber = size(costMatrix, 1);
candidateMask = false(size(costMatrix));
for targetIndex = 1:targetNumber
    for sensorIndex = 1:sensorNumber
        candidateIndex = find(localSensorId == sensorIndex & ...
            isfinite(costMatrix(targetIndex, :)));
        if isempty(candidateIndex)
            continue;
        end
        [~, order] = sort(costMatrix(targetIndex, candidateIndex), 'ascend');
        keepLimit = maxCandidatePerSensor;
        if sensorIndex == 2
            keepLimit = config_value(config, ...
                'eoirMdaMaxCandidatePerTrack', 1);
        end
        keepNumber = min(max(1, round(keepLimit)), numel(order));
        candidateMask(targetIndex, ...
            candidateIndex(order(1:keepNumber))) = true;
    end
end
end

function [trackCluster, measurementCluster] = ...
    build_native_mda_conflict_clusters(candidateMask)
targetNumber = size(candidateMask, 1);
visitedTrack = false(1, targetNumber);
trackCluster = cell(1, 0);
measurementCluster = cell(1, 0);
for seedTrack = 1:targetNumber
    if visitedTrack(seedTrack) || ~any(candidateMask(seedTrack, :))
        continue;
    end
    componentTrack = false(1, targetNumber);
    componentMeasurement = false(1, size(candidateMask, 2));
    componentTrack(seedTrack) = true;
    while true
        nextMeasurement = any(candidateMask(componentTrack, :), 1) & ...
            ~componentMeasurement;
        componentMeasurement = componentMeasurement | nextMeasurement;
        nextTrack = any(candidateMask(:, componentMeasurement), 2)' & ...
            ~componentTrack;
        componentTrack = componentTrack | nextTrack;
        if ~any(nextMeasurement) && ~any(nextTrack)
            break;
        end
    end
    visitedTrack = visitedTrack | componentTrack;
    trackCluster{end + 1} = find(componentTrack); %#ok<AGROW>
    measurementCluster{end + 1} = find(componentMeasurement); %#ok<AGROW>
end
end

function [associationWeightMatrix, hardTarget, tupleDiagnostic] = ...
    solve_native_mda_cluster_exact(trackBank, measurements, costMatrix, ...
    localSensorId, sensorNumber, sensorConfig, config, ...
    maxCandidatePerSensor, maxTuplePerTarget)
targetNumber = size(costMatrix, 1);
measurementNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, measurementNumber);
hardTarget = zeros(1, measurementNumber);
tupleDiagnostic = cell(1, 0);
missingSensorPenalty = config_value(config, 'mdaMissingSensorPenalty', ...
    config.missPenalty / max(sensorNumber, 1));
activeSensorMask = false(1, sensorNumber);
activeSensorMask(unique(localSensorId)) = true;
tupleListByTarget = cell(targetNumber, 1);
for targetIndex = 1:targetNumber
    tupleListByTarget{targetIndex} = build_native_mda_tuple_list( ...
        targetIndex, trackBank, measurements, costMatrix, localSensorId, ...
        sensorNumber, sensorConfig, config, missingSensorPenalty, activeSensorMask, ...
        maxCandidatePerSensor, maxTuplePerTarget);
end

bestChoice = search_native_mda_tuple_choice(tupleListByTarget, ...
    measurementNumber);
tupleDiagnostic = compact_mda_tuple_diagnostic( ...
    trackBank, tupleListByTarget, bestChoice, config);
for targetIndex = 1:targetNumber
    if bestChoice(targetIndex) == 0
        continue;
    end
    selectedTuple = tupleListByTarget{targetIndex}(bestChoice(targetIndex));
    selectedIndex = selectedTuple.measurementIndex( ...
        selectedTuple.measurementIndex > 0);
    for selectedPosition = 1:numel(selectedIndex)
        measurementIndex = selectedIndex(selectedPosition);
        associationWeightMatrix(targetIndex, measurementIndex) = 1;
        hardTarget(measurementIndex) = targetIndex;
    end
end
end

function [associationWeightMatrix, hardTarget, tupleDiagnostic] = ...
    solve_native_mda_cluster_greedy(trackBank, measurements, costMatrix, ...
    localSensorId, sensorNumber, sensorConfig, config, ...
    maxCandidatePerSensor, maxTuplePerTarget)
targetNumber = size(costMatrix, 1);
measurementNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, measurementNumber);
hardTarget = zeros(1, measurementNumber);
tupleDiagnostic = cell(1, 0);
missingSensorPenalty = config_value(config, 'mdaMissingSensorPenalty', ...
    config.missPenalty / max(sensorNumber, 1));
activeSensorMask = false(1, sensorNumber);
activeSensorMask(unique(localSensorId)) = true;
tupleListByTarget = cell(targetNumber, 1);
proposalTrack = zeros(1, 0);
proposalTuple = zeros(1, 0);
proposalBenefit = zeros(1, 0);
proposalCost = zeros(1, 0);
selectedChoice = zeros(1, targetNumber);
for targetIndex = 1:targetNumber
    tupleListByTarget{targetIndex} = build_native_mda_tuple_list( ...
        targetIndex, trackBank, measurements, costMatrix, localSensorId, ...
        sensorNumber, sensorConfig, config, missingSensorPenalty, activeSensorMask, ...
        maxCandidatePerSensor, maxTuplePerTarget);
    tupleList = tupleListByTarget{targetIndex};
    for tupleIndex = 1:numel(tupleList)
        if tupleList(tupleIndex).measurementCount <= 0 || ...
                tupleList(tupleIndex).cost >= config.missPenalty
            continue;
        end
        proposalTrack(end + 1) = targetIndex; %#ok<AGROW>
        proposalTuple(end + 1) = tupleIndex; %#ok<AGROW>
        proposalBenefit(end + 1) = ...
            config.missPenalty - tupleList(tupleIndex).cost; %#ok<AGROW>
        proposalCost(end + 1) = tupleList(tupleIndex).cost; %#ok<AGROW>
    end
end
if isempty(proposalTrack)
    selectedChoice = select_miss_tuple_choices(tupleListByTarget, ...
        selectedChoice);
    tupleDiagnostic = compact_mda_tuple_diagnostic( ...
        trackBank, tupleListByTarget, selectedChoice, config);
    return;
end
[~, order] = sortrows([-proposalBenefit(:), proposalCost(:)], [1, 2]);
assignedTrack = false(1, targetNumber);
usedMeasurement = false(1, measurementNumber);
for proposalPosition = order(:)'
    targetIndex = proposalTrack(proposalPosition);
    if assignedTrack(targetIndex)
        continue;
    end
    tuple = tupleListByTarget{targetIndex}( ...
        proposalTuple(proposalPosition));
    selectedIndex = tuple.measurementIndex( ...
        tuple.measurementIndex > 0);
    if isempty(selectedIndex) || any(usedMeasurement(selectedIndex))
        continue;
    end
    associationWeightMatrix(targetIndex, selectedIndex) = 1;
    hardTarget(selectedIndex) = targetIndex;
    assignedTrack(targetIndex) = true;
    usedMeasurement(selectedIndex) = true;
    selectedChoice(targetIndex) = proposalTuple(proposalPosition);
end
selectedChoice = select_miss_tuple_choices(tupleListByTarget, ...
    selectedChoice);
tupleDiagnostic = compact_mda_tuple_diagnostic( ...
    trackBank, tupleListByTarget, selectedChoice, config);
end

function selectedChoice = select_miss_tuple_choices( ...
        tupleListByTarget, selectedChoice)
for targetIndex = 1:numel(tupleListByTarget)
    if selectedChoice(targetIndex) > 0
        continue;
    end
    tupleList = tupleListByTarget{targetIndex};
    missIndex = find([tupleList.measurementCount] == 0, 1, 'first');
    if ~isempty(missIndex)
        selectedChoice(targetIndex) = missIndex;
    end
end
end

function diagnostic = compact_mda_tuple_diagnostic( ...
        trackBank, tupleListByTarget, selectedChoice, config)
trackTemplate = struct( ...
    'trackId', 0, ...
    'selectedTupleRank', 0, ...
    'selectedCost', NaN, ...
    'bestAlternativeCost', NaN, ...
    'selectedMinusBestCost', NaN, ...
    'tuples', repmat(struct( ...
        'rank', 0, ...
        'measurementIndex', zeros(1, 0), ...
        'cost', NaN, ...
        'measurementCount', 0, ...
        'selected', false), 0, 1));
diagnostic = repmat(trackTemplate, 1, numel(tupleListByTarget));
maximumTuple = config_value(config, ...
    'associationAnalysisMaxTuplePerTrack', 6);
captureDetail = config_value(config, 'associationAnalysisEnabled', true) && ...
    config_value(config, 'associationAnalysisCaptureDetail', false);
if ~captureDetail
    diagnostic = cell(1, 0);
    return;
end
for targetIndex = 1:numel(tupleListByTarget)
    tupleList = tupleListByTarget{targetIndex};
    selectedIndex = selectedChoice(targetIndex);
    keepIndex = 1:min(maximumTuple, numel(tupleList));
    if selectedIndex > 0 && ~ismember(selectedIndex, keepIndex)
        keepIndex(end + 1) = selectedIndex; %#ok<AGROW>
    end
    keepIndex = unique(keepIndex, 'stable');
    tupleRows = repmat(trackTemplate.tuples, 0, 1);
    for rowIndex = 1:numel(keepIndex)
        tupleIndex = keepIndex(rowIndex);
        row = struct( ...
            'rank', tupleIndex, ...
            'measurementIndex', tupleList(tupleIndex).measurementIndex, ...
            'cost', tupleList(tupleIndex).cost, ...
            'measurementCount', tupleList(tupleIndex).measurementCount, ...
            'selected', tupleIndex == selectedIndex);
        tupleRows(end + 1, 1) = row; %#ok<AGROW>
    end
    diagnostic(targetIndex).trackId = trackBank(targetIndex).trackId;
    diagnostic(targetIndex).selectedTupleRank = selectedIndex;
    diagnostic(targetIndex).tuples = tupleRows;
    if selectedIndex > 0
        diagnostic(targetIndex).selectedCost = tupleList(selectedIndex).cost;
        alternativeIndex = setdiff(1:numel(tupleList), selectedIndex);
        if ~isempty(alternativeIndex)
            diagnostic(targetIndex).bestAlternativeCost = ...
                min([tupleList(alternativeIndex).cost]);
            diagnostic(targetIndex).selectedMinusBestCost = ...
                diagnostic(targetIndex).selectedCost - ...
                min([tupleList.cost]);
        end
    end
end
end

function diagnostic = map_tuple_measurement_indices( ...
        diagnostic, clusterMeasurementIndex)
for trackIndex = 1:numel(diagnostic)
    for tupleIndex = 1:numel(diagnostic(trackIndex).tuples)
        localIndex = diagnostic(trackIndex).tuples(tupleIndex).measurementIndex;
        selectedMask = localIndex > 0 & ...
            localIndex <= numel(clusterMeasurementIndex);
        localIndex(selectedMask) = ...
            clusterMeasurementIndex(localIndex(selectedMask));
        diagnostic(trackIndex).tuples(tupleIndex).measurementIndex = ...
            localIndex;
    end
end
end

function tupleList = build_native_mda_tuple_list(targetIndex, trackBank, ...
    measurements, costMatrix, localSensorId, sensorNumber, sensorConfig, ...
    config, missingSensorPenalty, activeSensorMask, maxCandidatePerSensor, ...
    maxTuplePerTarget)
sensorCandidate = cell(1, sensorNumber);
for sensorIndex = 1:sensorNumber
    gatedIndex = find(localSensorId == sensorIndex & ...
        isfinite(costMatrix(targetIndex, :)));
    if ~isempty(gatedIndex)
        [~, order] = sort(costMatrix(targetIndex, gatedIndex), 'ascend');
        keepNumber = min(maxCandidatePerSensor, numel(order));
        gatedIndex = gatedIndex(order(1:keepNumber));
    end
    sensorCandidate{sensorIndex} = [0, gatedIndex(:)'];
end

currentTuple = zeros(1, sensorNumber);
tupleList = enumerate_native_mda_tuple(1, currentTuple, sensorCandidate, ...
    targetIndex, trackBank, measurements, costMatrix, sensorNumber, ...
    sensorConfig, config, missingSensorPenalty, activeSensorMask);
[~, order] = sort([tupleList.cost], 'ascend');
tupleList = tupleList(order);
if numel(tupleList) > maxTuplePerTarget
    missTupleIndex = find([tupleList.measurementCount] == 0, 1, 'first');
    tupleList = tupleList(1:maxTuplePerTarget);
    if ~isempty(missTupleIndex) && missTupleIndex > maxTuplePerTarget
        tupleList(end) = build_native_mda_miss_tuple(sensorNumber, ...
            config.missPenalty);
        [~, order] = sort([tupleList.cost], 'ascend');
        tupleList = tupleList(order);
    end
end
end

function tupleList = enumerate_native_mda_tuple(sensorIndex, currentTuple, ...
    sensorCandidate, targetIndex, trackBank, measurements, costMatrix, ...
    sensorNumber, sensorConfig, config, missingSensorPenalty, activeSensorMask)
tupleTemplate = struct('measurementIndex', zeros(1, sensorNumber), ...
    'cost', inf, 'measurementCount', 0);
tupleList = repmat(tupleTemplate, 0, 1);
if sensorIndex > sensorNumber
    candidateTuple = evaluate_native_mda_tuple(currentTuple, targetIndex, ...
        trackBank, measurements, costMatrix, sensorNumber, sensorConfig, ...
        config, missingSensorPenalty, activeSensorMask);
    if isfinite(candidateTuple.cost)
        tupleList = candidateTuple;
    end
    return;
end

choices = sensorCandidate{sensorIndex};
for choiceIndex = 1:numel(choices)
    nextTuple = currentTuple;
    nextTuple(sensorIndex) = choices(choiceIndex);
    childTupleList = enumerate_native_mda_tuple(sensorIndex + 1, ...
        nextTuple, sensorCandidate, targetIndex, trackBank, measurements, ...
        costMatrix, sensorNumber, sensorConfig, config, ...
        missingSensorPenalty, activeSensorMask);
    tupleList = [tupleList; childTupleList(:)]; %#ok<AGROW>
end
end

function tuple = evaluate_native_mda_tuple(measurementIndex, targetIndex, ...
    trackBank, measurements, costMatrix, sensorNumber, sensorConfig, ...
    config, missingSensorPenalty, activeSensorMask)
selectedIndex = measurementIndex(measurementIndex > 0);
measurementCount = numel(selectedIndex);
tuple.measurementIndex = measurementIndex;
tuple.measurementCount = measurementCount;
if measurementCount == 0
    tuple.cost = config.missPenalty;
    return;
end
if ~config_value(config, 'eoirStandaloneMdaEnabled', true) && ...
        config_value(config, 'radarTriggeredEoirActive', false) && ...
        any(arrayfun(@is_eoir_bearing_measurement, measurements(selectedIndex))) && ...
        ~any(arrayfun(@is_radar_measurement, measurements(selectedIndex)))
    % 雷达触发周期内，EOIR 只能与同一航迹的雷达报告共同成组；
    % 不能单独赢得一个MDA元组或独立推动航迹更新。
    tuple.cost = inf;
    return;
end
if ~all(isfinite(costMatrix(targetIndex, selectedIndex)))
    tuple.cost = inf;
    return;
end

identifierSupported = tuple_identifier_supported(trackBank(targetIndex), ...
    measurements(selectedIndex));
jointCost = native_joint_innovation_cost(trackBank(targetIndex), ...
    measurements(selectedIndex), sensorConfig, config, identifierSupported);
if ~isfinite(jointCost)
    tuple.cost = inf;
    return;
end

attributeQualityCost = 0;
for selectedPosition = 1:measurementCount
    measurement = measurements(selectedIndex(selectedPosition));
    attributeQualityCost = attributeQualityCost + ...
        attribute_association_cost(trackBank(targetIndex), measurement, ...
        config) + config.qualityWeight * (1 - measurement.quality);
end
% 未采样/未上报的传感器不能作为该航迹的缺测罚分；只对本帧实际
% 有量测输入、却没有被该联合元组选中的传感器收费。
missingCost = sum(activeSensorMask & measurementIndex == 0) * ...
    missingSensorPenalty;
tuple.cost = jointCost + attributeQualityCost + missingCost;
end

function cost = native_joint_innovation_cost(track, measurements, ...
    sensorConfig, config, identifierSupported)
Hstack = zeros(0, 6);
innovationStack = zeros(0, 1);
Rstack = zeros(0, 0);
for index = 1:numel(measurements)
    measurement = measurements(index);
    sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
    [predictedMeasurement, H] = native_measurement_model(track.state, ...
        measurement.kind, sensorPosition, sensorConfig);
    if isempty(predictedMeasurement) || ...
            numel(predictedMeasurement) ~= numel(measurement.z)
        cost = inf;
        return;
    end
    innovation = wrap_measurement_innovation( ...
        measurement.z - predictedMeasurement, measurement.angleIndex);
    associationR = association_measurement_covariance(measurement, config);
    [innovation, H, R] = normalize_measurement_system(innovation, H, ...
        associationR);
    Hstack = [Hstack; H]; %#ok<AGROW>
    innovationStack = [innovationStack; innovation]; %#ok<AGROW>
    Rstack = blkdiag(Rstack, R); %#ok<AGROW>
end
S = Hstack * track.covariance * Hstack' + Rstack;
cost = innovationStack' * robust_symmetric_solve(S, innovationStack);
tupleGate = config_value(config, 'mdaTupleGateThreshold', ...
    config.gateThreshold * max(numel(measurements), 1));
if ~isfinite(cost)
    cost = inf;
elseif cost > tupleGate
    if identifierSupported
        cost = min(cost, 0.5 * tupleGate);
    else
        cost = inf;
    end
end
end

function tf = tuple_identifier_supported(track, measurements)
tf = false;
if track.targetIdentifier <= 0
    return;
end
for index = 1:numel(measurements)
    if measurements(index).targetIdentifier > 0 && ...
            measurements(index).targetIdentifier == track.targetIdentifier
        tf = true;
        return;
    end
end
end

function missTuple = build_native_mda_miss_tuple(sensorNumber, missPenalty)
missTuple.measurementIndex = zeros(1, sensorNumber);
missTuple.cost = missPenalty;
missTuple.measurementCount = 0;
end

function bestChoice = search_native_mda_tuple_choice(tupleListByTarget, ...
    measurementNumber)
targetNumber = numel(tupleListByTarget);
bestChoice = zeros(1, targetNumber);
currentChoice = zeros(1, targetNumber);
usedMeasurement = false(1, measurementNumber);
minRemainingCost = zeros(1, targetNumber + 1);
for targetIndex = targetNumber:-1:1
    minRemainingCost(targetIndex) = minRemainingCost(targetIndex + 1) + ...
        tupleListByTarget{targetIndex}(1).cost;
end
bestCost = inf;
[~, bestChoice] = search_native_mda_tuple_recursive(1, 0, ...
    usedMeasurement, currentChoice, bestCost, bestChoice, ...
    tupleListByTarget, minRemainingCost, targetNumber);
end

function [bestCost, bestChoice] = search_native_mda_tuple_recursive( ...
    targetIndex, currentCost, usedMeasurement, choice, bestCost, ...
    bestChoice, tupleListByTarget, minRemainingCost, targetNumber)
if targetIndex > targetNumber
    if currentCost < bestCost
        bestCost = currentCost;
        bestChoice = choice;
    end
    return;
end

tupleList = tupleListByTarget{targetIndex};
for tupleIndex = 1:numel(tupleList)
    nextCost = currentCost + tupleList(tupleIndex).cost;
    if nextCost + minRemainingCost(targetIndex + 1) >= bestCost
        continue;
    end
    selectedIndex = tupleList(tupleIndex).measurementIndex( ...
        tupleList(tupleIndex).measurementIndex > 0);
    if ~isempty(selectedIndex) && any(usedMeasurement(selectedIndex))
        continue;
    end
    nextUsedMeasurement = usedMeasurement;
    nextUsedMeasurement(selectedIndex) = true;
    nextChoice = choice;
    nextChoice(targetIndex) = tupleIndex;
    [bestCost, bestChoice] = search_native_mda_tuple_recursive( ...
        targetIndex + 1, nextCost, nextUsedMeasurement, nextChoice, ...
        bestCost, bestChoice, tupleListByTarget, minRemainingCost, ...
        targetNumber);
end
end

function costMatrix = build_native_measurement_cost(trackBank, measurements, ...
    sensorConfig, config)
trackNumber = numel(trackBank);
measurementNumber = numel(measurements);
costMatrix = inf(trackNumber, measurementNumber);
for trackIndex = 1:trackNumber
    state = trackBank(trackIndex).state;
    covariance = trackBank(trackIndex).covariance;
    for measurementIndex = 1:measurementNumber
        measurement = measurements(measurementIndex);
        if is_adsb_direct_track(trackBank(trackIndex), config) && ...
                ~is_authoritative_adsb_measurement(measurement, config)
            continue;
        end
        sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
        [predictedMeasurement, H] = native_measurement_model(state, ...
            measurement.kind, sensorPosition, sensorConfig);
        if isempty(predictedMeasurement) || ...
                numel(predictedMeasurement) ~= numel(measurement.z)
            continue;
        end
        innovation = wrap_measurement_innovation( ...
            measurement.z - predictedMeasurement, measurement.angleIndex);
        associationR = association_measurement_covariance( ...
            measurement, config);
        [normalizedInnovation, normalizedH, normalizedR] = ...
            normalize_measurement_system(innovation, H, associationR);
        innovationCovariance = normalizedH * covariance * normalizedH' + ...
            normalizedR;
        distance = normalizedInnovation' * robust_symmetric_solve( ...
            innovationCovariance, normalizedInnovation);
        identifierSupported = false;
        if trackBank(trackIndex).targetIdentifier > 0 && ...
                measurement.targetIdentifier > 0 && ...
                trackBank(trackIndex).targetIdentifier ~= ...
                measurement.targetIdentifier
            continue;
        end
        if measurement.targetIdentifier > 0
            if trackBank(trackIndex).targetIdentifier == ...
                    measurement.targetIdentifier
                identifierSupported = true;
            elseif trackBank(trackIndex).targetIdentifier == 0
                [identifierState, ~, identifierKinematic] = ...
                    initialize_local_track_from_measurement( ...
                    measurement, sensorConfig);
                if identifierKinematic && norm(identifierState(1:3) - ...
                        state(1:3)) <= ...
                        config.identifierAssociationMaximumDistance
                    identifierSupported = true;
                end
            end
        end
        if ~isfinite(distance) || ...
                (distance > config.gateThreshold && ~identifierSupported)
            continue;
        end
        if identifierSupported
            distance = min(distance, 0.5 * config.gateThreshold);
        end
        attributeCost = attribute_association_cost(trackBank(trackIndex), ...
            measurement, config);
        qualityCost = config.qualityWeight * (1 - measurement.quality);
        costMatrix(trackIndex, measurementIndex) = ...
            distance + attributeCost + qualityCost;
    end
end
end

function covariance = association_measurement_covariance(measurement, config)
covariance = measurement.R;
if ~strcmp(measurement.kind, 'radar4d') || size(covariance, 1) < 4
    return;
end
sigmaFloor = config_value(config, ...
    'associationRadarRangeRateSigmaFloor', 0);
if isfinite(sigmaFloor) && sigmaFloor > 0
    covariance(4, 4) = max(covariance(4, 4), sigmaFloor^2);
end
end

function cost = attribute_association_cost(track, measurement, config)
cost = 0;
if track.typeValue > 0 && measurement.typeValue > 0 && ...
        track.typeValue ~= measurement.typeValue
    cost = cost + config.typeWeight;
end
if track.sideValue >= 0 && measurement.sideValue >= 0 && ...
        track.sideValue ~= measurement.sideValue
    cost = cost + config.sideWeight;
end
if isfinite(track.rcsValue) && isfinite(measurement.rcsValue) && ...
        track.rcsValue > 0 && measurement.rcsValue > 0
    cost = cost + config.rcsWeight * abs(log(track.rcsValue) - ...
        log(measurement.rcsValue));
end
end

function track = update_track_with_bootstrap_protection(track, measurements, ...
        weights, sensorConfig, updateMethod, config)
if ~track.radarBootstrapActive
    track = update_track_with_native_measurements(track, measurements, ...
        weights, sensorConfig, updateMethod, config);
    track = apply_radar_eoir_position_covariance_floor( ...
        track, measurements, sensorConfig, config);
    return;
end

% 起批阶段的雷达仅更新距离/方位/俯仰位置。预测产生的 Ppv 交叉项
% 必须先清零，否则高噪声角度创新仍会通过 Kalman 增益拉动切向速度。
bootstrapMeasurements = measurements;
for index = 1:numel(bootstrapMeasurements)
    if strcmp(bootstrapMeasurements(index).kind, 'radar4d')
        bootstrapMeasurements(index).kind = 'range_az_el3d';
        bootstrapMeasurements(index).z = bootstrapMeasurements(index).z(1:3);
        bootstrapMeasurements(index).R = bootstrapMeasurements(index).R(1:3, 1:3);
        bootstrapMeasurements(index).angleIndex = [2, 3];
    end
end
track.covariance(1:3, 4:6) = zeros(3);
track.covariance(4:6, 1:3) = zeros(3);
track = update_track_with_native_measurements(track, bootstrapMeasurements, ...
    weights, sensorConfig, updateMethod, config);
track.covariance(1:3, 4:6) = zeros(3);
track.covariance(4:6, 1:3) = zeros(3);
track = apply_radar_eoir_position_covariance_floor( ...
    track, measurements, sensorConfig, config);
end

function track = apply_radar_eoir_position_covariance_floor( ...
        track, measurements, sensorConfig, config)
% P1只要本帧含雷达，就以雷达距离和最佳可用角度构造位置协方差
% 下界。雷达+EOIR时角度采用EOIR精度；仅雷达时采用雷达精度。
% 这既保留EOIR切向约束，又避免重复相关更新把P压得不合实际。
if isempty(measurements)
    return;
end
radarIndex = find(arrayfun(@is_radar_measurement, measurements), ...
    1, 'last');
if isempty(radarIndex)
    return;
end
floorMeasurement = measurements(radarIndex);
eoirIndex = find(arrayfun(@is_eoir_bearing_measurement, measurements), ...
    1, 'last');
if ~isempty(eoirIndex) && numel(floorMeasurement.z) >= 3 && ...
        size(floorMeasurement.R, 1) >= 3 && ...
        numel(measurements(eoirIndex).z) >= 2 && ...
        size(measurements(eoirIndex).R, 1) >= 2
    floorMeasurement.z(2:3) = measurements(eoirIndex).z(1:2);
    floorMeasurement.R(2:3, 2:3) = ...
        measurements(eoirIndex).R(1:2, 1:2);
end
[~, measurementCovariance, kinematicCapable] = ...
    initialize_local_track_from_measurement( ...
    floorMeasurement, sensorConfig);
if ~kinematicCapable || any(~isfinite(measurementCovariance(:)))
    return;
end
floorScale = config_value(config, ...
    'radarEoirPositionCovarianceFloorScale', ...
    config_value(config, ...
    'radarBootstrapPositionCovarianceFloorScale', 1.0));
if ~isfinite(floorScale) || floorScale <= 0
    floorScale = 1.0;
end
track.covariance(1:3, 1:3) = max_covariance_floor( ...
    track.covariance(1:3, 1:3), ...
    floorScale * measurementCovariance(1:3, 1:3));
track.covariance = regularize_covariance(track.covariance);
end

function covariance = max_covariance_floor(covariance, floorCovariance)
covariance = real((covariance + covariance') / 2);
floorCovariance = real((floorCovariance + floorCovariance') / 2);
difference = covariance - floorCovariance;
[vector, value] = eig(difference);
negativePart = max(-real(diag(value)), 0);
covariance = covariance + ...
    vector * diag(negativePart) * vector';
covariance = real((covariance + covariance') / 2);
end

function track = update_track_with_native_measurements(track, measurements, ...
    weights, sensorConfig, updateMethod, config)
weights = max(weights(:)', 0.01);
quality = max([measurements.quality], 0.05);
effectiveWeight = max(weights .* quality, 0.02);

if updateMethod == 1
    [~, order] = sort(effectiveWeight, 'descend');
    for q = order
        track = ekf_single_update(track, measurements(q), ...
            effectiveWeight(q), sensorConfig);
    end
elseif updateMethod == 2
    track = ekf_batch_update(track, measurements, effectiveWeight, ...
        sensorConfig);
else
    track = information_measurement_update(track, measurements, ...
        effectiveWeight, sensorConfig);
end

for q = 1:numel(measurements)
    track = update_track_attributes_from_measurement( ...
        track, measurements(q), config, false);
end
end

function track = ekf_single_update(track, measurement, weight, sensorConfig)
sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
[predictedMeasurement, H] = native_measurement_model(track.state, ...
    measurement.kind, sensorPosition, sensorConfig);
innovation = wrap_measurement_innovation( ...
    measurement.z - predictedMeasurement, measurement.angleIndex);
effectiveR = measurement.R / max(weight, 0.02);
[innovation, H, effectiveR] = normalize_measurement_system( ...
    innovation, H, effectiveR);
S = H * track.covariance * H' + effectiveR;
K = robust_symmetric_solve(S, H * track.covariance)';
track.state = track.state + K * innovation;
I = eye(6);
track.covariance = (I - K * H) * track.covariance * ...
    (I - K * H)' + K * effectiveR * K';
track.covariance = regularize_covariance(track.covariance);
end

function track = ekf_batch_update(track, measurements, weights, sensorConfig)
priorState = track.state;
priorCovariance = track.covariance;
Hstack = zeros(0, 6);
innovationStack = zeros(0, 1);
Rstack = zeros(0, 0);
for q = 1:numel(measurements)
    measurement = measurements(q);
    sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
    [predictedMeasurement, H] = native_measurement_model(priorState, ...
        measurement.kind, sensorPosition, sensorConfig);
    innovation = wrap_measurement_innovation( ...
        measurement.z - predictedMeasurement, measurement.angleIndex);
    effectiveR = measurement.R / max(weights(q), 0.02);
    [innovation, H, effectiveR] = normalize_measurement_system( ...
        innovation, H, effectiveR);
    Hstack = [Hstack; H]; %#ok<AGROW>
    innovationStack = [innovationStack; innovation]; %#ok<AGROW>
    Rstack = blkdiag(Rstack, effectiveR); %#ok<AGROW>
end
S = Hstack * priorCovariance * Hstack' + Rstack;
K = robust_symmetric_solve(S, Hstack * priorCovariance)';
track.state = priorState + K * innovationStack;
I = eye(6);
track.covariance = (I - K * Hstack) * priorCovariance * ...
    (I - K * Hstack)' + K * Rstack * K';
track.covariance = regularize_covariance(track.covariance);
end

function track = information_measurement_update(track, measurements, ...
    weights, sensorConfig)
priorState = track.state;
priorInformation = track.covariance \ eye(6);
informationMatrix = priorInformation;
informationVector = priorInformation * priorState;
for q = 1:numel(measurements)
    measurement = measurements(q);
    sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
    [predictedMeasurement, H] = native_measurement_model(priorState, ...
        measurement.kind, sensorPosition, sensorConfig);
    innovation = wrap_measurement_innovation( ...
        measurement.z - predictedMeasurement, measurement.angleIndex);
    effectiveR = measurement.R / max(weights(q), 0.02);
    [innovation, H, effectiveR] = normalize_measurement_system( ...
        innovation, H, effectiveR);
    inverseR = robust_symmetric_solve(effectiveR, eye(size(effectiveR)));
    linearizedMeasurement = innovation + H * priorState;
    informationMatrix = informationMatrix + H' * inverseR * H;
    informationVector = informationVector + ...
        H' * inverseR * linearizedMeasurement;
end
track.covariance = informationMatrix \ eye(6);
track.state = track.covariance * informationVector;
track.covariance = regularize_covariance(track.covariance);
end

function track = update_track_attributes_from_measurement( ...
        track, measurement, config, ~)
if nargin < 3 || isempty(config)
    config = struct();
end
if measurement.targetIdentifier > 0
    track.targetIdentifier = measurement.targetIdentifier;
end
if measurement.typeValue > 0
    track.typeValue = measurement.typeValue;
end
if measurement.sideValue >= 0
    track.sideValue = measurement.sideValue;
end
if isfinite(measurement.rcsValue)
    track.rcsValue = measurement.rcsValue;
end
track.quality = max(track.quality, measurement.quality);
sensorId = measurement.sensorId;
if sensorId <= numel(track.sourceTrackId)
    % 所有实际关联报告均维护识别专用绑定；它不会参与平台融合的
    % 直分配、起批、失配计数或生命周期。
    track = update_recognition_source_track_binding(track, measurement, config);
    % 只有能独立提供完整三维位置的报告才能建立/刷新源批号绑定。
    % EOIR/ESM 可在MDA中独占更新既有航迹，但不得借此形成确定绑定。
    bindingAllowed = is_position_capable_measurement(measurement);
    if bindingAllowed
        track = update_source_track_binding(track, measurement, config);
    end
    if isfield(measurement, 'reportedAttributes')
        track.sensorAttrs{sensorId} = measurement.reportedAttributes;
    end
end
end

function track = update_recognition_source_track_binding(track, measurement, config)
sensorId = measurement.sensorId;
localTrackId = measurement.trackId;
if ~is_valid_local_track_id(localTrackId) || sensorId < 1 || ...
        sensorId > numel(track.recognitionSourceTrackId)
    return;
end
maximumAge = config_value(config, 'localTrackBindingMaximumAgeSecond', 2.0);
rebindHitCount = max(1, round(config_value(config, ...
    'localTrackRebindHitCount', 2)));
currentId = track.recognitionSourceTrackId(sensorId);
lastTime = track.recognitionSourceTrackLastTime(sensorId);
bindingFresh = local_track_binding_is_fresh( ...
    lastTime, measurement.time, maximumAge);

if ~is_valid_local_track_id(currentId) || ~bindingFresh
    track.recognitionSourceTrackId(sensorId) = localTrackId;
    track.recognitionSourceTrackLastTime(sensorId) = measurement.time;
    track.recognitionSourceTrackBindCount(sensorId) = 1;
    track.pendingRecognitionSourceTrackId(sensorId) = 0;
    track.pendingRecognitionSourceTrackCount(sensorId) = 0;
elseif currentId == localTrackId
    track.recognitionSourceTrackLastTime(sensorId) = measurement.time;
    track.recognitionSourceTrackBindCount(sensorId) = ...
        track.recognitionSourceTrackBindCount(sensorId) + 1;
    track.pendingRecognitionSourceTrackId(sensorId) = 0;
    track.pendingRecognitionSourceTrackCount(sensorId) = 0;
else
    if track.pendingRecognitionSourceTrackId(sensorId) == localTrackId
        track.pendingRecognitionSourceTrackCount(sensorId) = ...
            track.pendingRecognitionSourceTrackCount(sensorId) + 1;
    else
        track.pendingRecognitionSourceTrackId(sensorId) = localTrackId;
        track.pendingRecognitionSourceTrackCount(sensorId) = 1;
    end
    if track.pendingRecognitionSourceTrackCount(sensorId) >= rebindHitCount
        track.recognitionSourceTrackId(sensorId) = localTrackId;
        track.recognitionSourceTrackLastTime(sensorId) = measurement.time;
        track.recognitionSourceTrackBindCount(sensorId) = 1;
        track.pendingRecognitionSourceTrackId(sensorId) = 0;
        track.pendingRecognitionSourceTrackCount(sensorId) = 0;
    end
end
end

function track = update_source_track_binding(track, measurement, config)
sensorId = measurement.sensorId;
localTrackId = measurement.trackId;
if ~is_valid_local_track_id(localTrackId) || ...
        sensorId < 1 || sensorId > numel(track.sourceTrackId)
    return;
end

maximumAge = config_value(config, ...
    'localTrackBindingMaximumAgeSecond', 2.0);
rebindHitCount = max(1, round(config_value(config, ...
    'localTrackRebindHitCount', 2)));
currentId = track.sourceTrackId(sensorId);
lastTime = track.sourceTrackLastTime(sensorId);
bindingFresh = local_track_binding_is_fresh( ...
    lastTime, measurement.time, maximumAge);

if ~is_valid_local_track_id(currentId) || ~bindingFresh
    track.sourceTrackId(sensorId) = localTrackId;
    track.sourceTrackLastTime(sensorId) = measurement.time;
    track.sourceTrackBindCount(sensorId) = 1;
    track.pendingSourceTrackId(sensorId) = 0;
    track.pendingSourceTrackCount(sensorId) = 0;
elseif currentId == localTrackId
    track.sourceTrackLastTime(sensorId) = measurement.time;
    track.sourceTrackBindCount(sensorId) = ...
        track.sourceTrackBindCount(sensorId) + 1;
    track.pendingSourceTrackId(sensorId) = 0;
    track.pendingSourceTrackCount(sensorId) = 0;
else
    if track.pendingSourceTrackId(sensorId) == localTrackId
        track.pendingSourceTrackCount(sensorId) = ...
            track.pendingSourceTrackCount(sensorId) + 1;
    else
        track.pendingSourceTrackId(sensorId) = localTrackId;
        track.pendingSourceTrackCount(sensorId) = 1;
    end
    if track.pendingSourceTrackCount(sensorId) >= rebindHitCount
        track.sourceTrackId(sensorId) = localTrackId;
        track.sourceTrackLastTime(sensorId) = measurement.time;
        track.sourceTrackBindCount(sensorId) = 1;
        track.pendingSourceTrackId(sensorId) = 0;
        track.pendingSourceTrackCount(sensorId) = 0;
    end
end
end

function merged = merge_sensor_attrs(primary, secondary)
merged = primary;
count = min(numel(primary), numel(secondary));
for index = 1:count
    if isempty(fieldnames(merged{index})) && ...
            ~isempty(fieldnames(secondary{index}))
        merged{index} = secondary{index};
    end
end
end

function innovation = wrap_measurement_innovation(innovation, angleIndex)
for index = angleIndex
    if index >= 1 && index <= numel(innovation)
        innovation(index) = atan2(sin(innovation(index)), ...
            cos(innovation(index)));
    end
end
end

function covariance = regularize_covariance(covariance)
covariance = (covariance + covariance') / 2;
[vector, value] = eig(covariance);
diagonal = max(real(diag(value)), 1e-8);
covariance = real(vector * diag(diagonal) * vector');
covariance = (covariance + covariance') / 2;
end

function [normalizedInnovation, normalizedH, normalizedR] = ...
    normalize_measurement_system(innovation, H, R)
% 在门控和更新前按量测标准差归一化不同单位的量测通道。
scale = sqrt(max(real(diag(R)), 1e-18));
inverseScale = diag(1 ./ scale);
normalizedInnovation = inverseScale * innovation;
normalizedH = inverseScale * H;
normalizedR = inverseScale * R * inverseScale;
normalizedR = (normalizedR + normalizedR') / 2;
end

function solution = robust_symmetric_solve(matrix, rightHandSide)
matrix = (matrix + matrix') / 2;
scale = max(abs(diag(matrix)));
if isempty(scale) || ~isfinite(scale) || scale <= 0
    scale = 1;
end
jitter = scale * 1e-10;
[factor, flag] = chol(matrix + eye(size(matrix)) * jitter, 'lower');
if flag == 0
    solution = factor' \ (factor \ rightHandSide);
else
    solution = pinv(matrix, 1e-10) * rightHandSide;
end
end

