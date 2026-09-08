function test_stage_g_multistation_analysis_smoke()
% TEST_STAGE_G_MULTISTATION_ANALYSIS_SMOKE 验证阶段G四个多站分析入口可共同打开。
%
% 职责：
%   在临时结果目录构造四站同批号、同物理目标的最小schema v3日志，依次打开
%   地面跟踪、T2TA过程、正确率和算法耗时界面，并检查每个正式图窗名称唯一
%   存在。该测试用于捕获UI布局、复合身份Map和旧/新字段规范化的运行期错误。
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
    ~any(strcmp(label_text, '时间语义')), ...
    '正确率界面顶部不得保留橘黄色口径说明或时间语义标签。');

legend_items = findall(rate_figure, 'Type', 'Legend');
legend_labels = strings(0, 1);
for legend_index = 1:numel(legend_items)
    current_labels = string(legend_items(legend_index).String);
    legend_labels = [legend_labels; current_labels(:)]; %#ok<AGROW>
end
assert(any(strcmp(legend_labels, '门限拒绝')), ...
    '正确率窗口应把全部未分配事件统一显示为“门限拒绝”。');
assert(~any(strcmp(legend_labels, '正确拒绝')) && ...
    ~any(strcmp(legend_labels, '应关联但拒绝')), ...
    '正确率窗口不应继续把拒绝事件拆成两个真值类别。');

tables = findall(rate_figure, 'Type', 'uitable');
table_headers = strings(0, 1);
for table_index = 1:numel(tables)
    current_headers = string(tables(table_index).ColumnName);
    table_headers = [table_headers; current_headers(:)]; %#ok<AGROW>
end
assert(any(strcmp(table_headers, '门限拒绝')) && ...
    ~any(strcmp(table_headers, '应关联但拒绝')), ...
    '分目标明细表必须与趋势图统一使用“门限拒绝”口径。');

assert(any(contains(label_text, '关联判决总数')) && ...
    ~any(contains(label_text, '统计事件总数')), ...
    '顶部指标应直接命名为“关联判决总数”。');

fprintf('TEST_STAGE_G_MULTISTATION_ANALYSIS_SMOKE_OK\n');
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
