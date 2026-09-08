function test_system_fusion_stage_f_platform_blind_handover()
% TEST_SYSTEM_FUSION_STAGE_F_PLATFORM_BLIND_HANDOVER 验证接管、影子维护与恢复。
%
% =========================================================================
% 一、测试目的
% =========================================================================
% 本测试是多数据链重构阶段F的专项回归入口，覆盖三个相互独立但共同构成
% 正式交付边界的能力：
%
%   1. 在线完整时序：地面数据链先建立blind_track_id=20000；平台航迹出现
%      后，第一次M/N候选不能提前抑制盲区输出，第二次确认后才正式接管；
%      平台航迹消失时，盲区目标必须以原ID恢复，不能重新分配20001；平台
%      再次出现并重新确认时，同一个盲区ID可以再次进入影子维护状态；
%   2. 所有权冲突：只有同一复合成员在盲区账本和平台账本中都confirmed才
%      形成支持；多平台冲突不允许用较小平台ID或真值强制决策；已有所有者
%      仍受支持时必须保持，且冲突必须进入诊断；
%   3. 贡献投影：平台直接确认的同站来源优先；同一复合成员只去重不覆盖，
%      同站不同批号记录冲突并跳过，其他站的盲区确认原始报告可以补充到平台。
%
% =========================================================================
% 二、关键验收原则
% =========================================================================
% 测试明确禁止以target_id_true参与在线决策；运动状态不执行CI或平均；属性
% 保持逐站原样列举；正式地面批号始终是station_track_id。在线场景在MATLAB
% tempname目录运行，防止run_system_fusion的兼容日志覆盖工程results。

