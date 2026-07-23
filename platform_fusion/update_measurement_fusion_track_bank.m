function [trackBank, nextTrackId, assignedTrackId, lowDimMeasurementCache] = ...
    update_measurement_fusion_track_bank(trackBank, nextTrackId, ...
    measurements, currentTime, sensorConfig, associationMethod, ...
    updateMethod, config, lowDimMeasurementCache)
%UPDATE_MEASUREMENT_FUSION_TRACK_BANK 使用多传感器原始量测更新全局航迹。
% 关联代价在各传感器自身量测空间计算。量测只在航迹起始时转换为
% 六维状态先验；已有航迹始终使用原始z、R和非线性量测模型执行EKF更新。
% truthId只供外层仿真评估使用，本函数不读取该字段参与关联决策。
sensorNumber = numel(sensorConfig.name);
inputMeasurementNumber = numel(measurements);
assignedTrackId = zeros(1, inputMeasurementNumber);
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

%% 1. 常速度模型预测
for trackIndex = 1:numel(trackBank)
    trackBank(trackIndex).updatedThisFrame = false;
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
if trackNumberBeforeInitiation > 0 && measurementNumber > 0
    costMatrix = build_native_measurement_cost(trackBank, measurements, ...
        sensorConfig, config);
    sensorId = [measurements.sensorId];

    if associationMethod == 1
        [associationWeight, hardTarget] = associate_gnn_simple( ...
            costMatrix, sensorId, sensorNumber, config.missPenalty);
    elseif associationMethod == 2
        [associationWeight, hardTarget] = associate_jpda_simple( ...
            costMatrix, sensorId, sensorNumber);
    elseif associationMethod == 3
        associationHistory = zeros(sensorNumber, ...
            trackNumberBeforeInitiation, config.windowLength);
        for trackIndex = 1:trackNumberBeforeInitiation
            associationHistory(:, trackIndex, :) = reshape( ...
                trackBank(trackIndex).associationHistory, sensorNumber, ...
                1, config.windowLength);
        end
        % local trackId 是传感器已经完成内部关联后上报的本地批号，
        % 仅在同一 sensorId 内参与跨帧连续性，不使用仿真 truthId。
        % trackId 是传感器本地批号。MHT同时传入 sensorId，因此历史窗口
        % 绝不会跨传感器比较来源批号。
        reportIdentifier = zeros(1, measurementNumber);
        for measurementIndex = 1:measurementNumber
            reportIdentifier(measurementIndex) = ...
                measurements(measurementIndex).trackId;
        end
        [associationWeight, hardTarget, associationHistory] = ...
            associate_mht_window_simple(costMatrix, sensorId, ...
            reportIdentifier, sensorNumber, associationHistory, ...
            config.missPenalty, config.switchPenalty);
        for trackIndex = 1:trackNumberBeforeInitiation
            trackBank(trackIndex).associationHistory = reshape( ...
                associationHistory(:, trackIndex, :), sensorNumber, ...
                config.windowLength);
        end
    else
        [associationWeight, hardTarget] = associate_native_measurement_mda( ...
            trackBank(1:trackNumberBeforeInitiation), measurements, ...
            costMatrix, sensorId, sensorNumber, sensorConfig, config);
    end

    for measurementIndex = 1:measurementNumber
        if hardTarget(measurementIndex) > 0
            assignedActiveTrackId(measurementIndex) = ...
                trackBank(hardTarget(measurementIndex)).trackId;
        end
    end
end

