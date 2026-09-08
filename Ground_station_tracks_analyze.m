function Ground_station_tracks_analyze(log_file_path)
% GROUND_STATION_TRACKS_ANALYZE 展示多雷达站对物理目标的独立跟踪过程。
%
% 职责：
%   读取阶段G的1 Hz站级确认航迹快照，使用复合身份(station_id,
%   station_track_id)重构各站航迹生命周期，并提供目标分页总览、全部站对比、
%   每站详细分页、目标多选和带雷达站筛选的三维航迹窗口。
%
% 输入：
%   log_file_path - 可选，t2tf_raw_gr_log.mat路径。省略时读取项目results目录。
%                   同目录必须存在sim_results_lite.mat以提供真值和坐标配置。
%
% 输出：
%   无。创建“地面雷达跟踪效果展示（多雷达站）”uifigure。
%
% 身份与显示约束：
%   - 各站批号均可从1开始，任何查找都必须同时比较站号和本站批号；
%   - 同一物理目标在宏观图中按雷达站占多个微型子行，颜色跨页面保持一致；
%   - 站级批号切换通过线段断开体现，详细页再展开每个批号；
%   - “本秒保存但无航迹”与“日志缺帧”不被混为同一种状态；
%   - true_id只用于离线评估和绘图，不参与在线跟踪或融合。
project_root = fileparts(mfilename('fullpath'));
addpath(genpath(project_root), '-begin');
if nargin < 1 || isempty(log_file_path)
    log_file_path = fullfile(project_root, 'results', 't2tf_raw_gr_log.mat');
end
[raw_logs, raw_meta, gt, sim_config] = ...
    load_ground_analysis_inputs(log_file_path);
ref_lla = sim_config.ref_lla;
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
[track_db, target_db, station_ids, max_time, snapshot_gap_s] = ...
    build_ground_track_database(raw_logs, raw_meta, sim_config, ...
    ref_ecef, ref_lla);

target_ids = sort(cell2mat(keys(target_db)));
if isempty(target_ids)
    error('T2TA:EmptyGroundTrackLog', ...
        '日志中没有具有有效物理真值ID的地面站确认航迹。');
end
station_colors = lines(max(1, numel(station_ids)));

fig = uifigure('Name', '地面雷达跟踪效果展示（多雷达站）', ...
    'Position', [40, 40, 1500, 900], 'Color', 'w', 'Visible', 'off');
main = uigridlayout(fig, [2, 1], 'RowHeight', {'3x', '2x'}, ...
    'Padding', [12 12 12 12], 'RowSpacing', 8);

macro_tabs = uitabgroup(main);
macro_tabs.Layout.Row = 1;

detail_panel = uipanel(main, 'Title', '分雷达站跟踪细节与三维多选', ...
    'FontWeight', 'bold', 'BackgroundColor', [0.97 0.98 0.99]);
detail_panel.Layout.Row = 2;
detail_grid = uigridlayout(detail_panel, [2, 3], ...
    'RowHeight', {34, '1x'}, 'ColumnWidth', {'1x', 145, 165}, ...
    'Padding', [6 6 6 6]);
detail_title = uilabel(detail_grid, 'Text', '', 'FontSize', 13, ...
    'FontWeight', 'bold', 'FontColor', [0.05 0.35 0.65]);
detail_title.Layout.Row = 1;
detail_title.Layout.Column = 1;

detail_tabs = uitabgroup(detail_grid);
detail_tabs.Layout.Row = 2;
detail_tabs.Layout.Column = 1;
[detail_axes, detail_scroll_containers, detail_station_ids] = create_ground_detail_tabs( ...
    detail_tabs, station_ids);

target_table = uitable(detail_grid, 'ColumnName', ...
    {'选', '物理目标'}, 'ColumnWidth', {35, 90}, ...
    'ColumnEditable', [true false], 'RowName', {}, ...
    'Tag', 'GroundTargetSelectionTable');
target_table.Layout.Row = [1 2];
target_table.Layout.Column = 2;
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
button_3d.Layout.Row = [1 2];
button_3d.Layout.Column = 3;

% 每个物理目标还会按雷达站拆成多条微型子线。固定每页5个目标，为每个
% 目标及其四站子线保留足够纵向间距；分页只改变离线显示，不改变日志口径。
page_size = 5;
page_count = ceil(numel(target_ids) / page_size);
for page_index = 1:page_count
    first = (page_index - 1) * page_size + 1;
    last = min(page_index * page_size, numel(target_ids));
    page_targets = target_ids(first:last);
    tab = uitab(macro_tabs, 'Title', sprintf('目标 %d～%d', ...
        page_targets(1), page_targets(end)));
    ax = uiaxes(uigridlayout(tab, [1, 1], 'Padding', [2 2 2 2]));
    render_ground_macro_page(ax, page_targets, target_db, track_db, ...
        station_ids, station_colors, max_time, snapshot_gap_s);
    ax.ButtonDownFcn = @(src, event) select_ground_target_from_macro( ...
        event, page_targets, target_table, detail_title, detail_axes, ...
        detail_scroll_containers, detail_station_ids, target_db, track_db, station_ids, ...
        station_colors, max_time, snapshot_gap_s);
end

target_table.CellEditCallback = @(src, event) update_ground_3d_button( ...
    src, button_3d);
button_3d.ButtonPushedFcn = @(src, event) open_ground_3d_from_table( ...
    target_table, target_db, track_db, gt, sim_config, ref_ecef, ...
    ref_lla, station_ids, station_colors, snapshot_gap_s, fig);
% 界面结构全部创建完成后再一次性显示，使主栅格和页签内容区先取得最终
% 尺寸；这样隐藏GR页与当前页可以共享同一可靠视口高度。
fig.Visible = 'on';
drawnow;
update_ground_detail_views(detail_title, detail_axes, detail_scroll_containers, ...
    detail_station_ids, target_ids(1), target_db, track_db, station_ids, ...
    station_colors, max_time, snapshot_gap_s);
end

function [logs, meta, ground_truth, sim_config] = ...
        load_ground_analysis_inputs(log_file_path)
% LOAD_GROUND_ANALYSIS_INPUTS 读取站级快照、元数据及同批次真值配置。
%
% 输入：
%   log_file_path - t2tf_raw_gr_log.mat路径。
%
% 输出：
%   logs         - t2tf_raw_gr_logs结构数组；
%   meta         - 可选t2tf_raw_gr_log_meta，缺失时为空struct；
%   ground_truth - sim_results_lite.mat中的真值结构；
%   sim_config   - 同批次仿真配置。
if isstring(log_file_path) && isscalar(log_file_path)
    log_file_path = char(log_file_path);
end
if ~ischar(log_file_path) || ~exist(log_file_path, 'file')
    error('T2TA:MissingGroundTrackLog', '未找到站级航迹日志: %s。', ...
        string(log_file_path));
end
results_dir = fileparts(log_file_path);
lite_file = fullfile(results_dir, 'sim_results_lite.mat');
if ~exist(lite_file, 'file')
    error('T2TA:MissingGroundTruth', '未找到同批次真值文件: %s。', lite_file);
end
variables = whos('-file', log_file_path);
names = {variables.name};
requested = {'t2tf_raw_gr_logs'};
if ismember('t2tf_raw_gr_log_meta', names)
    requested{end + 1} = 't2tf_raw_gr_log_meta';
end
data = load(log_file_path, requested{:});
if ~isfield(data, 't2tf_raw_gr_logs') || ...
        ~isstruct(data.t2tf_raw_gr_logs)
    error('T2TA:InvalidGroundTrackLog', ...
        '日志缺少struct变量t2tf_raw_gr_logs。');
end
logs = data.t2tf_raw_gr_logs;
meta = struct();
if isfield(data, 't2tf_raw_gr_log_meta') && ...
        isstruct(data.t2tf_raw_gr_log_meta) && ...
        isscalar(data.t2tf_raw_gr_log_meta)
    meta = data.t2tf_raw_gr_log_meta;
