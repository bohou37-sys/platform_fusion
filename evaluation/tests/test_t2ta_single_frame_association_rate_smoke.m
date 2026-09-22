function test_t2ta_single_frame_association_rate_smoke()
% TEST_T2TA_SINGLE_FRAME_ASSOCIATION_RATE_SMOKE 验证新单帧统计界面结构与图例。
%
% 职责：
%   在临时目录生成四站微观日志和逐包日志，启动新展示函数，检查总体页、每站
%   分页、口径说明、上下图、四类判决图例和占比、两位小数卡片及非连续站号。
%   再注入重复、缺失和非法标志，验证灰色不可评价柱与缺口诊断独立呈现。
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
    'expected_platform_present', true, ...
    'association_confirmed', false, ...
    'effective_association_confirmed', false);
t2tf_micro_logs = repmat(event_template, 1, 16);
station_ids = [1 2 4 7];
cursor = 1;
for station_id = station_ids
    statuses = {'correct', 'false_alarm', 'rejected', 'rejected'};
    for status_index = 1:numel(statuses)
        t2tf_micro_logs(cursor).station_id = station_id;
        t2tf_micro_logs(cursor).station_track_id = status_index;
        t2tf_micro_logs(cursor).ground_id = status_index;
        t2tf_micro_logs(cursor).status = statuses{status_index};
        t2tf_micro_logs(cursor).expected_platform_present = status_index ~= 3;
        cursor = cursor + 1;
    end
end
t2tf_micro_log_meta = struct('schema_version', 4, ...
    'station_ids', station_ids, 'time_semantics', 'packet_arrival_time');
micro_file = fullfile(test_directory, 't2tf_micro_log.mat');
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');

packet_template = struct('time', 2, 'arrival_time', 2, ...
    'station_id', 1, 'packet_sequence', 2, 'track_count', 4);
t2tf_eval_metrics = repmat(packet_template, 1, 4);
for station_index = 1:numel(station_ids)
    t2tf_eval_metrics(station_index).station_id = station_ids(station_index);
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
    "GR4 单帧趋势", "GR7 单帧趋势", "统计口径说明"];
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
expected_legends = ["正确关联", "错误关联", "正确拒绝", "漏关联", ...
    "报文目标总数", "正确关联占比", "错误关联占比", "正确拒绝占比", "漏关联占比"];
assert(all(ismember(expected_legends, legend_labels)), ...
    '单帧窗口的计数或比例图例不完整。');
assert(~any(contains(legend_labels, '启动期')) && ...
    ~any(contains(legend_labels, '确认正确')) && ~any(legend_labels == "不可评价"), ...
    '新窗口不得混入M/N滑窗确认分类。');

labels = findall(figure_handle, 'Type', 'uilabel');
label_text = string({labels.Text});
assert(any(contains(label_text, '数据链报文中的目标累积总数')), ...
    '单帧窗口顶部必须使用完整的数据链目标累计标题。');
assert(~any(contains(label_text, '日志覆盖率')), ...
    '单帧窗口顶部不应继续显示日志覆盖率卡片。');
for category = ["正确关联", "错误关联", "正确拒绝", "漏关联"]
    assert(any(label_text == category + newline + "4（25.00%）"), ...
        '四类卡片应各显示4个目标、25.00%%，保留两位小数。');
    bars = findall(figure_handle, 'Type', 'Bar', 'DisplayName', char(category));
    assert(numel(bars) == 5 && sum(arrayfun(@(b) sum(b.YData), bars)) == 8, ...
        '总体加四站计数应正确聚合，不能只验证图例。');
end
assert_four_rate_lines(figure_handle);

% 第二轮：GR1目标5个，记录4条但含一个重复组、一个非法存在标志。
% 因此GR1仅漏关联1个、不可评价2个、缺口2个、重复1条，不能补成拒绝。
close(figure_handle);
t2tf_micro_logs(2).station_track_id = 1;
t2tf_micro_logs(3).expected_platform_present = NaN;
t2tf_eval_metrics(1).track_count = 5;
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');
save(packet_file, 't2tf_eval_metrics');
T2TA_single_frame_association_rate(micro_file, packet_file);
drawnow;
figure_handle = findall(groot, 'Type', 'figure', 'Name', ...
    '体系级单帧关联统计（多雷达站）');
gray_bars = findall(figure_handle, 'Type', 'Bar', 'DisplayName', '不可评价');
assert(numel(gray_bars) == 2 && all(arrayfun(@(b) sum(b.YData) == 2, gray_bars)), ...
    '灰柱只应出现于全站和GR1页，各显示2个不可评价目标。');
labels = findall(figure_handle, 'Type', 'uilabel');
label_text = string({labels.Text});
assert(any(contains(label_text, '不可评价2，日志缺口2，重复事件1')), ...
    '未知、缺口和重复应分别显示，不能相互抵消。');
assert(any(label_text == "正确关联" + newline + "3（17.65%）"), ...
    '异常日志下仍应使用全部17个目标为分母，不能对四类重新归一化。');
assert_four_rate_lines(figure_handle);

% 空日志可打开总体与说明页，零分母卡片保留N/A，不产生虚假的0%成功率。
close(figure_handle);
t2tf_micro_logs = struct([]);
t2tf_eval_metrics = struct([]);
save(micro_file, 't2tf_micro_logs');
save(packet_file, 't2tf_eval_metrics');
T2TA_single_frame_association_rate(micro_file, packet_file);
drawnow;
figure_handle = findall(groot, 'Type', 'figure', 'Name', ...
    '体系级单帧关联统计（多雷达站）');
labels = findall(figure_handle, 'Type', 'uilabel');
label_text = string({labels.Text});
assert(numel(findall(figure_handle, 'Type', 'uitab')) == 2 && ...
    any(label_text == "漏关联" + newline + "0（N/A）"));

fprintf('TEST_T2TA_SINGLE_FRAME_ASSOCIATION_RATE_SMOKE_OK\n');
end

function assert_four_rate_lines(figure_handle)
% ASSERT_FOUR_RATE_LINES 验证各页均保留以报文总数为分母的四条占比折线。
%
% 输入：figure_handle为本测试创建的有效图窗；输出为空，图例或页数错误则断言。
% 每类应含总体及四个实际站共5条曲线；未知目标只作计数辅助，不新增第五类占比。
names = {'正确关联占比', '错误关联占比', '正确拒绝占比', '漏关联占比'};
for index = 1:numel(names)
    lines = findall(figure_handle, 'Type', 'line', 'DisplayName', names{index});
    assert(numel(lines) == 5, '每个总体/分站页面均须保留四类占比折线。');
end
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
