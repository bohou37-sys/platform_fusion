function [session, completion] = step_platform_fusion_analysis_session( ...
        session, frameInfo, onboardMeas, simConfig, externalFrameHistory, ...
        ownshipState, platformTracks)
%STEP_PLATFORM_FUSION_ANALYSIS_SESSION 更新平台分析会话并完成末帧归档。
%   输入SESSION为平台分析状态结构；FRAMEINFO为本帧关联诊断；
%   ONBOARDMEAS为机载传感器报告；SIMCONFIG提供时长、场景标识和真值；
%   EXTERNALFRAMEHISTORY可选地提供外部保存的逐帧诊断；OWNSHIPSTATE和
%   PLATFORMTRACKS用于构造本机位置与发布航迹记录。时间单位为秒，位置
%   采用米制ECEF。输出SESSION为更新后的状态，COMPLETION记录生成、保存
%   和显示结果。非末帧只累计历史；末帧按场景与时间唯一保存，失败时发
%   出警告并在COMPLETION中标记，分析真值仅用于离线评估。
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
    'analysisFigureFile', '', 'radarTcasFigureFile', '', ...
    'gui3dFigureFile', '', ...
    'resultFile', '', 'elapsedSeconds', NaN);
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
result.version = 'platform-association-analysis-v6';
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
elapsedSeconds = toc(session.runStartTimer);
result.runtime = struct( ...
    'startedAt', session.runStartedAt, ...
    'resultReadyAt', char(datetime('now', ...
        'Format', 'yyyy-MM-dd HH:mm:ss.SSS')), ...
    'elapsedSeconds', elapsedSeconds);
completion.elapsedSeconds = elapsedSeconds;
result.diagnostic = struct();
result.diagnosticLogFile = '';
result.figureFiles = struct('analysis', '', 'radarTcas', '', 'gui3d', '');

% MAT与各图窗共享同一运行编号，便于按场景/时间查找整组实验产物。
runResultFile = build_unique_run_output_path( ...
    session.settings.resultFile, simConfig, 'mat');
[runOutputDirectory, runOutputStem] = fileparts(runResultFile);

completion.generated = true;
if session.settings.showAfterRun
    try
        analysisFigure = show_platform_fusion_analysis_gui(result);
        completion.displayed = true;
        if session.settings.saveResult
            [~, completion.analysisFigureFile] = save_openable_figure( ...
                analysisFigure, fullfile(runOutputDirectory, ...
                [runOutputStem '_analysis.fig']));
            result.figureFiles.analysis = completion.analysisFigureFile;
        end
    catch displayError
        warning('step_platform_fusion_analysis_session:DisplayFailed', ...
            'Platform-fusion analysis display failed: %s', ...
            displayError.message);
    end
    try
        radarTcasFigure = show_platform_fusion_radar_tcas_figure(result);
        completion.radarTcasFigureDisplayed = true;
        if session.settings.saveResult
            [~, completion.radarTcasFigureFile] = save_openable_figure( ...
                radarTcasFigure, fullfile(runOutputDirectory, ...
                [runOutputStem '_radar_tcas.fig']));
            result.figureFiles.radarTcas = completion.radarTcasFigureFile;
        end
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
        gui3dFigure = show_platform_fusion_gui_3d_figure(result);
        completion.gui3dFigureDisplayed = true;
        if session.settings.saveResult
            [~, completion.gui3dFigureFile] = save_openable_figure( ...
                gui3dFigure, fullfile(runOutputDirectory, ...
                [runOutputStem '_gui_3d.fig']));
            result.figureFiles.gui3d = completion.gui3dFigureFile;
        end
    catch displayError
        warning('step_platform_fusion_analysis_session:Gui3dDisplayFailed', ...
            'Platform-fusion GUI-style 3D figure failed: %s', ...
            displayError.message);
    end
end
if field_or(session.settings, 'saveDiagnosticLog', true)
    diagnosticLogFile = fullfile(runOutputDirectory, ...
        [runOutputStem '_diagnostic.log']);
    [completion.diagnosticLogSaved, completion.diagnosticLogFile, ...
        result.diagnostic] = write_platform_fusion_diagnostic_log( ...
        result, diagnosticLogFile);
    result.diagnosticLogFile = completion.diagnosticLogFile;
    if completion.diagnosticLogSaved
        platform_fusion_analysis_settings('set', struct( ...
            'lastDiagnosticLogFile', completion.diagnosticLogFile));
    end
end
if session.settings.saveResult
    result.settings.resultFile = runResultFile;
    result.resultFile = runResultFile;
    [completion.saved, completion.resultFile] = save_analysis_result( ...
        result, runResultFile);
    session.resultFile = completion.resultFile;
    if completion.saved
        platform_fusion_analysis_settings('set', struct( ...
            'lastResultFile', completion.resultFile));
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
%COMPACT_SIM_CONFIG 提取适合随平台分析结果归档的仿真配置字段。
%   输入SIMCONFIG为完整仿真配置；输出COMPACT仅包含步长、时长、帧数、
%   随机种子、参考原点和场景标识，不复制真值大数组或运行计时器句柄。
compact = struct();
names = {'dt', 't_total', 'n_steps', 'rng_seed', 'ref_lla', ...
    'scenario_name'};
