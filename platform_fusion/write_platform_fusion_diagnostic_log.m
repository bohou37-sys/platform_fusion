function [saved, logFile, diagnostic] = ...
    write_platform_fusion_diagnostic_log(result, logFile)
%WRITE_PLATFORM_FUSION_DIAGNOSTIC_LOG 生成并保存平台级离线诊断日志。
% 真值只用于仿真结束后的错误关联、断批和误差评估，不回写在线融合。

if nargin < 2 || isempty(logFile)
    moduleRoot = fileparts(mfilename('fullpath'));
    logFile = fullfile(moduleRoot, 'results', ...
        'platform_fusion_diagnostic_latest.log');
end
logFile = char(string(logFile));
diagnostic = build_diagnostic(result);
saved = false;
fileId = -1;
try
    logDirectory = fileparts(logFile);
    if ~isempty(logDirectory) && ~isfolder(logDirectory)
        mkdir(logDirectory);
    end
    fileId = fopen(logFile, 'w', 'n', 'UTF-8');
    if fileId < 0
        error('write_platform_fusion_diagnostic_log:OpenFailed', ...
            'Cannot open diagnostic log: %s', logFile);
    end
    cleanup = onCleanup(@() close_file(fileId)); %#ok<NASGU>
    write_log(fileId, result, diagnostic);
    saved = true;
catch writeError
    warning('write_platform_fusion_diagnostic_log:WriteFailed', ...
        'Platform-fusion diagnostic log failed: %s', writeError.message);
    logFile = '';
end
end

function diagnostic = build_diagnostic(result)
analysis = field_or(result, 'analysis', struct());
history = field_or(result, 'frameInfoHistory', cell(1, 0));
trackTruthMap = field_or(analysis, 'trackTruthMap', zeros(0, 2));
[reportFrame, reportTime, reportSensor, reportLocalTrack, reportTruth, ...
    reportAssigned, reportCandidateCount, reportSelectedCost] = ...
    collect_reports(history);
mappedTruth = map_track_truth(reportAssigned, trackTruthMap);
wrongMask = reportTruth > 0 & reportAssigned > 0 & ...
    mappedTruth > 0 & mappedTruth ~= reportTruth;
wrongIndex = find(wrongMask);
wrongEvents = repmat(wrong_event_template(), numel(wrongIndex), 1);
for index = 1:numel(wrongIndex)
    source = wrongIndex(index);
    wrongEvents(index).frameIndex = reportFrame(source);
    wrongEvents(index).timeSecond = reportTime(source);
    wrongEvents(index).sensorId = reportSensor(source);
    wrongEvents(index).localTrackId = reportLocalTrack(source);
    wrongEvents(index).truthId = reportTruth(source);
    wrongEvents(index).assignedTrackId = reportAssigned(source);
    wrongEvents(index).assignedTrackTruthId = mappedTruth(source);
    wrongEvents(index).candidateCount = reportCandidateCount(source);
    wrongEvents(index).selectedCost = reportSelectedCost(source);
end

breakEvents = build_break_events(reportFrame, reportTime, ...
    reportTruth, reportAssigned);
[trackErrors, overallError] = build_track_errors(result, trackTruthMap);
diagnostic = struct( ...
    'generatedAt', datestr(now, 30), ...
    'wrongAssociationEvents', wrongEvents, ...
    'trackBreakEvents', breakEvents, ...
    'trackError', trackErrors, ...
    'overallPositionError', overallError, ...
    'wrongAssociationCount', numel(wrongEvents), ...
    'trackBreakCount', numel(breakEvents));
end

function [frame, time, sensor, localTrack, truth, assigned, ...
        candidateCount, selectedCost] = collect_reports(history)
frame = zeros(1, 0);
time = zeros(1, 0);
sensor = zeros(1, 0);
localTrack = zeros(1, 0);
truth = zeros(1, 0);
assigned = zeros(1, 0);
candidateCount = zeros(1, 0);
selectedCost = zeros(1, 0);
if ~iscell(history)
    return;
