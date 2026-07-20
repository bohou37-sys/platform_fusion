function [trackBank, nextLocalTrackId, localState, localCovariance, ...
    localSensorId, localTruthId, localTrackId, localTargetIdentifier, ...
    localType, localSide, localRcs, localQuality, localNumber, ...
    detectedMask, auxiliaryMeasurements, auxiliaryReportCount] = ...
    update_local_tracks_from_measurements( ...
    trackBank, nextLocalTrackId, measurements, currentTime, targetNumber, ...
    sensorConfig)
%UPDATE_LOCAL_TRACKS_FROM_MEASUREMENTS 由外部原始量测维护确认局部航迹。
% 该函数对应 generate_confirmed_local_tracks 的外部量测版本：
% 量测已经由 track-master 等外部仿真器生成。局部航迹器只使用 z/R、
% 目标标识和上报属性；truthId 仅用于仿真评分，不参与真实关联决策。

sensorNumber = numel(sensorConfig.name);
if isempty(nextLocalTrackId)
    nextLocalTrackId = ones(1, sensorNumber);
end
if numel(nextLocalTrackId) < sensorNumber
    nextLocalTrackId(end + 1:sensorNumber) = 1;
end

trackBank = predict_local_tracks(trackBank, currentTime, sensorConfig);
auxiliaryMeasurements = repmat(native_measurement_template(), 0, 1);
auxiliaryReportCount = zeros(1, sensorNumber);
for sensorId = 1:sensorNumber
    if ~sensor_is_due(sensorConfig, sensorId, currentTime)
        continue;
    end

    trackIndex = find([trackBank.sensorId] == sensorId);
    if isempty(measurements)
        sensorMeasurements = repmat(native_measurement_template(), 0, 1);
    else
        sensorMeasurements = measurements([measurements.sensorId] == sensorId);
    end

    assignment = associate_local_tracks( ...
        trackBank(trackIndex), sensorMeasurements, sensorConfig);
    assignedMeasurement = false(1, numel(sensorMeasurements));

    for row = 1:numel(trackIndex)
        bankIndex = trackIndex(row);
        column = assignment(row);
        if column > 0
            trackBank(bankIndex) = update_local_track( ...
                trackBank(bankIndex), sensorMeasurements(column), ...
                sensorConfig, currentTime);
            assignedMeasurement(column) = true;
        else
            trackBank(bankIndex).missCount = trackBank(bankIndex).missCount + 1;
        end
    end

    unassigned = find(~assignedMeasurement);
    for column = unassigned
        measurement = sensorMeasurements(column);
        [state, covariance, kinematicCapable] = ...
            initialize_local_track_from_measurement(measurement, sensorConfig);
        if ~kinematicCapable
            if is_auxiliary_angle_measurement(measurement)
                auxiliaryMeasurements(end + 1, 1) = measurement; %#ok<AGROW>
                auxiliaryReportCount(measurement.sensorId) = ...
                    auxiliaryReportCount(measurement.sensorId) + 1;
            end
            continue;
        end
        track = local_track_template();
        track.sensorId = sensorId;
        track.trackId = sensorId * 100000 + nextLocalTrackId(sensorId);
        nextLocalTrackId(sensorId) = nextLocalTrackId(sensorId) + 1;
        track.state = state;
        track.covariance = covariance;
        track.initialized = true;
        track.kinematicCapable = true;
        track.firstTime = currentTime;
        track.lastTime = currentTime;
        track = update_local_track_metadata(track, measurement);
        track.hitCount = 1;
        track.updatedThisFrame = true;
        track = confirm_local_track(track, currentTime, sensorConfig);
        trackBank(end + 1, 1) = track; %#ok<AGROW>
    end
end

trackBank = delete_stale_local_tracks(trackBank, sensorConfig);
if isempty(trackBank)
    outputTrack = repmat(local_track_template(), 0, 1);
