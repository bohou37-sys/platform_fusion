 function result = run_joint_online(options)
%RUN_JOINT_ONLINE 运行20目标双组交叉场景的六传感器在线联合仿真。
%
% 非回放模式默认调用 scenario_crossing_groups20。可通过
% options.scenarioOptions 覆盖 cross_time_s、lane_spacing_m、
% longitudinal_spacing_m、heading_jitter_deg 等场景参数。
% 运行方式：run_joint_online(1) 为正常全帧模式；run_joint_online(0) 为
% 快速预览模式。也可通过 options.runMode 指定：1=正常，0=预览。
% 预览每隔 previewFrameStride 帧（默认10）执行一次原有融合链，用于快速
% 观察算法行为；预览结果不可用于正式指标比较。
if nargin < 1 || isempty(options)
    options = struct();
elseif isnumeric(options) && isscalar(options)
    options = struct('runMode', options);
elseif ~isstruct(options)
    error('run_joint_online:InvalidOptions', ...
        'options must be a struct, or scalar run mode 1 (normal) / 0 (preview).');
end
runTimer = tic;
showProgress = option_value(options, 'showProgress', true);
showProgress = logical(showProgress(1));
progressIntervalPercent = option_value(options, ...
    'progressIntervalPercent', 5);
if ~isnumeric(progressIntervalPercent) || ...
        ~isscalar(progressIntervalPercent) || ...
        ~isfinite(progressIntervalPercent) || progressIntervalPercent <= 0
    progressIntervalPercent = 5;
end
progressIntervalPercent = min(max(progressIntervalPercent, 0.1), 100);
if showProgress
    fprintf('JOINT_RUN_STAGE prepare start\n');
end
platformFusionRoot = fileparts(mfilename('fullpath'));
trackMasterRoot = fileparts(platformFusionRoot);
addpath(genpath(trackMasterRoot));
addpath(platformFusionRoot);

simResultsPath = option_value(options, 'simResultsPath', '');
replayMode = ~isempty(simResultsPath);
replayMeasurementHistory = {};
if replayMode
    loaded = load(simResultsPath);
    if ~isfield(loaded, 'sim_results')
        error('run_joint_online:MissingSimResults', ...
            'The replay file must contain sim_results.');
    end
    replay = loaded.sim_results;
    simConfig = replay.sim_config;
    simConfig.verbose = option_value(options, 'verbose', false);
    groundTruth = replay.ground_truth;
    ownship = replay.ownship;
    replayMeasurementHistory = replay.sensor_meas_history;
    simConfig.n_steps = min(numel(replayMeasurementHistory), ...
        option_value(options, 'maxFrame', inf));
    simConfig.t_total = simConfig.n_steps * simConfig.dt;
    sensorConfig = struct();
else
    simConfig = default_sim_config();
    simConfig.t_total = option_value(options, ...
        'tTotal', simConfig.t_total);
    simConfig.dt = option_value(options, 'dt', simConfig.dt);
    simConfig.n_steps = round(simConfig.t_total / simConfig.dt);
    simConfig.rng_seed = option_value(options, ...
        'rngSeed', simConfig.rng_seed);
    simConfig.verbose = option_value(options, 'verbose', false);
    rng(simConfig.rng_seed);
    scenarioOptions = option_value(options, 'scenarioOptions', struct());
    if ~isfield(scenarioOptions, 'cross_time_s') || ...
            isempty(scenarioOptions.cross_time_s)
        scenarioOptions.cross_time_s = simConfig.t_total * 0.5;
    end
    scenarioFieldNames = fieldnames(scenarioOptions);
    for fieldIndex = 1:numel(scenarioFieldNames)
        fieldName = scenarioFieldNames{fieldIndex};
        simConfig.scenario.(fieldName) = scenarioOptions.(fieldName);
    end
    [ownship, targets, sensorConfig] = ...
        scenario_crossing_groups20(simConfig, scenarioOptions);
    simConfig.scenario_name = 'crossing_groups20';
    simConfig.ref_lla = [ownship.pos_lla(1), ownship.pos_lla(2), 0];
    if showProgress
        fprintf(['JOINT_RUN_STAGE ground_truth start targets=%d ', ...
            'frames=%d\n'], numel(targets), simConfig.n_steps);
    end
    groundTruth = run_ground_truth(ownship, targets, simConfig);
    if showProgress
        fprintf('JOINT_RUN_STAGE ground_truth done elapsed=%.1fs\n', ...
            toc(runTimer));
    end
end

sourceSimConfig = simConfig;
sourceGroundTruth = groundTruth;
[sourceFrameIndices, simConfig, groundTruth, previewInfo] = ...
    prepare_preview_timeline(options, sourceSimConfig, sourceGroundTruth);

