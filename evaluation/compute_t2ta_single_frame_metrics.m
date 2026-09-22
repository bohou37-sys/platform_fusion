function metrics = compute_t2ta_single_frame_metrics(micro_logs, packet_logs)
% COMPUTE_T2TA_SINGLE_FRAME_METRICS 计算多雷达站T2TA单帧关联统计。
%
% 职责：
%   将逐航迹微观日志与逐包统计日志按(station_id, packet_sequence)对齐，直接
%   使用本帧status及expected_platform_present统计正确关联、错误关联、正确
%   拒绝和漏关联，不读取M/N窗口命中数、
%   association_confirmed、effective_association_confirmed或decision_outcome。
%   结果同时给出逐包、全站同到达时刻、分站到达时刻和全时段累计四种口径。
%
% 输入：
%   micro_logs  - t2tf_micro_logs struct数组。正式日志至少应包含arrival_time、
%                 station_id、packet_sequence、station_track_id和status；拒绝
%                 事件还需expected_platform_present（logical或数值0/1标量）。
%                 旧日志允许time、ground_id回退；缺失/非法存在标志不推断为false。
%   packet_logs - t2tf_eval_metrics struct数组。正式日志至少应包含arrival_time、
%                 station_id、packet_sequence和track_count。允许为空；为空时
%                 目标总数退化为同包可识别事件目标数，并返回明确warning。
%
% 输出：
%   metrics     - schema v2标量struct：
%       .events                规范化单帧事件；
%       .packet_summaries      每个站级报文的计数与比率；
%       .time_summaries        同一到达时刻全部雷达站合计；
%       .station_time_summaries 各站独立时间序列；
%       .overall               全时段累计；
%       .warnings              日志缺失、未知状态或计数不守恒提示。
%
% 统计边界：
%   报文目标总数优先取packet_logs.track_count。不可评价事件与缺少事件的日志
%   缺口分别计数；重复的同包同批号记录整体隔离为一个不可评价目标，并另报重复
%   条数，避免重复与缺口抵消。缺少逐包日志时仅以可识别的事件目标数回退分母。
%   expected_platform_present描述采样时刻历史平台库，而横轴为报文到达时刻(s)。
%   四类占比均用报文目标总数作分母；日志缺失时不强行归一化到100%。
if nargin < 1 || isempty(micro_logs)
    micro_logs = struct([]);
end
if nargin < 2 || isempty(packet_logs)
    packet_logs = struct([]);
end
validate_inputs(micro_logs, packet_logs);

[events, event_warnings] = normalize_micro_events(micro_logs);
[packets, packet_warnings] = normalize_packet_logs(packet_logs);
[packet_summaries, reconcile_warnings] = ...
    reconcile_packet_summaries(events, packets);

metrics = struct();
metrics.schema_version = 2;
metrics.time_basis = 'arrival';
metrics.classification_basis = 'single_frame_status_and_expected_platform';
metrics.events = events;
metrics.packet_summaries = packet_summaries;
metrics.time_summaries = summarize_by_arrival_time(packet_summaries, 0);
metrics.station_time_summaries = ...
    summarize_time_by_station(packet_summaries);
metrics.overall = summarize_packet_subset(packet_summaries, 0, NaN);
metrics.warnings = unique([event_warnings(:); packet_warnings(:); ...
    reconcile_warnings(:)], 'stable');
end

function validate_inputs(micro_logs, packet_logs)
% VALIDATE_INPUTS 校验单帧统计的两类日志输入。
%
% 输入：
%   micro_logs/packet_logs - 主函数同名输入。
%
% 输出：
%   无。非struct输入抛出稳定T2TA错误；空struct数组是合法输入，用于形成空
%   指标和“无数据”界面，不擅自从工作区其他变量补数。
if ~isstruct(micro_logs)
    error('T2TA:InvalidSingleFrameMicroLog', ...
        '单帧统计的微观日志必须是struct数组。');