for index = 1:numel(names)
    if isstruct(simConfig) && isfield(simConfig, names{index})
        compact.(names{index}) = simConfig.(names{index});
    end
end
end

function [saved, resultFile] = save_analysis_result(result, resultFile)
%SAVE_ANALYSIS_RESULT 将单次仿真平台分析结构保存为MAT文件。
%   输入RESULT为已汇总的单次运行分析结构；RESULTFILE为完整文件路径。
%   输出SAVED表示保存成功，RESULTFILE返回成功路径，失败时返回空字符。
%   保存目录不存在时自动创建；MAT文件采用-v7.3以支持较大结果数组。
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

function [saved, figureFile] = save_openable_figure(figureHandle, figureFile)
%SAVE_OPENABLE_FIGURE 将经典Figure或uifigure保存为MATLAB FIG文件。
%   输入FIGUREHANDLE为MATLAB图窗句柄，FIGUREFILE为目标.fig路径；输出
%   SAVED表示是否保存成功，FIGUREFILE返回成功路径，失败时为空字符。
%   目标目录不存在时自动创建；保存异常只记录警告，不中断仿真结果归档。
saved = false;
figureFile = char(string(figureFile));
try
    if ~isgraphics(figureHandle)
        error('step_platform_fusion_analysis_session:InvalidFigure', ...
            'The platform-analysis figure handle is no longer valid.');
    end
    figureDirectory = fileparts(figureFile);
    if ~isempty(figureDirectory) && ~isfolder(figureDirectory)
        mkdir(figureDirectory);
    end
    savefig(figureHandle, figureFile);
    saved = true;
catch saveError
    warning('step_platform_fusion_analysis_session:FigureSaveFailed', ...
        'Platform-analysis FIG save failed: %s', saveError.message);
    figureFile = '';
end
end

function outputFile = build_unique_run_output_path(configuredFile, simConfig, extension)
%BUILD_UNIQUE_RUN_OUTPUT_PATH 为每次实验生成独立且可识别的输出路径。
%   输入CONFIGUREDFILE为设置页中配置的基础路径，SIMCONFIG为本次仿真
%   配置（scenario_name为场景标识），EXTENSION为不带点的文件扩展名。
%   输出OUTPUTFILE位于基础文件同级的runs目录，文件名包含场景标识和
%   毫秒级本地时间；若路径已存在则追加序号，避免覆盖历史实验结果。
%   场景标识缺失或含非法文件名字符时使用安全默认值并清理字符。
configuredFile = char(string(configuredFile));
extension = regexprep(char(string(extension)), '^\.', '');
outputDirectory = fileparts(configuredFile);
if isempty(outputDirectory)
    outputDirectory = pwd;
end
outputDirectory = fullfile(outputDirectory, 'runs');
[~, baseName] = fileparts(configuredFile);
baseName = regexprep(baseName, '_latest$', '');
if isempty(baseName)
    baseName = 'platform_fusion_analysis';
end
scenarioName = field_or(simConfig, 'scenario_name', 'unknown_scenario');
scenarioName = char(string(scenarioName));
scenarioName = regexprep(scenarioName, '[^A-Za-z0-9_-]', '_');
if isempty(scenarioName)
    scenarioName = 'unknown_scenario';
end
timestamp = char(datetime('now', 'Format', 'yyyyMMdd_HHmmss_SSS'));
fileStem = sprintf('%s_%s_%s', baseName, scenarioName, timestamp);
outputFile = fullfile(outputDirectory, ...
    sprintf('%s.%s', fileStem, extension));
collisionIndex = 1;
while isfile(outputFile)
    outputFile = fullfile(outputDirectory, sprintf( ...
        '%s_%03d.%s', fileStem, collisionIndex, extension));
    collisionIndex = collisionIndex + 1;
end
end

function print_completion_summary(analysis, completion)
%PRINT_COMPLETION_SUMMARY 在命令行汇报平台分析计数、运行耗时和文件路径。
%   输入ANALYSIS为末帧汇总结构，COMPLETION为保存/显示状态；无返回值。
%   仅输出已生成的字段，耗时单位秒，文件路径沿用系统本地路径格式。
fprintf(['[平台融合分析] 输入=%d 已关联=%d 正确=%d 错误=%d 漏关联=%d ' ...
    '歧义量测=%d 详细MDA帧=%d'], ...
    sum(analysis.inputBySensor), sum(analysis.assignedBySensor), ...
    analysis.correctAssociationCount, analysis.wrongAssociationCount, ...
    analysis.missAssociationCount, analysis.ambiguousReportCount, ...
    analysis.detailFrameCount);
if isfinite(completion.elapsedSeconds)
    fprintf(' 运行至结果生成耗时=%.3f s', completion.elapsedSeconds);
end
if completion.saved
    fprintf(' 结果=%s', completion.resultFile);
end
figureFiles = {completion.analysisFigureFile, ...
    completion.radarTcasFigureFile, completion.gui3dFigureFile};
for figureIndex = 1:numel(figureFiles)
    if ~isempty(figureFiles{figureIndex})
        fprintf(' 图=%s', figureFiles{figureIndex});
    end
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
