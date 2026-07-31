function [costMatrix, diagnostic, localTrackBank] = ...
    apply_platform_local_track_window_cost(costMatrix, trackBank, ...
    measurements, localTrackBank, currentTime, sensorConfig, config)
%APPLY_PLATFORM_LOCAL_TRACK_WINDOW_COST 使用同批号最近N秒量测修正关联代价。
measurementNumber = numel(measurements);
diagnostic = struct( ...
    'pointCount', zeros(1, measurementNumber), ...
    'windowPointCount', zeros(1, measurementNumber), ...
    'instantCost', nan(1, measurementNumber), ...
    'windowCost', nan(1, measurementNumber), ...
    'finalCost', nan(1, measurementNumber), ...
    'forcedTrackIndex', zeros(1, measurementNumber), ...
    'decision', {repmat({''}, 1, measurementNumber)});
if isempty(measurements) || ...
        ~config_value(config, 'localTrackWindowEnabled', true)
    return;
end

associationWindowSecond = config_vector(config, ...
    'associationWindowSecondBySensor', 3 * ones(1, 6));
historyWeightMaximum = config_value(config, ...
    'localTrackWindowHistoryWeightMaximum', 0.7);
historyWeightMaximum = min(max(historyWeightMaximum, 0), 0.95);
windowGateThreshold = config_value(config, ...
    'localTrackWindowGateThreshold', ...
    config_value(config, 'gateThreshold', 20));
ownshipPosition = config_vector3(config, ...
    'currentOwnshipPositionEnu', zeros(3, 1));
ownshipVelocity = config_vector3(config, ...
    'currentOwnshipVelocityEnu', zeros(3, 1));

