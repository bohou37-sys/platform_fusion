function T2TA_Correct_associationate_rate(mat_file_path)
% T2TA_CORRECT_ASSOCIATIONATE_RATE 展示多雷达站T2TA正确率与错误事件段。
%
% 职责：
%   读取阶段G微观日志，调用纯评估函数compute_t2ta_multistation_metrics统一
%   计算总体、分站、分目标、固定1 s时段和系统目标时刻指标，并以分页界面
%   展示。总体和每个雷达站均拥有独立的时间趋势页，站页由日志中的站号动态
%   创建，至少支持四站且不把界面上限硬编码为四站。
%   本函数不重新运行关联算法，也不从source字符串猜测雷达站身份。
%
% 输入：
%   mat_file_path - 可选，t2tf_micro_log.mat路径。省略时读取项目results目录。
%
% 输出：
%   无。创建名为“体系级滑窗关联正确率（多雷达站）”的uifigure。
%
% 统计边界：
%   - 正式地面身份为(station_id, station_track_id)；
%   - 报文身份为(station_id, packet_sequence)；
%   - 确认精度与端到端正确融合率分开显示；
%   - 时间聚合宽度固定为1 s，且界面统一使用报文到达时刻，不再提供时间语义
%     选择控件；
%   - 系统目标清洁率属于跨站全局指标，只在总体指标卡中展示；
%   - 旧单站日志可读取；拒绝类在界面统一显示为“门限拒绝”，不再按真值条件
%     细分“应关联但拒绝”和“正确拒绝”。
project_root = fileparts(mfilename('fullpath'));
addpath(genpath(project_root), '-begin');
if nargin < 1 || isempty(mat_file_path)
    mat_file_path = fullfile(project_root, 'results', 't2tf_micro_log.mat');
end
[logs, meta] = load_metric_log(mat_file_path);

initial_options = struct('time_basis', 'arrival');
metrics = compute_t2ta_multistation_metrics(logs, meta, initial_options);

fig = uifigure('Name', '体系级滑窗关联正确率（多雷达站）', ...
    'Position', [60, 50, 1480, 900], 'Color', 'w');
main = uigridlayout(fig, [2, 1], 'RowHeight', {92, '1x'}, ...
    'Padding', [12 12 12 12], 'RowSpacing', 8);

summary_panel = uipanel(main, 'Title', '总体指标与统计口径', ...
    'FontWeight', 'bold', 'BackgroundColor', [0.97 0.98 1.0]);
summary_panel.Layout.Row = 1;
summary_grid = uigridlayout(summary_panel, [1, 6], ...
    'RowHeight', {'1x'}, 'ColumnWidth', {'1x', '1x', '1x', ...
    '1x', '1x', 145}, 'Padding', [8 5 8 5]);

handles.kpi_events = create_kpi_label(summary_grid, 1, '关联判决总数');
handles.kpi_precision = create_kpi_label(summary_grid, 2, '确认关联精度');
handles.kpi_yield = create_kpi_label(summary_grid, 3, '端到端正确融合率');
handles.kpi_wrong = create_kpi_label(summary_grid, 4, '正机会错联率');
handles.kpi_system = create_kpi_label(summary_grid, 5, '系统目标清洁率');

fixed_bin_label = uilabel(summary_grid, ...
    'Text', sprintf('统计聚合间隔\n1 s（固定）'), ...
    'HorizontalAlignment', 'center', 'VerticalAlignment', 'center', ...
    'FontWeight', 'bold', 'FontColor', [0.20 0.32 0.52]);
fixed_bin_label.Layout.Row = 1;
fixed_bin_label.Layout.Column = 6;

tabs = uitabgroup(main);
tabs.Layout.Row = 2;

tab_overall = uitab(tabs, 'Title', '总体时间趋势');
overall_layout = uigridlayout(tab_overall, [2, 1], ...
    'RowHeight', {'1x', '1x'}, 'Padding', [5 5 5 5]);