project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(fullfile(project_root, 'ground_truth')), '-begin');
addpath(fullfile(project_root, 'fusion'), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
mkdir(fullfile(test_directory, 'results'));
cleanup = onCleanup(@() cleanup_test_directory( ...
    original_directory, test_directory));
cd(test_directory);

assert_integrated_handover_shadow_and_recovery();
assert_confirmed_join_and_multi_platform_conflict();
assert_projection_deduplication_and_same_station_priority();

clear run_system_fusion
fprintf('TEST_SYSTEM_FUSION_STAGE_F_PLATFORM_BLIND_HANDOVER_OK\n');
end

function assert_integrated_handover_shadow_and_recovery()
% ASSERT_INTEGRATED_HANDOVER_SHADOW_AND_RECOVERY 验证主流程完整接管生命周期。
%
% 输入/输出：无。函数运行t=0..8的确定性1 Hz、两站零时延场景：
%   - t=0..3：只有两站地面目标，t=3确认并发布盲区ID 20000；
%   - t=4：平台101第一次出现，仅形成平台M/N候选，平台与盲区同时可见；
%   - t=5：平台关系第二次命中并确认，20000被接管后只在内部影子维护；
%   - t=6：平台输入消失，平台账本清理，20000以原ID立即恢复；
%   - t=7：平台再次第一次出现，仍不得提前抑制；
%   - t=8：重新确认后再次接管，handover_count累计为2。
%
% 站1与平台状态一致，可形成直接平台关联；站2故意带2900 m系统偏差，位于
% 平台T2TF门外但仍在盲区跨站门内。因此接管后站2应通过盲区成员传递机制
% 补充给平台，用于验证“一个直接成员证明所有权，其余成员传递贡献”。
clear run_system_fusion
ref_lla = [30, 110, 1000];
station_ids = [1, 2];
sim_config = integrated_stage_f_config(ref_lla, station_ids);
station_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
platform_position = ned_to_ecef([10e3, 0, 0], station_ecef, ref_lla);

outputs = cell(1, 9);
diagnostics = cell(1, 9);
for time_second = 0:8
    sim_config.reset_tracks = time_second == 0;
    if any(time_second == [4, 5, 7, 8])
        platform_tracks = integrated_platform_track( ...
            time_second, platform_position);
    else
        platform_tracks = struct([]);
    end
    reports = integrated_ground_reports(time_second, station_ids);
    [outputs{time_second + 1}, ~, diagnostics{time_second + 1}] = ...
        run_system_fusion(platform_tracks, reports, sim_config);
end

assert(isequal(track_ids(outputs{4}), 20000), ...
    't=3地面目标必须确认并发布唯一blind_track_id=20000。');
assert(isequal(track_ids(outputs{5}), [101, 20000]), ...
    't=4平台只有第一次候选命中时，不得提前抑制盲区20000。');
first_candidate = ownership_by_blind_id(diagnostics{5}, 20000);
assert(~first_candidate.platform_owned && ...
    isempty(first_candidate.supported_platform_ids), ...
    '未确认平台候选不得形成双账本接管支持。');

assert(isequal(track_ids(outputs{6}), 101), ...
    't=5平台关系确认后，盲区20000应只隐藏而不再单独输出。');
first_handover = ownership_by_blind_id(diagnostics{6}, 20000);
assert(first_handover.platform_owned && first_handover.platform_id == 101 && ...
    strcmp(first_handover.event, 'acquired_by_platform') && ...
    first_handover.handover_count == 1, ...
    't=5应由平台101首次正式接管盲区20000。');
platform_at_first_handover = track_by_id(outputs{6}, 101);
assert_platform_has_direct_and_transitive_sources(platform_at_first_handover);
projection = projection_by_blind_id(diagnostics{6}, 20000);
assert(projection.appended_count == 1 && ...
    projection.duplicate_count == 1 && projection.conflict_count == 0, ...
    ['首次接管应去重站1直接成员，并补充站2间接成员；实际' ...
    'appended=%d、duplicate=%d、conflict=%d。'], ...
    projection.appended_count, projection.duplicate_count, ...
    projection.conflict_count);

assert(isequal(track_ids(outputs{7}), 20000), ...
    't=6平台消失后必须立即以原盲区ID 20000恢复输出。');
first_recovery = ownership_by_blind_id(diagnostics{7}, 20000);
assert(~first_recovery.platform_owned && ...
    strcmp(first_recovery.event, 'released_to_blind') && ...
    first_recovery.recovery_count == 1, ...
    '平台确认支持消失时应释放所有权并累计一次恢复。');
assert(~any(track_ids(outputs{7}) == 20001), ...
    '退出平台覆盖后禁止为同一盲区目标重新起批20001。');

assert(isequal(track_ids(outputs{8}), [101, 20000]), ...
    't=7平台重新出现的第一次候选仍不得抑制原盲区ID。');
assert(isequal(track_ids(outputs{9}), 101), ...
    't=8平台重新确认后应再次接管并隐藏盲区20000。');
second_handover = ownership_by_blind_id(diagnostics{9}, 20000);
assert(second_handover.platform_owned && ...
    second_handover.handover_count == 2 && ...
    second_handover.recovery_count == 1, ...
    '同一盲区ID再次接管后，接管/恢复累计计数错误。');
blind_summary = diagnostics{9}.blind_tracks( ...
    [diagnostics{9}.blind_tracks.blind_track_id] == 20000);
assert(isscalar(blind_summary) && blind_summary.platform_owned && ...
    blind_summary.confirmed_member_count == 2 && ...
    blind_summary.platform_id == 101, ...
    '接管期间盲区20000必须继续保留两个确认成员并作为影子航迹维护。');
end

function assert_confirmed_join_and_multi_platform_conflict()
% ASSERT_CONFIRMED_JOIN_AND_MULTI_PLATFORM_CONFLICT 验证所有权状态机证据边界。
%
% 输入/输出：无。函数使用最小字段账本直接调用所有权结算器，避免平台/地面
% 运动关联细节掩盖状态机语义。盲区20000拥有站1批号8和站2批号9两个确认
% 成员；平台候选未确认时无权接管；两个确认成员分别支持平台101/102时应
% 保守保持blind；唯一支持101时接管；随后102也获得支持时保持已有101并
% 报告冲突；最后支持全部消失时恢复同一ID。
blind_track = struct('id', 20000);
blind_ledger = [blind_ledger_entry(1, 8, 20000, true); ...
    blind_ledger_entry(2, 9, 20000, true)];

candidate_platform = platform_ledger_entry(1, 8, 101, false);
[tracks, diagnostic] = update_platform_blind_handover( ...
    blind_track, blind_ledger, candidate_platform, 1);
assert(~tracks.platform_owned && strcmp(tracks.ownership_status, 'blind') && ...
    isempty(diagnostic.supported_platform_ids), ...
    '平台账本未确认候选不得触发platform_owned。');

conflicting_platforms = [platform_ledger_entry(1, 8, 101, true); ...
    platform_ledger_entry(2, 9, 102, true)];
[tracks, diagnostic] = update_platform_blind_handover( ...
    tracks, blind_ledger, conflicting_platforms, 2);
assert(~tracks.platform_owned && strcmp(tracks.ownership_status, 'conflict') && ...
    diagnostic.conflict && strcmp(diagnostic.event, 'conflict_no_handover'), ...
    '无现有所有者时遇到多平台正式支持，应保守不接管并报告冲突。');

only_platform_101 = platform_ledger_entry(1, 8, 101, true);
[tracks, diagnostic] = update_platform_blind_handover( ...
    tracks, blind_ledger, only_platform_101, 3);
assert(tracks.platform_owned && tracks.platform_id == 101 && ...
    strcmp(diagnostic.event, 'acquired_by_platform'), ...
    '唯一双账本确认支持应使平台101正式接管。');

[tracks, diagnostic] = update_platform_blind_handover( ...
    tracks, blind_ledger, conflicting_platforms, 4);
assert(tracks.platform_owned && tracks.platform_id == 101 && ...
    strcmp(tracks.ownership_status, 'conflict') && ...
    strcmp(diagnostic.event, 'conflict_hold_owner'), ...
    '当前所有者101仍受支持时，多平台冲突不得导致所有权抖动切换。');

[tracks, diagnostic] = update_platform_blind_handover( ...
    tracks, blind_ledger, repmat(platform_ledger_entry(0, 0, 0, false), ...
    0, 1), 5);
assert(~tracks.platform_owned && tracks.id == 20000 && ...
    tracks.recovery_count == 1 && ...
    strcmp(diagnostic.event, 'released_to_blind'), ...
    '确认平台支持全部消失时必须释放到原盲区ID并累计恢复。');
end

function assert_projection_deduplication_and_same_station_priority()
% ASSERT_PROJECTION_DEDUPLICATION_AND_SAME_STATION_PRIORITY 验证投影冲突规则。
%
% 输入/输出：无。第一组输入让平台101直接拥有站1批号8，盲区20000同时报告
% 同一成员和站2批号9；预期站1只计一次重复，站2被追加。第二组把盲区中的
% 站1批号改为18；预期阶段D直接站1批号8保持不变，批号18被跳过并记录同站
% 冲突。两组均断言平台运动状态、source与sensor_attrs不被改写。
direct_report = attribute_report(1, 8, 1, 21);
indirect_report = attribute_report(2, 9, 1, 22);
platform = projection_platform_track(direct_report);
blind = struct('id', 20000, 'platform_owned', true, ...
    'platform_id', 101, ...
    'datalink_attribute_reports', [direct_report; indirect_report]);

[projected, diagnostic] = apply_platform_owned_blind_contributions( ...
    platform, blind);
assert(diagnostic.appended_count == 1 && diagnostic.duplicate_count == 1 && ...
    diagnostic.conflict_count == 0, ...
    '同一复合成员应去重，另一站确认成员应成功追加。');
assert(isequal([projected.datalink_attribute_reports.station_id], [1, 2]) && ...
    isequal([projected.datalink_attribute_reports.station_track_id], [8, 9]), ...
    '投影后的逐站报告复合身份错误。');
assert_projection_preserves_platform_authority(projected, platform);

conflicting_report = attribute_report(1, 18, 2, 31);
blind.datalink_attribute_reports = [conflicting_report; indirect_report];
[projected, diagnostic] = apply_platform_owned_blind_contributions( ...
    platform, blind);
station_one = projected.datalink_attribute_reports( ...
    [projected.datalink_attribute_reports.station_id] == 1);
assert(isscalar(station_one) && station_one.station_track_id == 8 && ...
    diagnostic.conflict_count == 1 && ...
    isequal(diagnostic.conflict_station_ids, 1) && ...
    diagnostic.appended_count == 1, ...
    '同站不同批号冲突时必须保持平台直接批号8并跳过间接批号18。');
assert_projection_preserves_platform_authority(projected, platform);
end

function config = integrated_stage_f_config(ref_lla, station_ids)
% INTEGRATED_STAGE_F_CONFIG 构造阶段F两站1 Hz、零时延集成配置。
%
% 输入WGS-84参考点和站号数组；输出dt=1s的最小sim_config。平台与盲区关联
% 均采用2/3窗口；盲区6维门限放宽为200，使站2的2900 m偏差可与站1进入同一
% 盲区目标，而平台关联继续使用主体程序正式卡方门限。
radars = repmat(struct('id', 0, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 0)), 1, numel(station_ids));
for index = 1:numel(station_ids)
    radars(index).id = station_ids(index);
