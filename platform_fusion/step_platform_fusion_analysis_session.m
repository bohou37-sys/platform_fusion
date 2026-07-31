function [session, completion] = step_platform_fusion_analysis_session( ...
        session, frameInfo, onboardMeas, simConfig, externalFrameHistory, ...
        ownshipState, platformTracks)
%STEP_PLATFORM_FUSION_ANALYSIS_SESSION 记录一帧并在末帧生成平台分析结果。
if nargin < 5
    externalFrameHistory = cell(1, 0);
end
if nargin < 6
    ownshipState = struct();
end
if nargin < 7
    platformTracks = [];
end
completion = struct('generated', false, 'saved', false, ...
    'diagnosticLogSaved', false, 'diagnosticLogFile', '', ...
    'displayed', false, 'radarTcasFigureDisplayed', false, ...
    'gui3dFigureDisplayed', false, ...
    'resultFile', '');
if isempty(session) || ~isstruct(session) || ~session.enabled || ...
        session.completed
    return;
end

frameIndex = round(scalar_or(frameInfo, 'frameIndex', 0));
if frameIndex < 1
    return;
end
if isempty(externalFrameHistory)
    if frameIndex > numel(session.frameInfoHistory)
        session.frameInfoHistory{frameIndex, 1} = [];
    end
    session.frameInfoHistory{frameIndex} = frameInfo;
end
[session.rawRadar, session.rawTcas, session.rawAdsb] = ...
    collect_raw_reports(session.rawRadar, session.rawTcas, ...
    session.rawAdsb, onboardMeas, ownshipState);
session.platformTrackSamples = collect_platform_track_samples( ...
    session.platformTrackSamples, platformTracks);

frameNumber = round(config_value(simConfig, 'n_steps', frameIndex));
if frameIndex < frameNumber
    return;
end

result = struct();
result.version = 'platform-association-analysis-v5';
result.createdAt = datestr(now, 30);
result.simConfig = compact_sim_config(simConfig);
result.settings = session.settings;
if isempty(externalFrameHistory)
    result.frameInfoHistory = session.frameInfoHistory(1:frameIndex);
else
    result.frameInfoHistory = externalFrameHistory;
end
result.rawRadar = session.rawRadar;
result.rawTcas = session.rawTcas;
result.rawAdsb = session.rawAdsb;
result.platformTrackSamples = session.platformTrackSamples;
result.truthTrajectories = compact_truth_trajectories(simConfig);
result.gui3dDebug = build_platform_fusion_gui_3d_debug_data(simConfig);
result.analysis = analyze_platform_association_results(result);
result.diagnostic = struct();
result.diagnosticLogFile = '';

completion.generated = true;
if field_or(session.settings, 'saveDiagnosticLog', true)
    [completion.diagnosticLogSaved, completion.diagnosticLogFile, ...
        result.diagnostic] = write_platform_fusion_diagnostic_log( ...
        result, field_or(session.settings, 'diagnosticLogFile', ''));
    result.diagnosticLogFile = completion.diagnosticLogFile;
end
if session.settings.saveResult
    [completion.saved, completion.resultFile] = save_analysis_result( ...
        result, session.settings.resultFile);
    session.resultFile = completion.resultFile;
end
if session.settings.showAfterRun
    try
        show_platform_fusion_analysis_gui(result);
        completion.displayed = true;
    catch displayError
        warning('step_platform_fusion_analysis_session:DisplayFailed', ...
            'Platform-fusion analysis display failed: %s', ...
            displayError.message);
    end
    try
        show_platform_fusion_radar_tcas_figure(result);
        completion.radarTcasFigureDisplayed = true;
    catch displayError
        warning( ...
            'step_platform_fusion_analysis_session:RadarTcasDisplayFailed', ...
            'Platform-fusion radar/TCAS figure failed: %s', ...
            displayError.message);
    end
end
if field_or(session.settings, 'showGui3dFigureAfterRun', ...
        field_or(session.settings, 'showAfterRun', true))
    try
        show_platform_fusion_gui_3d_figure(result);
        completion.gui3dFigureDisplayed = true;
    catch displayError
        warning('step_platform_fusion_analysis_session:Gui3dDisplayFailed', ...
            'Platform-fusion GUI-style 3D figure failed: %s', ...
            displayError.message);
    end
end
session.completed = true;
print_completion_summary(result.analysis, completion);
end

function [radar, tcas, adsb] = collect_raw_reports( ...
        radar, tcas, adsb, reports, ownshipState)
if isempty(reports) || ~isstruct(reports)
    return;