handles.ax_counts = uiaxes(overall_layout);
handles.ax_rates = uiaxes(overall_layout);

% 每个站独立建立一页。使用station_time_bins而不是假定GR1~GR4固定存在，
% 因此缺站不会产生空白伪页，未来超过四站也无需修改界面结构。
station_template = struct('station_id', 0, 'summary_label', [], ...
    'ax_counts', [], 'ax_rates', []);
handles.station_trends = repmat(station_template, 1, ...
    numel(metrics.station_time_bins));
for station_index = 1:numel(metrics.station_time_bins)
    station_id = metrics.station_time_bins(station_index).station_id;
    station_tab = uitab(tabs, ...
        'Title', sprintf('GR%d 时间趋势', station_id));
    station_layout = uigridlayout(station_tab, [3, 1], ...
        'RowHeight', {58, '1x', '1x'}, 'Padding', [5 5 5 5]);
    handles.station_trends(station_index).station_id = station_id;
    handles.station_trends(station_index).summary_label = uilabel( ...
        station_layout, 'Text', '', 'FontSize', 10, ...
        'WordWrap', 'on', 'VerticalAlignment', 'center', ...
        'BackgroundColor', [0.96 0.98 1.0]);
    handles.station_trends(station_index).ax_counts = ...
        uiaxes(station_layout);
    handles.station_trends(station_index).ax_rates = ...
        uiaxes(station_layout);
end

tab_target = uitab(tabs, 'Title', '分目标异常排序');
handles.target_table = uitable(uigridlayout(tab_target, [1, 1], ...
    'Padding', [5 5 5 5]), 'RowName', {});

tab_error = uitab(tabs, 'Title', '确认错联事件段');
handles.error_table = uitable(uigridlayout(tab_error, [1, 1], ...
    'Padding', [5 5 5 5]), 'RowName', {});

tab_definition = uitab(tabs, 'Title', '统计口径说明');
definition_layout = uigridlayout(tab_definition, [1, 1], ...
    'Padding', [12 12 12 12]);
handles.definition_text = uitextarea(definition_layout, ...
    'Editable', 'off', 'Value', metric_definition_lines(metrics.warnings), ...
    'FontSize', 12, 'BackgroundColor', [0.985 0.99 1.0]);

render_dashboard(handles, metrics);
end

function label = create_kpi_label(parent, column, title_text)
% CREATE_KPI_LABEL 创建统一样式的两行总体指标卡片。
%
% 输入：
%   parent     - 父uigridlayout；
%   column     - 卡片所在列；
%   title_text - 指标名称。
%
% 输出：
%   label      - uilabel句柄，后续通过Text更新“名称+数值”。
label = uilabel(parent, 'Text', sprintf('%s\n--', title_text), ...
    'HorizontalAlignment', 'center', 'VerticalAlignment', 'center', ...
    'FontSize', 13, 'FontWeight', 'bold', ...
    'BackgroundColor', [0.90 0.94 0.99]);
label.Layout.Row = 1;
label.Layout.Column = column;
end

function render_dashboard(handles, metrics)
% RENDER_DASHBOARD 将统一指标渲染到总体、动态分站和异常明细页面。
%
% 输入：
%   handles - 主函数创建的UI句柄struct；
%   metrics - compute_t2ta_multistation_metrics返回的schema v2结果，包含
%             overall、time_bins、station_time_bins及明细统计。
%
% 输出：
%   无。总体指标卡显示全局统计；各GR页只显示该站时间趋势和累计样本量；
%   系统目标清洁率不下放到单站页，因为其定义依赖跨站同目标同采样时刻分组。
overall = metrics.overall;
system_metric = metrics.system_target_time;
handles.kpi_events.Text = sprintf('关联判决总数\n%d', ...
    overall.total_events);
handles.kpi_precision.Text = sprintf('确认关联精度\n%s', ...
    percent_text(overall.confirmed_precision_pct));
