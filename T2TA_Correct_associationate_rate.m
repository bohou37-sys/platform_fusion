function T2TA_Correct_associationate_rate(mat_file_path)
% T2TA_CORRECT_ASSOCIATIONATE_RATE 展示多雷达站T2TA正确率与错误事件段。
%
% 职责：
%   读取阶段G微观日志，调用纯评估函数compute_t2ta_multistation_metrics统一
%   计算总体、分站、分目标和固定1 s时段的关联指标，并以分页界面
%   展示。总体和每个雷达站均拥有独立的时间趋势页，站页由日志中的站号动态
%   创建，至少支持四站且不把界面上限硬编码为四站。
%   顶部保留事件总数及三项比例；比例卡以中文分子、分母和水平分数线解释
%   计算公式，详细定义集中在统计口径页。公式仅用于展示，不重新计算指标。
%   顶部指标随总体/分站分页同步切换，中文分式后显示对应整数计数；其他页面
%   使用总体口径。趋势页仅保留两幅图，删除重复的页首摘要及其布局行。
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
%   - 顶部及折线图显示应关联目标正确关联率、错联率和漏关联率，分母一致；
%   - 时间聚合宽度固定为1 s，且界面统一使用报文到达时刻，不再提供时间语义
%     选择控件；
%   - 应关联的目标总数按各站、各报文中的目标条目累计，不按真实目标去重；
%   - 五类业务结果为确认正确、确认错联、未确定、正确拒绝、漏关联；未确定
%     只合并两个待确认子类。真值未知等信息不足单列，不补入未确定或拒绝；
%   - 旧日志缺少平台存在标志时提示条件指标覆盖受限；事件总数不证明报文全覆盖。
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
main = uigridlayout(fig, [2, 1], 'RowHeight', {134, '1x'}, ...
    'Padding', [12 12 12 12], 'RowSpacing', 8);

summary_panel = uipanel(main, 'Title', '总体关联指标', ...
    'FontWeight', 'bold', 'BackgroundColor', [0.97 0.98 1.0], ...
    'Tag', 'T2TAWindowKpiPanel');
summary_panel.Layout.Row = 1;
handles.summary_panel = summary_panel;
summary_grid = uigridlayout(summary_panel, [1, 4], ...
    'RowHeight', {'1x'}, 'ColumnWidth', {'1x', '1x', '1x', '1x'}, ...
    'Padding', [8 5 8 5]);

handles.kpi_events = create_kpi_card(summary_grid, 1, '关联判决总数', ...
    '', '');
handles.kpi_events.value.Tooltip = sprintf(['已记录的判决事件总数，包含确认正确、确认错联、' ...
    '未确定、正确拒绝、漏关联及不可评价。\n' ...
    '它不是去重后的真实目标数、报文数或成功关联数；日志未记录的事件不补计。']);
handles.kpi_correct = create_kpi_card(summary_grid, 2, '应关联目标正确关联率', ...
    '应关联目标中确认正确的数量', '应关联的目标总数');
handles.kpi_wrong = create_kpi_card(summary_grid, 3, '应关联目标错联率', ...
    '应关联目标中确认错联的数量', '应关联的目标总数');
handles.kpi_missed = create_kpi_card(summary_grid, 4, '应关联目标漏关联率', ...
    '应关联目标中漏关联的数量', '应关联的目标总数');
handles.kpi_correct.value.Tooltip = ['应关联的目标：报文采样时刻的平台航迹库中' ...
    '已知存在同真值目标的报文目标条目。按各站、各报文分别累计，同一真实目标可多次计数。' ...
    '平台存在性未知的条目不计入应关联的目标总数；分母为0时显示N/A。'];
handles.kpi_wrong.value.Tooltip = handles.kpi_correct.value.Tooltip;
handles.kpi_missed.value.Tooltip = [handles.kpi_correct.value.Tooltip, ...
    '漏关联仅指五类判决中的漏关联，未确定不计入该分子。'];

tabs = uitabgroup(main, 'Tag', 'T2TAWindowTabs');
tabs.Layout.Row = 2;

tab_overall = uitab(tabs, 'Title', '总体时间趋势', ...
    'UserData', struct('scope_name', '总体', 'summary', metrics.overall));
overall_layout = uigridlayout(tab_overall, [2, 1], ...
    'RowHeight', {'1x', '1x'}, 'Padding', [5 5 5 5], ...
    'Tag', 'T2TAWindowTrendLayout');
