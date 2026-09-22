function test_stage_g_multistation_analysis_smoke()
% TEST_STAGE_G_MULTISTATION_ANALYSIS_SMOKE 验证阶段G四个多站分析入口可共同打开。
%
% 职责：
%   在临时结果目录构造四站同批号、同物理目标的最小schema v3日志，依次打开
%   地面跟踪、T2TA过程、正确率和算法耗时界面，并检查每个正式图窗名称唯一
%   存在。该测试用于捕获UI布局、复合身份Map和旧/新字段规范化的运行期错误。
%   滑窗正确率页另验证五类计数、零值图例、不可评价灰柱、非连续站号和按漏
%   关联排序；其他分析入口继续使用原有独立展示口径，避免跨窗口连带改动。
%   顶部及曲线验证应关联目标正确关联率、错联率、漏关联率；漏关联不合并
%   未确定。页首精简诊断描述后，灰柱和明细仍保留信息不足的原计数。
%   切换总体/真实站号分页时检查四卡、原始分子分母和范围标题同步变化，并
%   验证明细/说明页恢复总体口径，删除摘要后两幅图直接占用两行布局。
%
% 输入：
%   无。测试数据全部在函数内生成。
%
% 输出：
%   无。任一界面未创建或重复创建即assert失败；成功时打印稳定完成标志。
%
% 隔离与清理：
%   所有MAT文件写入系统临时目录；onCleanup负责关闭测试图窗、恢复工作目录并
%   删除临时目录，不读取或覆盖项目正式results数据。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(project_root), '-begin');
original_directory = pwd;
test_directory = tempname;
results_directory = fullfile(test_directory, 'results');
mkdir(results_directory);
cleanup = onCleanup(@() cleanup_stage_g_smoke( ... %#ok<NASGU>
    original_directory, test_directory));
cd(test_directory);

ref_lla = [30, 110, 1000];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
ground_truth.target_info = struct('id', 7);
ground_truth.target_traj = struct('time', [0, 1, 2], ...
    'pos_ecef', [ref_ecef; ref_ecef + [100, 0, 0]; ...
    ref_ecef + [200, 0, 0]]');
ground_radars = repmat(struct('id', 0, 'pos_lla', ref_lla), 1, 4);
for station_id = 1:4
    ground_radars(station_id).id = station_id;
    ground_radars(station_id).pos_lla = ref_lla + [0, station_id * 0.01, 0];
end
sim_config = struct('ref_lla', ref_lla, 't_total', 2, ...
    'ground_radars', ground_radars);
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(results_directory, 'sim_results_lite.mat'), 'lite_results');

% 原始站级快照：四站均合法使用本站批号1，验证复合键不会碰撞。
track_template = struct('station_id', 1, 'id', 1, ...
    'station_track_id', 1, 'state', zeros(6, 1), ...
    'source', 'ground1', 'true_id', 7);
frame_template = struct('time', NaN, ...
    'tracks', repmat(track_template, 1, 0));
t2tf_raw_gr_logs = repmat(frame_template, 1, 2);
for frame_index = 1:2
    t2tf_raw_gr_logs(frame_index).time = frame_index;
    tracks = repmat(track_template, 1, 4);
    for station_id = 1:4
        tracks(station_id).station_id = station_id;
        tracks(station_id).source = sprintf('ground%d', station_id);
        tracks(station_id).state(1:3) = ...
            (ref_ecef + [frame_index * 100, station_id * 10, 0])';
    end
    t2tf_raw_gr_logs(frame_index).tracks = tracks;
end
t2tf_raw_gr_log_meta = struct('schema_version', 3, ...
    'station_ids', 1:4, 'snapshot_interval_s', 1, ...
    'ground_identity_fields', {{'station_id', 'station_track_id'}});
raw_file = fullfile(results_directory, 't2tf_raw_gr_log.mat');
save(raw_file, 't2tf_raw_gr_logs', 't2tf_raw_gr_log_meta');

