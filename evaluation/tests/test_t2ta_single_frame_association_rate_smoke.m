function test_t2ta_single_frame_association_rate_smoke()
% TEST_T2TA_SINGLE_FRAME_ASSOCIATION_RATE_SMOKE 验证新单帧统计界面结构与图例。
%
% 职责：
%   在临时目录生成四站微观日志和逐包日志，启动新展示函数，检查总体页、每站
%   分页、口径说明、上下图、四项计数图例和三项比例图例。测试同时确保界面不
%   出现“启动期”或滑窗确认分类。
%
% 输入/输出：
%   无。使用onCleanup关闭图窗并删除临时目录；通过时打印稳定成功标记。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(project_root), '-begin');
original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_smoke( ...
    original_directory, test_directory));

event_template = struct('time', 2, 'arrival_time', 2, ...
    'sample_time', 1, 'station_id', 1, 'packet_sequence', 2, ...
    'station_track_id', 1, 'ground_id', 1, ...
    'association_stage', 'platform', 'status', 'correct', ...
    'decision_outcome', 'establishing_correct', ...
    'association_confirmed', false, ...
    'effective_association_confirmed', false);
t2tf_micro_logs = repmat(event_template, 1, 12);
cursor = 1;
for station_id = 1:4
    statuses = {'correct', 'false_alarm', 'rejected'};
    for status_index = 1:numel(statuses)
        t2tf_micro_logs(cursor).station_id = station_id;
        t2tf_micro_logs(cursor).station_track_id = status_index;
        t2tf_micro_logs(cursor).ground_id = status_index;
        t2tf_micro_logs(cursor).status = statuses{status_index};
        cursor = cursor + 1;
    end
end
t2tf_micro_log_meta = struct('schema_version', 4, ...
    'station_ids', 1:4, 'time_semantics', 'packet_arrival_time');
micro_file = fullfile(test_directory, 't2tf_micro_log.mat');
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');

packet_template = struct('time', 2, 'arrival_time', 2, ...
    'station_id', 1, 'packet_sequence', 2, 'track_count', 3);
t2tf_eval_metrics = repmat(packet_template, 1, 4);
for station_id = 1:4
    t2tf_eval_metrics(station_id).station_id = station_id;
end
packet_file = fullfile(test_directory, 't2tf_metrics_log.mat');
save(packet_file, 't2tf_eval_metrics');

T2TA_single_frame_association_rate(micro_file, packet_file);
drawnow;
figure_handle = findall(groot, 'Type', 'figure', 'Name', ...
    '体系级单帧关联统计（多雷达站）');
assert(isscalar(figure_handle) && isvalid(figure_handle), ...
    '新单帧统计窗口未成功创建。');

tabs = findall(figure_handle, 'Type', 'uitab');
tab_titles = string({tabs.Title});
expected_titles = ["全站单帧趋势", "GR1 单帧趋势", "GR2 单帧趋势", ...
    "GR3 单帧趋势", "GR4 单帧趋势", "统计口径说明"];
assert(numel(tabs) == numel(expected_titles) && ...
    all(ismember(expected_titles, tab_titles)), ...
    '单帧窗口必须包含总体、四站和统计口径分页。');

axes_handles = findall(figure_handle, 'Type', 'axes');
assert(numel(axes_handles) == 10, ...
    '总体及四个分站页面各应包含柱形图和折线图两个坐标轴。');
legend_handles = findall(figure_handle, 'Type', 'Legend');
legend_labels = strings(0, 1);
for legend_index = 1:numel(legend_handles)
    current = string(legend_handles(legend_index).String);
    legend_labels = [legend_labels; current(:)]; %#ok<AGROW>
end
expected_legends = ["单帧关联正确", "单帧关联错误", "门限拒绝", ...
    "报文目标总数", "单帧正确率", "单帧错联率", "单帧拒绝率"];
assert(all(ismember(expected_legends, legend_labels)), ...
    '单帧窗口的计数或比例图例不完整。');
assert(~any(contains(legend_labels, '启动期')) && ...
    ~any(contains(legend_labels, '确认正确')), ...
    '新窗口不得混入M/N滑窗确认分类。');

labels = findall(figure_handle, 'Type', 'uilabel');
label_text = string({labels.Text});
assert(any(contains(label_text, '数据链报文中的目标累积总数')), ...
    '单帧窗口顶部必须使用完整的数据链目标累计标题。');
assert(~any(contains(label_text, '日志覆盖率')), ...
    '单帧窗口顶部不应继续显示日志覆盖率卡片。');

fprintf('TEST_T2TA_SINGLE_FRAME_ASSOCIATION_RATE_SMOKE_OK\n');
end

function cleanup_smoke(original_directory, test_directory)
% CLEANUP_SMOKE 关闭单帧测试图窗并删除临时日志目录。
%
% 输入：
%   original_directory - 测试开始前MATLAB当前目录；
%   test_directory     - 本测试创建的临时目录。
%
% 输出：
%   无。清理失败不掩盖主断言错误；仅删除本测试通过tempname创建的精确目录。
figures = findall(groot, 'Type', 'figure', 'Name', ...
    '体系级单帧关联统计（多雷达站）');
if ~isempty(figures), close(figures); end
if exist(original_directory, 'dir'), cd(original_directory); end
if exist(test_directory, 'dir'), rmdir(test_directory, 's'); end
end
