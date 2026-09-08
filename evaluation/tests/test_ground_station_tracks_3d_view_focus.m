function test_ground_station_tracks_3d_view_focus()
% TEST_GROUND_STATION_TRACKS_3D_VIEW_FOCUS 验证航迹聚焦、全局取景和相机复位。
%
% =========================================================================
% 测试目标
% =========================================================================
% 构造一条位于约8000 m高度的T1站级航迹，并把GR2配置在距离航迹约百公里
% 的位置。打开三维窗口后验证：
%   1. 初始视图只按可见航迹与真值聚焦，远端GR2不扩张坐标范围；
%   2. 东、北和高度方向具有规定的最小边界余量，相机目标位于范围中心；
%   3. 严格axis equal已被固定绘图区比例替代；
%   4. “显示全局”可把全部雷达站位置纳入范围；
%   5. 滚轮式相机放大后，“聚焦可见航迹”可恢复自动视角并重新居中。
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
        error('test_ground_station_tracks_3d_view_focus:MissingDisplayScript', ...
            'MATLAB路径中没有Ground_station_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_3d_view_focus_test( ...
    original_directory, test_directory)); %#ok<MSNU>
cd(test_directory);

ref_lla = [30, 110, 1000];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
rotation = ecef_to_enu_rotation(ref_lla);
target_enu = [100, 0, 7800; 300, 100, 8000; 500, 200, 8200];
target_ecef = ref_ecef + (rotation' * target_enu')';
target_info = struct('id', 1);
target_traj = struct('time', [1, 2, 3], 'pos_ecef', target_ecef');
ground_truth = struct('target_info', target_info, ...
    'target_traj', target_traj);
ground_radars = [struct('id', 1, 'pos_lla', ref_lla), ...
    struct('id', 2, 'pos_lla', ref_lla + [1, 1, 0])];
sim_config = struct('ref_lla', ref_lla, 't_total', 3, ...
    'ground_radars', ground_radars);
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(test_directory, 'sim_results_lite.mat'), 'lite_results');

track_template = struct('station_id', 1, 'id', 1, ...
    'station_track_id', 1, 'state', zeros(6, 1), ...
    'source', 'ground1', 'true_id', 1);
frame_template = struct('time', 1, 'tracks', track_template);
t2tf_raw_gr_logs = repmat(frame_template, 1, 3); %#ok<MSNU>
for frame_index = 1:3
    track = track_template;
    track.state(1:3) = target_ecef(frame_index, :)';
    t2tf_raw_gr_logs(frame_index).time = frame_index;
    t2tf_raw_gr_logs(frame_index).tracks = track;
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
open_button = findall(main_figure, 'Type', 'uibutton', ...
    'Text', '展示三维航迹');
open_callback = open_button.ButtonPushedFcn;
open_callback(open_button, struct());
drawnow;

viewer = findall(groot, 'Type', 'figure', ...
    'Name', '地面站三维航迹（已选1个目标）');
assert(isscalar(viewer), '必须创建唯一的三维航迹窗口。');
ax = findall(viewer, 'Tag', 'Ground3DAxes');
focus_button = findall(viewer, 'Tag', 'Ground3DFocusVisibleButton');
global_button = findall(viewer, 'Tag', 'Ground3DFullViewButton');
assert(isscalar(ax) && isscalar(focus_button) && isscalar(global_button), ...
    '三维窗口必须具有唯一坐标轴、聚焦按钮和全局按钮。');

track_line = findall(viewer, 'Tag', 'Ground3DStationTrack');
truth_line = findall(viewer, 'Tag', 'Ground3DTruthTrack');
radar_positions = findall(viewer, 'Tag', 'Ground3DRadarPosition');
assert(isscalar(track_line) && isscalar(truth_line) && ...
    numel(radar_positions) == 2, '合成场景图元数量与预期不符。');
[focus_east, focus_north, focus_up] = finite_line_coordinates( ...
    [track_line; truth_line]);
