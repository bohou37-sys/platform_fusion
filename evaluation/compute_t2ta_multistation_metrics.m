function metrics = compute_t2ta_multistation_metrics(logs, meta, options)
% COMPUTE_T2TA_MULTISTATION_METRICS 计算多雷达站T2TA离线统计与错误事件段。
%
% 职责：
%   将schema v3多站微观日志或旧单站日志规范化为统一事件表，并同时生成总体、
%   分站、分目标、总体时间趋势、分站时间趋势和系统目标时刻六个层次的统计
%   结果。本函数只使用
%   在线关联完成后写入的真值探针，不修改日志，不参与任何在线融合判决。
%
% 输入：
%   logs    - T2TA微观事件struct数组。正式身份为(station_id,
%             station_track_id)，旧日志允许仅含ground_id；
%   meta    - 日志元数据标量struct，可为空。用于读取M/N、站号和链路周期；
%   options - 可选标量struct：
%       .time_bin_s          兼容保留字段。正式版本固定按1 s聚合；调用方即使
%                            传入其他数值，也不会改变统计窗口宽度；
%       .episode_gap_s       连续错联事件最大间隔，单位s，默认由链路周期推导；
%       .time_basis          'arrival'或'sample'，默认'arrival'。
%
% 输出：
%   metrics - 标量struct，主要字段：
%       .events              规范化事件数组；
%       .overall             全事件总体计数和比率；
%       .station_summaries   各站计数和比率；
%       .target_summaries    各真实目标计数和比率；
%       .packet_summaries    按(station_id,packet_sequence)汇总；
%       .time_bins           全部雷达站按固定1 s窗口汇总；
%       .station_time_bins   每个雷达站分别按固定1 s窗口汇总；
%       .system_target_time  跨站目标—采样时刻系统级清洁/污染/未融合统计；
%       .error_episodes      连续确认错联事件段；
%       .warnings            旧schema降级或信息不足提示。
%
% 核心口径：
%   - 确认精度 = confirmed_correct/(confirmed_correct+confirmed_wrong)；
%   - 端到端正确融合率 = confirmed_correct/positive_opportunities；
%   - 正机会错联率 = positive_confirmed_wrong/positive_opportunities；
%   - 正确拒绝率 = correct_rejection/negative_opportunities；
%   - 未收到报文不会产生事件，不能被推断为拒绝；
%   - 同一站不同批号和不同站同号航迹始终按复合身份隔离。
if nargin < 2 || isempty(meta)
    meta = struct();
end
if nargin < 3 || isempty(options)
    options = struct();
end
validate_inputs(logs, meta, options);

resolved = resolve_options(meta, options);
[events, warnings] = normalize_events(logs, resolved);

metrics = struct();
metrics.schema_version = 2;
metrics.options = resolved;
metrics.events = events;
metrics.warnings = warnings;
metrics.overall = summarize_events(events, 0);
metrics.station_summaries = summarize_by_station(events);
metrics.target_summaries = summarize_by_target(events);
metrics.packet_summaries = summarize_by_packet(events);
metrics.time_bins = summarize_by_time_bin(events, resolved);
metrics.station_time_bins = summarize_time_bins_by_station(events, resolved);
metrics.system_target_time = summarize_system_target_time(events);
metrics.error_episodes = build_error_episodes(events, resolved.episode_gap_s);
end

function validate_inputs(logs, meta, options)
% VALIDATE_INPUTS 对多站统计输入执行结构级校验并提供稳定错误标识。
%
% 输入：
%   logs/options/meta - compute_t2ta_multistation_metrics的同名输入。
%
% 输出：
%   无。非法输入直接抛出带T2TA命名空间的错误；空struct日志允许进入并产生
%   零统计结果，普通数值空数组不允许，以免掩盖MAT变量类型损坏。
if ~isstruct(logs)
    error('T2TA:InvalidMetricLog', '微观日志必须是struct数组。');
end
if ~isstruct(meta) || (~isempty(meta) && ~isscalar(meta))
    error('T2TA:InvalidMetricMeta', '日志元数据必须为空或标量struct。');
end
if ~isstruct(options) || ~isscalar(options)
    error('T2TA:InvalidMetricOptions', '统计选项必须是标量struct。');
end
if isempty(logs)
    return;
end
required = {'time', 'true_id', 'ground_id', 'platform_id', 'status'};
missing = required(~isfield(logs, required));
if ~isempty(missing)
    error('T2TA:InvalidMetricLog', '微观日志缺少字段: %s。', ...
        strjoin(missing, ', '));
end
end

