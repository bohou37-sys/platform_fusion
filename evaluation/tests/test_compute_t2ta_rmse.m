function test_compute_t2ta_rmse()
% TEST_COMPUTE_T2TA_RMSE 验证采样时刻历史关联状态的精确 RMSE 口径。
%
% 职责：
%   验证RMSE只纳入目标—站级“纯净确认正确帧”、按sample_time插值真值、
%   按复合地面身份和平台ID分段，并按雷达站输出独立摘要。纯净帧要求同一
%   报文内恰有一条确认正确事件且没有并存错联；测试同时覆盖平台航迹中断、
%   单帧段保留、正式最终结算字段以及旧schema安全降级。
%
% 输入/输出：
%   无。函数构造确定性的ECEF直线真值与事件，断言失败即抛错，成功时打印
%   TEST_COMPUTE_T2TA_RMSE_OK。所有距离单位为m，时间单位为s。
%
% 隔离边界：
%   本测试不创建图窗、不写结果文件，也不调用在线关联模块。

projectRoot = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(projectRoot, 'evaluation'), '-begin');

groundTruth = struct();
groundTruth.target_info = struct('id', 7);
groundTruth.target_traj = struct( ...
    'time', [0, 16, 24, 32], ...
    'pos_ecef', [0, 160, 240, 320; ...
                 0,   0,   0,   0; ...
                 0,   0,   0,   0]);

eventTemplate = struct( ...
    'time', NaN, ...
    'arrival_time', NaN, ...
    'sample_time', NaN, ...
    'true_id', 7, ...
    'station_id', 1, ...
    'station_track_id', 201, ...
    'ground_id', 201, ...
    'platform_id', 101, ...
    'status', 'correct', ...
    'association_confirmed', false, ...
    'platform_assoc_pos_ecef', [NaN NaN NaN]);
logs = repmat(eventTemplate, 1, 4);

% 启动期事件：即使位置有效，也不能进入确认 RMSE。
logs(1).time = 20;
logs(1).arrival_time = 20;
logs(1).sample_time = 12;
logs(1).platform_assoc_pos_ecef = [999, 999, 999];

% 真值在 t=20s 由相邻点插值得到 [200,0,0]，误差为 [3,4,0] => 5m。
logs(2).time = 28;
logs(2).arrival_time = 28;
logs(2).sample_time = 20;
logs(2).association_confirmed = true;
logs(2).platform_assoc_pos_ecef = [203, 4, 0];

% 真值在 t=28s 插值得到 [280,0,0]，误差为 [0,0,13] => 13m。
logs(3).time = 36;
logs(3).arrival_time = 36;
logs(3).sample_time = 28;
logs(3).association_confirmed = true;
logs(3).platform_assoc_pos_ecef = [280, 0, 13];

% 错联即使窗口已确认，也不能混入“确认正确 RMSE”。
logs(4).time = 44;
logs(4).arrival_time = 44;
logs(4).sample_time = 36;
logs(4).status = 'false_alarm';
logs(4).association_confirmed = true;
logs(4).platform_assoc_pos_ecef = [0, 0, 0];

result = compute_t2ta_rmse(logs, groundTruth, 7, ...
    struct('max_gap_s', 8.5));
assert(result.available, '包含精确历史状态字段的日志应支持精确RMSE。');
assert(result.valid_count == 2 && result.skipped_count == 0, ...
    'RMSE 有效样本筛选结果错误。');
assert(numel(result.samples) == 2 && ...
    abs(result.samples(1).position_error_m - 5) < 1e-12 && ...
    abs(result.samples(2).position_error_m - 13) < 1e-12, ...
    '单事件三维位置误差计算错误。');
assert(numel(result.segments) == 1 && ...
    result.segments(1).sample_count == 2 && ...
    abs(result.segments(1).rmse_m - sqrt(97)) < 1e-12, ...
    '分段 RMSE 应为 sqrt(mean([5^2,13^2]))。');
assert(abs(result.total_rmse_m - sqrt(97)) < 1e-12, ...
    '目标总体 RMSE 计算错误。');
assert(result.samples(1).sample_time == 20 && ...
    result.samples(1).arrival_time == 28, ...
    'RMSE 必须使用 sample_time，同时保留到达时间用于绘图。');

