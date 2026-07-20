function result = finalize_track_master_online(session, groundTruth)
%FINALIZE_TRACK_MASTER_ONLINE 汇总处理时延和可选真值评估指标。
if nargin < 2
    groundTruth = [];
end
result = struct();
result.inputLevel = 'track_master_live_native_measurement';
result.frameCount = session.frameCount;
result.sensorNames = session.sensorNames;
result.convertedCountBySensor = session.convertedCountBySensor;
result.associationCountBySensor = session.associationCountBySensor;
result.missCountBySensor = session.missCountBySensor;
result.skippedMeasurementCount = session.skippedMeasurementCount;
result.finalTrackBank = session.trackBank;
result.finalTrackCount = numel(session.trackBank);
result.finalConfirmedTrackCount = sum([session.trackBank.confirmed]);
result.trackCount = session.trackCount;
result.confirmedTrackCount = session.confirmedTrackCount;
result.frameRuntimeSecond = session.frameRuntimeSecond;
result.meanFrameRuntimeSecond = mean_or_nan(session.frameRuntimeSecond);
result.p95FrameRuntimeSecond = percentile95(session.frameRuntimeSecond);
result.maxFrameRuntimeSecond = max_or_nan(session.frameRuntimeSecond);
dt = option_value(session.simConfig, 'dt', NaN);
if isfinite(dt)
    result.deadlineMissCount = sum(session.frameRuntimeSecond > dt);
else
    result.deadlineMissCount = NaN;
end
result.trackHistory = session.trackHistory;
result.frameDiagnostics = session.frameDiagnostics;
result.metrics = empty_metrics();
if ~isempty(groundTruth) && session.storeHistory
    result.metrics = evaluate_online_history(session, groundTruth);
end
end

function metrics = evaluate_online_history(session, groundTruth)
frameNumber = min(session.frameCount, ...
    size(groundTruth.ownship_traj.pos_ecef, 2));
targetNumber = groundTruth.n_targets;
maximumDistance = 10e3;
positionError = nan(targetNumber, frameNumber);
velocityError = nan(targetNumber, frameNumber);
matchedCount = 0;
falseTrackCountByFrame = zeros(1, frameNumber);
establishedTrackCountByFrame = zeros(1, frameNumber);
correctCount = 0;
wrongCount = 0;
missCount = 0;
estimatedCount = 0;
idSwitchCount = 0;
previousTruthByTrack = containers.Map('KeyType', 'double', ...
    'ValueType', 'double');

for frameIndex = 1:frameNumber
    tracks = session.trackHistory{frameIndex};
    diagnostics = session.frameDiagnostics{frameIndex};
    truthPosition = zeros(targetNumber, 3);
    truthVelocity = zeros(targetNumber, 3);
    truthId = zeros(1, targetNumber);
    for targetIndex = 1:targetNumber
        truthPosition(targetIndex, :) = ...
            groundTruth.target_traj(targetIndex).pos_ecef(:, frameIndex)';
        truthVelocity(targetIndex, :) = ...
            groundTruth.target_traj(targetIndex).vel_ecef(:, frameIndex)';
        truthId(targetIndex) = groundTruth.target_info(targetIndex).id;
    end

    allTrackTruth = assign_tracks_to_truth(tracks, truthPosition, ...
        truthId, maximumDistance);
    for trackIndex = 1:numel(tracks)
        mappedTruth = allTrackTruth(trackIndex);
        if mappedTruth <= 0
            continue;
        end
        trackId = tracks(trackIndex).id;
        if isKey(previousTruthByTrack, trackId) && ...
                previousTruthByTrack(trackId) ~= mappedTruth
            idSwitchCount = idSwitchCount + 1;
        end
        previousTruthByTrack(trackId) = mappedTruth;
    end

    % coasting仍是已经确认的航迹，只是当前帧暂时没有位置能力量测；
    % 评估覆盖率和状态误差时不能把它当作未确认航迹删除。
    establishedMask = ismember(string({tracks.status}), ...
        ["confirmed", "coasting"]);
    establishedTracks = tracks(establishedMask);
    establishedTruth = assign_tracks_to_truth(establishedTracks, ...
        truthPosition, truthId, maximumDistance);
    establishedTrackCountByFrame(frameIndex) = numel(establishedTracks);
    falseTrackCountByFrame(frameIndex) = ...
        sum(establishedTruth <= 0);
    for trackIndex = 1:numel(establishedTracks)
        mappedTruth = establishedTruth(trackIndex);
        if mappedTruth <= 0
            continue;
        end
        targetIndex = find(truthId == mappedTruth, 1);
        positionError(targetIndex, frameIndex) = norm( ...
            establishedTracks(trackIndex).pos_ecef - ...
            truthPosition(targetIndex, :));
        velocityError(targetIndex, frameIndex) = norm( ...
            establishedTracks(trackIndex).vel_ecef - ...
            truthVelocity(targetIndex, :));
        matchedCount = matchedCount + 1;
    end

    for measurementIndex = 1:numel(diagnostics.rawTruthId)
        rawTruth = diagnostics.rawTruthId(measurementIndex);
        assignedTrack = diagnostics.assignedTrackId(measurementIndex);
        if rawTruth <= 0
            continue;
        end
        if assignedTrack <= 0
            missCount = missCount + 1;
            continue;
        end
        estimatedCount = estimatedCount + 1;
        trackIndex = find([tracks.id] == assignedTrack, 1);
        if ~isempty(trackIndex) && allTrackTruth(trackIndex) == rawTruth
            correctCount = correctCount + 1;
        else
            wrongCount = wrongCount + 1;
        end
    end