function resolved = resolve_options(meta, options)
% RESOLVE_OPTIONS 合并用户选项、schema元数据和安全默认值。
%
% 输入：
%   meta/options - 日志元数据与用户选项。
%
% 输出：
%   resolved     - 含time_bin_s、episode_gap_s、time_basis和window_m/n的
%                  完整选项。其中time_bin_s始终为1.0 s；非法或缺失的其余
%                  可选值降级为默认值，不修改输入。
%
% 设计约束：
%   离线统计界面已经将1 s定义为正式、唯一的聚合口径。这里仍接受历史调用方
%   传入options.time_bin_s，是为了避免旧脚本因“多余字段”报错，但不再读取
%   它的数值。这样可防止不同分析人员生成口径不一致、却被误作同一指标的图。
resolved = struct('time_bin_s', 1.0, 'episode_gap_s', NaN, ...
    'time_basis', 'arrival', 'window_m', 2, 'window_n', 3);
resolved.episode_gap_s = positive_option(options, 'episode_gap_s', NaN);
if isfield(options, 'time_basis')
    basis = options.time_basis;
    if isstring(basis) && isscalar(basis), basis = char(basis); end
    if ischar(basis) && any(strcmp(basis, {'arrival', 'sample'}))
        resolved.time_basis = basis;
    end
end
resolved.window_m = positive_integer_option(meta, 'window_m', 2);
resolved.window_n = positive_integer_option(meta, 'window_n', 3);

if ~isfinite(resolved.episode_gap_s)
    interval = 1.0;
    if isfield(meta, 'station_datalink_interval_s') && ...
            isnumeric(meta.station_datalink_interval_s)
        valid = meta.station_datalink_interval_s( ...
            isfinite(meta.station_datalink_interval_s) & ...
            meta.station_datalink_interval_s > 0);
        if ~isempty(valid), interval = max(valid); end
    elseif isfield(meta, 'datalink_interval_s') && ...
            isnumeric(meta.datalink_interval_s) && ...
            isscalar(meta.datalink_interval_s) && ...
            isfinite(meta.datalink_interval_s) && meta.datalink_interval_s > 0
        interval = meta.datalink_interval_s;
    end
    resolved.episode_gap_s = interval * 1.5 + 1e-9;
end
end

function value = positive_option(source, field_name, fallback)
% POSITIVE_OPTION 读取正有限标量选项，非法时返回指定回退值。
%
% 输入为选项struct、字段名和回退值；输出double正标量或fallback。函数不抛
% 可选配置错误，保证旧元数据可使用安全默认值。
value = fallback;
if isfield(source, field_name)
    candidate = source.(field_name);
    if isnumeric(candidate) && isscalar(candidate) && ...
            isfinite(candidate) && candidate > 0
        value = double(candidate);
    end
end
end

function value = positive_integer_option(source, field_name, fallback)
% POSITIVE_INTEGER_OPTION 读取正整数选项，非法时返回指定回退值。
%
% 输入为配置struct、字段名和回退值；输出四舍五入后的正整数或fallback，
% 主要用于M/N窗口参数。
value = fallback;
if isfield(source, field_name)
    candidate = source.(field_name);
    if isnumeric(candidate) && isscalar(candidate) && ...
            isfinite(candidate) && candidate >= 1
        value = round(double(candidate));
    end
end
end

function [events, warnings] = normalize_events(logs, options)
% NORMALIZE_EVENTS 将新旧日志转换为字段固定、按时序排序的多站事件数组。
%
% 输入：
%   logs/options - 原始日志与已解析选项。元数据已在resolve_options阶段用于
%                  形成完整的M/N和时间参数，不在本函数内重复读取。
%
% 输出：
%   events   - 规范化事件数组；
%   warnings - 字符元胞数组，记录旧单站回退、旧窗口字符串解析等降级行为。
template = normalized_event_template();
events = repmat(template, 1, numel(logs));
warnings = {};
has_station = isfield(logs, 'station_id');
has_track = isfield(logs, 'station_track_id');
has_outcome = isfield(logs, 'decision_outcome');
if ~has_station
    warnings{end + 1} = '旧日志缺少station_id，全部事件按兼容站GR1解释。';
end
if ~has_track
    warnings{end + 1} = '旧日志缺少station_track_id，使用ground_id兼容字段。';
end
if ~has_outcome
    warnings{end + 1} = '旧日志缺少decision_outcome，已按窗口与状态降级重构。';
end

% 旧日志在rejected帧可能只保留窗口字符串，需要按复合成员记住最近一次明确
% 分配的平台真值。新schema不依赖该回溯路径。
last_platform_true = containers.Map('KeyType', 'char', 'ValueType', 'double');
order_basis = arrayfun(@event_arrival_time, logs);
station_basis = arrayfun(@event_station_id, logs);
sequence_basis = arrayfun(@event_packet_sequence, logs);
[~, original_order] = sortrows([order_basis(:), station_basis(:), ...
    sequence_basis(:)], [1, 2, 3]);

