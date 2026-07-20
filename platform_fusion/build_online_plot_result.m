function plotResult = build_online_plot_result(jointResult, options)
%BUILD_ONLINE_PLOT_RESULT 将在线联合运行结果转换为平台融合绘图数据。
%
% 本函数只用于显示和评估，不会把真值或目标编号反馈给在线关联算法。

if nargin < 2 || isempty(options)
    options = struct();
end

if ~isfield(jointResult, 'ground_truth') || ~isfield(jointResult, 'sim_config')
    error('build_online_plot_result:InvalidInput', ...
        'jointResult must contain ground_truth and sim_config.');
end

groundTruth = jointResult.ground_truth;
simConfig = jointResult.sim_config;
if isfield(jointResult, 'fusion_online')
    onlineResult = jointResult.fusion_online;
else
    onlineResult = struct();
end
trackHistory = get_track_history(jointResult, onlineResult);

targetNumber = groundTruth.n_targets;
truthFrameNumber = size(groundTruth.ownship_traj.pos_ecef, 2);
frameNumber = min(numel(trackHistory), truthFrameNumber);
if isfield(onlineResult, 'frameCount') && onlineResult.frameCount > 0
    frameNumber = min(frameNumber, onlineResult.frameCount);
end
maximumDistance = option_value_local(options, 'evaluationMaximumDistance', 10e3);
dt = option_value_local(simConfig, 'dt', 0.1);
refLlaDeg = option_value_local(simConfig, 'ref_lla', [0, 0, 0]);

rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);

truthState = nan(6, targetNumber, frameNumber);
fusedState = nan(6, targetNumber, frameNumber);
% 记录每个真值显示槽位在每一帧实际对应的系统航迹号。
% fusedState仍用于评估；绘图层用该字段识别逐帧重映射造成的航迹换号，
% 避免把两条不同系统航迹强行连接成一条大跨度虚线。
fusedTrackId = zeros(targetNumber, frameNumber);
ownshipStateHistory = repmat(struct('positionEnu', zeros(3, 1), ...
    'velocityEnu', zeros(3, 1), 'positionLlaDeg', zeros(1, 3)), ...
    1, frameNumber);
positionError = nan(targetNumber, frameNumber);
velocityError = nan(targetNumber, frameNumber);
targetTruthId = target_truth_id_list(groundTruth, targetNumber);

associationSummary = init_association_summary(frameNumber);
correctAssociationCount = 0;
wrongAssociationCount = 0;
missAssociationCount = 0;
estimatedAssociationCount = 0;
matchedCount = 0;
falseTrackCountByFrame = zeros(1, frameNumber);
establishedTrackCountByFrame = zeros(1, frameNumber);