for measurementIndex = 1:measurementNumber
    measurement = measurements(measurementIndex);
    entryIndex = find_entry(localTrackBank, measurement.sensorId, ...
        measurement.trackId);
    if entryIndex == 0
        diagnostic.decision{measurementIndex} = '无有效局部批号';
        continue;
    end
    entry = localTrackBank(entryIndex);
    diagnostic.pointCount(measurementIndex) = entry.totalPointCount;
    if measurement.sensorId >= 1 && ...
            measurement.sensorId <= numel(associationWindowSecond)
        recentPoints = select_recent_points(entry.points, currentTime, ...
            associationWindowSecond(measurement.sensorId));
        diagnostic.windowPointCount(measurementIndex) = ...
            numel(recentPoints);
    end
    ownerIndex = find([trackBank.trackId] == ...
        entry.ownerPlatformTrackId, 1, 'first');
    if entry.ownerPlatformTrackId > 0 && isempty(ownerIndex)
        entry.ownerPlatformTrackId = 0;
        entry.pendingPlatformTrackId = 0;
        entry.pendingAssociationCount = 0;
        entry.bindingFailureCount = 0;
        entry.lastDecision = '原平台航迹已删除，重新关联';
        localTrackBank(entryIndex) = entry;
    elseif ~isempty(ownerIndex)
        % 绑定关系已经确认后，局部航迹号就是平台侧的稳定来源标识。
        % 后续报告不再经过瞬时波门、滑窗NIS或MDA竞争，直接交给原平台航迹。
        costMatrix(:, measurementIndex) = inf;
        costMatrix(ownerIndex, measurementIndex) = 0;
        diagnostic.forcedTrackIndex(measurementIndex) = ownerIndex;
        diagnostic.instantCost(measurementIndex) = 0;
        diagnostic.windowCost(measurementIndex) = 0;
        diagnostic.finalCost(measurementIndex) = 0;
        diagnostic.decision{measurementIndex} = '确定绑定，直接分配';
        entry.bindingFailureCount = 0;
        entry.lastDecision = diagnostic.decision{measurementIndex};
        localTrackBank(entryIndex) = entry;
        continue;
    end
    points = select_recent_points(entry.points, currentTime, ...
        associationWindowSecond(measurement.sensorId));
    pointNumber = numel(points);
    diagnostic.windowPointCount(measurementIndex) = pointNumber;
    if isempty(costMatrix) || isempty(trackBank) || pointNumber <= 0
        diagnostic.decision{measurementIndex} = '局部航迹累计';
        continue;
    end
    validCandidate = false(1, numel(trackBank));
    candidateWindowCost = nan(1, numel(trackBank));
    candidateInstantCost = nan(1, numel(trackBank));
    candidateFinalCost = nan(1, numel(trackBank));
    for trackIndex = 1:numel(trackBank)
        if trackIndex > size(costMatrix, 1) || ...
                measurementIndex > size(costMatrix, 2) || ...
                ~isfinite(costMatrix(trackIndex, measurementIndex))
            continue;
        end
        [windowCost, instantCost, usedPointNumber] = ...
            local_track_window_nis(trackBank(trackIndex), points, ...
            currentTime, ownshipPosition, ownshipVelocity, ...
            sensorConfig, config);
        if usedPointNumber <= 0 || ~isfinite(windowCost) || ...
                ~isfinite(instantCost)
            continue;
        end
        beta = min(historyWeightMaximum, ...
            max(0, (usedPointNumber - 1) / (usedPointNumber + 1)));
        baseCost = costMatrix(trackIndex, measurementIndex);
        finalCost = max(0, baseCost - beta * instantCost + ...
            beta * windowCost);
        candidateWindowCost(trackIndex) = windowCost;
        candidateInstantCost(trackIndex) = instantCost;
        candidateFinalCost(trackIndex) = finalCost;
        if windowCost <= windowGateThreshold + 1e-9
            costMatrix(trackIndex, measurementIndex) = finalCost;
            validCandidate(trackIndex) = true;
        else
            costMatrix(trackIndex, measurementIndex) = inf;
        end
    end

    if any(validCandidate)
        entry.lastDecision = '最近N秒联合关联';
    else
        entry.lastDecision = '无有效平台候选';
    end
    localTrackBank(entryIndex) = entry;
    diagnostic.decision{measurementIndex} = entry.lastDecision;

    selectedCandidate = find(validCandidate);
    if ~isempty(selectedCandidate)
        [~, position] = min(candidateFinalCost(selectedCandidate));
        selectedCandidate = selectedCandidate(position);
    end
    if ~isempty(selectedCandidate)
        diagnostic.instantCost(measurementIndex) = ...
            candidateInstantCost(selectedCandidate);
        diagnostic.windowCost(measurementIndex) = ...
            candidateWindowCost(selectedCandidate);
        diagnostic.finalCost(measurementIndex) = ...
            candidateFinalCost(selectedCandidate);
    end
end
end

function points = select_recent_points(points, currentTime, windowSecond)
if isempty(points)
    return;
end
if ~isfinite(windowSecond) || windowSecond <= 0
    points = points([]);
    return;
end
pointTime = [points.time];
keep = isfinite(pointTime) & ...
    pointTime >= currentTime - windowSecond - 1e-9 & ...
    pointTime <= currentTime + 1e-9;
points = points(keep);
end

function [windowCost, instantCost, usedPointNumber] = ...
        local_track_window_nis(track, points, currentTime, ...
        ownshipPosition, ownshipVelocity, sensorConfig, config)
windowCost = NaN;
instantCost = NaN;
usedPointNumber = 0;
if isempty(points)
    return;
end
absoluteCurrentState = [ownshipPosition(:) + track.state(1:3); ...
    ownshipVelocity(:) + track.state(4:6)];
age = currentTime - [points.time];
validAge = isfinite(age) & age >= -1e-9;
points = points(validAge);
age = age(validAge);
if isempty(points)
    return;