end
if ~isstruct(packet_logs)
    error('T2TA:InvalidSingleFramePacketLog', ...
        '单帧统计的逐包日志必须是struct数组。');
end
end

function [events, warnings] = normalize_micro_events(raw)
% NORMALIZE_MICRO_EVENTS 将新旧微观日志统一为本帧事件结构。
%
% 输入：
%   raw      - 原始t2tf_micro_logs struct数组。
%
% 输出：
%   events   - 固定字段struct数组，保留status及存在标志，classification为四类
%              判决或unknown；存在标志未知时为NaN，不将其当作false；
%   warnings - 非平台阶段被忽略、未知状态或旧字段回退提示。
%
% 阶段边界：
%   本函数只看原始status及历史平台存在标志，不看滑窗decision_outcome。若加入blind
%   阶段事件，只统计association_stage为空或platform的事件，防止把盲区成员
%   关联与地面—平台T2TA混为一谈。
template = single_frame_event_template();
events = repmat(template, 1, 0);
warnings = {};
ignored_stage_count = 0;
unknown_status_count = 0;
for index = 1:numel(raw)
    stage = text_field(raw(index), 'association_stage', 'platform');
    if ~isempty(stage) && ~strcmp(stage, 'platform')
        ignored_stage_count = ignored_stage_count + 1;
        continue;
    end

    item = template;
    item.arrival_time = numeric_field(raw(index), 'arrival_time', NaN);
    if ~isfinite(item.arrival_time)
        item.arrival_time = numeric_field(raw(index), 'time', NaN);
    end
    item.station_id = positive_integer_field(raw(index), 'station_id', 1);
    item.packet_sequence = nonnegative_integer_field( ...
        raw(index), 'packet_sequence', 0);
    item.station_track_id = numeric_field(raw(index), ...
        'station_track_id', NaN);
    if ~isfinite(item.station_track_id)
        item.station_track_id = numeric_field(raw(index), 'ground_id', -1);
    end
    item.status = normalize_single_frame_status( ...
        text_field(raw(index), 'status', ''));
    item.expected_platform_present = presence_field(raw(index));
    item.classification = item.status;
    if strcmp(item.status, 'rejected')
        if item.expected_platform_present == 0
            item.classification = 'correct_rejection';
        elseif item.expected_platform_present == 1
            item.classification = 'missed_association';
        else
            item.classification = 'unknown';
        end
    end
    if strcmp(item.classification, 'unknown')
        unknown_status_count = unknown_status_count + 1;
    end
    events(end + 1) = item; %#ok<AGROW>
end
if ignored_stage_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '已忽略%d条非platform阶段事件，单帧页面只评估地面—平台T2TA。', ...
        ignored_stage_count);
end
if unknown_status_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '有%d条微观事件状态未知或拒绝事件缺少合法平台存在标志，计为不可评价。', ...
        unknown_status_count);
end
end

function item = single_frame_event_template()
% SINGLE_FRAME_EVENT_TEMPLATE 返回规范化单帧事件模板。
%
% 输入为空；输出包含到达时刻(s)、站号、本站批号、报文序号、本帧状态、历史
% 平台存在标志及评价分类的标量struct。未知标志为NaN，默认不预设判决结果。
item = struct('arrival_time', NaN, 'station_id', 1, ...
    'packet_sequence', 0, 'station_track_id', -1, 'status', 'unknown', ...
    'expected_platform_present', NaN, 'classification', 'unknown');
end

function value = presence_field(item)
% PRESENCE_FIELD 严格读取拒绝事件的历史平台真值存在标志。
%
% 输入：item为一条原始微观日志。输出：无量纲double标量0/1或未知NaN。
% 仅接受logical标量或有限实数0/1；缺字段、空值、向量、字符串、其他数字均
% 保持未知。本函数不访问当前平台库，也不从M/N判决或候选批号猜测存在性。
value = NaN;
if ~isfield(item, 'expected_platform_present'), return; end
candidate = item.expected_platform_present;
if (islogical(candidate) || isnumeric(candidate)) && isscalar(candidate) && ...
        isreal(candidate) && isfinite(candidate) && ...
        (candidate == 0 || candidate == 1)
    value = double(candidate);