for frameIndex = 1:frameNumber
    ownshipPositionEcef = groundTruth.ownship_traj.pos_ecef(:, frameIndex);
    ownshipVelocityEcef = groundTruth.ownship_traj.vel_ecef(:, frameIndex);
    ownshipPositionEnu = rotation * (ownshipPositionEcef(:) - refEcef(:));
    ownshipVelocityEnu = rotation * ownshipVelocityEcef(:);
    ownshipStateHistory(frameIndex).positionEnu = ownshipPositionEnu(:);
    ownshipStateHistory(frameIndex).velocityEnu = ownshipVelocityEnu(:);
    if isfield(groundTruth.ownship_traj, 'pos_lla')
        ownshipStateHistory(frameIndex).positionLlaDeg = ...
            groundTruth.ownship_traj.pos_lla(:, frameIndex)';
    end

    truthPositionEcef = zeros(targetNumber, 3);
    truthVelocityEcef = zeros(targetNumber, 3);
    for targetIndex = 1:targetNumber
        targetPositionEcef = ...
            groundTruth.target_traj(targetIndex).pos_ecef(:, frameIndex);
        targetVelocityEcef = ...
            groundTruth.target_traj(targetIndex).vel_ecef(:, frameIndex);
        targetPositionEnu = rotation * (targetPositionEcef(:) - refEcef(:));
        targetVelocityEnu = rotation * targetVelocityEcef(:);
        truthState(:, targetIndex, frameIndex) = ...
            [targetPositionEnu(:) - ownshipPositionEnu(:); ...
             targetVelocityEnu(:) - ownshipVelocityEnu(:)];
        truthPositionEcef(targetIndex, :) = targetPositionEcef(:)';
        truthVelocityEcef(targetIndex, :) = targetVelocityEcef(:)';
    end

    % 关联统计必须使用全部活动航迹，否则量测已分配到tentative/coasting
    % 航迹时，会因为评估侧先过滤航迹而被错误计为wrong association。
    allTracks = trackHistory{frameIndex};
    allTrackTruthId = assign_tracks_to_truth_local(allTracks, ...
        truthPositionEcef, targetTruthId, maximumDistance);

    % 状态误差和轨迹绘图发布已建立航迹：confirmed及其暂时失配状态
    % coasting。tentative航迹只参加关联诊断，不进入正式轨迹显示。
    tracks = established_tracks_only(allTracks);
    trackTruthId = assign_tracks_to_truth_local(tracks, truthPositionEcef, ...
        targetTruthId, maximumDistance);
    establishedTrackCountByFrame(frameIndex) = numel(tracks);
    falseTrackCountByFrame(frameIndex) = sum(trackTruthId <= 0);
    for trackIndex = 1:numel(tracks)
        rawTruthId = trackTruthId(trackIndex);
        if rawTruthId <= 0 || ~is_established_track(tracks(trackIndex))
            continue;
        end
        targetIndex = find(targetTruthId == rawTruthId, 1);
        if isempty(targetIndex)
            continue;
        end
        trackPositionEnu = rotation * ...
            (tracks(trackIndex).pos_ecef(:) - refEcef(:));
        trackVelocityEnu = rotation * tracks(trackIndex).vel_ecef(:);
        fusedState(:, targetIndex, frameIndex) = ...
            [trackPositionEnu(:) - ownshipPositionEnu(:); ...
             trackVelocityEnu(:) - ownshipVelocityEnu(:)];
        fusedTrackId(targetIndex, frameIndex) = tracks(trackIndex).id;
        positionError(targetIndex, frameIndex) = norm( ...
            tracks(trackIndex).pos_ecef(:)' - truthPositionEcef(targetIndex, :));
        velocityError(targetIndex, frameIndex) = norm( ...
            tracks(trackIndex).vel_ecef(:)' - truthVelocityEcef(targetIndex, :));
        matchedCount = matchedCount + 1;
    end

    diagnostics = frame_diagnostics_at(onlineResult, frameIndex);
    [associationSummary, correctAssociationCount, wrongAssociationCount, ...
        missAssociationCount, estimatedAssociationCount] = ...
        update_frame_association_summary(associationSummary, frameIndex, ...
        diagnostics, allTracks, allTrackTruthId, correctAssociationCount, ...
        wrongAssociationCount, missAssociationCount, ...
        estimatedAssociationCount);
end

validPositionError = positionError(isfinite(positionError));
validVelocityError = velocityError(isfinite(velocityError));

plotResult = struct();
plotResult.inputLevel = 'track_master_live_native_measurement';
plotResult.frameCount = frameNumber;
plotResult.rawFrameCount = frameNumber;
plotResult.sourceFrameIndex = 1:frameNumber;
plotResult.timeAxisSecond = (1:frameNumber) * dt;
plotResult.targetNumber = targetNumber;
plotResult.refLlaDeg = refLlaDeg;
plotResult.trackMasterConfig = simConfig;
plotResult.truthState = truthState;
plotResult.fusedState = fusedState;
plotResult.fusedTrackId = fusedTrackId;
plotResult.ownshipStateHistory = ownshipStateHistory;
plotResult.positionError = positionError;
plotResult.velocityError = velocityError;
plotResult.positionRMSE = rmse_or_nan(validPositionError);
plotResult.velocityRMSE = rmse_or_nan(validVelocityError);
plotResult.trackCoverageRate = matchedCount / max(targetNumber * frameNumber, 1);
plotResult.falseTrackCountByFrame = falseTrackCountByFrame;
plotResult.establishedTrackCountByFrame = establishedTrackCountByFrame;
plotResult.falseTrackPercentByFrame = 100 * falseTrackCountByFrame ./ ...
    max(establishedTrackCountByFrame, 1);
plotResult.falseTrackSampleCount = sum(falseTrackCountByFrame);
plotResult.establishedTrackSampleCount = sum(establishedTrackCountByFrame);
plotResult.falseTrackRate = plotResult.falseTrackSampleCount / ...
    max(plotResult.establishedTrackSampleCount, 1);
plotResult.finalFalseTrackCount = falseTrackCountByFrame(end);
plotResult.maxFalseTrackCount = max(falseTrackCountByFrame);
plotResult.correctAssociationCount = correctAssociationCount;
plotResult.wrongAssociationCount = wrongAssociationCount;
plotResult.missAssociationCount = missAssociationCount;
plotResult.estimatedAssociationCount = estimatedAssociationCount;
plotResult.trueDetectionCount = correctAssociationCount + ...
    wrongAssociationCount + missAssociationCount;
plotResult.associationFrameSummary = finalize_association_summary( ...
    associationSummary);
plotResult.trackCount = field_or_count_tracks(onlineResult, ...
    trackHistory, 'trackCount', frameNumber);
plotResult.confirmedTrackCount = field_or_count_tracks(onlineResult, ...
    trackHistory, 'confirmedTrackCount', frameNumber);
plotResult.frameRuntimeSecond = field_or_default(onlineResult, ...
    'frameRuntimeSecond', nan(1, frameNumber));
plotResult.meanFrameRuntimeSecond = mean(plotResult.frameRuntimeSecond, ...
    'omitnan');
plotResult.fusionTrackBank = field_or_default(onlineResult, ...
    'finalTrackBank', []);
plotResult.sensorConfig = struct('name', ...
    {{'track-master radar', 'track-master EO/IR', 'track-master ESM', ...
    'track-master IFF', 'track-master TCAS', 'track-master ADS-B'}});
end

function tracks = established_tracks_only(tracks)
if isempty(tracks)
    return;
end
tracks = tracks(arrayfun(@is_established_track, tracks));
end

function trackHistory = get_track_history(jointResult, onlineResult)
if isfield(onlineResult, 'trackHistory') && ~isempty(onlineResult.trackHistory)
    trackHistory = onlineResult.trackHistory;
elseif isfield(jointResult, 'fusion_tracks_history') && ...
        ~isempty(jointResult.fusion_tracks_history)
    trackHistory = jointResult.fusion_tracks_history;
else
    trackHistory = {};
end
end

function truthId = target_truth_id_list(groundTruth, targetNumber)
truthId = 1:targetNumber;
if ~isfield(groundTruth, 'target_info')
    return;
end
for targetIndex = 1:targetNumber
    info = groundTruth.target_info(targetIndex);
    if isfield(info, 'id') && ~isempty(info.id)
        truthId(targetIndex) = info.id;
    end
end
end

function trackTruthId = assign_tracks_to_truth_local(tracks, truthPosition, ...
    truthId, maximumDistance)
trackTruthId = zeros(1, numel(tracks));
if isempty(tracks) || isempty(truthPosition)
    return;
end
cost = inf(size(truthPosition, 1), numel(tracks));
for targetIndex = 1:size(truthPosition, 1)
    for trackIndex = 1:numel(tracks)
        cost(targetIndex, trackIndex) = norm( ...
            tracks(trackIndex).pos_ecef(:)' - truthPosition(targetIndex, :));
    end
end
assignment = global_assignment_simple(cost, maximumDistance);
for targetIndex = 1:numel(assignment)
    if assignment(targetIndex) > 0
        trackTruthId(assignment(targetIndex)) = truthId(targetIndex);
    end
end
end

function tf = is_established_track(track)
tf = false;
if isfield(track, 'status')
    tf = ismember(string(track.status), ["confirmed", "coasting"]);
elseif isfield(track, 'confirmed')
    tf = logical(track.confirmed);
end
end

function summary = init_association_summary(frameNumber)
summary = struct();
summary.correctCount = zeros(1, frameNumber);
summary.wrongCount = zeros(1, frameNumber);
summary.missCount = zeros(1, frameNumber);
summary.assignedCount = zeros(1, frameNumber);
summary.correctPercent = zeros(1, frameNumber);
summary.wrongPercent = zeros(1, frameNumber);
summary.missPercent = zeros(1, frameNumber);
summary.cumulativeCorrectPercent = zeros(1, frameNumber);
summary.cumulativeCorrect = zeros(1, frameNumber);
summary.cumulativeTrue = zeros(1, frameNumber);
end

function diagnostics = frame_diagnostics_at(onlineResult, frameIndex)
diagnostics = struct('rawTruthId', zeros(1, 0), ...
    'assignedTrackId', zeros(1, 0));
if ~isfield(onlineResult, 'frameDiagnostics') || ...
        numel(onlineResult.frameDiagnostics) < frameIndex || ...
        isempty(onlineResult.frameDiagnostics{frameIndex})
    return;
end
diagnostics = onlineResult.frameDiagnostics{frameIndex};
if ~isfield(diagnostics, 'rawTruthId')
    diagnostics.rawTruthId = zeros(1, 0);
end
if ~isfield(diagnostics, 'assignedTrackId')
    diagnostics.assignedTrackId = zeros(1, numel(diagnostics.rawTruthId));
end
end

function [summary, correctTotal, wrongTotal, missTotal, estimatedTotal] = ...
    update_frame_association_summary(summary, frameIndex, diagnostics, ...
    tracks, trackTruthId, correctTotal, wrongTotal, missTotal, ...
    estimatedTotal)
rawTruthId = diagnostics.rawTruthId(:)';
assignedTrackId = diagnostics.assignedTrackId(:)';
if isempty(rawTruthId)
    summary = update_percentages(summary, frameIndex, correctTotal, ...
        wrongTotal, missTotal);
    return;
end
trackId = zeros(1, numel(tracks));
if ~isempty(tracks) && isfield(tracks, 'id')
    trackId = [tracks.id];
end
for reportIndex = 1:numel(rawTruthId)
    rawTruth = rawTruthId(reportIndex);
    if rawTruth <= 0
        continue;
    end
    assignedTrack = assignedTrackId(reportIndex);
    if assignedTrack <= 0
        summary.missCount(frameIndex) = summary.missCount(frameIndex) + 1;
        missTotal = missTotal + 1;
        continue;
    end
    summary.assignedCount(frameIndex) = summary.assignedCount(frameIndex) + 1;
    estimatedTotal = estimatedTotal + 1;
    trackIndex = find(trackId == assignedTrack, 1);
    if ~isempty(trackIndex) && trackTruthId(trackIndex) == rawTruth
        summary.correctCount(frameIndex) = ...
            summary.correctCount(frameIndex) + 1;
        correctTotal = correctTotal + 1;
    else
        summary.wrongCount(frameIndex) = summary.wrongCount(frameIndex) + 1;
        wrongTotal = wrongTotal + 1;
    end
end
summary = update_percentages(summary, frameIndex, correctTotal, ...
    wrongTotal, missTotal);
end

function summary = update_percentages(summary, frameIndex, correctTotal, ...
    wrongTotal, missTotal)
frameTrue = summary.correctCount(frameIndex) + ...
    summary.wrongCount(frameIndex) + summary.missCount(frameIndex);
frameEstimated = summary.correctCount(frameIndex) + ...
    summary.wrongCount(frameIndex);
summary.correctPercent(frameIndex) = 100 * ...
    summary.correctCount(frameIndex) / max(frameTrue, 1);
summary.wrongPercent(frameIndex) = 100 * ...
    summary.wrongCount(frameIndex) / max(frameEstimated, 1);
summary.missPercent(frameIndex) = 100 * ...
    summary.missCount(frameIndex) / max(frameTrue, 1);
summary.cumulativeCorrect(frameIndex) = correctTotal;
summary.cumulativeTrue(frameIndex) = correctTotal + wrongTotal + missTotal;
summary.cumulativeCorrectPercent(frameIndex) = 100 * correctTotal / ...
    max(correctTotal + wrongTotal + missTotal, 1);
end

function summary = finalize_association_summary(summary)
for frameIndex = 2:numel(summary.cumulativeCorrect)
    if summary.cumulativeTrue(frameIndex) == 0
        summary.cumulativeCorrect(frameIndex) = ...
            summary.cumulativeCorrect(frameIndex - 1);
        summary.cumulativeTrue(frameIndex) = ...
            summary.cumulativeTrue(frameIndex - 1);
        summary.cumulativeCorrectPercent(frameIndex) = ...
            summary.cumulativeCorrectPercent(frameIndex - 1);
    end
end
summary = rmfield(summary, {'cumulativeCorrect', 'cumulativeTrue'});
end

function value = field_or_count_tracks(onlineResult, trackHistory, ...
    fieldName, frameNumber)
if isfield(onlineResult, fieldName) && ~isempty(onlineResult.(fieldName))
    value = onlineResult.(fieldName);
    value = value(1:min(frameNumber, numel(value)));
    if numel(value) < frameNumber
        value(end + 1:frameNumber) = value(end);
    end
    return;
end
value = zeros(1, frameNumber);
for frameIndex = 1:frameNumber
    tracks = trackHistory{frameIndex};
    if strcmp(fieldName, 'confirmedTrackCount')
        value(frameIndex) = sum(arrayfun(@is_established_track, tracks));
    else
        value(frameIndex) = numel(tracks);
    end
end
end

function value = rmse_or_nan(data)
if isempty(data)
    value = NaN;
else
    value = sqrt(mean(data(:).^2));
end
end

function value = field_or_default(s, fieldName, defaultValue)
if isstruct(s) && isfield(s, fieldName) && ~isempty(s.(fieldName))
    value = s.(fieldName);
else
    value = defaultValue;
end
end

function value = option_value_local(s, fieldName, defaultValue)
value = field_or_default(s, fieldName, defaultValue);
end
