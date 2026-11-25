function figureHandle = show_platform_fusion_analysis_gui(result)
%SHOW_PLATFORM_FUSION_ANALYSIS_GUI 显示平台级融合专用分析窗口。
%   FIGUREHANDLE = SHOW_PLATFORM_FUSION_ANALYSIS_GUI(RESULT) 从平台级
%   仿真结果创建仅用于分析的GUI页签，包括关联诊断、整体正确率、各传感器
%   正确率、局部航迹滑窗、单目标轨迹和MDA详情。正确率图使用RESULT中
%   已离线汇总的真值诊断，单位为百分数；本函数不修改仿真状态或结果数据。
%   若RESULT为空则报错；旧结果缺少新增分传感器指标时会即时重新分析。
if nargin < 1 || isempty(result)
    error('show_platform_fusion_analysis_gui:MissingResult', ...
        'Platform-fusion analysis result is required.');
end
if isfield(result, 'analysis') && isstruct(result.analysis) && ...
        isfield(result.analysis, 'correctRateAssignedBySensorPct') && ...
        isfield(result.analysis, 'correctBySensor')
    analysis = result.analysis;
else
    analysis = analyze_platform_association_results(result);
end
analysis = ensure_policy_filter_fields(analysis);
figureHandle = uifigure('Name', '平台级融合关联分析', ...
    'Position', [70, 60, 1180, 720]);
layout = uigridlayout(figureHandle, [2, 1]);
layout.RowHeight = {38, '1x'};
layout.ColumnWidth = {'1x'};
layout.Padding = [8 8 8 8];
toolbar = uigridlayout(layout, [1, 2]);
toolbar.Layout.Row = 1;
toolbar.ColumnWidth = {'1x', 190};
toolbar.Padding = [0, 0, 0, 0];
uilabel(toolbar, 'FontWeight', 'bold', ...
    'Text', result_summary_text(result, analysis));
uibutton(toolbar, 'Text', '打开GUI同款3D Figure', ...
    'ButtonPushedFcn', @(~, ~) ...
    show_platform_fusion_gui_3d_figure(result));
tabGroup = uitabgroup(layout);
tabGroup.Layout.Row = 2;
add_summary_tab(tabGroup, analysis);
add_overall_accuracy_tab(tabGroup, analysis);
add_sensor_accuracy_tab(tabGroup, analysis);
add_local_track_window_tab(tabGroup, result);
add_single_target_tab(tabGroup, result, analysis);
add_mda_tuple_tab(tabGroup, analysis);
add_adsb_measurement_tab(tabGroup, result);
end

function add_sensor_accuracy_tab(tabGroup, analysis)
%ADD_SENSOR_ACCURACY_TAB 绘制各传感器的离线关联正确率。
%   ADD_SENSOR_ACCURACY_TAB(TABGROUP, ANALYSIS) 在平台分析窗口增加独立
%   页签，逐传感器展示正确/(正确+错误)，并列出正确、错误、漏关联数量。
%   漏关联只显示为独立计数，不进入该正确率分母。正确率单位为百分数、
%   计数单位为报告条数；
%   策略过滤和无法映射真值的报告不纳入分子或分母，NaN表示没有可评分样本。
%   此页只显示诊断结果，不改变在线融合。
tab = uitab(tabGroup, 'Title', '各传感器关联正确率');
layout = uigridlayout(tab, [2, 1]);
layout.RowHeight = {'1.5x', '1x'};
layout.ColumnWidth = {'1x'};
layout.Padding = [8 8 8 8];

rateAxis = uiaxes(layout);
sensorNumber = numel(analysis.sensorNames);
if analysis.hasData && isfield(analysis, ...
        'correctRateAssignedBySensorPct')
    values = analysis.correctRateAssignedBySensorPct(:);
    hasScoredData = any(isfinite(values));
else
    values = nan(sensorNumber, 1);
    hasScoredData = false;
end
if hasScoredData
    bar(rateAxis, values);
    rateAxis.XTick = 1:sensorNumber;
    rateAxis.XTickLabel = upper(analysis.sensorNames);
    ylim(rateAxis, [0 100]);
    ylabel(rateAxis, '关联正确率 (%)');
    rateAxis.YTick = 0:10:100;
else
    show_empty_axis(rateAxis, '无可评分的真值关联数据');
end
title(rateAxis, '分传感器已分配报告关联正确率（正确/(正确+错误)）');
grid(rateAxis, 'on');

rows = cell(sensorNumber, 5);
for sensorIndex = 1:sensorNumber
    rows(sensorIndex, :) = {upper(analysis.sensorNames{sensorIndex}), ...
        analysis.correctBySensor(sensorIndex), ...
        analysis.wrongBySensor(sensorIndex), ...
        analysis.missBySensor(sensorIndex), ...
        percent_text(analysis.correctRateAssignedBySensorPct(sensorIndex))};
end
uitable(layout, 'Data', rows, 'RowName', {}, ...
    'ColumnName', {'传感器', '正确数', '错误数', '漏关联数', ...
    '关联正确率'}, ...
    'ColumnWidth', {90, 75, 75, 90, 150});
end

function add_local_track_window_tab(tabGroup, result)
tab = uitab(tabGroup, 'Title', '局部航迹滑窗');
layout = uigridlayout(tab, [2, 1]);
layout.RowHeight = {38, '1x'};
layout.Padding = [8, 8, 8, 8];
toolbar = uigridlayout(layout, [1, 2]);
toolbar.ColumnWidth = {'1x', 150};
toolbar.Padding = [0, 0, 0, 0];
summaryLabel = uilabel(toolbar, 'Text', '');
uibutton(toolbar, 'Text', '打开滑窗参数设置', ...
    'ButtonPushedFcn', @(~, ~) platform_fusion_window_settings_gui());
dataTable = uitable(layout, 'RowName', {}, ...
    'ColumnName', {'帧', '时间(s)', '传感器', '本地批号', ...
    '累计点数', '窗口点数', '平台航迹', '即时代价', ...
    'N秒总体代价', 'MDA所选代价', '判定'}, ...
    'ColumnWidth', {55, 75, 70, 75, 70, 70, 75, 80, 95, 80, 210});
[rows, totalNumber] = local_track_window_rows(result);
if isempty(rows)
    dataTable.Data = {NaN, NaN, '-', NaN, NaN, NaN, NaN, ...
        NaN, NaN, NaN, '旧结果没有局部航迹滑窗字段，请重新运行仿真'};
    summaryLabel.Text = '无局部航迹滑窗诊断';
else
    dataTable.Data = rows;
    summaryLabel.Text = sprintf( ...
        '局部航迹报告=%d；表格显示最近%d条（历史点只计代价，不重复更新状态）', ...
        totalNumber, size(rows, 1));
