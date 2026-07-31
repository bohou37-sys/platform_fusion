function [trackBank, nextTrackId, measurements] = ...
        update_eoir_bearing_track_bank(trackBank, nextTrackId, ...
        measurements, currentTime, config)
%UPDATE_EOIR_BEARING_TRACK_BANK 维护 EOIR 方位/俯仰短轨迹并赋予本地编号。
% 该编号不使用 truthId，不生成伪距离；仅为后续雷达-EOIR联合量测提供
% 可跨帧保持的光电角度簇标识。

if nargin < 1 || isempty(trackBank)
    trackBank = repmat(eoir_bearing_track_template(), 0, 1);
end
if nargin < 2 || isempty(nextTrackId)
    nextTrackId = 1;
end
if isempty(measurements)
    return;
end

eoirIndex = find(arrayfun(@is_eoir_bearing, measurements));
if isempty(eoirIndex)
    trackBank = predict_and_prune(trackBank, currentTime, config);
    return;
end

trackBank = predict_and_prune(trackBank, currentTime, config);
measurementNumber = numel(eoirIndex);
trackNumber = numel(trackBank);
cost = inf(trackNumber, measurementNumber);
gate = config_value(config, 'eoirBearingTrackGateThreshold', 25);
for trackIndex = 1:trackNumber
    for measurementIndex = 1:measurementNumber
        measurement = measurements(eoirIndex(measurementIndex));
        innovation = wrap_angle(measurement.z(1:2) - trackBank(trackIndex).state(1:2));
        covariance = trackBank(trackIndex).covariance(1:2, 1:2) + ...
            measurement.R(1:2, 1:2) + eye(2) * 1e-10;
        value = innovation' * (covariance \ innovation);
        if isfinite(value) && value <= gate
            cost(trackIndex, measurementIndex) = value;
        end
    end
end

assignedTrack = zeros(1, measurementNumber);
assignedMeasurement = false(1, measurementNumber);
if ~isempty(cost)
    [row, column, value] = find(cost);
    [~, order] = sort(value, 'ascend');
    usedTrack = false(1, trackNumber);
    for orderIndex = 1:numel(order)
        trackIndex = row(order(orderIndex));
        measurementIndex = column(order(orderIndex));
        if usedTrack(trackIndex) || assignedMeasurement(measurementIndex)
            continue;
        end
        % 只有在角度域唯一时才把本帧量测续接到既有光电短轨迹。
        alternatives = sort(cost(:, measurementIndex), 'ascend');
        alternatives = alternatives(isfinite(alternatives));
        margin = config_value(config, 'eoirBearingTrackAmbiguityMargin', 1.0);
        if margin > 0 && numel(alternatives) >= 2 && ...
                alternatives(2) - alternatives(1) < margin
            continue;
        end
        usedTrack(trackIndex) = true;
        assignedMeasurement(measurementIndex) = true;
        assignedTrack(measurementIndex) = trackIndex;
    end
end

for measurementIndex = 1:measurementNumber
    sourceIndex = eoirIndex(measurementIndex);
    measurement = measurements(sourceIndex);
    trackIndex = assignedTrack(measurementIndex);
    if trackIndex <= 0
        track = eoir_bearing_track_template();
        track.trackId = nextTrackId;
        nextTrackId = nextTrackId + 1;
        track.state(1:2) = measurement.z(1:2);
        track.covariance(1:2, 1:2) = measurement.R(1:2, 1:2);
        track.lastTime = currentTime;
        track.hitCount = 1;
        trackBank(end + 1, 1) = track; %#ok<AGROW>
        trackIndex = numel(trackBank);
    else
        trackBank(trackIndex) = update_track(trackBank(trackIndex), measurement, currentTime);
    end
    measurement.targetIdentifier = 900000000 + trackBank(trackIndex).trackId;
    measurement.reportedAttributes.eoir_bearing_track_id = trackBank(trackIndex).trackId;
    measurements(sourceIndex) = measurement;
end
end

function trackBank = predict_and_prune(trackBank, currentTime, config)
if isempty(trackBank)
    return;
end
maximumAge = config_value(config, 'eoirBearingTrackMaximumAgeSecond', 0.5);
keep = false(1, numel(trackBank));
for index = 1:numel(trackBank)
    deltaTime = currentTime - trackBank(index).lastTime;
    if ~isfinite(deltaTime) || deltaTime > maximumAge + 1e-9
        continue;
    end
    if deltaTime > 1e-9
        transition = [eye(2), deltaTime * eye(2); zeros(2), eye(2)];
        q = deg2rad(config_value(config, 'eoirBearingTrackRateSigmaDegPerSecond', 1.5))^2;
        process = diag([q * max(deltaTime, eps)^3 / 3, q * max(deltaTime, eps)^3 / 3, ...
            q * max(deltaTime, eps), q * max(deltaTime, eps)]);
        trackBank(index).state = transition * trackBank(index).state;
        trackBank(index).state(1:2) = wrap_angle(trackBank(index).state(1:2));
        trackBank(index).covariance = transition * trackBank(index).covariance * transition' + process;
        trackBank(index).lastTime = currentTime;
        trackBank(index).missCount = trackBank(index).missCount + 1;
    end
    keep(index) = true;
end
trackBank = trackBank(keep);
end

function track = update_track(track, measurement, currentTime)
measurementMatrix = [eye(2), zeros(2)];
innovation = wrap_angle(measurement.z(1:2) - measurementMatrix * track.state);
innovationCovariance = measurementMatrix * track.covariance * measurementMatrix' + measurement.R(1:2, 1:2);
gain = (track.covariance * measurementMatrix') / innovationCovariance;
track.state = track.state + gain * innovation;
track.state(1:2) = wrap_angle(track.state(1:2));
track.covariance = (eye(4) - gain * measurementMatrix) * track.covariance;
track.covariance = (track.covariance + track.covariance') / 2 + eye(4) * 1e-12;
track.lastTime = currentTime;
track.hitCount = track.hitCount + 1;
track.missCount = 0;
end

function tf = is_eoir_bearing(measurement)
tf = measurement.sensorId == 2 && strcmp(measurement.kind, 'bearing2d') && ...
    numel(measurement.z) >= 2 && size(measurement.R, 1) >= 2;
end

function value = wrap_angle(value)
value = value(:);
for index = 1:numel(value)
    value(index) = atan2(sin(value(index)), cos(value(index)));
end
end

function value = config_value(config, name, defaultValue)
value = defaultValue;
if isstruct(config) && isfield(config, name) && ~isempty(config.(name))
    value = config.(name);
end
end