end
lite = load(lite_file, 'lite_results');
if ~isfield(lite, 'lite_results') || ...
        ~isfield(lite.lite_results, 'ground_truth') || ...
        ~isfield(lite.lite_results, 'sim_config')
    error('T2TA:InvalidGroundTruth', ...
        'sim_results_lite.mat缺少ground_truth或sim_config。');
end
ground_truth = lite.lite_results.ground_truth;
sim_config = lite.lite_results.sim_config;
end

function [track_db, target_db, station_ids, max_time, gap_s] = ...
        build_ground_track_database(logs, meta, sim_config, ref_ecef, ref_lla)
% BUILD_GROUND_TRACK_DATABASE 按复合身份重构站级航迹生命周期与目标反查表。
%
% 输入：
%   logs/meta/sim_config - 原始快照、元数据和仿真配置；
%   ref_ecef/ref_lla     - ECEF到ENU转换参考原点，单位m和deg/m。
%
% 输出：
%   track_db   - char键Map，键格式S<站号>_T<本站批号>；
%   target_db  - double目标ID到复合键元胞数组的Map；
%   station_ids- 排序后的全部配置/日志站号；
%   max_time   - 横轴最大时间，单位s；
%   gap_s      - 判定离散快照连续性的最大间隔，单位s。
track_db = containers.Map('KeyType', 'char', 'ValueType', 'any');
target_db = containers.Map('KeyType', 'double', 'ValueType', 'any');
all_times = zeros(1, 0);
observed_stations = zeros(1, 0);
for frame_index = 1:numel(logs)
    frame = logs(frame_index);
    if ~isfield(frame, 'time') || ~isnumeric(frame.time) || ...
            ~isscalar(frame.time) || ~isfinite(frame.time) || ...
            ~isfield(frame, 'tracks') || ~isstruct(frame.tracks)
        continue;
    end
    all_times(end + 1) = double(frame.time); %#ok<AGROW>
    for track_index = 1:numel(frame.tracks)
        track = frame.tracks(track_index);
        station_id = ground_log_station_id(track);
        station_track_id = ground_log_track_id(track);
        true_id = ground_log_true_id(track);
        state = ground_log_state(track);
        if station_id < 1 || station_track_id < 1 || true_id <= 0 || ...
                any(~isfinite(state(1:3)))
            continue;
        end
        observed_stations(end + 1) = station_id; %#ok<AGROW>
        key = ground_identity_key(station_id, station_track_id);
        ned = ecef_to_ned(state(1:3)', ref_ecef, ref_lla);
        enu = [ned(2); ned(1); -ned(3)];
        if ~isKey(track_db, key)
            entry = struct('key', key, 'station_id', station_id, ...
                'station_track_id', station_track_id, ...
                'source', sprintf('GR%d', station_id), ...
                'times', frame.time, 'enu', enu, 'true_ids', true_id);
        else
            entry = track_db(key);
            entry.times(end + 1) = frame.time;
            entry.enu(:, end + 1) = enu;
            entry.true_ids(end + 1) = true_id;
        end
        track_db(key) = entry;
    end
end

track_keys = keys(track_db);
for key_index = 1:numel(track_keys)
    key = track_keys{key_index};
    entry = track_db(key);
    [entry.times, order] = sort(entry.times);
    entry.enu = entry.enu(:, order);
    entry.true_ids = entry.true_ids(order);
    track_db(key) = entry;
    targets = unique(entry.true_ids(entry.true_ids > 0));
    for target_id = targets
        map_key = int32(target_id);
        if isKey(target_db, map_key)
            existing = target_db(map_key);
            if ~any(strcmp(existing, key)), existing{end + 1} = key; end
            target_db(map_key) = existing;
        else
            target_db(map_key) = {key};
        end
    end
end

configured_stations = zeros(1, 0);
if isfield(sim_config, 'ground_radars') && ...
        isstruct(sim_config.ground_radars) && ...
        isfield(sim_config.ground_radars, 'id')
    configured_stations = [sim_config.ground_radars.id];
end
meta_stations = zeros(1, 0);
if isfield(meta, 'station_ids') && isnumeric(meta.station_ids)
    meta_stations = meta.station_ids;
end
station_ids = unique([configured_stations, meta_stations, ...
    observed_stations], 'sorted');
station_ids = station_ids(isfinite(station_ids) & station_ids >= 1);
if isempty(station_ids), station_ids = 1; end

max_time = max([all_times, 1]);
if isfield(sim_config, 't_total') && isnumeric(sim_config.t_total) && ...
        isscalar(sim_config.t_total) && isfinite(sim_config.t_total)
    max_time = max(max_time, sim_config.t_total);
end
gap_s = 1.5;
if isfield(meta, 'snapshot_interval_s') && ...
        isnumeric(meta.snapshot_interval_s) && ...
        isscalar(meta.snapshot_interval_s) && ...
        isfinite(meta.snapshot_interval_s) && meta.snapshot_interval_s > 0
    gap_s = meta.snapshot_interval_s * 1.5 + 1e-9;
elseif numel(unique(all_times)) > 1
    gaps = diff(unique(all_times));
    gaps = gaps(gaps > 0);
    if ~isempty(gaps), gap_s = median(gaps) * 1.5 + 1e-9; end
end
end

function render_ground_macro_page(ax, target_ids, target_db, track_db, ...
        station_ids, station_colors, max_time, gap_s)
% RENDER_GROUND_MACRO_PAGE 绘制一页目标—雷达站微型子行跟踪总览。
%
% 输入：
%   ax             - 当前目标分页的UIAxes；
%   target_ids     - 本页物理真值ID，最多5个；
%   target_db      - 物理目标到复合航迹键列表的反查Map；
%   track_db       - 复合键到站级航迹历史的Map；
%   station_ids    - 全局稳定升序站号；
%   station_colors - 与station_ids同行对应的RGB颜色；
%   max_time       - 横轴上限，单位s；
%   gap_s          - 快照连续性阈值，单位s。
%
% 输出：
%   无。函数清空并重绘ax；每个物理目标占一个主行，各站使用对称微型子行。
%   同站多批号共享颜色但按各自有效时间绘制，红叉表示该复合航迹当时对应
%   其他物理目标。真值只用于离线着色，不参与任何在线跟踪。
cla(ax); hold(ax, 'on'); grid(ax, 'on');
offsets = station_lane_offsets(numel(station_ids));
for row = 1:numel(target_ids)
    plot(ax, [0 max_time], [row row], '-', 'Color', [0.90 0.90 0.90], ...
        'LineWidth', 1, 'HitTest', 'off');
    keys_for_target = target_db(target_ids(row));
    for key_index = 1:numel(keys_for_target)
        entry = track_db(keys_for_target{key_index});
        station_index = find(station_ids == entry.station_id, 1);
        if isempty(station_index), continue; end
        mask = entry.true_ids == target_ids(row);
        [times, values] = segmented_series(entry.times(mask), ...
            repmat(row + offsets(station_index), 1, sum(mask)), gap_s);
        plot(ax, times, values, '.-', ...
            'Color', station_colors(station_index, :), ...
            'LineWidth', 3.2, 'MarkerSize', 8, 'HitTest', 'off');
    end
end
% 使用与体系级关联总览一致的目标分区边界。分隔线位于相邻目标微型子行
% 之间，既不遮挡四站状态，也不参与鼠标命中和任何离线统计。
for boundary_index = 1:(numel(target_ids) - 1)
    boundary_y = boundary_index + 0.5;
    plot(ax, [0 max_time], [boundary_y boundary_y], '-', ...
        'Color', [0.48 0.48 0.48], 'LineWidth', 1.35, ...
        'HitTest', 'off', 'Tag', 'GroundMacroTargetSeparator');
end
hold(ax, 'off');
ax.YDir = 'reverse'; ax.YTick = 1:numel(target_ids);
ax.YTickLabel = arrayfun(@(id) sprintf('T%d', id), target_ids, ...
    'UniformOutput', false);
ylim(ax, [0.45, numel(target_ids) + 0.55]); xlim(ax, [0 max_time]);
xlabel(ax, '仿真时间（s）', 'FontWeight', 'bold');
ylabel(ax, '物理目标（每个目标内含多站子线）', 'FontWeight', 'bold');
title(ax, '各雷达站对物理目标的独立跟踪状态', 'FontWeight', 'bold');
hold(ax, 'on');
legend_handles = gobjects(1, numel(station_ids));
for station_index = 1:numel(station_ids)
    legend_handles(station_index) = plot(ax, NaN, NaN, '-', ...
        'Color', station_colors(station_index, :), 'LineWidth', 3.2);
end
hold(ax, 'off');
legend(ax, legend_handles, arrayfun(@(id) sprintf('GR%d', id), ...
    station_ids, 'UniformOutput', false), 'Location', 'northeastoutside');
end

function [axes_handles, scroll_containers, station_values] = ...
        create_ground_detail_tabs(tab_group, station_ids)
% CREATE_GROUND_DETAIL_TABS 创建“全部站对比”和逐站详细分页。
%
% 输入：
%   tab_group   - 下方详细区的UITabGroup；
%   station_ids - 已合并配置与日志的真实站号升序向量。
%
% 输出：
%   axes_handles      - 每个动态页内的UIAxes句柄数组；
%   scroll_containers - 每页原生可滚动布局句柄；内容不超过5行时不产生滚动条；
%   station_values    - 与句柄同序的站号，0是“全部站对比”，正数是单站页。
%
% 约束：
%   页签由实际站号动态生成，不把雷达站数量写死为4。每页使用Scrollable
%   uigridlayout承载完整坐标轴；当内容高度超过可视区时，由MATLAB生成与
%   UITable同类的原生连续滚动条，不再用离散滑块触发数据重绘。
station_values = [0, station_ids];
axes_handles = gobjects(1, numel(station_values));
scroll_containers = gobjects(1, numel(station_values));
for index = 1:numel(station_values)
    if station_values(index) == 0
        title_text = '全部雷达站对比';
    else
        title_text = sprintf('GR%d', station_values(index));
    end
    tab = uitab(tab_group, 'Title', title_text);
    scroll_containers(index) = uigridlayout(tab, [1, 1], ...
        'ColumnWidth', {'1x'}, 'RowHeight', {'1x'}, ...
        'Padding', [2 2 2 2], 'Scrollable', 'on', ...
        'Tag', 'GroundDetailNativeScroll');
    axes_handles(index) = uiaxes(scroll_containers(index));
    axes_handles(index).Layout.Row = 1;
    axes_handles(index).Layout.Column = 1;
end
end

function select_ground_target_from_macro(event, page_targets, target_table, ...
        detail_title, detail_axes, detail_scroll_containers, detail_station_ids, ...
        target_db, track_db, station_ids, station_colors, max_time, gap_s)
% SELECT_GROUND_TARGET_FROM_MACRO 响应宏观图点击并更新单目标详细分页。
%
% 输入：
%   event/page_targets - 点击交点及当前分页物理目标ID；
%   target_table       - 右侧三维多选表，仅用于滚动到当前目标；
%   detail_*           - 下方标题、坐标轴、原生滚动容器与页签站号；
%   target_db/track_db - 目标反查和复合航迹数据库；
%   station_*          - 稳定站号与颜色；
%   max_time/gap_s     - 横轴上限与连续性阈值，单位s。
%
% 输出：
%   无。只改变“当前详细目标”并滚动表格，不改表格第1列的复选状态，避免
%   用户已经选好的三维多目标集合因一次浏览点击而丢失。
row = round(event.IntersectionPoint(2));
row = max(1, min(numel(page_targets), row));
target_id = page_targets(row);
table_row = find(target_table.UserData == target_id, 1);
if ~isempty(table_row), scroll(target_table, 'row', table_row); end
update_ground_detail_views(detail_title, detail_axes, detail_scroll_containers, ...
    detail_station_ids, target_id, target_db, track_db, station_ids, ...
    station_colors, max_time, gap_s);
end

function update_ground_detail_views(title_label, axes_handles, scroll_containers, ...
        tab_station_ids, target_id, target_db, track_db, station_ids, ...
        station_colors, max_time, gap_s)
% UPDATE_GROUND_DETAIL_VIEWS 同步刷新全部站与各单站的目标生命周期页面。
%
% 输入：
%   title_label/axes_handles/scroll_containers/tab_station_ids
%                                             - 详细区UI句柄及每页站号；
%   target_id/target_db/track_db              - 当前目标及两级历史数据库；
%   station_ids/station_colors                - 全局站号与固定颜色；
%   max_time/gap_s                            - 横轴上限与断点阈值，单位s。
%
% 输出：
%   无。更新标题，一次绘制各页的全部批号行，并按“可视区约5行”的口径
%   配置原生连续滚动容器。滚动只移动完整坐标轴的视口，不重算、不截取、
%   不改写任何站级航迹或目标归属数据。
title_label.Text = sprintf('物理目标 T%d：各雷达站站级批号生命周期', target_id);
drawnow limitrate nocallbacks;
row_counts = zeros(1, numel(axes_handles));
for tab_index = 1:numel(axes_handles)
    selected_station_id = tab_station_ids(tab_index);
    row_counts(tab_index) = ground_detail_row_count( ...
        selected_station_id, target_id, target_db, track_db);
    render_ground_detail_axis(axes_handles(tab_index), selected_station_id, ...
        target_id, target_db, track_db, station_ids, station_colors, ...
        max_time, gap_s);
end
% 先完成所有可见/隐藏页的完整坐标轴绘制，再刷新一次布局。MATLAB会在
% UIAxes标题、刻度和页签内容均就绪后给出稳定的UITabGroup内部视口尺寸。
drawnow;
for tab_index = 1:numel(scroll_containers)
    configure_ground_detail_scroll_container( ...
        scroll_containers(tab_index), row_counts(tab_index));
    scroll(scroll_containers(tab_index), 'top');
end
end

function render_ground_detail_axis(ax, selected_station_id, target_id, ...
        target_db, track_db, station_ids, station_colors, max_time, gap_s)
% RENDER_GROUND_DETAIL_AXIS 绘制一个目标在全部站或指定站内的批号生命周期。
%
% 输入：
%   ax                  - 待刷新UIAxes；
%   selected_station_id - 0表示全部站，正数表示指定雷达站；
%   target_id           - 当前物理真值ID；
%   target_db/track_db  - 目标反查及复合身份航迹历史；
%   station_ids/colors  - 稳定站号与固定颜色；
%   max_time/gap_s      - 横轴上限和连续性阈值，单位s。
%
% 输出：
%   无。每一行对应唯一 `(station_id,station_track_id)`；同一批号跨站不会
%   合并。完整批号列表一次绘制在增高的坐标轴中，超过5行时由父级原生
%   滚动容器连续浏览；没有记录时绘制明确空态标题，不伪造生命周期。
cla(ax); hold(ax, 'on'); grid(ax, 'on');
if ~isKey(target_db, target_id)
    title(ax, '没有该目标的站级航迹记录'); hold(ax, 'off'); return;
end
entry_keys = target_db(target_id);
if selected_station_id > 0
    entry_keys = entry_keys(cellfun(@(key) ...
        track_db(key).station_id == selected_station_id, entry_keys));
end
if isempty(entry_keys)
    title(ax, sprintf('GR%d未形成目标T%d的确认航迹', ...
        selected_station_id, target_id));
    xlim(ax, [0 max_time]); hold(ax, 'off'); return;
end
identity = cellfun(@(key) [track_db(key).station_id, ...
    track_db(key).station_track_id], entry_keys, 'UniformOutput', false);
identity = vertcat(identity{:});
[~, order] = sortrows(identity, [1 2]);
entry_keys = entry_keys(order);
total_row_count = numel(entry_keys);
labels = cell(1, numel(entry_keys));
for row = 1:numel(entry_keys)
    entry = track_db(entry_keys{row});
    station_index = find(station_ids == entry.station_id, 1);
    color = station_colors(station_index, :);
    plot(ax, [0 max_time], [row row], '-', 'Color', [0.94 0.94 0.94], ...
        'LineWidth', 18, 'HitTest', 'off');
    correct = entry.true_ids == target_id;
    wrong = ~correct;
    [times, values] = segmented_series(entry.times(correct), ...
        repmat(row, 1, sum(correct)), gap_s);
    plot(ax, times, values, '.-', 'Color', color, ...
        'LineWidth', 4.5, 'MarkerSize', 10);
    [wrong_times, wrong_values] = ground_wrong_state_segments( ...
        entry.times(wrong), row, gap_s, max_time);
    % 深色描边把高饱和红色错联段与GR2橙色、GR3黄色等正常站色分开；
    % 即使只有一个1 Hz错联样本，也会绘制有宽度的短线段而不是不可见单点。
    plot(ax, wrong_times, wrong_values, '-', 'Color', [0.32 0.00 0.00], ...
        'LineWidth', 7.0, 'HitTest', 'off');
    plot(ax, wrong_times, wrong_values, '-', 'Color', [1.00 0.00 0.05], ...
        'LineWidth', 4.6, 'HitTest', 'off');
    labels{row} = sprintf('GR%d / 批号%d', ...
        entry.station_id, entry.station_track_id);
end
hold(ax, 'off');
ax.YTick = 1:numel(entry_keys); ax.YTickLabel = labels;
ylim(ax, [0.5 numel(entry_keys) + 0.5]); xlim(ax, [0 max_time]);
xlabel(ax, '仿真时间（s）', 'FontWeight', 'bold');
if selected_station_id == 0
    title(ax, sprintf(['全部雷达站对比（亮红线为该批号跟踪其他目标；', ...
        '共%d行）'], total_row_count));
else
    title(ax, sprintf(['GR%d详细批号生命周期（亮红线为错联；', ...
        '共%d行）'], selected_station_id, total_row_count));
end
end

function row_count = ground_detail_row_count( ...
        selected_station_id, target_id, target_db, track_db)
% GROUND_DETAIL_ROW_COUNT 统计指定详细页的复合批号总行数。
%
% 输入页签站号（0表示全部站）、物理目标ID和两级历史数据库；输出非负整数。
% 统计口径与详细图完全一致：某复合批号只要曾对应该目标就占一行。本函数
% 只为配置原生滚动内容高度读取Map，不修改批号、历史或目标归属。
row_count = 0;
if ~isKey(target_db, target_id)
    return;
end
entry_keys = target_db(target_id);
if selected_station_id > 0
    entry_keys = entry_keys(cellfun(@(key) ...
        track_db(key).station_id == selected_station_id, entry_keys));
end
row_count = numel(entry_keys);
end

function configure_ground_detail_scroll_container(scroll_container, row_count)
% CONFIGURE_GROUND_DETAIL_SCROLL_CONTAINER 配置详细页原生连续滚动高度。
%
% 输入：
%   scroll_container - Scrollable='on'的单行uigridlayout句柄；
%   row_count        - 当前目标在该页的复合批号行数，非负整数。
%
% 输出：
%   无。0～5行时让坐标轴填满可视区且不产生滚动条；超过5行时按行数等比
%   增高完整坐标轴，使视口约容纳5行，并由MATLAB原生滚动条连续平移内容。
%   本函数只调整UI布局尺寸，不调用绘图回调，不读写跟踪或关联状态。
visible_row_capacity = 5;
if row_count <= visible_row_capacity
    scroll_container.RowHeight = {'1x'};
    return;
end

% UITab首次处于隐藏状态时，子布局Position可能只是临时占位值；所有页签
% 实际共享父UITabGroup的内容视口，因此优先使用其InnerPosition高度。
tab_group = scroll_container.Parent.Parent;
viewport_height = tab_group.InnerPosition(4);
if ~isfinite(viewport_height) || viewport_height < 40
    viewport_height = scroll_container.Position(4);
end
if ~isfinite(viewport_height) || viewport_height < 40
    % 无头测试或首轮窗口布局尚未完成时使用保守尺寸；正常界面会在上层
    % drawnow完成布局后才调用本函数，因此不会使用隐藏页的占位尺寸。
    viewport_height = 300;
end
content_height = max(viewport_height + 1, ...
    viewport_height * row_count / visible_row_capacity);
scroll_container.RowHeight = {content_height};
end

function [segment_times, segment_rows] = ground_wrong_state_segments( ...
        wrong_times, row, gap_s, max_time)
% GROUND_WRONG_STATE_SEGMENTS 将离散错联快照转换为显眼的水平时间段。
%
% 输入错联快照时刻(s)、当前可视行、连续性阈值(s)和横轴上限(s)；输出带
% NaN分隔的横纵坐标。相邻时刻不超过gap_s时合并为一段；单个错联样本也
% 扩展成约一个采样周期宽的短线，确保取消x标记后仍然可见。仅改变显示。
wrong_times = sort(double(wrong_times(:)'));
segment_times = zeros(1, 0);
segment_rows = zeros(1, 0);
if isempty(wrong_times)
    return;
end

nominal_interval = max(eps, gap_s / 1.5);
half_width = 0.45 * nominal_interval;
run_starts = [1, find(diff(wrong_times) > gap_s) + 1];
run_ends = [run_starts(2:end) - 1, numel(wrong_times)];
for run_index = 1:numel(run_starts)
    first_time = max(0, wrong_times(run_starts(run_index)) - half_width);
    last_time = min(max_time, wrong_times(run_ends(run_index)) + half_width);
    if last_time <= first_time
        last_time = min(max_time, first_time + max(eps, 2 * half_width));
    end
    segment_times = [segment_times, first_time, last_time, NaN]; %#ok<AGROW>
    segment_rows = [segment_rows, row, row, NaN]; %#ok<AGROW>
end
end

function update_ground_3d_button(table_handle, button_handle)
% UPDATE_GROUND_3D_BUTTON 根据目标复选状态启用或禁用三维展示按钮。
%
% 输入：
%   table_handle  - 右侧物理目标多选UITable，第1列必须为逻辑复选值；
%   button_handle - “展示三维航迹”按钮句柄。
%
% 输出：
%   无。至少选择一个目标时写Enable='on'，否则写'off'。本函数不更改选择
%   结果，也不创建新窗口；空表安全地解释为未选择任何目标。
selected = false;
if ~isempty(table_handle.Data)
    selected = any(cell2mat(table_handle.Data(:, 1)));
end
if selected
    button_handle.Enable = 'on';
else
    button_handle.Enable = 'off';
end
end

function open_ground_3d_from_table(table_handle, target_db, track_db, gt, ...
        sim_config, ref_ecef, ref_lla, station_ids, station_colors, ...
        snapshot_gap_s, parent_fig)
% OPEN_GROUND_3D_FROM_TABLE 读取多选目标并打开带分站复选框的三维视图。
%
% 输入：
%   table_handle         - 第1列为复选状态、UserData为目标ID的UITable；
%   target_db/track_db   - 目标反查及复合身份轨迹历史；
%   gt/sim_config        - 同批次真值和雷达站配置；
%   ref_ecef/ref_lla     - ENU参考原点，单位m和[deg,deg,m]；
%   station_ids/colors   - 站号与固定颜色；
%   snapshot_gap_s       - 同一连续航段允许的最大相邻快照间隔，单位s；
%   parent_fig           - 主分析窗口，用于显示拥挤提示。
%
% 输出：
%   无。未选择目标时安全返回；超过20个目标时提示但尊重用户选择，然后把
%   数据原样转交open_ground_3d_viewer。
selected = cell2mat(table_handle.Data(:, 1));
target_ids = table_handle.UserData(selected);
if isempty(target_ids), return; end
if numel(target_ids) > 20
    uialert(parent_fig, '一次选择超过20个目标，三维图可能较拥挤。', ...
        '显示提示', 'Icon', 'warning');
end
open_ground_3d_viewer(target_ids, target_db, track_db, gt, sim_config, ...
    ref_ecef, ref_lla, station_ids, station_colors, snapshot_gap_s);
end

function open_ground_3d_viewer(target_ids, target_db, track_db, gt, ...
        sim_config, ref_ecef, ref_lla, station_ids, station_colors, ...
        snapshot_gap_s)
% OPEN_GROUND_3D_VIEWER 绘制多目标真值与可独立开关的多站站级航迹。
%
% 输入：
%   target_ids              - 用户多选物理目标ID；
%   target_db/track_db      - 目标反查表与复合身份航迹库；
%   gt/sim_config           - 真值和雷达站配置；
%   ref_ecef/ref_lla        - ENU参考原点；
%   station_ids/colors      - 全局稳定站号顺序与颜色。
%   snapshot_gap_s          - 同一连续航段允许的最大相邻快照间隔，单位s。
%
% 输出：
%   无。创建右侧含“雷达站—批号”两级复选、真值和站位总开关的三维窗口。
%   每个目标—雷达站—批号组合使用独立颜色，每个连续片段都标记起点及批号；
%   复选操作只修改已创建图元Visible属性，不重复计算轨迹。同一批号离开当前
%   物理目标、漏报或随后重新跟回时，按快照时间间隔断线显示；本函数不插值，
%   也不删除次要批号，因此真实的批号碎片和错跟踪仍然可见。
title_text = sprintf('地面站三维航迹（已选%d个目标）', numel(target_ids));
fig = uifigure('Name', title_text, 'Position', [120 80 1320 820], 'Color', 'w');
layout = uigridlayout(fig, [1 2], 'ColumnWidth', {'1x', 370}, ...
    'Padding', [8 8 8 8]);
ax = uiaxes(layout, 'Tag', 'Ground3DAxes');
hold(ax, 'on');
grid(ax, 'on');
view(ax, 3);
% 东/北跨度通常远大于高度，严格axis equal会把航迹压成贴近边界的扁线，
% 并使包含远端雷达站的全局中心主导滚轮缩放。固定绘图区外形而不强制三个
% 数据方向等比例，既保持东/北关系，又为高度方向留出可读空间。
pbaspect(ax, [1.65, 1, 0.78]);
panel = uipanel(layout, 'Title', '三维显示筛选', 'FontWeight', 'bold');

empty_group = struct('identity', {}, 'partial_handles', {}, ...
    'full_handles', {}, 'color', {});
station_groups = repmat({empty_group}, 1, numel(station_ids));
radar_handles = repmat({gobjects(0)}, 1, numel(station_ids));
truth_handles = gobjects(0);
target_colors = lines(max(1, numel(target_ids)));

% 先统计实际会显示的目标—站—批号组合，使颜色表长度与最终子项严格一致。
% 颜色按组合而非雷达站分配，解决同一站多个批号无法视觉区分的问题。
track_group_count = 0;
for target_index = 1:numel(target_ids)
    target_id = target_ids(target_index);
    if ~isKey(target_db, target_id), continue; end
    keys_for_target = target_db(target_id);
    for key_index = 1:numel(keys_for_target)
        entry = track_db(keys_for_target{key_index});
        station_index = find(station_ids == entry.station_id, 1);
        if ~isempty(station_index) && any(entry.true_ids == target_id)
            track_group_count = track_group_count + 1;
        end
    end
end
batch_colors = ground_3d_batch_palette(track_group_count);
track_group_index = 0;
for target_index = 1:numel(target_ids)
    target_id = target_ids(target_index);
    truth_index = find([gt.target_info.id] == target_id, 1);
    if ~isempty(truth_index)
        trajectory = gt.target_traj(truth_index);
        valid = trajectory.time > 0 & all(isfinite(trajectory.pos_ecef), 1);
        positions = ecef_matrix_to_enu(trajectory.pos_ecef(:, valid)', ...
            ref_ecef, ref_lla);
        if ~isempty(positions)
            truth_handles(end + 1) = plot3(ax, positions(:, 1), ...
                positions(:, 2), positions(:, 3), '--', ...
                'Color', target_colors(target_index, :), 'LineWidth', 1.8, ...
                'DisplayName', sprintf('真值T%d', target_id), ...
                'Tag', 'Ground3DTruthTrack'); %#ok<AGROW>
        end
    end
    if ~isKey(target_db, target_id), continue; end
    keys_for_target = target_db(target_id);
    for key_index = 1:numel(keys_for_target)
        entry = track_db(keys_for_target{key_index});
        station_index = find(station_ids == entry.station_id, 1);
        mask = entry.true_ids == target_id;
        if isempty(station_index) || ~any(mask), continue; end
        points = entry.enu(:, mask);
        selected_times = entry.times(mask);
        % 目标筛选后不能直接连接全部点：同一站级批号可能在两个T2样本之间
        % 跟踪过其他目标，或经历长时间缺报。三个坐标使用相同时间序列分段，
        % 在超出1 Hz连续性阈值处插入NaN，避免制造并行长线或跨目标连线。
        [~, east] = segmented_series(selected_times, points(1, :), ...
            snapshot_gap_s);
        [~, north] = segmented_series(selected_times, points(2, :), ...
            snapshot_gap_s);
        [~, up] = segmented_series(selected_times, points(3, :), ...
            snapshot_gap_s);
        identity = struct('target_id', target_id, ...
            'station_id', entry.station_id, ...
            'station_track_id', entry.station_track_id);
        track_group_index = track_group_index + 1;
        batch_color = batch_colors(track_group_index, :);
        partial_track = plot3(ax, east, north, up, ...
            '.-', 'Color', batch_color, ...
            'LineWidth', 2.2, 'MarkerSize', 8, 'HandleVisibility', 'off', ...
            'Tag', 'Ground3DStationTrack', 'UserData', identity);

        segment_starts = find(isfinite(east) & ...
            [true, isnan(east(1:end - 1))]);
        start_marker = plot3(ax, east(segment_starts), north(segment_starts), ...
            up(segment_starts), 'o', 'LineStyle', 'none', ...
            'MarkerFaceColor', 'w', 'MarkerEdgeColor', batch_color, ...
            'LineWidth', 1.4, 'MarkerSize', 8, 'HandleVisibility', 'off', ...
            'Tag', 'Ground3DSegmentStart', 'UserData', identity);
        start_labels = gobjects(1, numel(segment_starts));
        for segment_index = 1:numel(segment_starts)
            start = segment_starts(segment_index);
            start_labels(segment_index) = text(ax, east(start), north(start), ...
                up(start), sprintf('  批号%d', entry.station_track_id), ...
                'Color', batch_color, 'FontSize', 9, 'FontWeight', 'bold', ...
                'BackgroundColor', 'w', 'EdgeColor', batch_color, ...
                'HorizontalAlignment', 'left', 'VerticalAlignment', 'bottom', ...
                'Interpreter', 'none', 'HandleVisibility', 'off', ...
                'Tag', 'Ground3DBatchStartLabel', 'UserData', identity);
        end
        partial_handles = gobjects(1, 2 + numel(start_labels));
        partial_handles(1) = partial_track;
        partial_handles(2) = start_marker;
        partial_handles(3:end) = start_labels;

        % “完整航迹”保留该复合批号的全部真值归属历史，只按真实快照空档
        % 断线。当前所选目标仍用上面的目标筛选序列叠加为红色点/线段；这样
        % 可以同时观察批号整体运动和它真正对应当前目标的区间。
        [~, full_east] = segmented_series(entry.times, entry.enu(1, :), ...
            snapshot_gap_s);
        [~, full_north] = segmented_series(entry.times, entry.enu(2, :), ...
            snapshot_gap_s);
        [~, full_up] = segmented_series(entry.times, entry.enu(3, :), ...
            snapshot_gap_s);
        full_track = plot3(ax, full_east, full_north, full_up, ...
            '.-', 'Color', batch_color, 'LineWidth', 2.2, 'MarkerSize', 8, ...
            'HandleVisibility', 'off', 'Visible', 'off', ...
            'Tag', 'Ground3DFullBatchTrack', 'UserData', identity);
        selected_highlight = plot3(ax, east, north, up, '.-', ...
            'Color', [0.90 0.03 0.03], 'LineWidth', 3.0, 'MarkerSize', 10, ...
            'HandleVisibility', 'off', 'Visible', 'off', ...
            'Tag', 'Ground3DFullBatchSelectedTarget', 'UserData', identity);
        full_start = find(isfinite(full_east) & isfinite(full_north) & ...
            isfinite(full_up), 1, 'first');
        full_start_marker = plot3(ax, full_east(full_start), ...
            full_north(full_start), full_up(full_start), 'o', ...
            'LineStyle', 'none', 'MarkerFaceColor', 'w', ...
            'MarkerEdgeColor', batch_color, 'LineWidth', 1.4, ...
            'MarkerSize', 8, 'HandleVisibility', 'off', 'Visible', 'off', ...
            'Tag', 'Ground3DFullBatchStart', 'UserData', identity);
        full_start_label = text(ax, full_east(full_start), ...
            full_north(full_start), full_up(full_start), ...
            sprintf('  批号%d', entry.station_track_id), ...
            'Color', batch_color, 'FontSize', 9, 'FontWeight', 'bold', ...
            'BackgroundColor', 'w', 'EdgeColor', batch_color, ...
            'HorizontalAlignment', 'left', 'VerticalAlignment', 'bottom', ...
            'Interpreter', 'none', 'HandleVisibility', 'off', 'Visible', 'off', ...
            'Tag', 'Ground3DFullBatchStartLabel', 'UserData', identity);
        full_handles = gobjects(1, 4);
        full_handles(1) = full_track;
        full_handles(2) = selected_highlight;
        full_handles(3) = full_start_marker;
        full_handles(4) = full_start_label;
        group = struct('identity', identity, ...
            'partial_handles', partial_handles, 'full_handles', full_handles, ...
            'color', batch_color);
        station_groups{station_index}(end + 1) = group;
    end
end

if isfield(sim_config, 'ground_radars') && isstruct(sim_config.ground_radars)
    for radar_index = 1:numel(sim_config.ground_radars)
        radar = sim_config.ground_radars(radar_index);
        station_index = find(station_ids == radar.id, 1);
        if isempty(station_index), continue; end
        ecef = wgs84_to_ecef(radar.pos_lla(1), radar.pos_lla(2), radar.pos_lla(3));
        enu = ecef_matrix_to_enu(ecef, ref_ecef, ref_lla);
        radar_handles{station_index} = plot3(ax, enu(1), enu(2), enu(3), ...
            '^', 'MarkerFaceColor', station_colors(station_index, :), ...
            'MarkerEdgeColor', 'k', 'MarkerSize', 12, ...
            'HandleVisibility', 'off', 'Tag', 'Ground3DRadarPosition');
    end
end

group_counts = cellfun(@numel, station_groups);
control_row_count = numel(station_ids) + sum(group_counts) + 5;
row_heights = repmat({28}, 1, control_row_count);
row_heights{end} = 60;
controls = uigridlayout(panel, [control_row_count, 3], ...
    'ColumnWidth', {18, '1x', 120}, 'RowHeight', row_heights, ...
    'Scrollable', 'on', 'Padding', [8 8 8 8], 'RowSpacing', 2, ...
    'ColumnSpacing', 2, 'Tag', 'Ground3DHierarchyControls');
parent_boxes = gobjects(1, numel(station_ids));
child_boxes = repmat({gobjects(0)}, 1, numel(station_ids));
full_mode_boxes = repmat({gobjects(0)}, 1, numel(station_ids));
control_row = 1;
focus_button = uibutton(controls, 'Text', '聚焦可见航迹', ...
    'FontWeight', 'bold', 'Tag', 'Ground3DFocusVisibleButton');
focus_button.Layout.Row = control_row;
focus_button.Layout.Column = [1 3];
focus_button.ButtonPushedFcn = @(src, event) ...
    fit_ground_3d_view(ax, false);
control_row = control_row + 1;
global_button = uibutton(controls, 'Text', '显示全局', ...
    'Tag', 'Ground3DFullViewButton');
global_button.Layout.Row = control_row;
global_button.Layout.Column = [1 3];
global_button.ButtonPushedFcn = @(src, event) ...
    fit_ground_3d_view(ax, true);
for station_index = 1:numel(station_ids)
    control_row = control_row + 1;
    default_visible = station_index == 1 && group_counts(station_index) > 0;
    parent_boxes(station_index) = uicheckbox(controls, ...
        'Text', sprintf('GR%d雷达站航迹', station_ids(station_index)), ...
        'Value', default_visible, 'FontWeight', 'bold', ...
        'FontColor', station_colors(station_index, :), ...
        'Tag', 'Ground3DStationParent', 'UserData', station_ids(station_index));
    parent_boxes(station_index).Layout.Row = control_row;
    parent_boxes(station_index).Layout.Column = [1 3];
    if group_counts(station_index) == 0
        parent_boxes(station_index).Enable = 'off';
    end
    child_boxes{station_index} = gobjects(1, group_counts(station_index));
    full_mode_boxes{station_index} = ...
        gobjects(1, group_counts(station_index));
    for group_index = 1:group_counts(station_index)
        control_row = control_row + 1;
        branch = uilabel(controls, 'Text', '└', ...
            'HorizontalAlignment', 'right', 'FontColor', [0.5 0.5 0.5]);
        branch.Layout.Row = control_row;
        branch.Layout.Column = 1;
        group = station_groups{station_index}(group_index);
        if isscalar(target_ids)
            child_text = sprintf('批号%d', group.identity.station_track_id);
        else
            child_text = sprintf('T%d / 批号%d', group.identity.target_id, ...
                group.identity.station_track_id);
        end
        child_boxes{station_index}(group_index) = uicheckbox(controls, ...
            'Text', child_text, 'Value', default_visible, ...
            'FontColor', group.color, 'Tag', 'Ground3DBatchChild', ...
            'UserData', group.identity);
        child_boxes{station_index}(group_index).Layout.Row = control_row;
        child_boxes{station_index}(group_index).Layout.Column = 2;
        full_mode_boxes{station_index}(group_index) = uicheckbox(controls, ...
            'Text', '展示完整航迹', 'Value', false, ...
            'Tag', 'Ground3DFullTrackMode', 'UserData', group.identity);
        full_mode_boxes{station_index}(group_index).Layout.Row = control_row;
        full_mode_boxes{station_index}(group_index).Layout.Column = 3;
        apply_ground_3d_batch_visibility(group, default_visible, false);
    end
    parent_boxes(station_index).ValueChangedFcn = @(src, event) ...
        set_ground_3d_station_children(src, ...
        child_boxes{station_index}, full_mode_boxes{station_index}, ...
        station_groups{station_index});
    for group_index = 1:group_counts(station_index)
        group = station_groups{station_index}(group_index);
        child_boxes{station_index}(group_index).ValueChangedFcn = ...
            @(src, event) set_ground_3d_batch_child(src, group, ...
            full_mode_boxes{station_index}(group_index), ...
            parent_boxes(station_index), child_boxes{station_index});
        full_mode_boxes{station_index}(group_index).ValueChangedFcn = ...
            @(src, event) set_ground_3d_batch_mode(src, group, ...
            child_boxes{station_index}(group_index));
    end
end
control_row = control_row + 1;
truth_box = uicheckbox(controls, 'Text', '显示物理真值航迹', 'Value', true);
truth_box.Layout.Row = control_row;
truth_box.Layout.Column = [1 3];
truth_box.ValueChangedFcn = @(src, event) set_graphics_visible( ...
    truth_handles, src.Value);
control_row = control_row + 1;
radar_box = uicheckbox(controls, 'Text', '显示雷达站位置', 'Value', true);
radar_box.Layout.Row = control_row;
radar_box.Layout.Column = [1 3];
radar_box.ValueChangedFcn = @(src, event) set_graphics_visible( ...
    [radar_handles{:}], src.Value);
control_row = control_row + 1;
description = uilabel(controls, ...
    'Text', ['“聚焦”只按当前可见航迹和真值取景；“全局”包含全部航迹及站位。' ...
    '默认只显示所选真值片段；完整航迹模式中红色表示所选目标，只在整条航迹' ...
    '起点标注批号。'], ...
    'WordWrap', 'on', 'FontColor', [0.35 0.35 0.35]);
description.Layout.Row = control_row;
description.Layout.Column = [1 3];

hold(ax, 'off');
xlabel(ax, '东向 East（m）', 'FontWeight', 'bold');
ylabel(ax, '北向 North（m）', 'FontWeight', 'bold');
zlabel(ax, '高度 Up（m）', 'FontWeight', 'bold');
title(ax, title_text, 'FontWeight', 'bold');
legend(ax, 'Location', 'best');
fit_ground_3d_view(ax, false);
end

function colors = ground_3d_batch_palette(count)
% GROUND_3D_BATCH_PALETTE 生成相邻批号易于区分的确定性颜色表。
%
% 输入：
%   count - 三维窗口内目标—站—批号组合总数，非负整数。
%
% 输出：
%   colors - count×3 RGB矩阵。色相按黄金比例步进，使绘制顺序相邻的批号
%            不会落在相近颜色；空组合返回0×3矩阵。
if count <= 0
    colors = zeros(0, 3);
    return;
end
indices = (0:count - 1)';
hues = mod(0.08 + indices * 0.618033988749895, 1);
saturation = 0.78 + 0.12 * mod(indices, 2);
value = 0.78 + 0.17 * mod(floor(indices / 2), 2);
colors = hsv2rgb([hues, saturation, value]);
end

function set_ground_3d_station_children(parent_box, children, full_modes, groups)
% SET_GROUND_3D_STATION_CHILDREN 同步切换一个雷达站及其全部批号子项。
%
% 输入：
%   parent_box - 雷达站一级复选框；
%   children   - 该站全部批号二级复选框，可为空；
%   full_modes - 各批号“展示完整航迹”模式复选框；
%   groups     - 各批号的局部/完整两套图元结构。
%
% 输出：
%   无。把全部批号可见复选框设置为一级项状态；每个批号仍按自己保存的
%   完整模式选择局部或完整图元，不擅自重置模式复选框。
visible = logical(parent_box.Value);
for child_index = 1:numel(children)
    if isgraphics(children(child_index))
        children(child_index).Value = visible;
        show_full = isgraphics(full_modes(child_index)) && ...
            logical(full_modes(child_index).Value);
        apply_ground_3d_batch_visibility( ...
            groups(child_index), visible, show_full);
    end
end
end

function set_ground_3d_batch_child(child_box, group, full_mode_box, ...
        parent_box, siblings)
% SET_GROUND_3D_BATCH_CHILD 切换单个批号并刷新所属雷达站的可见状态。
%
% 输入：
%   child_box - 被操作的批号二级复选框；
%   group     - 该批号的局部/完整两套图元结构；
%   full_mode_box - 该批号“展示完整航迹”模式复选框；
%   parent_box- 所属雷达站一级复选框；
%   siblings  - 同站全部批号二级复选框。
%
% 输出：
%   无。一级复选框只要仍有任一批号可见即保持勾选；全部子项关闭时取消。
apply_ground_3d_batch_visibility(group, logical(child_box.Value), ...
    logical(full_mode_box.Value));
values = false(1, numel(siblings));
for sibling_index = 1:numel(siblings)
    if isgraphics(siblings(sibling_index))
        values(sibling_index) = logical(siblings(sibling_index).Value);
    end
end
parent_box.Value = any(values);
end

function set_ground_3d_batch_mode(full_mode_box, group, child_box)
% SET_GROUND_3D_BATCH_MODE 在所选真值片段和完整批号历史之间切换。
%
% 输入：
%   full_mode_box - 当前批号的“展示完整航迹”模式复选框；
%   group         - 当前批号的局部/完整两套图元结构；
%   child_box     - 当前批号可见性复选框。
%
% 输出：
%   无。批号未勾选时两套图元都保持隐藏；批号可见时只显示当前模式对应的
%   一套图元，避免局部彩色线与完整航迹红色强调同时叠加。
apply_ground_3d_batch_visibility(group, logical(child_box.Value), ...
    logical(full_mode_box.Value));
end

function apply_ground_3d_batch_visibility(group, batch_visible, show_full)
% APPLY_GROUND_3D_BATCH_VISIBILITY 原子切换一个批号的局部/完整图元集合。
%
% 输入：
%   group         - 含partial_handles和full_handles的批号结构；
%   batch_visible - 批号子项是否可见；
%   show_full     - 是否选择完整批号历史模式。
%
% 输出：
%   无。任意时刻最多显示一套图元；批号关闭时两套均隐藏。
show_partial = batch_visible && ~show_full;
show_complete = batch_visible && show_full;
set_graphics_visible(group.partial_handles, show_partial);
set_graphics_visible(group.full_handles, show_complete);
end

function fit_ground_3d_view(ax, include_global_data)
% FIT_GROUND_3D_VIEW 依据航迹内容重置三维范围、缩放状态和相机中心。
%
% 输入：
%   ax                  - 地面站三维UIAxes；
%   include_global_data - false时只使用当前可见站级航迹及可见真值，true时
%                         使用全部站级航迹、全部真值和全部雷达站位置。
%
% 输出：
%   无。写入X/Y/ZLim和CameraTarget，并把滚轮修改过的CameraViewAngle恢复
%   为自动状态。聚焦模式不让远端雷达站位置扩张航迹范围；全局模式不改变
%   图元Visible，仅把所有已有数据纳入取景范围。
partial_track_handles = findall(ax, 'Tag', 'Ground3DStationTrack');
full_track_handles = findall(ax, 'Tag', 'Ground3DFullBatchTrack');
track_handles = [partial_track_handles(:); full_track_handles(:)];
truth_handles = findall(ax, 'Tag', 'Ground3DTruthTrack');
radar_handles = findall(ax, 'Tag', 'Ground3DRadarPosition');
if include_global_data
    data_handles = [track_handles(:); truth_handles(:); radar_handles(:)];
else
    data_handles = [visible_graphics(track_handles); ...
        visible_graphics(truth_handles)];
end
[east, north, up] = collect_ground_3d_coordinates(data_handles);
if isempty(east)
    return;
end

if include_global_data
    horizontal_fraction = 0.08;
    vertical_fraction = 0.12;
else
    horizontal_fraction = 0.12;
    vertical_fraction = 0.20;
end
east_limits = padded_ground_3d_limits(east, horizontal_fraction, 1000);
north_limits = padded_ground_3d_limits(north, horizontal_fraction, 1000);
up_limits = padded_ground_3d_limits(up, vertical_fraction, 500);

% zoom3d主要修改CameraViewAngle；仅重写坐标范围不能可靠解除旧缩放状态。
% 先恢复自动相机参数，再设置带余量的范围，最后把相机目标固定在航迹中心。
ax.CameraTargetMode = 'auto';
ax.CameraPositionMode = 'auto';
ax.CameraViewAngleMode = 'auto';
ax.XLim = east_limits;
ax.YLim = north_limits;
ax.ZLim = up_limits;
pbaspect(ax, [1.65, 1, 0.78]);
ax.CameraTarget = [mean(east_limits), mean(north_limits), mean(up_limits)];
drawnow limitrate;
end

function visible = visible_graphics(handles)
% VISIBLE_GRAPHICS 返回图形句柄数组中当前Visible='on'的有效成员。
%
% 输入：
%   handles - 可空图形句柄数组。
%
% 输出：
%   visible - 保持原顺序的可见有效句柄列向量；没有成员时返回空图形数组。
visible = gobjects(0, 1);
for index = 1:numel(handles)
    if isgraphics(handles(index)) && strcmp(handles(index).Visible, 'on')
        visible(end + 1, 1) = handles(index); %#ok<AGROW>
    end
end
end

function [east, north, up] = collect_ground_3d_coordinates(handles)
% COLLECT_GROUND_3D_COORDINATES 汇总用于取景的有限三维图元坐标。
%
% 输入：
%   handles - 带XData/YData/ZData属性的线或点图元数组。
%
% 输出：
%   east/north/up - 去除NaN和Inf后的等长列向量，单位m。无有效数据时为空。
east = zeros(0, 1);
north = zeros(0, 1);
up = zeros(0, 1);
for index = 1:numel(handles)
    handle = handles(index);
    if ~isgraphics(handle) || ~isprop(handle, 'XData') || ...
            ~isprop(handle, 'YData') || ~isprop(handle, 'ZData')
        continue;
    end
    x = double(handle.XData(:));
    y = double(handle.YData(:));
    z = double(handle.ZData(:));
    count = min([numel(x), numel(y), numel(z)]);
    x = x(1:count);
    y = y(1:count);
    z = z(1:count);
    valid = isfinite(x) & isfinite(y) & isfinite(z);
    east = [east; x(valid)]; %#ok<AGROW>
    north = [north; y(valid)]; %#ok<AGROW>
    up = [up; z(valid)]; %#ok<AGROW>
end
end

function limits = padded_ground_3d_limits(values, fraction, minimum_padding)
% PADDED_GROUND_3D_LIMITS 为一个数据方向生成带最小余量的有限坐标范围。
%
% 输入：
%   values          - 该方向有限坐标列向量，单位m；
%   fraction        - 按数据跨度添加到上下两端的比例；
%   minimum_padding - 每一端至少保留的绝对余量，单位m。
%
% 输出：
%   limits - [下限, 上限]。即使数据完全重合，也会依靠最小余量得到非零范围。
lower = min(values);
upper = max(values);
padding = max((upper - lower) * fraction, minimum_padding);
limits = [lower - padding, upper + padding];
end

function set_graphics_visible(handles, visible)
% SET_GRAPHICS_VISIBLE 批量切换一组有效图元的可见性。
%
% 输入：
%   handles - 可空图形句柄数组；其中已被关闭或删除的句柄会被跳过；
%   visible - 逻辑/数值标量，真表示显示，假表示隐藏。
%
% 输出：
%   无。只修改仍有效图元的Visible属性，不删除或重新计算航迹。空句柄数组
%   直接返回，因此没有某站航迹时对应复选框仍可安全操作。
if isempty(handles), return; end
if visible
    state = 'on';
else
    state = 'off';
end
for index = 1:numel(handles)
    if isgraphics(handles(index)), handles(index).Visible = state; end
end
end

function [times_out, values_out] = segmented_series(times, values, max_gap_s)
% SEGMENTED_SERIES 在不连续快照之间插入NaN，防止绘图跨缺报区间连线。
%
% 输入：
%   times/values - 等长时间和值向量，时间单位s；
%   max_gap_s    - 仍视为连续的最大相邻间隔，单位s。
%
% 输出：
%   times_out/values_out - 已按时间升序排列，并在超阈值间隙前插入NaN的
%                          行向量；空输入返回单个NaN供plot安全调用。
%
% 约束：
%   本函数只改变绘图序列，不插值、不补造缺失航迹状态。
times = double(times(:)'); values = double(values(:)');
if isempty(times)
    times_out = NaN; values_out = NaN; return;
end
[times, order] = sort(times); values = values(order);
breaks = find(diff(times) > max_gap_s);
times_out = times; values_out = values;
for index = numel(breaks):-1:1
    insertion = breaks(index) + 1;
    times_out = [times_out(1:insertion-1), NaN, times_out(insertion:end)]; %#ok<AGROW>
    values_out = [values_out(1:insertion-1), NaN, values_out(insertion:end)]; %#ok<AGROW>
end
end

function offsets = station_lane_offsets(count)
% STATION_LANE_OFFSETS 在一个目标主行内部生成对称的雷达站子行偏移。
%
% 输入：count为该图使用的雷达站数量；输出offsets与站号顺序同长，范围限制
% 在主行±0.32内。零/单站返回0，避免人为放大单站与目标主行的距离。
if count <= 1, offsets = 0; else, offsets = linspace(-0.32, 0.32, count); end
end

function key = ground_identity_key(station_id, station_track_id)
% GROUND_IDENTITY_KEY 构造不依赖固定号段乘法的复合身份文本键。
%
% 输入为雷达站编号和本站航迹批号；输出格式固定为`S<站号>_T<批号>`。
% 使用文本分隔符避免未来批号范围扩大时发生数值乘法键碰撞。
key = sprintf('S%d_T%d', round(station_id), round(station_track_id));
end

function value = ground_log_station_id(track)
% GROUND_LOG_STATION_ID 读取站号；旧日志缺失时按兼容单站GR1解释。
%
% 输入为单条站级日志航迹；输出为整数站号。字段缺失或非法时返回1，且禁止
% 从source字符串猜测站号。该回退只服务旧日志离线显示。
value = 1;
if isfield(track, 'station_id') && isnumeric(track.station_id) && ...
        isscalar(track.station_id) && isfinite(track.station_id)
    value = round(double(track.station_id));
end
end

function value = ground_log_track_id(track)
% GROUND_LOG_TRACK_ID 读取正式station_track_id并兼容旧id字段。
%
% 输入为单条站级日志航迹；输出为有限本站批号，正式字段优先，旧id其次，
% 两者均非法时返回-1。返回值只有与station_id组合后才唯一。
value = -1;
if isfield(track, 'station_track_id') && ...
        isnumeric(track.station_track_id) && ...
        isscalar(track.station_track_id) && isfinite(track.station_track_id)
    value = double(track.station_track_id);
elseif isfield(track, 'id') && isnumeric(track.id) && ...
        isscalar(track.id) && isfinite(track.id)
    value = double(track.id);
end
end

function value = ground_log_true_id(track)
% GROUND_LOG_TRUE_ID 读取仅供离线评估的真实目标探针。
%
% 输入为单条站级日志航迹；输出有限真值ID或-1。该值只建立分析图的目标
% 索引和错误标记，绝不能反馈站级跟踪、批号或关联算法。
value = -1;
if isfield(track, 'true_id') && isnumeric(track.true_id) && ...
        isscalar(track.true_id) && isfinite(track.true_id)
    value = double(track.true_id);
end
end

function state = ground_log_state(track)
% GROUND_LOG_STATE 规范化6维ECEF列状态；非法输入返回全NaN。
%
% 输入为单条站级日志航迹；输出固定6×1 double，顺序为位置xyz(m)和速度
% xyz(m/s)。字段不足6维时返回NaN列，调用方据此跳过损坏记录。
state = NaN(6, 1);
if isfield(track, 'state') && isnumeric(track.state) && numel(track.state) >= 6
    state = double(reshape(track.state(1:6), 6, 1));
end
end

function enu = ecef_matrix_to_enu(ecef, ref_ecef, ref_lla)
% ECEF_MATRIX_TO_ENU 将N×3或单点ECEF坐标转换为N×3局部ENU坐标。
%
% 输入：ecef单位m，允许N×3或3×N；ref_ecef单位m，ref_lla单位deg/deg/m。
% 输出：N×3 `[East,North,Up]`，单位m。空输入返回0×3；函数逐点复用工程
% 坐标转换器，不改变输入轨迹采样顺序。
if isempty(ecef), enu = zeros(0, 3); return; end
ecef = double(ecef);
if size(ecef, 2) ~= 3 && size(ecef, 1) == 3, ecef = ecef'; end
enu = NaN(size(ecef, 1), 3);
for index = 1:size(ecef, 1)
    ned = ecef_to_ned(ecef(index, :), ref_ecef, ref_lla);
    enu(index, :) = [ned(2), ned(1), -ned(3)];
end
end
