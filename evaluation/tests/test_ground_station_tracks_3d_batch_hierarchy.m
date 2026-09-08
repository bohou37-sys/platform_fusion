function test_ground_station_tracks_3d_batch_hierarchy()
% TEST_GROUND_STATION_TRACKS_3D_BATCH_HIERARCHY 验证三维分站批号子项与起点标注。
%
% =========================================================================
% 测试目标
% =========================================================================
% 构造GR1两个批号、GR2一个批号共同涉及T1的最小日志。其中GR1批号1按
% T1→T2→T1变化，应形成两个T1连续片段；GR1批号2和GR2批号5各形成一个
% 连续片段。打开T1三维窗口后验证：
%   1. 每个雷达站具有一级复选框，每个相关批号具有缩进二级复选框；
%   2. 默认只显示第一个雷达站GR1及其全部批号，GR2默认隐藏；
%   3. GR1两个批号使用不同颜色；
%   4. 每个连续片段具有独立起点标记和批号文字；
%   5. 一级复选可批量开关子项，二级复选可独立控制本批号图元。
%
% =========================================================================
% 副作用边界
% =========================================================================
% 全部MAT文件位于系统临时目录；onCleanup关闭测试图窗并删除临时目录。
% 不读取项目results，不调用仿真、站级跟踪或体系融合算法。

test_file_directory = fileparts(mfilename('fullpath'));
project_root = fileparts(fileparts(test_file_directory));
if ~isfile(fullfile(project_root, 'Ground_station_tracks_analyze.m'))
    display_script_path = which('Ground_station_tracks_analyze');
    if isempty(display_script_path)
        error('test_ground_station_tracks_3d_batch_hierarchy:MissingDisplayScript', ...
            'MATLAB路径中没有Ground_station_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_3d_hierarchy_test( ...
    original_directory, test_directory)); %#ok<MSNU>
cd(test_directory);