end
config = struct('dt', 1, 'ref_lla', ref_lla, 'reset_tracks', true, ...
    'ground_radars', radars, 'system_fusion', struct( ...
    'datalink_interval_s', 1, 'default_datalink_latency_s', 0, ...
    'ground_track_reporting', permissive_reporting_options(), ...
    'platform_assoc', struct('window_m', 2, 'window_n', 3, ...
    'timeout_s', 5), ...
    'blind_assoc', struct('window_m', 2, 'window_n', 3, ...
    'gate_threshold_6d', 200, 'member_timeout_s', 5, ...
    'track_delete_timeout_s', 10), ...
    'blind_state', struct('mode', 'best_source', ...
    'switch_confirm_count', 2, 'switch_score_margin', 0.10)));
end

function options = permissive_reporting_options()
% PERMISSIVE_REPORTING_OPTIONS 隔离阶段F接管测试与生产站级预热策略。
%
% 输出options保证短时集成场景仍能形成平台和盲区双账本证据，使测试专注于
% 所有权接管、影子维护、恢复和贡献投影。
options = struct('min_warmup_s', 0);
end

function reports = integrated_ground_reports(time_second, station_ids)
% INTEGRATED_GROUND_REPORTS 构造一条直连和一条仅盲区兼容的站级量测。
%
% 输入当前采样时刻(s)及站号[1,2]；输出两站地面雷达报告。站1距离10 km，
% 与平台状态一致；站2距离12.9 km，使其平台T2TF被拒但盲区门内兼容。两站
% target_id_true相同只用于输出诊断，算法不读取该字段完成关联。
template = struct('sensor_id', 0, 'sensor_type', 'ground_radar', ...
    'time', time_second, 'updated', true, 'n_detections', 1, ...
    'detections', struct([]));