handles.ax_counts = uiaxes(overall_layout);
handles.ax_rates = uiaxes(overall_layout);

% 每个站独立建立一页。使用station_time_bins而不是假定GR1~GR4固定存在，
% 因此缺站不会产生空白伪页，未来超过四站也无需修改界面结构。
station_template = struct('station_id', 0, 'ax_counts', [], 'ax_rates', []);
handles.station_trends = repmat(station_template, 1, ...
    numel(metrics.station_time_bins));
for station_index = 1:numel(metrics.station_time_bins)
    station_id = metrics.station_time_bins(station_index).station_id;
    station_tab = uitab(tabs, ...
        'Title', sprintf('GR%d 时间趋势', station_id), ...
        'UserData', struct('scope_name', sprintf('GR%d', station_id), ...
        'summary', metrics.station_time_bins(station_index).summary));
    station_layout = uigridlayout(station_tab, [2, 1], ...
        'RowHeight', {'1x', '1x'}, 'Padding', [5 5 5 5], ...
        'Tag', 'T2TAWindowTrendLayout');
    handles.station_trends(station_index).station_id = station_id;
    handles.station_trends(station_index).ax_counts = ...
        uiaxes(station_layout);
    handles.station_trends(station_index).ax_rates = ...
        uiaxes(station_layout);
end

tab_target = uitab(tabs, 'Title', '分目标异常排序');
handles.target_table = uitable(uigridlayout(tab_target, [1, 1], ...
    'Padding', [5 5 5 5]), 'RowName', {}, 'Tag', 'T2TAWindowTargetTable');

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
overall_summary = metrics.overall;
render_selected_kpis(tabs, handles, overall_summary);
% 监听SelectedTab属性同时覆盖鼠标切页和程序切页，避免只用用户回调时漏更新。
% 监听器由页组持有，随窗口销毁；闭包只保存总体摘要与UI句柄，不保存完整日志。
tabs.UserData = struct('selection_listener', addlistener( ...
    tabs, 'SelectedTab', 'PostSet', ...
    @(~, ~) render_selected_kpis(tabs, handles, overall_summary)));
end

function kpi = create_kpi_card(parent, column, title_text, ...
        numerator_text, denominator_text)
% CREATE_KPI_CARD 创建只展示名称、数值和可选中文分式的总体指标卡片。
%
% 职责：
%   在同一背景内排列名称、数值和文字分式，详细定义留在统计口径页。使用原生标签和
%   1 px水平线组成上下分式，避免LaTeX对中文字体的限制，并与图窗导出兼容。
%
% 输入：
%   parent           - 顶部父uigridlayout；
%   column           - 卡片所在列，正整数，无单位；
%   title_text       - 指标名称；
%   numerator_text   - 中文分子描述；总数卡传空字符向量；
%   denominator_text - 中文分母描述；与分子同时为空时只显示名称和数值。
%                      所有参数由调用方提供，无默认值。
%
% 输出：
%   kpi - 标量struct，包含名称/数值、分子、分母标签句柄及固定描述文本。
%         总数卡的分子/分母句柄为空，供update_kpi_card跳过分式更新。
%
% 约束与异常：
%   比例单位为%，分式右侧固定显示×100%；本函数不接收或运算统计值。
%   初始数值为--，零分母由render_selected_kpis沿用percent_text显示N/A。
%   所有描述为内部固定文本；分子/分母需成对提供，不推测缺失的统计定义。
card_color = [0.90 0.94 0.99];
card = uigridlayout(parent, [2, 1], ...
    'RowHeight', {42, 47}, 'Padding', [8 4 8 4], ...
    'RowSpacing', 4, 'BackgroundColor', card_color);
card.Layout.Row = 1;
card.Layout.Column = column;
label = uilabel(card, 'Text', sprintf('%s\n--', title_text), ...
    'HorizontalAlignment', 'center', 'VerticalAlignment', 'center', ...
    'FontSize', 13, 'FontWeight', 'bold', 'BackgroundColor', card_color);
label.Layout.Row = 1;
label.Layout.Column = 1;
kpi = struct('value', label, 'numerator', [], 'denominator', [], ...
    'title_text', title_text, 'numerator_text', numerator_text, ...
    'denominator_text', denominator_text);
if isempty(numerator_text) && isempty(denominator_text)
    return;