ref_lla = [30, 110, 1000];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
target_info = [struct('id', 1), struct('id', 2)];
target_traj = repmat(struct('time', [1, 2, 3], ...
    'pos_ecef', [ref_ecef; ref_ecef + [100, 0, 0]; ...
    ref_ecef + [200, 0, 0]]'), 1, 2);
ground_truth = struct('target_info', target_info, ...
    'target_traj', target_traj);
ground_radars = [struct('id', 1, 'pos_lla', ref_lla), ...
    struct('id', 2, 'pos_lla', ref_lla + [0.01, 0.01, 0])];
sim_config = struct('ref_lla', ref_lla, 't_total', 3, ...
    'ground_radars', ground_radars);
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(test_directory, 'sim_results_lite.mat'), 'lite_results');

track_template = struct('station_id', 1, 'id', 1, ...
    'station_track_id', 1, 'state', zeros(6, 1), ...
    'source', 'ground1', 'true_id', 1);
frame_template = struct('time', 1, ...
    'tracks', repmat(track_template, 1, 0));
t2tf_raw_gr_logs = repmat(frame_template, 1, 3); %#ok<MSNU>
batch1_true_ids = [1, 2, 1];
for frame_index = 1:3
    tracks = repmat(track_template, 1, 3);
    tracks(1).station_id = 1;
    tracks(1).id = 1;
    tracks(1).station_track_id = 1;
    tracks(1).source = 'ground1';
    tracks(1).true_id = batch1_true_ids(frame_index);
    tracks(1).state(1:3) = ...
        (ref_ecef + [frame_index * 100, 0, 0])';

    tracks(2).station_id = 1;
    tracks(2).id = 2;
    tracks(2).station_track_id = 2;
    tracks(2).source = 'ground1';
    tracks(2).true_id = 1;
    tracks(2).state(1:3) = ...
        (ref_ecef + [frame_index * 100, 100, 0])';

    tracks(3).station_id = 2;
    tracks(3).id = 5;
    tracks(3).station_track_id = 5;
    tracks(3).source = 'ground2';
    tracks(3).true_id = 1;
    tracks(3).state(1:3) = ...
        (ref_ecef + [frame_index * 100, -100, 0])';

    t2tf_raw_gr_logs(frame_index).time = frame_index;
    t2tf_raw_gr_logs(frame_index).tracks = tracks;
end
t2tf_raw_gr_log_meta = struct('schema_version', 3, ...
    'station_ids', [1, 2], 'snapshot_interval_s', 1); %#ok<MSNU>
raw_file = fullfile(test_directory, 't2tf_raw_gr_log.mat');
save(raw_file, 't2tf_raw_gr_logs', 't2tf_raw_gr_log_meta');

Ground_station_tracks_analyze(raw_file);
drawnow;
main_figure = findall(groot, 'Type', 'figure', ...
    'Name', '地面雷达跟踪效果展示（多雷达站）');
assert(isscalar(main_figure), '地面站离线展示窗口未唯一创建。');
button = findall(main_figure, 'Type', 'uibutton', ...
    'Text', '展示三维航迹');
assert(isscalar(button), '必须找到唯一的三维航迹按钮。');
callback = button.ButtonPushedFcn;
callback(button, struct());
drawnow;

viewer = findall(groot, 'Type', 'figure', ...
    'Name', '地面站三维航迹（已选1个目标）');
assert(isscalar(viewer), '默认选择T1后必须创建唯一的三维航迹窗口。');
controls = findall(viewer, 'Tag', 'Ground3DHierarchyControls');
assert(isscalar(controls) && strcmp(controls.Scrollable, 'on'), ...
    '雷达站—批号两级筛选必须使用可滚动原生布局。');
parents = findall(viewer, 'Tag', 'Ground3DStationParent');
children = findall(viewer, 'Tag', 'Ground3DBatchChild');
assert(numel(parents) == 2 && numel(children) == 3, ...
    '两站三个相关批号必须生成2个一级项和3个二级项。');

parent_station_ids = arrayfun(@(item) double(item.UserData), parents);
parent_gr1 = parents(parent_station_ids == 1);
parent_gr2 = parents(parent_station_ids == 2);
assert(isscalar(parent_gr1) && parent_gr1.Value && ...
    isscalar(parent_gr2) && ~parent_gr2.Value, ...
    '进入三维窗口时必须只默认勾选第一个雷达站GR1。');
child_station_ids = arrayfun(@(item) item.UserData.station_id, children);
assert(all(arrayfun(@(item) item.Value, children(child_station_ids == 1))) && ...
    all(~arrayfun(@(item) item.Value, children(child_station_ids == 2))), ...
    'GR1全部批号子项应默认显示，GR2全部批号子项应默认隐藏。');

track_lines = findall(viewer, 'Tag', 'Ground3DStationTrack');
line_station_ids = arrayfun(@(item) item.UserData.station_id, track_lines);
assert(all(strcmp({track_lines(line_station_ids == 1).Visible}, 'on')) && ...
    all(strcmp({track_lines(line_station_ids == 2).Visible}, 'off')), ...
    '图中站级批号航迹的初始可见性必须与两级复选状态一致。');
gr1_lines = track_lines(line_station_ids == 1);
gr1_colors = vertcat(gr1_lines.Color);
assert(size(unique(round(gr1_colors, 8), 'rows'), 1) == 2, ...
    '同一雷达站的两个批号必须使用不同颜色。');

start_markers = findall(viewer, 'Tag', 'Ground3DSegmentStart');
start_labels = findall(viewer, 'Tag', 'Ground3DBatchStartLabel');
assert(numel(start_markers) == 3 && numel(start_labels) == 4, ...
    '三个批号图元应存在3组起点标记，四个连续片段应存在4个批号文字。');
label_station_ids = arrayfun(@(item) item.UserData.station_id, start_labels);
label_batch_ids = arrayfun(@(item) item.UserData.station_track_id, start_labels);
assert(sum(label_station_ids == 1 & label_batch_ids == 1) == 2 && ...
    all(contains(string({start_labels.String}), '批号')), ...
    'GR1批号1的两个连续片段必须分别标注批号。');

parent_gr2.Value = true;
parent_callback = parent_gr2.ValueChangedFcn;
parent_callback(parent_gr2, struct());
gr2_child = children(child_station_ids == 2);
gr2_line = track_lines(line_station_ids == 2);
assert(isscalar(gr2_child) && gr2_child.Value && ...
    isscalar(gr2_line) && strcmp(gr2_line.Visible, 'on'), ...
    '勾选GR2一级项必须同步显示其批号子项及全部关联图元。');
gr2_child.Value = false;
child_callback = gr2_child.ValueChangedFcn;
child_callback(gr2_child, struct());
assert(~parent_gr2.Value && strcmp(gr2_line.Visible, 'off'), ...
    '关闭GR2唯一批号子项时必须隐藏本批号并同步取消一级项。');

fprintf('TEST_GROUND_STATION_TRACKS_3D_BATCH_HIERARCHY_OK\n');
end

function cleanup_3d_hierarchy_test(original_directory, test_directory)
% CLEANUP_3D_HIERARCHY_TEST 清理三维批号层级测试创建的资源。
%
% 输入原工作目录和明确的临时测试目录；无输出。只关闭本测试涉及的两个
% 地面站分析窗口，并删除本测试创建的临时目录，不触碰项目results。
figure_names = {'地面雷达跟踪效果展示（多雷达站）', ...
    '地面站三维航迹（已选1个目标）'};
for name_index = 1:numel(figure_names)
    figures = findall(groot, 'Type', 'figure', ...
        'Name', figure_names{name_index});
    if ~isempty(figures)
        close(figures);
    end
end
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
