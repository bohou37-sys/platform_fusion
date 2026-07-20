function [session, tracks, identity, frameInfo] = ...
    step_track_master_online(session, allSensorMeas, ...
    ownshipState, currentTime, frameIndex)
%STEP_TRACK_MASTER_ONLINE 处理一帧实时 track-master 量测。
if nargin < 5 || isempty(frameIndex)
    frameIndex = session.frameCount + 1;
end
if currentTime < session.lastTime - 1e-9
    error('step_track_master_online:NonMonotonicTime', ...
        'currentTime must not move backwards within one session.');
end
frameTimer = tic;
ownshipFusion = track_master_ownship_to_fusion( ...
    ownshipState, session.refLlaDeg);
context = struct('refLlaDeg', session.refLlaDeg, ...
    'ownshipPositionEnu', ownshipFusion.positionEnu, ...
    'ownshipVelocityEnu', ownshipFusion.velocityEnu, ...
    'time', currentTime);
[measurements, adapterStats] = track_master_measurements_to_fusion( ...
    allSensorMeas, context);
measurements = apply_measurement_uncertainty_floors( ...
    measurements, session.fusionConfig);

[session.trackBank, session.nextTrackId, assignedTrackId, ...
    session.lowDimMeasurementCache] = ...
    update_measurement_fusion_track_bank(session.trackBank, ...
    session.nextTrackId, measurements, currentTime, ...
    session.sensorConfig, session.associationMethod, ...
    session.updateMethod, session.fusionConfig, ...
    session.lowDimMeasurementCache);
[tracks, identity] = fusion_tracks_to_track_master( ...
    session.trackBank, ownshipFusion, session.refLlaDeg, currentTime);

assignedMask = assignedTrackId > 0;
associationBySensor = count_by_sensor(adapterStats.sensorId, ...
    assignedMask, session.sensorNumber);
missBySensor = count_by_sensor(adapterStats.sensorId, ...
    ~assignedMask, session.sensorNumber);
runtimeSecond = toc(frameTimer);

frameInfo = struct();
frameInfo.frameIndex = frameIndex;
frameInfo.timeSecond = currentTime;
frameInfo.runtimeSecond = runtimeSecond;
frameInfo.convertedCount = adapterStats.converted;
frameInfo.skippedCount = adapterStats.skipped;
frameInfo.convertedCountBySensor = adapterStats.sensorCounts;
frameInfo.associationCountBySensor = associationBySensor;
frameInfo.missCountBySensor = missBySensor;
frameInfo.rawTruthId = adapterStats.rawTruthId;
frameInfo.measurementSensorId = adapterStats.sensorId;
frameInfo.assignedTrackId = assignedTrackId;
frameInfo.trackCount = numel(session.trackBank);
frameInfo.confirmedTrackCount = sum([session.trackBank.confirmed]);
frameInfo.lowDimCacheCount = numel(session.lowDimMeasurementCache);

session.lastTime = currentTime;
session.frameCount = session.frameCount + 1;
session.convertedCountBySensor = session.convertedCountBySensor + ...
    adapterStats.sensorCounts;
session.associationCountBySensor = session.associationCountBySensor + ...
    associationBySensor;
session.missCountBySensor = session.missCountBySensor + missBySensor;
session.skippedMeasurementCount = session.skippedMeasurementCount + ...
    adapterStats.skipped;
session.frameRuntimeSecond(end + 1) = runtimeSecond;
session.trackCount(end + 1) = numel(session.trackBank);
session.confirmedTrackCount(end + 1) = ...
    sum([session.trackBank.confirmed]);
if session.storeHistory
    session.trackHistory{end + 1} = tracks;
    session.frameDiagnostics{end + 1} = frameInfo;
end
end

function measurements = apply_measurement_uncertainty_floors( ...
    measurements, config)
if isempty(measurements) || ~isfield(config, 'radarRangeRateSigmaFloor')
    return;
end
sigmaFloor = config.radarRangeRateSigmaFloor;
if ~isfinite(sigmaFloor) || sigmaFloor <= 0
    return;
end
for index = 1:numel(measurements)
    if strcmp(measurements(index).kind, 'radar4d') && ...
            size(measurements(index).R, 1) >= 4
        measurements(index).R(4, 4) = max( ...
            measurements(index).R(4, 4), sigmaFloor^2);
    end
end
end

function count = count_by_sensor(sensorId, mask, sensorNumber)
count = zeros(1, sensorNumber);
for sensorIndex = 1:sensorNumber
    count(sensorIndex) = sum(sensorId == sensorIndex & mask);
end
end
