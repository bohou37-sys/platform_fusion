function T2TA_tracks_analyze(mat_file_path)
% T2TA_TRACKS_ANALYZE 多雷达站体系级航迹关联过程、RMSE与三维诊断界面。
%
% 职责：
%   读取阶段G T2TA微观日志，以物理目标为主索引、以雷达站为子行展示全部
%   站级航迹与平台航迹的关联状态；下方提供“全部站对比+每站一页”的详细
%   假设视图，右侧目标复选用于多目标三维诊断；三维窗口中的真值和平台航迹
%   均提供父级批量开关及逐条子复选框，便于拆开核对错联双方。
%
% 输入：
%   mat_file_path - 可选，t2tf_micro_log.mat路径。省略时读取项目results目录。
%                   同目录需有sim_results_lite.mat；三维按钮还需
%                   t2tf_3d_spatial_log.mat。
%
% 输出：
%   无。创建名称保持为“体系级航迹关联结果分析”的uifigure，以兼容既有测试。
%
% 正式身份与时间语义：
%   - 地面成员唯一身份是(station_id, station_track_id)，ground_id只是旧别名；
%   - 报文唯一身份是(station_id, packet_sequence)；
%   - 默认横轴是arrival_time，表示体系模块实际做出判定的时间；
%   - 不同站没有新报文时不补画拒绝，也不跨缺包区间连接线段；
%   - true_id/platform_true_id只供离线正确性判断，绝不回流在线算法。
project_root = fileparts(mfilename('fullpath'));
addpath(genpath(project_root), '-begin');
if nargin < 1 || isempty(mat_file_path)
    mat_file_path = fullfile(project_root, 'results', 't2tf_micro_log.mat');
end
[logs, gt, sim_config, meta, spatial_file] = ...
    load_t2ta_analysis_inputs(mat_file_path);
station_ids = resolve_t2ta_station_ids(logs, meta, sim_config);
station_colors = lines(max(1, numel(station_ids)));
% “物理目标页”不能只由地面侧true_id建立。错联事件可能表现为“地面侧T4
% 占用平台侧T3”，若仅收集true_id，T3页面会漏掉这条直接影响T3的事件。
% 因此目标集合取地面侧、当帧平台侧和最终生效平台侧真值ID的正值并集。
target_ids = resolve_t2ta_physical_target_ids(logs);
if isempty(target_ids)
    error('T2TA:EmptyMicroLog', '微观日志中没有有效物理目标事件。');
end
max_time = max([logs.arrival_time]);
if isfield(sim_config, 't_total') && isnumeric(sim_config.t_total) && ...
        isscalar(sim_config.t_total) && isfinite(sim_config.t_total)
    max_time = max(max_time, sim_config.t_total);
end

fig = uifigure('Name', '体系级航迹关联结果分析', ...
    'Position', [40 40 1520 900], 'Color', 'w');
main = uigridlayout(fig, [2, 1], 'RowHeight', {'3x', '2x'}, ...
    'Padding', [12 12 12 12], 'RowSpacing', 8);
macro_tabs = uitabgroup(main);

detail_panel = uipanel(main, 'Title', '目标关联判定细节与空间多选', ...
    'FontWeight', 'bold', 'BackgroundColor', [0.97 0.98 0.99]);
% 右侧目标表只承担“选择目标”的交互职责，不再重复展示由多站宏观图和逐站
% 页签已经明确给出的涉及站数。将表格列宽从215 px收窄到155 px，释放出的
% 60 px全部交给左侧详细诊断页；三维按钮宽度保持不变，避免按钮文字被截断。
detail_grid = uigridlayout(detail_panel, [2, 3], ...
    'RowHeight', {34, '1x'}, 'ColumnWidth', {'1x', 155, 165}, ...
    'Padding', [6 6 6 6]);
detail_title = uilabel(detail_grid, 'Text', '', 'FontSize', 13, ...
    'FontWeight', 'bold', 'FontColor', [0.05 0.35 0.65]);
detail_title.Layout.Row = 1;
detail_title.Layout.Column = 1;

detail_tabs = uitabgroup(detail_grid);
detail_tabs.Layout.Row = 2;
detail_tabs.Layout.Column = 1;
% 单站详细页固定展示30 s。滑块只改变当前可见到达时间范围，不下采样、
% 不丢弃日志事件；全部站对比页保留全周期，并在假设超过5行时纵向滚动。
detail_window_s = 30;
[detail_axes, detail_scroll_containers, detail_sliders, ...
    detail_window_labels, detail_station_ids] = create_t2ta_detail_tabs( ...
    detail_tabs, station_ids, max_time, detail_window_s);

target_table = uitable(detail_grid, 'ColumnName', ...
    {'选', '物理目标'}, 'ColumnWidth', {35, 110}, ...
    'ColumnEditable', [true false], 'RowName', {}, ...
    'Tag', 'T2TATargetSelectionTable');
target_table.Layout.Row = [1 2]; target_table.Layout.Column = 2;
table_data = cell(numel(target_ids), 2);
for index = 1:numel(target_ids)
    table_data(index, :) = {false, sprintf('目标 T%d', target_ids(index))};
end
table_data{1, 1} = true;
target_table.Data = table_data;
target_table.UserData = target_ids;

button_3d = uibutton(detail_grid, 'Text', '展示三维航迹', ...
    'FontSize', 13, 'FontWeight', 'bold', ...
    'BackgroundColor', [0.85 0.33 0.08], 'FontColor', 'w');
button_3d.Layout.Row = [1 2]; button_3d.Layout.Column = 3;

% 多站情况下，每个物理目标会展开为多条雷达站子线，并叠加建立中、确认、
% 错联和拒绝等状态标记。每页只显示5个目标，为每个目标预留足够的纵向空间，
% 避免四站1 Hz事件在同一宏观页中相互遮挡。该参数只影响界面分页，不改变
% 日志读取、关联统计、目标选择、详细页或三维诊断的数据口径。
page_size = 5;
page_count = ceil(numel(target_ids) / page_size);
for page_index = 1:page_count
    first = (page_index - 1) * page_size + 1;
    last = min(page_index * page_size, numel(target_ids));
    page_targets = target_ids(first:last);
    tab = uitab(macro_tabs, 'Title', sprintf('目标 %d～%d', ...
        page_targets(1), page_targets(end)));
    ax = uiaxes(uigridlayout(tab, [1, 1], 'Padding', [2 2 2 2]));
    render_t2ta_macro_page(ax, logs, page_targets, station_ids, ...
        station_colors, meta, max_time);
    ax.ButtonDownFcn = @(src, event) select_t2ta_target_from_macro( ...
        event, page_targets, target_table, detail_title, detail_axes, ...
        detail_scroll_containers, detail_sliders, detail_window_labels, ...
        detail_station_ids, logs, gt, meta, station_ids, station_colors, ...
        max_time, detail_window_s);
end

target_table.CellEditCallback = @(src, event) update_t2ta_3d_button( ...
    src, button_3d);
button_3d.ButtonPushedFcn = @(src, event) open_t2ta_3d_from_table( ...
    target_table, logs, gt, sim_config, meta, spatial_file, station_ids, ...
    station_colors, fig);
update_t2ta_detail_views(detail_title, detail_axes, ...
    detail_scroll_containers, detail_sliders, detail_window_labels, ...
    detail_station_ids, logs, gt, meta, target_ids(1), station_ids, ...
    station_colors, max_time, detail_window_s);
end

function render_t2ta_macro_page(ax, logs, target_ids, station_ids, ...
        station_colors, meta, max_time)
% RENDER_T2TA_MACRO_PAGE 绘制目标组内多雷达站关联状态子线。
%
% 输入：
%   ax/logs        - 当前分页UIAxes与规范化微观事件；
%   target_ids     - 本页物理目标ID，当前最多5个；
%   station_ids/colors - 全局站号顺序及固定RGB色；
%   meta           - 链路周期元数据，用于判断同站事件是否连续；
%   max_time       - 横轴上限，单位s。
%
% 输出：
%   无。每个目标为主行、每站为子行；颜色首先表示雷达站，粗实线表示在线
%   已确认，细虚线表示启动期，红叉统一表示错联，灰色空心圆统一表示门限
%   拒绝。展示层主动合并“确认/建立中错联”和两类拒绝，但原始日志与离线
%   指标仍保留完整互斥类别。相邻目标组之间使用位于半整数纵坐标处的横向
%   分隔线划分；没有本站报文的时刻不会补点。
cla(ax); hold(ax, 'on'); grid(ax, 'on');
offsets = station_lane_offsets(numel(station_ids));

% 分隔线必须位于相邻目标主行的正中间，而不能与整数纵坐标处的目标中心线
% 重合。例如T1与T2分别占据y=1和y=2附近的多站子行，二者边界应画在
% y=1.5。分隔线先于状态航迹绘制，并关闭图例可见性和鼠标命中，保证它只
% 承担视觉分组作用，不污染图例，也不拦截“点击宏观图选择目标”的交互。
for boundary_index = 1:(numel(target_ids) - 1)
    boundary_y = boundary_index + 0.5;
    plot(ax, [0 max_time], [boundary_y boundary_y], '-', ...
        'Color', [0.55 0.55 0.55], 'LineWidth', 1.25, ...
        'HitTest', 'off', 'HandleVisibility', 'off', ...
        'Tag', 'T2TATargetSeparator');
end

for row = 1:numel(target_ids)
    plot(ax, [0 max_time], [row row], '-', 'Color', [0.90 0.90 0.90], ...
        'LineWidth', 1, 'HitTest', 'off');
    target_mask = arrayfun(@(event) ...
        t2ta_event_involves_target(event, target_ids(row)), logs);
    target_logs = logs(target_mask);
    for station_index = 1:numel(station_ids)
        station_logs = target_logs([target_logs.station_id] == ...
            station_ids(station_index));
        if isempty(station_logs), continue; end
        y = row + offsets(station_index);
        gap_s = t2ta_station_gap(meta, station_ids(station_index));
        draw_t2ta_outcome_series(ax, station_logs, y, ...
            station_colors(station_index, :), gap_s);
    end
end
hold(ax, 'off');
ax.YDir = 'reverse'; ax.YTick = 1:numel(target_ids);
ax.YTickLabel = arrayfun(@(id) sprintf('T%d', id), target_ids, ...
    'UniformOutput', false);
ylim(ax, [0.42 numel(target_ids) + 0.58]); xlim(ax, [0 max_time]);
xlabel(ax, '数据链报文到达时间（s）', 'FontWeight', 'bold');
ylabel(ax, '物理目标（目标组内为各雷达站子行）', 'FontWeight', 'bold');
title(ax, '多雷达站—平台航迹关联状态总览', 'FontWeight', 'bold');

hold(ax, 'on');
% 宏观页图例遵循旧单站版的“少而清晰”原则。GRx实线同时表达站号颜色和
% 在线确认状态，额外只解释启动期、错联和门限拒绝三种视觉状态。这里精简的
% 只是图例和符号，不删除decision_outcome中的细分类，也不改变正确率统计。
legend_handles = gobjects(1, numel(station_ids) + 3);
legend_names = cell(1, numel(legend_handles));
for index = 1:numel(station_ids)
    legend_handles(index) = plot(ax, NaN, NaN, '-', ...
        'Color', station_colors(index, :), 'LineWidth', 3);
    legend_names{index} = sprintf('GR%d', station_ids(index));
end
base = numel(station_ids);
legend_handles(base + 1) = plot(ax, NaN, NaN, 'k--', 'LineWidth', 1.5);
legend_names{base + 1} = '启动期（虚线）';
legend_handles(base + 2) = plot(ax, NaN, NaN, 'rx', 'LineWidth', 2);
legend_names{base + 2} = '错联（红×）';
legend_handles(base + 3) = plot(ax, NaN, NaN, 'o', ...
    'Color', [0.42 0.42 0.42], 'LineWidth', 1.2, 'MarkerSize', 6);
legend_names{base + 3} = '门限拒绝（灰○）';
hold(ax, 'off');
legend(ax, legend_handles, legend_names, 'Location', 'northeastoutside', ...
    'FontSize', 8);
end

function draw_t2ta_outcome_series(ax, station_logs, y_value, station_color, gap_s)
% DRAW_T2TA_OUTCOME_SERIES 在一个站级子行上绘制互斥判决类别。
%
% 输入：
%   ax/station_logs - 目标内某一雷达站的事件及坐标轴；
%   y_value         - 该站子行纵坐标；
%   station_color   - 本站固定RGB色；
%   gap_s           - 同类事件允许连线的最大到达间隔，单位s。
%
% 输出：
%   无。展示层按旧单站风格合并为四类：在线确认、启动期、错联和门限拒绝。
%   confirmed_unknown按“在线已确认”绘制；两种wrong统一为红叉，两种rejection
%   统一为空心圆。该合并不反向修改互斥decision_outcome，也不影响详细统计。
outcomes = arrayfun(@t2ta_display_outcome, station_logs, ...
    'UniformOutput', false);
times = [station_logs.arrival_time];
draw_line_categories({'confirmed_correct', 'confirmed_unknown'}, '-', 3.8, '.');
draw_line_categories({'establishing_correct'}, '--', 1.8, '.');
draw_marker_categories({'confirmed_wrong', 'establishing_wrong'}, ...
    'x', [0.9 0.1 0.1], 10, 2.2);
draw_marker_categories({'rejected_expected', 'correct_rejection'}, ...
    'o', [0.45 0.45 0.45], 6, 1.2);

    function draw_line_categories(names, style, width, marker)
        % DRAW_LINE_CATEGORIES 绘制共享同一视觉样式的一组连续结果类别。
        % 输入names为decision_outcome字符元胞数组，style/width/marker分别为
        % 线型、线宽和点型；函数读取外层times/outcomes/y_value，以ismember合并
        % 展示类别，并在缺包间隙插入NaN。该操作只影响图元，不修改日志。
        mask = ismember(outcomes, names);
        [x, y] = segmented_series(times(mask), ...
            repmat(y_value, 1, sum(mask)), gap_s);
        plot(ax, x, y, 'LineStyle', style, 'Marker', marker, ...
            'Color', station_color, 'LineWidth', width, ...
            'MarkerSize', 7, 'HitTest', 'off');
    end

    function draw_marker_categories(names, marker, color, size_value, width)
        % DRAW_MARKER_CATEGORIES 合并绘制一组离散错误或拒绝类别。
        % 输入names为共享同一显示符号的类别集合，其余参数定义点型、颜色、
        % 尺寸和线宽；函数只绘制实际事件到达时刻，不连接相邻标记，也不把
        % 无报文时刻解释为拒绝。底层统计仍可区分集合内的原始类别。
        mask = ismember(outcomes, names);
        plot(ax, times(mask), repmat(y_value, 1, sum(mask)), marker, ...
            'Color', color, 'MarkerSize', size_value, 'LineWidth', width, ...
            'HitTest', 'off');
    end
end

function [axes_handles, scroll_containers, slider_handles, ...
        window_labels, station_values] = ...
        create_t2ta_detail_tabs(tab_group, station_ids, max_time, window_s)
% CREATE_T2TA_DETAIL_TABS 创建可纵向滚动的全站页及逐站时间窗口页。
%
% 输入：
%   tab_group   - 下方详细区的UITabGroup父容器；
%   station_ids - 当前日志/配置中出现的真实雷达站编号升序向量；
%   max_time    - 数据链报文到达时刻横轴上限，单位s；
%   window_s    - 每个单站页固定可见时间宽度，单位s，正式默认30 s。
%
% 输出：
%   axes_handles      - 与页签一一对应的UIAxes句柄数组；
%   scroll_containers - 同序原生滚动容器。只有全部站页包含有效句柄，逐站页
%                       返回GraphicsPlaceholder，避免改变其横向时间浏览方式；
%   slider_handles    - 同序时间滑块。全部站页没有滑块，对应元素为无效占位；
%   window_labels     - 同序可见时间文字标签。全部站页为无效占位句柄；
%   station_values    - 同序站号，首元素0表示“全部雷达站对比”。
%
% 布局与交互边界：
%   全部站页使用Scrollable uigridlayout承载一次性绘制的完整坐标轴；超过
%   5条关联假设时由MATLAB提供原生连续纵向滚动条。每个正站号页仍使用
%   “坐标轴+40 px控制行”布局及互不联动的横向时间滑块；两种浏览控件只改
%   视口，不重新计算关联、M/N或RMSE，也不改变其他站当前浏览位置。
station_values = [0 station_ids];
axes_handles = gobjects(1, numel(station_values));
scroll_containers = gobjects(1, numel(station_values));
slider_handles = gobjects(1, numel(station_values));
window_labels = gobjects(1, numel(station_values));
for index = 1:numel(station_values)
    station_id = station_values(index);
    if station_id == 0
        tab = uitab(tab_group, 'Title', '全部雷达站对比');
        scroll_containers(index) = uigridlayout(tab, [1, 1], ...
            'ColumnWidth', {'1x'}, 'RowHeight', {'1x'}, ...
            'Padding', [2 2 2 2], 'Scrollable', 'on', ...
            'Tag', 'T2TAAllStationDetailNativeScroll');
        axes_handles(index) = uiaxes(scroll_containers(index), ...
            'Tag', 'T2TAAllStationDetailAxis');
        axes_handles(index).Layout.Row = 1;
        axes_handles(index).Layout.Column = 1;
        continue;
    end

    tab = uitab(tab_group, 'Title', sprintf('GR%d', station_id));
    layout = uigridlayout(tab, [2, 1], ...
        'RowHeight', {'1x', 42}, 'RowSpacing', 2, ...
        'Padding', [2 2 2 2]);
    axes_handles(index) = uiaxes(layout, 'Tag', 'T2TAStationDetailAxis');
    axes_handles(index).Layout.Row = 1;

    controls = uigridlayout(layout, [1, 2], ...
        'ColumnWidth', {205, '1x'}, 'Padding', [4 0 8 0], ...
        'ColumnSpacing', 8);
    controls.Layout.Row = 2;
    window_labels(index) = uilabel(controls, ...
        'Text', '显示时间：0～0 s', 'FontWeight', 'bold', ...
        'HorizontalAlignment', 'right', 'Tag', 'T2TADetailWindowLabel');
    window_labels(index).Layout.Column = 1;

    max_start = max(0, max_time - window_s);
    slider_limits = [0 max(1, max_start)];
    slider_handles(index) = uislider(controls, ...
        'Limits', slider_limits, 'Value', 0, ...
        'Tag', 'T2TADetailTimeSlider');
    slider_handles(index).Layout.Column = 2;
    if max_start <= 0
        slider_handles(index).Enable = 'off';
        slider_handles(index).MajorTicks = [];
    else
        slider_handles(index).MajorTicks = detail_slider_ticks(max_start);
    end

    % ValueChangingFcn保证拖动过程中时间窗连续跟手；ValueChangedFcn处理
    % 键盘微调和鼠标释放后的最终值。两个回调只捕获本页句柄，站间完全独立。
    detail_ax = axes_handles(index);
    detail_label = window_labels(index);
    slider_handles(index).ValueChangingFcn = @(src, event) ...
        update_t2ta_detail_time_window(detail_ax, detail_label, ...
        event.Value, window_s, max_time);
    slider_handles(index).ValueChangedFcn = @(src, event) ...
        update_t2ta_detail_time_window(detail_ax, detail_label, ...
        src.Value, window_s, max_time);
end
end

function ticks = detail_slider_ticks(max_start)
% DETAIL_SLIDER_TICKS 为单站时间滑块生成简洁、确定性的主刻度。
%
% 输入：
%   max_start - 固定宽度时间窗允许的最大起点，单位s，必须为非负有限标量。
%
% 输出：
%   ticks     - 1×N升序秒值。长仿真最多显示约7个刻度，并始终包含0和末端；
%               max_start<=0时返回空向量。
%
% 该函数仅控制滑块视觉刻度，不对拖动值量化，用户仍可连续选择任意起始时刻。
if ~isfinite(max_start) || max_start <= 0
    ticks = [];
    return;
end
step_s = max(10, ceil(max_start / 6 / 10) * 10);
ticks = unique([0:step_s:max_start, max_start]);
end

function select_t2ta_target_from_macro(event, page_targets, target_table, ...
        detail_title, detail_axes, detail_scroll_containers, detail_sliders, ...
        detail_window_labels, detail_station_ids, logs, gt, meta, ...
        station_ids, station_colors, max_time, window_s)
% SELECT_T2TA_TARGET_FROM_MACRO 更新当前详细目标但保留三维多选集合。
%
% 输入：
%   event/page_targets/target_table - 宏观点击事件、本页目标及右侧目标表；
%   detail_*                        - 下方全部站和逐站页的标题、坐标轴、全站页
%                                     原生滚动容器、滑块、时间标签及页签站号；
%   logs/gt/meta                    - 规范化微观事件、真值与日志元数据；
%   station_ids/colors              - 全局站号和固定颜色；
%   max_time/window_s               - 全周期上限与单站固定窗口宽度，单位s。
%
% 输出：
%   无。函数按点击纵坐标选择最近目标，滚动目标表并同步刷新全部详细页；
%   不修改目标表复选列，因此不会破坏三维多目标选择集合。
row = round(event.IntersectionPoint(2));
row = max(1, min(numel(page_targets), row));
target_id = page_targets(row);
table_row = find(target_table.UserData == target_id, 1);
if ~isempty(table_row), scroll(target_table, 'row', table_row); end
update_t2ta_detail_views(detail_title, detail_axes, ...
    detail_scroll_containers, detail_sliders, detail_window_labels, ...
    detail_station_ids, logs, gt, meta, target_id, station_ids, ...
    station_colors, max_time, window_s);
end

function update_t2ta_detail_views(title_label, axes_handles, ...
        scroll_containers, slider_handles, window_labels, tab_station_ids, ...
        logs, gt, meta, target_id, station_ids, station_colors, max_time, ...
        window_s)