end
fraction = uigridlayout(card, [3, 2], ...
    'RowHeight', {'1x', 1, '1x'}, 'ColumnWidth', {'1x', 46}, ...
    'Padding', [0 0 0 0], 'RowSpacing', 2, 'ColumnSpacing', 4, ...
    'BackgroundColor', card_color);
fraction.Layout.Row = 2;
fraction.Layout.Column = 1;
numerator = uilabel(fraction, 'Text', numerator_text, 'FontSize', 11, ...
    'HorizontalAlignment', 'center', 'VerticalAlignment', 'center');
numerator.Layout.Row = 1;
numerator.Layout.Column = 1;
fraction_bar = uipanel(fraction, 'BorderType', 'none', ...
    'BackgroundColor', [0.20 0.26 0.34]);
fraction_bar.Layout.Row = 2;
fraction_bar.Layout.Column = 1;
denominator = uilabel(fraction, 'Text', denominator_text, 'FontSize', 11, ...
    'HorizontalAlignment', 'center', 'VerticalAlignment', 'center');
denominator.Layout.Row = 3;
denominator.Layout.Column = 1;
kpi.numerator = numerator;
kpi.denominator = denominator;
scale = uilabel(fraction, 'Text', '×100%', 'FontSize', 11, ...
    'HorizontalAlignment', 'center', 'VerticalAlignment', 'center');
scale.Layout.Row = [1, 3];
scale.Layout.Column = 2;
end

function render_selected_kpis(tabs, handles, overall_summary)
% RENDER_SELECTED_KPIS 按当前选中页更新顶部四张卡片的统计范围与实际计数。
%
% 输入：
%   tabs            - 当前uitabgroup，其趋势页UserData保存scope_name和summary；
%   handles         - 指标面板及create_kpi_card返回的UI句柄struct；
%   overall_summary - 核心输出的全时段总体摘要，明细/说明页或空选中页使用该值。
%
% 输出：
%   无。面板标题、事件总数、三个百分比和分式整数同步更新。数量单位条，比例
%   单位%；零分母保持N/A，分子分母仍显示实际0。分站范围由创建页时绑定的
%   真实站号摘要确定，不解析页名、不将页序号当站号，也不从百分比反推计数。
%   仅渲染已有全时段摘要，切页不重算关联，不受图表缩放或鼠标位置影响。
if ~isvalid(handles.summary_panel), return; end
summary = overall_summary;
scope_name = '总体';
selected_tab = tabs.SelectedTab;
if ~isempty(selected_tab) && isstruct(selected_tab.UserData) && ...
        isfield(selected_tab.UserData, 'summary') && ...
        isfield(selected_tab.UserData, 'scope_name')
    summary = selected_tab.UserData.summary;
    scope_name = selected_tab.UserData.scope_name;
end
handles.summary_panel.Title = sprintf('%s关联指标', scope_name);
update_kpi_card(handles.kpi_events, sprintf('%d', summary.total_events), 0, 0);
denominator = summary.positive_opportunities;
update_kpi_card(handles.kpi_correct, percent_text(summary.end_to_end_correct_pct), ...
    summary.positive_confirmed_correct, denominator);
update_kpi_card(handles.kpi_wrong, percent_text(summary.positive_confirmed_wrong_pct), ...
    summary.positive_confirmed_wrong, denominator);
update_kpi_card(handles.kpi_missed, percent_text(summary.rejected_expected_pct), ...
    summary.rejected_expected, denominator);
end

function update_kpi_card(kpi, value_text, numerator, denominator)
% UPDATE_KPI_CARD 更新单张卡片的显示值及中文分式中的整数计数。
%
% 输入：
%   kpi         - create_kpi_card返回的固定句柄和描述struct；
%   value_text  - 已格式化的整数、百分比或N/A文本；
%   numerator/denominator - 当前范围的原始非负整数计数，单位条；总数卡传0占位。
%
% 输出：
%   无。分子、分母分别呈现“描述（数量）”；总数卡仅更新标题及值。
%   不执行除法或舍入，不改写统计字段，无默认值。全部输入由内部核心摘要提供，
%   零分母的N/A格式由调用方处理，不能将缺少有效分母显示为0%。
kpi.value.Text = sprintf('%s\n%s', kpi.title_text, value_text);
if ~isempty(kpi.numerator)
    kpi.numerator.Text = sprintf('%s（%d）', kpi.numerator_text, numerator);
    kpi.denominator.Text = sprintf('%s（%d）', kpi.denominator_text, denominator);