for order_index = 1:numel(original_order)
    input_index = original_order(order_index);
    event = logs(input_index);
    item = template;
    item.arrival_time = event_arrival_time(event);
    item.sample_time = event_sample_time(event);
    item.station_id = event_station_id(event);
    item.station_track_id = event_station_track_id(event);
    item.ground_id = event_ground_id(event);
    item.packet_sequence = event_packet_sequence(event);
    item.true_id = event_true_id(event);
    item.platform_id = event_platform_id(event);
    item.platform_true_id = event_platform_true_id(event);
    item.effective_platform_id = event_effective_platform_id(event);
    item.effective_platform_true_id = ...
        event_effective_platform_true_id(event);
    item.status = event_status(event);
    item.association_stage = event_association_stage(event);
    item.assignment_method = event_assignment_method(event);
    item.confirmed = event_confirmed(event, options.window_m);
    item.expected_platform_present = ...
        event_expected_platform_present(event, item.status);

    identity_key = sprintf('S%d_T%d', item.station_id, ...
        item.station_track_id);
    if item.platform_id > 0 && item.platform_true_id > 0
        last_platform_true(identity_key) = item.platform_true_id;
    end
    if item.effective_platform_true_id <= 0 && item.confirmed && ...
            isKey(last_platform_true, identity_key)
        item.effective_platform_true_id = last_platform_true(identity_key);
    end
    if item.effective_platform_id <= 0 && item.confirmed && item.platform_id > 0
        item.effective_platform_id = item.platform_id;
    end

    item.outcome = event_outcome(event, item);
    if strcmp(options.time_basis, 'sample')
        item.analysis_time = item.sample_time;
    else
        item.analysis_time = item.arrival_time;
    end
    events(order_index) = item;
end
end

function item = normalized_event_template()
% NORMALIZED_EVENT_TEMPLATE 返回多站统计内部事件的字段与默认值。
%
% 输入为空；输出标量struct。所有正式/旧事件先转换成该结构再参与统计，保证
% 空数组、纵向筛选和事件段追加时字段顺序一致。
item = struct('arrival_time', NaN, 'sample_time', NaN, ...
    'analysis_time', NaN, 'station_id', 1, 'station_track_id', -1, ...
    'ground_id', -1, 'packet_sequence', 0, 'true_id', -1, ...
    'platform_id', -1, 'platform_true_id', -1, ...
    'effective_platform_id', -1, 'effective_platform_true_id', -1, ...
    'status', '', 'association_stage', 'platform', ...
    'assignment_method', '', 'confirmed', false, ...
    'expected_platform_present', true, 'outcome', 'unevaluable');
end

function outcome = event_outcome(event, item)
% EVENT_OUTCOME 优先读取schema v3类别，否则按旧字段重构同一语义。
%
% 输入原始事件和已规范化基础字段item；输出一个互斥类别。正式合法类别直接
% 使用，旧日志才根据最终确认、状态、真值及正/负机会推导。
outcome = '';
if isfield(event, 'decision_outcome')
    outcome = text_scalar(event.decision_outcome, '');
end
valid = {'confirmed_correct', 'confirmed_wrong', 'confirmed_unknown', ...
    'establishing_correct', 'establishing_wrong', 'rejected_expected', ...
    'correct_rejection', 'unevaluable'};
if any(strcmp(outcome, valid))
    return;
end
if item.confirmed
    if item.effective_platform_true_id == item.true_id && item.true_id > 0
        outcome = 'confirmed_correct';
    elseif item.effective_platform_true_id > 0
        outcome = 'confirmed_wrong';
    else
        outcome = 'confirmed_unknown';
    end
elseif strcmp(item.status, 'correct')
    outcome = 'establishing_correct';
elseif strcmp(item.status, 'false_alarm')
    outcome = 'establishing_wrong';
elseif strcmp(item.status, 'rejected') && item.expected_platform_present
    outcome = 'rejected_expected';
elseif strcmp(item.status, 'rejected')
    outcome = 'correct_rejection';
else
    outcome = 'unevaluable';
end
end

