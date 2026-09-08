function test_t2ta_tracks_3d_track_tree()
% TEST_T2TA_TRACKS_3D_TRACK_TREE 验证真值和平台航迹父子复选树交互。
%
% 测试职责：
%   在临时结果目录构造主目标T2、被错联目标T9以及平台航迹P2、P20的最小
%   T2TA微观日志、真值和三维空间快照。通过正式主界面的“展示三维航迹”
%   回调打开查看器，验证两类父项、四个逐航迹子项、平台真值分段三级选项、
%   颜色/身份绑定和独立Visible切换；同时验证平台统一色与真值分段色互斥，
%   以及父项批量开关与“任一子项可见”汇总语义。
%
% 输入与输出：
%   无输入、无返回值。任一控件层级、图元身份或显隐联动不符合预期时assert
%   失败；成功时打印稳定完成标志。
%
% 单位、隔离与阶段边界：
%   合成位置为ECEF m，时间为s。所有MAT文件只写入系统临时目录，onCleanup
%   关闭本测试创建的窗口并删除该目录。本测试只调用离线展示，不运行或修改
%   T2TA关联、平台滤波、盲区聚类、体系融合及项目正式results数据。
test_file_directory = fileparts(mfilename('fullpath'));
project_root = fileparts(fileparts(test_file_directory));
if ~isfile(fullfile(project_root, 'T2TA_tracks_analyze.m'))
    display_script_path = which('T2TA_tracks_analyze');
    if isempty(display_script_path)
        error('test_t2ta_tracks_3d_track_tree:MissingDisplayScript', ...
            'MATLAB路径中没有T2TA_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
results_directory = fullfile(test_directory, 'results');
mkdir(results_directory);
cleanup = onCleanup(@() cleanup_t2ta_3d_track_tree_test( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);

ref_lla = [39, 116, 0];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
target_info = [struct('id', 2), struct('id', 9)];
target_traj(1) = struct('time', [1, 2], ...
    'pos_ecef', [ref_ecef + [100, 0, 8000]; ...
    ref_ecef + [200, 0, 8100]]');
target_traj(2) = struct('time', [1, 2], ...
    'pos_ecef', [ref_ecef + [0, 400, 9000]; ...
    ref_ecef + [0, 500, 9100]]');
ground_truth = struct('target_info', target_info, ...
    'target_traj', target_traj);
ground_radar = struct('id', 1, 'pos_lla', [39, 116, 50]);
sim_config = struct('ref_lla', ref_lla, 't_total', 2, ...
    'ground_radars', ground_radar);
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config); %#ok<NASGU>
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
    'ground_pos_ecef', ref_ecef + [100, 10, 8000], ...
    'platform_assoc_pos_ecef', ref_ecef + [105, 0, 8000], ...
    'platform_assoc_vel_ecef', [100, 0, 0], 'platform_state_time', 1);
t2tf_micro_logs = repmat(event_template, 1, 2); %#ok<NASGU>
t2tf_micro_logs(2).time = 2;
t2tf_micro_logs(2).arrival_time = 2;
t2tf_micro_logs(2).sample_time = 2;
t2tf_micro_logs(2).packet_sequence = 2;
t2tf_micro_logs(2).station_track_id = 2;
t2tf_micro_logs(2).ground_id = 2;
t2tf_micro_logs(2).platform_id = 20;
t2tf_micro_logs(2).platform_true_id = 9;
t2tf_micro_logs(2).effective_platform_id = 20;
t2tf_micro_logs(2).effective_platform_true_id = 9;
t2tf_micro_logs(2).decision_outcome = 'confirmed_wrong';
t2tf_micro_logs(2).status = 'false_alarm';
t2tf_micro_logs(2).ground_pos_ecef = ref_ecef + [200, 10, 8100];
t2tf_micro_logs(2).platform_assoc_pos_ecef = ref_ecef + [0, 505, 9100];
t2tf_micro_logs(2).platform_state_time = 2;
t2tf_micro_log_meta = struct('schema_version', 3, 'station_ids', 1, ...
    'station_datalink_interval_s', 1, 'window_m', 2, 'window_n', 3); %#ok<NASGU>
micro_file = fullfile(results_directory, 't2tf_micro_log.mat');
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');

platform_template = struct('id', 2, 'pos_ecef', ref_ecef, ...
    'vel_ecef', [100, 0, 0], 'target_id_true', 2);
snapshot_template = struct('time', 1, 'platform_tracks', platform_template, ...
    'ownship_pos_ecef', ref_ecef + [-1000, 0, 7000]);
snapshots = repmat(snapshot_template, 1, 2);
for snapshot_index = 1:2
    p2 = platform_template;
    p2.id = 2;
    p2.pos_ecef = ref_ecef + [100 * snapshot_index, 0, ...
        7900 + 100 * snapshot_index];
    p20 = platform_template;
    p20.id = 20;
    if snapshot_index == 1
        p20.target_id_true = 2;
    else
        p20.target_id_true = 9;
    end
    p20.pos_ecef = ref_ecef + [0, 400 + 100 * snapshot_index, ...
        8900 + 100 * snapshot_index];
    snapshots(snapshot_index).time = snapshot_index;
    snapshots(snapshot_index).platform_tracks = [p2, p20];
    snapshots(snapshot_index).ownship_pos_ecef = ...
        ref_ecef + [-1000 + 50 * snapshot_index, 0, 7000];
end
t2tf_3d_spatial_log = struct('snapshots', snapshots); %#ok<NASGU>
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
truth_parent = findall(viewer, 'Tag', 'T2TA3DTruthParent');
platform_parent = findall(viewer, 'Tag', 'T2TA3DPlatformParent');
truth_children = findall(viewer, 'Tag', 'T2TA3DTruthChild');
platform_children = findall(viewer, 'Tag', 'T2TA3DPlatformChild');
platform_truth_boxes = findall(viewer, ...
    'Tag', 'T2TA3DPlatformTruthSegmentsChild');
controls = findall(viewer, 'Tag', 'T2TA3DFilterControls');
assert(isscalar(truth_parent) && isscalar(platform_parent) && ...
    numel(truth_children) == 2 && numel(platform_children) == 2 && ...
    numel(platform_truth_boxes) == 2, ...
    '真实航迹和平台航迹必须创建父子项，且每个平台批号有一个真值分段下级项。');
assert(isscalar(controls) && strcmp(controls.Scrollable, 'on'), ...
    '父子目录增加后，三维筛选区必须使用原生连续滚动布局。');

truth_child_ids = arrayfun(@(item) item.UserData.track_id, truth_children);
platform_child_ids = arrayfun(@(item) item.UserData.track_id, ...
    platform_children);
assert(isequal(sort(truth_child_ids(:))', [2, 9]) && ...
    isequal(sort(platform_child_ids(:))', [2, 20]), ...
    '子项必须分别绑定主/错联真值T2、T9和平台航迹P2、P20。');
p2_child = platform_children(platform_child_ids == 2);
p20_child = platform_children(platform_child_ids == 20);
assert(strcmp(p2_child.Text, '平台航迹 P2（真值T2）') && ...
    strcmp(p20_child.Text, '平台航迹 P20（真值T2/T9）'), ...
    '平台航迹子项必须明确标出该平台批号对应的真实目标。');
platform_truth_box_ids = arrayfun(@(item) item.UserData.track_id, ...
    platform_truth_boxes);
p2_truth_box = platform_truth_boxes(platform_truth_box_ids == 2);
p20_truth_box = platform_truth_boxes(platform_truth_box_ids == 20);
assert(~p2_truth_box.Value && ~p20_truth_box.Value && ...
    strcmp(p2_truth_box.Text, '分段展示真值') && ...
    strcmp(p20_truth_box.Text, '分段展示真值') && ...
    isequal(p20_truth_box.UserData.truth_ids, [2 9]), ...
    '平台真值分段项必须默认关闭，并保存P20的T2/T9真值集合。');
truth_lines = findall(viewer, 'Tag', 'T2TA3DTruthTrack');
platform_lines = findall(viewer, 'Tag', 'T2TA3DPlatformTrack');
platform_truth_segments = findall(viewer, ...
    'Tag', 'T2TA3DPlatformTruthSegment');
assert(all(strcmp(get(truth_lines, 'Visible'), 'on')) && ...
    all(strcmp(get(platform_lines, 'Visible'), 'on')) && ...
    all(strcmp(get(platform_truth_segments, 'Visible'), 'off')), ...
    '初始状态必须显示统一色平台航迹，并隐藏默认未选的真值分段图层。');

t9_child = truth_children(truth_child_ids == 9);
t9_child.Value = false;
t9_child.ValueChangedFcn(t9_child, struct());
drawnow;
truth_line_ids = arrayfun(@(item) item.UserData.track_id, truth_lines);
t2_line = truth_lines(truth_line_ids == 2);
t9_line = truth_lines(truth_line_ids == 9);
truth_start_labels = findall(viewer, 'Tag', 'T2TA3DTruthStartLabel');
t9_start_label = truth_start_labels(strcmp( ...
    string({truth_start_labels.UserData}), 'T9 起点'));
assert(strcmp(t2_line.Visible, 'on') && strcmp(t9_line.Visible, 'off') && ...
    isscalar(t9_start_label) && strcmp(t9_start_label.Visible, 'off') && ...
    truth_parent.Value, ...
    '关闭T9子项必须只隐藏T9折线及起点附属图元，并保留T2和父项。');

truth_parent.Value = false;
truth_parent.ValueChangedFcn(truth_parent, struct());
drawnow;
assert(~any([truth_children.Value]) && ...
    all(strcmp(get(truth_lines, 'Visible'), 'off')), ...
    '关闭真实航迹父项必须关闭全部真值子项和真值折线。');
truth_parent.Value = true;
truth_parent.ValueChangedFcn(truth_parent, struct());
drawnow;
assert(all([truth_children.Value]) && ...
    all(strcmp(get(truth_lines, 'Visible'), 'on')), ...
    '重新打开真实航迹父项必须恢复全部真值子项和真值折线。');

p20_segment_ids = arrayfun(@(item) item.UserData.track_id, ...
    platform_truth_segments);
p20_segments = platform_truth_segments(p20_segment_ids == 20);
p2_segments = platform_truth_segments(p20_segment_ids == 2);
assert(numel(p20_segments) == 2 && numel(p2_segments) == 1 && ...
    isequal(sort(arrayfun(@(item) item.UserData.truth_id, ...
    p20_segments))', [2 9]), ...
    'P20必须按T2→T9切换拆成两段，P2必须保持单一T2段。');
platform_line_ids = arrayfun(@(item) item.UserData.track_id, platform_lines);
p2_line = platform_lines(platform_line_ids == 2);
p20_line = platform_lines(platform_line_ids == 20);
p20_truth_box.Value = true;
p20_truth_box.ValueChangedFcn(p20_truth_box, struct());
drawnow;
p20_segment_labels = findall(viewer, ...
    'Tag', 'T2TA3DPlatformTruthSegmentStartLabel');
p20_label_texts = string({p20_segment_labels.UserData});
assert(strcmp(p20_line.Visible, 'off') && ...
    all(strcmp(get(p20_segments, 'Visible'), 'on')) && ...
    strcmp(p2_line.Visible, 'on') && ...
    all(strcmp(get(p2_segments, 'Visible'), 'off')) && ...
    any(p20_label_texts == "P20→T2") && ...
    any(p20_label_texts == "P20→T9"), ...
    '开启P20分段模式必须用T2/T9彩色段替代统一色P20并显示两个段首标签。');
p20_child.Value = false;
p20_child.ValueChangedFcn(p20_child, struct());
drawnow;
assert(all(strcmp(get(p20_segments, 'Visible'), 'off')) && ...
    strcmp(p20_line.Visible, 'off') && p20_truth_box.Value, ...
    '关闭P20平台子项必须隐藏两套图层，但保留真值分段模式选择。');
p20_child.Value = true;
p20_child.ValueChangedFcn(p20_child, struct());
drawnow;
assert(all(strcmp(get(p20_segments, 'Visible'), 'on')) && ...
    strcmp(p20_line.Visible, 'off'), ...
    '重新打开P20必须恢复此前选择的真值分段显示模式。');
p20_truth_box.Value = false;
p20_truth_box.ValueChangedFcn(p20_truth_box, struct());
drawnow;
assert(strcmp(p20_line.Visible, 'on') && ...
    all(strcmp(get(p20_segments, 'Visible'), 'off')), ...
    '关闭P20真值分段模式必须恢复统一色平台航迹并隐藏分段图层。');

p20_child.Value = false;
p20_child.ValueChangedFcn(p20_child, struct());
drawnow;
assert(strcmp(p2_line.Visible, 'on') && strcmp(p20_line.Visible, 'off') && ...
    platform_parent.Value, ...
    '关闭P20子项必须只隐藏P20，并保留P2及平台父项选中状态。');
p2_child.Value = false;
p2_child.ValueChangedFcn(p2_child, struct());
drawnow;
assert(~platform_parent.Value && ...
    all(strcmp(get(platform_lines, 'Visible'), 'off')), ...
    '全部平台子项关闭后，平台父项必须自动取消选中。');
p20_child.Value = true;
p20_child.ValueChangedFcn(p20_child, struct());
drawnow;
assert(platform_parent.Value && strcmp(p20_line.Visible, 'on') && ...
    strcmp(p2_line.Visible, 'off'), ...
    '重新打开单个P20子项必须只恢复P20并同步选中平台父项。');

fprintf('TEST_T2TA_TRACKS_3D_TRACK_TREE_OK\n');
end

function cleanup_t2ta_3d_track_tree_test(original_directory, test_directory)
% CLEANUP_T2TA_3D_TRACK_TREE_TEST 清理三维父子复选测试窗口及临时数据。
%
% 输入原工作目录与本测试明确创建的临时根目录；无输出。函数只关闭T2TA主
% 分析窗口和单目标三维诊断窗口，恢复工作目录，并递归删除该临时目录；
% 即使窗口或目录已不存在也安全返回，不触碰项目results和用户文件。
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
