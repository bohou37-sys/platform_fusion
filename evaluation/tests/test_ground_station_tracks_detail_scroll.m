function test_ground_station_tracks_detail_scroll()
% TEST_GROUND_STATION_TRACKS_DETAIL_SCROLL 验证红线错联与原生连续滚动。
%
% =========================================================================
% 测试目标
% =========================================================================
% 构造同一GR站7个复合批号：第1秒均对应T1，第2秒均切换为T2。打开T1详细
% 页后验证：
%   1. “全部站”和“GR1”页均使用MATLAB原生Scrollable布局；
%   2. 7条批号一次完整绘制，内容高度大于视口且旧离散滑块已经移除；
%   3. 切换到最初隐藏的GR1页后，仍保持按共享真实视口配置的约5行比例；
%   4. 错联使用带深色描边的高饱和红色水平线，窗口内不再生成红色x标记；
%   5. 修改只作用于离线图元与布局，不改变复合批号或真值日志。
%
% =========================================================================
% 副作用边界
% =========================================================================
% 测试MAT文件写入系统临时目录；onCleanup关闭同名图窗并删除临时目录，
% 不读取或覆盖项目results，不调用仿真与在线跟踪。

test_file_directory = fileparts(mfilename('fullpath'));
project_root = fileparts(fileparts(test_file_directory));
if ~isfile(fullfile(project_root, 'Ground_station_tracks_analyze.m'))
    display_script_path = which('Ground_station_tracks_analyze');
    if isempty(display_script_path)
        error('test_ground_station_tracks_detail_scroll:MissingDisplayScript', ...
            'MATLAB路径中没有Ground_station_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_detail_scroll_test( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);

ref_lla = [30, 110, 1000];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
target_info = [struct('id', 1), struct('id', 2)];
target_traj = repmat(struct('time', [1, 2], ...
    'pos_ecef', [ref_ecef; ref_ecef + [100, 0, 0]]'), 1, 2);
ground_truth = struct('target_info', target_info, ...
    'target_traj', target_traj);
sim_config = struct('ref_lla', ref_lla, 't_total', 2, ...
    'ground_radars', struct('id', 1, 'pos_lla', ref_lla));
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(test_directory, 'sim_results_lite.mat'), 'lite_results');

track_template = struct('station_id', 1, 'id', 1, ...
    'station_track_id', 1, 'state', zeros(6, 1), ...
    'source', 'ground1', 'true_id', 1);
frame_template = struct('time', 1, ...
    'tracks', repmat(track_template, 1, 0));
t2tf_raw_gr_logs = repmat(frame_template, 1, 2); %#ok<NASGU>
for frame_index = 1:2
    tracks = repmat(track_template, 1, 7);
    for track_index = 1:7
        tracks(track_index).id = track_index;
        tracks(track_index).station_track_id = track_index;
        tracks(track_index).state(1:3) = ...
            (ref_ecef + [track_index * 100, frame_index * 10, 0])';
        tracks(track_index).true_id = frame_index;
    end
    t2tf_raw_gr_logs(frame_index).time = frame_index;
    t2tf_raw_gr_logs(frame_index).tracks = tracks;
end
t2tf_raw_gr_log_meta = struct('schema_version', 3, ...
    'station_ids', 1, 'snapshot_interval_s', 1); %#ok<NASGU>
raw_file = fullfile(test_directory, 't2tf_raw_gr_log.mat');
save(raw_file, 't2tf_raw_gr_logs', 't2tf_raw_gr_log_meta');

Ground_station_tracks_analyze(raw_file);
drawnow;
figure_handle = findall(groot, 'Type', 'figure', ...
    'Name', '地面雷达跟踪效果展示（多雷达站）');
assert(isscalar(figure_handle), '地面站详细滚动测试窗口未唯一创建。');
scroll_containers = findall(figure_handle, 'Tag', 'GroundDetailNativeScroll');
assert(numel(scroll_containers) == 2 && ...
    all(strcmp(get(scroll_containers, 'Scrollable'), 'on')), ...
    '7行详细状态必须在全部站和GR1页使用原生可滚动布局。');
old_scrollbars = findall(figure_handle, 'Tag', 'GroundDetailVerticalScroll');
assert(isempty(old_scrollbars), ...
    '原先按整数行翻页重绘的自定义纵向滑块必须被移除。');
for container_index = 1:numel(scroll_containers)
    row_height = scroll_containers(container_index).RowHeight;
    assert(iscell(row_height) && isscalar(row_height) && ...
        isnumeric(row_height{1}) && row_height{1} > ...
        scroll_containers(container_index).Position(4), ...
        '超过5行时完整内容高度必须大于原生滚动容器的可视高度。');
end

tabs = findall(figure_handle, 'Type', 'uitab');
gr1_tab = tabs(strcmp({tabs.Title}, 'GR1'));
assert(isscalar(gr1_tab), '必须找到唯一的GR1详细页。');
tab_group = gr1_tab.Parent;
tab_group.SelectedTab = gr1_tab;
drawnow;
gr1_container = findall(gr1_tab, 'Tag', 'GroundDetailNativeScroll');
gr1_row_height = gr1_container.RowHeight{1};
gr1_viewport_height = gr1_container.Position(4);
height_ratio = gr1_row_height / gr1_viewport_height;
assert(gr1_viewport_height >= 40 && height_ratio >= 1.35 && ...
    height_ratio <= 1.45, ...
    '隐藏GR页切换为可见后，7行内容必须按真实视口重算为约7/5倍高度。');

axes_handles = findall(figure_handle, 'Type', 'axes');
detail_axes = gobjects(0);
for axis_index = 1:numel(axes_handles)
    title_text = string(axes_handles(axis_index).Title.String);
    if contains(title_text, '共7行')
        detail_axes(end + 1) = axes_handles(axis_index); %#ok<AGROW>
    end
end
assert(numel(detail_axes) == 2 && ...
    all(arrayfun(@(ax) numel(ax.YTick) == 7, detail_axes)), ...
    '原生滚动内容必须一次绘制全部7条复合批号，不得只截取5条重绘。');

lines = findall(figure_handle, 'Type', 'line');
bright_red_count = 0;
dark_outline_count = 0;
x_marker_count = 0;
for line_index = 1:numel(lines)
    color = lines(line_index).Color;
    if isnumeric(color) && numel(color) == 3
        bright_red_count = bright_red_count + ...
            all(abs(color - [1.00 0.00 0.05]) < 1e-12);
        dark_outline_count = dark_outline_count + ...
            all(abs(color - [0.32 0.00 0.00]) < 1e-12);
    end
    x_marker_count = x_marker_count + strcmp(lines(line_index).Marker, 'x');
end
assert(bright_red_count >= 14 && dark_outline_count >= 14 && ...
    x_marker_count == 0, ...
    '错联必须使用有深色描边的亮红线段，不能继续显示x标记。');

fprintf('TEST_GROUND_STATION_TRACKS_DETAIL_SCROLL_OK\n');
end

function cleanup_detail_scroll_test(original_directory, test_directory)
% CLEANUP_DETAIL_SCROLL_TEST 清理详细滚动测试图窗和临时目录。
%
% 输入原工作目录与本测试创建的明确临时目录；无输出，不处理其他文件。
figures = findall(groot, 'Type', 'figure', ...
    'Name', '地面雷达跟踪效果展示（多雷达站）');
if ~isempty(figures)
    close(figures);
end
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
