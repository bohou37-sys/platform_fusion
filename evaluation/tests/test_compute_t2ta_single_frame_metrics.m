function test_compute_t2ta_single_frame_metrics()
% TEST_COMPUTE_T2TA_SINGLE_FRAME_METRICS 验证单帧多站计数、分组和守恒口径。
%
% 职责：
%   构造两站、三个到达时刻的微观事件与逐包目标数，覆盖即时正确、即时错误、
%   正确拒绝、漏关联、滑窗尚未确认、逐包日志缺失和微观事件缺口。另验证未知
%   状态、非法存在标志、同包重复与跨包超额不能掩盖缺口、零分母及旧日志回退。
%   判据仅使用status与expected_platform_present，不读取decision_outcome。
%
% 输入/输出：
%   无。断言失败抛错；全部通过时打印稳定成功标记。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(project_root), '-begin');
event_template = struct('time', 10, 'arrival_time', 10, ...
    'station_id', 1, 'packet_sequence', 1, 'station_track_id', 1, ...
    'ground_id', 1, 'association_stage', 'platform', ...
    'status', 'correct', 'decision_outcome', 'establishing_correct', ...
    'expected_platform_present', true, ...
    'association_confirmed', false, ...
    'effective_association_confirmed', false);
micro_logs = repmat(event_template, 1, 7);

% GR1第1包：正确、错误、拒绝各1。第一条仍处于滑窗启动期，但单帧必须算正确。
micro_logs(1).station_track_id = 1;
micro_logs(1).ground_id = 1;
micro_logs(2).station_track_id = 2;
micro_logs(2).ground_id = 2;
micro_logs(2).status = 'false_alarm';
micro_logs(2).decision_outcome = 'establishing_wrong';
micro_logs(3).station_track_id = 3;
micro_logs(3).ground_id = 3;
micro_logs(3).status = 'rejected';
micro_logs(3).expected_platform_present = false;
micro_logs(3).decision_outcome = 'correct_rejection';

% GR2第1包：同一到达时刻有2条即时正确事件，用于验证总体跨站求和。
for index = 4:5
    micro_logs(index).station_id = 2;
    micro_logs(index).station_track_id = index - 3;
    micro_logs(index).ground_id = index - 3;
end

% GR1第2包：逐包目标数为2，但只有1条微观事件，必须留下1条未覆盖。
micro_logs(6).arrival_time = 11;
micro_logs(6).time = 11;
micro_logs(6).packet_sequence = 2;
micro_logs(6).station_track_id = 4;
micro_logs(6).ground_id = 4;

% GR2第2包：没有逐包日志，目标数应回退为微观事件数1。
micro_logs(7).arrival_time = 12;
micro_logs(7).time = 12;
micro_logs(7).station_id = 2;
micro_logs(7).packet_sequence = 2;
micro_logs(7).station_track_id = 3;
micro_logs(7).ground_id = 3;
micro_logs(7).status = 'rejected';

packet_template = struct('time', 10, 'arrival_time', 10, ...
    'station_id', 1, 'packet_sequence', 1, 'track_count', 3);
packet_logs = repmat(packet_template, 1, 3);
packet_logs(2).station_id = 2;
packet_logs(2).track_count = 2;
packet_logs(3).time = 11;
packet_logs(3).arrival_time = 11;
packet_logs(3).packet_sequence = 2;
packet_logs(3).track_count = 2;

metrics = compute_t2ta_single_frame_metrics(micro_logs, packet_logs);
assert(metrics.schema_version == 2 && strcmp(metrics.classification_basis, ...
    'single_frame_status_and_expected_platform'), ...
    '单帧统计必须声明status及历史平台存在性的四类口径。');
assert(metrics.overall.target_count == 8 && ...
    metrics.overall.correct_count == 4 && ...
    metrics.overall.wrong_count == 1 && ...
    metrics.overall.rejected_count == 2, ...
    '总体目标、正确、错误或拒绝计数错误。');
