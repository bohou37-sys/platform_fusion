function test_system_fusion_ground_track_reporting_gate()
% TEST_SYSTEM_FUSION_GROUND_TRACK_REPORTING_GATE 验证一次性预热上报策略。
%
% 测试覆盖：
%   1. 每条新生站级航迹在年龄达到min_warmup_s前只发送空心跳；
%   2. 达到预热年龄后立即上报，且first_report_time只记录一次；
%   3. 真实空扫描使站级航迹进入预测维持，但不会撤销成熟上报资格；
%   4. 大预测残差仍保留诊断值，却不再构成数据链上报条件；
%   5. updated=false的50 Hz未采样调用不推进命中或漏检计数；
%   6. 航迹在miss_count超过删除门限前持续上报，删除后恢复为空心跳；
%   7. 生产默认配置严格在每个新批号出生10 s后首次上报。
%
% 本测试只使用在线可见状态和第三输出诊断；target_id_true仅作为测试量测中的
% 离线探针，不参与门控。临时结果写入独占目录，结束时统一清理。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(fullfile(project_root, 'ground_truth')), '-begin');
addpath(fullfile(project_root, 'fusion'), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_test_directory( ...
    original_directory, test_directory));
cd(test_directory);
clear run_system_fusion

ref_lla = [30, 110, 1000];
sim_config = reporting_test_config(ref_lla);

% t=0新生且发送时钟尚未到首个1s边界；t=1、2未达到3s预热；t=3首次上报。
for time_second = 0:3
    sim_config.reset_tracks = time_second == 0;
    [~, ~, diagnostics] = run_system_fusion([], ...
        station_report(time_second, true, true, 10e3), sim_config);
    if time_second == 0
        assert(isempty(diagnostics.arrived_packet_order), ...
            '数据链首包必须从完整的1s发送边界开始。');
    elseif time_second < 3
        packet = only_arrived_packet(diagnostics, time_second);
        assert(packet.track_count == 0, ...
            '预热完成前的数据链报文必须为空心跳。');
    else
        packet = only_arrived_packet(diagnostics, time_second);
        assert(packet.track_count == 1, ...
            '航迹年龄达到预热时间后应首次上报。');
    end
end
track = only_reporting_track(diagnostics);
assert(track.reportable && track.first_report_time == 3 && ...
    track.consecutive_hit_count == 4 && ...
    strcmp(track.report_suppression_reason, 'reportable'), ...
    '首次上报时刻或一次性预热判定错误。');

% t=4真实空扫描：站级滤波器预测维持，成熟航迹应继续装入报文。
sim_config.reset_tracks = false;
[~, ~, diagnostics] = run_system_fusion([], ...
    station_report(4, true, false, 10e3), sim_config);
packet = only_arrived_packet(diagnostics, 4);
track = only_reporting_track(diagnostics);
assert(packet.track_count == 1 && track.reportable && ...
    strcmp(track.report_suppression_reason, 'reportable') && ...
    track.miss_count == 1 && ...
    track.consecutive_hit_count == 0 && ...
    isnan(track.consecutive_stable_count), ...
    '短时漏检不应撤销成熟航迹的上报资格。');

% t=5重新命中并制造50m预测残差。残差仍应被记录，但不应暂停上报或重计10s。
[~, ~, diagnostics] = run_system_fusion([], ...
    station_report(5, true, true, 10.05e3), sim_config);
packet = only_arrived_packet(diagnostics, 5);
track = only_reporting_track(diagnostics);
assert(packet.track_count == 1 && track.reportable && ...
    track.first_report_time == 3 && ...
    track.last_position_residual_m > 1 && ...
    strcmp(track.report_suppression_reason, 'reportable'), ...
    '预测残差不得再影响一次性预热后的持续上报资格。');

% t=5.5没有真实采样，也没有到达新的1Hz发送边界。
before = only_reporting_track(diagnostics);
[~, ~, diagnostics_half] = run_system_fusion([], ...
    station_report(5.5, false, false, 10e3), sim_config);
after = only_reporting_track(diagnostics_half);
assert(after.consecutive_hit_count == before.consecutive_hit_count && ...
    isequaln(after.consecutive_stable_count, ...
        before.consecutive_stable_count) && ...
    after.miss_count == before.miss_count && ...
    isempty(diagnostics_half.arrived_packet_order), ...
    'updated=false的未采样帧不得改变站级扫描计数。');

% 单独验证漏检预测一直上报到站级删除门限，删除发生的同一秒只剩空心跳。
clear run_system_fusion
deletion_config = reporting_test_config(ref_lla);
deletion_config.system_fusion.ground_track_reporting.min_warmup_s = 0;
run_system_fusion([], station_report(0, true, true, 10e3), deletion_config);
deletion_config.reset_tracks = false;
for time_second = 1:6
    [~, ~, deletion_diagnostics] = run_system_fusion([], ...
        station_report(time_second, true, false, 10e3), deletion_config);
    packet = only_arrived_packet(deletion_diagnostics, time_second);
    if time_second <= 5
        assert(packet.track_count == 1, ...
            '站级航迹达到删除门限前应持续上报预测状态。');
    else
        assert(packet.track_count == 0 && ...
            isempty(deletion_diagnostics.station_reporting.tracks), ...
            'miss_count超过删除门限后应删除批号并停止上报。');
    end
end