end
end

function [rows, totalNumber] = local_track_window_rows(result)
rows = cell(0, 11);
totalNumber = 0;
history = field_or(result, 'frameInfoHistory', cell(1, 0));
if ~iscell(history)
    return;
end
sensorNames = {'RADAR', 'EOIR', 'ESM', 'IFF', 'TCAS', 'ADS-B'};
maximumRowNumber = 5000;
for historyIndex = 1:numel(history)
    frame = history{historyIndex};
    if ~isstruct(frame)
        continue;
    end
    sensorId = numeric_row(frame, 'measurementSensorId');
    localTrackId = numeric_row(frame, 'measurementLocalTrackId');
    pointCount = numeric_row(frame, ...
        'measurementLocalTrackPointCount');
    windowPointCount = numeric_row(frame, ...
        'measurementLocalTrackWindowPointCount');
    assignedTrackId = numeric_row(frame, 'assignedTrackId');
    instantCost = numeric_row(frame, ...
        'measurementLocalTrackInstantCost');
    windowCost = numeric_row(frame, ...
        'measurementLocalTrackWindowCost');
    finalCost = numeric_row(frame, ...
        'measurementLocalTrackFinalCost');
    selectedCost = numeric_row(frame, 'measurementSelectedCost');
    decision = cell_row(frame, 'measurementLocalTrackDecision');
    reportNumber = max([numel(sensorId), numel(localTrackId), ...
        numel(pointCount), numel(windowPointCount), ...
        numel(assignedTrackId), numel(decision)]);
    for reportIndex = 1:reportNumber
        sensorIndex = indexed_number(sensorId, reportIndex, 0);
        sensorName = '-';
        if sensorIndex >= 1 && sensorIndex <= numel(sensorNames)
            sensorName = sensorNames{sensorIndex};
        end
        rows(end + 1, :) = { ...
            scalar_or(frame, 'frameIndex', historyIndex), ...
            scalar_or(frame, 'timeSecond', NaN), sensorName, ...
            indexed_number(localTrackId, reportIndex, 0), ...
            indexed_number(pointCount, reportIndex, 0), ...
            indexed_number(windowPointCount, reportIndex, 0), ...
            indexed_number(assignedTrackId, reportIndex, 0), ...
            indexed_number(instantCost, reportIndex, NaN), ...
            indexed_number(windowCost, reportIndex, NaN), ...
            selected_or_window_cost( ...
            selectedCost, finalCost, reportIndex), ...
            indexed_cell(decision, reportIndex, '')}; %#ok<AGROW>
        totalNumber = totalNumber + 1;
    end
    if size(rows, 1) > maximumRowNumber
        rows = rows(end - maximumRowNumber + 1:end, :);
    end
end
end

function value = selected_or_window_cost(selectedCost, windowFinalCost, index)
value = indexed_number(selectedCost, index, NaN);
if ~isfinite(value)
    value = indexed_number(windowFinalCost, index, NaN);
end
end

function value = numeric_row(data, fieldName)
value = zeros(1, 0);
if isstruct(data) && isfield(data, fieldName) && ...
        isnumeric(data.(fieldName))
    value = double(data.(fieldName)(:))';
end
end

function value = cell_row(data, fieldName)
value = cell(1, 0);
if isstruct(data) && isfield(data, fieldName) && ...
        iscell(data.(fieldName))
    value = reshape(data.(fieldName), 1, []);
end
end

function value = indexed_number(data, index, defaultValue)
value = defaultValue;
if index <= numel(data) && isfinite(data(index))
    value = data(index);
end
end

function value = indexed_cell(data, index, defaultValue)
value = defaultValue;
if index <= numel(data) && ~isempty(data{index})
    value = char(string(data{index}));
end
end

function add_summary_tab(tabGroup, analysis)
tab = uitab(tabGroup, 'Title', '平台关联分析');
gridLayout = uigridlayout(tab, [2, 2]);
gridLayout.RowHeight = {'1x', '1x'};
gridLayout.ColumnWidth = {'1x', '1x'};
gridLayout.Padding = [8 8 8 8];

sensorAxis = uiaxes(gridLayout);
sensorAxis.Layout.Row = 1;
sensorAxis.Layout.Column = 1;
if analysis.hasData
    values = [analysis.inputBySensor(:), analysis.eligibleInputBySensor(:), ...
        analysis.assignedBySensor(:), analysis.policyFilteredBySensor(:), ...
        analysis.unassignedBySensor(:)];
    bar(sensorAxis, values, 'grouped');
    sensorAxis.XTick = 1:numel(analysis.sensorNames);
    sensorAxis.XTickLabel = upper(analysis.sensorNames);
    legend(sensorAxis, {'总输入', '实际参与关联', '最终关联', ...
        '策略过滤（未参与）', '真正漏关联'}, ...
        'Location', 'best');
    ylabel(sensorAxis, '报告数');
else
    show_empty_axis(sensorAxis, '本次运行没有平台关联诊断数据');
end
title(sensorAxis, '各传感器报告去向（策略过滤不计漏关联）');
grid(sensorAxis, 'on');

candidateAxis = uiaxes(gridLayout);
candidateAxis.Layout.Row = 1;
candidateAxis.Layout.Column = 2;
if analysis.hasData
    bar(candidateAxis, analysis.candidateCountBins, 'stacked');
    candidateAxis.XTick = 1:numel(analysis.sensorNames);
    candidateAxis.XTickLabel = upper(analysis.sensorNames);
    legend(candidateAxis, {'0条候选', '1条候选', '2条候选', '3条及以上'}, ...
        'Location', 'best');
    ylabel(candidateAxis, '量测报告数');
else
    show_empty_axis(candidateAxis, '无波门候选统计');
end
title(candidateAxis, '实际参与关联量测的波门候选航迹数');
grid(candidateAxis, 'on');

timeAxis = uiaxes(gridLayout);
timeAxis.Layout.Row = 2;
timeAxis.Layout.Column = 1;
validFrame = isfinite(analysis.frameTime);
if any(validFrame)
    window = min(50, max(1, sum(validFrame)));
    time = analysis.frameTime(validFrame);
    correct = movsum(analysis.frameCorrectCount(validFrame), window);
    wrong = movsum(analysis.frameWrongCount(validFrame), window);
    miss = movsum(analysis.frameMissCount(validFrame), window);
    policyFiltered = movsum( ...
        analysis.framePolicyFilteredCount(validFrame), window);
    plot(timeAxis, time, correct, '-', 'LineWidth', 1.4, ...
        'DisplayName', '正确');
    hold(timeAxis, 'on');
    plot(timeAxis, time, wrong, '-', 'LineWidth', 1.4, ...
        'DisplayName', '错误');
    plot(timeAxis, time, miss, '-', 'LineWidth', 1.4, ...
        'DisplayName', '真正漏关联');
    plot(timeAxis, time, policyFiltered, '-', 'LineWidth', 1.2, ...
        'DisplayName', '策略过滤（未参与）');
    hold(timeAxis, 'off');
    xlabel(timeAxis, '时间 (s)');
    ylabel(timeAxis, sprintf('%d帧滑动计数', window));
    legend(timeAxis, 'show', 'Location', 'best');