% 平台 ID 改变必须产生新的 RMSE 段。
switchedLogs = logs;
switchedLogs(3).platform_id = 202;
switchedResult = compute_t2ta_rmse(switchedLogs, groundTruth, 7, ...
    struct('max_gap_s', 8.5));
assert(numel(switchedResult.segments) == 2, ...
    '平台 ID 切换后必须开始新的 RMSE 分段。');

% 同一平台对应不同地面航迹时也必须分段，不能混合两条关联链。
parallelLogs = logs;
parallelLogs(3).ground_id = 202;
parallelLogs(3).station_track_id = 202;
parallelResult = compute_t2ta_rmse(parallelLogs, groundTruth, 7, ...
    struct('max_gap_s', 8.5));
assert(numel(parallelResult.segments) == 2, ...
    '不同 ground_id 的 RMSE 样本不得合并为同一段。');

% 不同雷达站即使复用相同本站批号，也必须形成两条独立分段并分站汇总。
multiStationLogs = logs(2:3);
multiStationLogs(1).station_id = 1;
multiStationLogs(1).station_track_id = 1;
multiStationLogs(1).ground_id = 1;
multiStationLogs(2).station_id = 2;
multiStationLogs(2).station_track_id = 1;
multiStationLogs(2).ground_id = 1;
multiStationResult = compute_t2ta_rmse(multiStationLogs, groundTruth, 7, ...
    struct('max_gap_s', 8.5));
assert(numel(multiStationResult.segments) == 2 && ...
    isequal([multiStationResult.segments.station_id], [1, 2]), ...
    '不同站的相同station_track_id不得合并为同一RMSE段。');
assert(numel(multiStationResult.station_summaries) == 2 && ...
    isequal([multiStationResult.station_summaries.station_id], [1, 2]), ...
    '精确RMSE必须提供按真实雷达站隔离的摘要。');

% 同一目标、同一站、同一报文帧内若确认正确与确认错联并存，该帧不能进入
% “纯净确认正确RMSE”，并且必须切断前后两段。该场景对应离线图中同一秒
% 同时出现G2→正确平台和G3→错误平台的实际问题。
strictTemplate = eventTemplate;
strictTemplate.packet_sequence = 1;
strictTemplate.effective_platform_id = 101;
strictTemplate.effective_association_confirmed = true;
strictTemplate.decision_outcome = 'confirmed_correct';
strictLogs = repmat(strictTemplate, 1, 5);
strictSampleTimes = [4, 5, 5, 6, 7];
strictArrivalTimes = strictSampleTimes + 8;
strictPacketSequences = [4, 5, 5, 6, 7];
for eventIndex = 1:numel(strictLogs)
    strictLogs(eventIndex).time = strictArrivalTimes(eventIndex);
    strictLogs(eventIndex).arrival_time = strictArrivalTimes(eventIndex);
    strictLogs(eventIndex).sample_time = strictSampleTimes(eventIndex);
    strictLogs(eventIndex).packet_sequence = strictPacketSequences(eventIndex);
    strictLogs(eventIndex).association_confirmed = true;
    strictLogs(eventIndex).platform_assoc_pos_ecef = ...
        [10 * strictSampleTimes(eventIndex), 0, 5];
end
% 第5号报文中的第二条站内航迹同时确认错联；同帧正确事件也必须退出RMSE。
strictLogs(3).station_track_id = 202;
strictLogs(3).ground_id = 202;
strictLogs(3).platform_id = 202;
strictLogs(3).effective_platform_id = 202;
strictLogs(3).status = 'false_alarm';
strictLogs(3).decision_outcome = 'confirmed_wrong';

strictResult = compute_t2ta_rmse(strictLogs, groundTruth, 7, ...
    struct('max_gap_s', 2.5));
assert(strictResult.valid_count == 3 && strictResult.skipped_count == 1, ...
    '同帧并存错联时，确认正确候选也必须从纯净RMSE样本中排除。');
assert(numel(strictResult.segments) == 2 && ...
    strictResult.segments(1).sample_count == 1 && ...
    strictResult.segments(2).sample_count == 2 && ...
    strictResult.segments(2).start_arrival_time == 14, ...
    '同帧错联必须切断前后阶段，且单帧正确段应保留为独立统计段。');