end
for historyIndex = 1:numel(history)
    current = history{historyIndex};
    if ~isstruct(current) || isempty(current)
        continue;
    end
    sensorRow = row_or(current, 'measurementSensorId');
    localTrackRow = row_or(current, 'measurementLocalTrackId');
    truthRow = row_or(current, 'rawTruthId');
    assignedRow = row_or(current, 'assignedTrackId');
    candidateRow = row_or(current, 'measurementCandidateCount');
    costRow = row_or(current, 'measurementSelectedCost');
    count = max([numel(sensorRow), numel(localTrackRow), ...
        numel(truthRow), numel(assignedRow), numel(candidateRow), ...
        numel(costRow)]);
    if count <= 0
        continue;
    end
    frameValue = scalar_or(current, 'frameIndex', historyIndex);
    timeValue = scalar_or(current, 'timeSecond', NaN);
    frame = [frame, repmat(frameValue, 1, count)]; %#ok<AGROW>
    time = [time, repmat(timeValue, 1, count)]; %#ok<AGROW>
    sensor = [sensor, pad_row(sensorRow, count, 0)]; %#ok<AGROW>
    localTrack = [localTrack, pad_row(localTrackRow, count, 0)]; %#ok<AGROW>
    truth = [truth, pad_row(truthRow, count, 0)]; %#ok<AGROW>
    assigned = [assigned, pad_row(assignedRow, count, 0)]; %#ok<AGROW>
    candidateCount = [candidateCount, ...
        pad_row(candidateRow, count, 0)]; %#ok<AGROW>
    selectedCost = [selectedCost, pad_row(costRow, count, NaN)]; %#ok<AGROW>
end
end

function events = build_break_events(frame, time, truth, assigned)
events = repmat(break_event_template(), 0, 1);
truthValues = unique(truth(truth > 0));
for truthIndex = 1:numel(truthValues)
    targetId = truthValues(truthIndex);
    selected = truth == targetId & assigned > 0;
    targetFrames = unique(frame(selected));
    if isempty(targetFrames)
        continue;
    end
    trackByFrame = zeros(1, numel(targetFrames));
    timeByFrame = nan(1, numel(targetFrames));
    for frameIndex = 1:numel(targetFrames)
        inFrame = selected & frame == targetFrames(frameIndex);
        trackByFrame(frameIndex) = mode(assigned(inFrame));
        timeByFrame(frameIndex) = min(time(inFrame));
    end
    switchIndex = find(diff(trackByFrame) ~= 0) + 1;
    for index = switchIndex
        event = break_event_template();
        event.truthId = targetId;
        event.previousTrackId = trackByFrame(index - 1);
        event.nextTrackId = trackByFrame(index);
        event.previousFrameIndex = targetFrames(index - 1);
        event.nextFrameIndex = targetFrames(index);
        event.previousTimeSecond = timeByFrame(index - 1);
        event.nextTimeSecond = timeByFrame(index);
        event.gapSecond = timeByFrame(index) - timeByFrame(index - 1);
        events(end + 1, 1) = event; %#ok<AGROW>
    end
end
end

function [trackErrors, overall] = build_track_errors(result, trackTruthMap)
trackErrors = repmat(track_error_template(), 0, 1);
allError = zeros(1, 0);
samples = field_or(result, 'platformTrackSamples', struct());
truth = field_or(result, 'truthTrajectories', struct());
if ~isstruct(samples) || ~isfield(samples, 'trackId') || ...
        ~isstruct(truth) || ~logical(field_or(truth, 'available', false))
    overall = error_summary(allError);
    return;