else
    show_empty_axis(timeAxis, '无真值关联时间序列');
end
title(timeAxis, '离线真值关联结果（不参与融合）');
grid(timeAxis, 'on');

summaryGrid = uigridlayout(gridLayout, [1, 1]);
summaryGrid.Layout.Row = 2;
summaryGrid.Layout.Column = 2;
summaryGrid.Padding = [0 0 0 0];
uitable(summaryGrid, 'Data', summary_rows(analysis), ...
    'RowName', {}, 'ColumnName', {'指标', '结果'}, ...
    'ColumnWidth', {220, '1x'});
end

function rows = summary_rows(analysis)
rows = { ...
    '总输入报告', sum(analysis.inputBySensor); ...
    '策略过滤（未参与关联）', analysis.policyFilteredCount; ...
    '实际参与关联报告', sum(analysis.eligibleInputBySensor); ...
    '最终关联报告', sum(analysis.assignedBySensor); ...
    '正确 / 错误 / 真正漏关联', sprintf('%d / %d / %d', ...
        analysis.correctAssociationCount, analysis.wrongAssociationCount, ...
        analysis.missAssociationCount); ...
    '参与关联报告的分配率', percent_text(safe_percent_value( ...
        sum(analysis.assignedBySensor), ...
        sum(analysis.eligibleInputBySensor))); ...
    '正确率（已关联为分母）', percent_text(analysis.correctRateAssignedPct); ...
    '正确率（参与关联真值报告为分母）', ...
        percent_text(analysis.correctRateAllTruthPct); ...
    '策略过滤诊断字段', policy_diagnostic_text(analysis); ...
    '有歧义量测（候选>=2）', sprintf('%d (%s)', ...
        analysis.ambiguousReportCount, ...
        percent_text(analysis.ambiguousReportRatePct)); ...
    '平均 / 最大波门候选数', sprintf('%.2f / %d', ...
        analysis.meanCandidateCount, analysis.maximumCandidateCount); ...
    '最优-次优代价间隔（均值/中位数）', sprintf('%.3f / %.3f', ...
        analysis.meanBestSecondCostGap, analysis.medianBestSecondCostGap); ...
    'ID切换 / 碎片数', sprintf('%d / %d', ...
        analysis.idSwitchCount, analysis.fragmentationCount); ...
    '混杂航迹数 / 加权纯度', sprintf('%d / %s', ...
        analysis.mixedTrackCount, percent_text(analysis.weightedTrackPurityPct)); ...
    '已保存MDA详细帧', analysis.detailFrameCount};
end

function add_overall_accuracy_tab(tabGroup, analysis)
tab = uitab(tabGroup, 'Title', '整体关联正确率');
layout = uigridlayout(tab, [1, 2]);
layout.RowHeight = {'1x'};
layout.ColumnWidth = {'1.35x', '1x'};
layout.Padding = [8 8 8 8];

rateAxis = uiaxes(layout);
rateAxis.Layout.Row = 1;
rateAxis.Layout.Column = 1;
validFrame = isfinite(analysis.frameTime);
if any(validFrame)
    timeSecond = analysis.frameTime(validFrame);
    cumulativeCorrect = cumsum(analysis.frameCorrectCount(validFrame));
    cumulativeWrong = cumsum(analysis.frameWrongCount(validFrame));
    cumulativeMiss = cumsum(analysis.frameMissCount(validFrame));
    assignedDenominator = cumulativeCorrect + cumulativeWrong;
    allTruthDenominator = assignedDenominator + cumulativeMiss;
    assignedRate = percent_series(cumulativeCorrect, assignedDenominator);
    allTruthRate = percent_series(cumulativeCorrect, allTruthDenominator);
    plot(rateAxis, timeSecond, assignedRate, '-', 'LineWidth', 1.8, ...
        'DisplayName', '正确/(正确+错误)');
    hold(rateAxis, 'on');
    plot(rateAxis, timeSecond, allTruthRate, '-', 'LineWidth', 1.8, ...
        'DisplayName', '正确/(正确+错误+真正漏关联)');
    hold(rateAxis, 'off');
    ylim(rateAxis, [0, 100]);
    xlabel(rateAxis, '时间 (s)');
    ylabel(rateAxis, '累计关联正确率 (%)');
    legend(rateAxis, 'show', 'Location', 'best');
else
    show_empty_axis(rateAxis, '无可用的逐帧关联真值统计');
end
title(rateAxis, '平台级整体累计关联正确率');
grid(rateAxis, 'on');

countAxis = uiaxes(layout);
countAxis.Layout.Row = 1;
countAxis.Layout.Column = 2;
counts = [analysis.correctAssociationCount, ...
    analysis.wrongAssociationCount, analysis.missAssociationCount, ...
    analysis.policyFilteredTruthCount];
if sum(counts) > 0
    chart = bar(countAxis, counts, 'FaceColor', 'flat');
    chart.CData = [0.20, 0.65, 0.32; ...
        0.85, 0.28, 0.24; ...
        0.95, 0.65, 0.16; ...
        0.55, 0.55, 0.55];
    countAxis.XTick = 1:4;
    countAxis.XTickLabel = {'正确', '错误', '真正漏关联', '策略过滤'};
    ylabel(countAxis, '量测报告数');
    for index = 1:numel(counts)
        text(countAxis, index, counts(index), sprintf('%d', counts(index)), ...
            'HorizontalAlignment', 'center', ...
            'VerticalAlignment', 'bottom', 'FontWeight', 'bold');
    end
else
    show_empty_axis(countAxis, '无关联结果或策略过滤统计');
end
title(countAxis, sprintf(['总体结果：已关联口径 %s，' ...
    '参与关联真值报告口径 %s'], ...
    percent_text(analysis.correctRateAssignedPct), ...
    percent_text(analysis.correctRateAllTruthPct)));
grid(countAxis, 'on');
end

function rate = percent_series(numerator, denominator)
rate = nan(size(numerator));
valid = denominator > 0;
rate(valid) = 100 * numerator(valid) ./ denominator(valid);
end

function add_single_target_tab(tabGroup, result, analysis)
tab = uitab(tabGroup, 'Title', '单目标真值/平台航迹/量测');
layout = uigridlayout(tab, [2, 2]);
layout.RowHeight = {38, '1x'};
layout.ColumnWidth = {'1x', '1x'};
layout.Padding = [8 8 8 8];