% 移除并存错联后，第5号报文中的正确事件应恢复，连续四帧只能形成一个段。
cleanStrictLogs = strictLogs([1, 2, 4, 5]);
cleanStrictResult = compute_t2ta_rmse(cleanStrictLogs, groundTruth, 7, ...
    struct('max_gap_s', 1.5));
assert(cleanStrictResult.valid_count == 4 && ...
    numel(cleanStrictResult.segments) == 1 && ...
    cleanStrictResult.segments(1).sample_count == 4, ...
    '没有错联且包序号连续时，确认正确样本应保持为同一连续RMSE段。');

% 物理目标页采用双侧归属：地面侧属于T8、平台侧属于T7的错联虽然不会通过
% ground true_id筛入T7，却直接污染了T7的平台航迹，也必须进入T7事件流并
% 切断正确RMSE段。界面统一显示“错联”，测试只验证归属和断点，不引入
% 出向/入向角色分类。
incomingWrong = strictLogs(3);
incomingWrong.true_id = 8;
incomingWrong.platform_true_id = 7;
incomingWrong.effective_platform_true_id = 7;
incomingSideLogs = cleanStrictLogs;
for eventIndex = 1:numel(incomingSideLogs)
    incomingSideLogs(eventIndex).platform_true_id = 7;
    incomingSideLogs(eventIndex).effective_platform_true_id = 7;
end
incomingSideLogs(end + 1) = incomingWrong;
incomingSideResult = compute_t2ta_rmse(incomingSideLogs, groundTruth, 7, ...
    struct('max_gap_s', 2.5));
assert(incomingSideResult.valid_count == 3 && ...
    numel(incomingSideResult.segments) == 2 && ...
    incomingSideResult.segments(1).sample_count == 1 && ...
    incomingSideResult.segments(2).sample_count == 2, ...
    '平台侧涉及T7的错联必须纳入T7事件流并切断连续正确RMSE段。');

% 即使前后仍为同一地面批号和同一平台批号，平台/报文中间缺失一秒也必须
% 分段；两个单帧段由绘图层保留误差数字，但不会绘制阶段RMSE箭头。
interruptedLogs = cleanStrictLogs([1, 3]);
interruptedResult = compute_t2ta_rmse(interruptedLogs, groundTruth, 7, ...
    struct('max_gap_s', 1.5));
assert(numel(interruptedResult.segments) == 2 && ...
    all([interruptedResult.segments.sample_count] == 1), ...
    '平台航迹或报文中断后不得跨缺口合并RMSE阶段。');

% 旧日志只降级 RMSE，不能触发字段索引异常。
legacyLogs = rmfield(logs, ...
    {'sample_time', 'association_confirmed', 'platform_assoc_pos_ecef'});
legacyResult = compute_t2ta_rmse(legacyLogs, groundTruth, 7);
assert(~legacyResult.available && contains(legacyResult.message, '旧日志'), ...
    '旧日志应安全降级并明确提示重新运行仿真。');

% v5竞争考察：候选P202位置不同，正式P101仍有5m误差，不能用候选计算。
held=logs(2); held.platform_id=202; held.effective_platform_id=101;
held.effective_association_confirmed=true; held.decision_outcome='confirmed_correct';
held.effective_platform_assoc_pos_ecef=[203 4 0];
held.effective_platform_assoc_vel_ecef=[10 0 0]; held.effective_platform_state_time=20;
held.platform_assoc_pos_ecef=[99999 99999 99999];
held_result=compute_t2ta_rmse(held,groundTruth,7);
assert(held_result.valid_count==1&&abs(held_result.total_rmse_m-5)<1e-12, ...
    '竞争待切换期间必须使用正式生效平台位置计算误差。');
held.effective_platform_assoc_pos_ecef=nan(1,3);
missing_result=compute_t2ta_rmse(held,groundTruth,7);
assert(missing_result.valid_count==0,'正式位置缺失不可回退到另一候选平台。');
fprintf('TEST_COMPUTE_T2TA_RMSE_OK\n');
end
