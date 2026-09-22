function test_compute_t2ta_multistation_metrics()
% TEST_COMPUTE_T2TA_MULTISTATION_METRICS 验证阶段G多站统计的复合身份与分母口径。
%
% 职责：
%   用四个雷达站刻意复用同一station_track_id的合成事件，验证统计核心不会
%   把不同站的批号1合并；同时覆盖确认正确、确认错联、正确拒绝、系统污染、
%   系统碎片和连续错误事件段六类正式口径，并验证旧调用方即使请求5 s窗口，
%   正式统计仍固定使用1 s且生成四份独立分站时间趋势。
%   另覆盖五类业务合计、待确认两类合并、信息不足隔离、历史确认优先及重新
%   建立、未知存在标志和空数据；不把本帧候选真值用于填补生效平台未知真值。
%   额外核验正确关联率的原始整数分子及各层累计，排除不应关联或存在性未知的
%   确认正确事件，保证界面分式计数和百分比使用同一范围。
%
% 输入：
%   无。测试自行构造schema v3事件和元数据。
%
% 输出：
%   无。任一口径不满足即通过assert抛错；全部通过时打印稳定完成标志。
%
% 测试边界：
%   本测试只调用纯离线统计函数，不创建图窗、不写生产results目录，也不调用
%   在线run_system_fusion，因此失败可定位为统计或schema解释问题。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(project_root, 'evaluation'), '-begin');

template = struct( ...
    'time', 10, 'arrival_time', 10, 'sample_time', 9, ...
    'station_id', 1, 'station_track_id', 1, 'ground_id', 1, ...
    'packet_sequence', 10, 'true_id', 7, ...
    'platform_id', 101, 'platform_true_id', 7, ...
    'effective_platform_id', 101, 'effective_platform_true_id', 7, ...
    'status', 'correct', 'association_stage', 'platform', ...
    'assignment_method', 'confirmed_direct', ...
    'association_confirmed', true, ...
    'effective_association_confirmed', true, ...
    'expected_platform_present', true, ...
    'decision_outcome', 'confirmed_correct');
logs = repmat(template, 1, 5);

% GR1、GR2同时正确融合到平台101；两站均使用本站批号1。
logs(1).station_id = 1;
logs(2).station_id = 2;

% GR3同一物理目标确认错联到真值8的平台102，形成系统污染。
logs(3).station_id = 3;
logs(3).platform_id = 102;
logs(3).platform_true_id = 8;
logs(3).effective_platform_id = 102;
logs(3).effective_platform_true_id = 8;
logs(3).status = 'false_alarm';
logs(3).decision_outcome = 'confirmed_wrong';

% GR4对另一个、当前不存在平台对应物的目标执行正确拒绝；这是负关联机会。
logs(4).station_id = 4;
logs(4).true_id = 8;
logs(4).platform_id = -1;
logs(4).platform_true_id = -1;
logs(4).effective_platform_id = -1;
logs(4).effective_platform_true_id = -1;
logs(4).status = 'rejected';
logs(4).association_confirmed = false;
logs(4).effective_association_confirmed = false;
logs(4).expected_platform_present = false;
logs(4).decision_outcome = 'correct_rejection';

% GR4对T7确认正确但落在平台103，和GR1/GR2的平台101构成跨站碎片。
logs(5).station_id = 4;
logs(5).platform_id = 103;
logs(5).effective_platform_id = 103;

meta = struct('schema_version', 3, 'window_m', 2, 'window_n', 3, ...
    'station_ids', 1:4, 'station_datalink_interval_s', ones(1, 4));
metrics = compute_t2ta_multistation_metrics(logs, meta, ...
    struct('time_bin_s', 5, 'time_basis', 'arrival'));

assert(metrics.schema_version == 2 && metrics.options.time_bin_s == 1, ...
    '正式统计schema必须固定使用1 s；兼容time_bin_s输入不得改变口径。');
assert(numel(metrics.events) == 5 && ...
    numel(unique([metrics.events.station_id])) == 4, ...
    '同一批号在四个站内必须保留为四个复合身份成员。');
assert(numel(metrics.station_summaries) == 4 && ...
    isequal([metrics.station_summaries.identity], 1:4), ...
    '分站摘要必须按真实站号稳定升序输出。');
assert(numel(metrics.station_time_bins) == 4 && ...
    isequal([metrics.station_time_bins.station_id], 1:4), ...
    '必须为四个真实雷达站分别生成稳定升序的时间趋势接口。');
station_cumulative = [metrics.station_time_bins.summary];
assert(isequal([station_cumulative.identity], 1:4) && ...
    isequal([station_cumulative.total_events], [1 1 1 2]), ...
    '分站时间趋势的累计摘要不得跨站混合同号航迹。');
for station_index = 1:numel(metrics.station_time_bins)
    station_bins = metrics.station_time_bins(station_index).time_bins;
    assert(numel(station_bins) == 1 && ...
        abs(station_bins(1).end_time - station_bins(1).start_time - 1) < 1e-12, ...
        '每个站的正式时间分箱宽度都必须严格为1 s。');