end
sampleId = double(samples.trackId(:)');
sampleTime = double(field_or(samples, 'time', zeros(size(sampleId))));
sampleTime = sampleTime(:)';
[sampleEcef, validEcef] = raw_ecef_points(samples, true(size(sampleId)));
validIndex = find(validEcef);
sampleId = sampleId(validIndex);
sampleTime = sampleTime(validIndex);
for mapIndex = 1:size(trackTruthMap, 1)
    trackId = trackTruthMap(mapIndex, 1);
    truthId = trackTruthMap(mapIndex, 2);
    truthIndex = find(field_or(truth, 'targetId', zeros(1, 0)) == ...
        truthId, 1, 'first');
    selected = sampleId == trackId;
    if isempty(truthIndex) || ~any(selected)
        continue;
    end
    truthTime = double(field_or(truth, 'time', zeros(1, 0)));
    truthPosition = squeeze(truth.positionEcef(:, :, truthIndex));
    currentTime = sampleTime(selected);
    currentPosition = sampleEcef(:, selected);
    inRange = currentTime >= min(truthTime) & currentTime <= max(truthTime);
    if ~any(inRange)
        continue;
    end
    currentTime = currentTime(inRange);
    currentPosition = currentPosition(:, inRange);
    interpolatedTruth = interp1(truthTime(:), truthPosition', ...
        currentTime(:), 'linear')';
    errorMeter = sqrt(sum((currentPosition - interpolatedTruth).^2, 1));
    summary = error_summary(errorMeter);
    item = track_error_template();
    item.trackId = trackId;
    item.truthId = truthId;
    item.sampleCount = numel(errorMeter);
    item.startTimeSecond = min(currentTime);
    item.endTimeSecond = max(currentTime);
    item.rmseMeter = summary.rmseMeter;
    item.medianMeter = summary.medianMeter;
    item.p95Meter = summary.p95Meter;
    item.maximumMeter = summary.maximumMeter;
    trackErrors(end + 1, 1) = item; %#ok<AGROW>
    allError = [allError, errorMeter]; %#ok<AGROW>
end
overall = error_summary(allError);
end

function summary = error_summary(errorMeter)
summary = struct('sampleCount', numel(errorMeter), ...
    'rmseMeter', NaN, 'medianMeter', NaN, ...
    'p95Meter', NaN, 'maximumMeter', NaN);
errorMeter = errorMeter(isfinite(errorMeter));
if isempty(errorMeter)
    return;
end
summary.sampleCount = numel(errorMeter);
summary.rmseMeter = sqrt(mean(errorMeter.^2));
summary.medianMeter = median(errorMeter);
summary.p95Meter = percentile(errorMeter, 95);
summary.maximumMeter = max(errorMeter);
end

function value = percentile(data, percent)
data = sort(data(:));
position = 1 + (numel(data) - 1) * percent / 100;
lowerIndex = floor(position);
upperIndex = ceil(position);
if lowerIndex == upperIndex
    value = data(lowerIndex);
else
    alpha = position - lowerIndex;
    value = (1 - alpha) * data(lowerIndex) + alpha * data(upperIndex);
end
end

function write_log(fileId, result, diagnostic)
%WRITE_LOG 将单次平台分析统计与耗时写入已打开的UTF-8日志文件。
%   输入FILEID为有效文件标识，RESULT包含仿真元信息、运行耗时与关联
%   结果，DIAGNOSTIC包含错误关联、断批和位置误差汇总；无返回值。
%   所有耗时以秒记录，位置误差以米记录；缺失的可选耗时字段不输出。
analysis = field_or(result, 'analysis', struct());
simConfig = field_or(result, 'simConfig', struct());
runtime = field_or(result, 'runtime', struct());
sensorNames = field_or(analysis, 'sensorNames', ...
    {'radar', 'eoir', 'esm', 'iff', 'tcas', 'adsb'});
fprintf(fileId, '平台级融合诊断日志\n');
fprintf(fileId, '生成时间: %s\n', diagnostic.generatedAt);
if isfinite(scalar_or(runtime, 'elapsedSeconds', NaN))
    fprintf(fileId, ['仿真开始时间: %s\n结果生成时间: %s\n' ...
        '运行至结果生成耗时: %.3f s\n'], ...
        char(string(field_or(runtime, 'startedAt', '未知'))), ...
        char(string(field_or(runtime, 'resultReadyAt', '未知'))), ...
        scalar_or(runtime, 'elapsedSeconds', NaN));
end
fprintf(fileId, '仿真: dt=%.6g s, 总时长=%.6g s, 帧数=%d, 随机种子=%g\n\n', ...
    scalar_or(simConfig, 'dt', NaN), ...
    scalar_or(simConfig, 't_total', NaN), ...
    round(scalar_or(simConfig, 'n_steps', 0)), ...
    scalar_or(simConfig, 'rng_seed', NaN));

figureFiles = field_or(result, 'figureFiles', struct());
figureNames = {'analysis', 'radarTcas', 'gui3d'};
figureLabels = {'平台关联分析GUI', '雷达/TCAS图', '平台级3D图'};
hasFigureFile = false;
for figureIndex = 1:numel(figureNames)
    figureFile = field_or(figureFiles, figureNames{figureIndex}, '');
    if isempty(figureFile)
        continue;
    end
    if ~hasFigureFile
        fprintf(fileId, '[可重开FIG图窗]\n');
        hasFigureFile = true;
    end
    fprintf(fileId, '%s: %s\n', figureLabels{figureIndex}, ...
        char(string(figureFile)));
end
if hasFigureFile
    fprintf(fileId, '\n');
end

fprintf(fileId, '[汇总]\n');
fprintf(fileId, '正确关联=%d, 错误关联=%d, 漏关联=%d\n', ...
    round(scalar_or(analysis, 'correctAssociationCount', 0)), ...
    round(scalar_or(analysis, 'wrongAssociationCount', 0)), ...
    round(scalar_or(analysis, 'missAssociationCount', 0)));
fprintf(fileId, 'ID切换=%d, 航迹碎片=%d, 混杂航迹=%d\n', ...
    round(scalar_or(analysis, 'idSwitchCount', 0)), ...
    round(scalar_or(analysis, 'fragmentationCount', 0)), ...
    round(scalar_or(analysis, 'mixedTrackCount', 0)));
overall = diagnostic.overallPositionError;
fprintf(fileId, ['平台航迹位置误差: 样本=%d, RMSE=%.3f m, ' ...
    '中位数=%.3f m, P95=%.3f m, 最大=%.3f m\n\n'], ...
    overall.sampleCount, overall.rmseMeter, overall.medianMeter, ...
    overall.p95Meter, overall.maximumMeter);

fprintf(fileId, '[分传感器关联]\n');
input = sensor_vector(analysis, 'inputBySensor', numel(sensorNames));
assigned = sensor_vector(analysis, 'assignedBySensor', numel(sensorNames));
direct = sensor_vector(analysis, 'directAssignedBySensor', numel(sensorNames));
gateReject = sensor_vector(analysis, ...
    'gateRejectedBySensor', numel(sensorNames));
mdaReject = sensor_vector(analysis, 'mdaRejectedBySensor', numel(sensorNames));
for sensorIndex = 1:numel(sensorNames)
    fprintf(fileId, ['%s: 输入=%d, 已分配=%d, 确定绑定直接分配=%d, ' ...
        '波门拒绝=%d, MDA拒绝=%d\n'], ...
        sensorNames{sensorIndex}, input(sensorIndex), ...
        assigned(sensorIndex), direct(sensorIndex), ...
        gateReject(sensorIndex), mdaReject(sensorIndex));
end

fprintf(fileId, '\n[错误关联事件] 数量=%d\n', ...
    numel(diagnostic.wrongAssociationEvents));
for index = 1:numel(diagnostic.wrongAssociationEvents)
    event = diagnostic.wrongAssociationEvents(index);
    fprintf(fileId, ['frame=%d t=%.6f sensor=%s local=%d truth=T%d ' ...
        'assigned=P%d assigned_truth=T%d candidates=%d cost=%.6g\n'], ...
        event.frameIndex, event.timeSecond, ...
        sensor_name(event.sensorId, sensorNames), event.localTrackId, ...
        event.truthId, event.assignedTrackId, ...
        event.assignedTrackTruthId, event.candidateCount, ...
        event.selectedCost);
end

fprintf(fileId, '\n[航迹断批/ID切换事件] 数量=%d\n', ...
    numel(diagnostic.trackBreakEvents));
for index = 1:numel(diagnostic.trackBreakEvents)
    event = diagnostic.trackBreakEvents(index);
    fprintf(fileId, ['truth=T%d P%d(frame=%d,t=%.6f) -> ' ...
        'P%d(frame=%d,t=%.6f), 间隔=%.6f s\n'], ...
        event.truthId, event.previousTrackId, ...
        event.previousFrameIndex, event.previousTimeSecond, ...
        event.nextTrackId, event.nextFrameIndex, ...
        event.nextTimeSecond, event.gapSecond);
end

fprintf(fileId, '\n[分平台航迹位置误差]\n');
for index = 1:numel(diagnostic.trackError)
    item = diagnostic.trackError(index);
    fprintf(fileId, ['P%d -> T%d: t=[%.6f,%.6f], 样本=%d, ' ...
        'RMSE=%.3f m, 中位数=%.3f m, P95=%.3f m, 最大=%.3f m\n'], ...
        item.trackId, item.truthId, item.startTimeSecond, ...
        item.endTimeSecond, item.sampleCount, item.rmseMeter, ...
        item.medianMeter, item.p95Meter, item.maximumMeter);
end
end

function event = wrong_event_template()
event = struct('frameIndex', 0, 'timeSecond', NaN, ...
    'sensorId', 0, 'localTrackId', 0, 'truthId', 0, ...
    'assignedTrackId', 0, 'assignedTrackTruthId', 0, ...
    'candidateCount', 0, 'selectedCost', NaN);
end

function event = break_event_template()
event = struct('truthId', 0, 'previousTrackId', 0, ...
    'nextTrackId', 0, 'previousFrameIndex', 0, ...
    'nextFrameIndex', 0, 'previousTimeSecond', NaN, ...
    'nextTimeSecond', NaN, 'gapSecond', NaN);
end

function item = track_error_template()
item = struct('trackId', 0, 'truthId', 0, 'sampleCount', 0, ...
    'startTimeSecond', NaN, 'endTimeSecond', NaN, ...
    'rmseMeter', NaN, 'medianMeter', NaN, ...
    'p95Meter', NaN, 'maximumMeter', NaN);
end

function truth = map_track_truth(trackId, map)
truth = zeros(size(trackId));
for index = 1:size(map, 1)
    truth(trackId == map(index, 1)) = map(index, 2);
end
end

function [positionEcef, valid] = raw_ecef_points(raw, selected)
x = field_or(raw, 'ecefX', zeros(1, 0));
y = field_or(raw, 'ecefY', zeros(1, 0));
z = field_or(raw, 'ecefZ', zeros(1, 0));
count = min([numel(selected), numel(x), numel(y), numel(z)]);
selected = logical(selected(1:count));
allPosition = double([x(1:count); y(1:count); z(1:count)]);
valid = all(isfinite(allPosition), 1) & selected;
positionEcef = allPosition(:, valid);
end

function name = sensor_name(sensorId, sensorNames)
if sensorId >= 1 && sensorId <= numel(sensorNames)
    name = sensorNames{sensorId};
else
    name = sprintf('sensor-%d', sensorId);
end
end

function value = sensor_vector(data, fieldName, count)
value = zeros(1, count);
source = field_or(data, fieldName, zeros(1, 0));
copyCount = min(count, numel(source));
value(1:copyCount) = double(source(1:copyCount));
end

function value = row_or(data, fieldName)
value = field_or(data, fieldName, zeros(1, 0));
if ~(isnumeric(value) || islogical(value))
    value = zeros(1, 0);
end
value = double(value(:)');
end

function value = pad_row(value, count, fill)
value = value(:)';
if numel(value) < count
    value(end + 1:count) = fill;
else
    value = value(1:count);
end
end

function value = scalar_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        isnumeric(data.(fieldName)) && isscalar(data.(fieldName)) && ...
        isfinite(data.(fieldName))
    value = double(data.(fieldName));
end
end

function value = field_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        ~isempty(data.(fieldName))
    value = data.(fieldName);
end
end

function close_file(fileId)
if fileId >= 0
    fclose(fileId);
end
end
