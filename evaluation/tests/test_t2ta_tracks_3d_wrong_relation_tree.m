function test_t2ta_tracks_3d_wrong_relation_tree()
% TEST_T2TA_TRACKS_3D_WRONG_RELATION_TREE 验证三维错联连续段父子筛选。
%
% 测试职责：
%   构造同一GR1/批号2到P20关系在2～3 s连续错联、5 s中断后再次错联的
%   最小离线数据。通过正式T2TA分析窗口打开三维诊断，验证这组关系被切成
%   两个子目录，而不是合并成红色端点云；同时验证雷达站总项追加批号、右栏
%   加宽、每段下级完整航迹选项默认关闭、5点全寿命恢复、共享图元去重，以及
%   两侧上下文独立于普通雷达/平台航迹开关和父子复选框联动。
%
% 输入与输出：
%   无输入、无返回值。任一分段、身份、图元归属或显隐行为不符合约定时assert
%   失败；成功时打印稳定完成标志。
%
% 单位、隔离与阶段边界：
%   合成位置为ECEF m，时间为s，本站数据链周期为1 s，因此连续阈值为1.5 s。
%   所有MAT文件只写入系统临时目录；清理函数只关闭本测试窗口并删除该目录。
%   测试仅驱动离线显示，不运行或改变T2TA关联、盲区聚类和体系融合算法。
test_file_directory = fileparts(mfilename('fullpath'));
project_root = fileparts(fileparts(test_file_directory));
if ~isfile(fullfile(project_root, 'T2TA_tracks_analyze.m'))
    display_script_path = which('T2TA_tracks_analyze');
    if isempty(display_script_path)
        error('test_t2ta_tracks_3d_wrong_relation_tree:MissingDisplayScript', ...
            'MATLAB路径中没有T2TA_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
results_directory = fullfile(test_directory, 'results');
mkdir(results_directory);
cleanup = onCleanup(@() cleanup_t2ta_3d_wrong_relation_tree_test( ...
    original_directory, test_directory));
cd(test_directory);

ref_lla = [39, 116, 0];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
sample_times = 1:5;
target_info = [struct('id', 2), struct('id', 9)];
target_traj(1) = struct('time', sample_times, ...
    'pos_ecef', (ref_ecef + [100 * sample_times(:), ...
    zeros(numel(sample_times), 1), 8000 + 10 * sample_times(:)])');
target_traj(2) = struct('time', sample_times, ...
    'pos_ecef', (ref_ecef + [zeros(numel(sample_times), 1), ...
    400 + 100 * sample_times(:), 9000 + 10 * sample_times(:)])');
ground_truth = struct('target_info', target_info, ...
    'target_traj', target_traj);
ground_radar = struct('id', 1, 'pos_lla', [39, 116, 50]);
sim_config = struct('ref_lla', ref_lla, 't_total', 5, ...
    'ground_radars', ground_radar);
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(results_directory, 'sim_results_lite.mat'), 'lite_results');

event_template = struct('time', 1, 'arrival_time', 1, 'sample_time', 1, ...
    'packet_sequence', 1, 'station_id', 1, 'ground_id', 1, ...
    'station_track_id', 1, 'true_id', 2, 'platform_id', 2, ...
    'platform_true_id', 2, 'effective_platform_id', 2, ...
    'effective_platform_true_id', 2, ...
    'effective_association_confirmed', true, ...
    'association_confirmed', true, 'expected_platform_present', true, ...
    'association_stage', 'platform', 'assignment_method', 'hungarian', ...
    'decision_outcome', 'confirmed_correct', 'status', 'correct', ...
    'd2', 1, 'window_hits', 2, 'window_str', '[1 1 0]', ...
    'ground_pos_ecef', ref_ecef + [100, 10, 8010], ...
    'platform_assoc_pos_ecef', ref_ecef + [105, 0, 8010], ...
    'platform_assoc_vel_ecef', [100, 0, 0], 'platform_state_time', 1);
t2tf_micro_logs = repmat(event_template, 1, numel(sample_times));
for event_index = 1:numel(sample_times)
    event_time = sample_times(event_index);
    t2tf_micro_logs(event_index).time = event_time;
    t2tf_micro_logs(event_index).arrival_time = event_time;
    t2tf_micro_logs(event_index).sample_time = event_time;
    t2tf_micro_logs(event_index).packet_sequence = event_index;
    t2tf_micro_logs(event_index).ground_id = 2;
    t2tf_micro_logs(event_index).station_track_id = 2;
    t2tf_micro_logs(event_index).ground_pos_ecef = ...
        ref_ecef + [100 * event_time, 10, 8000 + 10 * event_time];
    t2tf_micro_logs(event_index).platform_assoc_pos_ecef = ...
        ref_ecef + [100 * event_time + 5, 0, 8000 + 10 * event_time];
    t2tf_micro_logs(event_index).platform_state_time = event_time;
end
wrong_times = [2, 3, 5];
for wrong_index = 1:numel(wrong_times)
    event_time = wrong_times(wrong_index);
    event_index = event_time;
    t2tf_micro_logs(event_index).platform_id = 20;
    t2tf_micro_logs(event_index).platform_true_id = 9;
    t2tf_micro_logs(event_index).effective_platform_id = 20;
    t2tf_micro_logs(event_index).effective_platform_true_id = 9;
    t2tf_micro_logs(event_index).decision_outcome = 'confirmed_wrong';
    t2tf_micro_logs(event_index).status = 'false_alarm';
    t2tf_micro_logs(event_index).platform_assoc_pos_ecef = ...
        ref_ecef + [0, 400 + 100 * event_time, 9000 + 10 * event_time];
    t2tf_micro_logs(event_index).platform_state_time = event_time;
end
t2tf_micro_log_meta = struct('schema_version', 3, 'station_ids', 1, ...
    'station_datalink_interval_s', 1, 'window_m', 2, 'window_n', 3);
micro_file = fullfile(results_directory, 't2tf_micro_log.mat');
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');

platform_template = struct('id', 2, 'pos_ecef', ref_ecef, ...
    'vel_ecef', [100, 0, 0]);
snapshot_template = struct('time', 1, 'platform_tracks', platform_template, ...
    'ownship_pos_ecef', ref_ecef + [-1000, 0, 7000]);
snapshots = repmat(snapshot_template, 1, numel(sample_times));
for snapshot_index = 1:numel(sample_times)
    p2 = platform_template;
    p2.id = 2;
    p2.pos_ecef = ref_ecef + [100 * snapshot_index, 0, ...
        8000 + 10 * snapshot_index];
    p20 = platform_template;
    p20.id = 20;
    p20.pos_ecef = ref_ecef + [0, 400 + 100 * snapshot_index, ...
        9000 + 10 * snapshot_index];
    snapshots(snapshot_index).time = snapshot_index;
    snapshots(snapshot_index).platform_tracks = [p2, p20];
end
t2tf_3d_spatial_log = struct('snapshots', snapshots);
save(fullfile(results_directory, 't2tf_3d_spatial_log.mat'), ...
    't2tf_3d_spatial_log');

T2TA_tracks_analyze(micro_file);
drawnow;
main_figure = findall(groot, 'Type', 'figure', ...
    'Name', '体系级航迹关联结果分析');
assert(isscalar(main_figure), 'T2TA主分析窗口没有唯一创建。');
button_3d = findall(main_figure, 'Type', 'uibutton', ...
    'Text', '展示三维航迹');
assert(isscalar(button_3d), '没有找到唯一的三维航迹按钮。');
button_3d.ButtonPushedFcn(button_3d, struct());
drawnow;

viewer = findall(groot, 'Type', 'figure', ...
    'Name', 'T2TA三维诊断（1个目标）');
assert(isscalar(viewer), '选择T2后没有唯一创建T2TA三维诊断窗口。');
wrong_parent = findall(viewer, 'Tag', 'T2TA3DWrongRelationParent');
wrong_children = findall(viewer, 'Tag', 'T2TA3DWrongRelationChild');
full_ground_children = findall(viewer, 'Tag', ...
    'T2TA3DWrongFullGroundChild');
assert(isscalar(wrong_parent) && numel(wrong_children) == 2, ...
    '同一错联关系跨越长中断时必须生成一个父项和两个连续段子项。');
assert(numel(full_ground_children) == 2 && ...
    ~any([full_ground_children.Value]), ...
    '每个错联段必须有一个默认关闭的完整雷达站航迹下级选项。');
assert(strcmp(wrong_parent.Text, '显示错联关系（2段）'), ...
    '错联父项必须使用“显示错联关系”和连续段数量。');

child_ids = arrayfun(@(item) item.UserData.track_id, wrong_children);
[~, child_order] = sort(child_ids);
wrong_children = wrong_children(child_order);
full_group_ids = arrayfun(@(item) item.UserData.relation_group_id, ...
    full_ground_children);
[~, full_order] = sort(full_group_ids);
full_ground_children = full_ground_children(full_order);
assert(wrong_children(1).Value && ~wrong_children(2).Value, ...
    '三维诊断初始必须只显示按时间排序的第一段错联关系。');
assert(contains(wrong_children(1).Text, 'GR1/批2(T2)') && ...
    contains(wrong_children(1).Text, 'P20(T9)') && ...
    contains(wrong_children(1).Text, '2.0～3.0s') && ...
    contains(wrong_children(1).Text, '2帧'), ...
    '首段子项必须完整说明两侧批号、真值、时段和帧数。');
assert(contains(wrong_children(2).Text, '5.0～5.0s') && ...
    contains(wrong_children(2).Text, '1帧'), ...
    '长中断后的第二段必须拥有独立时段和帧数标签。');

assert(count_visible_t2ta_3d_tag(viewer, ...
    'T2TA3DWrongGroundContext') == 1 && ...
    count_visible_t2ta_3d_tag(viewer, ...
    'T2TA3DWrongPlatformContext') == 1 && ...
    count_visible_t2ta_3d_tag(viewer, 'T2TA3DWrongMarker') == 2 && ...
    count_visible_t2ta_3d_tag(viewer, 'T2TA3DWrongConnector') == 2, ...
    '默认首段必须独立显示两侧上下文及该段两帧的端点和连接线。');
assert(count_visible_t2ta_3d_tag(viewer, ...
    'T2TA3DWrongFullGroundTrack') == 0 && ...
    isscalar(findall(viewer, 'Tag', 'T2TA3DWrongFullGroundTrack')), ...
    '同一站级批号的完整航迹必须只创建一份共享图元并默认隐藏。');

controls = findall(viewer, 'Tag', 'T2TA3DFilterControls');
assert(isscalar(controls) && isequal(controls.ColumnWidth, {18, 18, '1x'}) && ...
    isequal(controls.Parent.Parent.Parent.ColumnWidth, {'1x', 420}), ...
    '筛选区必须采用三级目录列，并把右侧固定宽度扩展到420 px。');

station_box = findall(viewer, 'Type', 'uicheckbox', ...
    'Text', 'GR1雷达站航迹（批号2）');
platform_parent = findall(viewer, 'Tag', 'T2TA3DPlatformParent');
assert(isscalar(station_box) && isscalar(platform_parent), ...
    '雷达站航迹项必须追加实际批号，且平台父复选框必须存在。');
assert(strcmp(station_box.Tooltip, station_box.Text), ...
    '雷达站批号文字必须同时写入Tooltip以便窄窗口完整查看。');
station_box.Value = false;
station_box.ValueChangedFcn(station_box, struct());
platform_parent.Value = false;
platform_parent.ValueChangedFcn(platform_parent, struct());
drawnow;
assert(count_visible_t2ta_3d_tag(viewer, ...
    'T2TA3DWrongGroundContext') == 1 && ...
    count_visible_t2ta_3d_tag(viewer, ...
    'T2TA3DWrongPlatformContext') == 1, ...
    '关闭普通雷达/平台航迹后，选中错联段仍必须自带双方上下文。');

assert(all(contains(string({full_ground_children.Text}), ...
    '展示完整雷达站航迹：GR1/批号2（5点）')), ...
    '两个错联段的下级选项都必须说明同一GR1/批号2完整航迹含5点。');
full_ground_children(1).Value = true;
full_ground_children(1).ValueChangedFcn(full_ground_children(1), struct());
drawnow;
full_lines = findall(viewer, 'Tag', 'T2TA3DWrongFullGroundTrack');
full_start_labels = findall(viewer, 'Tag', ...
    'T2TA3DWrongFullGroundStartLabel');
assert(isscalar(full_lines) && strcmp(full_lines.Visible, 'on') && ...
    numel(full_lines.XData) == 5 && isscalar(full_start_labels) && ...
    strcmp(full_start_labels.Visible, 'on'), ...
    '勾选下级选项必须显示5点完整航迹及其唯一真实起点标签。');
full_ground_children(2).Value = true;
full_ground_children(2).ValueChangedFcn(full_ground_children(2), struct());
full_ground_children(1).Value = false;
full_ground_children(1).ValueChangedFcn(full_ground_children(1), struct());
drawnow;
assert(strcmp(full_lines.Visible, 'on'), ...
    '同批号任一完整航迹选项仍选中时，共享图元不得被另一项关闭。');
full_ground_children(2).Value = false;
full_ground_children(2).ValueChangedFcn(full_ground_children(2), struct());
drawnow;
assert(strcmp(full_lines.Visible, 'off'), ...
    '同批号全部完整航迹选项关闭后，共享图元必须隐藏。');

wrong_children(2).Value = true;
wrong_children(2).ValueChangedFcn(wrong_children(2), struct());
drawnow;
assert(count_visible_t2ta_3d_tag(viewer, ...
    'T2TA3DWrongGroundContext') == 2 && ...
    count_visible_t2ta_3d_tag(viewer, 'T2TA3DWrongMarker') == 3 && ...
    wrong_parent.Value, ...
    '单独打开第二段必须增加且仅增加该段图元，并保持父项选中。');
wrong_children(1).Value = false;
wrong_children(1).ValueChangedFcn(wrong_children(1), struct());
drawnow;
assert(count_visible_t2ta_3d_tag(viewer, ...
    'T2TA3DWrongGroundContext') == 1 && ...
    count_visible_t2ta_3d_tag(viewer, 'T2TA3DWrongMarker') == 1, ...
    '关闭首段后必须只保留第二段的一帧错联关系。');

wrong_parent.Value = false;
wrong_parent.ValueChangedFcn(wrong_parent, struct());
drawnow;
assert(~any([wrong_children.Value]) && ...
    ~any([full_ground_children.Value]) && ...
    count_visible_t2ta_3d_tag(viewer, 'T2TA3DWrongMarker') == 0, ...
    '关闭错联父项必须关闭全部连续段、完整航迹选项及其图元。');
wrong_parent.Value = true;
wrong_parent.ValueChangedFcn(wrong_parent, struct());
drawnow;
assert(all([wrong_children.Value]) && ...
    ~any([full_ground_children.Value]) && ...
    count_visible_t2ta_3d_tag(viewer, 'T2TA3DWrongMarker') == 3, ...
    '重新打开错联父项必须恢复错联段，但不得自动打开可选完整航迹。');

fprintf('TEST_T2TA_TRACKS_3D_WRONG_RELATION_TREE_OK\n');
end

function count = count_visible_t2ta_3d_tag(figure_handle, tag)
% COUNT_VISIBLE_T2TA_3D_TAG 按可见样本数检查批量图元，普通上下文按图元计数。
% 输入为测试窗口和Tag，无输出副作用。标记数读取全部有限XData，连线数为
% 有效端点数/2，并核验NaN断线及sample_time样本数，防止优化丢帧或跨帧串线。
handles = findall(figure_handle, 'Tag', tag); count = 0;
for index = 1:numel(handles)
    item = handles(index);
    if ~strcmp(item.Visible, 'on'), continue; end
    if strcmp(tag, 'T2TA3DWrongMarker')
        samples = nnz(isfinite(item.XData));
        assert(numel(item.UserData.sample_time) == samples);
        count = count + samples;
    elseif strcmp(tag, 'T2TA3DWrongConnector')
        samples = nnz(isfinite(item.XData))/2;
        assert(all(isnan(item.XData(3:3:end))) && ...
            numel(item.UserData.sample_time) == samples);
        count = count + samples;
    else
        count = count + 1;
    end
end
end

function cleanup_t2ta_3d_wrong_relation_tree_test( ...
        original_directory, test_directory)
% CLEANUP_T2TA_3D_WRONG_RELATION_TREE_TEST 清理错联连续段测试资源。
%
% 输入原工作目录与本测试创建的临时根目录；无输出。函数只关闭T2TA主窗口和
% 单目标三维窗口、恢复工作目录并递归删除明确的临时目录，不触碰项目results。
figure_names = {'体系级航迹关联结果分析', 'T2TA三维诊断（1个目标）'};
for name_index = 1:numel(figure_names)
    figures = findall(groot, 'Type', 'figure', 'Name', ...
        figure_names{name_index});
    if ~isempty(figures)
        close(figures);
    end
end
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