%% 3. 使用原始量测更新已有航迹
for trackIndex = 1:trackNumberBeforeInitiation
    associatedIndex = find(associationWeight(trackIndex, :) > 0.01);
    if isempty(associatedIndex)
        trackBank(trackIndex).missCount = trackBank(trackIndex).missCount + 1;
        continue;
    end
    weights = associationWeight(trackIndex, associatedIndex);
    trackBank(trackIndex) = update_track_with_native_measurements( ...
        trackBank(trackIndex), measurements(associatedIndex), weights, ...
        sensorConfig, updateMethod);
    trackBank(trackIndex).updatedThisFrame = true;
    trackBank(trackIndex) = register_existing_track_lifecycle( ...
        trackBank(trackIndex), measurements(associatedIndex), ...
        currentTime, config);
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
for q = 1:numel(unassignedIndex)
    measurementIndex = unassignedIndex(q);
    measurement = measurements(measurementIndex);

    sameFrameTrack = find_same_frame_new_track(trackBank, ...
        sameFrameNewTrackIndex, measurement, sensorConfig, config);
    if sameFrameTrack > 0
        trackBank(sameFrameTrack) = update_track_with_native_measurements( ...
            trackBank(sameFrameTrack), measurement, 1, sensorConfig, ...
            updateMethod);
        trackBank(sameFrameTrack).updatedThisFrame = true;
        trackBank(sameFrameTrack) = refresh_same_frame_lifecycle( ...
            trackBank(sameFrameTrack), measurement, currentTime, config);
        assignedActiveTrackId(measurementIndex) = ...
            trackBank(sameFrameTrack).trackId;
        continue;
    end

    [initialState, initialCovariance, kinematicCapable] = ...
        initialize_local_track_from_measurement(measurement, sensorConfig);
    if ~kinematicCapable
        continue;
    end
    if is_near_existing_track(trackBank, trackNumberBeforeInitiation, ...
            measurement, sensorConfig, config)
        continue;
    end

    newTrack = fusion_track_template(sensorNumber, config.windowLength);
    newTrack.trackId = nextTrackId;
    nextTrackId = nextTrackId + 1;
    newTrack.state = initialState;
    newTrack.covariance = initialCovariance;
    newTrack.lastTime = currentTime;
    newTrack.updatedThisFrame = true;
    newTrack = update_track_attributes_from_measurement(newTrack, measurement);
    newTrack = register_new_track_lifecycle(newTrack, measurement, ...
        currentTime, config);
    trackBank(end + 1, 1) = newTrack; %#ok<AGROW>
    sameFrameNewTrackIndex(end + 1) = numel(trackBank); %#ok<AGROW>
    assignedActiveTrackId(measurementIndex) = newTrack.trackId;
end

%% 5. 合并设备标识重复的航迹
[trackBank, assignedActiveTrackId] = merge_duplicate_identifiers( ...
    trackBank, assignedActiveTrackId);

for measurementIndex = 1:measurementNumber
    sourceIndex = currentSourceIndex(measurementIndex);
    if sourceIndex > 0 && sourceIndex <= inputMeasurementNumber
        assignedTrackId(sourceIndex) = assignedActiveTrackId(measurementIndex);
    end
end
lowDimMeasurementCache = update_low_dimensional_measurement_cache( ...
    lowDimMeasurementCache, measurements, currentSourceIndex, ...
    cacheSourceIndex, assignedActiveTrackId, currentTime, config);

%% 6. 删除连续失配次数超限的航迹
if ~isempty(trackBank)
    keep = [trackBank.missCount] <= config.maximumMiss;
    trackBank = trackBank(keep);
end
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
    'lastKinematicTime', 'confirmationStartTime', 'velocityInitialized', ...
    'kinematicHistoryCount', 'kinematicTimeHistory', ...
    'kinematicPositionHistory', 'sensorAttrs'};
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
track.velocityInitialized = has_direct_velocity_measurement(measurement);
track = update_confirmation_state(track, config);
end

function track = register_existing_track_lifecycle(track, measurements, ...
    currentTime, config)
positionMask = arrayfun(@is_position_capable_measurement, measurements);
if ~any(positionMask)
    % 方位类量测只能辅助更新，不能单独续航、累计确认命中或清零丢失计数。
    track.missCount = track.missCount + 1;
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

if any(arrayfun(@has_direct_velocity_measurement, measurements(positionMask)))
    track.velocityInitialized = true;
else
    track = estimate_initial_velocity_from_history(track, config);
end
track = update_confirmation_state(track, config);
end

function track = refresh_same_frame_lifecycle(track, measurement, ...
    currentTime, config)
if ~is_position_capable_measurement(measurement)
    return;
end
% 同一仿真帧的多传感器量测只算一次时间命中，但用融合后位置刷新历史点。
track = append_kinematic_history(track, currentTime, track.state(1:3));
if has_direct_velocity_measurement(measurement)
    track.velocityInitialized = true;
elseif track.kinematicHistoryCount >= 2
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
if numel(time) < 2 || max(time) - min(time) <= 1e-6
    return;
end
centeredTime = time - mean(time);
denominator = sum(centeredTime.^2);
if denominator <= eps
    return;
end
estimatedVelocity = position * centeredTime' / denominator;
maximumSpeed = config_value(config, ...
    'maximumInitialSpeedMeterPerSecond', 1500);
estimatedSpeed = norm(estimatedVelocity);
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

function track = update_confirmation_state(track, config)
requiredHitCount = config_value(config, ...
    'confirmationKinematicHitCount', ...
    config_value(config, 'confirmationHitCount', 3));