function summary = summarize_events(events, identity_value)
% SUMMARIZE_EVENTS 对任意事件子集计算互斥类别计数和明确分母的比率。
%
% 输入：
%   events         - 规范化事件子集；
%   identity_value - 调用方写入station_id或true_id的标识值，0表示总体。
%
% 输出：
%   summary        - 计数、正/负机会数及主要比率的标量struct。字段
%                    positive_confirmed_wrong专指“本来存在正确平台匹配机会，
%                    但最终确认到错误平台”的事件，避免与全部确认错联混淆。
summary = summary_template();
summary.identity = identity_value;
if isempty(events), return; end
outcomes = {events.outcome};
summary.total_events = numel(events);
summary.confirmed_correct = sum(strcmp(outcomes, 'confirmed_correct'));
summary.confirmed_wrong = sum(strcmp(outcomes, 'confirmed_wrong'));
summary.confirmed_unknown = sum(strcmp(outcomes, 'confirmed_unknown'));
summary.establishing_correct = sum(strcmp(outcomes, 'establishing_correct'));
summary.establishing_wrong = sum(strcmp(outcomes, 'establishing_wrong'));
summary.rejected_expected = sum(strcmp(outcomes, 'rejected_expected'));
summary.correct_rejection = sum(strcmp(outcomes, 'correct_rejection'));
summary.unevaluable = sum(strcmp(outcomes, 'unevaluable'));
expected = [events.expected_platform_present];
summary.positive_opportunities = sum(expected);
summary.negative_opportunities = sum(~expected);
summary.evaluable_events = summary.total_events - ...
    summary.confirmed_unknown - summary.unevaluable;
summary.positive_confirmed_wrong = sum( ...
    expected & strcmp(outcomes, 'confirmed_wrong'));
summary.negative_confirmed_wrong = sum( ...
    ~expected & strcmp(outcomes, 'confirmed_wrong'));
summary.confirmed_precision_pct = safe_percent( ...
    summary.confirmed_correct, ...
    summary.confirmed_correct + summary.confirmed_wrong);
summary.end_to_end_correct_pct = safe_percent( ...
    sum(strcmp(outcomes(expected), 'confirmed_correct')), ...
    summary.positive_opportunities);
summary.positive_confirmed_wrong_pct = safe_percent( ...
    summary.positive_confirmed_wrong, ...
    summary.positive_opportunities);
% confirmed_wrong_pct是schema v1兼容别名。它的历史分母一直是“正关联
% 机会数”，因此语义等同正机会错联率，不是1-确认关联精度。
summary.confirmed_wrong_pct = summary.positive_confirmed_wrong_pct;
summary.rejected_expected_pct = safe_percent( ...
    summary.rejected_expected, summary.positive_opportunities);
summary.correct_rejection_pct = safe_percent( ...
    summary.correct_rejection, summary.negative_opportunities);
end

function summary = summary_template()
% SUMMARY_TEMPLATE 返回统一统计摘要的字段、顺序和零值默认。
%
% 输入为空；输出标量struct。比率默认NaN表示尚无合法分母，不能预设为0%。
summary = struct('identity', 0, 'total_events', 0, ...
    'evaluable_events', 0, ...
    'positive_opportunities', 0, 'negative_opportunities', 0, ...
    'confirmed_correct', 0, 'confirmed_wrong', 0, ...
    'positive_confirmed_wrong', 0, 'negative_confirmed_wrong', 0, ...
    'confirmed_unknown', 0, 'establishing_correct', 0, ...
    'establishing_wrong', 0, 'rejected_expected', 0, ...
    'correct_rejection', 0, 'unevaluable', 0, ...
    'confirmed_precision_pct', NaN, 'end_to_end_correct_pct', NaN, ...
    'positive_confirmed_wrong_pct', NaN, 'confirmed_wrong_pct', NaN, ...
    'rejected_expected_pct', NaN, ...
    'correct_rejection_pct', NaN);
end

function summaries = summarize_by_station(events)
% SUMMARIZE_BY_STATION 按真实雷达站编号生成确定性升序统计。
%
% 输入规范化事件；输出summary_template数组，identity为station_id。不同站
% 相同批号始终在各自子集内计算；空输入返回字段固定空数组。
summaries = repmat(summary_template(), 1, 0);
if isempty(events), return; end
station_ids = unique([events.station_id], 'sorted');
for index = 1:numel(station_ids)
    mask = [events.station_id] == station_ids(index);
    summary = summarize_events(events(mask), station_ids(index));
    summaries(end + 1) = summary; %#ok<AGROW>
end
end

function summaries = summarize_by_target(events)
% SUMMARIZE_BY_TARGET 按真实目标ID生成统计并按错联数、ID确定性排序。
%
% 输入规范化事件；输出目标摘要。先按确认错联数、应关联拒绝数降序，再按
% 目标ID升序，便于界面优先展示异常目标；true_id<=0不参与。
summaries = repmat(summary_template(), 1, 0);
if isempty(events), return; end
target_ids = unique([events.true_id]);
target_ids = sort(target_ids(target_ids > 0));
for index = 1:numel(target_ids)
    mask = [events.true_id] == target_ids(index);
    summaries(end + 1) = summarize_events( ...
        events(mask), target_ids(index)); %#ok<AGROW>