assert(metrics.overall.unclassified_count == 1 && ...
    metrics.overall.unknown_event_count == 0 && metrics.overall.log_gap_count == 1 && ...
    metrics.overall.extra_event_count == 0 && ...
    abs(metrics.overall.coverage_pct - 87.5) < 1e-12, ...
    '逐包目标数与微观事件的守恒差额计算错误。');
assert(abs(metrics.overall.correct_pct - 50) < 1e-12 && ...
    abs(metrics.overall.wrong_pct - 12.5) < 1e-12 && ...
    abs(metrics.overall.rejected_pct - 25) < 1e-12, ...
    '三项单帧比例没有使用报文目标总数作为分母。');
assert(metrics.overall.correct_rejection_count == 1 && ...
    metrics.overall.missed_association_count == 1 && ...
    metrics.overall.correct_rejection_pct == 12.5 && ...
    metrics.overall.missed_association_pct == 12.5, ...
    '拒绝必须按历史平台真值存在性拆分，不能用decision_outcome替代。');

assert(numel(metrics.time_summaries) == 3 && ...
    isequal([metrics.time_summaries.arrival_time], [10 11 12]), ...
    '全站结果没有按真实报文到达时刻分组。');
time10 = metrics.time_summaries(1);
assert(time10.packet_count == 2 && time10.target_count == 5 && ...
    time10.correct_count == 3 && time10.wrong_count == 1 && ...
    time10.rejected_count == 1, ...
    '同一到达时刻的多站报文没有正确求和。');

assert(numel(metrics.station_time_summaries) == 2 && ...
    isequal([metrics.station_time_summaries.station_id], [1 2]), ...
    '分站页接口没有按站号隔离并排序。');
gr1 = metrics.station_time_summaries(1).overall;
gr2 = metrics.station_time_summaries(2).overall;
assert(gr1.target_count == 5 && gr1.correct_count == 2 && ...
    gr1.wrong_count == 1 && gr1.rejected_count == 1 && ...
    gr1.unclassified_count == 1, 'GR1累计结果错误。');
assert(gr2.target_count == 3 && gr2.correct_count == 2 && ...
    gr2.rejected_count == 1 && gr2.target_count_fallback, ...
    'GR2逐包缺失回退或累计结果错误。');
assert(~isempty(metrics.warnings), ...
    '逐包缺失与计数不守恒时必须产生明确warning。');

% 分母和各诊断均由逐包累计；时间/分站分组须与总体守恒。
fields = {'target_count', 'correct_count', 'wrong_count', ...
    'correct_rejection_count', 'missed_association_count', ...
    'unknown_event_count', 'log_gap_count', 'duplicate_event_count'};
for index = 1:numel(fields)
    name = fields{index};
    assert(sum([metrics.packet_summaries.(name)]) == metrics.overall.(name));
    assert(sum([metrics.time_summaries.(name)]) == metrics.overall.(name));
    assert(gr1.(name) + gr2.(name) == metrics.overall.(name));
end

% 错误关联不取决于平台库中是否还存在正确对象，也不取决于M/N已确认与否。
one_packet = packet_template;
one_packet.track_count = 1;
one_event = event_template;
one_event.status = 'false_alarm';
one_event.decision_outcome = 'correct_rejection';
for presence = [false true]
    one_event.expected_platform_present = presence;
    result = compute_t2ta_single_frame_metrics(one_event, one_packet);
    assert(result.overall.wrong_count == 1 && result.overall.correct_rejection_count == 0);
end

% 数字0/1与logical均合法，其他类型不能通过逻辑转换变成“正确拒绝”。
one_event.status = 'rejected';
for presence = [0 1]
    one_event.expected_platform_present = presence;
    result = compute_t2ta_single_frame_metrics(one_event, one_packet);
    assert(result.overall.correct_rejection_count == 1 - presence && ...
        result.overall.missed_association_count == presence);