% 单独验证生产默认口径：即使静止目标从t=0连续稳定命中，t=1..9也只能
% 发送空心跳，直到航迹年龄达到10s的t=10才首次进入报文。
clear run_system_fusion
default_config = default_policy_test_config(ref_lla);
for time_second = 0:10
    default_config.reset_tracks = time_second == 0;
    [~, ~, default_diagnostics] = run_system_fusion([], ...
        station_report(time_second, true, true, 10e3), default_config);
    if time_second == 0
        assert(isempty(default_diagnostics.arrived_packet_order), ...
            '生产默认策略在t=0不应提前发送数据链报文。');
        continue;
    end
    packet = only_arrived_packet(default_diagnostics, time_second);
    if time_second < 10
        assert(packet.track_count == 0, ...
            '生产默认10s预热完成前必须保持空心跳。');
    else
        assert(packet.track_count == 1, ...
            '生产默认策略应在t=10首次上报该站级航迹。');
        default_track = only_reporting_track(default_diagnostics);
        assert(default_track.first_report_time == 10 && ...
            default_track.consecutive_hit_count == 11 && ...
            isnan(default_track.consecutive_stable_count), ...
            '生产默认首次上报时间或扫描计数不符合10s预热口径。');
    end
end

clear run_system_fusion
fprintf('TEST_SYSTEM_FUSION_GROUND_TRACK_REPORTING_GATE_OK\n');
end

function sim_config = default_policy_test_config(ref_lla)
% DEFAULT_POLICY_TEST_CONFIG 构造使用生产默认一次性预热参数的单站配置。
%
% 输入：
%   ref_lla   - 雷达站WGS-84位置[lat(deg),lon(deg),alt(m)]。
%
% 输出：
%   sim_config- 只覆盖零链路时延与1 Hz发送，其ground_track_reporting故意
%               缺失，以验证初始化器采用10s一次性预热正式默认值。
radar = struct('id', 1, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 0));
sim_config = struct( ...
    'dt', 1, 'ref_lla', ref_lla, 'reset_tracks', true, ...
    'ground_radars', radar, ...
    'system_fusion', struct( ...
        'datalink_interval_s', 1, 'default_datalink_latency_s', 0));
end

function sim_config = reporting_test_config(ref_lla)
% REPORTING_TEST_CONFIG 构造可快速覆盖一次性预热分支的最小配置。
%
% 输入：
%   ref_lla   - 雷达站WGS-84位置[lat(deg),lon(deg),alt(m)]。
%
% 输出：
%   sim_config- dt=0.5s、零链路时延、1 Hz发送且每个新批号预热3s。
radar = struct('id', 1, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 0));
sim_config = struct( ...
    'dt', 0.5, 'ref_lla', ref_lla, 'reset_tracks', true, ...
    'ground_radars', radar, ...
    'system_fusion', struct( ...
        'datalink_interval_s', 1, ...
        'default_datalink_latency_s', 0, ...
        'ground_track_reporting', struct( ...
            'min_warmup_s', 3)));
end

function report = station_report(time_second, updated, detected, range_m)
% STATION_REPORT 构造一个雷达站的真实扫描、空扫描或未采样帧。
%
% 输入：
%   time_second - 当前物理时刻(s)；
%   updated     - true表示本时刻完成真实扫描，false表示主循环未采样；
%   detected    - updated=true时是否检测到固定测试目标；
%   range_m     - 检测斜距(m)，用于构造可控的位置预测残差。
%
% 输出：
%   report      - 符合ground_radar_to_ecef输入协议的单站报告。
report = struct( ...
    'sensor_id', 1, 'sensor_type', 'ground_radar', ...
    'time', time_second, 'updated', logical(updated), ...
    'n_detections', 0, 'detections', struct([]));
if updated && detected
    report.n_detections = 1;
    report.detections = struct( ...
        'meas_type', 'range_az_el_rdot', ...
        'meas_value', [range_m, 0, 0, 0], ...
        'meas_cov', diag([30, 0.2 * pi / 180, ...
            0.2 * pi / 180, 3].^2), ...
        'local_track_id', 1001, 'target_id_true', 7, ...
        'attributes', struct('rcs', 5, 'type', 2, ...
            'friendfoe', 2, 'military', 1, 'interClass', 1));
end
end

function packet = only_arrived_packet(diagnostics, expected_time)
% ONLY_ARRIVED_PACKET 取得零时延单站场景在指定整数秒到达的唯一报文摘要。
%
% 输入：
%   diagnostics   - run_system_fusion第三输出；
%   expected_time - 期望报文sample_time和arrival_time(s)。
%
% 输出：
%   packet        - 唯一arrived_packet_order摘要。
assert(isscalar(diagnostics.arrived_packet_order), ...
    '每个整数发送时刻必须恰有一份零时延单站报文到达。');
packet = diagnostics.arrived_packet_order;
assert(packet.sample_time == expected_time && ...
    packet.arrival_time == expected_time, ...
    '到达报文的采样/到达时刻不符合零时延配置。');
end

function track = only_reporting_track(diagnostics)
% ONLY_REPORTING_TRACK 取得单站单目标定向场景中的唯一上报诊断航迹。
%
% 输入：
%   diagnostics - run_system_fusion第三输出。
%
% 输出：
%   track       - diagnostics.station_reporting中的唯一逐航迹摘要。
assert(isscalar(diagnostics.station_reporting) && ...
    isscalar(diagnostics.station_reporting.tracks), ...
    '定向场景必须始终只有一个站和一条未删除站级航迹。');
track = diagnostics.station_reporting.tracks;
end

function cleanup_test_directory(original_directory, test_directory)
% CLEANUP_TEST_DIRECTORY 恢复目录并删除上报门控测试产生的临时结果。
%
% 输入：
%   original_directory - 测试开始前的工作目录；
%   test_directory     - 本测试独占临时目录。
%
% onCleanup保证无论断言成功或失败都清除persistent运行状态、恢复当前目录并
% 删除临时MAT日志，避免污染后续回归。
clear run_system_fusion
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