end
for reportIndex = 1:numel(reports)
    report = reports(reportIndex);
    if isfield(report, 'updated') && ~report.updated
        continue;
    end
    sensorType = lower(string(field_or(report, 'sensor_type', '')));
    detectionNumber = min(round(scalar_or(report, 'n_detections', 0)), ...
        numel(field_or(report, 'detections', [])));
    for detectionIndex = 1:detectionNumber
        detection = report.detections(detectionIndex);
        value = field_or(detection, 'meas_value', []);
        timeSecond = scalar_or(report, 'time', NaN);
        targetId = scalar_or(detection, 'target_id_true', 0);
        if sensorType == "radar" && numel(value) >= 4
            rangeMeter = value(1);
            azimuthRad = value(2);
            elevationRad = value(3);
            horizontalRange = rangeMeter * cos(elevationRad);
            positionNed = [ ...
                horizontalRange * cos(azimuthRad), ...
                horizontalRange * sin(azimuthRad), ...
                -rangeMeter * sin(elevationRad)];
            positionEcef = radar_ned_to_ecef(positionNed, ownshipState);
            radar.time(end + 1) = timeSecond; %#ok<AGROW>
            radar.range(end + 1) = rangeMeter; %#ok<AGROW>
            radar.azimuth(end + 1) = azimuthRad; %#ok<AGROW>
            radar.elevation(end + 1) = elevationRad; %#ok<AGROW>
            radar.rangeRate(end + 1) = value(4); %#ok<AGROW>
            radar.north(end + 1) = positionNed(1); %#ok<AGROW>
            radar.east(end + 1) = positionNed(2); %#ok<AGROW>
            radar.down(end + 1) = positionNed(3); %#ok<AGROW>
            radar.ecefX(end + 1) = positionEcef(1); %#ok<AGROW>
            radar.ecefY(end + 1) = positionEcef(2); %#ok<AGROW>
            radar.ecefZ(end + 1) = positionEcef(3); %#ok<AGROW>
            radar.targetId(end + 1) = targetId; %#ok<AGROW>
        elseif sensorType == "tcas" && numel(value) >= 3
            rangeMeter = max(value(1), 0);
            relativeAltitude = value(2);
            bearingRad = value(3);
            horizontalRange = sqrt(max( ...
                rangeMeter^2 - relativeAltitude^2, 0));
            positionNed = [ ...
                horizontalRange * cos(bearingRad), ...
                horizontalRange * sin(bearingRad), ...
                -relativeAltitude];
            positionEcef = radar_ned_to_ecef(positionNed, ownshipState);
            tcas.time(end + 1) = timeSecond; %#ok<AGROW>
            tcas.range(end + 1) = rangeMeter; %#ok<AGROW>
            tcas.relativeAltitude(end + 1) = relativeAltitude; %#ok<AGROW>
            tcas.bearing(end + 1) = bearingRad; %#ok<AGROW>
            tcas.ecefX(end + 1) = positionEcef(1); %#ok<AGROW>
            tcas.ecefY(end + 1) = positionEcef(2); %#ok<AGROW>
            tcas.ecefZ(end + 1) = positionEcef(3); %#ok<AGROW>
            tcas.targetId(end + 1) = targetId; %#ok<AGROW>
        elseif sensorType == "adsb" && numel(value) >= 6
            positionEcef = lla_to_ecef(value(1:3));
            adsb.time(end + 1) = timeSecond; %#ok<AGROW>
            adsb.latitude(end + 1) = value(1); %#ok<AGROW>
            adsb.longitude(end + 1) = value(2); %#ok<AGROW>
            adsb.altitude(end + 1) = value(3); %#ok<AGROW>
            adsb.velocityNorth(end + 1) = value(4); %#ok<AGROW>
            adsb.velocityEast(end + 1) = value(5); %#ok<AGROW>
            adsb.ecefX(end + 1) = positionEcef(1); %#ok<AGROW>
            adsb.ecefY(end + 1) = positionEcef(2); %#ok<AGROW>
            adsb.ecefZ(end + 1) = positionEcef(3); %#ok<AGROW>
            adsb.targetId(end + 1) = targetId; %#ok<AGROW>
        end
    end
end
end

function samples = collect_platform_track_samples(samples, tracks)
if isempty(tracks) || ~isstruct(tracks)
    return;
end
for index = 1:numel(tracks)
    track = tracks(index);
    status = char(string(field_or(track, 'status', '')));
    if ~any(strcmp(status, {'confirmed', 'coasting'})) || ...
            ~isfield(track, 'pos_ecef') || ...
            numel(track.pos_ecef) ~= 3 || ...
            any(~isfinite(track.pos_ecef(:)))
        continue;
    end
    position = double(track.pos_ecef(:));
    samples.time(end + 1) = scalar_or(track, 'time', NaN); %#ok<AGROW>
    samples.trackId(end + 1) = scalar_or(track, 'id', 0); %#ok<AGROW>
    samples.ecefX(end + 1) = position(1); %#ok<AGROW>
    samples.ecefY(end + 1) = position(2); %#ok<AGROW>
    samples.ecefZ(end + 1) = position(3); %#ok<AGROW>
    samples.status{end + 1} = status; %#ok<AGROW>
