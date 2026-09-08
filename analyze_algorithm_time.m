function analyze_algorithm_time(mat_file_path)
% ANALYZE_ALGORITHM_TIME 分析多雷达站逐包T2TA关联算法耗时。
%
% 职责：
%   读取t2tf_metrics_log.mat，把每份数据链报文按station_id分组，展示逐包
%   耗时序列以及各站平均值、95百分位和最大值。算法计时口径是单站报文的
%   关联求解，不含报文解包与磁盘I/O。
%
% 输入：
%   mat_file_path - 可选，耗时日志MAT路径。省略时读取项目results目录。
%
% 输出：
%   无。命令行打印总体/分站摘要，并创建多站耗时分析uifigure。
%
% 兼容规则：
%   旧日志没有station_id、arrival_time和packet_sequence时，全部事件按GR1、
%   time和原始顺序解释；不会从source或数组下标猜测其他站号。
project_root = fileparts(mfilename('fullpath'));
if nargin < 1 || isempty(mat_file_path)
    mat_file_path = fullfile(project_root, 'results', 't2tf_metrics_log.mat');
end
metrics = load_timing_metrics(mat_file_path);
if isempty(metrics)
    error('T2TA:EmptyTimingLog', '耗时日志中没有可分析的站级报文。');
end

station_ids = unique([metrics.station_id], 'sorted');
times_ms = [metrics.algo_time_ms];
fprintf('=== 体系级多数据链T2TA算法性能报告 ===\n');
fprintf('处理报文总数: %d 包\n', numel(metrics));
fprintf('总体平均/95%%/最大耗时: %.3f / %.3f / %.3f ms\n', ...
    mean(times_ms), percentile95(times_ms), max(times_ms));
for station_id = station_ids
    selected = metrics([metrics.station_id] == station_id);
    values = [selected.algo_time_ms];
    fprintf('GR%d: %d包, 平均 %.3f ms, 95%% %.3f ms, 最大 %.3f ms\n', ...
        station_id, numel(values), mean(values), ...
        percentile95(values), max(values));
end

fig = uifigure('Name', '体系级T2TA算法耗时（多雷达站）', ...
    'Position', [120 100 1320 760], 'Color', 'w');
layout = uigridlayout(fig, [2, 1], 'RowHeight', {'2x', '1x'}, ...
    'Padding', [12 12 12 12]);
ax_time = uiaxes(layout);
ax_summary = uiaxes(layout);
station_colors = lines(max(1, numel(station_ids)));

hold(ax_time, 'on');
for station_index = 1:numel(station_ids)
    station_id = station_ids(station_index);
    selected = metrics([metrics.station_id] == station_id);
    plot(ax_time, [selected.arrival_time], [selected.algo_time_ms], ...
        '.-', 'Color', station_colors(station_index, :), ...
        'LineWidth', 1.2, 'MarkerSize', 10, ...
        'DisplayName', sprintf('GR%d', station_id));
end
hold(ax_time, 'off'); grid(ax_time, 'on');
xlabel(ax_time, '数据链报文到达时间（s）', 'FontWeight', 'bold');
ylabel(ax_time, '单包关联耗时（ms）', 'FontWeight', 'bold');
title(ax_time, '各雷达站独立数据链报文T2TA处理耗时', 'FontWeight', 'bold');
legend(ax_time, 'Location', 'best');

summary_values = zeros(numel(station_ids), 3);
for station_index = 1:numel(station_ids)
    values = [metrics([metrics.station_id] == ...
        station_ids(station_index)).algo_time_ms];
    summary_values(station_index, :) = ...
        [mean(values), percentile95(values), max(values)];
end
bar(ax_summary, station_ids, summary_values, 'grouped'); grid(ax_summary, 'on');
xticks(ax_summary, station_ids);
xticklabels(ax_summary, arrayfun(@(id) sprintf('GR%d', id), station_ids, ...
    'UniformOutput', false));
