function [state, covariance, valid, reason, usedPointCount] = ...
    initialize_platform_track_from_local_track(localTrack, currentTime, ...
    currentOwnshipPosition, currentOwnshipVelocity, sensorConfig, config)
%INITIALIZE_PLATFORM_TRACK_FROM_LOCAL_TRACK 用同批号多点建立六维平台状态。
state = zeros(6, 1);
covariance = eye(6) * 1e12;
valid = false;
reason = '起批点数不足';
usedPointCount = 0;
if isempty(localTrack) || ~isstruct(localTrack) || ...
        isempty(localTrack.points)
    return;
end
sensorId = localTrack.sensorId;
initiationCount = config_vector(config, ...
    'initiationPointCountBySensor', [5, 0, 0, 3, 3, 2]);
if sensorId < 1 || sensorId > numel(initiationCount) || ...
        initiationCount(sensorId) <= 0
    reason = '该传感器禁止独立起批';
    return;
end
requiredPointCount = initiationCount(sensorId);
if numel(localTrack.points) < requiredPointCount || ...
        localTrack.totalPointCount < requiredPointCount
    return;
end
points = localTrack.points(end - requiredPointCount + 1:end);
if ~eligible_kind(sensorId, {points.kind})
    reason = '量测维度不足';
    return;
end
time = double([points.time]);
[time, uniqueIndex] = unique(time, 'stable');
points = points(uniqueIndex);
if numel(time) < 2 || max(time) - min(time) <= 1e-6
    reason = '时间跨度不足';
    return;
end

position = nan(3, numel(points));
positionVariance = nan(3, numel(points));
positionCovariance = nan(3, 3, numel(points));
relativeStateHistory = nan(6, numel(points));
reportedVelocity = nan(3, numel(points));
reportedVelocityVariance = nan(3, numel(points));
for index = 1:numel(points)
    [relativeState, relativeCovariance, kinematicCapable] = ...
        initialize_local_track_from_measurement(points(index), sensorConfig);
    if ~kinematicCapable || any(~isfinite(relativeState(1:3))) || ...
            any(~isfinite(relativeCovariance(:)))
        reason = '局部点无法转换为三维状态';
        return;
    end
    ownshipPosition = vector3(points(index), ...
        'ownshipPositionEnu', zeros(3, 1));
    ownshipVelocity = vector3(points(index), ...
        'ownshipVelocityEnu', zeros(3, 1));
    position(:, index) = ownshipPosition + relativeState(1:3);
    relativeStateHistory(:, index) = relativeState;
    positionCovariance(:, :, index) = regularize_covariance( ...
        relativeCovariance(1:3, 1:3));
    positionVariance(:, index) = max(diag( ...
        positionCovariance(:, :, index)), 1);
    if strcmp(points(index).kind, 'state6d')
        reportedVelocity(:, index) = ...
            ownshipVelocity + relativeState(4:6);
        reportedVelocityVariance(:, index) = max(diag( ...
            relativeCovariance(4:6, 4:6)), 1e-4);
    end
end

if sensorId == 1
    % 雷达短窗口内的公里级角度位置噪声远大于目标真实位移，不能用线性拟合
    % 宣布三维速度已经收敛。位置使用起批窗内多个独立雷达点的信息加权
    % 均值，避免把最后一个俯仰离群点直接画成平台航迹首点；速度仍只采用
    % 最新径向速度先验，切向速度交给后续多秒bootstrap。
    latestOwnshipPosition = vector3(points(end), ...
        'ownshipPositionEnu', zeros(3, 1));
    latestOwnshipVelocity = vector3(points(end), ...
        'ownshipVelocityEnu', zeros(3, 1));
    positionInformation = zeros(3);
    positionInformationVector = zeros(3, 1);
    for index = 1:numel(points)
        inversePositionCovariance = stable_solve( ...
            positionCovariance(:, :, index), eye(3));
        positionInformation = positionInformation + ...
            inversePositionCovariance;
        positionInformationVector = positionInformationVector + ...
            inversePositionCovariance * position(:, index);
    end
    absolutePosition = stable_solve( ...
        positionInformation, positionInformationVector);
    absoluteVelocity = latestOwnshipVelocity + ...
        relativeStateHistory(4:6, end);
    velocitySigma = config_value(config, ...
        'radarBootstrapVelocitySigma', 600);
    if ~isfinite(velocitySigma) || velocitySigma <= 0
        velocitySigma = 600;
    end
    latestTime = time(end);
    deltaTime = currentTime - latestTime;
    transition = [eye(3), deltaTime * eye(3); zeros(3), eye(3)];
    absoluteState = transition * [absolutePosition; absoluteVelocity];
    % 起批协方差保持不小于最新单次雷达几何误差；多点均值只改善首点状态，
    % 不在尚未完成速度bootstrap时过早宣称位置已高精度收敛。
    absoluteCovariance = transition * blkdiag( ...
        positionCovariance(:, :, end), eye(3) * velocitySigma^2) * ...
        transition';
    state = [ ...
        absoluteState(1:3) - currentOwnshipPosition(:); ...
        absoluteState(4:6) - currentOwnshipVelocity(:)];
    covariance = regularize_covariance(absoluteCovariance);
    valid = all(isfinite(state)) && all(isfinite(covariance(:))) && ...
        all(isfinite(latestOwnshipPosition));
    usedPointCount = numel(points);
    if valid
        reason = '雷达位置起始成功，切向速度进入多秒bootstrap';
    end
    return;