minimumDurationSecond = config_value(config, ...
    'confirmationMinimumDurationSecond', 2.0);
confirmationDurationSecond = track.lastKinematicTime - ...
    track.confirmationStartTime;
track.confirmed = track.confirmed || ...
    (track.consecutiveKinematicHitCount >= requiredHitCount && ...
    track.velocityInitialized && isfinite(confirmationDurationSecond) && ...
    confirmationDurationSecond >= minimumDurationSecond - 1e-9);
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
    score = zeros(numel(candidate), 3);
    for q = 1:numel(candidate)
        current = trackBank(candidate(q));
        score(q, :) = [-double(current.confirmed), -current.hitCount, ...
            trace(current.covariance(1:3, 1:3))];
    end
    [~, order] = sortrows(score, [1, 2, 3]);
    keepIndex = candidate(order(1));
    for q = 2:numel(order)
        removeIndex = candidate(order(q));
        removedId = trackBank(removeIndex).trackId;
        assignedTrackId(assignedTrackId == removedId) = ...
            trackBank(keepIndex).trackId;
        trackBank(keepIndex).sourceTrackId = max( ...
            trackBank(keepIndex).sourceTrackId, ...
            trackBank(removeIndex).sourceTrackId);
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
        trackBank(keepIndex).quality = max( ...
            trackBank(keepIndex).quality, trackBank(removeIndex).quality);
        removeMask(removeIndex) = true;
    end
end
trackBank(removeMask) = [];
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

function tf = is_kinematic_seed_measurement(measurement)
tf = any(strcmp(measurement.kind, {'radar4d', 'range_az_el3d', ...
    'position3d', 'geodetic3d', 'state6d'}));
end

function tf = is_low_dimensional_measurement(measurement)
tf = any(strcmp(measurement.kind, {'bearing2d', 'azimuth1d', ...
    'range_azimuth2d'}));
end

function value = config_value(config, fieldName, defaultValue)
if isstruct(config) && isfield(config, fieldName) && ~isempty(config.(fieldName))
    value = config.(fieldName);
else
    value = defaultValue;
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

function [associationWeightMatrix, hardTarget] = associate_native_measurement_mda( ...
    trackBank, measurements, costMatrix, localSensorId, sensorNumber, ...
    sensorConfig, config)
targetNumber = size(costMatrix, 1);
measurementNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, measurementNumber);
hardTarget = zeros(1, measurementNumber);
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
    localSensorId, sensorNumber, maxCandidatePerSensor);
[trackCluster, measurementCluster] = ...
    build_native_mda_conflict_clusters(candidateMask);

for clusterIndex = 1:numel(trackCluster)
    trackIndex = trackCluster{clusterIndex};
    measurementIndex = measurementCluster{clusterIndex};
    clusterCost = costMatrix(trackIndex, measurementIndex);
    clusterMask = candidateMask(trackIndex, measurementIndex);
    clusterCost(~clusterMask) = inf;
    if numel(trackIndex) <= exactClusterMaximumTarget
        [clusterWeight, clusterHardTarget] = ...
            solve_native_mda_cluster_exact(trackBank(trackIndex), ...
            measurements(measurementIndex), clusterCost, ...
            localSensorId(measurementIndex), sensorNumber, sensorConfig, ...
            config, maxCandidatePerSensor, maxTuplePerTarget);
    else
        % 大冲突簇仍在联合量测元组上分配，只把全局穷举替换成受量测互斥
        % 约束的收益优先近似求解，不再拆成六个彼此独立的Hungarian问题。
        [clusterWeight, clusterHardTarget] = ...
            solve_native_mda_cluster_greedy(trackBank(trackIndex), ...
            measurements(measurementIndex), clusterCost, ...
            localSensorId(measurementIndex), sensorNumber, sensorConfig, ...
            config, maxCandidatePerSensor, maxTuplePerTarget);
    end
    associationWeightMatrix(trackIndex, measurementIndex) = clusterWeight;
    for localMeasurementIndex = 1:numel(measurementIndex)
        if clusterHardTarget(localMeasurementIndex) > 0
            hardTarget(measurementIndex(localMeasurementIndex)) = ...
                trackIndex(clusterHardTarget(localMeasurementIndex));
        end
    end
end
end

function candidateMask = build_native_mda_candidate_mask(costMatrix, ...
    localSensorId, sensorNumber, maxCandidatePerSensor)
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
        keepNumber = min(maxCandidatePerSensor, numel(order));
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