fusionOptions = joint_fusion_options(options);
fusionOptions.storeHistory = true;
session = init_track_master_online(simConfig, fusionOptions);
sensorMeasurementHistory = cell(simConfig.n_steps, 1);
fusionTracksHistory = cell(simConfig.n_steps, 1);
fusionIdentityHistory = cell(simConfig.n_steps, 1);
fusionThreatHistory = cell(simConfig.n_steps, 1);
frameInfoHistory = cell(simConfig.n_steps, 1);
fusionTimer = tic;
nextProgressPercent = progressIntervalPercent;
if showProgress
    fprintf('JOINT_RUN_PROGRESS 0.0%% frame=0/%d elapsed=0.0s\n', ...
        simConfig.n_steps);
end

for frameIndex = 1:simConfig.n_steps
    sourceFrameIndex = sourceFrameIndices(frameIndex);
    currentTime = sourceFrameIndex * sourceSimConfig.dt;
    if replayMode && ~isempty(replayMeasurementHistory{sourceFrameIndex})
        currentTime = replayMeasurementHistory{sourceFrameIndex}(1).time;
    end
    ownshipState = struct( ...
        'pos_ecef', sourceGroundTruth.ownship_traj.pos_ecef(:, sourceFrameIndex)', ...
        'pos_lla', sourceGroundTruth.ownship_traj.pos_lla(:, sourceFrameIndex)', ...
        'vel_ecef', sourceGroundTruth.ownship_traj.vel_ecef(:, sourceFrameIndex)', ...
        'attitude', ownship.attitude, 'sensors', {ownship.sensors}, ...
        'time', currentTime, 'step', sourceFrameIndex);
    if replayMode
        measurements = replayMeasurementHistory{sourceFrameIndex};
    else
        measurements = run_sensor_models(sourceGroundTruth, ownshipState, ...
            sensorConfig, currentTime, sourceFrameIndex);
        groundMeasurements = run_ground_radar_models(sourceGroundTruth, ...
            sourceSimConfig, currentTime, sourceFrameIndex);
        if ~isempty(groundMeasurements)
            measurements = [measurements, groundMeasurements]; %#ok<AGROW>
        end
    end
    [session, tracks, identity, frameInfo] = ...
        step_track_master_online(session, measurements, ...
        ownshipState, currentTime, sourceFrameIndex);
    threat = run_threat_assessment(tracks, identity, ...
        ownshipState, sourceSimConfig);
    sensorMeasurementHistory{frameIndex} = measurements;
    fusionTracksHistory{frameIndex} = tracks;
    fusionIdentityHistory{frameIndex} = identity;
    fusionThreatHistory{frameIndex} = threat;
    frameInfoHistory{frameIndex} = frameInfo;
    progressPercent = 100 * frameIndex / max(simConfig.n_steps, 1);
    if showProgress && (progressPercent + 1e-12 >= ...
            nextProgressPercent || frameIndex == simConfig.n_steps)
        fusionElapsedSecond = toc(fusionTimer);
        remainingSecond = fusionElapsedSecond * ...
            (simConfig.n_steps - frameIndex) / max(frameIndex, 1);
        fprintf([ ...
            'JOINT_RUN_PROGRESS %5.1f%% frame=%d/%d sim=%.2f/%.2fs ', ...
            'elapsed=%.1fs eta=%.1fs tracks=%d confirmed=%d ', ...
            'converted=%d associated=%d\n'], ...
            progressPercent, frameIndex, simConfig.n_steps, currentTime, ...
            simConfig.t_total, fusionElapsedSecond, remainingSecond, ...
            numel(session.trackBank), sum([session.trackBank.confirmed]), ...
            sum(session.convertedCountBySensor), ...
            sum(session.associationCountBySensor));
        while nextProgressPercent <= progressPercent + 1e-12
            nextProgressPercent = nextProgressPercent + ...
                progressIntervalPercent;
        end
    end
end

if showProgress
    fprintf('JOINT_RUN_STAGE postprocess start elapsed=%.1fs\n', ...
        toc(runTimer));
end
onlineResult = finalize_track_master_online(session, groundTruth);
result = struct();
result.inputLevel = onlineResult.inputLevel;
result.sim_config = simConfig;
result.ownship = ownship;
result.ground_truth = groundTruth;
result.sensor_meas_history = sensorMeasurementHistory;
result.fusion_tracks_history = fusionTracksHistory;
result.fusion_identity_history = fusionIdentityHistory;
result.fusion_threat_history = fusionThreatHistory;
result.fusion_frame_info_history = frameInfoHistory;
result.fusion_online = onlineResult;
result.fusion_metrics = onlineResult.metrics;
result.fusion_plot = build_online_plot_result(result);
result.preview = previewInfo;
result.figureHandles = gobjects(1, 0);
drawFigure = option_value(options, 'drawFigure', true);
if drawFigure
    result.figureHandles = plot_main_style_results( ...
        result.fusion_plot, options);
    drawRadarMeasurementFigure = option_value(options, ...
        'drawRadarMeasurementFigure', true);
    if drawRadarMeasurementFigure
        radarFigure = plot_multifunction_radar_measurements(result);
        if isgraphics(radarFigure)
            result.figureHandles(end + 1) = radarFigure;
        end
    end
