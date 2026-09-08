function test_ground_station_tracks_3d_full_batch_mode()
% TEST_GROUND_STATION_TRACKS_3D_FULL_BATCH_MODE 验证批号完整历史模式及红色目标区间。
%
% =========================================================================
% 测试目标
% =========================================================================
% 构造同一GR1批号按T1→T2→T2→T1→T1变化的连续5秒历史，并把T2期间的
% 位置放到远离T1片段的位置。打开T1三维窗口后验证：
%   1. 每个批号子项后存在默认未勾选的“展示完整航迹”复选框；
%   2. 默认仍只显示两个T1片段及各自起点批号，完整图元全部隐藏；
%   3. 勾选后显示含全部5个采样的批号历史，T1的3个点/连续段以红色覆盖；
%   4. 完整模式只在整条批号历史的第一个有效点保留一个批号标注；
%   5. 聚焦按钮能按完整历史扩展范围，批号可见复选仍能整体隐藏当前模式。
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
        error('test_ground_station_tracks_3d_full_batch_mode:MissingDisplayScript', ...
            'MATLAB路径中没有Ground_station_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_3d_full_batch_test( ...
    original_directory, test_directory)); %#ok<MSNU>
cd(test_directory);

ref_lla = [30, 110, 1000];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
rotation = ecef_to_enu_rotation(ref_lla);
full_enu = [0, 0, 8000; 10000, 0, 8000; 12000, 0, 8000; ...
    1000, 0, 8000; 1100, 0, 8000];