end
end

function truth = compact_truth_trajectories(simConfig)
truth = struct('available', false, 'time', zeros(1, 0), ...
    'targetId', zeros(1, 0), 'positionEcef', zeros(3, 0, 0));
groundTruth = field_or(simConfig, 'ground_truth_ref', struct());
if ~isstruct(groundTruth) || ...
        ~isfield(groundTruth, 'target_traj') || ...
        isempty(groundTruth.target_traj)
    return;
end
targetNumber = numel(groundTruth.target_traj);
frameNumber = min(arrayfun(@(trajectory) ...
    size(field_or(trajectory, 'pos_ecef', zeros(3, 0)), 2), ...
    groundTruth.target_traj));
if frameNumber <= 0
    return;
end
maximumPointNumber = 2000;
sampleNumber = min(frameNumber, maximumPointNumber);
sampleIndex = unique(round(linspace(1, frameNumber, sampleNumber)));
if isfield(groundTruth, 'timestamps') && ...
        numel(groundTruth.timestamps) >= frameNumber
    truth.time = double(groundTruth.timestamps(sampleIndex));
else
    dt = config_value(simConfig, 'dt', 1);
    truth.time = sampleIndex * dt;
end
truth.targetId = 1:targetNumber;
if isfield(groundTruth, 'target_info') && ...
        numel(groundTruth.target_info) >= targetNumber && ...
        isfield(groundTruth.target_info, 'id')
    truth.targetId = double([groundTruth.target_info(1:targetNumber).id]);
end
truth.positionEcef = nan(3, numel(sampleIndex), targetNumber);
for targetIndex = 1:targetNumber
    position = groundTruth.target_traj(targetIndex).pos_ecef;
    truth.positionEcef(:, :, targetIndex) = ...
        double(position(:, sampleIndex));
end
truth.available = true;
end

function positionEcef = radar_ned_to_ecef(positionNed, ownshipState)
positionEcef = nan(1, 3);
if ~isstruct(ownshipState) || ...
        ~isfield(ownshipState, 'pos_ecef') || ...
        ~isfield(ownshipState, 'pos_lla') || ...
        numel(ownshipState.pos_ecef) ~= 3 || ...
        numel(ownshipState.pos_lla) ~= 3 || ...
        any(~isfinite(ownshipState.pos_ecef(:))) || ...
        any(~isfinite(ownshipState.pos_lla(:)))
    return;
end
positionEcef = ned_to_ecef(positionNed, ...
    ownshipState.pos_ecef, ownshipState.pos_lla);
end

function compact = compact_sim_config(simConfig)
compact = struct();
names = {'dt', 't_total', 'n_steps', 'rng_seed', 'ref_lla'};
for index = 1:numel(names)
    if isstruct(simConfig) && isfield(simConfig, names{index})
        compact.(names{index}) = simConfig.(names{index});
    end
end
end

function [saved, resultFile] = save_analysis_result(result, resultFile)
saved = false;
resultFile = char(string(resultFile));
try
    resultDirectory = fileparts(resultFile);
    if ~isempty(resultDirectory) && ~isfolder(resultDirectory)
        mkdir(resultDirectory);
    end
    platform_fusion_analysis_result = result; %#ok<NASGU>
    save(resultFile, 'platform_fusion_analysis_result', '-v7.3');
    saved = true;
catch saveError
    warning('step_platform_fusion_analysis_session:SaveFailed', ...
        'Platform-fusion analysis save failed: %s', saveError.message);
    resultFile = '';
end
end

function print_completion_summary(analysis, completion)
fprintf(['[平台融合分析] 输入=%d 已关联=%d 正确=%d 错误=%d 漏关联=%d ' ...
    '歧义量测=%d 详细MDA帧=%d'], ...
    sum(analysis.inputBySensor), sum(analysis.assignedBySensor), ...
    analysis.correctAssociationCount, analysis.wrongAssociationCount, ...
    analysis.missAssociationCount, analysis.ambiguousReportCount, ...
    analysis.detailFrameCount);
if completion.saved
    fprintf(' 结果=%s', completion.resultFile);
end
if completion.diagnosticLogSaved
    fprintf(' 诊断日志=%s', completion.diagnosticLogFile);
end
fprintf('\n');
end

function value = scalar_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        isnumeric(data.(fieldName)) && isscalar(data.(fieldName)) && ...
        isfinite(data.(fieldName))
    value = double(data.(fieldName));
end
end

function value = config_value(config, fieldName, defaultValue)
value = defaultValue;
if isstruct(config) && isfield(config, fieldName) && ...
        ~isempty(config.(fieldName))
    value = config.(fieldName);
end
end

function value = field_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        ~isempty(data.(fieldName))
    value = data.(fieldName);
end
end