% 微观事件：四站同批号1，包含确认正确、启动期、确认错联和拒绝显示状态。
event_template = struct('time', 2, 'arrival_time', 2, 'sample_time', 1, ...
    'packet_sequence', 2, 'true_id', 7, 'station_id', 1, ...
    'ground_id', 1, 'station_track_id', 1, 'platform_id', 101, ...
    'blind_track_id', -1, 'association_stage', 'platform', ...
    'assignment_method', 'confirmed_direct', 'd2', 1, ...
    'status', 'correct', 'platform_true_id', 7, ...
    'expected_platform_present', true, 'expected_platform_id', 101, ...
    'effective_platform_id', 101, 'effective_platform_true_id', 7, ...
    'effective_association_confirmed', true, ...
    'decision_outcome', 'confirmed_correct', 'source', 'ground1', ...
    'rcs', 1, 'type_code', 1, 'iff_code', 1, 'model_name', '', ...
    'window_str', '[1 1 0]', 'window_hits', 2, ...
    'association_confirmed', true, 'ground_pos_ecef', ref_ecef, ...
    'platform_assoc_pos_ecef', ref_ecef + [3, 4, 0], ...
    'platform_assoc_vel_ecef', [100, 0, 0], 'platform_state_time', 1);
t2tf_micro_logs = repmat(event_template, 1, 5);
for station_id = 1:4
    t2tf_micro_logs(station_id).station_id = station_id;
    t2tf_micro_logs(station_id).source = sprintf('ground%d', station_id);
    t2tf_micro_logs(station_id).ground_pos_ecef = ...
        ref_ecef + [100, station_id * 10, 0];
end
t2tf_micro_logs(3).effective_association_confirmed = false;
t2tf_micro_logs(3).association_confirmed = false;
t2tf_micro_logs(3).window_hits = 1;
t2tf_micro_logs(3).decision_outcome = 'establishing_correct';
t2tf_micro_logs(4).platform_id = 102;
t2tf_micro_logs(4).platform_true_id = 8;
t2tf_micro_logs(4).effective_platform_id = 102;
t2tf_micro_logs(4).effective_platform_true_id = 8;
t2tf_micro_logs(4).status = 'false_alarm';
t2tf_micro_logs(4).decision_outcome = 'confirmed_wrong';
t2tf_micro_logs(5).arrival_time = 3;
t2tf_micro_logs(5).time = 3;
t2tf_micro_logs(5).sample_time = 2;
t2tf_micro_logs(5).packet_sequence = 3;
t2tf_micro_logs(5).platform_id = -1;
t2tf_micro_logs(5).platform_true_id = -1;
t2tf_micro_logs(5).effective_platform_id = -1;
t2tf_micro_logs(5).effective_platform_true_id = -1;
t2tf_micro_logs(5).effective_association_confirmed = false;
t2tf_micro_logs(5).association_confirmed = false;
t2tf_micro_logs(5).status = 'rejected';
t2tf_micro_logs(5).expected_platform_present = false;
t2tf_micro_logs(5).expected_platform_id = -1;
t2tf_micro_logs(5).assignment_method = 'unassigned';
t2tf_micro_logs(5).decision_outcome = 'correct_rejection';
t2tf_micro_log_meta = struct('schema_version', 3, ...
    'station_ids', 1:4, 'station_datalink_interval_s', ones(1, 4), ...
    'window_m', 2, 'window_n', 3);
micro_file = fullfile(results_directory, 't2tf_micro_log.mat');
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');

% 逐包耗时：每站一包，保证算法耗时界面确实按station_id分组。
metric_template = struct('time', 2, 'arrival_time', 2, 'sample_time', 1, ...
    'station_id', 1, 'packet_sequence', 2, 'track_count', 1, ...
    'direct_assignment_count', 1, 'hungarian_assignment_count', 0, ...
    'confirmed_count', 1, 'expected', 1, 'correct', 1, ...
    'rejected', 0, 'false_alarm', 0, 'algo_time_ms', 0.1);