reports = repmat(template, 1, numel(station_ids));
for index = 1:numel(station_ids)
    station_id = station_ids(index);
    range_m = 10e3 + (station_id - 1) * 2.9e3;
    reports(index).sensor_id = station_id;
    reports(index).detections = struct( ...
        'meas_type', 'range_az_el_rdot', ...
        'meas_value', [range_m, 0, 0, 0], ...
        'meas_cov', diag([30, 0.2 * pi / 180, ...
        0.2 * pi / 180, 3].^2), ...
        'local_track_id', 5000 + station_id, ...
        'target_id_true', 77, ...
        'attributes', struct('rcs', 20 + station_id, ...
        'type', station_id, 'friendfoe', station_id, ...
        'military', 1 + mod(station_id, 2), 'interClass', 1));
end
end

function track = integrated_platform_track(time_second, position_ecef)
% INTEGRATED_PLATFORM_TRACK 构造阶段F接管场景中的平台航迹101。
%
% 输入当前时刻(s)和1×3 ECEF位置(m)；输出带一条机载批号绑定的确认平台
% 航迹。平台协方差故意小于数据链协方差，使站2的1000 m偏差落在平台门外；
% sensor_attrs中的platform_marker用于确认体系层没有越权写入地面属性。
binding = struct('sensor_id', 1, 'sensor_name', 'radar', ...
    'sensor_batch_id', 17, 'platform_fusion_batch_id', 101, ...
    'last_association_time', time_second, ...
    'association_count', 9);
track = struct('id', 101, 'time', time_second, ...
    'pos_ecef', position_ecef, 'vel_ecef', [0, 0, 0], ...
    'cov', diag([100, 100, 100, 20, 20, 20].^2), ...
    'status', 'confirmed', 'source', 'radar', ...
    'contributing_sources', {{'radar'}}, ...
    'sensor_attrs', struct('platform_marker', 9876), ...
    'sensor_batch_bindings', binding, 'target_id_true', 77);