end
if ~isempty(summaries)
    sort_matrix = [-[summaries.confirmed_wrong]', ...
        -[summaries.rejected_expected]', [summaries.identity]'];
    [~, order] = sortrows(sort_matrix, [1, 2, 3]);
    summaries = summaries(order);
end
end

function packets = summarize_by_packet(events)
% SUMMARIZE_BY_PACKET 按复合报文身份汇总事件，旧日志回退到站号+到达时刻。
%
% 输入规范化事件；输出每包的站号、序号、采样/到达时刻和summary。正式键为
% `(station_id,packet_sequence)`；旧序号0时用站号+到达时刻，绝不跨站合并。
template = struct('station_id', 0, 'packet_sequence', 0, ...
    'arrival_time', NaN, 'sample_time', NaN, 'summary', summary_template());
packets = repmat(template, 1, 0);
if isempty(events), return; end
keys = cell(1, numel(events));
for index = 1:numel(events)
    if events(index).packet_sequence > 0
        keys{index} = sprintf('S%d_Q%d', events(index).station_id, ...
            events(index).packet_sequence);
    else
        keys{index} = sprintf('S%d_A%.9f', events(index).station_id, ...
            events(index).arrival_time);
    end
end
unique_keys = unique(keys, 'stable');
for key_index = 1:numel(unique_keys)
    mask = strcmp(keys, unique_keys{key_index});
    packet_events = events(mask);
    item = template;
    item.station_id = packet_events(1).station_id;
    item.packet_sequence = packet_events(1).packet_sequence;
    item.arrival_time = packet_events(1).arrival_time;
    item.sample_time = packet_events(1).sample_time;
    item.summary = summarize_events(packet_events, key_index);
    packets(end + 1) = item; %#ok<AGROW>
end
end

function bins = summarize_by_time_bin(events, options)
% SUMMARIZE_BY_TIME_BIN 按选定时间基准和固定宽度汇总多站事件。
%
% 输入规范化事件和已解析time_bin_s/time_basis；输出按中心时刻升序的固定窗
% 摘要。无有限时间的事件不进入时间趋势，但仍保留在总体统计中。
template = struct('start_time', NaN, 'end_time', NaN, ...
    'center_time', NaN, 'summary', summary_template());
bins = repmat(template, 1, 0);
if isempty(events), return; end
times = [events.analysis_time];
valid = isfinite(times);
if ~any(valid), return; end
origin = floor(min(times(valid)) / options.time_bin_s) * options.time_bin_s;
indices = floor((times - origin) / options.time_bin_s);
unique_indices = unique(indices(valid), 'sorted');
for index = 1:numel(unique_indices)
    mask = valid & indices == unique_indices(index);
    item = template;
    item.start_time = origin + unique_indices(index) * options.time_bin_s;
    item.end_time = item.start_time + options.time_bin_s;
    item.center_time = mean([item.start_time, item.end_time]);
    item.summary = summarize_events(events(mask), unique_indices(index));
    bins(end + 1) = item; %#ok<AGROW>
end
end

function station_results = summarize_time_bins_by_station(events, options)
% SUMMARIZE_TIME_BINS_BY_STATION 为每个雷达站建立独立的1 s时间趋势接口。
%
% 职责：
%   将总体事件按照station_id隔离，并对每个站复用与总体完全相同的
%   summarize_by_time_bin统计逻辑。该结果是多站离线分析界面动态生成
%   “GR1时间趋势、GR2时间趋势……”分页的正式数据接口。
%
% 输入：
%   events  - 已规范化并包含analysis_time的事件struct数组；
%   options - resolve_options输出。time_bin_s在正式版本中恒为1 s，
%             time_basis决定使用报文到达时刻还是目标采样时刻。
%
% 输出：
%   station_results - 按station_id升序排列的struct数组：
%       .station_id  雷达站编号；
%       .summary     该站全时段累计统计，字段与overall一致；
%       .time_bins   该站独立的1 s时间分箱。没有事件时不产生站条目。
%
% 边界与约束：
%   - 不把“某站该秒没有报文”补造成拒绝事件；该秒不会凭空产生样本；
%   - 不在站间复制事件，因此各站计数之和应与总体事件数一致；
%   - 每个站单独确定首个分箱原点，界面使用start_time作为横轴，可保留真实
%     时间位置；站间横轴不要求拥有完全相同数量的空箱。
template = struct('station_id', 0, 'summary', summary_template(), ...
    'time_bins', repmat(time_bin_template(), 1, 0));
