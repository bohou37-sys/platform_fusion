function test_system_confirmed_binding_break_state_machine()
%TEST_SYSTEM_CONFIRMED_BINDING_BREAK_STATE_MACHINE 验证确认直分配软/硬打破闭环。
%
% 职责：
%   通过公开run_system_fusion入口构造两类已确认关系失效场景，验证状态机在
%   不改变首次2/3确认规则的前提下实现：首次软异常仅维持一帧、连续第二次
%   软异常解除确认，以及绝对位置硬异常立即解除确认。测试同时检查微观日志、
%   诊断账本和最终体系输出，避免只更新显示字段却未真正释放直分配。
%
% 输入/输出：
%   无输入、无返回值。断言失败直接抛错；成功时打印固定完成标记。
%
% 单位与边界：
%   平台偏移和硬位置门限单位为m，时间单位为s，马氏距离为6维无量纲平方。
%   测试使用8s链路周期隔离每份报文的状态转移，不涉及首次门限收紧、
%   最优/次优候选或多站一致性。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(fullfile(project_root, 'ground_truth')), '-begin');
addpath(fullfile(project_root, 'fusion'), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_test_directory( ...
    original_directory, test_directory)); %#ok<NASGU>

soft_result = run_break_scenario(test_directory, 'soft_break', 3e3, 40);
soft_first = select_event(soft_result.events, 32, 1);
assert(strcmp(soft_first.assignment_method, 'confirmed_direct') && ...
    soft_first.d2 > 200 && soft_first.d2 <= 800 && ...
    soft_first.association_confirmed && ...
    strcmp(soft_first.relation_health_state, 'suspect') && ...
    soft_first.direct_validation_failures == 1, ...
    '首次软异常应仅进入suspect并维持一帧确认直分配。');
soft_second = select_event(soft_result.events, 40, 1);
assert(strcmp(soft_second.assignment_method, 'unassigned') && ...
    soft_second.platform_id == -1 && ...
    ~soft_second.association_confirmed && ...
    strcmp(soft_second.relation_health_state, 'broken') && ...
    strcmp(soft_second.direct_break_reason, 'soft_gate_consecutive'), ...
    '连续第二次软异常应在本帧分配前打破原确认关系。');
assert_broken_ledger(soft_result.diagnostics, ...
    'soft_gate_consecutive', 2);
assert_ground_binding_released(soft_result.system_tracks);

hard_result = run_break_scenario(test_directory, 'hard_break', 20e3, 32);
hard_event = select_event(hard_result.events, 32, 1);
assert(strcmp(hard_event.assignment_method, 'unassigned') && ...
    hard_event.platform_id == -1 && ...
    ~hard_event.association_confirmed && ...
    strcmp(hard_event.relation_health_state, 'broken') && ...
    strcmp(hard_event.direct_break_reason, 'position_hard_limit'), ...
    '位置差越过10km硬门限时应在首个异常报文立即打破确认关系。');
assert_broken_ledger(hard_result.diagnostics, 'position_hard_limit', 1);
assert_ground_binding_released(hard_result.system_tracks);

clear run_system_fusion
fprintf('TEST_SYSTEM_CONFIRMED_BINDING_BREAK_STATE_MACHINE_OK\n');
end

function result = run_break_scenario( ...
        test_directory, scenario_name, platform_offset_m, final_time_s)
%RUN_BREAK_SCENARIO 运行一组单站确认关系失效场景并读取诊断结果。
%
% 输入：
%   test_directory   - 本测试拥有的临时根目录；
%   scenario_name    - 子场景目录名，非空字符向量；
%   platform_offset_m- t>=24s后平台沿ECEF X轴偏移量，单位m；
%   final_time_s     - 仿真终止时刻，单位s，必须覆盖目标报文到达时刻。
%
% 输出：
%   result           - struct，含最终system_tracks、diagnostics和已写盘events。
%
% 关键约束：
%   每个子场景使用独立目录并clear持久状态，避免前一场景的账本、链路队列或
%   结果文件污染后一场景。平台真值保持不变，确保断言只验证在线运动学复核，
%   不借用真值字段参与打破。
scenario_directory = fullfile(test_directory, scenario_name);
mkdir(scenario_directory);
cd(scenario_directory);
clear run_system_fusion

ref_lla = [30, 110, 1000];
station_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
target_ecef = ned_to_ecef([10e3, 0, 0], station_ecef, ref_lla);
sim_config = struct( ...
    'dt', 1, ...
    'ref_lla', ref_lla, ...
    'reset_tracks', true, ...
    'ground_radars', struct('id', 1, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 8)), ...
    'system_fusion', struct( ...
        'datalink_interval_s', 8, ...
        'ground_track_reporting', struct( ...
            'min_warmup_s', 0), ...
        'platform_assoc', struct( ...
            'assignment_mode', 'legacy_direct', 'window_m', 2, 'window_n', 3, 'timeout_s', 15, ...
            'direct_recheck_gate_6d', 200, ...
            'direct_hard_break_gate_6d', 800, ...
            'direct_hard_break_position_m', 10000, ...
            'direct_soft_failure_limit', 2)));