end

latestTime = time(end);
timeOffset = time(:) - latestTime;
observability = zeros(0, 6);
for index = 1:numel(timeOffset)
    observability = [observability; ...
        eye(3), timeOffset(index) * eye(3)]; %#ok<AGROW>
end
if rank(observability, 1e-9) < 6
    reason = '六维状态不可观';
    return;
end

absolutePosition = zeros(3, 1);
absoluteVelocity = zeros(3, 1);
velocityVariance = zeros(3, 1);
fitCost = zeros(1, 3);
design = [ones(numel(timeOffset), 1), timeOffset];
for dimension = 1:3
    weight = 1 ./ max(positionVariance(dimension, :)', 1);
    normalMatrix = design' * (weight .* design);
    normalVector = design' * (weight .* position(dimension, :)');
    coefficient = stable_solve(normalMatrix, normalVector);
    absolutePosition(dimension) = coefficient(1);
    absoluteVelocity(dimension) = coefficient(2);
    residual = position(dimension, :)' - design * coefficient;
    fitCost(dimension) = sum(weight .* residual.^2) / ...
        max(numel(residual), 1);
    inverseNormal = pinv(normalMatrix);
    velocityVariance(dimension) = max(inverseNormal(2, 2), 1);
end
meanFitCost = mean(fitCost);
fitGate = config_value(config, ...
    'localTrackInitiationFitGateThreshold', 25);
if ~isfinite(meanFitCost) || meanFitCost > fitGate
    reason = '多点拟合残差超限';
    return;
end

if sensorId == 6 && any(all(isfinite(reportedVelocity), 1))
    validVelocity = all(isfinite(reportedVelocity), 1);
    velocityWeight = 1 ./ max(reportedVelocityVariance(:, validVelocity), ...
        1e-4);
    weightedVelocity = sum(velocityWeight .* ...
        reportedVelocity(:, validVelocity), 2) ./ ...
        sum(velocityWeight, 2);
    absoluteVelocity = 0.8 * weightedVelocity + ...
        0.2 * absoluteVelocity;
end
maximumSpeed = config_value(config, ...
    'maximumInitialSpeedMeterPerSecond', 1500);
if norm(absoluteVelocity) > maximumSpeed
    reason = '初始速度超限';
    return;
end

velocityFloor = config_vector_allow_inf(config, ...
    'localTrackInitiationVelocitySigmaFloorBySensor', ...
    [80, inf, inf, 80, 120, 5]);
velocitySigma = velocityFloor(sensorId);
if ~isfinite(velocitySigma) || velocitySigma <= 0
    reason = '该传感器禁止六维起批';
    return;
end
velocityVariance = max(velocityVariance, velocitySigma^2);
latestPositionCovariance = positionCovariance(:, :, end);
absoluteCovariance = blkdiag(latestPositionCovariance, ...
    diag(velocityVariance));
deltaTime = currentTime - latestTime;
transition = [eye(3), deltaTime * eye(3); zeros(3), eye(3)];
absoluteState = transition * [absolutePosition; absoluteVelocity];
absoluteCovariance = transition * absoluteCovariance * transition';

state = [ ...
    absoluteState(1:3) - currentOwnshipPosition(:); ...
    absoluteState(4:6) - currentOwnshipVelocity(:)];
covariance = regularize_covariance(absoluteCovariance);
valid = all(isfinite(state)) && all(isfinite(covariance(:)));
usedPointCount = numel(points);
if valid
    reason = '局部航迹点数满足，六维起批成功';
end
end

function tf = eligible_kind(sensorId, kinds)
allowed = { ...
    {'radar4d'}, {}, {}, {'position3d', 'geodetic3d'}, ...
    {'range_az_el3d'}, {'state6d'}};
tf = sensorId >= 1 && sensorId <= numel(allowed) && ...
    ~isempty(allowed{sensorId}) && all(ismember(kinds, allowed{sensorId}));
end

function solution = stable_solve(matrix, vector)
matrix = real((matrix + matrix') / 2);
scale = max(abs(diag(matrix)));
if isempty(scale) || ~isfinite(scale) || scale <= 0
    scale = 1;
end
matrix = matrix + eye(size(matrix)) * scale * 1e-10;
solution = matrix \ vector;
end

function covariance = regularize_covariance(covariance)
covariance = real((covariance + covariance') / 2);
[vector, value] = eig(covariance);
diagonal = max(real(diag(value)), 1e-6);
covariance = real(vector * diag(diagonal) * vector');
covariance = real((covariance + covariance') / 2);
end

function value = vector3(data, fieldName, defaultValue)
value = defaultValue(:);
if isstruct(data) && isfield(data, fieldName) && ...
        isnumeric(data.(fieldName)) && numel(data.(fieldName)) == 3 && ...
        all(isfinite(data.(fieldName)(:)))
    value = double(data.(fieldName)(:));
end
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

function value = config_vector_allow_inf(config, fieldName, defaultValue)
value = defaultValue;
if isstruct(config) && isfield(config, fieldName) && ...
        isnumeric(config.(fieldName)) && ...
        numel(config.(fieldName)) == numel(defaultValue) && ...
        all(~isnan(config.(fieldName)(:)))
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