end

metrics = empty_metrics();
validPosition = positionError(isfinite(positionError));
validVelocity = velocityError(isfinite(velocityError));
if ~isempty(validPosition)
    metrics.positionRMSE = sqrt(mean(validPosition.^2));
    metrics.overall_rmse_m = metrics.positionRMSE;
end
if ~isempty(validVelocity)
    metrics.velocityRMSE = sqrt(mean(validVelocity.^2));
end
metrics.trackCoverageRate = matchedCount / max(targetNumber * frameNumber, 1);
metrics.falseTrackCountByFrame = falseTrackCountByFrame;
metrics.establishedTrackCountByFrame = establishedTrackCountByFrame;
metrics.falseTrackSampleCount = sum(falseTrackCountByFrame);
metrics.establishedTrackSampleCount = sum(establishedTrackCountByFrame);
metrics.falseTrackRate = metrics.falseTrackSampleCount / ...
    max(metrics.establishedTrackSampleCount, 1);
metrics.finalFalseTrackCount = falseTrackCountByFrame(end);
metrics.maxFalseTrackCount = max(falseTrackCountByFrame);
metrics.correctAssociationCount = correctCount;
metrics.wrongAssociationCount = wrongCount;
metrics.missAssociationCount = missCount;
metrics.estimatedAssociationCount = estimatedCount;
metrics.idSwitchCount = idSwitchCount;
metrics.positionError = positionError;
metrics.velocityError = velocityError;
metrics.per_track = repmat(struct('id', 0, 'rmse_m', NaN), 1, targetNumber);
for targetIndex = 1:targetNumber
    metrics.per_track(targetIndex).id = groundTruth.target_info(targetIndex).id;
    targetError = positionError(targetIndex, :);
    targetError = targetError(isfinite(targetError));
    if ~isempty(targetError)
        metrics.per_track(targetIndex).rmse_m = sqrt(mean(targetError.^2));
    end
end
end

function trackTruth = assign_tracks_to_truth(tracks, truthPosition, ...
    truthId, maximumDistance)
trackTruth = zeros(1, numel(tracks));
if isempty(tracks)
    return;
end
cost = inf(size(truthPosition, 1), numel(tracks));
for targetIndex = 1:size(truthPosition, 1)
    for trackIndex = 1:numel(tracks)
        distance = norm(tracks(trackIndex).pos_ecef - ...
            truthPosition(targetIndex, :));
        if distance <= maximumDistance
            cost(targetIndex, trackIndex) = distance;
        end
    end
end
assignment = global_assignment_simple(cost, maximumDistance);
for targetIndex = 1:numel(assignment)
    if assignment(targetIndex) > 0
        trackTruth(assignment(targetIndex)) = truthId(targetIndex);
    end
end
end

function metrics = empty_metrics()
metrics = struct('positionRMSE', NaN, 'velocityRMSE', NaN, ...
    'overall_rmse_m', NaN, 'trackCoverageRate', NaN, ...
    'falseTrackCountByFrame', zeros(1, 0), ...
    'establishedTrackCountByFrame', zeros(1, 0), ...
    'falseTrackSampleCount', 0, 'establishedTrackSampleCount', 0, ...
    'falseTrackRate', 0, 'finalFalseTrackCount', 0, ...
    'maxFalseTrackCount', 0, ...
    'correctAssociationCount', 0, 'wrongAssociationCount', 0, ...
    'missAssociationCount', 0, 'estimatedAssociationCount', 0, ...
    'idSwitchCount', 0, 'positionError', [], 'velocityError', [], ...
    'per_track', []);
end

function value = mean_or_nan(data)
if isempty(data), value = NaN; else, value = mean(data); end
end

function value = max_or_nan(data)
if isempty(data), value = NaN; else, value = max(data); end
end

function value = percentile95(data)
if isempty(data)
    value = NaN;
    return;
end
data = sort(data(:));
value = data(max(1, ceil(0.95 * numel(data))));
end