end
assert(metrics.overall.confirmed_correct == 3 && ...
    metrics.overall.positive_confirmed_correct == 3 && ...
    metrics.overall.confirmed_wrong == 1 && ...
    metrics.overall.correct_rejection == 1, ...
    '总体互斥事件计数错误。');
assert(abs(metrics.overall.confirmed_precision_pct - 75) < 1e-12 && ...
    abs(metrics.overall.end_to_end_correct_pct - 75) < 1e-12 && ...
    abs(metrics.overall.positive_confirmed_wrong_pct - 25) < 1e-12 && ...
    metrics.overall.positive_confirmed_wrong == 1 && ...
    metrics.overall.negative_confirmed_wrong == 0 && ...
    metrics.overall.confirmed_wrong_pct == ...
        metrics.overall.positive_confirmed_wrong_pct && ...
    abs(metrics.overall.correct_rejection_pct - 100) < 1e-12, ...
    '确认精度、端到端率、正机会错联率或正确拒绝率分母口径错误。');
assert(metrics.system_target_time.contaminated_count == 1 && ...
    metrics.system_target_time.fragmented_count == 1, ...
    '同一目标同一采样时刻应同时识别系统污染和平台碎片。');
assert(numel(metrics.error_episodes) == 1 && ...
    metrics.error_episodes(1).station_id == 3 && ...
    metrics.error_episodes(1).station_track_id == 1, ...
    '确认错联事件段必须保留发生错误的复合地面身份。');

% 旧单站日志缺少多站字段时必须明确降级到GR1，而不能猜测source或报文文本。
legacy = rmfield(logs(1), {'arrival_time', 'station_id', ...
    'station_track_id', 'packet_sequence', 'effective_platform_id', ...
    'effective_platform_true_id', 'effective_association_confirmed', ...
    'expected_platform_present', 'decision_outcome'});
legacy_metrics = compute_t2ta_multistation_metrics(legacy, struct(), struct());
assert(legacy_metrics.events.station_id == 1 && ...
    legacy_metrics.events.station_track_id == legacy.ground_id && ...
    ~isempty(legacy_metrics.warnings), ...
    '旧单站日志应按GR1与ground_id明确降级并给出提示。');
assert(legacy_metrics.overall.unknown_opportunities == 1 && ...
    legacy_metrics.overall.positive_opportunities == 0 && ...
    legacy_metrics.overall.negative_opportunities == 0 && ...
    isnan(legacy_metrics.overall.end_to_end_correct_pct), ...
    '旧日志存在性未知时不能假定全部是正机会，应保留条件指标不可评价语义。');
assert(legacy_metrics.overall.confirmed_correct == 1 && ...
    legacy_metrics.overall.positive_confirmed_correct == 0);

% 已生效的确认关系仍可正确，但历史平台存在标志为false/未知时不进入该条件分子。
numerator_logs = repmat(template, 1, 3);
numerator_logs(2).expected_platform_present = false;
numerator_logs(3).expected_platform_present = NaN;
numerator_metrics = compute_t2ta_multistation_metrics(numerator_logs, meta);
assert(numerator_metrics.overall.confirmed_correct == 3 && ...
    numerator_metrics.overall.positive_confirmed_correct == 1 && ...
    numerator_metrics.overall.positive_opportunities == 1 && ...
    numerator_metrics.overall.end_to_end_correct_pct == 100, ...
    '分式必须保留应关联范围中的整数分子，不能用全部确认正确数代替。');

% 八个细分类别映射为五个业务类别及不可评价，各目标每次只计入一类。
category_logs = repmat(template, 1, 8);
for index = 1:8
    category_logs(index).station_track_id = index;
    category_logs(index).ground_id = index;
    category_logs(index).station_id = 2 + 3 * mod(index, 2);
end
category_logs(2).status = 'false_alarm';
category_logs(2).platform_true_id = 8;
category_logs(2).effective_platform_true_id = 8;
category_logs(2).decision_outcome = 'confirmed_wrong';
for index = 3:6
    category_logs(index).effective_association_confirmed = false;
    category_logs(index).association_confirmed = false;
    category_logs(index).effective_platform_id = -1;
    category_logs(index).effective_platform_true_id = -1;
end
category_logs(3).decision_outcome = 'establishing_correct';
category_logs(4).status = 'false_alarm';
category_logs(4).platform_true_id = 8;
category_logs(4).decision_outcome = 'establishing_wrong';
for index = 5:6
    category_logs(index).status = 'rejected';
    category_logs(index).platform_id = -1;
    category_logs(index).platform_true_id = -1;
end
category_logs(5).expected_platform_present = false;
category_logs(5).decision_outcome = 'correct_rejection';
category_logs(6).decision_outcome = 'rejected_expected';
category_logs(7).effective_platform_true_id = -1;
category_logs(7).decision_outcome = 'confirmed_unknown';
category_logs(8).effective_association_confirmed = false;
category_logs(8).status = 'unrecognized';
category_logs(8).decision_outcome = 'unevaluable';
five = compute_t2ta_multistation_metrics(category_logs, meta);
s = five.overall;
assert(isequal([s.confirmed_correct, s.confirmed_wrong, s.undetermined, ...
    s.correct_rejection, s.rejected_expected, s.unevaluable_total], [1 1 2 1 1 2]));