end
end

function status = normalize_single_frame_status(raw_status)
% NORMALIZE_SINGLE_FRAME_STATUS 归一化在线微观日志的即时判决状态。
%
% 输入：
%   raw_status - 字符向量或标量字符串。
%
% 输出：
%   status     - correct、wrong、rejected或unknown。false_alarm映射为wrong；
%                不读取decision_outcome，因此建立中正确分配仍计为本帧正确。
switch raw_status
    case 'correct'
        status = 'correct';
    case 'false_alarm'
        status = 'wrong';
    case 'rejected'
        status = 'rejected';
    otherwise
        status = 'unknown';
end
end

function [packets, warnings] = normalize_packet_logs(raw)
% NORMALIZE_PACKET_LOGS 规范化逐包目标总数日志。
%
% 输入：
%   raw      - t2tf_eval_metrics struct数组。
%
% 输出：
%   packets  - 固定字段struct数组，包含到达时刻(s)、站号、报文序号和目标数；
%   warnings - 缺失逐包日志、非法目标数或非有限到达时刻提示。
template = packet_log_template();
packets = repmat(template, 1, 0);
warnings = {};
if isempty(raw)
    warnings{end + 1, 1} = ...
        '未提供t2tf_metrics_log，报文目标总数已退化为同包可识别事件目标数。';
    return;
end

invalid_count = 0;
invalid_time_count = 0;
for index = 1:numel(raw)
    item = template;
    item.arrival_time = numeric_field(raw(index), 'arrival_time', NaN);
    if ~isfinite(item.arrival_time)
        item.arrival_time = numeric_field(raw(index), 'time', NaN);
    end
    if ~isfinite(item.arrival_time)
        invalid_time_count = invalid_time_count + 1;
    end
    item.station_id = positive_integer_field(raw(index), 'station_id', 1);
    item.packet_sequence = nonnegative_integer_field( ...
        raw(index), 'packet_sequence', 0);
    target_count = numeric_field(raw(index), 'track_count', NaN);
    if ~isfinite(target_count) || target_count < 0
        target_count = 0;
        invalid_count = invalid_count + 1;
    end
    item.target_count = round(target_count);
    packets(end + 1) = item; %#ok<AGROW>
end
if invalid_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '有%d份逐包日志缺少合法track_count，已按0处理并由守恒检查提示。', ...
        invalid_count);
end
if invalid_time_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '有%d份逐包日志缺少合法到达时刻，只进入累计统计，不进入时间趋势。', ...
        invalid_time_count);
end
end

function item = packet_log_template()
% PACKET_LOG_TEMPLATE 返回逐包目标总数的规范化模板。
%
% 输入为空；输出标量struct。arrival_time单位s，target_count为非负整数；
% packet_sequence为0表示旧日志没有正式报文序号，需要按站号和到达时刻回退。
item = struct('arrival_time', NaN, 'station_id', 1, ...
    'packet_sequence', 0, 'target_count', 0);
end

function [summaries, warnings] = reconcile_packet_summaries(events, packets)
% RECONCILE_PACKET_SUMMARIES 对齐逐包总数与逐航迹即时判决。
%
% 输入：
%   events  - 规范化微观事件；
%   packets - 规范化逐包日志。
%
% 输出：
%   summaries - 每个正式报文身份一条的统计摘要；
%   warnings  - 缺包、不可评价、日志缺口、重复事件/报文或超额事件提示。
%
% 对齐规则：
%   正式日志优先使用(station_id, packet_sequence)；序号为0的旧日志使用
%   (station_id, arrival_time保留9位小数)。两者均缺失时保持孤立，禁止把不同
%   未知报文错误合并。同包同批号重复组整体隔离，不任意挑选判决；日志缺口按
%   目标数减去可识别的事件目标数逐包计算，不能与别的包的超额事件相互抵消。
template = single_frame_summary_template();
summaries = repmat(template, 1, 0);
warnings = {};
packet_keys = cell(1, numel(packets));
for index = 1:numel(packets)
    packet_keys{index} = packet_identity_key(packets(index).station_id, ...
        packets(index).packet_sequence, packets(index).arrival_time, ...
        sprintf('P%d', index));