end
maximumAge = max(age);
halfLife = max(maximumAge / 2, 1e-3);
weight = 2 .^ (-age / halfLife);
cost = nan(1, numel(points));
gateThreshold = config_value(config, 'localTrackWindowGateThreshold', 20);
for index = 1:numel(points)
    point = points(index);
    deltaTime = point.time - currentTime;
    transition = [eye(3), deltaTime * eye(3); zeros(3), eye(3)];
    stateAtPointAbsolute = transition * absoluteCurrentState;
    covarianceAtPoint = transition * track.covariance * transition';
    covarianceAtPoint = covarianceAtPoint + ...
        process_noise(abs(deltaTime), config);
    ownshipPointPosition = vector3(point, ...
        'ownshipPositionEnu', zeros(3, 1));
    ownshipPointVelocity = vector3(point, ...
        'ownshipVelocityEnu', zeros(3, 1));
    relativeState = [ ...
        stateAtPointAbsolute(1:3) - ownshipPointPosition; ...
        stateAtPointAbsolute(4:6) - ownshipPointVelocity];
    sensorPosition = sensorConfig.positionMeter(:, point.sensorId);
    [predictedMeasurement, H] = native_measurement_model( ...
        relativeState, point.kind, sensorPosition, sensorConfig);
    if isempty(predictedMeasurement) || ...
            numel(predictedMeasurement) ~= numel(point.z)
        cost(index) = gateThreshold;
        continue;
    end
    innovation = point.z - predictedMeasurement;
    innovation = wrap_angles(innovation, point.angleIndex);
    innovationCovariance = H * covarianceAtPoint * H' + point.R;
    value = robust_nis(innovationCovariance, innovation);
    if ~isfinite(value)
        value = gateThreshold;
    end
    cost(index) = min(value, 2 * gateThreshold);
end
valid = isfinite(cost) & isfinite(weight) & weight > 0;
if ~any(valid)
    return;
end
windowCost = sum(weight(valid) .* cost(valid)) / sum(weight(valid));
instantCost = cost(find(valid, 1, 'last'));
usedPointNumber = sum(valid);
end

function noise = process_noise(deltaTime, config)
positionSigma = config_vector(config, ...
    'processNoisePositionSigma', [20, 20, 10]);
velocitySigma = config_vector(config, ...
    'processNoiseVelocitySigma', [3, 3, 2]);
noise = diag([positionSigma.^2, velocitySigma.^2]) * ...
    max(deltaTime, 1e-6);
end

function innovation = wrap_angles(innovation, angleIndex)
for index = angleIndex
    if index >= 1 && index <= numel(innovation)
        innovation(index) = atan2(sin(innovation(index)), ...
            cos(innovation(index)));
    end
end
end

function value = robust_nis(covariance, innovation)
covariance = real((covariance + covariance') / 2);
scale = max(abs(diag(covariance)));
if isempty(scale) || ~isfinite(scale) || scale <= 0
    scale = 1;
end
covariance = covariance + eye(size(covariance)) * scale * 1e-9;
[factor, flag] = chol(covariance, 'lower');
if flag == 0
    normalized = factor \ innovation;
    value = normalized' * normalized;
else
    value = innovation' * (pinv(covariance) * innovation);
end
end

function index = find_entry(bank, sensorId, localTrackId)
index = 0;
if isempty(bank) || ~isfinite(localTrackId) || localTrackId <= 0
    return;
end
candidate = find([bank.sensorId] == sensorId & ...
    [bank.localTrackId] == localTrackId, 1, 'first');
if ~isempty(candidate)
    index = candidate;
end
end

function value = vector3(data, fieldName, defaultValue)
value = defaultValue(:);
if isstruct(data) && isfield(data, fieldName) && ...
        isnumeric(data.(fieldName)) && numel(data.(fieldName)) == 3 && ...
        all(isfinite(data.(fieldName)(:)))
    value = double(data.(fieldName)(:));
end
end

function value = config_vector3(config, fieldName, defaultValue)
value = vector3(config, fieldName, defaultValue);
end

function value = config_vector(config, fieldName, defaultValue)
value = defaultValue;
if isstruct(config) && isfield(config, fieldName) && ...
        isnumeric(config.(fieldName)) && ...
        numel(config.(fieldName)) == numel(defaultValue) && ...
        all(isfinite(config.(fieldName)(:)))
    value = double(config.(fieldName)(:))';
end
end

function value = config_value(config, fieldName, defaultValue)
if isstruct(config) && isfield(config, fieldName) && ...
        ~isempty(config.(fieldName))
    value = config.(fieldName);
else
    value = defaultValue;
end
end