end
invalid_flags = {[], NaN, Inf, -1, 2, 'false', "true", [false true], 1i};
for index = 1:numel(invalid_flags)
    one_event.expected_platform_present = invalid_flags{index};
    result = compute_t2ta_single_frame_metrics(one_event, one_packet);
    assert(result.overall.unknown_event_count == 1 && ...
        result.overall.classified_count == 0 && result.overall.log_gap_count == 0 && ...
        ~isempty(result.warnings), '非法存在标志必须不可评价，不能当作缺事件或拒绝。');
end
old_event = rmfield(one_event, 'expected_platform_present');
result = compute_t2ta_single_frame_metrics(old_event, one_packet);
assert(result.overall.unknown_event_count == 1 && result.overall.rejected_count == 0);
one_event.status = 'unrecognized';
one_event.expected_platform_present = true;
result = compute_t2ta_single_frame_metrics(one_event, one_packet);
assert(result.overall.unknown_event_count == 1 && result.overall.log_gap_count == 0);

% 三条记录来自两个目标：重复一条、漏记一个，不能因原始条数=目标数而守恒。
duplicate_events = repmat(event_template, 1, 3);
duplicate_events(2).status = 'false_alarm';
duplicate_events(3).station_track_id = 2;
result = compute_t2ta_single_frame_metrics(duplicate_events, packet_template);
s = result.overall;
assert(s.event_count == 3 && s.observed_target_count == 2 && ...
    s.correct_count == 1 && s.wrong_count == 0 && s.unknown_event_count == 1 && ...
    s.log_gap_count == 1 && s.duplicate_event_count == 1 && s.extra_event_count == 0, ...
    '重复组需整体隔离，重复事件和漏记不能相互抵消或任意选择正确/错误判决。');
assert(numel(result.events) == 3 && numel(result.warnings) >= 2);
fallback = compute_t2ta_single_frame_metrics(duplicate_events, struct([]));
assert(fallback.overall.target_count == 2 && fallback.overall.target_count_fallback);

% 不同报文超额/缺口也不得抵消；未知事件同样计入实际记录数。
cross_packets = repmat(one_packet, 1, 2);
cross_packets(2).packet_sequence = 2;
cross_events = repmat(event_template, 1, 2);
cross_events(2).station_track_id = 2;
cross_events(2).status = 'unrecognized';
result = compute_t2ta_single_frame_metrics(cross_events, cross_packets);
assert(result.overall.target_count == 2 && result.overall.event_count == 2 && ...
    result.overall.extra_event_count == 1 && result.overall.log_gap_count == 1 && ...
    result.overall.unknown_event_count == 1);

% 旧日志可用ground_id查重；没有合法身份时保留记录，但必须声明无法核验重复。
old_events = rmfield(duplicate_events, 'station_track_id');
old_events(3).ground_id = 2;
result = compute_t2ta_single_frame_metrics(old_events, packet_template);
assert(result.overall.duplicate_event_count == 1);
no_id_event = rmfield(event_template, {'station_track_id', 'ground_id'});
result = compute_t2ta_single_frame_metrics(no_id_event, one_packet);
assert(result.overall.correct_count == 1 && any(contains(string(result.warnings), '本站批号')));

% 空数据、空包、零分母必须为N/A语义；没有微观记录不自动等价于正确拒绝。
empty = compute_t2ta_single_frame_metrics(struct([]), struct([]));
assert(empty.overall.target_count == 0 && isnan(empty.overall.correct_rejection_pct) && ...
    isempty(empty.time_summaries));
one_packet.track_count = 0;
zero = compute_t2ta_single_frame_metrics(event_template, one_packet);
assert(isnan(zero.overall.correct_pct) && isnan(zero.overall.missed_association_pct) && ...
    zero.overall.extra_event_count == 1);
gap = compute_t2ta_single_frame_metrics(struct([]), packet_template);
assert(gap.overall.log_gap_count == 3 && gap.overall.classified_count == 0 && ...
    gap.overall.unknown_event_count == 0);

fprintf('TEST_COMPUTE_T2TA_SINGLE_FRAME_METRICS_OK\n');
end