end
event_keys = cell(1, numel(events));
for index = 1:numel(events)
    event_keys{index} = packet_identity_key(events(index).station_id, ...
        events(index).packet_sequence, events(index).arrival_time, ...
        sprintf('E%d', index));
end
all_keys = unique([packet_keys, event_keys], 'stable');

fallback_packet_count = 0;
duplicate_packet_count = 0;
unbalanced_packet_count = 0;
duplicate_event_count = 0;
unknown_identity_count = 0;
for key_index = 1:numel(all_keys)
    key = all_keys{key_index};
    packet_mask = strcmp(packet_keys, key);
    event_mask = strcmp(event_keys, key);
    selected_packets = packets(packet_mask);
    selected_events = events(event_mask);
    item = template;
    item.event_count = numel(selected_events);
    [selected_events, item.duplicate_event_count, identity_count] = ...
        audit_event_identities(selected_events);
    duplicate_event_count = duplicate_event_count + item.duplicate_event_count;
    unknown_identity_count = unknown_identity_count + identity_count;
    item.observed_target_count = numel(selected_events);

    if ~isempty(selected_packets)
        item.station_id = selected_packets(1).station_id;
        item.packet_sequence = selected_packets(1).packet_sequence;
        item.arrival_time = first_finite([selected_packets.arrival_time], NaN);
        item.packet_count = numel(selected_packets);
        item.target_count = sum([selected_packets.target_count]);
        if numel(selected_packets) > 1
            duplicate_packet_count = duplicate_packet_count + 1;
        end
    else
        item.station_id = selected_events(1).station_id;
        item.packet_sequence = selected_events(1).packet_sequence;
        item.arrival_time = first_finite([selected_events.arrival_time], NaN);
        item.packet_count = 1;
        item.target_count = item.observed_target_count;
        item.target_count_fallback = true;
        fallback_packet_count = fallback_packet_count + 1;
    end

    if ~isempty(selected_events) && ~isfinite(item.arrival_time)
        item.arrival_time = first_finite([selected_events.arrival_time], NaN);
    end
    statuses = {selected_events.classification};
    item.correct_count = sum(strcmp(statuses, 'correct'));
    item.wrong_count = sum(strcmp(statuses, 'wrong'));
    item.correct_rejection_count = sum(strcmp(statuses, 'correct_rejection'));
    item.missed_association_count = sum(strcmp(statuses, 'missed_association'));
    item.rejected_count = item.correct_rejection_count + item.missed_association_count;
    item.classified_count = item.correct_count + item.wrong_count + ...
        item.rejected_count;
    item.unknown_event_count = sum(strcmp(statuses, 'unknown'));
    item.log_gap_count = max(0, item.target_count - item.observed_target_count);
    item.unclassified_count = item.unknown_event_count + item.log_gap_count;
    item.extra_event_count = max(0, ...
        item.observed_target_count - item.target_count);
    item = populate_rates(item);
    if item.unclassified_count > 0 || item.extra_event_count > 0
        unbalanced_packet_count = unbalanced_packet_count + 1;
    end
    summaries(end + 1) = item; %#ok<AGROW>
end

if ~isempty(summaries)
    [~, order] = sortrows([[summaries.arrival_time]', ...
        [summaries.station_id]', [summaries.packet_sequence]'], [1, 2, 3]);
    summaries = summaries(order);
end
if fallback_packet_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '有%d份微观事件组找不到逐包日志，目标总数回退为可识别事件目标数，无法验证完整性。', ...
        fallback_packet_count);