end

function assert_platform_has_direct_and_transitive_sources(track)
% ASSERT_PLATFORM_HAS_DIRECT_AND_TRANSITIVE_SOURCES 校验接管后的平台贡献集合。
%
% 输入平台101的最终system_track；输出为空。期望保留机载sensor_id=1，并同时
% 发布站1直接和站2间接的sensor_id=7/8、本站批号1、来源字符串及原始RCS。
bindings = track.sensor_batch_bindings;
assert(isequal(sort([bindings.sensor_id]), [1, 7, 8]), ...
    '接管平台应同时保留机载、站1直接和站2间接批号绑定。');
ground_bindings = bindings([bindings.sensor_id] >= 7);
assert(all([ground_bindings.sensor_batch_id] == 1), ...
    '阶段F地面绑定必须继续发布各站station_track_id，而不是20000+盲区ID。');
assert(all([ground_bindings.platform_fusion_batch_id] == track.id), ...
    '阶段F直接及间接地面绑定都必须指向接管平台航迹。');
assert(sum(strcmp(track.contributing_sources, 'GR1_datalink_1')) == 1 && ...
    sum(strcmp(track.contributing_sources, 'GR2_datalink_1')) == 1, ...
    '平台贡献来源必须同时列出站1直接来源和站2盲区传递来源。');
reports = track.datalink_attribute_reports;
assert(isequal([reports.station_id], [1, 2]) && ...
    isequal([reports.rcs], [21, 22]), ...
    '平台逐站属性必须原样保留站1/站2报告，不能投票或平均。');
assert(isequal(track.sensor_attrs, struct('platform_marker', 9876)), ...
    '阶段F贡献投影不得改写平台sensor_attrs。');
end

function ids = track_ids(tracks)
% TRACK_IDS 返回体系输出按数值升序排列的航迹ID行向量。
%
% 输入可为空的system_tracks；输出稳定数值行向量。排序只服务断言显示集合，
% 不要求主程序平台与盲区拼接顺序之外的额外内部顺序。
if isempty(tracks)
    ids = zeros(1, 0);
else
    ids = sort([tracks.id]);
end
end

function track = track_by_id(tracks, track_id)
% TRACK_BY_ID 从体系输出中取得指定ID的唯一航迹。
%
% 输入system_tracks及期望ID；输出1×1航迹。不存在或重影时立即断言失败。
indices = find([tracks.id] == track_id);
assert(isscalar(indices), '体系输出中航迹%d的数量不是1。', track_id);
track = tracks(indices);
end

function item = ownership_by_blind_id(diagnostics, blind_track_id)
% OWNERSHIP_BY_BLIND_ID 提取第三输出中的唯一阶段F所有权诊断。
%
% 输入run_system_fusion第三输出和盲区ID；输出对应1×1ownership记录。函数
% 同时验证正式诊断接口存在，防止测试误读内部persistent状态。
assert(isfield(diagnostics, 'platform_blind_handover') && ...
    isfield(diagnostics.platform_blind_handover, 'ownership'), ...
    '第三输出缺少阶段F platform_blind_handover.ownership接口。');
items = diagnostics.platform_blind_handover.ownership;
item = items([items.blind_track_id] == blind_track_id);
assert(isscalar(item), '盲区%d的所有权诊断数量不是1。', blind_track_id);
end

function item = projection_by_blind_id(diagnostics, blind_track_id)
% PROJECTION_BY_BLIND_ID 提取第三输出中的唯一阶段F贡献投影诊断。
%
% 输入run_system_fusion第三输出和盲区ID；输出对应1×1projection记录。仅被
% platform_owned接管的盲区航迹应产生该记录。
items = diagnostics.platform_blind_handover.projection;
item = items([items.blind_track_id] == blind_track_id);
assert(isscalar(item), '盲区%d的贡献投影诊断数量不是1。', blind_track_id);
end

function entry = blind_ledger_entry(station_id, station_track_id, ...
        blind_track_id, confirmed)