function [associationWeightMatrix, hardTarget] = ...
    solve_native_mda_cluster_exact(trackBank, measurements, costMatrix, ...
    localSensorId, sensorNumber, sensorConfig, config, ...
    maxCandidatePerSensor, maxTuplePerTarget)
targetNumber = size(costMatrix, 1);
measurementNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, measurementNumber);
hardTarget = zeros(1, measurementNumber);
missingSensorPenalty = config_value(config, 'mdaMissingSensorPenalty', ...
    config.missPenalty / max(sensorNumber, 1));
tupleListByTarget = cell(targetNumber, 1);
for targetIndex = 1:targetNumber
    tupleListByTarget{targetIndex} = build_native_mda_tuple_list( ...
        targetIndex, trackBank, measurements, costMatrix, localSensorId, ...
        sensorNumber, sensorConfig, config, missingSensorPenalty, ...
        maxCandidatePerSensor, maxTuplePerTarget);
end

bestChoice = search_native_mda_tuple_choice(tupleListByTarget, ...
    measurementNumber);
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

function [associationWeightMatrix, hardTarget] = ...
    solve_native_mda_cluster_greedy(trackBank, measurements, costMatrix, ...
    localSensorId, sensorNumber, sensorConfig, config, ...
    maxCandidatePerSensor, maxTuplePerTarget)
targetNumber = size(costMatrix, 1);
measurementNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, measurementNumber);
hardTarget = zeros(1, measurementNumber);
missingSensorPenalty = config_value(config, 'mdaMissingSensorPenalty', ...
    config.missPenalty / max(sensorNumber, 1));
tupleListByTarget = cell(targetNumber, 1);
proposalTrack = zeros(1, 0);
proposalTuple = zeros(1, 0);
proposalBenefit = zeros(1, 0);
proposalCost = zeros(1, 0);
for targetIndex = 1:targetNumber
    tupleListByTarget{targetIndex} = build_native_mda_tuple_list( ...
        targetIndex, trackBank, measurements, costMatrix, localSensorId, ...
        sensorNumber, sensorConfig, config, missingSensorPenalty, ...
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
end
end

function tupleList = build_native_mda_tuple_list(targetIndex, trackBank, ...
    measurements, costMatrix, localSensorId, sensorNumber, sensorConfig, ...
    config, missingSensorPenalty, maxCandidatePerSensor, maxTuplePerTarget)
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
    sensorConfig, config, missingSensorPenalty);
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
    sensorNumber, sensorConfig, config, missingSensorPenalty)
tupleTemplate = struct('measurementIndex', zeros(1, sensorNumber), ...
    'cost', inf, 'measurementCount', 0);
tupleList = repmat(tupleTemplate, 0, 1);
if sensorIndex > sensorNumber
    candidateTuple = evaluate_native_mda_tuple(currentTuple, targetIndex, ...
        trackBank, measurements, costMatrix, sensorNumber, sensorConfig, ...
        config, missingSensorPenalty);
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
        missingSensorPenalty);
    tupleList = [tupleList; childTupleList(:)]; %#ok<AGROW>
end
end

function tuple = evaluate_native_mda_tuple(measurementIndex, targetIndex, ...
    trackBank, measurements, costMatrix, sensorNumber, sensorConfig, ...
    config, missingSensorPenalty)
selectedIndex = measurementIndex(measurementIndex > 0);
measurementCount = numel(selectedIndex);
tuple.measurementIndex = measurementIndex;
tuple.measurementCount = measurementCount;
if measurementCount == 0
    tuple.cost = config.missPenalty;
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
missingCost = (sensorNumber - measurementCount) * missingSensorPenalty;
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

function track = update_track_with_native_measurements(track, measurements, ...
    weights, sensorConfig, updateMethod)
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
    track = update_track_attributes_from_measurement(track, measurements(q));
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

function track = update_track_attributes_from_measurement(track, measurement)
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
    if measurement.trackId > 0
        % 保存该来源的最新本地批号，供后续帧连续性与来源追溯使用。
        % ADS-B ICAO 仍独立保存在 targetIdentifier。
        track.sourceTrackId(sensorId) = measurement.trackId;
    elseif measurement.targetIdentifier > 0
        track.sourceTrackId(sensorId) = measurement.targetIdentifier;
    else
        track.sourceTrackId(sensorId) = 1;
    end
    if isfield(measurement, 'reportedAttributes')
        track.sensorAttrs{sensorId} = measurement.reportedAttributes;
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