end
if duplicate_packet_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '发现%d个重复报文身份，目标数按重复记录求和，请检查日志拼接。', ...
        duplicate_packet_count);
end
if unbalanced_packet_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '有%d份报文含不可评价、日志缺口或额外事件；四类占比不强行归一化到100%%。', ...
        unbalanced_packet_count);
end
if duplicate_event_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '发现%d条同包同批号的重复事件；每个重复组整体计为一个不可评价目标，未任取判决。', ...
        duplicate_event_count);
end
if unknown_identity_count > 0
    warnings{end + 1, 1} = sprintf( ...
        '有%d条事件缺少合法本站批号，暂逐条计数；无法核验这些事件是否重复或补齐了日志缺口。', ...
        unknown_identity_count);
end
end

function [events, duplicate_count, unknown_id_count] = audit_event_identities(events)
% AUDIT_EVENT_IDENTITIES 隔离同一报文内的重复本站批号，保留异常证据。
%
% 输入：events为同一站级报文的规范化事件数组，无物理单位。
% 输出：events为每个已知批号一个目标的数组；重复组的classification统一改为
% unknown。duplicate_count为各重复组超出首条的记录数；unknown_id_count为无
% 合法正整数批号的记录数，这些记录逐条保留并由调用方警告，不能假设它们同源。
% 约束：即使重复记录的判决一致，也不据此证明它是唯一有效判决；原始规范化
% metrics.events仍全部保留。本函数只服务离线审计，不改在线关联或原始日志。
duplicate_count = 0;
unknown_id_count = 0;
if isempty(events), return; end
ids = [events.station_track_id];
valid = isfinite(ids) & ids > 0 & ids == round(ids);
unknown_id_count = sum(~valid);
keep = true(size(events));
known_ids = unique(ids(valid));
for index = 1:numel(known_ids)
    matches = find(valid & ids == known_ids(index));
    if numel(matches) > 1
        duplicate_count = duplicate_count + numel(matches) - 1;
        events(matches(1)).classification = 'unknown';
        keep(matches(2:end)) = false;
    end
end
events = events(keep);
end

function key = packet_identity_key(station_id, sequence, arrival_time, fallback)
% PACKET_IDENTITY_KEY 构造跨日志一致的站级报文身份键。
%
% 输入：
%   station_id  - 正整数雷达站号；
%   sequence    - 本站独立非负报文序号；
%   arrival_time- 报文到达时刻(s)；
%   fallback    - 序号和时刻均不可用时的调用方唯一后备键。
%
% 输出：
%   key         - 字符向量。正式序号优先，旧日志才按9位小数到达时刻对齐。
if sequence > 0
    key = sprintf('S%d_Q%d', station_id, sequence);
elseif isfinite(arrival_time)
    key = sprintf('S%d_A%.9f', station_id, arrival_time);
else
    key = sprintf('S%d_U_%s', station_id, fallback);
end
end

function points = summarize_by_arrival_time(packet_summaries, station_id)
% SUMMARIZE_BY_ARRIVAL_TIME 按精确报文到达时刻合并逐包摘要。
%
% 输入：
%   packet_summaries - 对齐后的逐包摘要；
%   station_id       - 0表示全部站，正整数表示调用方已筛选的单站身份。
%
% 输出：
%   points           - 按到达时刻升序的统计点。到达时刻以1 ns量级归一化，
%                      用于消除浮点打印尾差，不进行1 s分箱或跨时刻平滑。
template = single_frame_summary_template();
points = repmat(template, 1, 0);
if isempty(packet_summaries), return; end
times = [packet_summaries.arrival_time];
valid = isfinite(times);
if ~any(valid), return; end
normalized_times = round(times * 1e9) / 1e9;
unique_times = unique(normalized_times(valid), 'sorted');
for index = 1:numel(unique_times)
    selected = packet_summaries(valid & ...
        normalized_times == unique_times(index));
    points(end + 1) = summarize_packet_subset( ...
        selected, station_id, unique_times(index)); %#ok<AGROW>