system_tracks = struct([]);
diagnostics = struct();
for time_second = 0:final_time_s
    sim_config.reset_tracks = time_second == 0;
    platform_position = target_ecef;
    if time_second >= 24
        platform_position = platform_position + [platform_offset_m, 0, 0];
    end
    [system_tracks, ~, diagnostics] = run_system_fusion( ...
        platform_track(time_second, platform_position, 7), ...
        ground_report(time_second, 7), sim_config);
end

log_data = load(fullfile(scenario_directory, 'results', ...
    't2tf_micro_log.mat'), 't2tf_micro_logs');
result = struct('system_tracks', system_tracks, ...
    'diagnostics', diagnostics, 'events', log_data.t2tf_micro_logs);
clear run_system_fusion
end

function event = select_event(events, arrival_time_s, station_track_id)
%SELECT_EVENT 选择指定到达时刻和站级批号的最后一条平台阶段事件。
%
% 输入：
%   events           - T2TF微观事件结构体数组；
%   arrival_time_s   - 期望报文到达时刻，单位s；
%   station_track_id - 本站航迹批号。
%
% 输出：
%   event            - 匹配条件的最后一条事件；不存在时断言失败。
selected = abs([events.time] - arrival_time_s) < 1e-9 & ...
    [events.station_track_id] == station_track_id & ...
    strcmp({events.association_stage}, 'platform');
assert(any(selected), '指定软/硬打破时刻未生成平台关联微观事件。');
event = events(find(selected, 1, 'last'));
end

function assert_broken_ledger(diagnostics, expected_reason, expected_failures)
%ASSERT_BROKEN_LEDGER 校验复合身份账本已真实进入broken状态。
%
% 输入：
%   diagnostics      - run_system_fusion第三输出；
%   expected_reason  - 期望的主动打破原因码；
%   expected_failures- 期望保留的连续异常次数。
%
% 输出：
%   无。找不到账本或状态不符时直接断言失败。
ledger = diagnostics.platform_associations;
selected = [ledger.station_id] == 1 & ...
    [ledger.station_track_id] == 1 & [ledger.platform_id] == 101;
assert(any(selected), '诊断输出缺少测试确认关系的账本快照。');
entry = ledger(find(selected, 1, 'last'));
assert(~entry.confirmed && strcmp(entry.health_state, 'broken') && ...
    strcmp(entry.last_break_reason, expected_reason) && ...
    entry.consecutive_validation_failures == expected_failures && ...
    entry.direct_break_count == 1, ...
    '主动打破后的账本确认位、原因、异常次数或累计计数错误。');
end

function assert_ground_binding_released(system_tracks)
%ASSERT_GROUND_BINDING_RELEASED 校验打破后平台输出不再发布旧地面站绑定。
%
% 输入：
%   system_tracks - 当前体系输出航迹数组。
%
% 输出：
%   无。若平台101仍携带地面雷达sensor_id=7绑定则断言失败。
platform_index = find([system_tracks.id] == 101, 1, 'first');
assert(~isempty(platform_index), '状态机测试的最终体系输出缺少平台航迹101。');
bindings = system_tracks(platform_index).sensor_batch_bindings;
assert(isempty(bindings) || ~any([bindings.sensor_id] == 7), ...
    '主动打破后平台航迹仍发布旧地面站批号绑定。');
end

function track = platform_track(time_second, position_ecef, truth_id)
%PLATFORM_TRACK 构造状态机测试使用的单条确认平台航迹。
%
% 输入：time_second为时刻(s)，position_ecef为1×3 ECEF位置(m)，truth_id仅供
% 离线评估；输出track满足run_system_fusion平台输入的最小正式字段集合。
track = struct( ...
    'id', 101, 'time', time_second, ...
    'pos_ecef', position_ecef, 'vel_ecef', [0, 0, 0], ...
    'cov', diag([100, 100, 100, 20, 20, 20].^2), ...
    'status', 'confirmed', 'source', 'platform_fusion', ...
    'sensor_attrs', struct(), ...
    'contributing_sources', {{'platform_fusion'}}, ...
    'target_id_true', truth_id);
end

function report = ground_report(time_second, truth_id)
%GROUND_REPORT 构造固定目标的单站原始量测报告。
%
% 输入：time_second为量测时刻(s)，truth_id仅供离线评估；输出report为站1的
% range/az/el/range-rate量测，距离单位m、角度单位rad、径向速度单位m/s。
detection = struct( ...
    'meas_type', 'range_az_el_rdot', ...
    'meas_value', [10e3, 0, 0, 0], ...
    'meas_cov', diag([30, 0.2 * pi / 180, ...
    0.2 * pi / 180, 3].^2), ...
    'local_track_id', 73, 'target_id_true', truth_id, ...
    'attributes', struct('rcs', 5, 'type', 3, ...
    'friendfoe', 1, 'military', 1, 'interClass', 2));
report = struct( ...
    'sensor_id', 1, 'sensor_type', 'ground_radar', ...
    'time', time_second, 'updated', true, ...
    'n_detections', 1, 'detections', detection);
end

function cleanup_test_directory(original_directory, test_directory)
%CLEANUP_TEST_DIRECTORY 恢复工作目录并删除本测试创建的临时结果。
%
% 输入：original_directory为进入测试前目录，test_directory为本测试唯一拥有的
% 临时目录；无输出。无论断言成功或失败均清除persistent状态并回收临时文件。
clear run_system_fusion
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