handles.kpi_yield.Text = sprintf('端到端正确融合率\n%s', ...
    percent_text(overall.end_to_end_correct_pct));
handles.kpi_wrong.Text = sprintf('正机会错联率\n%s', ...
    percent_text(overall.positive_confirmed_wrong_pct));
handles.kpi_system.Text = sprintf('系统目标清洁率\n%s', ...
    percent_text(system_metric.clean_rate_pct));

render_time_trend(handles.ax_counts, handles.ax_rates, ...
    metrics.time_bins, '总体');
for station_index = 1:numel(handles.station_trends)
    station_id = handles.station_trends(station_index).station_id;
    result_index = find([metrics.station_time_bins.station_id] == ...
        station_id, 1, 'first');
    if isempty(result_index)
        % 该路径只用于防御日志内容异常或站级统计缺失。空页明确显示无数据，
        % 绝不沿用其他站的结果。
        station_bins = repmat(metrics.time_bins, 1, 0);
        handles.station_trends(station_index).summary_label.Text = ...
            sprintf('GR%d：报文到达时刻口径下没有统计事件。', station_id);
        render_time_trend( ...
            handles.station_trends(station_index).ax_counts, ...
            handles.station_trends(station_index).ax_rates, ...
            station_bins, sprintf('GR%d', station_id));
        continue;
    else
        station_result = metrics.station_time_bins(result_index);
        station_summary = station_result.summary;
        station_bins = station_result.time_bins;
    end
    handles.station_trends(station_index).summary_label.Text = ...
        station_summary_text(station_summary);
    render_time_trend( ...
        handles.station_trends(station_index).ax_counts, ...
        handles.station_trends(station_index).ax_rates, station_bins, ...
        sprintf('GR%d', station_id));
end

render_target_table(handles.target_table, metrics.target_summaries);
render_error_table(handles.error_table, metrics.error_episodes);
end

function render_time_trend(ax_counts, ax_rates, bins, scope_title)
% RENDER_TIME_TREND 绘制某一统计范围的固定1 s事件构成和三项比率趋势。
%
% 输入：
%   ax_counts/ax_rates - 同一分页内的上下两个UIAxes；
%   bins               - 总体或单站的time_bins struct数组；
%   scope_title        - “总体”或“GR编号”，用于形成不含歧义的标题。
%
% 输出：
%   无。上图是互斥事件计数堆叠柱，下图是确认精度、端到端正确融合率和
%   正机会错联率。任何事件类别在本页全程为0时，其柱层与图例会一并隐藏。
%   界面把底层rejected_expected和correct_rejection合并为“门限拒绝”；这只
%   改变业务展示口径，不删除用于诊断“当时是否存在正确平台对应物”的字段。
cla(ax_counts); cla(ax_rates);
if isempty(bins)
    title(ax_counts, sprintf('%s：没有可绘制的T2TA事件', scope_title), ...
        'FontWeight', 'bold');
    title(ax_rates, '没有有效比率分母');
    return;
end

x = [bins.start_time];
summaries = [bins.summary];
pending = [summaries.establishing_correct] + ...
    [summaries.establishing_wrong] + [summaries.confirmed_unknown] + ...
    [summaries.unevaluable];
bar_data = [[summaries.confirmed_correct]', ...
    [summaries.confirmed_wrong]', pending', ...
    [summaries.rejected_expected]' + [summaries.correct_rejection]'];
series_names = {'确认正确', '确认错联', '启动期', '门限拒绝'};
series_colors = [0.15 0.68 0.20; 0.90 0.20 0.20; ...
    0.70 0.70 0.70; 0.95 0.58 0.15];