end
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
%   无。一次性绘制总体/各GR两幅趋势图及异常明细，不创建页首摘要或占位行。
%   顶部指标由独立的选中页监听器更新；图表使用的分类、时间和计数保持原口径。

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
        render_time_trend( ...
            handles.station_trends(station_index).ax_counts, ...
            handles.station_trends(station_index).ax_rates, ...
            station_bins, sprintf('GR%d', station_id));
        continue;
    else
        station_result = metrics.station_time_bins(result_index);
        station_bins = station_result.time_bins;
    end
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
%   scope_title        - “总体”或“GR编号”，仅用于空数据提示的范围标识。
%
% 输出：
%   无。上图固定保留五类业务计数及图例，零计数类别也显示；不可评价非零时
%   加灰色诊断柱，不与未确定合并。下图绘制应关联目标正确关联率、错联率和
%   漏关联率，分母均为该时段应关联的目标总数。横轴到达时刻(s)，柱高为
%   事件数(个)，曲线单位%；空序列在固定图标题下提示无数据。
%   未确定采用深灰、正确拒绝采用亮蓝，以便在密集细柱中通过色相和明暗区分；
%   不可评价保留更浅的中灰，五类计数及指标计算不受配色影响。
%   三项曲线分别读取end_to_end_correct_pct、positive_confirmed_wrong_pct
%   和rejected_expected_pct；漏关联不包含未确定，不能用100%减其他比率代替。
%   总体及分站统一使用“关联效果柱形图/关联效果折线图”，站号由分页标识。
cla(ax_counts); cla(ax_rates);
if isempty(bins)
    title(ax_counts, '关联效果柱形图', 'FontWeight', 'bold');
    title(ax_rates, '关联效果折线图', 'FontWeight', 'bold');
    text(ax_counts, 0.5, 0.5, sprintf('%s：没有可绘制的T2TA事件', scope_title), ...
        'Units', 'normalized', 'HorizontalAlignment', 'center');
    text(ax_rates, 0.5, 0.5, '没有有效比率分母', ...
        'Units', 'normalized', 'HorizontalAlignment', 'center');
    return;
end

x = [bins.start_time];
summaries = [bins.summary];
bar_data = [[summaries.confirmed_correct]', ...
    [summaries.confirmed_wrong]', [summaries.undetermined]', ...
    [summaries.correct_rejection]', [summaries.rejected_expected]'];
series_names = {'确认正确', '确认错联', '未确定', '正确拒绝', '漏关联'};
series_colors = [0.15 0.68 0.20; 0.90 0.20 0.20; ...
    0.16 0.16 0.16; 0.00 0.55 1.00; 0.95 0.58 0.15];
if any([summaries.unevaluable_total] > 0)
    bar_data(:, end + 1) = [summaries.unevaluable_total]';
    series_names{end + 1} = '不可评价';
    series_colors(end + 1, :) = [0.60 0.62 0.65];
end
bar_handles = bar(ax_counts, x, bar_data, 'stacked', 'BarWidth', 0.82);
for series_index = 1:numel(bar_handles)
    bar_handles(series_index).FaceColor = series_colors(series_index, :);
    bar_handles(series_index).DisplayName = series_names{series_index};
end
legend(ax_counts, bar_handles, series_names, ...
    'Location', 'northwest', 'Orientation', 'horizontal');
grid(ax_counts, 'on');
ylabel(ax_counts, '统计事件数（个）', 'FontWeight', 'bold');
title(ax_counts, '关联效果柱形图', 'FontWeight', 'bold');

correct_line = plot(ax_rates, x, ...
    [summaries.end_to_end_correct_pct], '-o', 'LineWidth', 1.8, ...
    'Color', [0.05 0.45 0.10], 'DisplayName', '应关联目标正确关联率');
hold(ax_rates, 'on');
wrong_line = plot(ax_rates, x, ...
    [summaries.positive_confirmed_wrong_pct], '-x', ...
    'LineWidth', 1.8, 'Color', [0.85 0.10 0.10], ...
    'DisplayName', '应关联目标错联率');
missed_line = plot(ax_rates, x, ...
    [summaries.rejected_expected_pct], '-^', 'LineWidth', 1.8, ...
    'Color', [0.95 0.58 0.15], 'DisplayName', '应关联目标漏关联率');
