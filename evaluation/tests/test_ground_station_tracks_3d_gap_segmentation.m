function test_ground_station_tracks_3d_gap_segmentation()
% TEST_GROUND_STATION_TRACKS_3D_GAP_SEGMENTATION 验证三维航迹不跨目标空档连线。
%
% =========================================================================
% 测试目标
% =========================================================================
% 构造一个站级复合批号在第1秒跟踪T2、第2秒转而跟踪T1、第3秒重新跟踪
% T2的最小日志。三维窗口选择T2后应保留两个真实采样点，并在二者之间插入
% NaN断点，不能把同一批号跨越非T2时段强行连接成一条虚假长线。
%
% 测试同时断言图元保留目标、站号和本站批号身份，确保显示修正没有通过
% 丢弃次要批号来掩盖真实的航迹碎片或错跟踪现象。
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
        error('test_ground_station_tracks_3d_gap_segmentation:MissingDisplayScript', ...
            'MATLAB路径中没有Ground_station_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_3d_gap_test( ...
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
sim_config = struct('ref_lla', ref_lla, 't_total', 3, ...
    'ground_radars', struct('id', 1, 'pos_lla', ref_lla));
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(test_directory, 'sim_results_lite.mat'), 'lite_results');

track_template = struct('station_id', 1, 'id', 1, ...
    'station_track_id', 1, 'state', zeros(6, 1), ...
    'source', 'ground1', 'true_id', 2);
frame_template = struct('time', 1, 'tracks', track_template);
t2tf_raw_gr_logs = repmat(frame_template, 1, 3); %#ok<MSNU>
true_ids = [2, 1, 2];
east_offsets = [100, 5000, 300];
for frame_index = 1:3
    track = track_template;
    track.true_id = true_ids(frame_index);
    track.state(1:3) = ...
        (ref_ecef + [east_offsets(frame_index), 0, 0])';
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
assert(isscalar(main_figure), '地面站离线展示窗口未唯一创建。');
target_table = findall(main_figure, 'Tag', 'GroundTargetSelectionTable');
assert(isscalar(target_table), '必须找到唯一的物理目标选择表。');
target_ids = target_table.UserData;
target_row = find(target_ids == 2, 1);
assert(~isempty(target_row), '合成日志中的T2必须出现在目标选择表。');
table_data = target_table.Data;
table_data(:, 1) = {false};
table_data{target_row, 1} = true;
target_table.Data = table_data;

button = findall(main_figure, 'Type', 'uibutton', ...
    'Text', '展示三维航迹');
assert(isscalar(button), '必须找到唯一的三维航迹按钮。');
callback = button.ButtonPushedFcn;
callback(button, struct());
drawnow;

viewer = findall(groot, 'Type', 'figure', ...
    'Name', '地面站三维航迹（已选1个目标）');
assert(isscalar(viewer), '选择T2后必须创建唯一的三维航迹窗口。');
track_lines = findall(viewer, 'Tag', 'Ground3DStationTrack');
assert(isscalar(track_lines), ...
    '单站单批号的T2测试日志应只生成一个站级三维图元。');
x_data = double(track_lines.XData);
y_data = double(track_lines.YData);
z_data = double(track_lines.ZData);
assert(sum(isfinite(x_data)) == 2 && any(isnan(x_data)) && ...
    any(isnan(y_data)) && any(isnan(z_data)), ...
    '间隔中曾跟踪T1的两个T2采样之间必须插入NaN断点。');
assert(all(isfinite(x_data([1, end]))) && ...
    abs(x_data(1) - x_data(end)) > 100, ...
    '断线处理必须保留空档两侧的两个真实T2采样点。');
identity = track_lines.UserData;
assert(identity.target_id == 2 && identity.station_id == 1 && ...
    identity.station_track_id == 1, ...
    '三维图元必须保留物理目标、站号和本站批号复合身份。');

fprintf('TEST_GROUND_STATION_TRACKS_3D_GAP_SEGMENTATION_OK\n');
end

function cleanup_3d_gap_test(original_directory, test_directory)
% CLEANUP_3D_GAP_TEST 清理三维断线测试创建的图窗和临时目录。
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