visible_series = find(any(bar_data ~= 0, 1));
if ~isempty(visible_series)
    bar_handles = bar(ax_counts, x, bar_data(:, visible_series), ...
        'stacked', 'BarWidth', 0.82);
    for visible_index = 1:numel(bar_handles)
        source_index = visible_series(visible_index);
        bar_handles(visible_index).FaceColor = ...
            series_colors(source_index, :);
        bar_handles(visible_index).DisplayName = ...
            series_names{source_index};
    end
    legend(ax_counts, bar_handles, series_names(visible_series), ...
        'Location', 'northwest', 'Orientation', 'horizontal');
else
    text(ax_counts, mean(x), 0, '当前页没有可分类事件', ...
        'HorizontalAlignment', 'center');
end
grid(ax_counts, 'on');
ylabel(ax_counts, '统计事件数（个）', 'FontWeight', 'bold');
title(ax_counts, sprintf('%s：每1 s事件构成', scope_title), ...
    'FontWeight', 'bold');

precision_line = plot(ax_rates, x, ...
    [summaries.confirmed_precision_pct], '-o', 'LineWidth', 1.8, ...
    'Color', [0.05 0.45 0.10], 'DisplayName', '确认关联精度');
hold(ax_rates, 'on');
yield_line = plot(ax_rates, x, [summaries.end_to_end_correct_pct], ...
    '-s', 'LineWidth', 1.8, 'Color', [0.10 0.35 0.80], ...
    'DisplayName', '端到端正确融合率');
wrong_line = plot(ax_rates, x, ...
    [summaries.positive_confirmed_wrong_pct], '-x', ...
    'LineWidth', 1.8, 'Color', [0.85 0.10 0.10], ...
    'DisplayName', '正机会错联率');
hold(ax_rates, 'off');
grid(ax_rates, 'on');
ylim(ax_rates, [0 100]);
ylabel(ax_rates, '比率（%）', 'FontWeight', 'bold');
xlabel(ax_rates, '数据链报文到达时刻（s）', 'FontWeight', 'bold');
title(ax_rates, sprintf('%s：1 s统计窗口比率', scope_title), ...
    'FontWeight', 'bold');
legend(ax_rates, [precision_line, yield_line, wrong_line], ...
    'Location', 'best');
end

function text_value = station_summary_text(summary)
% STATION_SUMMARY_TEXT 生成单站页顶部的累计样本量与指标摘要。
%
% 输入：
%   summary - station_time_bins中某站的全时段summary。
%
% 输出：
%   text_value - 可直接写入uilabel.Text的字符向量。它同时给出原始计数和
%                百分比，避免样本量很小的站仅凭曲线看起来“更稳定”。
pending = summary.establishing_correct + summary.establishing_wrong + ...
    summary.confirmed_unknown + summary.unevaluable;
rejected = summary.rejected_expected + summary.correct_rejection;
text_value = sprintf([ ...
    'GR%d累计：统计事件%d，正关联机会%d，确认正确%d，确认错联%d，' ...
    '启动期%d，门限拒绝%d。  ' ...
    '确认精度%s；端到端正确融合率%s；正机会错联率%s。'], ...
    summary.identity, summary.total_events, summary.positive_opportunities, ...
    summary.confirmed_correct, summary.confirmed_wrong, pending, ...
    rejected, ...
    percent_text(summary.confirmed_precision_pct), ...
    percent_text(summary.end_to_end_correct_pct), ...
    percent_text(summary.positive_confirmed_wrong_pct));
end