hold(ax_rates, 'off');
grid(ax_rates, 'on');
ylim(ax_rates, [0 100]);
ylabel(ax_rates, '比率（%）', 'FontWeight', 'bold');
xlabel(ax_rates, '数据链报文到达时刻（s）', 'FontWeight', 'bold');
title(ax_rates, '关联效果折线图', 'FontWeight', 'bold');
legend(ax_rates, [correct_line, wrong_line, missed_line], ...
    'Location', 'best');
end

function lines = metric_definition_lines(warnings)
% METRIC_DEFINITION_LINES 返回界面“统计口径说明”页的完整中文定义。
%
% 输入：
%   warnings - 纯统计核心返回的兼容性或旧日志降级提示。正常新日志为空；旧日志
%              提示只追加到说明页末尾，不再占用顶部橘黄色横幅；界面转换旧术语，
%              不改动统计核心或原始提示的诊断数值。
%
% 输出：
%   lines - 字符元胞列，每个元素为说明页的一行。定义与
%           compute_t2ta_multistation_metrics中的实际分子、分母严格对应，
%           不使用“准确率”等容易混淆的泛称。
%           五类业务结果之外单列信息不足，日志缺口不凭空补数；条件比率保持原公式。
%           同步解释顶部三项中文分式，漏关联不包含未确定，零分母统一为N/A。
%           明确卡片随选中页更新全时段统计，括号内为该范围的实际整数数量。
lines = { ...
    '一、最小统计单元'; ...
    '1. 一个“统计事件”是：某雷达站的一条本站航迹，在一份已到达的数据链报文中，接受一次体系级关联判定。'; ...
    '2. 它不是一份完整报文，也不是主程序50 Hz循环的一帧。未收到报文的时刻不会被补造成拒绝事件。'; ...
    '3. 关联判决总数等于规范化日志中的全部判决事件数，包含五类业务结果及不可评价事件，但不等于成功关联数。'; ...
    '   同一真实目标在不同站、不同报文中分别计数，因此总数不是去重后的真实目标数，也不是报文数。'; ...
    '4. 对单站1 s窗口，分母是该窗口内实际写入日志的本站航迹判决事件数。1 Hz、每条输入航迹恰好产生一条可评价日志时，它通常等于该份报文中的可评价航迹数；缺少真值的成员、异常漏记或同秒多包会使两者不再严格相等。'; ...
    '5. 顶部四项指标随总体/GR分页切换，展示该范围全时段累计值；分子、分母括号内为对应整数数量。'; ...
    '   分目标异常排序、确认错联事件段、统计口径说明页均显示总体指标；图表缩放不改变顶部统计范围。'; ...
    ' '; ...
    '二、符号'; ...
    'C  = 最终处于确认状态，且生效平台目标真值与地面目标真值一致的事件数。'; ...
    'W  = 最终处于确认状态，但生效平台目标真值与地面目标真值不一致的全部事件数。'; ...
    'P  = 应关联的目标总数：报文采样时刻的历史平台航迹库中已知存在同真值目标的报文目标条目数；存在性未知的条目不计入。'; ...
    '   按各站、各份报文中的目标条目累计，同一真实目标可多次计数，不按真实目标去重。'; ...
    'C+ = 应关联目标中确认正确的数量。'; ...
    'W+ = 应关联目标中确认错联的数量。'; ...
    'M  = 应关联目标中漏关联的数量，即没有生效确认关系、本帧未分配，但历史平台库中存在同真值目标的条目数。'; ...
    ' '; ...
    '三、顶部指标公式'; ...
    '1. 应关联目标正确关联率 = 应关联目标中确认正确的数量 / 应关联的目标总数 × 100% = C+ / P × 100%。'; ...
    '   它回答：所有已确定应关联的目标条目中，有多少最终被正确确认融合。'; ...
    '2. 应关联目标错联率 = 应关联目标中确认错联的数量 / 应关联的目标总数 × 100% = W+ / P × 100%。'; ...
    '   它回答：所有已确定应关联的目标条目中，有多少最终确认到了错误平台目标。'; ...
    '3. 应关联目标漏关联率 = 应关联目标中漏关联的数量 / 应关联的目标总数 × 100% = M / P × 100%。'; ...
    '   漏关联对应五类判决中的漏关联，不包含未确定，也不包含正确拒绝。'; ...
    '4. 应关联目标中的未确定、信息不足条目不计入上述三项分子，因此三项比率之和不一定等于100%。'; ...
    '5. 上述所有比例在分母为0时显示N/A，不以0%代替。'; ...
    '6. 分目标表保留确认精度 = C / (C + W) × 100%，仅评价已确认关联，与应关联目标正确关联率的分母不同。'; ...
    ' '; ...
    '四、五类业务判决与信息不足'; ...
    '1. 确认正确（绿）：当前生效的确认关系双方真值相同；确认错联（红）：双方真值不同。'; ...
    '2. 未确定（深灰）：没有生效确认关系，但本帧已有候选；合并待确认正确和待确认错误，底层细分仍保留。'; ...
    '3. 正确拒绝（亮蓝）：没有生效确认关系且本帧未分配，采样时刻的历史平台库中没有同真值目标。'; ...
    '4. 漏关联（橙）：没有生效确认关系且本帧未分配，但该历史平台库中存在同真值目标。'; ...
    '5. 先判断生效确认关系，再判断本帧候选。当前帧未分配但旧关系仍生效时，按生效关系评价，不重复算拒绝。'; ...
    '6. M/N命中表示算法分配到该关系，不代表真值正确。未确定也会出现在关联解除后重新建立的阶段。'; ...
    '7. 不可评价（中灰辅助柱）：已确认但真值未知，或其他信息不足。它不是未确定，不加入五类业务结果。'; ...
    '8. 总事件数 = 确认正确 + 确认错联 + 未确定 + 正确拒绝 + 漏关联 + 不可评价。'; ...
    '9. 平台存在性未知的条目不假定为应关联或不应关联，相关指标仅使用已确定是否应关联的条目，并单列未知数；此诊断可能与上述类别交叉。'; ...
    '10. 本页面只统计已记录事件，不核定全部输入报文覆盖；缺少事件或整包日志时不能补成未确定、拒绝或漏关联。'; ...
    '11. 未分配也可能来自一对一竞争，并不一定由距离门限拒绝引起；存在同真值目标也不保证能通过门限或获得分配。'; ...
    ' '; ...
    '五、时间口径'; ...
    '1. 所有趋势固定以1 s聚合，不再提供1/5/10 s可变窗口。这里的1 s只是离线展示分箱，不是M/N关联滑窗。'; ...
    '2. 界面统一使用报文到达时刻，表示体系实际收到数据链报文并执行关联判决的时刻；不再提供采样时刻切换。'};