full_ecef = ref_ecef + (rotation' * full_enu')';
target_info = [struct('id', 1), struct('id', 2)];
target_traj(1) = struct('time', [1, 4, 5], ...
    'pos_ecef', full_ecef([1, 4, 5], :)');
target_traj(2) = struct('time', [2, 3], ...
    'pos_ecef', full_ecef([2, 3], :)');
ground_truth = struct('target_info', target_info, ...
    'target_traj', target_traj);
sim_config = struct('ref_lla', ref_lla, 't_total', 5, ...
    'ground_radars', struct('id', 1, 'pos_lla', ref_lla));
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(test_directory, 'sim_results_lite.mat'), 'lite_results');

track_template = struct('station_id', 1, 'id', 1, ...
    'station_track_id', 1, 'state', zeros(6, 1), ...
    'source', 'ground1', 'true_id', 1);
frame_template = struct('time', 1, 'tracks', track_template);
t2tf_raw_gr_logs = repmat(frame_template, 1, 5); %#ok<MSNU>
true_ids = [1, 2, 2, 1, 1];
for frame_index = 1:5
    track = track_template;
    track.true_id = true_ids(frame_index);
    track.state(1:3) = full_ecef(frame_index, :)';
    t2tf_raw_gr_logs(frame_index).time = frame_index;
    t2tf_raw_gr_logs(frame_index).tracks = track;
end
t2tf_raw_gr_log_meta = struct('schema_version', 3, ...
    'station_ids', 1, 'snapshot_interval_s', 1); %#ok<MSNU>
raw_file = fullfile(test_directory, 't2tf_raw_gr_log.mat');
save(raw_file, 't2tf_raw_gr_logs', 't2tf_raw_gr_log_meta');

Ground_station_tracks_analyze(raw_file);
drawnow;
main_figure = findall(groot, 'Type', 'figure', ...
    'Name', '地面雷达跟踪效果展示（多雷达站）');
open_button = findall(main_figure, 'Type', 'uibutton', ...
    'Text', '展示三维航迹');
open_callback = open_button.ButtonPushedFcn;
open_callback(open_button, struct());
drawnow;

viewer = findall(groot, 'Type', 'figure', ...
    'Name', '地面站三维航迹（已选1个目标）');
assert(isscalar(viewer), '默认选择T1后必须创建唯一三维窗口。');
child = findall(viewer, 'Tag', 'Ground3DBatchChild');
full_mode = findall(viewer, 'Tag', 'Ground3DFullTrackMode');
partial_track = findall(viewer, 'Tag', 'Ground3DStationTrack');
partial_labels = findall(viewer, 'Tag', 'Ground3DBatchStartLabel');
full_track = findall(viewer, 'Tag', 'Ground3DFullBatchTrack');
selected_highlight = findall(viewer, ...
    'Tag', 'Ground3DFullBatchSelectedTarget');
full_start = findall(viewer, 'Tag', 'Ground3DFullBatchStart');
full_label = findall(viewer, 'Tag', 'Ground3DFullBatchStartLabel');
assert(isscalar(child) && isscalar(full_mode) && ~full_mode.Value, ...
    '每个批号必须具有默认未勾选的“展示完整航迹”模式复选框。');
assert(strcmp(partial_track.Visible, 'on') && numel(partial_labels) == 2 && ...
    all(strcmp({partial_labels.Visible}, 'on')) && ...
    strcmp(full_track.Visible, 'off') && ...
    strcmp(selected_highlight.Visible, 'off') && ...
    strcmp(full_start.Visible, 'off') && strcmp(full_label.Visible, 'off'), ...
    '默认模式必须只显示所选目标片段及每段起点批号。');
initial_xlim = findall(viewer, 'Tag', 'Ground3DAxes').XLim;
assert(initial_xlim(2) < 5000, ...
    '默认T1片段聚焦不得包含远处的T2历史位置。');

full_mode.Value = true;
mode_callback = full_mode.ValueChangedFcn;
mode_callback(full_mode, struct());
assert(strcmp(partial_track.Visible, 'off') && ...
    all(strcmp({partial_labels.Visible}, 'off')) && ...
    strcmp(full_track.Visible, 'on') && ...
    strcmp(selected_highlight.Visible, 'on') && ...
    strcmp(full_start.Visible, 'on') && strcmp(full_label.Visible, 'on'), ...
    '勾选完整模式后必须隐藏局部图元并显示完整历史图元。');
assert(sum(isfinite(full_track.XData)) == 5 && ...
    sum(isfinite(selected_highlight.XData)) == 3 && ...
    any(isnan(selected_highlight.XData)) && ...
    norm(selected_highlight.Color - [0.90 0.03 0.03]) < 1e-12, ...
    '完整历史应保留5点，并把两个T1片段的3点/线段以红色覆盖。');
first_full_index = find(isfinite(full_track.XData), 1, 'first');
assert(abs(full_label.Position(1) - full_track.XData(first_full_index)) < 1e-6 && ...
    contains(string(full_label.String), '批号1'), ...
    '完整模式必须只在整条航迹首个有效点标注一次批号。');

focus_button = findall(viewer, 'Tag', 'Ground3DFocusVisibleButton');
focus_callback = focus_button.ButtonPushedFcn;
focus_callback(focus_button, struct());
drawnow;
ax = findall(viewer, 'Tag', 'Ground3DAxes');
assert(ax.XLim(2) > 12000, ...
    '完整模式下聚焦范围必须包含远处的T2批号历史位置。');

child.Value = false;
child_callback = child.ValueChangedFcn;
child_callback(child, struct());
assert(strcmp(full_track.Visible, 'off') && ...
    strcmp(selected_highlight.Visible, 'off') && ...
    strcmp(full_label.Visible, 'off'), ...
    '关闭批号子项时必须整体隐藏完整模式的底色、红色强调和起点批号。');
child.Value = true;
child_callback(child, struct());
assert(strcmp(full_track.Visible, 'on') && ...
    strcmp(partial_track.Visible, 'off'), ...
    '重新打开批号后必须恢复其保存的完整模式，而不是退回局部模式。');

fprintf('TEST_GROUND_STATION_TRACKS_3D_FULL_BATCH_MODE_OK\n');
end

function cleanup_3d_full_batch_test(original_directory, test_directory)
% CLEANUP_3D_FULL_BATCH_TEST 清理完整批号模式测试创建的图窗和临时目录。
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