% UPDATE_T2TA_DETAIL_VIEWS 刷新一个目标的全站对比页和全部逐站诊断页。
%
% 输入：
%   title_label                  - 下方区域总标题标签；
%   axes/scroll/slider/window句柄- 与tab_station_ids严格同序的界面控件；
%   tab_station_ids              - 0表示全站对比，正整数表示对应单站页；
%   logs/gt/meta/target_id       - 规范化事件、真值、元数据和当前物理目标ID；
%   station_ids/station_colors   - 全局站号及其稳定颜色；
%   max_time/window_s            - 到达时间上限和单站固定窗口宽度，单位s。
%
% 输出：
%   无。全部站页一次绘制全部复合假设行，超过5行时增高完整坐标轴并配置
%   原生连续滚动视口；每个单站页继续使用地面/MN/平台三层时间线，并把
%   横向滑块复位到该目标在本站第一个事件之前约2 s的位置。滚动和滑块均
%   只改变视口，不筛选、重排或重算任何关联事件。
title_label.Text = sprintf('物理目标 T%d：多站T2TA关联假设与状态转移', target_id);
drawnow limitrate nocallbacks;
row_counts = zeros(1, numel(axes_handles));
for tab_index = 1:numel(axes_handles)
    station_id = tab_station_ids(tab_index);
    if station_id == 0
        row_counts(tab_index) = render_t2ta_detail_axis( ...
            axes_handles(tab_index), logs, gt, meta, ...
            target_id, 0, station_ids, station_colors, max_time);
        continue;
    end

    station_index = find(station_ids == station_id, 1);
    render_t2ta_station_timeline(axes_handles(tab_index), logs, gt, meta, ...
        target_id, station_id, station_colors(station_index, :), max_time);
    involved = arrayfun(@(event) ...
        t2ta_event_involves_target(event, target_id), logs);
    selected = logs(involved & [logs.station_id] == station_id);
    configure_t2ta_detail_slider(slider_handles(tab_index), ...
        window_labels(tab_index), axes_handles(tab_index), selected, ...
        max_time, window_s);
end
% 所有可见/隐藏页完成绘制后等待UIAxes标题、刻度和页签布局稳定，再使用
% 共享UITabGroup的视口高度初次配置全站页。首次写入数值RowHeight可能促使
% 外层比例布局完成最后一次尺寸分配，因此随后再次drawnow并按最终视口复算，
% 避免启动阶段的临时较小高度使“约5行”实际退化为6行。
drawnow;
for tab_index = 1:numel(scroll_containers)
    if ~isgraphics(scroll_containers(tab_index))
        continue;
    end
    configure_t2ta_detail_scroll_container( ...
        scroll_containers(tab_index), row_counts(tab_index));
end
drawnow;
for tab_index = 1:numel(scroll_containers)
    if ~isgraphics(scroll_containers(tab_index))
        continue;
    end
    configure_t2ta_detail_scroll_container( ...
        scroll_containers(tab_index), row_counts(tab_index));
    scroll(scroll_containers(tab_index), 'top');
end
end

function row_count = render_t2ta_detail_axis(ax, logs, gt, meta, target_id, ...
        selected_station_id, station_ids, station_colors, max_time)
% RENDER_T2TA_DETAIL_AXIS 按“站级成员→平台假设”展开单目标详细时间线。
%
% 输入：
%   ax/logs/gt/meta     - 坐标轴、事件、真值及M/N/链路元数据；
%   target_id           - 当前物理目标；
%   selected_station_id - 0为全部站，正数为单站；
%   station_ids/colors  - 全局站号及颜色；
%   max_time            - 横轴上限，单位s。
%
% 输出：
%   row_count - 当前页实际绘制的复合关联假设行数，非负整数，供父级只调整
%               原生滚动内容高度。每行由
%               `(station_id,station_track_id,effective_platform_id)`唯一确定。
%
% 本函数显示M/N结果、拒绝和错联，并在标题给出可用的复合身份精确RMSE
% 摘要。row_count不参与任何统计或在线判决，只反映已经绘制的纵向行数。
% 全站对比坐标轴会在目标切换时原位刷新。假设线和判决标记为了保持图例简洁
% 会关闭HandleVisibility，普通cla无法可靠删除这些隐藏对象。显式删除全部
% 子图元，确保对比页只包含当前物理目标的数据，不与上一目标的假设线叠加。
delete(allchild(ax));
hold(ax, 'on'); grid(ax, 'on');
row_count = 0;
involved = arrayfun(@(event) ...
    t2ta_event_involves_target(event, target_id), logs);
selected = logs(involved);
if selected_station_id > 0
    selected = selected([selected.station_id] == selected_station_id);
end
if isempty(selected)
    title(ax, '当前页面没有该目标的关联事件');
    xlim(ax, [0 max_time]); hold(ax, 'off'); return;
end

hypothesis_keys = arrayfun(@t2ta_hypothesis_key, selected, ...
    'UniformOutput', false);
unique_keys = unique(hypothesis_keys, 'stable');
row_count = numel(unique_keys);
identity = zeros(numel(unique_keys), 3);
for index = 1:numel(unique_keys)
    first_event = selected(find(strcmp(hypothesis_keys, unique_keys{index}), ...
        1, 'first'));
    identity(index, :) = [first_event.station_id, ...
        first_event.station_track_id, t2ta_effective_platform_id(first_event)];
end
[~, order] = sortrows(identity, [1 2 3]);
unique_keys = unique_keys(order);
labels = cell(1, numel(unique_keys));

for row = 1:numel(unique_keys)
    hypothesis_logs = selected(strcmp(hypothesis_keys, unique_keys{row}));
    station_id = hypothesis_logs(1).station_id;
    station_index = find(station_ids == station_id, 1);
    platform_id = t2ta_effective_platform_id(hypothesis_logs(1));
    gap_s = t2ta_station_gap(meta, station_id);
    plot(ax, [0 max_time], [row row], '-', 'Color', [0.94 0.94 0.94], ...
        'LineWidth', 18, 'HitTest', 'off');
    draw_t2ta_outcome_series(ax, hypothesis_logs, row, ...
        station_colors(station_index, :), gap_s);
    if platform_id > 0
        labels{row} = sprintf('GR%d/G%d → P%d', station_id, ...
            hypothesis_logs(1).station_track_id, platform_id);
    else
        labels{row} = sprintf('GR%d/G%d → 未分配', station_id, ...
            hypothesis_logs(1).station_track_id);
    end
end

rmse_options = struct('max_gap_s', t2ta_station_gap(meta, ...
    max(1, selected_station_id)));
rmse_result = compute_t2ta_rmse(selected, gt, target_id, rmse_options);
outcomes = arrayfun(@t2ta_display_outcome, selected, 'UniformOutput', false);
confirmed_correct = sum(strcmp(outcomes, 'confirmed_correct'));
confirmed_wrong = sum(strcmp(outcomes, 'confirmed_wrong'));
if rmse_result.available && rmse_result.valid_count > 0
    rmse_text = sprintf('，RMSE %.1f m/%d样本', ...
        rmse_result.total_rmse_m, rmse_result.valid_count);
else
    rmse_text = '，RMSE不可用';
end
if selected_station_id == 0
    page_name = '全部站';
else
    page_name = sprintf('GR%d', selected_station_id);
end
title(ax, sprintf('%s：确认正确%d，确认错联%d%s', ...
    page_name, confirmed_correct, confirmed_wrong, rmse_text));
hold(ax, 'off');
ax.YTick = 1:numel(unique_keys); ax.YTickLabel = labels;
ylim(ax, [0.5 numel(unique_keys) + 0.5]); xlim(ax, [0 max_time]);
xlabel(ax, '数据链报文到达时间（s）', 'FontWeight', 'bold');
end

function configure_t2ta_detail_scroll_container(scroll_container, row_count)
% CONFIGURE_T2TA_DETAIL_SCROLL_CONTAINER 配置全站关联假设的原生滚动高度。
%
% 输入：
%   scroll_container - `Scrollable='on'`的全站详情单行uigridlayout；
%   row_count        - 当前目标实际绘制的复合关联假设行数，非负整数。
%
% 输出：
%   无。0～5行时坐标轴填满页签视口，不产生纵向滚动；超过5行时按照行数
%   等比增高完整坐标轴，使可见窗口约容纳5行，并由MATLAB原生滚动条连续
%   移动视口。函数只修改布局高度，不裁剪日志、不重绘图元，也不改变关联
%   判决、M/N状态、RMSE或右侧目标选择。
visible_row_capacity = 5;
if ~isgraphics(scroll_container)
    return;
end
if ~isnumeric(row_count) || ~isscalar(row_count) || ...
        ~isfinite(row_count) || row_count <= visible_row_capacity
    scroll_container.RowHeight = {'1x'};
    return;
end

% 隐藏页签内的子布局在首次排版时可能只有0或1 px临时高度；所有详情页
% 实际共享同一个父UITabGroup视口，因此优先读取其InnerPosition。正常GUI
% 在上层drawnow之后会得到稳定值，无头测试的极端边界才使用300 px回退。
tab_group = scroll_container.Parent.Parent;
viewport_height = tab_group.InnerPosition(4);
if ~isfinite(viewport_height) || viewport_height < 40
    viewport_height = scroll_container.Position(4);
end
if ~isfinite(viewport_height) || viewport_height < 40
    viewport_height = 300;
end
content_height = max(viewport_height + 1, ...
    viewport_height * row_count / visible_row_capacity);
scroll_container.RowHeight = {content_height};
end

function render_t2ta_station_timeline(ax, logs, gt, meta, target_id, ...
        station_id, station_color, max_time)
% RENDER_T2TA_STATION_TIMELINE 绘制单目标、单雷达站的三层T2TA诊断时间线。
%
% 输入：
%   ax            - 当前GR页的UIAxes；
%   logs          - normalize_t2ta_events输出的全量微观事件；
%   gt            - 同批次真值，用于按物理采样时刻计算位置误差；
%   meta          - 微观日志元数据，提供M/N参数和本站1 Hz发送周期；
%   target_id     - 当前查看的物理目标ID；
%   station_id    - 当前页雷达站编号；
%   station_color - 当前站在全局多站图中的固定RGB颜色；
%   max_time      - 全仿真到达时间上限，单位s。
%
% 输出：
%   无。坐标轴固定使用y=1地面数据链航迹、y=2 M/N判定、y=3平台航迹。
%   每个实际到达报文绘制一次判定，不为缺包秒补造事件。单帧误差和阶段RMSE
%   只来自最终有效的确认正确事件；错联、拒绝、批号切换和超过本站连续间隔的
%   缺口均不会被混入正常RMSE段。
% 单站坐标轴会在目标切换时原位刷新。平台/地面生命周期、M/N连接线以及阶段
% RMSE线均关闭了HandleVisibility以保持图例简洁，普通cla无法可靠删除这些
% 隐藏对象。显式删除全部子图元可保证页面只包含当前目标、当前雷达站的数据，
% 防止上一目标的长阶段线残留并覆盖本目标的错联断点。
delete(allchild(ax));
hold(ax, 'on'); grid(ax, 'on');
involved = arrayfun(@(event) ...
    t2ta_event_involves_target(event, target_id), logs);
selected = logs(involved & [logs.station_id] == station_id);

% 三条浅灰色宽底带稳定标示三类信息层；实际航迹与判定绘制在其上方。
for lane = 1:3
    plot(ax, [0 max_time], [lane lane], '-', ...
        'Color', [0.955 0.955 0.955], 'LineWidth', 16, ...
        'HitTest', 'off', 'HandleVisibility', 'off', ...
        'Tag', 'T2TAStationLaneBackground');
end

if isempty(selected)
    title(ax, sprintf('GR%d：物理目标 T%d 没有数据链关联事件', ...
        station_id, target_id));
    hold(ax, 'off');
    configure_t2ta_station_axis(ax, max_time);
    return;
end

gap_s = t2ta_station_gap(meta, station_id);
draw_t2ta_station_lifecycles(ax, selected, gap_s, station_color);
draw_t2ta_station_decisions(ax, selected, meta);

% 必须把当前目标—本站的完整事件流交给compute_t2ta_rmse。错联、拒绝、
% 平台缺失和同帧重复假设都是连续确认正确段的正式断点；若在此处先删去这些
% 事件，RMSE函数将看不到断点，并可能把中断前后的正确样本错误拼成一段。
% compute_t2ta_rmse内部优先使用decision_outcome和effective_*最终结算字段，
% 仅在旧日志缺少这些字段时才回退status/association_confirmed。
outcomes = arrayfun(@t2ta_display_outcome, selected, ...
    'UniformOutput', false);
rmse_options = struct('max_gap_s', gap_s);
rmse_result = compute_t2ta_rmse(selected, gt, target_id, rmse_options);
render_t2ta_station_rmse(ax, rmse_result);

confirmed_correct = sum(strcmp(outcomes, 'confirmed_correct'));
confirmed_wrong = sum(strcmp(outcomes, 'confirmed_wrong'));
event_count = numel(selected);
confirmed_ratio = 100 * confirmed_correct / max(1, event_count);
if rmse_result.available && rmse_result.valid_count > 0
    rmse_line = sprintf('总体RMSE %.1f m/%d帧', ...
        rmse_result.total_rmse_m, rmse_result.valid_count);
else
    rmse_line = '总体RMSE 不可用';
end
stats_text = sprintf( ...
    '涉及事件 %d\n确认正确 %d\n确认错联 %d\n确认正确/涉及事件 %.1f%%\n%s', ...
    event_count, confirmed_correct, confirmed_wrong, ...
    confirmed_ratio, rmse_line);
text(ax, max_time, 3.52, stats_text, ...
    'HorizontalAlignment', 'right', 'VerticalAlignment', 'top', ...
    'FontSize', 8, 'FontWeight', 'bold', ...
    'Color', [0.10 0.35 0.65], ...
    'BackgroundColor', [0.94 0.97 1.00], ...
    'EdgeColor', [0.55 0.72 0.88], 'Margin', 4, ...
    'Clipping', 'on', 'HitTest', 'off', ...
    'Tag', 'T2TAStationStats');

[window_m, window_n] = resolve_t2ta_window_rule(meta);
title(ax, sprintf('GR%d：物理目标 T%d 单站关联过程（M/N=%d/%d）', ...
    station_id, target_id, window_m, window_n), 'FontWeight', 'bold');
hold(ax, 'off');
configure_t2ta_station_axis(ax, max_time);
end

function configure_t2ta_station_axis(ax, max_time)
% CONFIGURE_T2TA_STATION_AXIS 统一设置单站三层时间线的坐标语义和范围。
%
% 输入：
%   ax       - 已完成绘制的单站UIAxes；
%   max_time - 全周期到达时间上限，单位s。
%
% 输出：
%   无。函数固定三层中文标签和纵轴范围，横轴暂设为全周期；随后由本页滑块
%   将XLim调整到30 s窗口。max_time异常或非正时使用1 s安全上限。
safe_max_time = max_time;
if ~isnumeric(safe_max_time) || ~isscalar(safe_max_time) || ...
        ~isfinite(safe_max_time) || safe_max_time <= 0
    safe_max_time = 1;
end
ax.YTick = [1 2 3];
ax.YTickLabel = {'地面雷达跟踪段', '滑窗判定层 (M/N)', ...
    '机载平台跟踪段'};
ylim(ax, [0.45 3.58]);
xlim(ax, [0 safe_max_time]);
xlabel(ax, '数据链报文到达时间（s）', 'FontWeight', 'bold');
ylabel(ax, '单站关联层级', 'FontWeight', 'bold');
end

function draw_t2ta_station_lifecycles(ax, selected, max_gap_s, station_color)
% DRAW_T2TA_STATION_LIFECYCLES 绘制本站数据链航迹与候选/生效平台航迹段。
%
% 输入：
%   ax            - 单站详细坐标轴；
%   selected      - 当前物理目标、当前站的事件数组；
%   max_gap_s     - 允许连接相邻报文的最大到达时间间隔，单位s；
%   station_color - 当前站固定RGB色，用于地面航迹段并保持多站颜色认知。
%
% 输出：
%   无。地面身份按station_track_id分组绘制在y=1；平台身份优先生效ID、
%   建立中回退本帧候选ID，按platform_id分组绘制在y=3。长缺口插入NaN，
%   禁止用一条长线跨越未收到报文的时段。
ground_ids = unique([selected.station_track_id], 'stable');
ground_ids = ground_ids(isfinite(ground_ids) & ground_ids > 0);
for index = 1:numel(ground_ids)
    mask = [selected.station_track_id] == ground_ids(index);
    times = [selected(mask).arrival_time];
    times = times(isfinite(times));
    if isempty(times), continue; end
    [x, y] = segmented_series(times, ones(size(times)), max_gap_s);
    plot(ax, x, y, '.-', 'Color', station_color, ...
        'LineWidth', 4.5, 'MarkerSize', 10, ...
        'HitTest', 'off', 'HandleVisibility', 'off', ...
        'Tag', 'T2TAGroundLifecycle');
    label_y = 0.78 + 0.13 * mod(index - 1, 2);
    text(ax, min(times), label_y, ...
        sprintf('GR%d/G%d', selected(1).station_id, ground_ids(index)), ...
        'Color', station_color, 'FontWeight', 'bold', 'FontSize', 8, ...
        'HorizontalAlignment', 'left', 'Clipping', 'on', ...
        'HitTest', 'off', 'Tag', 'T2TAGroundLifecycleLabel');
end

platform_ids = arrayfun(@t2ta_effective_platform_id, selected);
unique_platform_ids = unique(platform_ids, 'stable');
unique_platform_ids = unique_platform_ids( ...
    isfinite(unique_platform_ids) & unique_platform_ids > 0);
platform_color = [0.16 0.45 0.80];
for index = 1:numel(unique_platform_ids)
    mask = platform_ids == unique_platform_ids(index);
    times = [selected(mask).arrival_time];
    times = times(isfinite(times));
    if isempty(times), continue; end
    [x, y] = segmented_series(times, 3 * ones(size(times)), max_gap_s);
    plot(ax, x, y, '.-', 'Color', platform_color, ...
        'LineWidth', 4.5, 'MarkerSize', 10, ...
        'HitTest', 'off', 'HandleVisibility', 'off', ...
        'Tag', 'T2TAPlatformLifecycle');
    label_y = 3.12 + 0.13 * mod(index - 1, 2);
    text(ax, min(times), label_y, sprintf('P%d', unique_platform_ids(index)), ...
        'Color', platform_color, 'FontWeight', 'bold', 'FontSize', 8, ...
        'HorizontalAlignment', 'left', 'Clipping', 'on', ...
        'HitTest', 'off', 'Tag', 'T2TAPlatformLifecycleLabel');
end
end

function draw_t2ta_station_decisions(ax, selected, meta)
% DRAW_T2TA_STATION_DECISIONS 绘制每个实际到达报文的M/N状态和关联连线。
%
% 输入：
%   ax       - 单站详细坐标轴；
%   selected - 当前目标、当前站事件，按到达时刻稳定排序；
%   meta     - 日志元数据，用于补充M/N窗口长度。
%
% 输出：
%   无。每个事件在y=2绘制一个互斥状态标记；有平台候选的事件用虚线贯穿
%   地面—判定—平台三层，拒绝事件只连接到判定层。窗口内容使用日志中的
%   `window_str`原样显示，并附加“命中数/N”。文本恢复为横向阅读，同时按
%   事件序号交替放在判定点上方和下方，复现旧单站界面的错层布局，并降低
%   四站1 Hz条件下相邻窗口文字直接重叠的概率。
for event_index = 1:numel(selected)
    event = selected(event_index);
    event_time = event.arrival_time;
    if ~isnumeric(event_time) || ~isscalar(event_time) || ~isfinite(event_time)
        continue;
    end
    outcome = t2ta_display_outcome(event);
    [color, marker, marker_face, vertical_top] = ...
        t2ta_detail_decision_style(outcome);
    plot(ax, [event_time event_time], [1.14 vertical_top], '--', ...
        'Color', color, 'LineWidth', 1.0, ...
        'HitTest', 'off', 'HandleVisibility', 'off', ...
        'Tag', 'T2TADecisionConnector');
    plot(ax, event_time, 2, marker, 'Color', color, ...
        'MarkerFaceColor', marker_face, 'MarkerSize', 6.5, ...
        'LineWidth', 1.4, 'HitTest', 'off', ...
        'HandleVisibility', 'off', 'Tag', 'T2TADecisionMarker');
    if mod(event_index, 2) == 1
        annotation_y = 2.20;
    else
        annotation_y = 1.80;
    end
    text(ax, event_time, annotation_y, t2ta_window_annotation(event, meta), ...
        'Rotation', 0, 'HorizontalAlignment', 'center', ...
        'VerticalAlignment', 'middle', 'FontSize', 7, ...
        'Color', color, 'Interpreter', 'none', 'Clipping', 'on', ...
        'HitTest', 'off', 'Tag', 'T2TAWindowAnnotation');
end
end

function [color, marker, marker_face, vertical_top] = ...
        t2ta_detail_decision_style(outcome)
% T2TA_DETAIL_DECISION_STYLE 将互斥判决类别映射为单站页图形样式。
%
% 输入：
%   outcome - t2ta_display_outcome返回的类别字符向量。
%
% 输出：
%   color/marker/marker_face - MATLAB RGB、点型及填充色；
%   vertical_top             - 关联虚线纵向终点。存在平台候选时为2.86，
%                              拒绝/不可评估时为1.92，避免暗示成功连到平台。
%
% 样式沿用精简宏观页语义：绿=在线确认，橙=启动期正确，红叉=所有错联，
% 灰色空心圆=所有门限拒绝。底层日志仍区分建立中/确认错联、应关联但拒绝/
% 正确拒绝以及确认真值未知；本函数只合并逐站页的显示符号。
switch outcome
    case 'confirmed_correct'
        color = [0.16 0.72 0.25]; marker = 'o';
        marker_face = color; vertical_top = 2.86;
    case 'establishing_correct'
        color = [0.92 0.52 0.08]; marker = 'o';
        marker_face = color; vertical_top = 2.86;
    case 'confirmed_wrong'
        color = [0.88 0.12 0.10]; marker = 'x';
        marker_face = 'none'; vertical_top = 2.86;
    case 'establishing_wrong'
        color = [0.88 0.12 0.10]; marker = 'x';
        marker_face = 'none'; vertical_top = 2.86;
    case 'rejected_expected'
        color = [0.42 0.42 0.42]; marker = 'o';
        marker_face = 'none'; vertical_top = 1.92;
    case 'correct_rejection'
        color = [0.42 0.42 0.42]; marker = 'o';
        marker_face = 'none'; vertical_top = 1.92;
    case 'confirmed_unknown'
        color = [0.16 0.72 0.25]; marker = 'o';
        marker_face = color; vertical_top = 2.86;
    otherwise
        color = [0.55 0.55 0.55]; marker = '.';
        marker_face = 'none'; vertical_top = 1.92;