if ~isempty(warnings)
    display_warnings = strrep(warnings(:), ...
        '正/负机会比率仅统计已知机会', ...
        '相关比率仅统计已确定是否应关联的目标条目');
    lines = [lines; {' '; '六、旧日志兼容提示'}; display_warnings];
end
end

function render_target_table(table_handle, summaries)
% RENDER_TARGET_TABLE 填充五类业务计数并按确认错联、漏关联排序的目标表。
%
% 输入为UITable句柄和目标摘要struct数组；输出为空。计数单位个，指标单位%。
% 按确认错联、漏关联降序，再按真值编号升序；正确拒绝不作为异常严重度。
% 五类与不可评价分别列出，空输入保留表头，既有三项比率沿用各自原分母。
% 应关联目标正确关联率沿用end_to_end_correct_pct；确认精度只保留在明细表中。
if ~isempty(summaries)
    [~, order] = sortrows([-[summaries.confirmed_wrong]', ...
        -[summaries.rejected_expected]', [summaries.identity]'], [1, 2, 3]);
    summaries = summaries(order);
end
data = cell(numel(summaries), 11);
for index = 1:numel(summaries)
    item = summaries(index);
    data(index, :) = {sprintf('T%d', item.identity), ...
        item.positive_opportunities, item.confirmed_correct, ...
        item.confirmed_wrong, ...
        item.undetermined, item.correct_rejection, item.rejected_expected, ...
        item.unevaluable_total, ...
        item.confirmed_precision_pct, item.end_to_end_correct_pct, ...
        item.confirmed_wrong_pct};
end
table_handle.ColumnName = {'物理目标', '应关联的目标总数', '确认正确', ...
    '确认错联', '未确定', '正确拒绝', '漏关联', '不可评价', '确认精度(%)', ...
    '应关联目标正确关联率(%)', '应关联目标错联率(%)'};
table_handle.ColumnWidth = {75, 140, 75, 75, 75, 75, 75, 75, 105, 180, 170};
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