function lines = metric_definition_lines(warnings)
% METRIC_DEFINITION_LINES 返回界面“统计口径说明”页的完整中文定义。
%
% 输入：
%   warnings - 纯统计核心返回的兼容性或旧日志降级提示。正常新日志为空；旧日志
%              提示只追加到说明页末尾，不再占用顶部橘黄色横幅。
%
% 输出：
%   lines - 字符元胞列，每个元素为说明页的一行。定义与
%           compute_t2ta_multistation_metrics中的实际分子、分母严格对应，
%           不使用“准确率”等容易混淆的泛称。
lines = { ...
    '一、最小统计单元'; ...
    '1. 一个“统计事件”是：某雷达站的一条本站航迹，在一份已到达的数据链报文中，接受一次体系级关联判定。'; ...
    '2. 它不是一份完整报文，也不是主程序50 Hz循环的一帧。未收到报文的时刻不会被补造成拒绝事件。'; ...
    '3. 关联判决总数等于规范化日志中的全部判决事件数，包含启动期、拒绝、未知和暂不可评价事件，但不等于成功关联数。'; ...
    '4. 对单站1 s窗口，分母是该窗口内实际写入日志的本站航迹判决事件数。1 Hz、每条输入航迹恰好产生一条可评价日志时，它通常等于该份报文中的可评价航迹数；缺少真值的成员、异常漏记或同秒多包会使两者不再严格相等。'; ...
    ' '; ...
    '二、符号'; ...
    'C  = 最终处于确认状态，且生效平台目标真值与地面目标真值一致的事件数。'; ...
    'W  = 最终处于确认状态，但生效平台目标真值与地面目标真值不一致的全部事件数。'; ...
    'P  = 正关联机会数：该时刻平台航迹库中存在与地面目标真值相同的目标，因此理论上应当能够关联。'; ...
    'C+ = 正关联机会中的确认正确事件数。'; ...
    'W+ = 正关联机会中的确认错联事件数。'; ...
    ' '; ...
    '三、顶部指标公式'; ...
    '1. 确认关联精度 = C / (C + W) × 100%。它回答：已经确认输出的关联里，有多少是正确的。'; ...
    '2. 端到端正确融合率 = C+ / P × 100%。它回答：所有本来应该关联的机会里，有多少最终被正确确认融合。'; ...
    '3. 正机会错联率 = W+ / P × 100%。它回答：所有本来应该关联的机会里，有多少最终确认到了错误平台目标。'; ...
    '4. 正机会错联率不是“1－确认关联精度”；两者的分母不同。旧界面的“确认错联率”实际就是本项，现已更名。'; ...
    '5. 系统目标清洁率 = 清洁的(真实目标ID, 采样时刻)组数 / 可分组总数 × 100%。'; ...
    '   清洁：至少一站确认正确且没有任何站确认错联；污染：任一站确认错联；未融合：既无确认正确也无确认错联。'; ...
    '   同一组的正确事件若指向多个平台批号，另记为“碎片化”；清洁率是跨站全局量，因此不在单站页重复计算。'; ...
    ' '; ...
    '四、门限拒绝'; ...
    '1. 界面不再按“当时是否存在同真值平台航迹”把拒绝事件拆成两个真值类别，全部统一显示为“门限拒绝”。'; ...
    '2. 该类表示报文中的本站航迹本次没有获得平台航迹分配；底层仍保留当时是否存在同真值平台目标的诊断字段。'; ...
    '3. 当前在线日志的rejected还可能包含一对一竞争后未分配，因此“门限拒绝”是沿用业务简称，不保证每一项都只由距离门限触发。'; ...
    '4. 未收到报文不会产生拒绝事件，也不会被补造成失败样本。'; ...
    ' '; ...
    '五、时间口径'; ...
    '1. 所有趋势固定以1 s聚合，不再提供1/5/10 s可变窗口。这里的1 s只是离线展示分箱，不是M/N关联滑窗。'; ...
    '2. 界面统一使用报文到达时刻，表示体系实际收到数据链报文并执行关联判决的时刻；不再提供采样时刻切换。'};
if ~isempty(warnings)
    lines = [lines; {' '; '六、旧日志兼容提示'}; warnings(:)];
end
end