assert(ax.XLim(1) <= min(focus_east) - 999 && ...
    ax.XLim(2) >= max(focus_east) + 999 && ...
    ax.YLim(1) <= min(focus_north) - 999 && ...
    ax.YLim(2) >= max(focus_north) + 999 && ...
    ax.ZLim(1) <= min(focus_up) - 499 && ...
    ax.ZLim(2) >= max(focus_up) + 499, ...
    '初始航迹聚焦必须在水平和高度方向保留规定的最小余量。');
expected_center = [mean(ax.XLim), mean(ax.YLim), mean(ax.ZLim)];
expected_aspect = [1.65, 1, 0.78] / 0.78;
assert(norm(ax.CameraTarget - expected_center) < 1e-6 && ...
    norm(ax.PlotBoxAspectRatio - expected_aspect) < 1e-9, ...
    '相机必须对准航迹范围中心，并使用适度增加高度可读性的绘图区比例。');

radar_east = zeros(1, numel(radar_positions));
radar_north = zeros(1, numel(radar_positions));
radar_up = zeros(1, numel(radar_positions));
for radar_index = 1:numel(radar_positions)
    radar_east(radar_index) = radar_positions(radar_index).XData;
    radar_north(radar_index) = radar_positions(radar_index).YData;
    radar_up(radar_index) = radar_positions(radar_index).ZData;
end
inside_focus = radar_east >= ax.XLim(1) & radar_east <= ax.XLim(2) & ...
    radar_north >= ax.YLim(1) & radar_north <= ax.YLim(2) & ...
    radar_up >= ax.ZLim(1) & radar_up <= ax.ZLim(2);
assert(any(~inside_focus), ...
    '远端雷达站不得参与初始航迹聚焦范围计算。');

global_callback = global_button.ButtonPushedFcn;
global_callback(global_button, struct());
drawnow;
inside_global = radar_east >= ax.XLim(1) & radar_east <= ax.XLim(2) & ...
    radar_north >= ax.YLim(1) & radar_north <= ax.YLim(2) & ...
    radar_up >= ax.ZLim(1) & radar_up <= ax.ZLim(2);
assert(all(inside_global), ...
    '点击“显示全局”后坐标范围必须包含全部雷达站位置。');

ax.CameraViewAngle = ax.CameraViewAngle / 3;
assert(strcmp(ax.CameraViewAngleMode, 'manual'), ...
    '测试必须先构造等价于滚轮放大的手动相机视角。');
focus_callback = focus_button.ButtonPushedFcn;
focus_callback(focus_button, struct());
drawnow;
expected_center = [mean(ax.XLim), mean(ax.YLim), mean(ax.ZLim)];
assert(strcmp(ax.CameraViewAngleMode, 'auto') && ...
    norm(ax.CameraTarget - expected_center) < 1e-6 && ...
    ax.XLim(1) <= min(focus_east) && ax.XLim(2) >= max(focus_east), ...
    '“聚焦可见航迹”必须解除旧缩放、重新居中并完整包含航迹。');

fprintf('TEST_GROUND_STATION_TRACKS_3D_VIEW_FOCUS_OK\n');
end

function [east, north, up] = finite_line_coordinates(handles)
% FINITE_LINE_COORDINATES 汇总测试图元中的有限三维坐标。
%
% 输入带XData/YData/ZData的线图元；输出去除NaN和Inf后的三列坐标向量。
east = zeros(0, 1);
north = zeros(0, 1);
up = zeros(0, 1);
for index = 1:numel(handles)
    x = double(handles(index).XData(:));
    y = double(handles(index).YData(:));
    z = double(handles(index).ZData(:));
    valid = isfinite(x) & isfinite(y) & isfinite(z);
    east = [east; x(valid)]; %#ok<AGROW>
    north = [north; y(valid)]; %#ok<AGROW>
    up = [up; z(valid)]; %#ok<AGROW>
end
end

function cleanup_3d_view_focus_test(original_directory, test_directory)
% CLEANUP_3D_VIEW_FOCUS_TEST 清理三维取景测试创建的图窗和临时目录。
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