toolbar = uigridlayout(layout, [1, 4]);
toolbar.Layout.Row = 1;
toolbar.Layout.Column = [1, 2];
toolbar.ColumnWidth = {70, 180, '1x', 220};
toolbar.Padding = [0 0 0 0];
uilabel(toolbar, 'Text', '目标：', 'FontWeight', 'bold');
selector = uidropdown(toolbar);
summaryLabel = uilabel(toolbar, 'Text', '');
hintLabel = uilabel(toolbar, 'Text', ...
    '黑=真值  橙=平台航迹  蓝=雷达  紫=TCAS  绿=ADS-B');
hintLabel.HorizontalAlignment = 'right';

axis3d = uiaxes(layout);
axis3d.Layout.Row = 2;
axis3d.Layout.Column = 1;
axis2d = uiaxes(layout);
axis2d.Layout.Row = 2;
axis2d.Layout.Column = 2;

targetIds = single_target_ids(result);
if isempty(targetIds)
    selector.Items = {'无可用目标'};
    selector.Enable = 'off';
    show_empty_axis(axis3d, ...
        '旧结果没有单目标真值/量测归属数据，请重新运行仿真');
    show_empty_axis(axis2d, ...
        '需要仿真真值或带target_id_true的雷达/TCAS/ADS-B量测');
    summaryLabel.Text = '未找到可分析目标';
    return;
end
items = cell(1, numel(targetIds));
for index = 1:numel(targetIds)
    targetId = targetIds(index);
    counts = target_measurement_counts(result, targetId);
    items{index} = sprintf('T%d  R/T/A=%d/%d/%d', ...
        targetId, counts(1), counts(2), counts(3));
end
selector.Items = items;
selector.ItemsData = targetIds;
selector.Value = default_single_target_id(result, targetIds);
refresh_single_target_tab(selector, axis3d, axis2d, ...
    summaryLabel, result, analysis);
selector.ValueChangedFcn = @(source, ~) refresh_single_target_tab( ...
    source, axis3d, axis2d, summaryLabel, result, analysis);
end

function refresh_single_target_tab(selector, axis3d, axis2d, ...
        summaryLabel, result, analysis)
targetId = selector.Value;
if ~isnumeric(targetId) || ~isscalar(targetId)
    return;
end
refLlaDeg = field_or(field_or(result, 'simConfig', struct()), ...
    'ref_lla', [39, 116, 0]);
[truthEcef, truthTime] = target_truth_points(result, targetId);
[platformEcef, platformTime, platformTrackId] = ...
    target_platform_points(result, analysis, targetId);
radarEcef = target_measurement_points( ...
    field_or(result, 'rawRadar', struct()), targetId);
tcasEcef = target_measurement_points( ...
    field_or(result, 'rawTcas', struct()), targetId);
adsbEcef = target_measurement_points( ...
    field_or(result, 'rawAdsb', struct()), targetId);

truthEnu = ecef_points_to_enu(truthEcef, refLlaDeg);
platformEnu = ecef_points_to_enu(platformEcef, refLlaDeg);
radarEnu = ecef_points_to_enu(radarEcef, refLlaDeg);
tcasEnu = ecef_points_to_enu(tcasEcef, refLlaDeg);
adsbEnu = ecef_points_to_enu(adsbEcef, refLlaDeg);

cla(axis3d);
hold(axis3d, 'on');
plot_single_target_truth(axis3d, truthEnu, true);
plot_single_target_platform(axis3d, platformEnu, platformTime, ...
    platformTrackId, true);
plot_single_target_measurements(axis3d, radarEnu, tcasEnu, adsbEnu, true);
hold(axis3d, 'off');
xlabel(axis3d, '东向 E (km)');
ylabel(axis3d, '北向 N (km)');
zlabel(axis3d, '高度 U (km)');
title(axis3d, sprintf('目标T%d：三维真值、平台航迹与原始量测', targetId));
grid(axis3d, 'on');
axis(axis3d, 'equal');
view(axis3d, 35, 25);
legend(axis3d, 'show', 'Location', 'best');

cla(axis2d);
hold(axis2d, 'on');
plot_single_target_truth(axis2d, truthEnu, false);
plot_single_target_platform(axis2d, platformEnu, platformTime, ...
    platformTrackId, false);
plot_single_target_measurements(axis2d, radarEnu, tcasEnu, adsbEnu, false);
hold(axis2d, 'off');
xlabel(axis2d, '东向 E (km)');
ylabel(axis2d, '北向 N (km)');
title(axis2d, sprintf('目标T%d：水平面局部放大', targetId));
grid(axis2d, 'on');
axis(axis2d, 'equal');
legend(axis2d, 'show', 'Location', 'best');

counts = target_measurement_counts(result, targetId);
bindingText = target_local_track_binding_text(result, targetId);
summaryLabel.Text = sprintf([ ...
    '真值点=%d，平台点=%d（航迹碎片=%d），雷达/TCAS/ADS-B=%d/%d/%d；批号绑定：%s'], ...
    size(truthEcef, 2), size(platformEcef, 2), ...
    numel(unique(platformTrackId(platformTrackId > 0))), ...
    counts(1), counts(2), counts(3), bindingText);
if isempty(truthTime)
    summaryLabel.Text = [summaryLabel.Text, '；无真值轨迹，请重新运行'];
end
end

function textValue = target_local_track_binding_text(result, targetId)
history = field_or(result, 'frameInfoHistory', cell(1, 0));
if ~iscell(history)
    textValue = '无';
    return;
end
sensorIds = [1, 5, 6];
sensorLabels = {'R', 'T', 'A'};
localIds = cell(1, numel(sensorIds));
platformIds = cell(1, numel(sensorIds));
for historyIndex = 1:numel(history)
    frame = history{historyIndex};
    truthId = numeric_row(frame, 'rawTruthId');
    sensorId = numeric_row(frame, 'measurementSensorId');
    localTrackId = numeric_row(frame, 'measurementLocalTrackId');
    assignedTrackId = numeric_row(frame, 'assignedTrackId');
    reportNumber = min([numel(truthId), numel(sensorId), ...
        numel(localTrackId), numel(assignedTrackId)]);
    for reportIndex = 1:reportNumber
        sensorPosition = find(sensorIds == sensorId(reportIndex), ...
            1, 'first');
        if isempty(sensorPosition) || truthId(reportIndex) ~= targetId || ...
                localTrackId(reportIndex) <= 0
            continue;
        end
        existingPosition = find( ...
            localIds{sensorPosition} == localTrackId(reportIndex), ...
            1, 'first');
        if isempty(existingPosition)
            localIds{sensorPosition}(end + 1) = ...
                localTrackId(reportIndex); %#ok<AGROW>
            platformIds{sensorPosition}{end + 1} = zeros(1, 0); %#ok<AGROW>
            existingPosition = numel(localIds{sensorPosition});
        end
        if assignedTrackId(reportIndex) > 0
            platformIds{sensorPosition}{existingPosition} = unique([ ...
                platformIds{sensorPosition}{existingPosition}, ...
                assignedTrackId(reportIndex)], 'stable');
        end
    end