assert(s.total_events == 8 && s.evaluable_events == 6 && ...
    s.establishing_correct == 1 && s.establishing_wrong == 1 && ...
    s.confirmed_unknown == 1 && s.unevaluable == 1 && isempty(five.warnings), ...
    '未确定只合并待确认两类，不能吞并未知信息或丢失细分依据。');
assert(isequal([five.station_summaries.identity], [2 5]));
fields = {'total_events', 'confirmed_correct', 'positive_confirmed_correct', ...
    'confirmed_wrong', 'undetermined', ...
    'correct_rejection', 'rejected_expected', 'unevaluable_total'};
bin_summaries = [five.time_bins.summary];
packet_summaries = [five.packet_summaries.summary];
for index = 1:numel(fields)
    name = fields{index};
    assert(sum([five.station_summaries.(name)]) == s.(name) && ...
        sum([packet_summaries.(name)]) == s.(name) && ...
        sum([bin_summaries.(name)]) == s.(name), '逐站、逐包和1 s分箱计数不守恒。');
end

% 本帧未分配但旧确认仍生效：必须按生效平台真值评价，而非直接算拒绝。
retained = template;
retained.status = 'rejected';
retained.platform_id = -1;
retained.platform_true_id = -1;
retained.decision_outcome = 'correct_rejection'; % 故意遗留错误标签，检验字段优先。
retained_metrics = compute_t2ta_multistation_metrics(retained, meta);
assert(retained_metrics.overall.confirmed_correct == 1 && ...
    retained_metrics.overall.correct_rejection == 0 && ~isempty(retained_metrics.warnings));
retained.effective_platform_true_id = 8;
retained_metrics = compute_t2ta_multistation_metrics(retained, meta);
assert(retained_metrics.overall.confirmed_wrong == 1);

% 生效平台明确未知时，即使当前候选和最近历史都已知，也不得借用它们的真值。
unknown = template;
unknown.arrival_time = 11;
unknown.packet_sequence = 11;
unknown.effective_platform_true_id = -1;
unknown.decision_outcome = 'confirmed_unknown';
unknown_metrics = compute_t2ta_multistation_metrics([template unknown], meta);
assert(unknown_metrics.overall.confirmed_correct == 1 && ...
    unknown_metrics.overall.unevaluable_total == 1 && unknown_metrics.overall.undetermined == 0);
unknown.true_id = -1;
unknown.effective_platform_true_id = 7;
unknown_metrics = compute_t2ta_multistation_metrics(unknown, meta);
assert(unknown_metrics.overall.confirmed_unknown == 1 && ...
    unknown_metrics.overall.confirmed_wrong == 0, '本目标真值未知不能当作确认错联。');
different_binding = rmfield(template, 'effective_platform_true_id');
different_binding.effective_platform_id = 202;
different_metrics = compute_t2ta_multistation_metrics(different_binding, meta);
assert(different_metrics.overall.confirmed_unknown == 1, ...
    '旧日志缺生效真值且绑定不同平台时，不得借用当前候选平台的已知真值。');

% 重新建立时effective=false优先于旧确认字段、命中数和旧decision_outcome。
rebuilding = template;
rebuilding.effective_association_confirmed = false;
rebuilding.window_hits = 3;
rebuilding_metrics = compute_t2ta_multistation_metrics(rebuilding, meta);
assert(rebuilding_metrics.overall.undetermined == 1 && ...
    rebuilding_metrics.overall.confirmed_correct == 0);

% 未分配的存在标志缺失/非法时不可评价，不默认为漏关联或正确拒绝。
invalid_flags = {[], NaN, Inf, -1, 2, 'false', "true", [false true], 1i};
invalid = category_logs(6);
for index = 1:numel(invalid_flags)
    invalid.expected_platform_present = invalid_flags{index};
    result = compute_t2ta_multistation_metrics(invalid, meta);
    assert(result.overall.unevaluable_total == 1 && result.overall.undetermined == 0 && ...
        result.overall.rejected_expected == 0 && result.overall.correct_rejection == 0 && ...
        result.overall.unknown_opportunities == 1 && ...
        isnan(result.overall.end_to_end_correct_pct) && ~isempty(result.warnings));
end
result = compute_t2ta_multistation_metrics(rmfield(invalid, 'expected_platform_present'), meta);
assert(result.overall.unevaluable_total == 1 && result.overall.negative_opportunities == 0);
for flag = [0 1]
    invalid.expected_platform_present = flag;
    result = compute_t2ta_multistation_metrics(invalid, meta);
    assert(result.overall.rejected_expected == flag && result.overall.correct_rejection == 1 - flag);
end
empty = compute_t2ta_multistation_metrics(struct([]), meta);
assert(empty.overall.total_events == 0 && empty.overall.undetermined == 0 && ...
    isnan(empty.overall.confirmed_precision_pct) && isempty(empty.station_time_bins));

fprintf('TEST_COMPUTE_T2TA_MULTISTATION_METRICS_OK\n');
end