station_results = repmat(template, 1, 0);
if isempty(events), return; end

station_ids = unique([events.station_id], 'sorted');
for station_index = 1:numel(station_ids)
    station_id = station_ids(station_index);
    station_events = events([events.station_id] == station_id);
    item = template;
    item.station_id = station_id;
    item.summary = summarize_events(station_events, station_id);
    item.time_bins = summarize_by_time_bin(station_events, options);
    station_results(end + 1) = item; %#ok<AGROW>
end
end

function item = time_bin_template()
% TIME_BIN_TEMPLATE 返回时间分箱的统一字段顺序与空值默认。
%
% 输入为空；输出标量struct。该模板同时服务总体和分站时间趋势，确保空日志
% 以及动态拼接时字段完全一致。start/end/center_time单位均为秒；summary为
% 当前1 s窗口内的事件摘要，空模板中的比率按summary_template保持NaN。
item = struct('start_time', NaN, 'end_time', NaN, ...
    'center_time', NaN, 'summary', summary_template());
end

function result = summarize_system_target_time(events)
% SUMMARIZE_SYSTEM_TARGET_TIME 评估同一物理目标同一采样时刻的跨站系统结果。
%
% 输入为规范化事件；输出总体组数、清洁/污染/未融合/碎片计数及比率。分组键
% 只使用true_id和sample_time，站号仍保留在组内用于判断跨站结果。
%
% 分类：
%   clean       - 至少一站确认正确且没有确认错联；
%   contaminated- 任一站存在确认错联；
%   unfused     - 没有确认正确或确认错联；
%   fragmented  - 至少两条确认正确事件指向不同平台批号。
result = struct('group_count', 0, 'clean_count', 0, ...
    'contaminated_count', 0, 'unfused_count', 0, ...
    'fragmented_count', 0, 'clean_rate_pct', NaN, ...
    'contaminated_rate_pct', NaN);
if isempty(events), return; end
valid = [events.true_id] > 0 & isfinite([events.sample_time]);
selected = events(valid);
if isempty(selected), return; end
keys = arrayfun(@(event) sprintf('T%d_S%.9f', ...
    event.true_id, event.sample_time), selected, 'UniformOutput', false);
unique_keys = unique(keys, 'stable');
result.group_count = numel(unique_keys);
for index = 1:numel(unique_keys)
    group = selected(strcmp(keys, unique_keys{index}));
    outcomes = {group.outcome};
    has_wrong = any(strcmp(outcomes, 'confirmed_wrong'));
    has_correct = any(strcmp(outcomes, 'confirmed_correct'));
    if has_wrong
        result.contaminated_count = result.contaminated_count + 1;
    elseif has_correct
        result.clean_count = result.clean_count + 1;
    else
        result.unfused_count = result.unfused_count + 1;
    end
    correct_group = group(strcmp(outcomes, 'confirmed_correct'));
    platform_ids = unique([correct_group.effective_platform_id]);
    platform_ids = platform_ids(platform_ids > 0);
    if numel(platform_ids) > 1
        result.fragmented_count = result.fragmented_count + 1;
    end
end
result.clean_rate_pct = safe_percent(result.clean_count, result.group_count);
result.contaminated_rate_pct = safe_percent( ...
    result.contaminated_count, result.group_count);
end

function episodes = build_error_episodes(events, max_gap_s)
% BUILD_ERROR_EPISODES 将连续确认错联帧合并为可诊断的错误持续段。
%
% 输入规范化事件和最大连续间隔(s)；输出按帧数、持续时间降序的事件段。段键
% 为站号、本地批号、真实目标和生效平台，任何身份变化或超间隔都会开启新段。
template = struct('station_id', 0, 'station_track_id', 0, ...
    'true_id', -1, 'platform_true_id', -1, 'platform_id', -1, ...
    'start_time', NaN, 'end_time', NaN, 'duration_s', 0, ...
    'frame_count', 0);
