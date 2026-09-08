function test_ground_station_tracks_five_target_paging()
% TEST_GROUND_STATION_TRACKS_FIVE_TARGET_PAGING 验证地面站总览每页至多5目标。
%
% =========================================================================
% 测试目标
% =========================================================================
% 在隔离目录构造6个物理目标的一站1 Hz站级确认航迹日志，打开离线展示后
% 断言宏观页恰分成“目标1～5”和“目标6～6”两页。测试同时验证第6个目标
% 不会被分页截断、相邻目标具有分隔线、右侧表格只保留选择和物理目标两列，
% 且下方全部站/单站详细页仍可创建。
%
% =========================================================================
% 副作用边界
% =========================================================================
% 全部MAT文件位于系统临时目录；onCleanup关闭测试图窗并删除临时目录。
% 不读取项目results，不调用仿真或融合算法，不修改任何在线状态。

test_file_directory = fileparts(mfilename('fullpath'));
project_root = fileparts(fileparts(test_file_directory));
if ~isfile(fullfile(project_root, 'Ground_station_tracks_analyze.m'))
    display_script_path = which('Ground_station_tracks_analyze');
    if isempty(display_script_path)
        error('test_ground_station_tracks_five_target_paging:MissingDisplayScript', ...
            'MATLAB路径中没有Ground_station_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');
original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_paging_test( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);

ref_lla = [30, 110, 1000];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
target_ids = 1:6;
target_info = repmat(struct('id', 0), 1, numel(target_ids));
target_traj = repmat(struct('time', 1, 'pos_ecef', ref_ecef'), ...
    1, numel(target_ids));
for index = 1:numel(target_ids)
    target_info(index).id = target_ids(index);
end
ground_truth = struct('target_info', target_info, ...
    'target_traj', target_traj);
sim_config = struct('ref_lla', ref_lla, 't_total', 1, ...
    'ground_radars', struct('id', 1, 'pos_lla', ref_lla));
lite_results = struct('ground_truth', ground_truth, ...
    'sim_config', sim_config);
save(fullfile(test_directory, 'sim_results_lite.mat'), 'lite_results');

track_template = struct('station_id', 1, 'id', 1, ...
    'station_track_id', 1, 'state', zeros(6, 1), ...
    'source', 'ground1', 'true_id', 1);
tracks = repmat(track_template, 1, numel(target_ids));
for index = 1:numel(target_ids)
    tracks(index).id = index;
    tracks(index).station_track_id = index;
    tracks(index).state(1:3) = (ref_ecef + [index * 100, 0, 0])';
    tracks(index).true_id = target_ids(index);
end
t2tf_raw_gr_logs = struct('time', 1, 'tracks', tracks); %#ok<NASGU>
t2tf_raw_gr_log_meta = struct('schema_version', 3, ...
    'station_ids', 1, 'snapshot_interval_s', 1); %#ok<NASGU>
raw_file = fullfile(test_directory, 't2tf_raw_gr_log.mat');
save(raw_file, 't2tf_raw_gr_logs', 't2tf_raw_gr_log_meta');

Ground_station_tracks_analyze(raw_file);
drawnow;
figure_handle = findall(groot, 'Type', 'figure', ...
    'Name', '地面雷达跟踪效果展示（多雷达站）');
assert(isscalar(figure_handle), '地面站离线展示窗口未唯一创建。');
tabs = findall(figure_handle, 'Type', 'uitab');
titles = string({tabs.Title});
macro_titles = titles(startsWith(titles, '目标 '));
assert(numel(macro_titles) == 2 && ...
    any(strcmp(macro_titles, '目标 1～5')) && ...
    any(strcmp(macro_titles, '目标 6～6')), ...
    '6个物理目标必须按每页5个拆成两张宏观总览页。');
assert(any(strcmp(titles, '全部雷达站对比')) && ...
    any(strcmp(titles, 'GR1')), ...
    '修改宏观分页后下方全部站与单站详细页必须继续存在。');
separators = findall(figure_handle, 'Tag', 'GroundMacroTargetSeparator');
assert(numel(separators) == 4, ...
    '含5个目标的第一页必须在相邻目标之间绘制4条分隔线。');
target_tables = findall(figure_handle, 'Tag', 'GroundTargetSelectionTable');
assert(isscalar(target_tables) && size(target_tables.Data, 2) == 2 && ...
    isequal(string(target_tables.ColumnName(:)), ["选"; "物理目标"]), ...
    '右侧目标表必须只保留“选”和“物理目标”两列。');
assert(isequal(target_tables.ColumnWidth, {35, 90}) && ...
    isequal(target_tables.Parent.ColumnWidth, {'1x', 145, 165}), ...
    '删除覆盖站数后必须同步缩窄目标表布局列，把空白宽度释放给左侧详细图。');

fprintf('TEST_GROUND_STATION_TRACKS_FIVE_TARGET_PAGING_OK\n');
end

function cleanup_paging_test(original_directory, test_directory)
% CLEANUP_PAGING_TEST 清理分页测试创建的图窗和临时目录。
%
% 输入原工作目录和明确的临时测试目录；无输出。只关闭同名测试图窗并删除
% 本测试创建的临时目录，不触碰项目results或其他MATLAB窗口。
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