ylabel(ax_summary, '耗时（ms）', 'FontWeight', 'bold');
title(ax_summary, '分雷达站耗时摘要', 'FontWeight', 'bold');
legend(ax_summary, {'平均值', '95百分位', '最大值'}, 'Location', 'best');
end

function metrics = load_timing_metrics(mat_file_path)
% LOAD_TIMING_METRICS 读取并规范化新旧耗时日志。
%
% 输入：
%   mat_file_path - t2tf_metrics_log.mat路径。
%
% 输出：
%   metrics       - 字段固定的struct数组：arrival_time、sample_time、
%                   station_id、packet_sequence、track_count和algo_time_ms。
if isstring(mat_file_path) && isscalar(mat_file_path)
    mat_file_path = char(mat_file_path);
end
if ~ischar(mat_file_path) || ~exist(mat_file_path, 'file')
    error('T2TA:MissingTimingLog', '未找到耗时日志: %s。', ...
        string(mat_file_path));
end
data = load(mat_file_path, 't2tf_eval_metrics');
if ~isfield(data, 't2tf_eval_metrics') || ...
        ~isstruct(data.t2tf_eval_metrics)
    error('T2TA:InvalidTimingLog', ...
        'MAT文件缺少struct变量t2tf_eval_metrics。');
end
raw = data.t2tf_eval_metrics;
template = struct('arrival_time', NaN, 'sample_time', NaN, ...
    'station_id', 1, 'packet_sequence', 0, 'track_count', 0, ...
    'algo_time_ms', NaN);
metrics = repmat(template, 1, 0);
for index = 1:numel(raw)
    algo_time = numeric_field(raw(index), 'algo_time_ms', NaN);
    if ~isfinite(algo_time) || algo_time < 0, continue; end
    item = template;
    item.arrival_time = numeric_field(raw(index), 'arrival_time', NaN);
    if ~isfinite(item.arrival_time)
        item.arrival_time = numeric_field(raw(index), 'time', index);
    end
    item.sample_time = numeric_field(raw(index), 'sample_time', ...
        item.arrival_time);
    item.station_id = round(numeric_field(raw(index), 'station_id', 1));
    if item.station_id < 1, item.station_id = 1; end
    item.packet_sequence = round(numeric_field( ...
        raw(index), 'packet_sequence', index));
    item.track_count = round(numeric_field(raw(index), 'track_count', 0));
    item.algo_time_ms = algo_time;
    metrics(end + 1) = item; %#ok<AGROW>
end
if ~isempty(metrics)
    [~, order] = sortrows([[metrics.arrival_time]', ...
        [metrics.station_id]', [metrics.packet_sequence]'], [1, 2, 3]);
    metrics = metrics(order);
end
end

function value = numeric_field(item, field_name, fallback)
% NUMERIC_FIELD 安全读取有限数值标量字段。
%
% 输入为单条耗时日志、字段名和回退值；输出double标量。字段缺失、非数值、
% 非标量或非有限时返回fallback，不从其他文本字段推测。
value = fallback;
if isfield(item, field_name)
    candidate = item.(field_name);
    if isnumeric(candidate) && isscalar(candidate) && isfinite(candidate)
        value = double(candidate);
    end
end
end

function value = percentile95(values)
% PERCENTILE95 在不依赖Statistics Toolbox的条件下计算线性95百分位。
%
% 输入：
%   values - 有限数值向量。
%
% 输出：
%   value  - 线性插值95百分位；空输入返回NaN。
values = sort(double(values(isfinite(values))));
if isempty(values)
    value = NaN;
    return;
end
if numel(values) == 1
    value = values(1);
    return;
end
position = 1 + 0.95 * (numel(values) - 1);
lower = floor(position);
upper = ceil(position);
weight = position - lower;
value = values(lower) * (1 - weight) + values(upper) * weight;
end