t2tf_eval_metrics = repmat(metric_template, 1, 4);
for station_id = 1:4
    t2tf_eval_metrics(station_id).station_id = station_id;
    t2tf_eval_metrics(station_id).algo_time_ms = station_id * 0.1;
end
t2tf_metrics_log_meta = struct('schema_version', 3, 'station_ids', 1:4);
metrics_file = fullfile(results_directory, 't2tf_metrics_log.mat');
save(metrics_file, 't2tf_eval_metrics', 't2tf_metrics_log_meta');

Ground_station_tracks_analyze(raw_file);
T2TA_tracks_analyze(micro_file);
T2TA_Correct_associationate_rate(micro_file);
analyze_algorithm_time(metrics_file);
drawnow;

expected_names = {'地面雷达跟踪效果展示（多雷达站）', ...
    '体系级航迹关联结果分析', '体系级滑窗关联正确率（多雷达站）', ...
    '体系级T2TA算法耗时（多雷达站）'};
for name_index = 1:numel(expected_names)
    figures = findall(groot, 'Type', 'figure', 'Name', ...
        expected_names{name_index});
    assert(numel(figures) == 1, ...
        '阶段G分析界面“%s”未唯一创建。', expected_names{name_index});
end

% T2TA单站详细页必须保留“地面航迹/MN滑窗/平台航迹”三层时间线，并为
% 每个实际雷达站提供一个独立30 s滑块。当前最小测试总时长不足30 s，因此
% 滑块应安全禁用但仍保留控件；这同时覆盖短仿真不会产生退化Limits的异常。
t2ta_figure = findall(groot, 'Type', 'figure', ...
    'Name', '体系级航迹关联结果分析');
station_axes = findall(t2ta_figure, 'Tag', 'T2TAStationDetailAxis');
station_sliders = findall(t2ta_figure, 'Tag', 'T2TADetailTimeSlider');
window_labels = findall(t2ta_figure, 'Tag', 'T2TADetailWindowLabel');
target_tables = findall(t2ta_figure, 'Tag', 'T2TATargetSelectionTable');
assert(numel(target_tables) == 1, '右侧目标多选表必须唯一创建。');
target_column_names = target_tables.ColumnName;
assert(numel(target_column_names) == 2 && ...
    any(strcmp(target_column_names, '选')) && ...
    any(strcmp(target_column_names, '物理目标')) && ...
    size(target_tables.Data, 2) == 2, ...
    '右侧目标多选表只应保留“选”和“物理目标”两列。');