else
    outputMask = [trackBank.confirmed] & [trackBank.updatedThisFrame];
    outputTrack = trackBank(outputMask);
end

[localState, localCovariance, localSensorId, localTruthId, ...
    localTrackId, localTargetIdentifier, localType, localSide, localRcs, ...
    localQuality, localNumber, detectedMask] = pack_local_tracks( ...
    outputTrack, targetNumber, sensorNumber);
end

function tf = is_auxiliary_angle_measurement(measurement)
tf = strcmp(measurement.kind, 'bearing2d') || ...
    strcmp(measurement.kind, 'azimuth1d') || ...
    strcmp(measurement.kind, 'range_azimuth2d');
end

function trackBank = predict_local_tracks(trackBank, currentTime, sensorConfig)
for index = 1:numel(trackBank)
    trackBank(index).updatedThisFrame = false;
    dt = currentTime - trackBank(index).lastTime;
    if dt <= 1e-12
        continue;
    end
    transition = [eye(3), dt * eye(3); zeros(3), eye(3)];
    q = sensorConfig.localTrackProcessNoiseAccelerationMps2( ...
        trackBank(index).sensorId)^2;
    processNoise = q * [dt^3 / 3 * eye(3), dt^2 / 2 * eye(3); ...
                        dt^2 / 2 * eye(3), dt * eye(3)];
    trackBank(index).state = transition * trackBank(index).state;
    trackBank(index).covariance = regularize_covariance( ...
        transition * trackBank(index).covariance * transition' + processNoise);
    trackBank(index).lastTime = currentTime;
end
end

function assignment = associate_local_tracks(tracks, measurements, sensorConfig)
trackNumber = numel(tracks);
measurementNumber = numel(measurements);
cost = inf(trackNumber, measurementNumber);
for row = 1:trackNumber
    for column = 1:measurementNumber
        measurement = measurements(column);
        if tracks(row).targetIdentifier > 0 && ...
                measurement.targetIdentifier > 0 && ...
                tracks(row).targetIdentifier ~= measurement.targetIdentifier
            continue;
        end
        sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
        [predictedMeasurement, H] = native_measurement_model( ...
            tracks(row).state, measurement.kind, sensorPosition, sensorConfig);
        innovation = wrap_innovation( ...
            measurement.z - predictedMeasurement, measurement.angleIndex);
        innovationCovariance = regularize_covariance_small( ...
            H * tracks(row).covariance * H' + measurement.R);
        normalizedInnovationSquared = innovation' * ...
            robust_symmetric_solve(innovationCovariance, innovation);
        if normalizedInnovationSquared <= sensorConfig.localTrackGateThreshold
            identifierBonus = 0;
            if tracks(row).targetIdentifier > 0 && ...
                    tracks(row).targetIdentifier == measurement.targetIdentifier
                identifierBonus = sensorConfig.localTrackIdentifierBonus;
            end
            cost(row, column) = max(0, normalizedInnovationSquared - identifierBonus);
        end
    end
end
assignment = global_assignment_simple(cost, sensorConfig.localTrackMissPenalty);
end

function track = update_local_track(track, measurement, sensorConfig, currentTime)
sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
[predictedMeasurement, H] = native_measurement_model( ...
    track.state, measurement.kind, sensorPosition, sensorConfig);
innovation = wrap_innovation( ...
    measurement.z - predictedMeasurement, measurement.angleIndex);
innovationCovariance = regularize_covariance_small( ...
    H * track.covariance * H' + measurement.R);
gain = (track.covariance * H') * ...
    robust_symmetric_solve(innovationCovariance, eye(size(innovationCovariance)));
track.state = track.state + gain * innovation;
identity = eye(6);
track.covariance = regularize_covariance( ...
    (identity - gain * H) * track.covariance * (identity - gain * H)' + ...
    gain * measurement.R * gain');
track.hitCount = track.hitCount + 1;
track.missCount = 0;
track.lastTime = currentTime;
track.updatedThisFrame = true;
track = update_local_track_metadata(track, measurement);
track = confirm_local_track(track, currentTime, sensorConfig);
end

function track = update_local_track_metadata(track, measurement)
track.truthId = measurement.truthId;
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
if track.quality <= 0
    track.quality = measurement.quality;
else
    track.quality = 0.7 * track.quality + 0.3 * measurement.quality;
end
end

function track = confirm_local_track(track, currentTime, sensorConfig)
sensorId = track.sensorId;
establishmentTime = currentTime - track.firstTime;
if track.hitCount >= sensorConfig.localTrackConfirmationHitCount(sensorId) && ...
        establishmentTime >= ...
        sensorConfig.localTrackMinimumEstablishmentSecond(sensorId) - 1e-9 && ...
        currentTime >= sensorConfig.localTrackEarliestReportSecond(sensorId) - 1e-9
    track.confirmed = true;
end
end

function trackBank = delete_stale_local_tracks(trackBank, sensorConfig)
keep = true(1, numel(trackBank));
for index = 1:numel(trackBank)
    maximumMiss = sensorConfig.localTrackMaximumMissCount( ...
        trackBank(index).sensorId);
    keep(index) = trackBank(index).missCount <= maximumMiss;
end
trackBank = trackBank(keep);
end

function [state, covariance, sensorId, truthId, trackId, targetIdentifier, ...
    typeValue, sideValue, rcsValue, quality, trackNumber, detectedMask] = ...
    pack_local_tracks(tracks, targetNumber, sensorNumber)
trackNumber = numel(tracks);
state = zeros(6, trackNumber);
covariance = zeros(6, 6, trackNumber);
sensorId = zeros(1, trackNumber);
truthId = zeros(1, trackNumber);
trackId = zeros(1, trackNumber);
targetIdentifier = zeros(1, trackNumber);
typeValue = zeros(1, trackNumber);
sideValue = -ones(1, trackNumber);
rcsValue = nan(1, trackNumber);
quality = zeros(1, trackNumber);
detectedMask = zeros(targetNumber, sensorNumber);
for index = 1:trackNumber
    state(:, index) = tracks(index).state;
    covariance(:, :, index) = tracks(index).covariance;
    sensorId(index) = tracks(index).sensorId;
    truthId(index) = tracks(index).truthId;
    trackId(index) = tracks(index).trackId;
    targetIdentifier(index) = tracks(index).targetIdentifier;
    typeValue(index) = tracks(index).typeValue;
    sideValue(index) = tracks(index).sideValue;
    rcsValue(index) = tracks(index).rcsValue;
    quality(index) = tracks(index).quality;
    if truthId(index) > 0 && truthId(index) <= targetNumber
        detectedMask(truthId(index), sensorId(index)) = 1;
    end
end
end

function innovation = wrap_innovation(innovation, angleIndex)
for index = angleIndex
    innovation(index) = atan2(sin(innovation(index)), cos(innovation(index)));
end
end

function covariance = regularize_covariance(covariance)
covariance = (covariance + covariance') / 2;
[vector, value] = eig(covariance);
diagonal = max(real(diag(value)), 1e-8);
covariance = real(vector * diag(diagonal) * vector');
covariance = (covariance + covariance') / 2;
end

function covariance = regularize_covariance_small(covariance)
covariance = (covariance + covariance') / 2;
scale = max(abs(diag(covariance)));
if isempty(scale) || ~isfinite(scale) || scale <= 0
    scale = 1;
end
covariance = covariance + eye(size(covariance)) * scale * 1e-10;
end

function solution = robust_symmetric_solve(matrix, rightHandSide)
matrix = regularize_covariance_small(matrix);
[factor, flag] = chol(matrix, 'lower');
if flag == 0
    solution = factor' \ (factor \ rightHandSide);
else
    solution = pinv(matrix, 1e-10) * rightHandSide;
end
end