end
end

function annotation = t2ta_window_annotation(event, meta)
% T2TA_WINDOW_ANNOTATION 构造单帧M/N滑窗的紧凑可视文本。
%
% 输入：
%   event - 单条规范化微观事件，可能含window_str/window_hits；
%   meta  - 日志元数据，可能含window_n。
%
% 输出：
%   annotation - 字符向量，优先保留真实窗口序列，例如
%                `[✅❌✅] 2/3`；旧日志缺window_str时退化为`命中2/3`。
%                为适应1 Hz横排错层展示，仅压缩窗口字符串中的空白，不改变
%                命中/未命中顺序；非法命中数按0显示，但不反向修改日志。
[~, window_n] = resolve_t2ta_window_rule(meta);
hits = 0;
if isnumeric(event.window_hits) && isscalar(event.window_hits) && ...
        isfinite(event.window_hits)
    hits = max(0, round(double(event.window_hits)));
end
window_text = text_value(event.window_str, '');
if isempty(strtrim(window_text))
    annotation = sprintf('命中%d/%d', hits, window_n);
else
    window_text = regexprep(window_text, '\s+', '');
    % 在线日志中的历史文本“[无记录]”实际表示当前复合成员没有可回填的关联
    % 账本条目，并不表示本秒没有数据链报文或地面航迹。离线界面改用更准确的
    % “无关联窗”，仅修正展示措辞，不改写原始日志和在线状态机。
    if strcmp(window_text, '[无记录]')
        window_text = '[无关联窗]';
    end
    annotation = sprintf('%s  %d/%d', window_text, hits, window_n);
end
end

function [window_m, window_n] = resolve_t2ta_window_rule(meta)
% RESOLVE_T2TA_WINDOW_RULE 读取日志声明的M/N参数并提供旧日志回退值。
%
% 输入：
%   meta - 可空标量struct。
%
% 输出：
%   window_m/window_n - 正整数确认门限和窗口长度。字段缺失或非法时按项目
%                       正式默认2/3回退；若M>N则将M截断到N以保证可显示。
window_m = 2;
window_n = 3;
if isstruct(meta) && isscalar(meta)
    if isfield(meta, 'window_n') && isnumeric(meta.window_n) && ...
            isscalar(meta.window_n) && isfinite(meta.window_n) && ...
            meta.window_n >= 1
        window_n = round(double(meta.window_n));
    end
    if isfield(meta, 'window_m') && isnumeric(meta.window_m) && ...
            isscalar(meta.window_m) && isfinite(meta.window_m) && ...
            meta.window_m >= 1
        window_m = round(double(meta.window_m));
    end
end
window_m = min(window_m, window_n);
end

function render_t2ta_station_rmse(ax, rmse_result)
% RENDER_T2TA_STATION_RMSE 绘制确认正确事件的单帧误差和连续阶段RMSE。
%
% 输入：
%   ax          - 单站三层时间线坐标轴；
%   rmse_result - compute_t2ta_rmse返回结果。样本位置误差单位m，时间字段
%                 使用报文到达时刻以便与判定层对齐。
%
% 输出：
%   无。每个有效样本在地面层上方标出单帧三维位置误差；同一站级批号、
%   同一平台批号且连续确认正确的样本段在判定层上方以蓝色双端线标出平均
%   RMSE。少于2个样本的段只保留单帧误差，不宣称“阶段平均”。
if ~isstruct(rmse_result) || ~isfield(rmse_result, 'available') || ...
        ~rmse_result.available || isempty(rmse_result.samples)
    return;
end
samples = rmse_result.samples;
for index = 1:numel(samples)
    sample = samples(index);
    if ~isfinite(sample.arrival_time) || ~isfinite(sample.position_error_m)
        continue;
    end
    label_y = 1.28 + 0.17 * mod(index - 1, 2);
    text(ax, sample.arrival_time, label_y, ...
        sprintf('%.1fm', sample.position_error_m), ...
        'HorizontalAlignment', 'center', 'VerticalAlignment', 'middle', ...
        'FontSize', 7, 'FontWeight', 'bold', ...
        'Color', [0.62 0.43 0.00], ...
        'BackgroundColor', [1.00 0.98 0.86], ...
        'EdgeColor', [0.88 0.68 0.10], 'Margin', 1, ...
        'Clipping', 'on', 'HitTest', 'off', ...
        'Tag', 'T2TAFramePositionError');
end

segments = rmse_result.segments;
for index = 1:numel(segments)
    segment = segments(index);
    if segment.sample_count < 2 || ...
            ~isfinite(segment.start_arrival_time) || ...
            ~isfinite(segment.end_arrival_time) || ~isfinite(segment.rmse_m)
        continue;
    end
    x_start = segment.start_arrival_time;
    x_end = segment.end_arrival_time;
    x_center = mean([x_start x_end]);
    plot(ax, [x_start x_end], [2.72 2.72], '-', ...
        'Color', [0.18 0.38 0.78], 'LineWidth', 1.4, ...
        'HitTest', 'off', 'HandleVisibility', 'off', ...
        'Tag', 'T2TAStageRmseSpan');
    plot(ax, x_start, 2.72, '<', 'Color', [0.18 0.38 0.78], ...
        'MarkerFaceColor', [0.18 0.38 0.78], 'MarkerSize', 4, ...
        'HitTest', 'off', 'HandleVisibility', 'off');
    plot(ax, x_end, 2.72, '>', 'Color', [0.18 0.38 0.78], ...
        'MarkerFaceColor', [0.18 0.38 0.78], 'MarkerSize', 4, ...
        'HitTest', 'off', 'HandleVisibility', 'off');
    text(ax, x_center, 2.79, ...
        sprintf('阶段RMSE %.1fm（%d帧）', ...
        segment.rmse_m, segment.sample_count), ...
        'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom', ...
        'FontSize', 8, 'FontWeight', 'bold', ...
        'Color', [0.10 0.30 0.68], ...
        'BackgroundColor', [0.93 0.96 1.00], ...
        'EdgeColor', [0.50 0.68 0.88], 'Margin', 2, ...
        'Clipping', 'on', 'HitTest', 'off', 'Tag', 'T2TAStageRmseLabel');
end
end

function configure_t2ta_detail_slider(slider, label, ax, selected, ...
        max_time, window_s)
% CONFIGURE_T2TA_DETAIL_SLIDER 为新选目标初始化当前单站页的时间视窗。
%
% 输入：
%   slider/label/ax - 当前站页的滑块、时间文字和坐标轴句柄；
%   selected        - 当前目标在当前站的事件，可为空；
%   max_time        - 全周期到达时间上限，单位s；
%   window_s        - 固定可见窗口宽度，单位s。
%
% 输出：
%   无。全周期长于窗口时启用滑块，并将初始起点放在本站首个事件前约2 s；
%   全周期不超过窗口时禁用滑块并显示完整周期。函数不会触发关联重算。
if ~isgraphics(slider) || ~isgraphics(label) || ~isgraphics(ax)
    return;
end
max_start = max(0, max_time - window_s);
if max_start > 0
    slider.Enable = 'on';
    slider.Limits = [0 max_start];
    slider.MajorTicks = detail_slider_ticks(max_start);
else
    slider.Value = 0;
    slider.Limits = [0 1];
    slider.MajorTicks = [];
    slider.Enable = 'off';
end

start_time = 0;
if ~isempty(selected)
    event_times = [selected.arrival_time];
    event_times = event_times(isfinite(event_times));
    if ~isempty(event_times)
        start_time = max(0, min(event_times) - 2);
    end
end
start_time = min(start_time, max_start);
if max_start > 0, slider.Value = start_time; end
update_t2ta_detail_time_window(ax, label, start_time, window_s, max_time);
end

function update_t2ta_detail_time_window(ax, label, requested_start, ...
        window_s, max_time)
% UPDATE_T2TA_DETAIL_TIME_WINDOW 响应滑块并更新单站页的固定宽度可见区间。
%
% 输入：
%   ax/label        - 当前站页坐标轴及窗口范围文字标签；
%   requested_start - 滑块请求的窗口起点，单位s；
%   window_s        - 固定窗口宽度，单位s；
%   max_time        - 全周期到达时间上限，单位s。
%
% 输出：
%   无。起点被限制在`[0,max_time-window_s]`，末端不越过全周期。函数同时
%   把右上角统计框锚定到当前可见区右侧，避免滑动后统计框留在屏幕之外。
if ~isgraphics(ax) || ~isgraphics(label)
    return;
end
safe_max_time = max(1, double(max_time));
safe_window_s = min(max(1, double(window_s)), safe_max_time);
max_start = max(0, safe_max_time - safe_window_s);
start_time = min(max(0, double(requested_start)), max_start);
end_time = min(safe_max_time, start_time + safe_window_s);
if end_time <= start_time
    end_time = start_time + 1;
end
xlim(ax, [start_time end_time]);
label.Text = sprintf('显示时间：%.1f～%.1f s（窗口%.0f s）', ...
    start_time, end_time, safe_window_s);

stats = findall(ax, 'Tag', 'T2TAStationStats');
for index = 1:numel(stats)
    position = stats(index).Position;
    position(1) = end_time - 0.015 * (end_time - start_time);
    stats(index).Position = position;
end
end

function update_t2ta_3d_button(table_handle, button_handle)
% UPDATE_T2TA_3D_BUTTON 根据目标复选状态控制三维按钮可用性。
%
% 输入为目标UITable和三维按钮句柄；输出为空。第1列至少一个true时启用按钮，
% 否则禁用。函数只读复选状态，不改变用户选择。
if any(cell2mat(table_handle.Data(:, 1)))
    button_handle.Enable = 'on';
else
    button_handle.Enable = 'off';
end
end

function open_t2ta_3d_from_table(table_handle, logs, gt, sim_config, meta, ...
        spatial_file, station_ids, station_colors, parent_fig)
% OPEN_T2TA_3D_FROM_TABLE 读取目标多选并打开带分站筛选的三维诊断窗口。
%
% 输入为目标表、规范化日志、真值/配置、日志元数据、空间日志路径、站号颜色及
% 父窗口；元数据用于按每站正式发送周期切断不连续的三维航迹段。
% 输出为空。未选择目标时返回，超过20目标时提示拥挤但不截断选择，然后交由
% open_t2ta_3d_viewer惰性加载空间日志。
selected = cell2mat(table_handle.Data(:, 1));
target_ids = table_handle.UserData(selected);
if isempty(target_ids), return; end
if numel(target_ids) > 20
    uialert(parent_fig, '一次选择超过20个目标，三维图可能较拥挤。', ...
        '显示提示', 'Icon', 'warning');
end
open_t2ta_3d_viewer(target_ids, logs, gt, sim_config, meta, spatial_file, ...
    station_ids, station_colors, parent_fig);
end

function open_t2ta_3d_viewer(target_ids, logs, gt, sim_config, meta, ...
        spatial_file, station_ids, station_colors, parent_fig)
% OPEN_T2TA_3D_VIEWER 重建多目标、平台和可逐站开关的数据链关联三维场景。
%
% 输入为已选目标、微观日志、真值、配置、日志元数据、空间日志路径、站号颜色
% 和父窗口；元数据提供逐站报文周期，用于禁止跨缺包区间连接地面航迹。
% 输出为空并创建新的uifigure。地面航迹点直接来自微观事件
% `ground_pos_ecef`，按(站号、本站批号、地面侧真值)分组；平台轨迹和载机
% 轨迹来自1 Hz空间快照。每条错联事件同时绘制地面端、平台端及两端连接线；
% 平台历史位置缺失或候选平台与最终生效平台不一致时，按生效平台批号和事件
% 采样时刻从空间快照补取端点。错联目标真值自动补充但不改变主目标选择。
% 真值与平台航迹在右侧分别建立父级和逐航迹子级复选框；每个平台批号下面
% 另有默认关闭的“分段展示真值”，开启后以平台侧真值颜色替代统一批号色并在
% 每段起点标明P→T。错联关系按“站级批号→平台批号”的连续时段建立第三棵
% 树，每段下面另有默认关闭的“展示完整雷达站航迹”选项。每个选项仅改变
% 对应离线图元的Visible属性。
% 空间文件只在用户点击按钮后加载，文件缺失或schema不兼容时在父窗口提示，
% 不使主分析窗口崩溃。
if ~exist(spatial_file, 'file')
    uialert(parent_fig, sprintf('未找到三维空间日志:\n%s', spatial_file), ...
        '缺少数据');
    return;
end
dialog = uiprogressdlg(parent_fig, 'Title', '三维空间重建', ...
    'Message', '正在读取空间快照...', 'Indeterminate', 'on');
cleanup = onCleanup(@() close_progress_dialog(dialog));
data = load(spatial_file, 't2tf_3d_spatial_log');
if ~isfield(data, 't2tf_3d_spatial_log') || ...
        ~validate_spatial_log(data.t2tf_3d_spatial_log)
    uialert(parent_fig, '三维空间日志结构不兼容。', '数据错误');
    return;
end
spatial = data.t2tf_3d_spatial_log;
snapshots = spatial.snapshots;
ref_lla = sim_config.ref_lla;
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
% 三维诊断与二维物理目标页采用完全相同的“双侧涉及”口径。一个错联事件
% 即使地面侧不属于所选目标，只要当帧或最终平台侧属于所选目标，也必须进入
% 空间诊断；布尔掩码只选择原始事件一次，不会在同一窗口中复制事件。
selected_mask = arrayfun(@(event) ...
    t2ta_event_involves_any_target(event, target_ids), logs);
selected_logs = logs(selected_mask);
wrong_mask = arrayfun(@(event) any(strcmp(t2ta_display_outcome(event), ...
    {'establishing_wrong', 'confirmed_wrong'})), selected_logs);
wrong_logs = selected_logs(wrong_mask);

% “目标页事件归属”和“雷达站航迹线归属”必须分开处理。前者采用双侧涉及，
% 使T4地面航迹错占T3平台航迹时，T3页仍能看到这次错联；但后者只能绘制
% 地面侧true_id真正属于用户所选目标的点。否则T4的整条地面航迹会以GRx颜色
% 混入T3航迹，看起来像雷达站长期维护了两条T3航迹。被排除的另一侧地面点
% 仍保留在wrong_logs中，以红叉表达错联位置，不丢失诊断信息。
direct_ground_mask = ismember([selected_logs.true_id], target_ids);
direct_ground_logs = selected_logs(direct_ground_mask);

% 错联双方中未被用户主动选择的真值目标作为辅助真值轨迹补充显示。这里同时
% 收集地面侧、当帧平台侧和最终平台侧，而不是只看platform_true_id；因此
% “T4地面航迹错占T3平台航迹”在选择T3时仍能补出T4真值轨迹。
culprit_ids = resolve_t2ta_physical_target_ids(wrong_logs);
culprit_ids = setdiff(culprit_ids, target_ids);
% 确认关系的最终生效平台可能不同于本帧候选platform_id。两类批号都进入平台
% 航迹集合，确保错联连接线的平台端始终有对应的完整平台轨迹可供核对。
platform_ids = unique([[selected_logs.platform_id], ...
    [selected_logs.effective_platform_id]]);
platform_ids = platform_ids(platform_ids > 0);
close_progress_dialog(dialog);

fig = uifigure('Name', sprintf('T2TA三维诊断（%d个目标）', numel(target_ids)), ...
    'Position', [70 50 1580 900], 'Color', 'w');
% 错联关系标签同时包含两侧批号、真值、时段和帧数。右栏固定加宽，避免旧版
% 245 px宽度把关键身份截断；三维绘图区仍使用剩余自适应宽度。
layout = uigridlayout(fig, [1 2], 'ColumnWidth', {'1x', 420}, ...
    'Padding', [8 8 8 8]);
% 三维诊断不能沿用`axis equal`。本场景水平覆盖范围通常达到数十至数百千米，
% 而目标高度变化只有数千米；强制三个方向“每米等长”会把高度绘图区压成一条
% 很薄的带状区域，用户稍作旋转或放大就容易把航迹移出可见区域。此处先保持
% 自动比例，待全部图元完成后由configure_t2ta_3d_axes统一设置显示盒比例和余量。
ax = uiaxes(layout, 'Tag', 'T2TA3DDiagnosticAxis');
hold(ax, 'on'); grid(ax, 'on'); view(ax, 3);
panel = uipanel(layout, 'Title', '三维显示筛选', 'FontWeight', 'bold');

station_handles = repmat({gobjects(0)}, 1, numel(station_ids));
station_batch_ids = repmat({zeros(1, 0)}, 1, numel(station_ids));
radar_handles = repmat({gobjects(0)}, 1, numel(station_ids));
track_group_template = struct('id', NaN, 'role', '', 'label', '', ...
    'color', [0 0 0], 'handles', gobjects(0, 1));
platform_group_template = struct('id', NaN, 'role', '', 'label', '', ...
    'color', [0 0 0], 'handles', gobjects(0, 1), ...
    'truth_ids', zeros(1, 0), ...
    'truth_segment_handles', gobjects(0, 1));
truth_groups = repmat(track_group_template, 0, 1);
platform_groups = repmat(platform_group_template, 0, 1);
all_truth_ids = [target_ids(:)' culprit_ids(:)'];
target_colors = zeros(numel(all_truth_ids), 3);
for truth_color_index = 1:numel(all_truth_ids)
    target_colors(truth_color_index, :) = ...
        resolve_t2ta_truth_identity_color(all_truth_ids(truth_color_index));
end
% 平台航迹不再统一使用黑色。颜色按当前窗口内升序平台批号确定，采用黄金分割
% 色相步进，确保相邻P批号不会落在视觉上相近的颜色区域；虚线仍保留“平台
% 航迹”这一线型语义，颜色只负责区分不同平台批号。
platform_colors = resolve_t2ta_platform_colors(platform_ids);

for truth_index = 1:numel(all_truth_ids)
    target_id = all_truth_ids(truth_index);
    gt_index = find([gt.target_info.id] == target_id, 1);
    if isempty(gt_index), continue; end
    ecef = extract_truth_ecef(gt.target_traj(gt_index));
    enu = ecef_to_enu_matrix(ecef, ref_ecef, ref_lla);
    if isempty(enu), continue; end
    if ismember(target_id, target_ids)
        style = '-'; width = 2.5; prefix = '主目标真值';
    else
        style = '--'; width = 1.6; prefix = '被错联目标真值';
    end
    truth_line = plot3(ax, enu(:, 1), enu(:, 2), enu(:, 3), ...
        style, 'Color', target_colors(truth_index, :), 'LineWidth', width, ...
        'DisplayName', sprintf('%sT%d', prefix, target_id), ...
        'Tag', 'T2TA3DTruthTrack', ...
        'UserData', struct('track_id', target_id, 'role', prefix));
    % 真值轨迹不属于雷达站批号体系，但必须明确其物理起始方向。主目标与被错联
    % 目标均在首个有效真值点标注“T编号 起点”，并跟随“显示真实航迹”复选框。
    start_handles = plot_t2ta_3d_start_annotation(ax, enu(1, :), ...
        sprintf('T%d 起点', target_id), target_colors(truth_index, :), 'o', ...
        'T2TA3DTruthStart', 'T2TA3DTruthStartLabel');
    truth_groups(end + 1, 1) = struct('id', target_id, ...
        'role', prefix, 'label', sprintf('%s T%d', prefix, target_id), ...
        'color', target_colors(truth_index, :), ...
        'handles', [truth_line; start_handles(:)]); %#ok<AGROW>
end

spatial_gap_s = resolve_t2ta_spatial_gap(snapshots);
for platform_index = 1:numel(platform_ids)
    platform_id = platform_ids(platform_index);
    [ecef, platform_times] = extract_spatial_track(snapshots, 'platform_tracks', ...
        platform_id, NaN);
    enu = ecef_to_enu_matrix(ecef, ref_ecef, ref_lla);
    if isempty(enu), continue; end
    [platform_truth_series, platform_truth_ids] = ...
        resolve_t2ta_platform_truth_series( ...
        snapshots, platform_id, logs, platform_times);
    platform_truth_text = format_t2ta_relation_truth_ids( ...
        platform_truth_ids);
    platform_label = sprintf('平台航迹 P%d（真值%s）', ...
        platform_id, platform_truth_text);
    [east, north, up] = segmented_t2ta_3d_series( ...
        platform_times, enu, spatial_gap_s);
    platform_color = platform_colors(platform_index, :);
    platform_line = plot3(ax, east, north, up, ...
        '--', 'Color', platform_color, 'LineWidth', 1.9, 'DisplayName', ...
        platform_label, ...
        'Tag', 'T2TA3DPlatformTrack', ...
        'UserData', struct('track_id', platform_id, ...
        'role', '平台航迹', 'truth_ids', platform_truth_ids));
    platform_group_handles = platform_line;

    % 每个连续平台航迹段都拥有独立起点。如果同一物理目标中断后分配了P54、
    % P83两个批号，两个platform_id分别进入循环并各自标注；即使同一批号中间
    % 消失后重新出现，也会在重现段首再次标注，绝不跨中断只标一次。
    segment_start_indices = t2ta_3d_segment_start_indices( ...
        platform_times, spatial_gap_s);
    for start_index = segment_start_indices(:)'
        start_handles = plot_t2ta_3d_start_annotation(ax, ...
            enu(start_index, :), ...
            sprintf('P%d（%s）起点', platform_id, platform_truth_text), ...
            platform_color, 's', ...
            'T2TA3DPlatformStart', 'T2TA3DPlatformStartLabel');
        platform_group_handles = [platform_group_handles; ...
            start_handles(:)]; %#ok<AGROW>
    end
    platform_truth_segment_handles = ...
        draw_t2ta_3d_platform_truth_segments(ax, platform_id, ...
        platform_times, enu, platform_truth_series, spatial_gap_s);
    platform_groups(end + 1, 1) = struct( ...
        'id', platform_id, 'role', '平台航迹', ...
        'label', platform_label, ...
        'color', platform_color, ...
        'handles', platform_group_handles, ...
        'truth_ids', platform_truth_ids, ...
        'truth_segment_handles', ...
        platform_truth_segment_handles); %#ok<AGROW>