% BLIND_LEDGER_ENTRY 构造所有权单元测试所需的最小盲区账本记录。
%
% 输入站号、本站批号、盲区体系ID和确认标志；输出字段恰好覆盖阶段F连接
% 所需身份。窗口与运动状态不参与所有权结算，因此不在最小夹具中伪造。
entry = struct('station_id', station_id, ...
    'station_track_id', station_track_id, ...
    'blind_track_id', blind_track_id, 'confirmed', logical(confirmed));
end

function entry = platform_ledger_entry(station_id, station_track_id, ...
        platform_id, confirmed)
% PLATFORM_LEDGER_ENTRY 构造所有权单元测试所需的最小平台账本记录。
%
% 输入站号、本站批号、平台ID和确认标志；输出只含双账本连接必需字段。
entry = struct('station_id', station_id, ...
    'station_track_id', station_track_id, ...
    'platform_id', platform_id, 'confirmed', logical(confirmed));
end

function report = attribute_report(station_id, station_track_id, ...
        association_count, rcs)
% ATTRIBUTE_REPORT 构造正式11字段逐站原始属性报告。
%
% 输入站号、本站批号、累计关联次数和RCS；输出与system_tracks接口同构的
% 1×1报告。类型、敌我和军民属性采用可追踪原值，投影器不得修改这些字段。
report = struct('station_id', station_id, ...
    'station_name', sprintf('ground%d', station_id), ...
    'station_track_id', station_track_id, ...
    'source', sprintf('GR%d_datalink_%d', station_id, station_track_id), ...
    'sample_time', 10 + station_id, 'last_rx_time', 11 + station_id, ...
    'association_count', association_count, 'rcs', rcs, ...
    'type_code', 100 + station_id, 'friendfoe', 200 + station_id, ...
    'military', 1 + mod(station_id, 2));
end

function track = projection_platform_track(direct_report)
% PROJECTION_PLATFORM_TRACK 构造带一个直接地面贡献的平台投影测试航迹。
%
% 输入站1直接属性报告；输出平台101。结构包含运动状态、平台属性、机载及
% 站1地面绑定，便于验证投影仅追加接口字段而不改变平台权威字段。
onboard = struct('sensor_id', 1, 'sensor_name', 'radar', ...
    'sensor_batch_id', 17, 'platform_fusion_batch_id', 101, ...
    'last_association_time', 1, ...
    'association_count', 9);
ground = struct('sensor_id', 6 + direct_report.station_id, ...
    'sensor_name', direct_report.station_name, ...
    'sensor_batch_id', direct_report.station_track_id, ...
    'platform_fusion_batch_id', 101, ...
    'last_association_time', direct_report.sample_time, ...
    'association_count', direct_report.association_count);
track = struct('id', 101, 'time', 20, 'pos_ecef', [1, 2, 3], ...
    'vel_ecef', [4, 5, 6], 'cov', diag(1:6), ...
    'status', 'confirmed', 'source', 'radar+eoir', ...
    'contributing_sources', {{'radar+eoir'; direct_report.source}}, ...
    'sensor_attrs', struct('platform_marker', 1234), ...
    'sensor_batch_bindings', [onboard; ground], ...
    'datalink_attribute_reports', direct_report, 'target_id_true', 7);
end

function assert_projection_preserves_platform_authority(actual, expected)
% ASSERT_PROJECTION_PRESERVES_PLATFORM_AUTHORITY 校验投影不越权修改平台状态。
%
% 输入投影后的平台航迹及投影前夹具；输出为空。平台ID、时标、运动状态、
% 协方差、状态、主source、sensor_attrs和真值评估探针必须逐值保持。
fields = {'id', 'time', 'pos_ecef', 'vel_ecef', 'cov', 'status', ...
    'source', 'sensor_attrs', 'target_id_true'};
for field_index = 1:numel(fields)
    field_name = fields{field_index};
    assert(isequal(actual.(field_name), expected.(field_name)), ...
        '贡献投影越权修改了平台字段%s。', field_name);
end
end

function cleanup_test_directory(original_directory, test_directory)
% CLEANUP_TEST_DIRECTORY 恢复工作目录并删除本测试创建的临时目录。
%
% 输入测试前工作目录和tempname生成的专用目录；输出为空。函数先清理
% run_system_fusion persistent状态并恢复工作目录，只在目标目录仍存在时删除
% 该明确临时路径，不接触工程track/results或其他用户文件。
clear run_system_fusion
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