episodes = repmat(template, 1, 0);
if isempty(events), return; end
wrong = events(strcmp({events.outcome}, 'confirmed_wrong'));
if isempty(wrong), return; end
identity = [[wrong.station_id]', [wrong.station_track_id]', ...
    [wrong.true_id]', [wrong.effective_platform_id]', ...
    [wrong.analysis_time]'];
[~, order] = sortrows(identity, [1, 2, 3, 4, 5]);
wrong = wrong(order);

current = template;
active = false;
for index = 1:numel(wrong)
    event = wrong(index);
    same_identity = active && current.station_id == event.station_id && ...
        current.station_track_id == event.station_track_id && ...
        current.true_id == event.true_id && ...
        current.platform_id == event.effective_platform_id;
    continuous = same_identity && ...
        event.analysis_time >= current.end_time && ...
        event.analysis_time - current.end_time <= max_gap_s;
    if ~continuous
        if active
            current.duration_s = max(0, current.end_time - current.start_time);
            episodes(end + 1) = current; %#ok<AGROW>
        end
        current = template;
        current.station_id = event.station_id;
        current.station_track_id = event.station_track_id;
        current.true_id = event.true_id;
        current.platform_true_id = event.effective_platform_true_id;
        current.platform_id = event.effective_platform_id;
        current.start_time = event.analysis_time;
        current.end_time = event.analysis_time;
        current.frame_count = 1;
        active = true;
    else
        current.end_time = event.analysis_time;
        current.frame_count = current.frame_count + 1;
    end
end
if active
    current.duration_s = max(0, current.end_time - current.start_time);
    episodes(end + 1) = current;
end
if ~isempty(episodes)
    [~, order] = sortrows([[episodes.frame_count]', ...
        [episodes.duration_s]'], [-1, -2]);
    episodes = episodes(order);
end
end

function value = safe_percent(numerator, denominator)
% SAFE_PERCENT 计算百分比；分母为0时返回NaN而不是误导性的0%。
%
% 输入为非负计数；输出百分数0～100或NaN。函数不钳位异常上游数据，便于
% 测试发现计数守恒问题。
if denominator > 0
    value = 100 * numerator / denominator;
else
    value = NaN;
end
end

function value = event_station_id(event)
% EVENT_STATION_ID 读取正式站号；旧单站日志缺失时明确回退GR1。
%
% 输入单事件；输出正整数。非法正式值也回退1，不解析source文本。
value = numeric_scalar(event, 'station_id', 1);
if value < 1 || abs(value - round(value)) > 1e-9, value = 1; end
value = round(value);
end

function value = event_station_track_id(event)
% EVENT_STATION_TRACK_ID 读取本站批号并兼容ground_id旧别名。
%
% 输入单事件；输出有限数值批号或-1。该值只有与station_id组合后才唯一。
value = numeric_scalar(event, 'station_track_id', NaN);
if ~isfinite(value), value = event_ground_id(event); end
end

function value = event_ground_id(event)
% EVENT_GROUND_ID 读取旧ground_id兼容字段。
%
% 输入单事件；输出有限标量或-1，仅用于旧接口及station_track_id回退。
value = numeric_scalar(event, 'ground_id', -1);
end

function value = event_packet_sequence(event)
% EVENT_PACKET_SEQUENCE 读取本站独立报文序号；旧日志返回0。
%
% 输入单事件；输出有限标量。序号只在同一station_id内解释。
value = numeric_scalar(event, 'packet_sequence', 0);
end

function value = event_arrival_time(event)
% EVENT_ARRIVAL_TIME 优先读取arrival_time，缺失时回退旧time字段。
%
% 输入单事件；输出报文处理时刻(s)或NaN。该值回答体系何时作出判决。
value = numeric_scalar(event, 'arrival_time', NaN);
if ~isfinite(value), value = numeric_scalar(event, 'time', NaN); end
end

function value = event_sample_time(event)
% EVENT_SAMPLE_TIME 读取物理采样时刻；旧日志回退到到达时刻。
%
% 输入单事件；输出数据链状态所属物理时刻(s)。旧日志无双时间信息时只能
% 明确退化为arrival_time。
value = numeric_scalar(event, 'sample_time', NaN);
if ~isfinite(value), value = event_arrival_time(event); end
end

function value = event_true_id(event)
% EVENT_TRUE_ID 读取地面站目标真值探针；缺失时返回-1。
%
% 仅供离线评估分组，输出不得反馈在线关联。
value = numeric_scalar(event, 'true_id', -1);
end

function value = event_platform_id(event)
% EVENT_PLATFORM_ID 读取本帧分配的平台航迹批号。
%
% 输入单事件；输出平台批号或-1。该字段可能与最终生效平台不同。
value = numeric_scalar(event, 'platform_id', -1);
end

function value = event_platform_true_id(event)
% EVENT_PLATFORM_TRUE_ID 读取本帧分配平台的真值探针。
%
% 输入单事件；输出离线真值ID或-1，不参与任何在线判断。
value = numeric_scalar(event, 'platform_true_id', -1);
end

function value = event_effective_platform_id(event)
% EVENT_EFFECTIVE_PLATFORM_ID 读取本包结算后生效平台批号，兼容旧当前分配。
%
% 正式字段存在时即使为-1也保持其语义；仅字段缺失/非法时回退platform_id。
value = numeric_scalar(event, 'effective_platform_id', NaN);
if ~isfinite(value), value = event_platform_id(event); end
end

function value = event_effective_platform_true_id(event)
% EVENT_EFFECTIVE_PLATFORM_TRUE_ID 读取生效平台真值，兼容旧当前平台真值。
%
% 输入单事件；输出真值ID。旧日志缺失正式字段时回退platform_true_id。
value = numeric_scalar(event, 'effective_platform_true_id', NaN);
if ~isfinite(value) || value <= 0, value = event_platform_true_id(event); end
end

function value = event_status(event)
% EVENT_STATUS 规范化原始correct/false_alarm/rejected状态文本。
%
% 输入单事件；输出字符向量，缺失或非法时为空。
value = text_field(event, 'status', '');
end

function value = event_association_stage(event)
% EVENT_ASSOCIATION_STAGE 读取关联阶段；旧日志默认为platform。
%
% 输入单事件；输出阶段文本，供后续平台/盲区扩展分组。
value = text_field(event, 'association_stage', 'platform');
end

function value = event_assignment_method(event)
% EVENT_ASSIGNMENT_METHOD 读取确认直分配、Hungarian或未分配方法。
%
% 输入单事件；输出方法文本，旧日志使用legacy。
value = text_field(event, 'assignment_method', 'legacy');
end

function confirmed = event_confirmed(event, window_m)
% EVENT_CONFIRMED 按schema v3精确字段优先级读取确认状态。
%
% 输入单事件和M阈值；输出逻辑标量。正式effective字段合法时无条件优先，
% 其false不能被旧association_confirmed或window_hits反向覆盖。
if isfield(event, 'effective_association_confirmed')
    [candidate, valid] = logical_scalar( ...
        event.effective_association_confirmed);
    if valid
        confirmed = candidate;
        return;
    end
end
if isfield(event, 'association_confirmed')
    [candidate, valid] = logical_scalar(event.association_confirmed);
    if valid
        confirmed = candidate;
        return;
    end
end
hits = numeric_scalar(event, 'window_hits', NaN);
if isfinite(hits)
    confirmed = hits >= window_m;
    return;
end
window_text = text_field(event, 'window_str', '');
confirmed = numel(strfind(window_text, char(9989))) >= window_m;
end

function value = event_expected_platform_present(event, status)
% EVENT_EXPECTED_PLATFORM_PRESENT 读取正/负关联机会；旧日志按历史埋点边界回退。
%
% 输入单事件及规范化状态；输出逻辑值。旧schema未记录负机会，因此统一返回
% true并由warnings提示正确拒绝率不可恢复。
if isfield(event, 'expected_platform_present')
    [value, valid] = logical_scalar(event.expected_platform_present);
    if valid, return; end
end
% schema v2只为“平台中存在对应目标”的未分配成员记录rejected；已分配事件
% 也按正机会处理。这一回退不能评估旧日志的正确拒绝率，调用方会收到warning。
value = true;
if isempty(status), value = true; end
end

function value = numeric_scalar(event, field_name, fallback)
% NUMERIC_SCALAR 安全读取有限数值标量字段。
%
% 输入事件、字段名和回退；输出double有限标量或fallback。
value = fallback;
if isfield(event, field_name)
    candidate = event.(field_name);
    if isnumeric(candidate) && isscalar(candidate) && isfinite(candidate)
        value = double(candidate);
    end
end
end

function value = text_field(event, field_name, fallback)
% TEXT_FIELD 安全读取字符向量或标量字符串字段。
%
% 输入事件、字段名和回退；输出字符向量，不把数值隐式转成文本。
value = fallback;
if isfield(event, field_name)
    value = text_scalar(event.(field_name), fallback);
end
end

function value = text_scalar(candidate, fallback)
% TEXT_SCALAR 将标量字符串/字符向量规范为字符向量。
%
% 输入候选值和回退；输出字符向量。非标量字符串和其他类型使用fallback。
value = fallback;
if isstring(candidate) && isscalar(candidate)
    value = char(candidate);
elseif ischar(candidate)
    value = candidate;
end
end

function [value, valid] = logical_scalar(candidate)
% LOGICAL_SCALAR 将logical或有限数值标量安全转换为逻辑值。
%
% 输出value和valid；valid=false表示字段不能解释，调用方才允许继续回退旧
% 字段。数值0为false、非0为true。
value = false;
valid = false;
if islogical(candidate) && isscalar(candidate)
    value = candidate;
    valid = true;
elseif isnumeric(candidate) && isscalar(candidate) && isfinite(candidate)
    value = candidate ~= 0;
    valid = true;
end
end