end
parts = cell(1, 0);
for sensorPosition = 1:numel(sensorIds)
    for localPosition = 1:numel(localIds{sensorPosition})
        assigned = platformIds{sensorPosition}{localPosition};
        if isempty(assigned)
            platformText = '-';
        else
            platformText = strjoin(compose('P%d', assigned), '/');
        end
        parts{end + 1} = sprintf('%s%d→%s', ... %#ok<AGROW>
            sensorLabels{sensorPosition}, ...
            localIds{sensorPosition}(localPosition), platformText);
    end
end
if isempty(parts)
    textValue = '无有效批号';
else
    textValue = strjoin(parts, '，');
end
end

function targetIds = single_target_ids(result)
targetIds = zeros(1, 0);
truth = field_or(result, 'truthTrajectories', struct());
if isstruct(truth) && isfield(truth, 'targetId')
    targetIds = [targetIds, double(truth.targetId(:)')]; %#ok<AGROW>
end
names = {'rawRadar', 'rawTcas', 'rawAdsb'};
for index = 1:numel(names)
    raw = field_or(result, names{index}, struct());
    if isstruct(raw) && isfield(raw, 'targetId') && isnumeric(raw.targetId)
        targetIds = [targetIds, double(raw.targetId(:)')]; %#ok<AGROW>
    end
end
targetIds = unique(targetIds(isfinite(targetIds) & targetIds > 0));
end

function targetId = default_single_target_id(result, targetIds)
score = zeros(size(targetIds));
for index = 1:numel(targetIds)
    score(index) = sum(target_measurement_counts(result, targetIds(index)));
end
[~, bestIndex] = max(score);
targetId = targetIds(bestIndex);
end

function counts = target_measurement_counts(result, targetId)
counts = zeros(1, 3);
names = {'rawRadar', 'rawTcas', 'rawAdsb'};
for index = 1:numel(names)
    raw = field_or(result, names{index}, struct());
    ids = field_or(raw, 'targetId', zeros(1, 0));
    if isnumeric(ids)
        counts(index) = sum(ids == targetId);
    end
end
end

function [positionEcef, time] = target_truth_points(result, targetId)
positionEcef = zeros(3, 0);
time = zeros(1, 0);
truth = field_or(result, 'truthTrajectories', struct());
if ~isstruct(truth) || ~logical(field_or(truth, 'available', false)) || ...
        ~isfield(truth, 'targetId') || ...
        ~isfield(truth, 'positionEcef')
    return;
end
targetIndex = find(truth.targetId == targetId, 1, 'first');
if isempty(targetIndex) || size(truth.positionEcef, 3) < targetIndex
    return;
end
positionEcef = truth.positionEcef(:, :, targetIndex);
time = field_or(truth, 'time', zeros(1, size(positionEcef, 2)));
end

function [positionEcef, time, trackId] = ...
        target_platform_points(result, analysis, targetId)
positionEcef = zeros(3, 0);
time = zeros(1, 0);
trackId = zeros(1, 0);
samples = field_or(result, 'platformTrackSamples', struct());
if ~isstruct(samples) || ~isfield(samples, 'trackId')
    return;
end
sampleTrackId = double(samples.trackId(:)');
sampleTruthId = zeros(size(sampleTrackId));
trackTruthMap = field_or(analysis, 'trackTruthMap', zeros(0, 2));
for index = 1:size(trackTruthMap, 1)
    sampleTruthId(sampleTrackId == trackTruthMap(index, 1)) = ...
        trackTruthMap(index, 2);
end
selected = sampleTruthId == targetId;
[positionEcef, valid] = raw_ecef_points(samples, selected);
timeValue = field_or(samples, 'time', zeros(size(sampleTrackId)));
time = double(timeValue(selected));
time = time(valid);
trackId = sampleTrackId(selected);
trackId = trackId(valid);
end

function positionEcef = target_measurement_points(raw, targetId)
positionEcef = zeros(3, 0);
if ~isstruct(raw)
    return;
end
ids = field_or(raw, 'targetId', zeros(1, 0));
if ~isnumeric(ids)
    return;
end
[positionEcef, ~] = raw_ecef_points(raw, ids == targetId);
end

function [positionEcef, valid] = raw_ecef_points(raw, selected)
x = field_or(raw, 'ecefX', zeros(1, 0));
y = field_or(raw, 'ecefY', zeros(1, 0));
z = field_or(raw, 'ecefZ', zeros(1, 0));
count = min([numel(selected), numel(x), numel(y), numel(z)]);
selected = logical(selected(1:count));
positionEcef = double([x(1:count); y(1:count); z(1:count)]);
positionEcef = positionEcef(:, selected);
valid = all(isfinite(positionEcef), 1);
positionEcef = positionEcef(:, valid);
end

function positionEnu = ecef_points_to_enu(positionEcef, refLlaDeg)
positionEnu = zeros(3, 0);
if isempty(positionEcef)
    return;
end
rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);
positionEnu = rotation * (positionEcef - refEcef(:));
positionEnu = positionEnu / 1e3;
end

function plot_single_target_truth(axisHandle, positionEnu, isThreeDimensional)
if isempty(positionEnu)
    return;
end
if isThreeDimensional
    plot3(axisHandle, positionEnu(1, :), positionEnu(2, :), ...
        positionEnu(3, :), 'k-', 'LineWidth', 2.2, ...
        'DisplayName', '目标真值');
else
    plot(axisHandle, positionEnu(1, :), positionEnu(2, :), ...
        'k-', 'LineWidth', 2.2, 'DisplayName', '目标真值');
end
end

function plot_single_target_platform(axisHandle, positionEnu, time, ...
        trackId, isThreeDimensional)
if isempty(positionEnu)
    return;
end
trackValues = unique(trackId(trackId > 0));
for index = 1:numel(trackValues)
    selected = trackId == trackValues(index);
    [~, order] = sort(time(selected));
    points = positionEnu(:, selected);
    points = points(:, order);
    visibility = 'off';
    displayName = '';
    if index == 1
        visibility = 'on';
        displayName = '平台融合航迹';
    end
    if isThreeDimensional
        plot3(axisHandle, points(1, :), points(2, :), points(3, :), ...
            '-.', 'Color', [0.95, 0.45, 0.05], 'LineWidth', 1.7, ...
            'HandleVisibility', visibility, 'DisplayName', displayName);
    else
        plot(axisHandle, points(1, :), points(2, :), '-.', ...
            'Color', [0.95, 0.45, 0.05], 'LineWidth', 1.7, ...
            'HandleVisibility', visibility, 'DisplayName', displayName);
    end
end
end

function plot_single_target_measurements(axisHandle, radarEnu, ...
        tcasEnu, adsbEnu, isThreeDimensional)
plot_single_measurement_set(axisHandle, radarEnu, isThreeDimensional, ...
    [0.10, 0.45, 0.90], 'o', '雷达原始量测');
plot_single_measurement_set(axisHandle, tcasEnu, isThreeDimensional, ...
    [0.65, 0.20, 0.75], '^', 'TCAS原始量测');
plot_single_measurement_set(axisHandle, adsbEnu, isThreeDimensional, ...
    [0.15, 0.65, 0.25], 's', 'ADS-B原始量测');
end

function plot_single_measurement_set(axisHandle, positionEnu, ...
        isThreeDimensional, color, marker, displayName)
if isempty(positionEnu)
    return;
end
if isThreeDimensional
    scatter3(axisHandle, positionEnu(1, :), positionEnu(2, :), ...
        positionEnu(3, :), 20, color, marker, 'filled', ...
        'DisplayName', displayName);
else
    scatter(axisHandle, positionEnu(1, :), positionEnu(2, :), ...
        20, color, marker, 'filled', 'DisplayName', displayName);
end
end

function add_mda_tuple_tab(tabGroup, analysis)
tab = uitab(tabGroup, 'Title', 'MDA元组与代价');
layout = uigridlayout(tab, [2, 1]);
layout.RowHeight = {36, '1x'};
layout.ColumnWidth = {'1x'};
layout.Padding = [8 8 8 8];
toolbar = uigridlayout(layout, [1, 3]);
toolbar.Layout.Row = 1;
toolbar.ColumnWidth = {110, 250, '1x'};
toolbar.Padding = [0 0 0 0];
uilabel(toolbar, 'Text', '详细诊断帧：', 'FontWeight', 'bold');
selector = uidropdown(toolbar);
summaryLabel = uilabel(toolbar, 'Text', '');
tupleTable = uitable(layout, 'RowName', {}, ...
    'ColumnName', {'簇', '求解器', '平台航迹', '元组排名', ...
    '元组（传感器:报告/检测/本地批号）', '代价', '最终选择', ...
    '所选代价相对本航迹最优增量', '元组报告真值', ...
    '航迹参考真值', '离线判定', '判定依据'}, ...
    'ColumnWidth', {45, 65, 75, 65, 300, 75, 65, 115, ...
    190, 90, 80, 250});
tupleTable.Layout.Row = 2;

if isempty(analysis.detailFrames)
    selector.Items = {'无详细帧'};
    selector.Enable = 'off';
    tupleTable.Data = {'-', '-', '-', '-', ...
        '本次运行没有采样到含MDA冲突簇的详细帧', NaN, '-', NaN, ...
        '-', '-', '未知', '请重新运行并确认存在MDA冲突簇'};
    summaryLabel.Text = '基础计数仍可在“平台关联分析”页查看';
    return;
end

items = cell(1, numel(analysis.detailFrames));
for index = 1:numel(analysis.detailFrames)
    detail = analysis.detailFrames(index);
    items{index} = sprintf('#%d  t=%.2fs  歧义评分=%.0f', ...
        detail.frameIndex, detail.timeSecond, detail.ambiguityScore);
end
selector.Items = items;
selector.ItemsData = 1:numel(items);
selector.Value = 1;
refresh_mda_table(selector, tupleTable, summaryLabel, ...
    analysis.detailFrames, analysis);
selector.ValueChangedFcn = @(source, ~) refresh_mda_table( ...
    source, tupleTable, summaryLabel, analysis.detailFrames, analysis);
end

function refresh_mda_table(selector, tupleTable, summaryLabel, ...
        detailFrames, analysis)
index = selector.Value;
if ~isnumeric(index) || index < 1 || index > numel(detailFrames)
    return;
end
detail = detailFrames(index);
[tableRows, verdictCode, selectedMask] = mda_tuple_rows( ...
    detail.mda, field_or(analysis, 'trackTruthMap', zeros(0, 2)));
tupleTable.Data = tableRows;
apply_mda_verdict_styles(tupleTable, verdictCode, selectedMask);
selectedCorrect = sum(selectedMask & verdictCode == 1);
selectedWrong = sum(selectedMask & verdictCode == -1);
selectedMiss = sum(selectedMask & verdictCode == -2);
selectedUnknown = sum(selectedMask & verdictCode == 0);
summaryLabel.Text = sprintf(['帧 %d，t=%.3fs；候选对=%d，冲突簇=%d，' ...
    '最大航迹簇=%d，最大量测簇=%d；最终正确/错误/漏检/未知=%d/%d/%d/%d'], ...
    detail.frameIndex, detail.timeSecond, ...
    scalar_or(detail.mda, 'candidatePairCount', 0), ...
    scalar_or(detail.mda, 'clusterCount', 0), ...
    scalar_or(detail.mda, 'maximumTrackClusterSize', 0), ...
    scalar_or(detail.mda, 'maximumMeasurementClusterSize', 0), ...
    selectedCorrect, selectedWrong, selectedMiss, selectedUnknown);
end

function [rows, verdictCode, selectedMask] = mda_tuple_rows(mda, trackTruthMap)
rows = cell(0, 12);
verdictCode = zeros(1, 0);
selectedMask = false(1, 0);
if ~isstruct(mda) || ~isfield(mda, 'clusters')
    return;
end
for clusterIndex = 1:numel(mda.clusters)
    cluster = mda.clusters(clusterIndex);
    if ~isfield(cluster, 'trackTuple')
        continue;
    end
    for trackIndex = 1:numel(cluster.trackTuple)
        track = cluster.trackTuple(trackIndex);
        for tupleIndex = 1:numel(track.tuples)
            tuple = track.tuples(tupleIndex);
            selectedText = '否';
            if tuple.selected
                selectedText = '是';
            end
            trackTruthId = track_truth_id(track.trackId, trackTruthMap);
            [tupleTruthId, tupleTruthText] = tuple_truth_description( ...
                tuple.measurementIndex, cluster);
            isMissTuple = ~any(tuple.measurementIndex > 0);
            verdict = classify_mda_tuple_truth(tupleTruthId, ...
                trackTruthId, tuple.selected, isMissTuple);
            rows(end + 1, :) = { ...
                cluster.clusterIndex, ...
                cluster.solver, ...
                track.trackId, ...
                tuple.rank, ...
                tuple_description(tuple.measurementIndex, cluster), ...
                tuple.cost, ...
                selectedText, ...
                track.selectedMinusBestCost, ...
                tupleTruthText, ...
                truth_id_text(trackTruthId), ...
                verdict.label, ...
                verdict.reason}; %#ok<AGROW>
            verdictCode(end + 1) = verdict.code; %#ok<AGROW>
            selectedMask(end + 1) = logical(tuple.selected); %#ok<AGROW>
        end
    end
end
if isempty(rows)
    rows = {'-', '-', '-', '-', '该详细帧没有可显示元组', NaN, '-', NaN, ...
        '-', '-', '未知', '无元组诊断数据'};
    verdictCode = 0;
    selectedMask = false;
end
end

function [truthId, textValue] = tuple_truth_description( ...
        measurementIndex, cluster)
selectedIndex = measurementIndex(measurementIndex > 0);
truthId = zeros(1, numel(selectedIndex));
if isempty(selectedIndex)
    textValue = '<漏检元组>';
    return;
end
parts = cell(1, numel(selectedIndex));
for index = 1:numel(selectedIndex)
    activeIndex = selectedIndex(index);
    localPosition = find(cluster.measurementIndex == activeIndex, 1);
    if isempty(localPosition)
        parts{index} = sprintf('M%d=未知', activeIndex);
        continue;
    end
    sensorId = cluster.measurementSensorId(localPosition);
    truth = 0;
    if isfield(cluster, 'measurementTruthId') && ...
            isnumeric(cluster.measurementTruthId) && ...
            localPosition <= numel(cluster.measurementTruthId)
        truth = cluster.measurementTruthId(localPosition);
    end
    truthId(index) = truth;
    parts{index} = sprintf('%s=%s', sensor_name(sensorId), ...
        truth_id_text(truth));
end
textValue = strjoin(parts, ' + ');
end

function truthId = track_truth_id(trackId, trackTruthMap)
truthId = 0;
if ~isnumeric(trackTruthMap) || size(trackTruthMap, 2) < 2
    return;
end
match = find(trackTruthMap(:, 1) == trackId, 1, 'first');
if ~isempty(match)
    truthId = trackTruthMap(match, 2);
end
end

function textValue = truth_id_text(truthId)
if isnumeric(truthId) && isscalar(truthId) && ...
        isfinite(truthId) && truthId > 0
    textValue = sprintf('T%d', truthId);
else
    textValue = '未知';
end
end

function apply_mda_verdict_styles(tupleTable, verdictCode, selectedMask)
% 颜色只强调最终选择：绿=正确，红=错误，黄=漏检，灰=未知。
try
    removeStyle(tupleTable);
    styleDefinition = { ...
        1,  [0.83 0.95 0.83]; ...
        -1, [1.00 0.82 0.82]; ...
        -2, [1.00 0.94 0.72]; ...
        0,  [0.91 0.91 0.91]};
    for styleIndex = 1:size(styleDefinition, 1)
        rowIndex = find(selectedMask & ...
            verdictCode == styleDefinition{styleIndex, 1});
        if isempty(rowIndex)
            continue;
        end
        style = uistyle('BackgroundColor', ...
            styleDefinition{styleIndex, 2}, 'FontWeight', 'bold');
        addStyle(tupleTable, style, 'row', rowIndex);
    end
catch
    % 旧版MATLAB不支持表格样式时仍保留文字判定。
end
end

function textValue = tuple_description(measurementIndex, cluster)
selectedIndex = measurementIndex(measurementIndex > 0);
if isempty(selectedIndex)
    textValue = '<漏检元组>';
    return;
end
parts = cell(1, numel(selectedIndex));
for index = 1:numel(selectedIndex)
    activeIndex = selectedIndex(index);
    localPosition = find(cluster.measurementIndex == activeIndex, 1);
    if isempty(localPosition)
        parts{index} = sprintf('M%d', activeIndex);
        continue;
    end
    sensorId = cluster.measurementSensorId(localPosition);
    sensorName = sensor_name(sensorId);
    reportIndex = cluster.measurementSourceSensorReportIndex(localPosition);
    detectionIndex = cluster.measurementSourceDetectionIndex(localPosition);
    localTrackId = cluster.measurementLocalTrackId(localPosition);
    parts{index} = sprintf('%s:R%d/D%d/L%d', sensorName, ...
        reportIndex, detectionIndex, localTrackId);
end
textValue = strjoin(parts, ' + ');
end

function name = sensor_name(sensorId)
names = {'RADAR', 'EOIR', 'ESM', 'IFF', 'TCAS', 'ADS-B'};
if sensorId >= 1 && sensorId <= numel(names)
    name = names{sensorId};
else
    name = sprintf('S%d', sensorId);
end
end

function add_adsb_measurement_tab(tabGroup, results)
tab = uitab(tabGroup, 'Title', 'ADS-B原始量测');
layout = uigridlayout(tab, [1, 2]);
layout.RowHeight = {'1x'};
layout.ColumnWidth = {'1x', '1x'};
layout.Padding = [8 8 8 8];
[~, adsb] = collect_raw_measurements(results);
adsbPositionAxis = uiaxes(layout);
adsbPositionAxis.Layout.Row = 1;
adsbPositionAxis.Layout.Column = 1;
if ~isempty(adsb.time)
    scatter(adsbPositionAxis, adsb.longitude, adsb.latitude, ...
        14, adsb.time, 'filled');
    colorbar(adsbPositionAxis);
    xlabel(adsbPositionAxis, '经度 (deg)');
    ylabel(adsbPositionAxis, '纬度 (deg)');
else
    show_empty_axis(adsbPositionAxis, '无ADS-B原始量测');
end
title(adsbPositionAxis, 'ADS-B原始经纬度（颜色=时间）');
grid(adsbPositionAxis, 'on');

adsbAltitudeAxis = uiaxes(layout);
adsbAltitudeAxis.Layout.Row = 1;
adsbAltitudeAxis.Layout.Column = 2;
if ~isempty(adsb.time)
    scatter(adsbAltitudeAxis, adsb.time, adsb.altitude / 1e3, ...
        12, hypot(adsb.velocityNorth, adsb.velocityEast), 'filled');
    colorbar(adsbAltitudeAxis);
    xlabel(adsbAltitudeAxis, '时间 (s)');
    ylabel(adsbAltitudeAxis, '高度 (km)');
else
    show_empty_axis(adsbAltitudeAxis, '无ADS-B高度量测');
end
title(adsbAltitudeAxis, 'ADS-B原始高度（颜色=水平速度m/s）');
grid(adsbAltitudeAxis, 'on');
end

function radar = normalize_radar_coordinates(radar)
fieldNames = {'time', 'range', 'azimuth', 'elevation', 'rangeRate', ...
    'north', 'east', 'down', 'ecefX', 'ecefY', 'ecefZ'};
for index = 1:numel(fieldNames)
    if ~isfield(radar, fieldNames{index})
        radar.(fieldNames{index}) = zeros(1, 0);
    end
end
measurementNumber = numel(radar.time);
if measurementNumber == 0
    return;
end
if numel(radar.north) ~= measurementNumber || ...
        numel(radar.east) ~= measurementNumber || ...
        numel(radar.down) ~= measurementNumber
    horizontalRange = radar.range .* cos(radar.elevation);
    radar.north = horizontalRange .* cos(radar.azimuth);
    radar.east = horizontalRange .* sin(radar.azimuth);
    radar.down = -radar.range .* sin(radar.elevation);
end
if numel(radar.ecefX) ~= measurementNumber
    radar.ecefX = nan(1, measurementNumber);
end
if numel(radar.ecefY) ~= measurementNumber
    radar.ecefY = nan(1, measurementNumber);
end
if numel(radar.ecefZ) ~= measurementNumber
    radar.ecefZ = nan(1, measurementNumber);
end
end

function [radar, adsb] = collect_raw_measurements(results)
radar = struct('time', zeros(1, 0), 'range', zeros(1, 0), ...
    'azimuth', zeros(1, 0), 'elevation', zeros(1, 0), ...
    'rangeRate', zeros(1, 0), ...
    'north', zeros(1, 0), 'east', zeros(1, 0), ...
    'down', zeros(1, 0), ...
    'ecefX', zeros(1, 0), 'ecefY', zeros(1, 0), ...
    'ecefZ', zeros(1, 0));
adsb = struct('time', zeros(1, 0), 'latitude', zeros(1, 0), ...
    'longitude', zeros(1, 0), 'altitude', zeros(1, 0), ...
    'velocityNorth', zeros(1, 0), 'velocityEast', zeros(1, 0));
if isstruct(results) && isfield(results, 'rawRadar') && ...
        isstruct(results.rawRadar)
    radar = results.rawRadar;
end
if isstruct(results) && isfield(results, 'rawAdsb') && ...
        isstruct(results.rawAdsb)
    adsb = results.rawAdsb;
end
if ~isempty(radar.time) || ~isempty(adsb.time)
    return;
end
if ~isstruct(results) || ~isfield(results, 'sensor_meas_history')
    return;
end
history = results.sensor_meas_history;
for frameIndex = 1:numel(history)
    reports = history{frameIndex};
    if isempty(reports) || ~isstruct(reports)
        continue;
    end
    for reportIndex = 1:numel(reports)
        report = reports(reportIndex);
        if isfield(report, 'updated') && ~report.updated
            continue;
        end
        sensorType = lower(string(field_or(report, 'sensor_type', '')));
        detectionNumber = min(scalar_or(report, 'n_detections', 0), ...
            numel(field_or(report, 'detections', [])));
        for detectionIndex = 1:detectionNumber
            detection = report.detections(detectionIndex);
            value = field_or(detection, 'meas_value', []);
            timeSecond = scalar_or(report, 'time', NaN);
            if sensorType == "radar" && numel(value) >= 4
                radar.time(end + 1) = timeSecond; %#ok<AGROW>
                radar.range(end + 1) = value(1); %#ok<AGROW>
                radar.azimuth(end + 1) = value(2); %#ok<AGROW>
                radar.elevation(end + 1) = value(3); %#ok<AGROW>
                radar.rangeRate(end + 1) = value(4); %#ok<AGROW>
            elseif sensorType == "adsb" && numel(value) >= 6
                adsb.time(end + 1) = timeSecond; %#ok<AGROW>
                adsb.latitude(end + 1) = value(1); %#ok<AGROW>
                adsb.longitude(end + 1) = value(2); %#ok<AGROW>
                adsb.altitude(end + 1) = value(3); %#ok<AGROW>
                adsb.velocityNorth(end + 1) = value(4); %#ok<AGROW>
                adsb.velocityEast(end + 1) = value(5); %#ok<AGROW>
            end
        end
    end
end
end

function textValue = result_summary_text(result, analysis)
runTime = NaN;
if isfield(result, 'simConfig') && isstruct(result.simConfig) && ...
        isfield(result.simConfig, 't_total')
    runTime = result.simConfig.t_total;
end
textValue = sprintf(['平台级分析 | 时长 %.2fs | 输入 %d | 已关联 %d | ' ...
    '正确/错误/真正漏关联/策略过滤 %d/%d/%d/%d | 详细MDA帧 %d'], ...
    runTime, sum(analysis.inputBySensor), sum(analysis.assignedBySensor), ...
    analysis.correctAssociationCount, analysis.wrongAssociationCount, ...
    analysis.missAssociationCount, analysis.policyFilteredCount, ...
    analysis.detailFrameCount);
end

function analysis = ensure_policy_filter_fields(analysis)
sensorNumber = numel(field_or(analysis, 'sensorNames', cell(1, 0)));
inputBySensor = field_or(analysis, ...
    'inputBySensor', zeros(1, sensorNumber));
if ~isfield(analysis, 'policyFilteredBySensor')
    analysis.policyFilteredBySensor = zeros(size(inputBySensor));
end
if ~isfield(analysis, 'eligibleInputBySensor')
    analysis.eligibleInputBySensor = inputBySensor;
end
if ~isfield(analysis, 'policyFilteredCount')
    analysis.policyFilteredCount = 0;
end
if ~isfield(analysis, 'policyFilteredTruthCount')
    analysis.policyFilteredTruthCount = 0;
end
if ~isfield(analysis, 'framePolicyFilteredCount')
    analysis.framePolicyFilteredCount = zeros(size( ...
        field_or(analysis, 'frameTime', zeros(1, 0))));
end
if ~isfield(analysis, 'policyFilterDiagnosticAvailable')
    analysis.policyFilterDiagnosticAvailable = false;
end
end

function textValue = policy_diagnostic_text(analysis)
if analysis.policyFilterDiagnosticAvailable
    textValue = '可用（新口径）';
else
    textValue = '旧结果无该字段，需重新运行';
end
end

function value = safe_percent_value(numerator, denominator)
value = NaN;
if isnumeric(denominator) && isscalar(denominator) && denominator > 0
    value = 100 * numerator / denominator;
end
end

function show_empty_axis(axisHandle, message)
cla(axisHandle);
text(axisHandle, 0.5, 0.5, message, 'Units', 'normalized', ...
    'HorizontalAlignment', 'center', 'Color', [0.35 0.35 0.35]);
axisHandle.XTick = [];
axisHandle.YTick = [];
end

function textValue = percent_text(value)
if isempty(value) || ~isfinite(value)
    textValue = 'N/A';
else
    textValue = sprintf('%.2f%%', value);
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
