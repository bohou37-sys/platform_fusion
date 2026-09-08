function T2TA_single_frame_association_rate(micro_log_path, packet_log_path)
% T2TA_SINGLE_FRAME_ASSOCIATION_RATE 展示多雷达站T2TA单帧即时判决统计。
%
% 职责：
%   同时读取逐航迹微观日志和逐包统计日志，调用
%   compute_t2ta_single_frame_metrics生成不含M/N滑窗语义的即时关联结果，并
%   以“全站总体+每个雷达站独立分页”的方式展示每个报文到达时刻的目标总数、
%   关联正确、关联错误和门限拒绝计数及比例。
%
% 输入：
%   micro_log_path  - 可选，t2tf_micro_log.mat文件或包含该文件的results目录。
%                     省略时读取本项目results目录。
%   packet_log_path - 可选，t2tf_metrics_log.mat文件。省略时从micro_log_path
%                     同目录推导；推导文件缺失时允许退化为微观事件总数。
%
% 输出：
%   无。创建名为“体系级单帧关联统计（多雷达站）”的uifigure。
%
% 统计边界：
%   - 即时分类只读取micro_logs.status：correct、false_alarm、rejected；
%   - 不读取decision_outcome、window_hits或任何confirmed字段；
%   - 目标总数优先读取逐包track_count，三类和不足时显示未覆盖数，不补成拒绝；
%   - 横轴使用报文到达时刻，按真实到达时刻聚合，不做1 s滑动平均。
project_root = fileparts(mfilename('fullpath'));
addpath(genpath(project_root), '-begin');
if nargin < 1, micro_log_path = []; end
if nargin < 2, packet_log_path = []; end
[micro_log_path, packet_log_path] = resolve_log_paths( ...
    project_root, micro_log_path, packet_log_path, nargin);
[micro_logs, micro_meta] = load_micro_log(micro_log_path); %#ok<ASGLU>
packet_logs = load_packet_log(packet_log_path);
metrics = compute_t2ta_single_frame_metrics(micro_logs, packet_logs);

fig = uifigure('Name', '体系级单帧关联统计（多雷达站）', ...
    'Position', [70, 55, 1480, 900], 'Color', 'w');
main = uigridlayout(fig, [2, 1], 'RowHeight', {92, '1x'}, ...
    'Padding', [12 12 12 12], 'RowSpacing', 8);

summary_panel = uipanel(main, 'Title', '单帧总体指标', ...
    'FontWeight', 'bold', 'BackgroundColor', [0.97 0.98 1.0]);
summary_panel.Layout.Row = 1;
summary_grid = uigridlayout(summary_panel, [1, 4], ...
    'RowHeight', {'1x'}, 'ColumnWidth', repmat({'1x'}, 1, 4), ...
    'Padding', [8 5 8 5]);
handles.kpi_targets = create_kpi_label( ...
    summary_grid, 1, '数据链报文中的目标累积总数');
handles.kpi_correct = create_kpi_label(summary_grid, 2, '单帧关联正确');
handles.kpi_wrong = create_kpi_label(summary_grid, 3, '单帧关联错误');
handles.kpi_rejected = create_kpi_label(summary_grid, 4, '门限拒绝');

tabs = uitabgroup(main);
tabs.Layout.Row = 2;

overall_tab = uitab(tabs, 'Title', '全站单帧趋势');
overall_layout = uigridlayout(overall_tab, [2, 1], ...
    'RowHeight', {'1x', '1x'}, 'Padding', [5 5 5 5]);
handles.overall_counts = uiaxes(overall_layout);
handles.overall_rates = uiaxes(overall_layout);

station_template = struct('station_id', 0, 'summary_label', [], ...
    'counts_axis', [], 'rates_axis', []);
handles.station_pages = repmat(station_template, 1, ...
    numel(metrics.station_time_summaries));
for station_index = 1:numel(metrics.station_time_summaries)
    station_id = metrics.station_time_summaries(station_index).station_id;
    station_tab = uitab(tabs, ...
        'Title', sprintf('GR%d 单帧趋势', station_id));
    station_layout = uigridlayout(station_tab, [3, 1], ...
        'RowHeight', {58, '1x', '1x'}, 'Padding', [5 5 5 5]);
    handles.station_pages(station_index).station_id = station_id;
    handles.station_pages(station_index).summary_label = uilabel( ...
        station_layout, 'Text', '', 'FontSize', 10, 'WordWrap', 'on', ...
        'VerticalAlignment', 'center', ...
        'BackgroundColor', [0.96 0.98 1.0]);
    handles.station_pages(station_index).counts_axis = ...
        uiaxes(station_layout);
    handles.station_pages(station_index).rates_axis = ...
        uiaxes(station_layout);
