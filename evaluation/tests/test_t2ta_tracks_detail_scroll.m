function test_t2ta_tracks_detail_scroll()
% TEST_T2TA_TRACKS_DETAIL_SCROLL 验证全站关联假设的原生连续纵向滚动。
%
% =========================================================================
% 测试目标
% =========================================================================
% 构造同一GR1内两个物理目标：T7形成7条不同的
% `(station_id,station_track_id,effective_platform_id)`关联假设，T8形成3条。
% 打开T2TA离线分析界面后验证：
%   1. “全部雷达站对比”页使用MATLAB原生Scrollable布局；
%   2. T7的7条假设一次完整绘制，内容高度约为可见5行视口的7/5；
%   3. 逐站GR1页仍保留原30 s横向时间滑块，不引入纵向滚动容器；
%   4. 切换到只有3条假设的T8后，内容恢复填满视口并取消纵向溢出；
%   5. 滚动实现只调整UI布局，不删除、截取或重新编号任何关联假设。
%
% =========================================================================
% 副作用边界
% =========================================================================
% 测试MAT文件写入系统临时目录；onCleanup关闭测试图窗并删除临时目录。
% 不读取或覆盖项目results，也不调用在线T2TA关联、盲区处理或体系融合。

test_file_directory = fileparts(mfilename('fullpath'));
project_root = fileparts(fileparts(test_file_directory));
if ~isfile(fullfile(project_root, 'T2TA_tracks_analyze.m'))
    display_script_path = which('T2TA_tracks_analyze');
    if isempty(display_script_path)
        error('test_t2ta_tracks_detail_scroll:MissingDisplayScript', ...
            'MATLAB路径中没有T2TA_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
mkdir(fullfile(test_directory, 'results'));
cleanup = onCleanup(@() cleanup_t2ta_detail_scroll_test( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);

target_info = [struct('id', 7), struct('id', 8)];
truth_times = 1:10;
target_traj(1) = struct('time', truth_times, ...
    'pos_ecef', [1000 + 10 * truth_times; zeros(1, 10); zeros(1, 10)]);
target_traj(2) = struct('time', truth_times, ...
    'pos_ecef', [2000 + 10 * truth_times; zeros(1, 10); zeros(1, 10)]);
ground_truth = struct('target_info', target_info, ...
    'target_traj', target_traj);
sim_config = struct('ref_lla', [30, 110, 1000], 't_total', 60, ...
    'ground_radars', struct('id', 1, 'pos_lla', [30, 110, 50]));
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(test_directory, 'results', 'sim_results_lite.mat'), ...
    'lite_results');

event_template = struct( ...
    'time', 1, 'arrival_time', 1, 'sample_time', 1, ...
    'packet_sequence', 1, 'station_id', 1, 'station_track_id', 1, ...
    'true_id', 7, 'ground_id', 1, 'platform_id', 101, ...
    'effective_platform_id', 101, 'platform_true_id', 7, ...
    'effective_platform_true_id', 7, ...
    'effective_association_confirmed', true, ...
    'association_confirmed', true, 'expected_platform_present', true, ...
    'decision_outcome', 'confirmed_correct', 'status', 'correct', ...
    'd2', 1, 'window_str', '[✓ ✓ ·]', 'window_hits', 2, ...
    'ground_pos_ecef', [1010, 0, 0], ...
    'platform_assoc_pos_ecef', [1011, 0, 0], ...
    'platform_assoc_vel_ecef', [10, 0, 0], 'platform_state_time', 1);
t2tf_micro_logs = repmat(event_template, 1, 10); %#ok<NASGU>
for event_index = 1:10
    event = event_template;
    event.time = event_index;
    event.arrival_time = event_index;
    event.sample_time = event_index;
    event.packet_sequence = event_index;
    event.station_track_id = event_index;
    event.ground_id = event_index;
    event.platform_id = 100 + event_index;
    event.effective_platform_id = 100 + event_index;
    if event_index <= 7
        event.true_id = 7;
        event.platform_true_id = 7;
        event.effective_platform_true_id = 7;
        event.ground_pos_ecef = [1000 + 10 * event_index, 0, 0];
    else
        event.true_id = 8;
        event.platform_true_id = 8;
        event.effective_platform_true_id = 8;
        event.ground_pos_ecef = [2000 + 10 * event_index, 0, 0];
    end
    event.platform_assoc_pos_ecef = event.ground_pos_ecef + [1, 0, 0];
    event.platform_state_time = event_index;
    t2tf_micro_logs(event_index) = event;
end
t2tf_micro_log_meta = struct('schema_version', 3, ...
    'station_ids', 1, 'station_datalink_interval_s', 1, ...
    'window_m', 2, 'window_n', 3); %#ok<NASGU>
log_file = fullfile(test_directory, 'results', 't2tf_micro_log.mat');
save(log_file, 't2tf_micro_logs', 't2tf_micro_log_meta');

T2TA_tracks_analyze(log_file);
drawnow;
figure_handle = findall(groot, 'Type', 'figure', ...
    'Name', '体系级航迹关联结果分析');
assert(isscalar(figure_handle), 'T2TA详细滚动测试窗口未唯一创建。');

scroll_containers = findall(figure_handle, ...
    'Tag', 'T2TAAllStationDetailNativeScroll');
assert(isscalar(scroll_containers) && ...
    strcmp(scroll_containers.Scrollable, 'on'), ...
    '全部雷达站对比页必须使用唯一的MATLAB原生纵向滚动容器。');
old_scrollbars = findall(figure_handle, 'Tag', 'T2TADetailVerticalScroll');
assert(isempty(old_scrollbars), ...
    '全站详情不得使用按整数行翻页重绘的旧式自定义滑块。');

row_height = scroll_containers.RowHeight;
tab_group = scroll_containers.Parent.Parent;
viewport_height = tab_group.InnerPosition(4);
assert(iscell(row_height) && isscalar(row_height) && ...
    isnumeric(row_height{1}) && viewport_height >= 40, ...
    '7行假设必须生成数值内容高度，并取得有效的页签视口高度。');
height_ratio = row_height{1} / viewport_height;
assert(height_ratio >= 1.35 && height_ratio <= 1.45, ...
    '7行内容必须按可见5行口径配置为约7/5倍视口高度。');

detail_axis = findall(figure_handle, 'Tag', 'T2TAAllStationDetailAxis');
assert(isscalar(detail_axis) && numel(detail_axis.YTick) == 7 && ...
    numel(detail_axis.YTickLabel) == 7, ...
    '原生滚动内容必须一次绘制全部7条关联假设，不能只截取当前5条。');
station_sliders = findall(figure_handle, 'Tag', 'T2TADetailTimeSlider');
assert(isscalar(station_sliders), ...
    'GR1页原有的独立横向时间滑块必须保留且数量不变。');

macro_axes = findall(figure_handle, 'Type', 'axes');
macro_axis = gobjects(0);
for axis_index = 1:numel(macro_axes)
    if contains(string(macro_axes(axis_index).Title.String), ...
            '多雷达站—平台航迹关联状态总览')
        macro_axis = macro_axes(axis_index);
        break;
    end
end
assert(isscalar(macro_axis), '未找到可用于切换目标的宏观关联状态坐标轴。');
macro_callback = macro_axis.ButtonDownFcn;
macro_callback(macro_axis, struct('IntersectionPoint', [1, 2, 0]));
drawnow;

row_height = scroll_containers.RowHeight;
assert(iscell(row_height) && isscalar(row_height) && ...
    (ischar(row_height{1}) || isstring(row_height{1})) && ...
    strcmp(string(row_height{1}), "1x") && numel(detail_axis.YTick) == 3, ...
    '切到3条假设的T8后必须恢复填满视口，并完整绘制全部3行。');

fprintf('TEST_T2TA_TRACKS_DETAIL_SCROLL_OK\n');
end

function cleanup_t2ta_detail_scroll_test(original_directory, test_directory)
% CLEANUP_T2TA_DETAIL_SCROLL_TEST 清理T2TA滚动测试图窗和临时目录。
%
% 输入原工作目录与本测试明确创建的临时目录；无输出。只关闭T2TA离线分析
% 同名窗口并删除测试目录，不触碰项目results或其他正在运行的仿真窗口。
figures = findall(groot, 'Type', 'figure', ...
    'Name', '体系级航迹关联结果分析');
if ~isempty(figures)
    close(figures);
end
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