end
end

function station_results = summarize_time_by_station(packet_summaries)
% SUMMARIZE_TIME_BY_STATION 为每个雷达站建立独立的单帧到达时刻序列。
%
% 输入：
%   packet_summaries - 全部站逐包摘要。
%
% 输出：
%   station_results  - 按站号升序的struct数组，每项含station_id、overall和
%                      time_summaries。不同站的同号航迹或同序号报文不会合并。
template = struct('station_id', 0, ...
    'overall', single_frame_summary_template(), ...
    'time_summaries', repmat(single_frame_summary_template(), 1, 0));
station_results = repmat(template, 1, 0);
if isempty(packet_summaries), return; end
station_ids = unique([packet_summaries.station_id], 'sorted');
for index = 1:numel(station_ids)
    station_id = station_ids(index);
    selected = packet_summaries([packet_summaries.station_id] == station_id);
    item = template;
    item.station_id = station_id;
    item.overall = summarize_packet_subset(selected, station_id, NaN);
    item.time_summaries = summarize_by_arrival_time(selected, station_id);
    station_results(end + 1) = item; %#ok<AGROW>
end
end

function summary = summarize_packet_subset(packets, station_id, arrival_time)
% SUMMARIZE_PACKET_SUBSET 汇总任意逐包子集并计算四类单帧占比。
%
% 输入：
%   packets     - 逐包摘要子集；
%   station_id  - 0表示总体，否则为单站编号；
%   arrival_time- 当前时间点(s)，累计统计传NaN。
%
% 输出：
%   summary     - 四类计数、独立异常计数及以目标总数为分母的百分比。
%                 空子集保持0计数和NaN比率；缺口/重复/超额逐包累加，不相互抵消。
summary = single_frame_summary_template();
summary.station_id = station_id;
summary.arrival_time = arrival_time;
if isempty(packets), return; end
summary.packet_count = sum([packets.packet_count]);
summary.target_count = sum([packets.target_count]);
summary.correct_count = sum([packets.correct_count]);
summary.wrong_count = sum([packets.wrong_count]);
summary.rejected_count = sum([packets.rejected_count]);
summary.correct_rejection_count = sum([packets.correct_rejection_count]);
summary.missed_association_count = sum([packets.missed_association_count]);
summary.event_count = sum([packets.event_count]);
summary.observed_target_count = sum([packets.observed_target_count]);
summary.unknown_event_count = sum([packets.unknown_event_count]);
summary.log_gap_count = sum([packets.log_gap_count]);
summary.duplicate_event_count = sum([packets.duplicate_event_count]);
summary.classified_count = sum([packets.classified_count]);
summary.unclassified_count = sum([packets.unclassified_count]);
summary.extra_event_count = sum([packets.extra_event_count]);
summary.target_count_fallback = any([packets.target_count_fallback]);
summary = populate_rates(summary);
end

function item = populate_rates(item)
% POPULATE_RATES 按报文目标总数填写单帧比例字段。
%
% 输入/输出：
%   item - 单帧摘要标量struct。补齐四类占比及兼容的拒绝合计、可评价占比。
%          单位为百分数，分母固定为target_count；为0时返回NaN，不重归一化。
item.correct_pct = safe_percent(item.correct_count, item.target_count);
item.wrong_pct = safe_percent(item.wrong_count, item.target_count);
item.rejected_pct = safe_percent(item.rejected_count, item.target_count);
item.correct_rejection_pct = safe_percent(item.correct_rejection_count, item.target_count);
item.missed_association_pct = safe_percent(item.missed_association_count, item.target_count);
item.coverage_pct = safe_percent(item.classified_count, item.target_count);
end