end

definition_tab = uitab(tabs, 'Title', '统计口径说明');
definition_layout = uigridlayout(definition_tab, [1, 1], ...
    'Padding', [12 12 12 12]);
handles.definition_text = uitextarea(definition_layout, ...
    'Editable', 'off', 'FontSize', 12, ...
    'BackgroundColor', [0.985 0.99 1.0], ...
    'Value', definition_lines(metrics.warnings));

render_dashboard(handles, metrics);
end

function [micro_path, packet_path] = resolve_log_paths( ...
        project_root, micro_input, packet_input, input_count)
% RESOLVE_LOG_PATHS 解析单帧展示需要的两份MAT日志路径。
%
% 输入：
%   project_root - 当前脚本所在项目根目录；
%   micro_input  - 用户传入的微观日志文件或results目录；
%   packet_input - 用户传入的逐包日志文件；
%   input_count  - 主函数nargin，用于区分省略参数与显式空值。
%
% 输出：
%   micro_path   - t2tf_micro_log.mat绝对或调用方给定路径；
%   packet_path  - t2tf_metrics_log.mat路径。文件可以不存在，计算核心会回退并
%                  给出warning；微观日志是分类必需输入，缺失时后续明确报错。
if input_count < 1 || isempty(micro_input)
    micro_path = fullfile(project_root, 'results', 't2tf_micro_log.mat');
else
    micro_path = normalize_path_input(micro_input, '微观日志路径');
    if isfolder(micro_path)
        micro_path = fullfile(micro_path, 't2tf_micro_log.mat');
    end
end
if input_count < 2 || isempty(packet_input)
    packet_path = fullfile(fileparts(micro_path), 't2tf_metrics_log.mat');
else
    packet_path = normalize_path_input(packet_input, '逐包日志路径');
end
end

function value = normalize_path_input(candidate, field_description)
% NORMALIZE_PATH_INPUT 将路径输入规范化为字符向量。
%
% 输入：
%   candidate         - 字符向量或标量字符串；
%   field_description - 用于错误消息的中文字段描述。
%
% 输出：
%   value             - 非空字符向量。非法类型抛出T2TA:InvalidLogPath，避免
%                       string数组被静默拼成不可预测文件名。
if isstring(candidate) && isscalar(candidate)
    candidate = char(candidate);
end
if ~ischar(candidate) || isempty(candidate)
    error('T2TA:InvalidLogPath', '%s必须是非空字符向量或标量字符串。', ...
        field_description);
end
value = candidate;
end

function [logs, meta] = load_micro_log(file_path)
% LOAD_MICRO_LOG 读取单帧分类所需的微观事件日志。
%
% 输入：
%   file_path - t2tf_micro_log.mat路径。
%
% 输出：
%   logs      - t2tf_micro_logs struct数组；
%   meta      - 可选t2tf_micro_log_meta标量struct，缺失时为空struct。
%
% 异常：
%   文件缺失、变量缺失或变量类型错误时抛出稳定T2TA错误；不扫描同目录其他MAT
%   文件猜测替代数据。
if ~exist(file_path, 'file')
    error('T2TA:MissingSingleFrameMicroLog', ...
        '未找到单帧微观日志: %s。', file_path);
end
variables = whos('-file', file_path);
names = {variables.name};
requested = {'t2tf_micro_logs'};
if ismember('t2tf_micro_log_meta', names)
    requested{end + 1} = 't2tf_micro_log_meta';