function render_target_table(table_handle, summaries)
% RENDER_TARGET_TABLE 填充按确认错联与拒绝严重度排序的目标统计表。
%
% 输入为UITable和目标摘要；输出为空。界面按确认错联数、合并后的门限拒绝数
% 降序排列，每行保留正机会、四类业务状态及三种百分比，目标ID只用于定位。
if ~isempty(summaries)
    rejection_counts = [summaries.rejected_expected]' + ...
        [summaries.correct_rejection]';
    [~, order] = sortrows([-[summaries.confirmed_wrong]', ...
        -rejection_counts, [summaries.identity]'], [1, 2, 3]);
    summaries = summaries(order);
end
data = cell(numel(summaries), 8);
for index = 1:numel(summaries)
    item = summaries(index);
    data(index, :) = {sprintf('T%d', item.identity), ...
        item.positive_opportunities, item.confirmed_correct, ...
        item.confirmed_wrong, ...
        item.rejected_expected + item.correct_rejection, ...
        item.confirmed_precision_pct, item.end_to_end_correct_pct, ...
        item.confirmed_wrong_pct};
end
table_handle.ColumnName = {'物理目标', '正关联机会', '确认正确', ...
    '确认错联', '门限拒绝', '确认精度(%)', ...
    '端到端率(%)', '正机会错联率(%)'};
table_handle.Data = data;
end

function render_error_table(table_handle, episodes)
% RENDER_ERROR_TABLE 填充连续确认错联事件段，便于从帧统计下钻到故障过程。
%
% 输入为UITable和错误事件段数组；输出为空。每行按复合地面身份列出真实目标、
% 错联平台、平台真值、起止时间、持续时长和帧数；不把不同站同号合并。
data = cell(numel(episodes), 9);
for index = 1:numel(episodes)
    item = episodes(index);
    data(index, :) = {sprintf('GR%d', item.station_id), ...
        item.station_track_id, item.true_id, item.platform_id, ...
        item.platform_true_id, item.start_time, item.end_time, ...
        item.duration_s, item.frame_count};
end
table_handle.ColumnName = {'雷达站', '本站批号', '地面目标真值', ...
    '错联平台批号', '平台目标真值', '开始(s)', '结束(s)', ...
    '持续(s)', '错误帧数'};
table_handle.Data = data;
end

function text = percent_text(value)
% PERCENT_TEXT 将百分比格式化为界面文本；无有效分母时显示“N/A”。
%
% 输入为百分比数值；输出字符向量。有限值保留一位小数并附加%，NaN/Inf
% 表示没有合法统计分母，显示N/A而不是误导性的0%。
if isfinite(value)
    text = sprintf('%.1f%%', value);
else
    text = 'N/A';
end
end

function [logs, meta] = load_metric_log(mat_file_path)
% LOAD_METRIC_LOG 安全读取微观日志及可选schema元数据。
%
% 输入：
%   mat_file_path - MAT文件路径，允许字符向量或标量字符串。
%
% 输出：
%   logs          - t2tf_micro_logs struct数组；
%   meta          - t2tf_micro_log_meta标量struct，文件缺失时为空struct。
if isstring(mat_file_path) && isscalar(mat_file_path)
    mat_file_path = char(mat_file_path);
end
if ~ischar(mat_file_path) || isempty(mat_file_path) || ...
        ~exist(mat_file_path, 'file')
    error('T2TA:MissingMetricLog', '未找到微观日志文件: %s。', ...
        string(mat_file_path));
end
variables = whos('-file', mat_file_path);
names = {variables.name};
requested = {'t2tf_micro_logs'};
if ismember('t2tf_micro_log_meta', names)
    requested{end + 1} = 't2tf_micro_log_meta';
end
data = load(mat_file_path, requested{:});
if ~isfield(data, 't2tf_micro_logs') || ~isstruct(data.t2tf_micro_logs)
    error('T2TA:InvalidMetricLog', ...
        'MAT文件缺少struct变量t2tf_micro_logs。');
end
logs = data.t2tf_micro_logs;
meta = struct();
if isfield(data, 't2tf_micro_log_meta') && ...
        isstruct(data.t2tf_micro_log_meta) && ...
        isscalar(data.t2tf_micro_log_meta)
    meta = data.t2tf_micro_log_meta;
end
end