function item = single_frame_summary_template()
% SINGLE_FRAME_SUMMARY_TEMPLATE 返回单帧统计点的统一字段模板。
%
% 输入为空；输出标量struct。所有计数默认0，百分比默认NaN；arrival_time单位s。
% target_count_fallback标记该点是否曾用可识别事件目标数替代逐包track_count。
% event_count保留原始条数，observed_target_count将重复组折为一个不可评价目标。
% unknown_event_count为有事件但不能评价的目标；log_gap_count为逐包缺少的目标。
% duplicate_event_count为重复的额外记录，extra_event_count为独立目标超出分母。
% 兼容字段rejected_count仅合计正确拒绝和漏关联，unclassified_count合计不可
% 评价与日志缺口，coverage_pct表示四类可评价占比，不能证明全部到达报文已记录。
item = struct('arrival_time', NaN, 'station_id', 0, ...
    'packet_sequence', 0, 'packet_count', 0, 'target_count', 0, ...
    'correct_count', 0, 'wrong_count', 0, 'rejected_count', 0, ...
    'correct_rejection_count', 0, 'missed_association_count', 0, ...
    'event_count', 0, 'observed_target_count', 0, ...
    'unknown_event_count', 0, 'log_gap_count', 0, 'duplicate_event_count', 0, ...
    'classified_count', 0, 'unclassified_count', 0, ...
    'extra_event_count', 0, 'target_count_fallback', false, ...
    'correct_pct', NaN, 'wrong_pct', NaN, 'rejected_pct', NaN, ...
    'correct_rejection_pct', NaN, 'missed_association_pct', NaN, ...
    'coverage_pct', NaN);
end

function value = safe_percent(numerator, denominator)
% SAFE_PERCENT 计算百分比并保留零分母的不可评价语义。
%
% 输入为非负计数，输出百分数。denominator为0时返回NaN，避免把“没有目标”
% 误画为0%；异常超额时允许超过100并交由界面如实展示，不截断掩盖日志异常。
if denominator > 0
    value = 100 * numerator / denominator;
else
    value = NaN;
end
end

function value = first_finite(values, fallback)
% FIRST_FINITE 返回向量中首个有限值。
%
% 输入：
%   values   - 数值向量；
%   fallback - 没有有限值时的回退标量。
%
% 输出：
%   value    - 首个有限double值或fallback。
index = find(isfinite(values), 1, 'first');
if isempty(index)
    value = fallback;
else
    value = double(values(index));
end
end

function value = positive_integer_field(item, field_name, fallback)
% POSITIVE_INTEGER_FIELD 安全读取正整数身份字段。
%
% 输入为日志条目、字段名和正整数回退值；输出四舍五入后的正整数。非法站号
% 使用fallback，不从source字符串反向猜站。
value = round(numeric_field(item, field_name, fallback));
if value < 1, value = fallback; end
end

function value = nonnegative_integer_field(item, field_name, fallback)
% NONNEGATIVE_INTEGER_FIELD 安全读取非负整数序号字段。
%
% 输入为日志条目、字段名和回退值；输出非负整数。非法值回退，0保留为旧日志
% “正式序号未知”的明确语义。
value = round(numeric_field(item, field_name, fallback));
if value < 0, value = fallback; end
end

function value = numeric_field(item, field_name, fallback)
% NUMERIC_FIELD 安全读取有限数值标量字段。
%
% 输入为标量struct、字段名和回退值；输出double标量。字段缺失、非数值、
% 非标量或非有限时返回fallback。
value = fallback;
if isfield(item, field_name)
    candidate = item.(field_name);
    if isnumeric(candidate) && isscalar(candidate) && isfinite(candidate)
        value = double(candidate);
    end
end
end

function value = text_field(item, field_name, fallback)
% TEXT_FIELD 安全读取字符向量或标量字符串字段。
%
% 输入为标量struct、字段名和字符回退值；输出去除首尾空格的小写字符向量。
% 非标量字符串、元胞或其他类型不参与猜测，直接回退。
value = fallback;
if ~isfield(item, field_name), return; end
candidate = item.(field_name);
if isstring(candidate) && isscalar(candidate)
    candidate = char(candidate);
end
if ischar(candidate)
    value = lower(strtrim(candidate));
end
end