end
data = load(file_path, requested{:});
if ~isfield(data, 't2tf_micro_logs') || ~isstruct(data.t2tf_micro_logs)
    error('T2TA:InvalidSingleFrameMicroLog', ...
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

function logs = load_packet_log(file_path)
% LOAD_PACKET_LOG 读取报文目标总数的逐包统计日志。
%
% 输入：
%   file_path - t2tf_metrics_log.mat路径。
%
% 输出：
%   logs      - t2tf_eval_metrics struct数组。文件不存在时返回空struct数组，
%               允许计算核心按微观事件数降级；文件存在但变量类型错误时抛错。
if ~exist(file_path, 'file')
    logs = struct([]);
    return;
end
data = load(file_path, 't2tf_eval_metrics');
if ~isfield(data, 't2tf_eval_metrics') || ...
        ~isstruct(data.t2tf_eval_metrics)
    error('T2TA:InvalidSingleFramePacketLog', ...
        'MAT文件缺少struct变量t2tf_eval_metrics。');
end
logs = data.t2tf_eval_metrics;
end

function label = create_kpi_label(parent, column, title_text)
% CREATE_KPI_LABEL 创建单帧窗口的统一两行指标卡片。
%
% 输入：
%   parent     - 父uigridlayout；
%   column     - 所在列序号；
%   title_text - 指标标题。
%
% 输出：
%   label      - uilabel句柄，初值为标题与“--”，渲染阶段更新实际值。
label = uilabel(parent, 'Text', sprintf('%s\n--', title_text), ...
    'HorizontalAlignment', 'center', 'VerticalAlignment', 'center', ...
    'FontSize', 13, 'FontWeight', 'bold', ...
    'BackgroundColor', [0.90 0.94 0.99]);
label.Layout.Row = 1;
label.Layout.Column = column;
end

function render_dashboard(handles, metrics)
% RENDER_DASHBOARD 将单帧指标写入总体卡片、总体趋势和动态分站页。
%
% 输入：
%   handles - 主函数创建的UI句柄struct；
%   metrics - compute_t2ta_single_frame_metrics返回的schema v1结果。
%
% 输出：
%   无。总体页按同一到达时刻合并全部站；分站页只使用对应station_id的数据，
%   不假定固定四站，也不将某站空数据替换为其他站结果。
overall = metrics.overall;
handles.kpi_targets.Text = sprintf('数据链报文中的目标累积总数\n%d', ...
    overall.target_count);
handles.kpi_correct.Text = sprintf('单帧关联正确\n%d（%s）', ...
    overall.correct_count, percent_text(overall.correct_pct));
handles.kpi_wrong.Text = sprintf('单帧关联错误\n%d（%s）', ...
    overall.wrong_count, percent_text(overall.wrong_pct));
handles.kpi_rejected.Text = sprintf('门限拒绝\n%d（%s）', ...
    overall.rejected_count, percent_text(overall.rejected_pct));
render_single_frame_trend(handles.overall_counts, handles.overall_rates, ...
    metrics.time_summaries, '全部雷达站');
for station_index = 1:numel(handles.station_pages)
    result = metrics.station_time_summaries(station_index);
    handles.station_pages(station_index).summary_label.Text = ...
        station_summary_text(result.station_id, result.overall);
    render_single_frame_trend( ...
        handles.station_pages(station_index).counts_axis, ...
        handles.station_pages(station_index).rates_axis, ...
        result.time_summaries, sprintf('GR%d', result.station_id));
end
end

function render_single_frame_trend(counts_axis, rates_axis, points, scope_title)
% RENDER_SINGLE_FRAME_TREND 绘制单帧计数柱和三项即时比例折线。
%
% 输入：
%   counts_axis/rates_axis - 同一分页的上下两个UIAxes；
%   points                 - 按到达时刻升序的单帧摘要数组；
%   scope_title            - “全部雷达站”或GR编号。
%
% 输出：
%   无。上图用正确/错误/拒绝堆叠柱表示已分类事件，并用黑色折线表示逐包日志
%   给出的真实目标总数；下图三条比例均以目标总数为分母。黑线高于柱顶时表示
%   有未覆盖目标，柱顶高于黑线时表示微观日志存在额外/重复事件。
cla(counts_axis); cla(rates_axis);
if isempty(points)
    title(counts_axis, sprintf('%s：没有可绘制的单帧事件', scope_title), ...
        'FontWeight', 'bold');
    title(rates_axis, '没有有效比例分母');
    return;
end

x = [points.arrival_time];
bar_data = [[points.correct_count]', [points.wrong_count]', ...
    [points.rejected_count]'];
bars = bar(counts_axis, x, bar_data, 'stacked', 'BarWidth', 0.82);
colors = [0.15 0.68 0.20; 0.90 0.20 0.20; 0.95 0.58 0.15];
names = {'单帧关联正确', '单帧关联错误', '门限拒绝'};
for index = 1:numel(bars)
    bars(index).FaceColor = colors(index, :);
    bars(index).DisplayName = names{index};
end
hold(counts_axis, 'on');
total_line = plot(counts_axis, x, [points.target_count], '-ko', ...
    'LineWidth', 1.4, 'MarkerSize', 3.5, ...
    'MarkerFaceColor', 'w', 'DisplayName', '报文目标总数');
hold(counts_axis, 'off');
grid(counts_axis, 'on');
ylabel(counts_axis, '目标/判决数（个）', 'FontWeight', 'bold');
title(counts_axis, sprintf('%s：各报文到达时刻的单帧判决构成', ...
    scope_title), 'FontWeight', 'bold');
legend(counts_axis, [bars(:); total_line], [names, {'报文目标总数'}], ...
    'Location', 'northwest', 'Orientation', 'horizontal');

correct_line = plot(rates_axis, x, [points.correct_pct], '-o', ...
    'LineWidth', 1.8, 'Color', colors(1, :), ...
    'DisplayName', '单帧正确率');
hold(rates_axis, 'on');
wrong_line = plot(rates_axis, x, [points.wrong_pct], '-x', ...
    'LineWidth', 1.8, 'Color', colors(2, :), ...
    'DisplayName', '单帧错联率');
rejected_line = plot(rates_axis, x, [points.rejected_pct], '-s', ...
    'LineWidth', 1.8, 'Color', colors(3, :), ...
    'DisplayName', '单帧拒绝率');
hold(rates_axis, 'off');
grid(rates_axis, 'on');
ylim(rates_axis, [0 100]);
ylabel(rates_axis, '占报文目标总数比例（%）', 'FontWeight', 'bold');
xlabel(rates_axis, '数据链报文到达时刻（s）', 'FontWeight', 'bold');
title(rates_axis, sprintf('%s：单帧即时判决比例', scope_title), ...
    'FontWeight', 'bold');
legend(rates_axis, [correct_line, wrong_line, rejected_line], ...
    'Location', 'best');
end

function value = station_summary_text(station_id, summary)
% STATION_SUMMARY_TEXT 生成单站页顶部的累计计数与守恒摘要。
%
% 输入：
%   station_id - 正整数雷达站编号；
%   summary    - 该站overall单帧摘要。
%
% 输出：
%   value      - 可直接写入uilabel.Text的字符向量，包含报文数、目标数、三类
%                判决计数/比例、未覆盖数和额外事件数。
value = sprintf([ ...
    'GR%d累计：报文%d份，目标%d；正确%d（%s），错误%d（%s），' ...
    '门限拒绝%d（%s）；未覆盖%d，额外事件%d。'], ...
    station_id, summary.packet_count, summary.target_count, ...
    summary.correct_count, percent_text(summary.correct_pct), ...
    summary.wrong_count, percent_text(summary.wrong_pct), ...
    summary.rejected_count, percent_text(summary.rejected_pct), ...
    summary.unclassified_count, summary.extra_event_count);
end

function lines = definition_lines(warnings)
% DEFINITION_LINES 生成单帧统计口径说明和日志守恒提示。
%
% 输入：
%   warnings - 计算核心返回的字符元胞列。
%
% 输出：
%   lines    - uitextarea逐行文本，明确与滑窗脚本的差异、分子分母、时间聚合、
%              门限拒绝业务简称以及日志覆盖边界。
lines = { ...
    '一、单帧判决口径'; ...
    '1. 本窗口直接读取每条微观事件的status，不读取M/N窗口、确认标志或decision_outcome。'; ...
    '2. status=correct计为单帧关联正确；status=false_alarm计为单帧关联错误；status=rejected计为门限拒绝。'; ...
    '3. 因此一条尚处于M/N启动期、但本帧即时分配正确的航迹，在本窗口仍计为单帧关联正确。'; ...
    ' '; ...
    '二、报文目标总数与守恒'; ...
    '1. 报文目标总数优先读取t2tf_metrics_log中的track_count，而不是由三类判决数倒推。'; ...
    '2. 正常情况下：目标总数 = 单帧正确 + 单帧错误 + 门限拒绝。'; ...
    '3. 三类和小于目标总数时，差额记为未覆盖，通常表示缺少真值或微观事件漏记；绝不自动补成拒绝。'; ...
    '4. 三类和大于目标总数时，差额记为额外事件，通常表示重复日志或报文身份对齐异常。'; ...
    ' '; ...
    '三、时间与多站口径'; ...
    '1. 横轴固定为报文到达时刻；同一到达时刻的全部雷达站报文在总体页求和。'; ...
    '2. 每个GR分页只统计该站报文；不同站同号批次不会合并。'; ...
    '3. 本窗口不做1 s滑动平均。若不同站报文到达时刻不同，它们会显示为不同统计点。'; ...
    '4. “门限拒绝”沿用业务简称，在线rejected还可能包含一对一竞争后未分配。'};
if ~isempty(warnings)
    lines = [lines; {' '; '四、当前日志提示'}; warnings(:)];
end
end

function text = percent_text(value)
% PERCENT_TEXT 将百分比格式化为一位小数界面文本。
%
% 输入为百分比数值；输出带%字符的字符向量。NaN/Inf表示没有有效目标分母，
% 显示N/A而不是误导性的0%。
if isfinite(value)
    text = sprintf('%.1f%%', value);
else
    text = 'N/A';
end
end