end
if option_value(options, 'drawJointDiagnosticFigure', false)
    result.figureHandles  = [result.figureHandles, ...
        plot_joint_online_results(result)];
end
result.animationGifPath = '';
% 暂停自动生成轨迹GIF。保留空字段以兼容现有调用方；
% 算法调整稳定后可恢复 write_joint_track_gif 调用。
result.runElapsedSecond = toc(runTimer);

fprintf(['JOINT_RUN_DONE frames=%d converted=%d associated=%d ', ...
    'tracks=%d confirmed=%d falseTracks=%d falseRate=%.2f%% ', ...
    'posRMSE=%.2f m p95=%.4f s elapsed=%.1f s\n'], ...
    onlineResult.frameCount, sum(onlineResult.convertedCountBySensor), ...
    sum(onlineResult.associationCountBySensor), ...
    onlineResult.finalTrackCount, onlineResult.finalConfirmedTrackCount, ...
    onlineResult.metrics.finalFalseTrackCount, ...
    100 * onlineResult.metrics.falseTrackRate, ...
    onlineResult.metrics.positionRMSE, ...
    onlineResult.p95FrameRuntimeSecond, result.runElapsedSecond);
end

function [sourceFrameIndices, previewConfig, previewTruth, previewInfo] = ...
    prepare_preview_timeline(options, sourceConfig, sourceTruth)
if isfield(options, 'runMode') && ~isempty(options.runMode)
    runMode = options.runMode;
    if ~isnumeric(runMode) || ~isscalar(runMode) || ...
            ~isfinite(runMode) || ~ismember(runMode, [0, 1])
        error('run_joint_online:InvalidRunMode', ...
            'runMode must be 1 (normal) or 0 (preview).');
    end
    previewEnabled = runMode == 0;
else
    previewEnabled = option_value(options, 'preview', ...
        option_value(options, 'previewMode', false));
    previewEnabled = logical(previewEnabled(1));
    runMode = double(~previewEnabled);
end
previewStride = option_value(options, 'previewFrameStride', 10);
if ~isnumeric(previewStride) || ~isscalar(previewStride) || ...
        ~isfinite(previewStride) || previewStride < 1
    previewStride = 10;
end
previewStride = max(1, round(previewStride));

sourceFrameCount = min(sourceConfig.n_steps, ...
    size(sourceTruth.ownship_traj.pos_ecef, 2));
if previewEnabled
    sourceFrameIndices = previewStride:previewStride:sourceFrameCount;
    if isempty(sourceFrameIndices) || sourceFrameIndices(end) ~= sourceFrameCount
        sourceFrameIndices(end + 1) = sourceFrameCount;
    end
else
    sourceFrameIndices = 1:sourceFrameCount;
    previewStride = 1;
end

previewConfig = sourceConfig;
previewConfig.n_steps = numel(sourceFrameIndices);
previewConfig.dt = sourceConfig.dt * previewStride;
previewConfig.t_total = sourceConfig.t_total;
previewTruth = subsample_ground_truth(sourceTruth, sourceFrameIndices, ...
    previewConfig);
previewInfo = struct('enabled', previewEnabled, 'runMode', runMode, ...
    'frameStride', previewStride, ...
    'sourceFrameCount', sourceFrameCount, ...
    'processedFrameCount', numel(sourceFrameIndices), ...
    'sourceFrameIndices', sourceFrameIndices);
end

function sampledTruth = subsample_ground_truth(sourceTruth, frameIndices, config)
sampledTruth = sourceTruth;
sampledTruth.ownship_traj = sample_trajectory( ...
    sourceTruth.ownship_traj, frameIndices);
for targetIndex = 1:numel(sourceTruth.target_traj)
    sampledTruth.target_traj(targetIndex) = sample_trajectory( ...
        sourceTruth.target_traj(targetIndex), frameIndices);
end
sampledTruth.timestamps = sourceTruth.timestamps(frameIndices);
sampledTruth.sim_config = config;
end

function sampledTrajectory = sample_trajectory(sourceTrajectory, frameIndices)
sampledTrajectory = sourceTrajectory;
fields = {'pos_ecef', 'vel_ecef', 'pos_lla', 'time'};
for fieldIndex = 1:numel(fields)
    fieldName = fields{fieldIndex};
    if isfield(sourceTrajectory, fieldName)
        value = sourceTrajectory.(fieldName);
        sampledTrajectory.(fieldName) = value(:, frameIndices);
    end
end
end