assert(isequal(target_tables.UserData(:)', [7, 8]), ...
    ['物理目标集合必须取关联事件两侧真值并集；平台侧T8即使未出现在' ...
    'ground true_id中也必须拥有独立目标页。']);
assert(numel(station_axes) == 4 && numel(station_sliders) == 4 && ...
    numel(window_labels) == 4, ...
    '四站T2TA详情必须各有一个三层坐标轴、独立时间滑块和窗口标签。');
for axis_index = 1:numel(station_axes)
    assert(isequal(station_axes(axis_index).YTick, [1 2 3]), ...
        '单站详情纵轴必须固定为地面/MN/平台三个层级。');
end
assert(all(strcmp(get(station_sliders, 'Enable'), 'off')), ...
    '总时长不足30 s时，单站时间滑块应保留但禁用。');
visit_t2ta_station_tabs(station_axes);
window_annotations = findall(t2ta_figure, 'Tag', 'T2TAWindowAnnotation');
assert(numel(findall(t2ta_figure, 'Tag', 'T2TADecisionMarker')) == 5 && ...
    numel(window_annotations) == 5, ...
    '全部五条单帧事件都必须绘制M/N判定标记和窗口文本。');
for annotation_index = 1:numel(window_annotations)
    assert(window_annotations(annotation_index).Rotation == 0, ...
        '单站M/N窗口文本必须采用横向显示。');
end
assert(numel(findall(t2ta_figure, 'Tag', 'T2TAFramePositionError')) == 2, ...
    '仅两条最终确认正确事件应进入单帧位置误差显示。');

% 目标详细页使用同一组坐标轴反复刷新，而辅助图元为了不进入图例会关闭句柄
% 可见性。这里人工插入隐藏探针，再通过宏观页正式点击回调切换到T8，以验证
% 刷新会删除上一个目标的全部图元，并验证错联事件同时归属于两侧物理目标页。
stale_refresh_probe = line(station_axes(1), [0, 1], [2.72, 2.72], ...
    'HandleVisibility', 'off', 'Tag', 'T2TAStaleRefreshProbe');
all_axes = findall(t2ta_figure, 'Type', 'axes');
macro_axis = gobjects(1, 0);
for axis_index = 1:numel(all_axes)
    if ~isempty(all_axes(axis_index).ButtonDownFcn)
        macro_axis = all_axes(axis_index);
        break;
    end
end
assert(~isempty(macro_axis), '未找到用于切换详细目标的宏观坐标轴。');
macro_axis.ButtonDownFcn(macro_axis, struct( ...
    'IntersectionPoint', [0, 2, 0]));
drawnow;
assert(~isgraphics(stale_refresh_probe), ...
    '目标切换后必须删除上一目标留下的隐藏辅助图元。');
visit_t2ta_station_tabs(station_axes);
target8_markers = findall(t2ta_figure, 'Tag', 'T2TADecisionMarker');
assert(numel(target8_markers) == 1 && strcmp(target8_markers.Marker, 'x'), ...
    '平台侧涉及T8的事件必须进入T8页面，并统一显示为错联红叉。');

% 宏观页图例沿用简洁口径：GRx之外只保留启动期、错联和门限拒绝。细分
% decision_outcome仍保留在日志和统计中，但不应生成额外状态图例项。
macro_legends = findall(t2ta_figure, 'Type', 'legend');
assert(numel(macro_legends) == 1, '最小单页场景应创建一个宏观状态图例。');
macro_legend_names = macro_legends.String;
expected_macro_legend_names = {'GR1', 'GR2', 'GR3', 'GR4', ...
    '启动期（虚线）', '错联（红×）', '门限拒绝（灰○）'};
assert(numel(macro_legend_names) == numel(expected_macro_legend_names) && ...
    all(ismember(expected_macro_legend_names, macro_legend_names)), ...
    '宏观图例必须严格由各GRx及启动期、错联、门限拒绝组成。');
assert(~any(ismember({'建立中错联（紫＋）', '正确拒绝（蓝◇）', ...
    '确认关联但真值未知（紫□）'}, macro_legend_names)), ...
    '宏观图例不得继续显示已合并的细分类别。');

% 正确率界面必须采用“总体 + 每站时间趋势”的新分页结构。这里检查页面名称，
% 同时确保已经删除旧分站汇总柱图页和热力图页，避免视觉改版只改标题未改结构。
rate_figure = findall(groot, 'Type', 'figure', 'Name', ...
    '体系级滑窗关联正确率（多雷达站）');
rate_tabs = findall(rate_figure, 'Type', 'uitab');
tab_titles = {rate_tabs.Title};
expected_tabs = {'总体时间趋势', 'GR1 时间趋势', 'GR2 时间趋势', ...
    'GR3 时间趋势', 'GR4 时间趋势', '分目标异常排序', ...
    '确认错联事件段', '统计口径说明'};
assert(numel(rate_tabs) == numel(expected_tabs) && ...
    all(ismember(expected_tabs, tab_titles)), ...
    '正确率界面应包含总体、四站趋势、异常明细和统计口径八个页面。');
assert(~any(ismember({'分雷达站统计', '雷达站—时间热力图'}, ...
    tab_titles)), '旧分站汇总页与雷达站热力图页必须从界面移除。');

% 正式趋势固定1 s且时间语义固定为报文到达时刻，顶部不应再出现任何下拉框。
% 该断言同时防止时间语义选择器或历史1/5/10 s窗口选择器回退。
dropdowns = findall(rate_figure, 'Type', 'uidropdown');
assert(isempty(dropdowns), ...
    '正确率界面应固定使用1 s报文到达时刻，不再显示任何时间选择框。');

labels = findall(rate_figure, 'Type', 'uilabel');
label_text = string({labels.Text});
assert(~any(contains(label_text, '固定1 s口径：')) && ...
    ~any(strcmp(label_text, '时间语义')) && ...
    ~any(contains(label_text, '统计聚合间隔')), ...
    '顶部不得保留时间选择或统计聚合间隔说明。');

legend_items = findall(rate_figure, 'Type', 'Legend');
legend_labels = strings(0, 1);
for legend_index = 1:numel(legend_items)
    current_labels = string(legend_items(legend_index).String);
    legend_labels = [legend_labels; current_labels(:)]; %#ok<AGROW>
end
five_names = {'确认正确', '确认错联', '未确定', '正确拒绝', '漏关联'};
assert(all(ismember(string(five_names), legend_labels)) && ...
    ~any(ismember(legend_labels, ["启动期", "门限拒绝", "不可评价"])), ...
    '滑窗正确率窗口应固定显示五类，包括当前为0的漏关联，不应凭空显示不可评价。');
assert_window_bars(rate_figure, [2 1 1 1 0], 5);

tables = findall(rate_figure, 'Type', 'uitable');
table_headers = strings(0, 1);
for table_index = 1:numel(tables)
    current_headers = string(tables(table_index).ColumnName);
    table_headers = [table_headers; current_headers(:)]; %#ok<AGROW>
end
assert(all(ismember(string(five_names), table_headers)) && ...
    ~any(strcmp(table_headers, '门限拒绝')), ...
    '分目标明细表必须与趋势图统一使用五类判决。');

assert(any(contains(label_text, '关联判决总数')) && ...
    ~any(contains(label_text, '统计事件总数')), ...
    '顶部指标应直接命名为“关联判决总数”。');
assert(any(contains(label_text, sprintf('应关联目标正确关联率\n50.0%%'))) && ...
    any(contains(label_text, sprintf('应关联目标错联率\n25.0%%'))) && ...
    any(contains(label_text, sprintf('应关联目标漏关联率\n0.0%%'))) && ...
    ~any(contains(label_text, '确认关联精度')), ...
    '三项比率须使用应关联目标分母；剩余25%%为未确定，不能计入漏关联。');

trend_layouts = findall(rate_figure, 'Tag', 'T2TAWindowTrendLayout');
assert(numel(trend_layouts) == 5 && ...
    all(arrayfun(@(layout) numel(layout.RowHeight) == 2 && ...
    numel(findall(layout, 'Type', 'axes')) == 2 && ...
    isempty(findall(layout, 'Type', 'uilabel')), trend_layouts)), ...
    '总体和各站必须仅保留两幅图的布局行，不应留下摘要占位。');
select_and_assert_kpis(rate_figure, '总体时间趋势', '总体', ...
    5, [2 1 0], 4, [50 25 0]);
select_and_assert_kpis(rate_figure, 'GR3 时间趋势', 'GR3', ...
    1, [0 0 0], 1, [0 0 0]);
select_and_assert_kpis(rate_figure, 'GR1 时间趋势', 'GR1', ...
    2, [1 0 0], 1, [100 0 0]);
select_and_assert_kpis(rate_figure, 'GR4 时间趋势', 'GR4', ...
    1, [0 1 0], 1, [0 100 0]);
for page = {'分目标异常排序', '确认错联事件段', '统计口径说明', '总体时间趋势'}
    select_and_assert_kpis(rate_figure, 'GR2 时间趋势', 'GR2', ...
        1, [1 0 0], 1, [100 0 0]);
    select_and_assert_kpis(rate_figure, page{1}, '总体', ...
        5, [2 1 0], 4, [50 25 0]);
end

% 仅为滑窗窗口另建两站非连续编号夹具，避免影响前面其他分析器的既有断言。
close(rate_figure);
t2tf_micro_logs = window_category_fixture(event_template);
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');
T2TA_Correct_associationate_rate(micro_file);
drawnow;
rate_figure = findall(groot, 'Type', 'figure', 'Name', ...
    '体系级滑窗关联正确率（多雷达站）');
rate_tabs = findall(rate_figure, 'Type', 'uitab');
assert(numel(rate_tabs) == 6 && ...
    all(ismember({'GR2 时间趋势', 'GR5 时间趋势'}, {rate_tabs.Title})), ...
    '实际站号应由日志驱动，不能按元数据硬编码GR1到GR4。');
assert_window_bars(rate_figure, [2 1 2 2 1], 3);
gray_bars = findall(rate_figure, 'Type', 'Bar', 'DisplayName', '不可评价');
assert(numel(gray_bars) == 3 && sum(arrayfun(@(b) sum(b.YData), gray_bars)) == 4, ...
    '两条信息不足事件应在总体与对应站灰柱中各计一次，不得并入未确定。');
labels = findall(rate_figure, 'Type', 'uilabel');
label_text = string({labels.Text});
assert(~any(contains(label_text, '累计：')) && ...
    ~any(contains(label_text, '不可评价')) && ...
    ~any(contains(label_text, '平台存在性未知')) && ...
    any(contains(label_text, sprintf('应关联目标漏关联率\n14.3%%'))), ...
    '摘要文字须移除；7个应关联目标中的1个漏关联仍应显示14.3%%。');
select_and_assert_kpis(rate_figure, 'GR5 时间趋势', 'GR5', ...
    5, [1 1 1], 4, [25 25 25]);
select_and_assert_kpis(rate_figure, 'GR2 时间趋势', 'GR2', ...
    5, [1 0 0], 3, [100 / 3 0 0]);
select_and_assert_kpis(rate_figure, '总体时间趋势', '总体', ...
    10, [2 1 1], 7, [200 / 7 100 / 7 100 / 7]);
target_table = findall(rate_figure, 'Tag', 'T2TAWindowTargetTable');
assert(isscalar(target_table) && isequal(target_table.Data(:, 1), {'T7'; 'T8'; 'T9'}), ...
    '应优先排列确认错联及漏关联，不能因正确拒绝更多就把T9排到漏关联T8前。');
assert(isequal(cell2mat(target_table.Data(:, 3:8)), ...
    [2 1 2 0 0 2; 0 0 0 0 1 0; 0 0 0 2 0 0]), ...
    '目标表五类与不可评价计数不正确。');
for name = {'应关联目标正确关联率', '应关联目标错联率', '应关联目标漏关联率'}
    assert(numel(findall(rate_figure, 'Type', 'line', 'DisplayName', name{1})) == 3, ...
        '总体及两站须绘制正确关联、错联、漏关联三项比率。');
end
overall_tab = rate_tabs(strcmp({rate_tabs.Title}, '总体时间趋势'));
missed_line = findall(overall_tab, 'Type', 'line', 'DisplayName', '应关联目标漏关联率');
assert(isscalar(missed_line) && abs(missed_line.YData - 100 / 7) < 1e-10, ...
    '漏关联曲线必须直接使用1/7，不能混入未确定或信息不足。');

% 无日志时保留总体、明细和说明页，计数为0，条件指标显示N/A。
close(rate_figure);
t2tf_micro_logs = struct([]);
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');
T2TA_Correct_associationate_rate(micro_file);
drawnow;
rate_figure = findall(groot, 'Type', 'figure', 'Name', ...
    '体系级滑窗关联正确率（多雷达站）');
labels = findall(rate_figure, 'Type', 'uilabel');
label_text = string({labels.Text});
assert(numel(findall(rate_figure, 'Type', 'uitab')) == 4 && ...
    any(label_text == "应关联目标正确关联率" + newline + "N/A") && ...
    any(label_text == "应关联目标漏关联率" + newline + "N/A"));
select_and_assert_kpis(rate_figure, '总体时间趋势', '总体', ...
    0, [0 0 0], 0, [NaN NaN NaN]);

fprintf('TEST_STAGE_G_MULTISTATION_ANALYSIS_SMOKE_OK\n');
end

function select_and_assert_kpis(figure_handle, page_title, scope_name, ...
        total_events, numerators, denominator, percentages)
% SELECT_AND_ASSERT_KPIS 通过真实选中页属性切换，检查指标范围及分式原始整数。
%
% 输入：
%   figure_handle/page_title - 当前滑窗窗口与目标分页标题；
%   scope_name              - 预期范围文字，总体或实际GR站号；
%   total_events            - 预期累计事件数，单位条；
%   numerators              - 正确/错联/漏关联三个预期分子，单位条；
%   denominator             - 三者共用的预期应关联目标总数，单位条；
%   percentages             - 手工夹具对应的三项预期百分比，NaN预期显示N/A。
%
% 输出：
%   无。断言标题、数量、百分比和三个分母均来自同一统计范围。仅设置SelectedTab
%   并刷新事件队列，不直接调用生产渲染函数，覆盖监听器实际触发与往返切换。
%   不读取生产日志或改动算法；不符合预期时assert定位到卡片的范围/计数绑定。
tabs = findall(figure_handle, 'Tag', 'T2TAWindowTabs');
pages = findall(tabs, 'Type', 'uitab');
page = pages(strcmp({pages.Title}, page_title));
assert(isscalar(tabs) && isscalar(page), '需要唯一的页组和目标页。');
tabs.SelectedTab = page;
drawnow;
panel = findall(figure_handle, 'Tag', 'T2TAWindowKpiPanel');
assert(isscalar(panel) && strcmp(panel.Title, [scope_name '关联指标']), ...
    '顶部范围标题未随选中页更新。');
labels = findall(panel, 'Type', 'uilabel');
label_text = string({labels.Text});
assert(any(label_text == string(sprintf('关联判决总数\n%d', total_events))));
titles = {'应关联目标正确关联率', '应关联目标错联率', '应关联目标漏关联率'};
descriptions = {'应关联目标中确认正确的数量', ...
    '应关联目标中确认错联的数量', '应关联目标中漏关联的数量'};
for index = 1:3
    expected_percent = 'N/A';
    if isfinite(percentages(index))
        expected_percent = sprintf('%.1f%%', percentages(index));
    end
    assert(any(label_text == string(sprintf('%s\n%s', titles{index}, expected_percent))) && ...
        any(label_text == string(sprintf('%s（%d）', descriptions{index}, numerators(index)))), ...
        '分子计数或百分比未切换到当前统计范围。');
end
assert(sum(label_text == string(sprintf('应关联的目标总数（%d）', denominator))) == 3, ...
    '三个分母必须同时更新为当前范围的实际整数计数。');
end

function assert_window_bars(figure_handle, expected_counts, page_count)
% ASSERT_WINDOW_BARS 检验五类固定图例对应的实际柱高及跨站累计守恒。
%
% 输入：有效滑窗图窗、五类总体计数向量(个)、总体加分站页数。输出为空，
% 不符即断言失败；总体和全部分站分别覆盖每条事件一次，合计为总体的两倍。
% 只检查本窗口，不将其他分析器不同的分类图例纳入五类约束。
names = {'确认正确', '确认错联', '未确定', '正确拒绝', '漏关联'};
for index = 1:numel(names)
    bars = findall(figure_handle, 'Type', 'Bar', 'DisplayName', names{index});
    assert(numel(bars) == page_count && ...
        sum(arrayfun(@(b) sum(b.YData), bars)) == 2 * expected_counts(index), ...
        '五类柱高或零值图例不符合总体/分站累计口径。');
end
end

function events = window_category_fixture(template)
% WINDOW_CATEGORY_FIXTURE 构造滑窗五类、未知信息与历史确认保留的独立UI夹具。
%
% 输入：已有微观事件模板；输出：10条事件，时间单位s，站号2/5，真值7/8/9。
% 五类预期[2,1,2,2,1]，不可评价2。T9正确拒绝2次，T8漏关联1次，用于验证
% 正确拒绝不提升异常排序。数据仅写临时MAT，不触碰正式日志或在线状态机。
events = repmat(template, 1, 10);
for index = 1:10
    events(index).station_id = 2 + 3 * mod(index + 1, 2);
    events(index).station_track_id = index;
    events(index).ground_id = index;
end
events(2).status = 'false_alarm';
events(2).platform_true_id = 8;
events(2).effective_platform_true_id = 8;
events(2).decision_outcome = 'confirmed_wrong';
for index = [3:6, 8, 9]
    events(index).effective_association_confirmed = false;
    events(index).association_confirmed = false;
    events(index).effective_platform_id = -1;
    events(index).effective_platform_true_id = -1;
end
events(3).decision_outcome = 'establishing_correct';
events(4).status = 'false_alarm';
events(4).platform_true_id = 8;
events(4).decision_outcome = 'establishing_wrong';
for index = [5, 6, 8, 9, 10]
    events(index).status = 'rejected';
    events(index).platform_id = -1;
    events(index).platform_true_id = -1;
end
for index = [5, 9]
    events(index).true_id = 9;
    events(index).expected_platform_present = false;
    events(index).decision_outcome = 'correct_rejection';
end
events(6).true_id = 8;
events(6).decision_outcome = 'rejected_expected';
events(7).effective_platform_true_id = -1;
events(7).decision_outcome = 'confirmed_unknown';
events(8).expected_platform_present = NaN;
events(8).decision_outcome = 'unevaluable';
% 第10条无本帧分配，但历史确认绑定仍有效，必须计入确认正确。
events(10).decision_outcome = 'confirmed_correct';
end

function cleanup_stage_g_smoke(original_directory, test_directory)
% CLEANUP_STAGE_G_SMOKE 关闭阶段G测试图窗并清理隔离的临时结果目录。
%
% 输入：
%   original_directory - 测试开始前MATLAB工作目录；
%   test_directory     - 本测试创建的临时根目录。
%
% 输出：
%   无。所有名称匹配的测试图窗会关闭；目录存在时递归删除。清理函数不触碰
%   项目results目录，且即使某个图窗未创建也可安全执行。
names = {'地面雷达跟踪效果展示（多雷达站）', ...
    '体系级航迹关联结果分析', '体系级滑窗关联正确率（多雷达站）', ...
    '体系级T2TA算法耗时（多雷达站）'};
for name_index = 1:numel(names)
    figures = findall(groot, 'Type', 'figure', 'Name', names{name_index});
    if ~isempty(figures), close(figures); end
end
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end

function visit_t2ta_station_tabs(axes_handles)
% VISIT_T2TA_STATION_TABS 正式切入全部站页，核验按需绘制后仍保留全部事件。
% 输入为单站UIAxes数组，无输出；每次切页触发生产监听，最后恢复原页签。
% 再次访问已绘制页必须复用对象，避免把性能优化退化为重复重建。
tab = ancestor(axes_handles(1), 'uitab');
group = tab.Parent; original = group.SelectedTab;
for index = 1:numel(axes_handles)
    group.SelectedTab = ancestor(axes_handles(index), 'uitab'); drawnow;
    assert(~isappdata(axes_handles(index), 'T2TAPendingDetailRender'));
end
objects = findall(group);
group.SelectedTab = original; drawnow;
assert(isequal(sort(findall(group)), sort(objects)), '重访详情页不应重建图元。');
end