end

for station_index = 1:numel(station_ids)
    station_logs = direct_ground_logs([direct_ground_logs.station_id] == ...
        station_ids(station_index));
    if ~isempty(station_logs)
        % 多目标同时查看时，同一本站批号可能在不同时间被离线真值探针标为不同
        % 目标。加入地面侧true_id作为绘图分组字段，禁止跨目标身份连接。
        member_identity = [[station_logs.station_track_id]', ...
            [station_logs.true_id]'];
        member_identity = unique(member_identity, 'rows', 'stable');
        station_batch_ids{station_index} = unique( ...
            round(member_identity(:, 1))', 'sorted');
        gap_s = t2ta_station_gap(meta, station_ids(station_index));
        for identity_index = 1:size(member_identity, 1)
            member_id = member_identity(identity_index, 1);
            member_true_id = member_identity(identity_index, 2);
            member = station_logs( ...
                [station_logs.station_track_id] == member_id & ...
                [station_logs.true_id] == member_true_id);
            valid = arrayfun(@(event) all(isfinite(event.ground_pos_ecef)), member);
            member = member(valid);
            if isempty(member), continue; end
            sample_times = [member.sample_time];
            valid_time = isfinite(sample_times);
            member = member(valid_time);
            sample_times = sample_times(valid_time);
            if isempty(member), continue; end
            [sample_times, order] = sort(sample_times);
            member = member(order);
            % 同一报文帧可能为一个地面成员留下多个平台假设事件；其地面位置完全
            % 相同，只保留一个点，避免零长度重复线段和过密标记。
            [sample_times, unique_index] = unique(sample_times, 'stable');
            member = member(unique_index);
            ecef = reshape([member.ground_pos_ecef], 3, [])';
            enu = ecef_to_enu_matrix(ecef, ref_ecef, ref_lla);
            [east, north, up] = segmented_t2ta_3d_series( ...
                sample_times, enu, gap_s);
            identity = struct('station_id', station_ids(station_index), ...
                'station_track_id', member_id, 'true_id', member_true_id);
            handle = plot3(ax, east, north, up, '.-', ...
                'Color', station_colors(station_index, :), ...
                'LineWidth', 2.1, 'MarkerSize', 8, 'HandleVisibility', 'off', ...
                'Tag', 'T2TA3DGroundTrack', 'UserData', identity);
            station_handles{station_index}(end + 1) = handle;
        end
    end
    plot(ax, NaN, NaN, '-', 'Color', station_colors(station_index, :), ...
        'LineWidth', 2.5, 'DisplayName', sprintf('GR%d数据链航迹', ...
        station_ids(station_index)));
end

% 错联展示以“站级复合批号→平台批号→连续时间段”为子目录单位。每段独立
% 创建地面/平台上下文轨迹、逐帧两端标记和连接线；默认显隐稍后由筛选树设置。
wrong_groups = create_t2ta_3d_wrong_relation_groups(ax, wrong_logs, logs, ...
    snapshots, ref_ecef, ref_lla, meta, station_ids, station_colors, ...
    platform_ids, platform_colors);

ownship = extract_spatial_ownship(snapshots);
ownship_enu = ecef_to_enu_matrix(ownship, ref_ecef, ref_lla);
if ~isempty(ownship_enu)
    plot3(ax, ownship_enu(:, 1), ownship_enu(:, 2), ownship_enu(:, 3), ...
        '-', 'Color', [0.35 0.35 0.35], 'LineWidth', 1.2, ...
        'DisplayName', '载机轨迹');
    plot_t2ta_3d_start_annotation(ax, ownship_enu(1, :), ...
        '载机起点', [0.20 0.20 0.20], 'd', ...
        'T2TA3DOwnshipStart', 'T2TA3DOwnshipStartLabel');
end

if isfield(sim_config, 'ground_radars') && isstruct(sim_config.ground_radars)
    for radar_index = 1:numel(sim_config.ground_radars)
        radar = sim_config.ground_radars(radar_index);
        station_index = find(station_ids == radar.id, 1);
        if isempty(station_index), continue; end
        ecef = wgs84_to_ecef(radar.pos_lla(1), radar.pos_lla(2), radar.pos_lla(3));
        enu = ecef_to_enu_matrix(ecef, ref_ecef, ref_lla);
        radar_handles{station_index} = plot3(ax, enu(1), enu(2), enu(3), ...
            '^', 'MarkerFaceColor', station_colors(station_index, :), ...
            'MarkerEdgeColor', 'k', 'MarkerSize', 11, 'HandleVisibility', 'off');
    end
end

% 筛选区在全部图元完成构建后再确定行数。每条平台航迹另占一行真值分段选项；
% 每个错联段及其完整站级航迹选项各占一行。内容超出面板时使用MATLAB原生
% 连续滚动，不压缩或分页。
control_row_count = numel(station_ids) + numel(truth_groups) + ...
    2 * numel(platform_groups) + 2 * numel(wrong_groups) + 5;
row_heights = repmat({28}, 1, control_row_count);
row_heights{end} = 92;
controls = uigridlayout(panel, [control_row_count, 3], ...
    'ColumnWidth', {18, 18, '1x'}, 'RowHeight', row_heights, ...
    'Padding', [8 8 8 8], 'RowSpacing', 2, 'ColumnSpacing', 2, ...
    'Scrollable', 'on', 'Tag', 'T2TA3DFilterControls');
control_row = 0;
for station_index = 1:numel(station_ids)
    control_row = control_row + 1;
    station_text = format_t2ta_station_track_checkbox( ...
        station_ids(station_index), station_batch_ids{station_index});
    box = uicheckbox(controls, 'Text', station_text, 'Tooltip', station_text, ...
        'Value', true, ...
        'FontColor', station_colors(station_index, :));
    box.Layout.Row = control_row;
    box.Layout.Column = [1 3];
    box.ValueChangedFcn = @(src, event) set_graphics_visible( ...
        station_handles{station_index}, src.Value);
end
[truth_box, truth_child_boxes, control_row] = ...
    create_t2ta_3d_track_tree(controls, control_row, ...
    '显示真实航迹', '条', 'T2TA3DTruthParent', ...
    'T2TA3DTruthChild', truth_groups, true);
[platform_box, platform_child_boxes, platform_truth_segment_boxes, ...
    control_row] = create_t2ta_3d_platform_track_tree( ...
    controls, control_row, platform_groups, true);

% 父子复选框由匿名回调持续持有；显式保留子句柄变量，避免MATLAB在某些
% UI版本中提前回收未由其他控件属性直接引用的句柄数组。
setappdata(fig, 'T2TA3DTruthChildBoxes', truth_child_boxes);
setappdata(fig, 'T2TA3DPlatformChildBoxes', platform_child_boxes);
setappdata(fig, 'T2TA3DPlatformTruthSegmentBoxes', ...
    platform_truth_segment_boxes);

control_row = control_row + 1;
radar_box = uicheckbox(controls, 'Text', '显示雷达站位置', 'Value', true);
radar_box.Layout.Row = control_row;
radar_box.Layout.Column = [1 3];
radar_box.ValueChangedFcn = @(src, event) set_graphics_visible( ...
    [radar_handles{:}], src.Value);
[wrong_box, wrong_child_boxes, wrong_full_boxes, control_row] = ...
    create_t2ta_3d_wrong_relation_tree(controls, control_row, wrong_groups, ...
    (1:numel(wrong_groups))' == 1);
setappdata(fig, 'T2TA3DWrongRelationChildBoxes', wrong_child_boxes);
setappdata(fig, 'T2TA3DWrongFullGroundBoxes', wrong_full_boxes);
setappdata(fig, 'T2TA3DTrackParentBoxes', ...
    [truth_box; platform_box; wrong_box]);
control_row = control_row + 1;
description_label = uilabel(controls, 'Text', ...
    ['平台航迹下级“分段展示真值”按平台侧真值着色并标注P→T，不使用地面' ...
    '真值。错联子项按“站级批号→平台批号”的连续时间段组织。实线为地面侧，' ...
    '虚线为平台侧；红×、空心方框和浅红连线表示逐帧错联两端。更下级选项' ...
    '可独立补充该站级批号在全部日志中的完整航迹。'], ...
    'WordWrap', 'on', 'FontColor', [0.35 0.35 0.35]);
description_label.Layout.Row = control_row;
description_label.Layout.Column = [1 3];

hold(ax, 'off');
xlabel(ax, '东向 East（m）', 'FontWeight', 'bold');
ylabel(ax, '北向 North（m）', 'FontWeight', 'bold');
zlabel(ax, '高度 Up（m）', 'FontWeight', 'bold');
title(ax, sprintf('T2TA多雷达站三维诊断（%d个目标）', numel(target_ids)), ...
    'FontWeight', 'bold');
configure_t2ta_3d_axes(ax);
% 坐标范围只有在全部航迹、雷达站和起点符号绘制完成后才稳定。此时再根据最终
% 三轴跨度对邻近起点文字做统一错层，避免真值、平台与载机标签堆叠在同一点。
layout_t2ta_3d_start_annotations(ax);
legend(ax, 'Location', 'best');
end

function label = format_t2ta_station_track_checkbox(station_id, batch_ids)
% FORMAT_T2TA_STATION_TRACK_CHECKBOX 生成带实际批号的雷达站航迹开关文字。
%
% 输入station_id为正整数站号，batch_ids为当前已选物理目标在该站实际绘制的
% 本站批号集合；输出单行char，例如“GR3雷达站航迹（批号8）”或
% “GR2雷达站航迹（批号1、4、10）”。批号会取整、过滤非法值并升序去重；
% 空集合明确标为“无相关批号”。函数只组织界面文字，不改变航迹筛选或数据。
batch_ids = unique(round(double(batch_ids(:)')), 'sorted');
batch_ids = batch_ids(isfinite(batch_ids) & batch_ids > 0);
if isempty(batch_ids)
    label = sprintf('GR%d雷达站航迹（无相关批号）', station_id);
    return;
end
batch_text = strjoin(arrayfun(@(value) sprintf('%d', value), batch_ids, ...
    'UniformOutput', false), '、');
label = sprintf('GR%d雷达站航迹（批号%s）', station_id, batch_text);
end

function wrong_groups = create_t2ta_3d_wrong_relation_groups( ...
        ax, wrong_logs, all_logs, snapshots, ref_ecef, ref_lla, meta, ...
        station_ids, station_colors, platform_ids, platform_colors)
% CREATE_T2TA_3D_WRONG_RELATION_GROUPS 按复合批号对和连续时段绘制错联组。
%
% 输入：
%   ax              - T2TA三维诊断UIAxes；
%   wrong_logs      - 仅含建立中或确认错联的规范化微观事件；
%   all_logs        - 本批次全部规范化微观事件，用于恢复涉事站级批号的全寿命；
%   snapshots       - 体系三维空间快照，用于补取生效平台端位置；
%   ref_ecef/ref_lla- ECEF原点(m)及WGS-84参考纬经高(deg/deg/m)；
%   meta            - 微观日志元数据，提供各站数据链周期(s)；
%   station_ids/colors - 全局雷达站ID及其RGB颜色；
%   platform_ids/colors- 当前窗口平台批号及其RGB颜色。
%
% 输出：
%   wrong_groups - 按开始时刻升序的结构数组。每项对应一个连续错联时段，含
%                  稳定组号、标签、错联证据图元以及共享完整站级航迹图元。
%
% 分组、显示与阶段边界：
%   主键固定为(station_id,station_track_id,relation_platform_id)，再按本站
%   报文周期1.5倍切分时间中断。同一帧不会生成子目录；同一批号对中断后重新
%   错联会形成两个带不同时间范围的子项。每组绘制站色实线上下文、平台色
%   虚线上下文、红叉、空心方框和浅红连接线。涉及同一站级复合批号的多个
%   错联段共享一份从all_logs恢复的完整航迹，避免重复绘制加粗。全部图元仅
%   服务离线显示，不修改微观日志、T2TA判决、平台状态或体系融合结果。
group_template = struct('id', NaN, 'role', '错联关系', 'label', '', ...
    'color', [0.78 0.06 0.10], 'handles', gobjects(0, 1), ...
    'station_id', NaN, 'station_track_id', NaN, 'platform_id', NaN, ...
    'ground_true_ids', zeros(1, 0), 'platform_true_ids', zeros(1, 0), ...
    'start_time', NaN, 'end_time', NaN, 'event_count', 0, ...
    'full_ground_key', '', 'full_ground_label', '', ...
    'full_ground_handles', gobjects(0, 1));
wrong_groups = repmat(group_template, 0, 1);
if isempty(wrong_logs)
    return;
end

% 平台端回退查找按平台ID预缓存完整空间轨迹，避免每个错联事件重复遍历全部
% 快照。缓存只加速展示重建，仍沿用旧版“按事件时刻取最近平台快照”的口径。
platform_ecef_cache = cell(1, numel(platform_ids));
platform_time_cache = cell(1, numel(platform_ids));
for platform_index = 1:numel(platform_ids)
    [platform_ecef_cache{platform_index}, ...
        platform_time_cache{platform_index}] = extract_spatial_track( ...
        snapshots, 'platform_tracks', platform_ids(platform_index), NaN);
end

record_template = struct('station_id', NaN, 'station_track_id', NaN, ...
    'ground_true_id', NaN, 'platform_id', NaN, ...
    'platform_true_id', NaN, 'event_time', NaN, ...
    'ground_enu', [NaN NaN NaN], 'platform_enu', [NaN NaN NaN]);
records = repmat(record_template, 0, 1);
for event_index = 1:numel(wrong_logs)
    event = wrong_logs(event_index);
    ground_position = event.ground_pos_ecef;
    if ~isnumeric(ground_position) || numel(ground_position) ~= 3 || ...
            any(~isfinite(ground_position))
        continue;
    end
    event_time = resolve_t2ta_wrong_event_time(event);
    if ~isfinite(event_time)
        continue;
    end
    [relation_platform_id, relation_platform_true_id] = ...
        resolve_t2ta_wrong_platform_identity(event);
    if ~isfinite(relation_platform_id) || relation_platform_id <= 0
        continue;
    end
    ground_enu = ecef_to_enu_matrix( ...
        reshape(ground_position, 1, 3), ref_ecef, ref_lla);
    platform_position = [NaN NaN NaN];
    logged_platform_position = event.platform_assoc_pos_ecef;
    if event.platform_id == relation_platform_id && ...
            isnumeric(logged_platform_position) && ...
            numel(logged_platform_position) == 3 && ...
            all(isfinite(logged_platform_position))
        platform_position = reshape(logged_platform_position, 1, 3);
    else
        platform_index = find(platform_ids == relation_platform_id, 1);
        if ~isempty(platform_index)
            platform_ecef = platform_ecef_cache{platform_index};
            platform_times = platform_time_cache{platform_index};
            if ~isempty(platform_ecef) && ~isempty(platform_times)
                [~, nearest_index] = min(abs(platform_times - event_time));
                platform_position = platform_ecef(nearest_index, :);
            end
        end
    end
    platform_enu = [NaN NaN NaN];
    if all(isfinite(platform_position))
        platform_enu = ecef_to_enu_matrix( ...
            reshape(platform_position, 1, 3), ref_ecef, ref_lla);
    end
    records(end + 1, 1) = struct( ...
        'station_id', event.station_id, ...
        'station_track_id', event.station_track_id, ...
        'ground_true_id', event.true_id, ...
        'platform_id', relation_platform_id, ...
        'platform_true_id', relation_platform_true_id, ...
        'event_time', event_time, 'ground_enu', ground_enu, ...
        'platform_enu', platform_enu); %#ok<AGROW>
end
if isempty(records)
    return;
end

% 真值ID只是子项说明，不进入分组主键；这样缺失的离线真值标签不会把同一
% 站级批号—平台批号关系切碎。若一个时段涉及多个真值，标签会完整列出集合。
identity_rows = [[records.station_id]', [records.station_track_id]', ...
    [records.platform_id]'];
identity_values = unique(identity_rows, 'rows', 'stable');

% 完整站级航迹以(station_id,station_track_id)为唯一身份，只创建一次。它从
% 全部微观日志取点，不受当前目标、错联时段或平台候选过滤，因而能呈现该批号
% 错联前后的完整运动过程。多个错联段通过同一key共享这些隐藏图元。
full_track_template = struct('station_id', NaN, 'station_track_id', NaN, ...
    'key', '', 'label', '', 'handles', gobjects(0, 1));
full_track_cache = repmat(full_track_template, 0, 1);
full_identity_values = unique(identity_rows(:, 1:2), 'rows', 'stable');
for full_index = 1:size(full_identity_values, 1)
    station_id = full_identity_values(full_index, 1);
    station_track_id = full_identity_values(full_index, 2);
    [full_handles, full_label] = draw_t2ta_3d_wrong_full_ground_track( ...
        ax, all_logs, station_id, station_track_id, ref_ecef, ref_lla, ...
        meta, station_ids, station_colors);
    full_track_cache(end + 1, 1) = struct( ...
        'station_id', station_id, 'station_track_id', station_track_id, ...
        'key', sprintf('S%d_G%d', station_id, station_track_id), ...
        'label', full_label, 'handles', full_handles); %#ok<AGROW>
end

for identity_index = 1:size(identity_values, 1)
    identity = identity_values(identity_index, :);
    mask = identity_rows(:, 1) == identity(1) & ...
        identity_rows(:, 2) == identity(2) & ...
        identity_rows(:, 3) == identity(3);
    members = records(mask);
    [~, order] = sort([members.event_time]);
    members = members(order);
    member_times = [members.event_time];
    % 同一关系在同一帧偶尔可能留下重复诊断事件；显示层只保留一个端点，避免
    % 完全重叠的红叉、方框和连接线被重复加粗。在线日志本身保持原样。
    [member_times, unique_index] = unique(member_times, 'stable');
    members = members(unique_index);
    gap_s = t2ta_station_gap(meta, identity(1));
    break_after = find(diff(member_times) > gap_s);
    episode_starts = [1, break_after + 1];
    episode_ends = [break_after, numel(members)];
    for episode_index = 1:numel(episode_starts)
        episode = members(episode_starts(episode_index): ...
            episode_ends(episode_index));
        group = draw_t2ta_3d_wrong_episode( ...
            ax, episode, station_ids, station_colors, ...
            platform_ids, platform_colors, group_template);
        full_index = find([full_track_cache.station_id] == identity(1) & ...
            [full_track_cache.station_track_id] == identity(2), 1);
        if ~isempty(full_index)
            group.full_ground_key = full_track_cache(full_index).key;
            group.full_ground_label = full_track_cache(full_index).label;
            group.full_ground_handles = full_track_cache(full_index).handles;
        end
        wrong_groups(end + 1, 1) = group; %#ok<AGROW>
    end
end

% 子目录默认按时间顺序阅读，而不是受站号或批号哈希顺序影响。同起点时再按
% 站号、本地批号和平台批号稳定排序，保证同一离线数据每次打开顺序一致。
[~, order] = sortrows([[wrong_groups.start_time]', ...
    [wrong_groups.station_id]', [wrong_groups.station_track_id]', ...
    [wrong_groups.platform_id]'], [1 2 3 4]);
wrong_groups = wrong_groups(order);
for group_index = 1:numel(wrong_groups)
    wrong_groups(group_index).id = group_index;
end
end

function group = draw_t2ta_3d_wrong_episode(ax, episode, station_ids, ...
        station_colors, platform_ids, platform_colors, group_template)
% DRAW_T2TA_3D_WRONG_EPISODE 绘制一段错联的两侧轨迹、端点及身份标注。
%
% 输入episode为同一复合批号对且时间连续的记录数组；站号/平台ID及颜色用于
% 复用主图已有身份色，group_template规定统一输出字段。输出group包含本段
% 全部图元句柄、时间、两侧真值集合和紧凑中文标签。坐标单位ENU m，时间s。
%
% 地面侧上下文使用所属GR颜色实线，平台侧使用所属P颜色虚线；逐帧语义仍以
% 红叉、深红空心方框和浅红虚线表达。即使外层GR或平台航迹关闭，这一组自身
% 仍能完整显示两侧关系。函数只创建离线图元，不插值、不改变任何轨迹坐标。
group = group_template;
station_id = episode(1).station_id;
station_track_id = episode(1).station_track_id;
platform_id = episode(1).platform_id;
station_index = find(station_ids == station_id, 1);
if isempty(station_index)
    ground_color = [0.12 0.47 0.71];
else
    ground_color = station_colors(station_index, :);
end
platform_index = find(platform_ids == platform_id, 1);
if isempty(platform_index)
    platform_color = [0.45 0.18 0.65];
else
    platform_color = platform_colors(platform_index, :);
end
times = [episode.event_time];
ground_enu = vertcat(episode.ground_enu);
platform_enu = vertcat(episode.platform_enu);
ground_true_ids = unique([episode.ground_true_id], 'sorted');
ground_true_ids = ground_true_ids(isfinite(ground_true_ids) & ...
    ground_true_ids > 0);
platform_true_ids = unique([episode.platform_true_id], 'sorted');
platform_true_ids = platform_true_ids(isfinite(platform_true_ids) & ...
    platform_true_ids > 0);
frame_count = numel(unique(times));
relation_data = struct('station_id', station_id, ...
    'station_track_id', station_track_id, ...
    'ground_true_ids', ground_true_ids, 'platform_id', platform_id, ...
    'platform_true_ids', platform_true_ids, 'start_time', times(1), ...
    'end_time', times(end), 'event_count', frame_count);
handles = gobjects(0, 1);

handles(end + 1, 1) = plot3(ax, ground_enu(:, 1), ground_enu(:, 2), ...
    ground_enu(:, 3), '.-', 'Color', ground_color, 'LineWidth', 2.8, ...
    'MarkerSize', 8, 'HandleVisibility', 'off', ...
    'Tag', 'T2TA3DWrongGroundContext', 'UserData', relation_data);
finite_platform = all(isfinite(platform_enu), 2);
if any(finite_platform)
    platform_context = platform_enu;
    platform_context(~finite_platform, :) = NaN;
    handles(end + 1, 1) = plot3(ax, platform_context(:, 1), ...
        platform_context(:, 2), platform_context(:, 3), '.--', ...
        'Color', platform_color, 'LineWidth', 2.8, 'MarkerSize', 8, ...
        'HandleVisibility', 'off', 'Tag', 'T2TA3DWrongPlatformContext', ...
        'UserData', relation_data);
end

for event_index = 1:numel(episode)
    ground_point = episode(event_index).ground_enu;
    platform_point = episode(event_index).platform_enu;
    event_data = relation_data;
    event_data.sample_time = episode(event_index).event_time;
    handles(end + 1, 1) = plot3(ax, ground_point(1), ground_point(2), ...
        ground_point(3), 'rx', 'MarkerSize', 10, 'LineWidth', 2, ...
        'HandleVisibility', 'off', 'Tag', 'T2TA3DWrongMarker', ...
        'UserData', event_data); %#ok<AGROW>
    if ~all(isfinite(platform_point))
        continue;
    end
    handles(end + 1, 1) = plot3(ax, ...
        [ground_point(1), platform_point(1)], ...
        [ground_point(2), platform_point(2)], ...
        [ground_point(3), platform_point(3)], '--', ...
        'Color', [0.95 0.45 0.45], 'LineWidth', 0.9, ...
        'HandleVisibility', 'off', 'Tag', 'T2TA3DWrongConnector', ...
        'UserData', event_data); %#ok<AGROW>
    handles(end + 1, 1) = plot3(ax, platform_point(1), ...
        platform_point(2), platform_point(3), 's', ...
        'Color', [0.75 0.05 0.05], 'MarkerFaceColor', 'none', ...
        'MarkerSize', 7, 'LineWidth', 1.4, 'HandleVisibility', 'off', ...
        'Tag', 'T2TA3DWrongPlatformMarker', ...
        'UserData', event_data); %#ok<AGROW>
end

ground_start_handles = plot_t2ta_3d_start_annotation(ax, ground_enu(1, :), ...
    sprintf('GR%d/批号%d', station_id, station_track_id), ground_color, 'o', ...
    'T2TA3DWrongGroundStart', 'T2TA3DWrongGroundStartLabel');
handles = [handles; ground_start_handles(:)];
first_platform_index = find(finite_platform, 1, 'first');
if ~isempty(first_platform_index)
    platform_start_handles = plot_t2ta_3d_start_annotation(ax, ...
        platform_enu(first_platform_index, :), sprintf('P%d', platform_id), ...
        platform_color, 's', 'T2TA3DWrongPlatformStart', ...
        'T2TA3DWrongPlatformStartLabel');
    handles = [handles; platform_start_handles(:)];
end

ground_truth_text = format_t2ta_relation_truth_ids(ground_true_ids);
platform_truth_text = format_t2ta_relation_truth_ids(platform_true_ids);
group.role = '错联关系';
group.label = sprintf( ...
    'GR%d/批%d(%s) → P%d(%s) · %.1f～%.1fs · %d帧', ...
    station_id, station_track_id, ground_truth_text, platform_id, ...
    platform_truth_text, times(1), times(end), frame_count);
group.color = [0.78 0.06 0.10];
group.handles = handles;
group.station_id = station_id;
group.station_track_id = station_track_id;
group.platform_id = platform_id;
group.ground_true_ids = ground_true_ids;
group.platform_true_ids = platform_true_ids;
group.start_time = times(1);
group.end_time = times(end);
group.event_count = frame_count;
end

function [handles, label] = draw_t2ta_3d_wrong_full_ground_track( ...
        ax, all_logs, station_id, station_track_id, ref_ecef, ref_lla, ...
        meta, station_ids, station_colors)
% DRAW_T2TA_3D_WRONG_FULL_GROUND_TRACK 恢复并绘制涉事站级批号的完整航迹。
%
% 输入：
%   ax                    - T2TA三维诊断UIAxes；
%   all_logs              - 本批次全部规范化T2TA微观事件；
%   station_id/track_id   - 被错联站级航迹的复合身份；
%   ref_ecef/ref_lla      - ENU参考原点ECEF(m)与纬经高(deg/deg/m)；
%   meta                  - 各站正式数据链周期元数据；
%   station_ids/colors    - 全局雷达站身份和固定RGB颜色。
%
% 输出：
%   handles - 完整航迹折线以及唯一真实起点的符号、引导线和文字句柄；
%   label   - 下级复选框文本，包含GR站号、本站批号和有效样本点数。
%
% 数据口径与边界：
%   函数从all_logs中提取所有相同(station_id,station_track_id)事件，不按当前
%   目标真值、关联结果或错联时段二次过滤。同帧多平台假设共享同一地面位置，
%   按事件时刻去重后只留一个点；报文间隔超过本站周期1.5倍时插入NaN断线。
%   图元创建后立即隐藏，仅由对应“展示完整雷达站航迹”选项控制；本函数不
%   修改日志、不补点、不插值，也不影响在线关联、聚类或融合算法。
handles = gobjects(0, 1);
label = sprintf('展示完整雷达站航迹：GR%d/批号%d（0点）', ...
    station_id, station_track_id);
if isempty(all_logs)
    return;
end
members = all_logs([all_logs.station_id] == station_id & ...
    [all_logs.station_track_id] == station_track_id);
if isempty(members)
    return;
end
valid_position = arrayfun(@(event) isnumeric(event.ground_pos_ecef) && ...
    numel(event.ground_pos_ecef) == 3 && ...
    all(isfinite(event.ground_pos_ecef)), members);
members = members(valid_position);
if isempty(members)
    return;
end
event_times = arrayfun(@resolve_t2ta_wrong_event_time, members);
valid_time = isfinite(event_times);
members = members(valid_time);
event_times = event_times(valid_time);
if isempty(members)
    return;
end
[event_times, order] = sort(event_times);
members = members(order);
[event_times, unique_index] = unique(event_times, 'stable');
members = members(unique_index);
ecef = reshape([members.ground_pos_ecef], 3, [])';
enu = ecef_to_enu_matrix(ecef, ref_ecef, ref_lla);
if isempty(enu)
    return;
end
gap_s = t2ta_station_gap(meta, station_id);
[east, north, up] = segmented_t2ta_3d_series(event_times, enu, gap_s);
station_index = find(station_ids == station_id, 1);
if isempty(station_index)
    station_color = [0.12 0.47 0.71];
else
    station_color = station_colors(station_index, :);
end
identity = struct('station_id', station_id, ...
    'station_track_id', station_track_id, 'sample_count', numel(event_times), ...
    'start_time', event_times(1), 'end_time', event_times(end));
full_line = plot3(ax, east, north, up, '.-', 'Color', station_color, ...
    'LineWidth', 2.4, 'MarkerSize', 7, 'HandleVisibility', 'off', ...
    'Tag', 'T2TA3DWrongFullGroundTrack', 'UserData', identity);
start_handles = plot_t2ta_3d_start_annotation(ax, enu(1, :), ...
    sprintf('GR%d/批号%d 完整起点', station_id, station_track_id), ...
    station_color, 'o', 'T2TA3DWrongFullGroundStart', ...
    'T2TA3DWrongFullGroundStartLabel');
handles = [full_line; start_handles(:)];
set_graphics_visible(handles, false);
label = sprintf('展示完整雷达站航迹：GR%d/批号%d（%d点）', ...
    station_id, station_track_id, numel(event_times));
end

function event_time = resolve_t2ta_wrong_event_time(event)
% RESOLVE_T2TA_WRONG_EVENT_TIME 选择错联连续段使用的稳定事件时刻。
%
% 输入单条规范化微观事件；输出有限时间(s)或NaN。优先使用量测sample_time，
% 缺失时依次回退arrival_time和time。该选择与三维端点时刻一致，只控制离线
% 分段和标签，不改变报文到达统计、滑窗判决或在线状态。
event_time = NaN;
field_names = {'sample_time', 'arrival_time', 'time'};
for field_index = 1:numel(field_names)
    value = event.(field_names{field_index});
    if isnumeric(value) && isscalar(value) && isfinite(value)
        event_time = double(value);
        return;
    end
end
end

function [platform_id, platform_true_id] = ...
        resolve_t2ta_wrong_platform_identity(event)
% RESOLVE_T2TA_WRONG_PLATFORM_IDENTITY 确定错联关系实际采用的平台侧身份。
%
% 输入规范化微观事件；输出平台批号和其离线真值ID。最终确认关联存在且生效
% 平台ID为正时使用effective_*字段，否则使用本帧候选platform_*字段；候选
% 无效但生效ID仍为正时安全回退生效身份。该函数复现旧三维端点选择语义，
% 只服务离线分组和标签，不参与在线冲突结算。
platform_id = event.platform_id;
platform_true_id = event.platform_true_id;
if logical_value(event.effective_association_confirmed, false) && ...
        event.effective_platform_id > 0
    platform_id = event.effective_platform_id;
    platform_true_id = event.effective_platform_true_id;
elseif (~isfinite(platform_id) || platform_id <= 0) && ...
        event.effective_platform_id > 0
    platform_id = event.effective_platform_id;
    platform_true_id = event.effective_platform_true_id;
end
end

function text_value_out = format_t2ta_relation_truth_ids(truth_ids)
% FORMAT_T2TA_RELATION_TRUTH_IDS 将错联一侧真值集合压缩为子项标签文本。
%
% 输入真值ID数值向量；输出如“T2”或“T2/T4”的char。只保留有限正整数并
% 升序去重；集合为空时返回“T?”。该文本仅解释错联双方，不参与事件分组、
% 正确性判定、轨迹拼接或任何在线算法。
truth_ids = unique(round(double(truth_ids(:)')), 'sorted');
truth_ids = truth_ids(isfinite(truth_ids) & truth_ids > 0);
if isempty(truth_ids)
    text_value_out = 'T?';
    return;
end
items = arrayfun(@(value) sprintf('T%d', value), truth_ids, ...
    'UniformOutput', false);
text_value_out = strjoin(items, '/');
end

function [parent_box, relation_boxes, full_ground_boxes, final_row] = ...
        create_t2ta_3d_wrong_relation_tree(controls, start_row, ...
        wrong_groups, default_visible)
% CREATE_T2TA_3D_WRONG_RELATION_TREE 创建错联段及完整站级航迹三级筛选树。
%
% 输入：
%   controls        - 三列原生可滚动uigridlayout；
%   start_row       - 当前已占用的最后一行；
%   wrong_groups    - 连续错联段结构数组，每项含错联handles及共享的
%                     full_ground_handles/full_ground_key/label；
%   default_visible - 逻辑标量或与错联段等长向量，指定错联段初始可见性。
%
% 输出：
%   parent_box       - “显示错联关系”父复选框；
%   relation_boxes   - 每个连续错联段的一级子复选框；
%   full_ground_boxes- 每段下方“展示完整雷达站航迹”的二级子复选框；
%   final_row        - 创建完成后占用的最后一行。
%
% 交互语义与阶段边界：
%   初始仅按default_visible显示错联段，全部完整航迹选项默认关闭。错联段项只
%   控制红色关系证据；完整航迹项只控制对应站级复合批号的全寿命图元。同一
%   批号的多个选项通过full_ground_key执行“任一选中即显示”，避免重复绘图。
%   父项关闭时清空并隐藏两级子项；重新打开时只批量恢复所有错联段，完整航迹
%   仍保持默认关闭。函数只修改控件值和Visible，不参与在线算法。
group_count = numel(wrong_groups);
if isscalar(default_visible)
    default_visible = repmat(logical(default_visible), group_count, 1);
elseif numel(default_visible) == group_count
    default_visible = logical(default_visible(:));
else
    error('T2TA:Invalid3DWrongTreeDefault', ...
        '三维错联树的默认可见向量长度与连续段数不一致。');
end

final_row = start_row + 1;
parent_box = uicheckbox(controls, ...
    'Text', sprintf('显示错联关系（%d段）', group_count), ...
    'Value', any(default_visible), 'FontWeight', 'bold', ...
    'Tag', 'T2TA3DWrongRelationParent');
parent_box.Layout.Row = final_row;
parent_box.Layout.Column = [1 3];
if group_count == 0
    parent_box.Enable = 'off';
end

relation_boxes = gobjects(group_count, 1);
full_ground_boxes = gobjects(group_count, 1);
for group_index = 1:group_count
    final_row = final_row + 1;
    branch_label = uilabel(controls, 'Text', '└', ...
        'HorizontalAlignment', 'right', 'FontColor', [0.5 0.5 0.5]);
    branch_label.Layout.Row = final_row;
    branch_label.Layout.Column = 1;
    relation_boxes(group_index) = uicheckbox(controls, ...
        'Text', wrong_groups(group_index).label, ...
        'Tooltip', wrong_groups(group_index).label, ...
        'Value', default_visible(group_index), ...
        'FontColor', wrong_groups(group_index).color, ...
        'Tag', 'T2TA3DWrongRelationChild', ...
        'UserData', struct('track_id', wrong_groups(group_index).id, ...
        'role', wrong_groups(group_index).role));
    relation_boxes(group_index).Layout.Row = final_row;
    relation_boxes(group_index).Layout.Column = [2 3];
    set_graphics_visible(wrong_groups(group_index).handles, ...
        default_visible(group_index));

    final_row = final_row + 1;
    nested_branch = uilabel(controls, 'Text', '└', ...
        'HorizontalAlignment', 'right', 'FontColor', [0.62 0.62 0.62]);
    nested_branch.Layout.Row = final_row;
    nested_branch.Layout.Column = 2;
    full_ground_boxes(group_index) = uicheckbox(controls, ...
        'Text', wrong_groups(group_index).full_ground_label, ...
        'Tooltip', wrong_groups(group_index).full_ground_label, ...
        'Value', false, 'FontColor', resolve_t2ta_wrong_group_ground_color( ...
        wrong_groups(group_index), [0.12 0.47 0.71]), ...
        'Tag', 'T2TA3DWrongFullGroundChild', ...
        'UserData', struct('relation_group_id', wrong_groups(group_index).id, ...
        'station_id', wrong_groups(group_index).station_id, ...
        'station_track_id', wrong_groups(group_index).station_track_id, ...
        'full_ground_key', wrong_groups(group_index).full_ground_key));
    full_ground_boxes(group_index).Layout.Row = final_row;
    full_ground_boxes(group_index).Layout.Column = 3;
    if isempty(wrong_groups(group_index).full_ground_handles)
        full_ground_boxes(group_index).Enable = 'off';
    end
end

parent_box.ValueChangedFcn = @(src, event) ...
    set_t2ta_3d_wrong_relation_parent(src, relation_boxes, ...
    full_ground_boxes, wrong_groups);
for group_index = 1:group_count
    relation_handles = wrong_groups(group_index).handles;
    relation_boxes(group_index).ValueChangedFcn = @(src, event) ...
        set_t2ta_3d_wrong_relation_child(src, parent_box, relation_boxes, ...
        full_ground_boxes, relation_handles);
    current_index = group_index;
    full_ground_boxes(group_index).ValueChangedFcn = @(src, event) ...
        set_t2ta_3d_wrong_full_ground_child(src, parent_box, ...
        relation_boxes, full_ground_boxes, wrong_groups, current_index);
end
end

function color = resolve_t2ta_wrong_group_ground_color(group, fallback)
% RESOLVE_T2TA_WRONG_GROUP_GROUND_COLOR 读取完整站级航迹的实际绘图颜色。
%
% 输入错联group和1×3 RGB回退色；输出1×3有限RGB。优先读取共享完整航迹首个
% line图元颜色，使二级复选框与轨迹保持一致；图元缺失或颜色非法时返回fallback。
% 函数只读图形属性，不创建图元、不改变显示状态。
color = fallback;
handles = group.full_ground_handles;
for handle_index = 1:numel(handles)
    if ~isgraphics(handles(handle_index), 'line')
        continue;
    end
    candidate = handles(handle_index).Color;
    if isnumeric(candidate) && numel(candidate) == 3 && ...
            all(isfinite(candidate))
        color = reshape(double(candidate), 1, 3);
        return;
    end
end
end

function set_t2ta_3d_wrong_relation_parent( ...
        parent_box, relation_boxes, full_ground_boxes, wrong_groups)
% SET_T2TA_3D_WRONG_RELATION_PARENT 批量切换错联段并安全处理完整航迹选项。
%
% 输入父框、错联段框、完整航迹框及同序wrong_groups；无输出。父项打开时显示
% 所有错联段但不自动打开可选的完整航迹；父项关闭时清空两级子框并隐藏全部
% 关系和共享完整航迹图元。函数只改变UI值和Visible。
visible = logical(parent_box.Value);
for group_index = 1:numel(wrong_groups)
    relation_boxes(group_index).Value = visible;
    set_graphics_visible(wrong_groups(group_index).handles, visible);
end
if visible
    return;
end
for group_index = 1:numel(wrong_groups)
    full_ground_boxes(group_index).Value = false;
    set_graphics_visible(wrong_groups(group_index).full_ground_handles, false);
end
end

function set_t2ta_3d_wrong_relation_child(child_box, parent_box, ...
        relation_boxes, full_ground_boxes, relation_handles)
% SET_T2TA_3D_WRONG_RELATION_CHILD 独立切换一个错联连续段并汇总父项状态。
%
% 输入当前错联段框、父框、全部两级子框及本段图元；无输出。当前框只切换
% 本段地面/平台上下文、端点和连接线；父项在任一错联段或完整航迹可见时保持
% 选中。函数不影响其他错联段和完整轨迹。
set_graphics_visible(relation_handles, logical(child_box.Value));
parent_box.Value = any_t2ta_checkbox_selected( ...
    relation_boxes, full_ground_boxes);
end

function set_t2ta_3d_wrong_full_ground_child(~, parent_box, ...
        relation_boxes, full_ground_boxes, wrong_groups, group_index)
% SET_T2TA_3D_WRONG_FULL_GROUND_CHILD 切换完整涉事站级航迹的共享图层。
%
% 输入当前完整航迹框、父框、两级子框、wrong_groups及当前段序号；无输出。
% 同一full_ground_key可能被多个错联段引用，函数对所有同key复选框求逻辑或，
% 只要任一项选中就显示唯一共享图元，最后一个关闭时才隐藏。父项同步采用
% “任一下级可见即选中”。函数不复制或改写任何轨迹数据。
key = wrong_groups(group_index).full_ground_key;
requested = false;
for index = 1:numel(wrong_groups)
    if strcmp(wrong_groups(index).full_ground_key, key)
        requested = requested || logical(full_ground_boxes(index).Value);
    end
end
set_graphics_visible(wrong_groups(group_index).full_ground_handles, requested);
parent_box.Value = any_t2ta_checkbox_selected( ...
    relation_boxes, full_ground_boxes);
end

function selected = any_t2ta_checkbox_selected(first_boxes, second_boxes)
% ANY_T2TA_CHECKBOX_SELECTED 判断两组有效UI复选框是否至少一项被选中。
%
% 输入两组可为空的复选框句柄；输出逻辑标量selected。函数逐项读取Value，
% 忽略失效句柄，只用于父目录二态汇总，不修改任何控件或图元。
selected = false;
all_boxes = [first_boxes(:); second_boxes(:)];
for box_index = 1:numel(all_boxes)
    if isgraphics(all_boxes(box_index)) && logical(all_boxes(box_index).Value)
        selected = true;
        return;
    end
end
end

function [parent_box, child_boxes, final_row] = ...
        create_t2ta_3d_track_tree(controls, start_row, parent_text, ...
        count_unit, parent_tag, child_tag, track_groups, default_visible)
% CREATE_T2TA_3D_TRACK_TREE 创建一类三维航迹的父级及逐条子级复选框。
%
% 输入：
%   controls     - 右侧可滚动uigridlayout，采用三级目录所需的三列布局；
%   start_row    - 当前已占用的最后一行，非负整数；
%   parent_text  - 父级标题，例如“显示真实航迹”或“显示平台航迹”；
%   count_unit   - 父级数量单位，例如“条”或“段”；
%   parent_tag   - 父复选框稳定Tag，供自动测试和后续界面扩展定位；
%   child_tag    - 本类所有子复选框共用的稳定Tag；
%   track_groups - 结构数组，每项含id、role、label、color及handles。handles必须
%                  包含该航迹折线和全部起点符号、引导线、文字。
%   default_visible - 逻辑标量或与track_groups等长向量，指定各子项初始可见性。
%
% 输出：
%   parent_box   - 父级复选框句柄；无有效子项时禁用且为false；
%   child_boxes  - 与track_groups同序的子复选框列向量；
%   final_row    - 本树创建完成后占用的最后一行。
%
% 交互规则与阶段边界：
%   父项负责整类全开/全关，子项只控制自身图元；子项变化后父项以“至少一项
%   可见”为选中语义。默认向量非法时显式报错，禁止显示状态与图元错位。
%   函数仅设置UI控件和Visible，不重建航迹、不修改日志，也不参与T2TA判定。
final_row = start_row + 1;
has_children = ~isempty(track_groups);
if isscalar(default_visible)
    default_visible = repmat(logical(default_visible), ...
        numel(track_groups), 1);
elseif numel(default_visible) == numel(track_groups)
    default_visible = logical(default_visible(:));
else
    error('T2TA:Invalid3DTreeDefault', ...
        '三维航迹树“%s”的默认可见向量长度与子项数不一致。', parent_text);
end
parent_box = uicheckbox(controls, 'Text', sprintf('%s（%d%s）', ...
    parent_text, numel(track_groups), count_unit), ...
    'Value', any(default_visible), ...
    'FontWeight', 'bold', 'Tag', parent_tag);
parent_box.Layout.Row = final_row;
parent_box.Layout.Column = [1 3];
if ~has_children
    parent_box.Enable = 'off';
end

child_boxes = gobjects(numel(track_groups), 1);
for group_index = 1:numel(track_groups)
    final_row = final_row + 1;
    branch_label = uilabel(controls, 'Text', '└', ...
        'HorizontalAlignment', 'right', 'FontColor', [0.5 0.5 0.5]);
    branch_label.Layout.Row = final_row;
    branch_label.Layout.Column = 1;
    child_boxes(group_index) = uicheckbox(controls, ...
        'Text', track_groups(group_index).label, ...
        'Tooltip', track_groups(group_index).label, ...
        'Value', default_visible(group_index), ...
        'FontColor', track_groups(group_index).color, 'Tag', child_tag, ...
        'UserData', struct('track_id', track_groups(group_index).id, ...
        'role', track_groups(group_index).role));
    child_boxes(group_index).Layout.Row = final_row;
    child_boxes(group_index).Layout.Column = [2 3];
    set_graphics_visible(track_groups(group_index).handles, ...
        default_visible(group_index));
end

parent_box.ValueChangedFcn = @(src, event) ...
    set_t2ta_3d_track_tree_parent(src, child_boxes, track_groups);
for group_index = 1:numel(track_groups)
    group_handles = track_groups(group_index).handles;
    child_boxes(group_index).ValueChangedFcn = @(src, event) ...
        set_t2ta_3d_track_tree_child(src, parent_box, child_boxes, ...
        group_handles);
end
end

function set_t2ta_3d_track_tree_parent(parent_box, child_boxes, track_groups)
% SET_T2TA_3D_TRACK_TREE_PARENT 批量切换真值或平台航迹树的全部子项。
%
% 输入父复选框、同类子复选框和同序图元分组；无输出。父项当前Value会写入
% 每个子项并同步整条航迹的折线、段首符号、引导线和文字。空分组安全返回；
% 函数只改变显示状态，不删除图元、不改变颜色或任何关联算法数据。
visible = logical(parent_box.Value);
for group_index = 1:numel(track_groups)
    child_boxes(group_index).Value = visible;
    set_graphics_visible(track_groups(group_index).handles, visible);
end
end

function set_t2ta_3d_track_tree_child( ...
        child_box, parent_box, child_boxes, group_handles)
% SET_T2TA_3D_TRACK_TREE_CHILD 独立切换一条航迹并同步父级汇总状态。
%
% 输入当前子复选框、父复选框、全部兄弟子框及本航迹图元句柄；无输出。
% 当前子项只作用于自己的折线和起点附属图元。父项采用“任一子项可见即选中”
% 的二态汇总规则；全部子项关闭时父项自动取消。函数不影响其他航迹类别、
% 雷达站航迹、错联端点或在线T2TA关联结果。
set_graphics_visible(group_handles, logical(child_box.Value));
visible_values = false(numel(child_boxes), 1);
for child_index = 1:numel(child_boxes)
    visible_values(child_index) = logical(child_boxes(child_index).Value);
end
parent_box.Value = any(visible_values);
end

function [parent_box, child_boxes, truth_segment_boxes, final_row] = ...
        create_t2ta_3d_platform_track_tree(controls, start_row, ...
        platform_groups, default_visible)
% CREATE_T2TA_3D_PLATFORM_TRACK_TREE 创建带真值分段下级项的平台航迹树。
%
% 输入：
%   controls        - 三列、可滚动的三维筛选布局；
%   start_row       - 当前最后一个已占用布局行；
%   platform_groups - 平台航迹显示分组。每项包含统一批号图元handles、真值
%                     分段图元truth_segment_handles及真值集合truth_ids；
%   default_visible - 平台航迹默认可见逻辑标量或与分组等长向量。
%
% 输出：
%   parent_box          - “显示平台航迹”父复选框；
%   child_boxes         - 每个平台批号的一级子复选框；
%   truth_segment_boxes - 每个平台批号下面默认关闭的“分段展示真值”复选框；
%   final_row           - 创建完成后占用的最后一行。
%
% 交互规则与隔离：
%   平台批号子项决定该批号是否显示；真值分段项只决定可见平台航迹使用统一
%   批号颜色，还是用平台侧真值颜色替代显示。关闭平台批号时两套图元都隐藏，
%   但保留真值分段选择，重新打开时恢复用户选择的显示模式。父项只批量控制
%   平台批号，不擅自打开默认关闭的诊断下级项。本函数只改变图元Visible，
%   不改变任何航迹坐标、真值日志或在线T2TA关联结果。
final_row = start_row + 1;
if isscalar(default_visible)
    default_visible = repmat(logical(default_visible), ...
        numel(platform_groups), 1);
elseif numel(default_visible) == numel(platform_groups)
    default_visible = logical(default_visible(:));
else
    error('T2TA:Invalid3DPlatformTreeDefault', ...
        '平台航迹树的默认可见向量长度与平台航迹数不一致。');
end

parent_box = uicheckbox(controls, 'Text', sprintf('显示平台航迹（%d条）', ...
    numel(platform_groups)), 'Value', any(default_visible), ...
    'FontWeight', 'bold', 'Tag', 'T2TA3DPlatformParent');
parent_box.Layout.Row = final_row;
parent_box.Layout.Column = [1 3];
if isempty(platform_groups)
    parent_box.Enable = 'off';
end

child_boxes = gobjects(numel(platform_groups), 1);
truth_segment_boxes = gobjects(numel(platform_groups), 1);
for group_index = 1:numel(platform_groups)
    final_row = final_row + 1;
    branch_label = uilabel(controls, 'Text', '└', ...
        'HorizontalAlignment', 'right', 'FontColor', [0.5 0.5 0.5]);
    branch_label.Layout.Row = final_row;
    branch_label.Layout.Column = 1;
    child_boxes(group_index) = uicheckbox(controls, ...
        'Text', platform_groups(group_index).label, ...
        'Tooltip', platform_groups(group_index).label, ...
        'Value', default_visible(group_index), ...
        'FontColor', platform_groups(group_index).color, ...
        'Tag', 'T2TA3DPlatformChild', ...
        'UserData', struct('track_id', platform_groups(group_index).id, ...
        'role', platform_groups(group_index).role));
    child_boxes(group_index).Layout.Row = final_row;
    child_boxes(group_index).Layout.Column = [2 3];

    final_row = final_row + 1;
    nested_branch = uilabel(controls, 'Text', '└', ...
        'HorizontalAlignment', 'right', 'FontColor', [0.62 0.62 0.62]);
    nested_branch.Layout.Row = final_row;
    nested_branch.Layout.Column = 2;
    truth_segment_boxes(group_index) = uicheckbox(controls, ...
        'Text', '分段展示真值', ...
        'Tooltip', '按平台侧真值分段着色，并在每段起点标注P批号→T编号。', ...
        'Value', false, 'FontColor', [0.20 0.35 0.50], ...
        'Tag', 'T2TA3DPlatformTruthSegmentsChild', ...
        'UserData', struct('track_id', platform_groups(group_index).id, ...
        'truth_ids', platform_groups(group_index).truth_ids));
    truth_segment_boxes(group_index).Layout.Row = final_row;
    truth_segment_boxes(group_index).Layout.Column = 3;
    if isempty(platform_groups(group_index).truth_segment_handles)
        truth_segment_boxes(group_index).Enable = 'off';
        truth_segment_boxes(group_index).Tooltip = ...
            '没有可用的平台侧真值时间序列，无法进行真值分段展示。';
    end
    apply_t2ta_3d_platform_display_mode( ...
        default_visible(group_index), false, ...
        platform_groups(group_index).handles, ...
        platform_groups(group_index).truth_segment_handles);
end

parent_box.ValueChangedFcn = @(src, event) ...
    set_t2ta_3d_platform_tree_parent(src, child_boxes, ...
    truth_segment_boxes, platform_groups);
for group_index = 1:numel(platform_groups)
    base_handles = platform_groups(group_index).handles;
    segment_handles = platform_groups(group_index).truth_segment_handles;
    segment_box = truth_segment_boxes(group_index);
    child_boxes(group_index).ValueChangedFcn = @(src, event) ...
        set_t2ta_3d_platform_tree_child(src, parent_box, child_boxes, ...
        segment_box, base_handles, segment_handles);
    track_box = child_boxes(group_index);
    truth_segment_boxes(group_index).ValueChangedFcn = @(src, event) ...
        set_t2ta_3d_platform_truth_segment_mode(src, track_box, ...
        base_handles, segment_handles);
end
end

function set_t2ta_3d_platform_tree_parent(parent_box, child_boxes, ...
        truth_segment_boxes, platform_groups)
% SET_T2TA_3D_PLATFORM_TREE_PARENT 批量切换平台批号并保留分段模式选择。
%
% 输入父框、平台批号子框、同序真值分段框和平台图元分组；无输出。父框Value
% 写入全部平台批号子框，然后按各自真值分段框的既有Value选择统一色或分段色
% 图层。函数不修改真值分段框Value，因此重新打开父目录可恢复用户原先模式。
visible = logical(parent_box.Value);
for group_index = 1:numel(platform_groups)
    child_boxes(group_index).Value = visible;
    segmented = logical(truth_segment_boxes(group_index).Value);
    apply_t2ta_3d_platform_display_mode(visible, segmented, ...
        platform_groups(group_index).handles, ...
        platform_groups(group_index).truth_segment_handles);
end
end

function set_t2ta_3d_platform_tree_child(child_box, parent_box, ...
        child_boxes, truth_segment_box, base_handles, segment_handles)
% SET_T2TA_3D_PLATFORM_TREE_CHILD 独立切换一个平台批号及其当前显示模式。
%
% 输入当前平台框、平台父框、全部平台兄弟框、其真值分段框及两套图元句柄；
% 无输出。关闭平台框时两套图层都隐藏，重新打开时按真值分段框当前Value恢复；
% 平台父框继续采用“至少一个平台批号可见即选中”的汇总语义。
visible = logical(child_box.Value);
segmented = logical(truth_segment_box.Value);
apply_t2ta_3d_platform_display_mode( ...
    visible, segmented, base_handles, segment_handles);
visible_values = false(numel(child_boxes), 1);
for child_index = 1:numel(child_boxes)
    visible_values(child_index) = logical(child_boxes(child_index).Value);
end
parent_box.Value = any(visible_values);
end

function set_t2ta_3d_platform_truth_segment_mode(segment_box, track_box, ...
        base_handles, segment_handles)
% SET_T2TA_3D_PLATFORM_TRUTH_SEGMENT_MODE 切换单条平台航迹的真值分段模式。
%
% 输入真值分段框、所属平台批号框及统一色/分段色两套图元；无输出。分段框
% 本身不会把已关闭的平台航迹重新打开，只在所属平台可见时替换显示图层。
apply_t2ta_3d_platform_display_mode(logical(track_box.Value), ...
    logical(segment_box.Value), base_handles, segment_handles);
end

function apply_t2ta_3d_platform_display_mode( ...
        track_visible, segmented, base_handles, segment_handles)
% APPLY_T2TA_3D_PLATFORM_DISPLAY_MODE 互斥显示平台统一色或真值分段图层。
%
% 输入平台总可见状态、真值分段模式及两套图元句柄；无输出。只有平台可见且
% 未选分段时显示base_handles，只有平台可见且选中分段时显示segment_handles，
% 从而避免两套同坐标折线叠加造成颜色、线宽和段首文字混杂。
set_graphics_visible(base_handles, logical(track_visible) && ~logical(segmented));
set_graphics_visible(segment_handles, ...
    logical(track_visible) && logical(segmented));
end

function configure_t2ta_3d_axes(ax)
% CONFIGURE_T2TA_3D_AXES 配置多站三维诊断的稳定坐标余量与可读纵横比例。
%
% 输入：
%   ax - 已完成真值、平台、地面站航迹、载机轨迹及雷达站位置绘制的UIAxes。
%
% 输出：
%   无。函数原位设置X/Y/ZLim、PlotBoxAspectRatio、Projection和默认视角。
%
% 显示原则：
%   1. 坐标范围仍由当前图中的真实数据决定，不修改任何轨迹坐标；
%   2. 水平方向各保留6%%边界，高度方向保留25%%边界，且高度可见跨度至少
%      20 km，避免低高度变化紧贴上下边界；
%   3. 绘图区外形固定为`[1.65, 1, 0.72]`，只进行视觉尺度增强，不宣称三个
%      方向具有相同屏幕比例；坐标刻度仍以米为单位，可据刻度读取真实高度；
%   4. 使用正交投影降低旋转和放大时的透视裁切感。用户后续仍可用工具栏自由
%      缩放、平移和旋转，函数不会在交互过程中自动重置视图。
if ~isgraphics(ax)
    return;
end

line_handles = findall(ax, 'Type', 'line');
x_parts = cell(1, numel(line_handles));
y_parts = cell(1, numel(line_handles));
z_parts = cell(1, numel(line_handles));
for line_index = 1:numel(line_handles)
    x_parts{line_index} = finite_graphics_values( ...
        line_handles(line_index).XData);
    y_parts{line_index} = finite_graphics_values( ...
        line_handles(line_index).YData);
    z_parts{line_index} = finite_graphics_values( ...
        line_handles(line_index).ZData);
end
x_values = [x_parts{:}];
y_values = [y_parts{:}];
z_values = [z_parts{:}];

if ~isempty(x_values)
    xlim(ax, padded_3d_limits(x_values, 0.06, 1000));
end
if ~isempty(y_values)
    ylim(ax, padded_3d_limits(y_values, 0.06, 1000));
end
if ~isempty(z_values)
    zlim(ax, padded_3d_limits(z_values, 0.25, 20000));
end

ax.DataAspectRatioMode = 'auto';
ax.PlotBoxAspectRatio = [1.65 1 0.72];
ax.PlotBoxAspectRatioMode = 'manual';
ax.Projection = 'orthographic';
view(ax, [-37.5 24]);
end

function values = finite_graphics_values(raw_values)
% FINITE_GRAPHICS_VALUES 从单个图元坐标属性中提取有限double数值。
%
% 输入：
%   raw_values - line图元的XData、YData或ZData，可为空、含NaN或非数值。
%
% 输出：
%   values     - 1×N有限double行向量。空数据、图例占位NaN及非法类型均返回
%                1×0空向量，不参与三维坐标边界计算。
values = zeros(1, 0);
if ~isnumeric(raw_values) || isempty(raw_values)
    return;
end
values = double(raw_values(:)');
values = values(isfinite(values));
end

function limits = padded_3d_limits(values, padding_fraction, minimum_span)
% PADDED_3D_LIMITS 为一维三维场景数据生成带安全余量的有限坐标范围。
%
% 输入：
%   values           - 已清洗的一维有限坐标值，单位m；
%   padding_fraction - 在基础跨度两侧分别增加的比例；
%   minimum_span     - 增加比例余量之前允许的最小基础跨度，单位m。
%
% 输出：
%   limits           - 严格递增的`[lower upper]`double向量。
%
% 边界行为：
%   单点或跨度很小的数据以数据中心为中心扩展到minimum_span；正常数据保持
%   原始中心与跨度，仅增加指定比例，不截断任何真实图元。
lower = min(values);
upper = max(values);
center = mean([lower upper]);
span = max(upper - lower, minimum_span);
half_span = 0.5 * span * (1 + 2 * padding_fraction);
limits = center + [-half_span half_span];
end

function [east, north, up] = segmented_t2ta_3d_series( ...
        sample_times, enu, max_gap_s)
% SEGMENTED_T2TA_3D_SERIES 在不连续数据链样本之间插入三维断线点。
%
% 输入：
%   sample_times - 1×N严格升序、已去重的物理采样时刻，单位s；
%   enu          - N×3有限ENU坐标，列依次为东、北、高，单位m；
%   max_gap_s    - 本站允许连续绘制的最大采样间隔，通常为发送周期的1.5倍。
%
% 输出：
%   east/north/up- 可直接交给plot3的列向量。在相邻样本间隔超过max_gap_s前
%                  插入NaN，使MATLAB结束上一段并从下一点重新起画。
%
% 设计说明：
%   该函数只改变线段连接方式，不丢弃任何有效数据点。过去三维窗口把同一批号
%   在数十秒内断续出现的点全部相连，造成“长期双航迹”和跨空域折返的错觉；
%   插入NaN后，画面只呈现数据链实际连续上报的局部航迹段。
if isempty(sample_times) || isempty(enu)
    east = zeros(0, 1);
    north = zeros(0, 1);
    up = zeros(0, 1);
    return;
end
if size(enu, 1) ~= numel(sample_times) || size(enu, 2) ~= 3
    error('T2TA:Invalid3DSeries', ...
        '三维航迹时刻数量与ENU坐标行数不一致。');
end
if ~isnumeric(max_gap_s) || ~isscalar(max_gap_s) || ...
        ~isfinite(max_gap_s) || max_gap_s <= 0
    max_gap_s = inf;
end

sample_times = double(sample_times(:));
enu = double(enu);
break_before = [false; diff(sample_times) > max_gap_s];
output_count = numel(sample_times) + sum(break_before);
segmented = NaN(output_count, 3);
write_index = 1;
for sample_index = 1:numel(sample_times)
    if break_before(sample_index)
        write_index = write_index + 1;
    end
    segmented(write_index, :) = enu(sample_index, :);
    write_index = write_index + 1;
end
east = segmented(:, 1);
north = segmented(:, 2);
up = segmented(:, 3);
end

function start_indices = t2ta_3d_segment_start_indices(sample_times, max_gap_s)
% T2TA_3D_SEGMENT_START_INDICES 查找三维航迹全部连续段的首样本下标。
%
% 输入：
%   sample_times - 1×N或N×1严格升序采样时刻，单位s；
%   max_gap_s    - 允许相邻样本属于同一连续段的最大时间差，单位s。
%
% 输出：
%   start_indices- 1×K正整数行向量。第一个有效样本固定为段首；其后凡与前一
%                  样本间隔超过max_gap_s的样本也作为新段起点。
%
% 空输入返回空向量。该函数与segmented_t2ta_3d_series共享完全相同的断段条件，
% 保证平台起点标记数量和虚线实际显示的连续段数量严格一致。
start_indices = zeros(1, 0);
if isempty(sample_times)
    return;
end
sample_times = double(sample_times(:)');
if ~isnumeric(max_gap_s) || ~isscalar(max_gap_s) || ...
        ~isfinite(max_gap_s) || max_gap_s <= 0
    max_gap_s = inf;
end
start_indices = [1, find(diff(sample_times) > max_gap_s) + 1];
end

function handles = draw_t2ta_3d_platform_truth_segments(ax, platform_id, ...
        sample_times, enu, truth_series, max_gap_s)
% DRAW_T2TA_3D_PLATFORM_TRUTH_SEGMENTS 绘制平台航迹的真值着色连续段。
%
% 输入：
%   ax            - T2TA三维诊断UIAxes；
%   platform_id   - 当前平台航迹批号；
%   sample_times  - 与ENU严格同序的平台空间快照时刻(s)；
%   enu           - N×3平台航迹ENU位置(m)；
%   truth_series  - N×1平台侧离线真值ID，未知样本为NaN；
%   max_gap_s     - 平台航迹允许连续连接的最大快照间隔(s)。
%
% 输出：
%   handles - 所有真值分段折线及段首符号、引导线、文字句柄，初始均隐藏。
%
% 分段与显示规则：
%   相邻样本的平台真值变化、已知/未知状态变化或时间缺口超过max_gap_s时开始
%   新段。已知T编号使用确定性真值颜色，未知段使用灰色；每段首标注
%   `P批号→T编号`。单点段以圆点显示，双点及以上保持平台航迹虚线语义。
%   本函数不修改坐标、不插值，也不把地面端true_id误当作平台真值。
handles = gobjects(0, 1);
sample_times = double(sample_times(:));
truth_series = double(truth_series(:));
if isempty(sample_times) || isempty(enu) || ...
        numel(sample_times) ~= size(enu, 1) || ...
        numel(truth_series) ~= numel(sample_times) || ...
        ~any(isfinite(truth_series) & truth_series > 0)
    return;
end
if ~isnumeric(max_gap_s) || ~isscalar(max_gap_s) || ...
        ~isfinite(max_gap_s) || max_gap_s <= 0
    max_gap_s = inf;
end

sample_count = numel(sample_times);
break_before = false(sample_count, 1);
break_before(1) = true;
for sample_index = 2:sample_count
    previous_truth = truth_series(sample_index - 1);
    current_truth = truth_series(sample_index);
    same_truth = (isfinite(previous_truth) && isfinite(current_truth) && ...
        previous_truth == current_truth) || ...
        (~isfinite(previous_truth) && ~isfinite(current_truth));
    break_before(sample_index) = ...
        sample_times(sample_index) - sample_times(sample_index - 1) > ...
        max_gap_s || ~same_truth;
end
segment_starts = find(break_before);
segment_ends = [segment_starts(2:end) - 1; sample_count];
for segment_index = 1:numel(segment_starts)
    indices = segment_starts(segment_index):segment_ends(segment_index);
    truth_id = truth_series(indices(1));
    if isfinite(truth_id) && truth_id > 0
        truth_id = round(truth_id);
        segment_color = resolve_t2ta_truth_identity_color(truth_id);
        truth_text = sprintf('T%d', truth_id);
    else
        truth_id = -1;
        segment_color = [0.45 0.45 0.45];
        truth_text = 'T?';
    end
    identity = struct('track_id', platform_id, 'truth_id', truth_id, ...
        'segment_index', segment_index, ...
        'start_time', sample_times(indices(1)), ...
        'end_time', sample_times(indices(end)));
    if isscalar(indices)
        segment_line = plot3(ax, enu(indices, 1), enu(indices, 2), ...
            enu(indices, 3), 'o', 'LineStyle', 'none', ...
            'Color', segment_color, 'MarkerFaceColor', segment_color, ...
            'MarkerSize', 5.5, 'HandleVisibility', 'off', ...
            'Tag', 'T2TA3DPlatformTruthSegment', 'UserData', identity);
    else
        segment_line = plot3(ax, enu(indices, 1), enu(indices, 2), ...
            enu(indices, 3), '--', 'Color', segment_color, ...
            'LineWidth', 2.6, 'HandleVisibility', 'off', ...
            'Tag', 'T2TA3DPlatformTruthSegment', 'UserData', identity);
    end
    start_handles = plot_t2ta_3d_start_annotation(ax, enu(indices(1), :), ...
        sprintf('P%d→%s', platform_id, truth_text), segment_color, 'o', ...
        'T2TA3DPlatformTruthSegmentStart', ...
        'T2TA3DPlatformTruthSegmentStartLabel');
    handles = [handles; segment_line; start_handles(:)]; %#ok<AGROW>
end
set_graphics_visible(handles, false);
end

function color = resolve_t2ta_truth_identity_color(truth_id)
% RESOLVE_T2TA_TRUTH_IDENTITY_COLOR 按真值ID生成跨航迹稳定的高对比颜色。
%
% 输入truth_id为有限正整数目标真值；输出1×3 RGB。颜色以黄金分割步进生成，
% 并把色相限制在0.10～0.88区间以避开错联关系使用的纯红色区域。同一T编号
% 在真实航迹和所有平台真值段中始终得到相同颜色，不受当前勾选目标数量影响。
% 非法ID返回中性灰。颜色只服务离线显示，不编码任何算法状态或目标属性。
if ~isnumeric(truth_id) || ~isscalar(truth_id) || ...
        ~isfinite(truth_id) || truth_id <= 0
    color = [0.45 0.45 0.45];
    return;
end
golden_ratio_conjugate = (sqrt(5) - 1) / 2;
normalized_hue = mod((round(double(truth_id)) - 1) * ...
    golden_ratio_conjugate, 1);
hue = 0.10 + 0.78 * normalized_hue;
color = hsv2rgb([hue, 0.78, 0.78]);
end

function colors = resolve_t2ta_platform_colors(platform_ids)
% RESOLVE_T2TA_PLATFORM_COLORS 为当前三维窗口的平台批号生成高对比颜色。
%
% 输入：
%   platform_ids - 当前所选物理目标涉及的有效平台批号向量。调用方已经完成
%                  去重和升序整理，本函数只使用其数量，不改变批号顺序。
%
% 输出：
%   colors       - N×3 RGB矩阵，第i行与platform_ids(i)严格对应。
%
% 设计说明：
%   旧版把所有平台航迹画成黑色虚线，多批号同时出现时只能反复对照图例。这里
%   使用黄金分割共轭数推进HSV色相，使相邻序号每次跨越较大的色相距离，避免
%   普通渐变色图中“相邻颜色非常接近”的问题。饱和度和亮度固定在白色背景上
%   易读的范围；平台语义仍由虚线表达，因此颜色可专门用于批号区分。
platform_count = numel(platform_ids);
if platform_count == 0
    colors = zeros(0, 3);
    return;
end
golden_ratio_conjugate = (sqrt(5) - 1) / 2;
hues = mod(0.38 + (0:platform_count - 1)' * golden_ratio_conjugate, 1);
colors = hsv2rgb([hues, 0.80 * ones(platform_count, 1), ...
    0.72 * ones(platform_count, 1)]);
end

function handles = plot_t2ta_3d_start_annotation(ax, position_enu, ...
        label_text, color, marker, marker_tag, label_tag)
% PLOT_T2TA_3D_START_ANNOTATION 绘制三维航迹段起点符号及邻近身份文字。
%
% 输入：
%   ax           - T2TA三维诊断UIAxes；
%   position_enu - 1×3有限ENU起点坐标，单位m；
%   label_text   - 起点身份文字，例如“T51 起点”“P83 起点”或“载机起点”；
%   color        - 1×3 RGB颜色；
%   marker       - MATLAB单字符点型；
%   marker_tag   - 起点符号稳定Tag；
%   label_tag    - 起点文字稳定Tag。
%
% 输出：
%   handles      - 1×3图形句柄，依次为起点符号、文字引导线和文字。调用方可将
%                  三者同时加入对应复选框的可见性句柄集合。
%
% 显示规则：
%   起点符号始终留在真实三维坐标，绝不为了排版移动数据点；引导线和文字先在
%   起点处创建，待全部图元完成后由layout_t2ta_3d_start_annotations统一错层。
%   三者均不进入图例，UserData保存标签文本便于自动核验。雷达站航迹不会调用
%   本函数，因此本次排版不会给GRx数据链航迹增加起点或批号。
handles = gobjects(1, 0);
if ~isgraphics(ax) || ~isnumeric(position_enu) || ...
        numel(position_enu) ~= 3 || any(~isfinite(position_enu))
    return;
end
position_enu = double(reshape(position_enu, 1, 3));
leader_tag = strrep(label_tag, 'Label', 'Leader');
if strcmp(leader_tag, label_tag)
    leader_tag = [label_tag 'Leader'];
end
leader_handle = plot3(ax, [position_enu(1) position_enu(1)], ...
    [position_enu(2) position_enu(2)], [position_enu(3) position_enu(3)], ...
    ':', 'Color', color, 'LineWidth', 0.9, 'HandleVisibility', 'off', ...
    'HitTest', 'off', 'Tag', leader_tag, 'UserData', label_text);
marker_handle = plot3(ax, position_enu(1), position_enu(2), position_enu(3), ...
    marker, 'Color', color, 'MarkerFaceColor', 'w', ...
    'MarkerSize', 8, 'LineWidth', 1.8, 'HandleVisibility', 'off', ...
    'HitTest', 'off', 'Tag', marker_tag, 'UserData', label_text);
label_handle = text(ax, position_enu(1), position_enu(2), position_enu(3), ...
    label_text, 'Color', color, 'FontSize', 9, 'FontWeight', 'bold', ...
    'HorizontalAlignment', 'left', 'VerticalAlignment', 'middle', ...
    'Interpreter', 'none', 'Clipping', 'off', 'HitTest', 'off', ...
    'HandleVisibility', 'off', 'Tag', label_tag, 'UserData', label_text);
% 使用图元应用数据保存真实锚点和配套引导线，不改变既有UserData字符串口径。
% 这样自动测试仍可直接读取标签文字，排版函数也无需依赖图元创建顺序。
setappdata(label_handle, 'T2TA3DStartAnchorENU', position_enu);
setappdata(label_handle, 'T2TA3DStartLeaderHandle', leader_handle);
handles = [marker_handle leader_handle label_handle];
end

function layout_t2ta_3d_start_annotations(ax)
% LAYOUT_T2TA_3D_START_ANNOTATIONS 对邻近三维起点文字执行确定性错层排版。
%
% 输入：
%   ax - 已完成坐标范围配置的T2TA三维诊断UIAxes。
%
% 输出：
%   无。函数只移动起点文字并更新文字到真实起点之间的细引导线；真值、平台、
%   错联双方、完整涉事站级航迹、载机航迹及其起点符号坐标保持不变。
%
% 排版流程：
%   1. 收集真值、平台、错联双方、完整站级航迹和载机起点文字，读取锚点；
%   2. 用最终X/Y/Z轴跨度对距离归一化，将归一化距离不超过阈值的文字归为同一
%      邻近簇，并通过连通扩展处理“A靠近B、B靠近C”的链式邻近情况；
%   3. 同簇文字按类型和真实坐标确定稳定顺序，在高度方向上下错层，同时在东向
%      左右交替偏移；
%   4. 每条文字使用细虚点引导线连回真实起点，避免用户把排版位置误认为航迹点。
%
% 说明：
%   使用轴跨度归一化而非固定米数，可同时适应几十千米和数百千米场景。错层
%   只针对默认三维视图的静态可读性，不修改日志、轨迹或关联结果。
if ~isgraphics(ax)
    return;
end
label_tags = {'T2TA3DTruthStartLabel', 'T2TA3DPlatformStartLabel', ...
    'T2TA3DPlatformTruthSegmentStartLabel', ...
    'T2TA3DWrongGroundStartLabel', 'T2TA3DWrongPlatformStartLabel', ...
    'T2TA3DWrongFullGroundStartLabel', ...
    'T2TA3DOwnshipStartLabel'};
label_handles = gobjects(0, 1);
for tag_index = 1:numel(label_tags)
    current_handles = findall(ax, 'Type', 'text', 'Tag', label_tags{tag_index});
    label_handles = [label_handles; current_handles(:)]; %#ok<AGROW>
end
label_handles = label_handles(isgraphics(label_handles));
if isempty(label_handles)
    return;
end

anchor_count = numel(label_handles);
anchors = NaN(anchor_count, 3);
for label_index = 1:anchor_count
    if isappdata(label_handles(label_index), 'T2TA3DStartAnchorENU')
        anchors(label_index, :) = getappdata(label_handles(label_index), ...
            'T2TA3DStartAnchorENU');
    else
        anchors(label_index, :) = label_handles(label_index).Position(1:3);
    end
end
valid = all(isfinite(anchors), 2);
label_handles = label_handles(valid);
anchors = anchors(valid, :);
anchor_count = size(anchors, 1);
if anchor_count == 0
    return;
end

axis_span = [diff(ax.XLim), diff(ax.YLim), diff(ax.ZLim)];
axis_span = max(axis_span, [1 1 1]);
proximity_threshold = 0.085;
unassigned = true(anchor_count, 1);
clusters = cell(0, 1);
while any(unassigned)
    seed = find(unassigned, 1, 'first');
    cluster = seed;
    frontier = seed;
    unassigned(seed) = false;
    while ~isempty(frontier)
        candidates = find(unassigned);
        next_frontier = zeros(1, 0);
        for candidate = candidates(:)'
            normalized_delta = (anchors(frontier, :) - ...
                anchors(candidate, :)) ./ axis_span;
            if any(sqrt(sum(normalized_delta .^ 2, 2)) <= proximity_threshold)
                unassigned(candidate) = false;
                cluster(end + 1) = candidate; %#ok<AGROW>
                next_frontier(end + 1) = candidate; %#ok<AGROW>
            end
        end
        frontier = next_frontier;
    end
    clusters{end + 1, 1} = cluster; %#ok<AGROW>
end

for cluster_index = 1:numel(clusters)
    members = clusters{cluster_index};
    priorities = zeros(numel(members), 1);
    for member_index = 1:numel(members)
        tag = label_handles(members(member_index)).Tag;
        if strcmp(tag, 'T2TA3DTruthStartLabel')
            priorities(member_index) = 1;
        elseif any(strcmp(tag, {'T2TA3DPlatformStartLabel', ...
                'T2TA3DPlatformTruthSegmentStartLabel'}))
            priorities(member_index) = 2;
        elseif any(strcmp(tag, {'T2TA3DWrongGroundStartLabel', ...
                'T2TA3DWrongPlatformStartLabel', ...
                'T2TA3DWrongFullGroundStartLabel'}))
            priorities(member_index) = 3;
        else
            priorities(member_index) = 4;
        end
    end
    [~, order] = sortrows([priorities, anchors(members, :)], [1 2 3 4]);
    members = members(order);
    member_count = numel(members);
    if member_count == 1
        vertical_levels = 0.020;
    else
        total_vertical_span = min(0.20, 0.052 * (member_count - 1));
        vertical_step = total_vertical_span / (member_count - 1);
        vertical_levels = ((0:member_count - 1) - ...
            (member_count - 1) / 2) * vertical_step + 0.020;
    end

    for rank = 1:member_count
        label_index = members(rank);
        side = 1;
        if mod(rank, 2) == 0
            side = -1;
        end
        horizontal_scale = 0.014 + 0.004 * floor((rank - 1) / 2);
        label_position = anchors(label_index, :) + ...
            [side * horizontal_scale * axis_span(1), ...
             side * 0.006 * axis_span(2), ...
             vertical_levels(rank) * axis_span(3)];
        label_handles(label_index).Position = label_position;
        if side > 0
            label_handles(label_index).HorizontalAlignment = 'left';
        else
            label_handles(label_index).HorizontalAlignment = 'right';
        end
        if isappdata(label_handles(label_index), 'T2TA3DStartLeaderHandle')
            leader = getappdata(label_handles(label_index), ...
                'T2TA3DStartLeaderHandle');
            if isgraphics(leader)
                leader.XData = [anchors(label_index, 1), label_position(1)];
                leader.YData = [anchors(label_index, 2), label_position(2)];
                leader.ZData = [anchors(label_index, 3), label_position(3)];
            end
        end
    end
end
end

function gap_s = resolve_t2ta_spatial_gap(snapshots)
% RESOLVE_T2TA_SPATIAL_GAP 从空间快照时刻估计连续平台航迹允许的最大间隔。
%
% 输入：
%   snapshots - t2tf_3d_spatial_log.snapshots结构数组，正式schema含time字段。
%
% 输出：
%   gap_s     - 正有限秒数。采用全部相邻正时间差的中位数乘1.5；无法读取至少
%               两个有效时刻时回退1.5 s，兼容当前1 Hz正式空间日志。
%
% 使用中位数可忽略个别写盘抖动或丢帧，1.5倍容差与二维站级连续段语义一致。
gap_s = 1.5;
if ~isstruct(snapshots) || isempty(snapshots) || ~isfield(snapshots, 'time')
    return;
end
times = [snapshots.time];
times = unique(double(times(isfinite(times))), 'sorted');
positive_differences = diff(times);
positive_differences = positive_differences(positive_differences > 0);
if ~isempty(positive_differences)
    gap_s = 1.5 * median(positive_differences);
end
end

function [logs, gt, sim_config, meta, spatial_file] = ...
        load_t2ta_analysis_inputs(mat_file_path)
% LOAD_T2TA_ANALYSIS_INPUTS 读取微观日志、元数据和同批次真值配置。
%
% 输入为t2tf_micro_log.mat字符路径或标量字符串；输出规范化事件、真值、配置、
% 可空元数据和同目录空间日志路径。微观日志或轻量真值文件缺失/损坏时抛稳定
% T2TA错误标识；空间文件在此不加载，留给三维按钮惰性处理。
if isstring(mat_file_path) && isscalar(mat_file_path)
    mat_file_path = char(mat_file_path);
end
if ~ischar(mat_file_path) || ~exist(mat_file_path, 'file')
    error('T2TA:MissingMicroLog', '未找到微观日志: %s。', string(mat_file_path));
end
results_dir = fileparts(mat_file_path);
lite_file = fullfile(results_dir, 'sim_results_lite.mat');
spatial_file = fullfile(results_dir, 't2tf_3d_spatial_log.mat');
variables = whos('-file', mat_file_path);
names = {variables.name};
requested = {'t2tf_micro_logs'};
if ismember('t2tf_micro_log_meta', names)
    requested{end + 1} = 't2tf_micro_log_meta';
end
data = load(mat_file_path, requested{:});
if ~isfield(data, 't2tf_micro_logs') || ...
        ~isstruct(data.t2tf_micro_logs) || isempty(data.t2tf_micro_logs)
    error('T2TA:EmptyMicroLog', '微观日志为空或类型无效。');
end
logs = normalize_t2ta_events(data.t2tf_micro_logs);
meta = struct();
if isfield(data, 't2tf_micro_log_meta') && ...
        isstruct(data.t2tf_micro_log_meta) && ...
        isscalar(data.t2tf_micro_log_meta)
    meta = data.t2tf_micro_log_meta;
end
if ~exist(lite_file, 'file')
    error('T2TA:MissingTruth', '未找到同批次真值文件: %s。', lite_file);
end
lite = load(lite_file, 'lite_results');
if ~isfield(lite, 'lite_results') || ...
        ~isfield(lite.lite_results, 'ground_truth') || ...
        ~isfield(lite.lite_results, 'sim_config')
    error('T2TA:InvalidTruth', '轻量真值文件缺少ground_truth或sim_config。');
end
gt = lite.lite_results.ground_truth;
sim_config = lite.lite_results.sim_config;
end

function logs = normalize_t2ta_events(logs)
% NORMALIZE_T2TA_EVENTS 为旧单站日志补充阶段G显示所需的类型稳定字段。
%
% 输入：
%   logs - 非空T2TA微观事件struct数组。最少必须包含time、true_id、
%          ground_id、platform_id和status。
%
% 输出：
%   logs - 按arrival_time、station_id、packet_sequence和station_track_id
%          稳定排序的事件数组；旧日志显式按GR1和ground_id降级。
%
% 兼容与错误行为：
%   基础字段缺失时抛T2TA:InvalidMicroLog，不从source文本推测。旧日志没有
%   effective_*字段时，才由旧association_confirmed/platform字段复制语义；
%   正式schema v3若明确写effective_association_confirmed=false，绝不能再被
%   同事件旧兼容字段association_confirmed=true反向覆盖。
required = {'time', 'true_id', 'ground_id', 'platform_id', 'status'};
missing = required(~isfield(logs, required));
if ~isempty(missing)
    error('T2TA:InvalidMicroLog', '微观日志缺少基础字段: %s。', ...
        strjoin(missing, ', '));
end
had_effective_confirmation = isfield(logs, ...
    'effective_association_confirmed');
had_effective_platform_id = isfield(logs, 'effective_platform_id');
had_effective_platform_true_id = isfield(logs, ...
    'effective_platform_true_id');
defaults = struct('arrival_time', NaN, 'sample_time', NaN, ...
    'packet_sequence', 0, 'station_id', 1, 'station_track_id', -1, ...
    'association_stage', 'platform', 'assignment_method', 'legacy', ...
    'platform_true_id', -1, 'effective_platform_id', -1, ...
    'effective_platform_true_id', -1, ...
    'effective_association_confirmed', false, ...
    'expected_platform_present', true, 'decision_outcome', '', ...
    'window_hits', 0, 'association_confirmed', false, ...
    'window_str', '', 'ground_pos_ecef', [NaN NaN NaN], ...
    'platform_assoc_pos_ecef', [NaN NaN NaN], ...
    'platform_assoc_vel_ecef', [NaN NaN NaN], ...
    'platform_state_time', NaN, 'd2', Inf);
fields = fieldnames(defaults);
for field_index = 1:numel(fields)
    name = fields{field_index};
    if isfield(logs, name), continue; end
    for event_index = 1:numel(logs)
        logs(event_index).(name) = defaults.(name);
    end
end
for event_index = 1:numel(logs)
    event = logs(event_index);
    if ~isfinite(event.arrival_time), logs(event_index).arrival_time = event.time; end
    if ~isfinite(event.sample_time), logs(event_index).sample_time = event.time; end
    if event.station_track_id <= 0
        logs(event_index).station_track_id = event.ground_id;
    end
    if event.station_id < 1, logs(event_index).station_id = 1; end
    logs(event_index).station_id = round(logs(event_index).station_id);
    if ~had_effective_confirmation
        logs(event_index).effective_association_confirmed = ...
            logical_value(event.association_confirmed, false);
    end
    if ~had_effective_platform_id
        logs(event_index).effective_platform_id = event.platform_id;
    end
    if ~had_effective_platform_true_id
        logs(event_index).effective_platform_true_id = event.platform_true_id;
    end
end
% 正式多站离线展示允许地面侧真值暂时未知：只要当帧或最终平台侧存在合法
% 真值，该事件仍然影响对应物理目标，不能在规范化阶段提前删除。
valid = arrayfun(@(event) ~isempty(t2ta_event_truth_ids(event)), logs);
logs = logs(valid);
[~, order] = sortrows([[logs.arrival_time]', [logs.station_id]', ...
    [logs.packet_sequence]', [logs.station_track_id]'], [1 2 3 4]);
logs = logs(order);
end

function station_ids = resolve_t2ta_station_ids(logs, meta, sim_config)
% RESOLVE_T2TA_STATION_IDS 合并配置、元数据和事件站号并确定全局颜色顺序。
%
% 输入为规范化事件、可空元数据和仿真配置；输出所有合法正站号的确定性升序
% 并集。配置中暂未产生事件的站仍会保留页签/颜色，便于查看无数据状态。
configured = zeros(1, 0);
if isfield(sim_config, 'ground_radars') && ...
        isstruct(sim_config.ground_radars) && isfield(sim_config.ground_radars, 'id')
    configured = [sim_config.ground_radars.id];
end
meta_ids = zeros(1, 0);
if isfield(meta, 'station_ids') && isnumeric(meta.station_ids)
    meta_ids = meta.station_ids;
end
station_ids = unique([configured, meta_ids, [logs.station_id]], 'sorted');
station_ids = station_ids(isfinite(station_ids) & station_ids >= 1);
end

function target_ids = resolve_t2ta_physical_target_ids(logs)
% RESOLVE_T2TA_PHYSICAL_TARGET_IDS 汇总事件两侧涉及的全部物理真值目标。
%
% 输入：
%   logs       - 已规范化T2TA微观事件struct数组，可为空；
%
% 输出：
%   target_ids - 地面侧true_id、当帧platform_true_id和最终生效
%                effective_platform_true_id中全部合法正整数的升序并集。
%
% 设计边界：
%   本函数只服务离线分析页面和三维诊断，不修改在线关联结果。错联事件的两侧
%   真值会同时进入集合，使同一事件能够分别出现在两个受影响物理目标页面；
%   这属于展示归属，不代表总体统计重复计数。非法、未知和非正ID被忽略。
% 先让每条事件产生一个至多含三个ID的小向量，再一次性展开。这样既保持事件
% 原顺序与字段级去重语义，也避免在大规模1 Hz日志中循环扩展数值数组。
event_truth_ids = arrayfun(@t2ta_event_truth_ids, logs, ...
    'UniformOutput', false);
target_ids = [event_truth_ids{:}];
target_ids = unique(target_ids, 'sorted');
end

function involved = t2ta_event_involves_target(event, target_id)
% T2TA_EVENT_INVOLVES_TARGET 判断事件任一关联侧是否涉及指定物理目标。
%
% 输入：
%   event     - 单条规范化T2TA微观事件；
%   target_id - 当前物理目标正整数真值ID。
%
% 输出：
%   involved  - logical标量。地面侧、当帧平台侧或最终平台侧任一真值等于
%               target_id时为true，否则为false。
%
% 口径说明：
%   正确关联通常只涉及一个目标；错联可能同时涉及两个目标。页面上两侧均纳入，
%   但判决样式仍统一使用“错联”红叉，不引入出向/入向角色术语。
involved = isnumeric(target_id) && isscalar(target_id) && ...
    isfinite(target_id) && target_id > 0 && ...
    any(t2ta_event_truth_ids(event) == target_id);
end

function involved = t2ta_event_involves_any_target(event, target_ids)
% T2TA_EVENT_INVOLVES_ANY_TARGET 判断事件是否涉及任一用户选择的物理目标。
%
% 输入：
%   event      - 单条规范化T2TA微观事件；
%   target_ids - 用户在三维窗口中选择的物理目标ID向量。
%
% 输出：
%   involved   - logical标量；两侧真值集合与target_ids存在交集时为true。
%
% 空选择或事件两侧均无合法真值时返回false。本函数只产生选择掩码，不复制
% 日志事件，因此一条同时涉及两个已选目标的错联事件在三维窗口仍只绘制一次。
event_ids = t2ta_event_truth_ids(event);
involved = ~isempty(event_ids) && any(ismember(event_ids, target_ids));
end

function truth_ids = t2ta_event_truth_ids(event)
% T2TA_EVENT_TRUTH_IDS 提取一条关联事件地面侧与平台侧的合法真值集合。
%
% 输入：
%   event     - 单条T2TA微观事件，可来自正式或兼容旧日志；
%
% 输出：
%   truth_ids - 1×N升序去重正整数向量，最多包含地面侧true_id、当帧平台侧
%               platform_true_id及最终平台侧effective_platform_true_id三项。
%
% 异常行为：
%   字段缺失、非数值、非标量、非有限或非正时忽略。平台候选与最终生效平台
%   可能不同，二者都保留，避免同站冲突结算期间漏掉任何被影响物理目标。
field_names = {'true_id', 'platform_true_id', ...
    'effective_platform_true_id'};
truth_ids = zeros(1, 0);
for field_index = 1:numel(field_names)
    name = field_names{field_index};
    if ~isfield(event, name)
        continue;
    end
    value = event.(name);
    if isnumeric(value) && isscalar(value) && isfinite(value) && value > 0
        truth_ids(end + 1) = round(double(value)); %#ok<AGROW>
    end
end
truth_ids = unique(truth_ids, 'sorted');
end

function outcome = t2ta_display_outcome(event)
% T2TA_DISPLAY_OUTCOME 优先读取schema v3判决类别并兼容旧状态/窗口字段。
%
% 输入为规范化单事件；输出一个互斥类别字符向量。正式decision_outcome合法时
% 原样使用；旧日志才根据最终确认、真值、原status和正/负机会降级重构。
outcome = text_value(event.decision_outcome, '');
valid = {'confirmed_correct', 'confirmed_wrong', 'confirmed_unknown', ...
    'establishing_correct', 'establishing_wrong', 'rejected_expected', ...
    'correct_rejection', 'unevaluable'};
if any(strcmp(outcome, valid)), return; end
confirmed = event_is_confirmed(event);
effective_true = event.effective_platform_true_id;
if effective_true <= 0, effective_true = event.platform_true_id; end
if confirmed
    if effective_true == event.true_id
        outcome = 'confirmed_correct';
    elseif effective_true > 0
        outcome = 'confirmed_wrong';
    else
        outcome = 'confirmed_unknown';
    end
elseif strcmp(event.status, 'correct')
    outcome = 'establishing_correct';
elseif strcmp(event.status, 'false_alarm')
    outcome = 'establishing_wrong';
elseif strcmp(event.status, 'rejected') && event.expected_platform_present
    outcome = 'rejected_expected';
elseif strcmp(event.status, 'rejected')
    outcome = 'correct_rejection';
else
    outcome = 'unevaluable';
end
end

function confirmed = event_is_confirmed(event)
% EVENT_IS_CONFIRMED 读取规范化后的最终生效关联确认状态。
%
% 输入：
%   event     - normalize_t2ta_events输出的单条事件。
%
% 输出：
%   confirmed - 逻辑标量，只反映本报文结算后仍在账本中生效的确认关联。
%
% 关键语义：
%   旧日志的association_confirmed/window_hits已在规范化阶段一次性迁移到
%   effective_association_confirmed。这里禁止再次回退，否则正式schema v3中
%   “本帧原分配曾确认、结算后已降级”的事件会被错误画成确认关联。
confirmed = logical_value(event.effective_association_confirmed, false);
end

function key = t2ta_hypothesis_key(event)
% T2TA_HYPOTHESIS_KEY 构造站级成员—生效平台假设的显示分组键。
%
% 输入为单事件；输出`S<站>_G<本站批号>_P<平台批号>`。分隔文本保证跨站
% 同批号及同成员不同平台假设在详细图中始终分行。
key = sprintf('S%d_G%d_P%d', event.station_id, event.station_track_id, ...
    t2ta_effective_platform_id(event));
end

function platform_id = t2ta_effective_platform_id(event)
% T2TA_EFFECTIVE_PLATFORM_ID 读取生效平台批号，未确认时回退本帧分配批号。
%
% 输入为规范化事件；输出用于显示分组的平台批号。正式生效ID为正时优先；
% 否则使用本帧候选平台，使建立中事件仍可显示其尝试关联对象。
platform_id = event.effective_platform_id;
if platform_id <= 0, platform_id = event.platform_id; end
end

function gap_s = t2ta_station_gap(meta, station_id)
% T2TA_STATION_GAP 根据本站发送周期计算允许连续绘线的最大报文间隔。
%
% 输入为日志元数据和真实站号；输出单位s，取本站周期×1.5加浮点余量。
% 元数据缺失时按旧单站1 s回退。该阈值只控制绘线，不改变事件或统计。
interval = 1.0;
if isfield(meta, 'station_ids') && isfield(meta, 'station_datalink_interval_s')
    index = find(meta.station_ids == station_id, 1);
    if ~isempty(index) && index <= numel(meta.station_datalink_interval_s) && ...
            isfinite(meta.station_datalink_interval_s(index)) && ...
            meta.station_datalink_interval_s(index) > 0
        interval = meta.station_datalink_interval_s(index);
    end
elseif isfield(meta, 'datalink_interval_s') && ...
        isnumeric(meta.datalink_interval_s) && isscalar(meta.datalink_interval_s) && ...
        isfinite(meta.datalink_interval_s) && meta.datalink_interval_s > 0
    interval = meta.datalink_interval_s;
end
gap_s = interval * 1.5 + 1e-9;
end

function offsets = station_lane_offsets(count)
% STATION_LANE_OFFSETS 在目标主行内生成对称站级子行偏移。
%
% 输入为雷达站数量；输出与站号顺序同长、位于±0.34内的偏移。单站返回0，
% 多站等间隔展开以在不增加目标行数的情况下保留站间可见差异。
if count <= 1, offsets = 0; else, offsets = linspace(-0.34, 0.34, count); end
end

function [times_out, values_out] = segmented_series(times, values, max_gap_s)
% SEGMENTED_SERIES 在缺包或长时间断点处插入NaN，禁止错误连续连线。
%
% 输入为等长时间/值向量和最大连续间隔(s)；输出按时间排序并在断点插入NaN
% 的行向量。空输入返回NaN，函数不插值、不补报文。
times = double(times(:)'); values = double(values(:)');
if isempty(times), times_out = NaN; values_out = NaN; return; end
[times, order] = sort(times); values = values(order);
breaks = find(diff(times) > max_gap_s);
times_out = times; values_out = values;
for index = numel(breaks):-1:1
    insertion = breaks(index) + 1;
    times_out = [times_out(1:insertion-1), NaN, times_out(insertion:end)];
    values_out = [values_out(1:insertion-1), NaN, values_out(insertion:end)];
end
end

function set_graphics_visible(handles, visible)
% SET_GRAPHICS_VISIBLE 批量切换仍有效图元的Visible属性。
%
% 输入为可空图形句柄数组和逻辑显示状态；输出为空。已被关闭的无效句柄会
% 跳过，函数不删除图元、不重新加载数据，适合三维复选框高频调用。
if isempty(handles), return; end
if visible, state = 'on'; else, state = 'off'; end
for index = 1:numel(handles)
    if isgraphics(handles(index)), handles(index).Visible = state; end
end
end

function valid = validate_spatial_log(spatial)
% VALIDATE_SPATIAL_LOG 验证三维日志具备可遍历的快照数组。
%
% 输入为MAT文件中的空间日志变量；输出逻辑标量。当前三维查看至少需要一个
% struct快照，空reset日志返回false并由调用方给出“尚无空间快照”提示。
valid = isstruct(spatial) && isscalar(spatial) && ...
    isfield(spatial, 'snapshots') && isstruct(spatial.snapshots) && ...
    ~isempty(spatial.snapshots);
end

function [ecef, sample_times] = extract_spatial_track( ...
        snapshots, field_name, track_id, station_id)
% EXTRACT_SPATIAL_TRACK 从1 Hz快照提取平台或复合地面航迹位置与时刻。
%
% 输入为快照数组、目标字段名、航迹批号和可选站号；输出N×3 ECEF(m)及其
% 1×N快照时刻(s)。
% station_id为NaN时只按id查平台航迹，为有限值时同时按站号筛选地面航迹；
% 缺字段、非法位置或非法快照时刻被跳过，不插值补点。两个输出严格同序等长，
% 使调用方可以依据真实快照缺口切分平台航迹段并标注每段起点。
ecef = zeros(0, 3);
sample_times = zeros(1, 0);
for snapshot_index = 1:numel(snapshots)
    if ~isfield(snapshots(snapshot_index), field_name), continue; end
    if ~isfield(snapshots(snapshot_index), 'time') || ...
            ~isnumeric(snapshots(snapshot_index).time) || ...
            ~isscalar(snapshots(snapshot_index).time) || ...
            ~isfinite(snapshots(snapshot_index).time)
        continue;
    end
    items = snapshots(snapshot_index).(field_name);
    if ~isstruct(items) || isempty(items) || ~isfield(items, 'id'), continue; end
    mask = [items.id] == track_id;
    if isfinite(station_id) && isfield(items, 'station_id')
        mask = mask & [items.station_id] == station_id;
    end
    index = find(mask, 1);
    if isempty(index) || ~isfield(items, 'pos_ecef'), continue; end
    position = items(index).pos_ecef;
    if isnumeric(position) && numel(position) == 3 && all(isfinite(position))
        ecef(end + 1, :) = reshape(position, 1, 3); %#ok<AGROW>
        sample_times(end + 1) = double(snapshots(snapshot_index).time); %#ok<AGROW>
    end
end
% 空间日志通常已经按时刻升序写入，但离线文件可能经过拼接或人工截取。这里
% 统一排序并去除重复时刻，保证断段判定与段首下标都具有严格、确定的时间语义。
if ~isempty(sample_times)
    [sample_times, order] = sort(sample_times);
    ecef = ecef(order, :);
    [sample_times, unique_index] = unique(sample_times, 'stable');
    ecef = ecef(unique_index, :);
end
end

function [truth_series, truth_ids] = resolve_t2ta_platform_truth_series( ...
        snapshots, platform_id, logs, sample_times)
% RESOLVE_T2TA_PLATFORM_TRUTH_SERIES 重建平台空间航迹逐点真值时间序列。
%
% 输入：
%   snapshots   - 1 Hz三维空间快照数组；
%   platform_id - 待重建的平台航迹批号；
%   logs        - 本批次全部规范化T2TA微观事件；
%   sample_times- 当前平台空间航迹的严格升序快照时刻(s)。
%
% 输出：
%   truth_series - 与sample_times同长的列向量，元素为平台侧真值ID，未知为NaN；
%   truth_ids    - truth_series中全部有限正真值ID的升序行向量。
%
% 数据来源和优先级：
%   1. 空间快照若保存同批号`target_id_true`，作为最高优先级逐帧探针；
%   2. 旧快照缺少该字段时，从全量微观日志的platform_true_id及最终生效的
%      effective_platform_true_id恢复。当前候选平台使用platform_state_time，
%      只有生效平台与本帧候选不同才回退sample_time/arrival_time；
%   3. 同一时刻同一优先级出现互相冲突的多个真值时，该时刻保持未知，不任意
%      选择。有效探针按“上一个已知身份保持到下一次变化”对齐到1 Hz空间点；
%      首个探针以前按首个已知身份回填，使完整平台寿命可以连续分段展示。
%
% 真值隔离：
%   本函数只读取平台侧离线探针，绝不读取地面端true_id作为平台身份；输出只
%   用于三维着色和文字，不进入在线门限、代价矩阵、M/N确认或融合状态。
sample_times = double(sample_times(:));
truth_series = NaN(size(sample_times));
truth_ids = zeros(1, 0);
observations = zeros(0, 3); % [time_s, truth_id, source_priority]

for snapshot_index = 1:numel(snapshots)
    snapshot = snapshots(snapshot_index);
    if ~isfield(snapshot, 'time') || ~isnumeric(snapshot.time) || ...
            ~isscalar(snapshot.time) || ~isfinite(snapshot.time) || ...
            ~isfield(snapshot, 'platform_tracks')
        continue;
    end
    tracks = snapshot.platform_tracks;
    if ~isstruct(tracks) || isempty(tracks) || ~isfield(tracks, 'id') || ...
            ~isfield(tracks, 'target_id_true')
        continue;
    end
    matches = find([tracks.id] == platform_id);
    for match_index = matches(:)'
        truth_id = tracks(match_index).target_id_true;
        if isnumeric(truth_id) && isscalar(truth_id) && ...
                isfinite(truth_id) && truth_id > 0
            observations(end + 1, :) = [double(snapshot.time), ...
                round(double(truth_id)), 2]; %#ok<AGROW>
        end
    end
end

for event_index = 1:numel(logs)
    event = logs(event_index);
    if isfield(event, 'platform_id') && ...
            isfield(event, 'platform_true_id') && ...
            isnumeric(event.platform_id) && isscalar(event.platform_id) && ...
            event.platform_id == platform_id && ...
            isnumeric(event.platform_true_id) && ...
            isscalar(event.platform_true_id) && ...
            isfinite(event.platform_true_id) && event.platform_true_id > 0
        event_time = resolve_t2ta_platform_truth_event_time(event, true);
        if isfinite(event_time)
            observations(end + 1, :) = [event_time, ...
                round(double(event.platform_true_id)), 1]; %#ok<AGROW>
        end
    end
    if isfield(event, 'effective_platform_id') && ...
            isfield(event, 'effective_platform_true_id') && ...
            isnumeric(event.effective_platform_id) && ...
            isscalar(event.effective_platform_id) && ...
            event.effective_platform_id == platform_id && ...
            isnumeric(event.effective_platform_true_id) && ...
            isscalar(event.effective_platform_true_id) && ...
            isfinite(event.effective_platform_true_id) && ...
            event.effective_platform_true_id > 0
        use_platform_state_time = isfield(event, 'platform_id') && ...
            isnumeric(event.platform_id) && isscalar(event.platform_id) && ...
            event.platform_id == platform_id;
        event_time = resolve_t2ta_platform_truth_event_time( ...
            event, use_platform_state_time);
        if isfinite(event_time)
            observations(end + 1, :) = [event_time, ...
                round(double(event.effective_platform_true_id)), 1]; %#ok<AGROW>
        end
    end
end
if isempty(observations) || isempty(sample_times)
    return;
end

observations = sortrows(observations, [1 -3 2]);
observation_times = unique(observations(:, 1), 'sorted');
resolved_truths = NaN(size(observation_times));
ambiguous_times = zeros(0, 1);
for time_index = 1:numel(observation_times)
    at_time = observations(observations(:, 1) == ...
        observation_times(time_index), :);
    highest_priority = max(at_time(:, 3));
    candidates = unique(at_time(at_time(:, 3) == highest_priority, 2));
    if isscalar(candidates)
        resolved_truths(time_index) = candidates;
    else
        ambiguous_times(end + 1, 1) = ...
            observation_times(time_index); %#ok<AGROW>
    end
end
valid_observation = isfinite(resolved_truths) & resolved_truths > 0;
valid_times = observation_times(valid_observation);
valid_truths = resolved_truths(valid_observation);
if isempty(valid_times)
    return;
end

for sample_index = 1:numel(sample_times)
    observation_index = find(valid_times <= sample_times(sample_index), ...
        1, 'last');
    if isempty(observation_index)
        observation_index = 1;
    end
    truth_series(sample_index) = valid_truths(observation_index);
end
time_tolerance = max(1e-6, 64 * eps(max(1, max(abs(sample_times)))));
for ambiguous_index = 1:numel(ambiguous_times)
    exact_sample = abs(sample_times - ambiguous_times(ambiguous_index)) <= ...
        time_tolerance;
    truth_series(exact_sample) = NaN;
end
truth_ids = unique(round(truth_series( ...
    isfinite(truth_series) & truth_series > 0)))';
end

function event_time = resolve_t2ta_platform_truth_event_time( ...
        event, prefer_platform_state_time)
% RESOLVE_T2TA_PLATFORM_TRUTH_EVENT_TIME 选择平台真值探针的空间对齐时刻。
%
% 输入单条规范化微观事件和是否优先使用platform_state_time的逻辑值；输出
% 有限时刻(s)或NaN。当前候选平台身份优先与实际候选平台状态时刻对齐；若
% 最终生效平台不同于候选，则优先使用sample_time，避免把候选平台的状态时刻
% 错套给另一平台批号。之后依次回退arrival_time、time和platform_state_time。
% 函数只确定离线绘图横向时标，不改变报文时间或在线状态。
if prefer_platform_state_time
    field_names = {'platform_state_time', 'sample_time', ...
        'arrival_time', 'time'};
else
    field_names = {'sample_time', 'arrival_time', 'time', ...
        'platform_state_time'};
end
event_time = NaN;
for field_index = 1:numel(field_names)
    field_name = field_names{field_index};
    if ~isfield(event, field_name), continue; end
    value = event.(field_name);
    if isnumeric(value) && isscalar(value) && isfinite(value)
        event_time = double(value);
        return;
    end
end
end

function ecef = extract_spatial_ownship(snapshots)
% EXTRACT_SPATIAL_OWNSHIP 提取全部有效载机ECEF位置快照。
%
% 输入为1 Hz空间快照；输出N×3 ECEF(m)，保持快照顺序。缺失、非3维或含
% 非有限值的位置被跳过，空结果允许三维图只展示目标航迹。
ecef = zeros(0, 3);
for index = 1:numel(snapshots)
    if ~isfield(snapshots(index), 'ownship_pos_ecef'), continue; end
    position = snapshots(index).ownship_pos_ecef;
    if isnumeric(position) && numel(position) == 3 && all(isfinite(position))
        ecef(end + 1, :) = reshape(position, 1, 3); %#ok<AGROW>
    end
end
end

function ecef = extract_truth_ecef(trajectory)
% EXTRACT_TRUTH_ECEF 规范化单目标真值轨迹为N×3有效ECEF矩阵。
%
% 输入为含time和pos_ecef的单目标真值struct；输出N×3 ECEF(m)。函数兼容
% 3×N/N×3存储，只取时间与位置共同存在且有限的样本，不做外推。
ecef = zeros(0, 3);
if ~isstruct(trajectory) || ~isfield(trajectory, 'time') || ...
        ~isfield(trajectory, 'pos_ecef') || ~isnumeric(trajectory.time) || ...
        ~isnumeric(trajectory.pos_ecef)
    return;
end
position = trajectory.pos_ecef;
if size(position, 1) ~= 3 && size(position, 2) == 3, position = position'; end
if size(position, 1) ~= 3, return; end
count = min(numel(trajectory.time), size(position, 2));
valid = isfinite(trajectory.time(1:count)) & ...
    all(isfinite(position(:, 1:count)), 1);
ecef = position(:, valid)';
end

function enu = ecef_to_enu_matrix(ecef, ref_ecef, ref_lla)
% ECEF_TO_ENU_MATRIX 将N×3 ECEF点转换为N×3局部ENU坐标。
%
% 输入ECEF和参考ECEF单位m，参考LLA单位deg/deg/m；输出`[E,N,U]`单位m。
% 允许3×N输入，空输入返回0×3，样本顺序保持不变。
if isempty(ecef), enu = zeros(0, 3); return; end
ecef = double(ecef);
if size(ecef, 2) ~= 3 && size(ecef, 1) == 3, ecef = ecef'; end
enu = NaN(size(ecef, 1), 3);
for index = 1:size(ecef, 1)
    ned = ecef_to_ned(ecef(index, :), ref_ecef, ref_lla);
    enu(index, :) = [ned(2), ned(1), -ned(3)];
end
end

function value = text_value(candidate, fallback)
% TEXT_VALUE 将标量字符串或字符向量规范为字符向量。
%
% 输入candidate和字符回退值；输出字符向量。非标量字符串及其他类型不隐式
% 转换，直接使用fallback，以免界面把损坏的数组字段显示为错误类别。
value = fallback;
if isstring(candidate) && isscalar(candidate)
    value = char(candidate);
elseif ischar(candidate)
    value = candidate;
end
end

function value = logical_value(candidate, fallback)
% LOGICAL_VALUE 将逻辑/有限数值标量规范为logical，非法时使用回退值。
%
% 输入允许logical或有限数值标量；输出逻辑值。数值0为false、非0为true；
% 文本和非标量不猜测，使用调用方指定回退值。
value = fallback;
if islogical(candidate) && isscalar(candidate)
    value = candidate;
elseif isnumeric(candidate) && isscalar(candidate) && isfinite(candidate)
    value = candidate ~= 0;
end
end

function close_progress_dialog(dialog)
% CLOSE_PROGRESS_DIALOG 安全关闭可能已被父窗口销毁的进度框。
%
% 输入为可空uiprogressdlg句柄；输出为空。父窗口提前关闭会同时销毁进度框，
% 因此函数在try/catch中检查有效性，清理异常不得覆盖真正的数据加载异常。
try
    if ~isempty(dialog) && isvalid(dialog), close(dialog); end
catch
    % 父窗口关闭时MATLAB会自动销毁进度框，无需再次处理。
end
end
