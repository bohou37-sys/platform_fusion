function test_system_fusion_stage_c_independent_links()
% TEST_SYSTEM_FUSION_STAGE_C_INDEPENDENT_LINKS 验证四站独立1Hz数据链运行路径。
%
% 测试目的：
%   本测试只验收多雷达站、多数据链重构阶段C的“传输层”行为，不把阶段D的
%   多站对一平台结算或阶段E的盲区跨链去重混入验收。通过run_system_fusion
%   可选第三输出读取只读链路诊断，避免测试依赖persistent内部实现细节。
%
% 覆盖场景：
%   1. 四个非连续站号[1,2,5,9]均按1Hz独立发送，序列号分别从1递增；
%   2. 四条链路配置[3,2,1,0]s异构时延，在t=4同一步到达的报文必须按
%      sample_time→station_id→sequence_number稳定排序；
%   3. 测试关闭预热后，站级航迹即使尚未确认也按年龄唯一条件进入报文；
%   4. 四站队列、收发计数和在途深度彼此独立且满足统计守恒关系；
%   5. 用最小容量8包制造第9包入队瞬间的满队列，验证容量扩为16、FIFO
%      报文不丢失且drop_count保持0；
%   6. 正式reset在不clear主函数的情况下恢复序号、时钟、容量和全部统计。
%
% 判定边界：
%   target_id_true和local_track_id仅构造离线可辨识测试数据，不参与在线链路
%   身份；正式身份仍为(station_id, station_track_id)。阶段C未做盲区去重，
%   因此本测试不以盲区航迹条数评价链路传输正确性。

project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(fullfile(project_root, 'ground_truth')), '-begin');
addpath(fullfile(project_root, 'fusion'), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_test_directory( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);
clear run_system_fusion

%% 场景一：异构时延、空心跳和确定性消费顺序
ref_lla = [30, 110, 1000];
station_ids = [1, 2, 5, 9];
latencies = [3, 2, 1, 0];
sim_config = test_config( ...
    ref_lla, station_ids, latencies, 12, 4);
sim_config.results_dir = fullfile(test_directory, 'results');

diagnostics_at_four = struct();
for time_second = 0:4
    sim_config.reset_tracks = time_second == 0;
    reports = station_reports( ...
        time_second, station_ids, true);
    [~, ~, diagnostics] = run_system_fusion([], reports, sim_config);
    if time_second == 1
        % 站9时延为0，t=1首包应当步到达。专项配置把预热设为0，因此即使
        % 站级航迹仅命中2次，也应按“只看航迹年龄”的正式策略进入报文。
        assert(isscalar(diagnostics.arrived_packet_order), ...
            't=1应只有零时延站9的一份到期报文。');
        first_arrival = diagnostics.arrived_packet_order(1);
        assert(first_arrival.station_id == 9 && ...
            first_arrival.sequence_number == 1 && ...
            first_arrival.sample_time == 1 && ...
            first_arrival.track_count == 1, ...
            '首包的站号、序号、采样时刻或航迹数量错误。');
    elseif time_second == 4
        diagnostics_at_four = diagnostics;
    end
end

% t=4恰好有四份报文同时到达：站1的t=1包、站2的t=2包、站5的t=3包、
% 站9的t=4包。它们按sample_time严格递增，且序号与各站发送时刻一致。
arrival_order = diagnostics_at_four.arrived_packet_order;
assert(numel(arrival_order) == 4, ...
    't=4必须批量收集四条链路的全部到期报文。');
assert(isequal([arrival_order.sample_time], [1, 2, 3, 4]) && ...
    isequal([arrival_order.station_id], station_ids) && ...
    isequal([arrival_order.sequence_number], [1, 2, 3, 4]), ...
    '多链到期报文未按sample_time→station_id→sequence_number稳定排序。');
assert(isequal([arrival_order.track_count], [1, 1, 1, 1]), ...
    '关闭预热后，各站到期报文均应包含当前仍存在的站级航迹。');

link_stats = diagnostics_at_four.link_stats;
assert(isequal([link_stats.station_id], station_ids), ...
    '只读诊断中的链路顺序或真实站号错误。');
assert(all([link_stats.tx_sequence] == 4) && ...
    all([link_stats.sent_count] == 4), ...
    '四条链路在t=4均应独立发送4包且序号推进到4。');
assert(isequal([link_stats.received_count], [1, 2, 3, 4]) && ...
    isequal([link_stats.queue_depth], [3, 2, 1, 0]), ...
    '异构时延下的逐站接收计数或在途深度错误。');
assert_link_accounting(link_stats);

% reset时保存的微日志元数据也应记录正式1Hz节拍和逐站异构时延，避免旧的
% 单一8s元数据误导离线分析。
log_data = load(fullfile(test_directory, 'results', 't2tf_micro_log.mat'), ...
    't2tf_micro_log_meta');
meta = log_data.t2tf_micro_log_meta;
assert(meta.datalink_interval_s == 1 && ...
    isequal(meta.station_ids, station_ids) && ...
    isequal(meta.station_datalink_latency_s, latencies), ...
    ['微观日志元数据未记录阶段C正式逐站链路配置：interval=%g，' ...
    'station_ids=%s，latencies=%s。'], meta.datalink_interval_s, ...
    mat2str(meta.station_ids), mat2str(meta.station_datalink_latency_s));

%% 场景二：四站长时1Hz压力、队列扩容与零丢包
clear run_system_fusion
stress_station_ids = [1, 2, 3, 4];
stress_latencies = 8 * ones(1, 4);
% queue_min_capacity=1、queue_margin=0使初始容量等于ceil(8/1)=8。
% 调度顺序是“先发送、后收集”，因此t=9的第9包会先触发8→16扩容，再把
% t=1到期包出队；这一定向场景可以验证扩容时FIFO报文没有被覆盖。
stress_config = test_config( ...
    ref_lla, stress_station_ids, stress_latencies, 1, 0);
stress_config.results_dir = fullfile(test_directory, 'results');
stress_diagnostics = struct();
for time_second = 0:20
    stress_config.reset_tracks = time_second == 0;
    reports = station_reports( ...
        time_second, stress_station_ids, false);
    [~, ~, stress_diagnostics] = run_system_fusion( ...
        [], reports, stress_config);
    if time_second == 9
        stats_at_nine = stress_diagnostics.link_stats;
        assert(all([stats_at_nine.queue_capacity] == 16), ...
            '第9包入队时四条初始8包队列均应扩容到16。');
        assert(all([stats_at_nine.max_queue_depth] == 9) && ...
            all([stats_at_nine.queue_depth] == 8), ...
            '扩容后的峰值深度或出队后的在途深度错误。');
        first_due = stress_diagnostics.arrived_packet_order;
        assert(isequal([first_due.station_id], stress_station_ids) && ...
            all([first_due.sequence_number] == 1) && ...
            all([first_due.sample_time] == 1), ...
            '扩容后首批到期报文未保持逐站FIFO顺序。');
    end
end

stress_stats = stress_diagnostics.link_stats;
assert(all([stress_stats.tx_sequence] == 20) && ...
    all([stress_stats.sent_count] == 20), ...
    '四站20s压力运行后应分别发送20包。');
assert(all([stress_stats.received_count] == 12) && ...
    all([stress_stats.queue_depth] == 8), ...
    '8s时延下t=20应每站收到12包、仍有8包在途。');
assert(all([stress_stats.drop_count] == 0), ...
    '可扩容队列压力测试不得丢弃任何报文。');
assert_link_accounting(stress_stats);

%% 场景三：正式reset恢复全部链路状态
stress_config.reset_tracks = true;
[~, ~, reset_diagnostics] = run_system_fusion( ...
    [], station_reports(0, stress_station_ids, false), stress_config);
reset_stats = reset_diagnostics.link_stats;
assert(all([reset_stats.tx_sequence] == 0) && ...
    all([reset_stats.sent_count] == 0) && ...
    all([reset_stats.received_count] == 0) && ...
    all([reset_stats.drop_count] == 0) && ...
    all([reset_stats.queue_depth] == 0), ...
    '正式reset必须清空每条链路的序号、收发、丢包和在途队列。');
assert(all([reset_stats.next_tx_time] == 1) && ...
    all([reset_stats.queue_capacity] == 8), ...
    '正式reset必须恢复1s首次发送时刻和按配置计算的初始容量。');

clear run_system_fusion
fprintf('TEST_SYSTEM_FUSION_STAGE_C_INDEPENDENT_LINKS_OK\n');
end

function sim_config = test_config(ref_lla, station_ids, latencies, ...
    queue_min_capacity, queue_margin)
% TEST_CONFIG 构造阶段C多站独立链路定向测试配置。
%
% 输入：
%   ref_lla            - 所有测试站共享的WGS-84位置[lat,lon,alt]；
%   station_ids        - 1×N合法且唯一的雷达站编号，可非连续；
%   latencies          - 1×N各站独立数据链时延(s)；
%   queue_min_capacity - 单链初始最小报文容量；
%   queue_margin       - 估计在途报文数之外的安全余量(包)。
%
% 输出：
%   sim_config         - dt=1s、正式发送间隔1s的最小体系融合配置。
%
% 约束：
%   本测试使ground_radars与station_ids顺序一一对应，但运行代码必须使用真实
%   station_id而不是数组下标。结果保存等后续阶段配置沿用初始化器默认值。
assert(numel(station_ids) == numel(latencies), ...
    '站号数量必须与逐站时延数量一致。');
radars = repmat(struct('id', 0, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 0)), 1, numel(station_ids));
for station_index = 1:numel(station_ids)
    radars(station_index).id = station_ids(station_index);
    radars(station_index).params.datalink_latency = ...
        latencies(station_index);
end
sim_config = struct( ...
    'dt', 1, ...
    'ref_lla', ref_lla, ...
    'reset_tracks', true, ...
    'ground_radars', radars, ...
    'system_fusion', struct( ...
    'datalink_interval_s', 1, ...
    'ground_track_reporting', permissive_reporting_options(), ...
    'queue_min_capacity', queue_min_capacity, ...
    'queue_margin', queue_margin));
end

function options = permissive_reporting_options()
% PERMISSIVE_REPORTING_OPTIONS 关闭阶段C传输层测试的生产预热等待。
%
% 输出options关闭生产默认预热，使测试继续只关注独立链路、空心跳、排序、
% 队列扩容和统计守恒；一次性预热策略由专项测试覆盖。
options = struct('min_warmup_s', 0);
end

function reports = station_reports(time_second, station_ids, with_target)
% STATION_REPORTS 构造同一仿真时刻的多雷达站量测或空扫描报告。
%
% 输入：
%   time_second - 当前物理量测时刻(s)；
%   station_ids - 需要生成报告的雷达站编号；
%   with_target - true时每站报告一个固定目标，false时每站完成空扫描。
%
% 输出：
%   reports     - 1×N ground_radar量测结构数组，所有站均updated=true。
%
% 空扫描用途：
%   with_target=false时n_detections=0，但独立数据链仍必须每秒发送空报文头，
%   用于压力测试链路本身而不创建接收缓存或盲区航迹。
template = struct( ...
    'sensor_id', 0, ...
    'sensor_type', 'ground_radar', ...
    'time', time_second, ...
    'updated', true, ...
    'n_detections', 0, ...
    'detections', struct([]));
reports = repmat(template, 1, numel(station_ids));
for station_index = 1:numel(station_ids)
    station_id = station_ids(station_index);
    reports(station_index).sensor_id = station_id;
    if with_target
        reports(station_index).n_detections = 1;
        reports(station_index).detections = ...
            ground_detection(station_id);
    end
end
end

function detection = ground_detection(station_id)
% GROUND_DETECTION 构造一条阶段C逐站发送测试使用的固定球坐标检测。
%
% 输入：
%   station_id - 当前报告站号，仅用于生成明显不同的测试local_track_id。
%
% 输出：
%   detection  - 距离10km、零方位/俯仰/径向速度的地面雷达检测。
%
% 身份边界：
%   local_track_id使用1000+station_id，故意不同于正式station_track_id=1；
%   target_id_true=7只作离线探针。阶段C报文批号不得读取这两个字段起批。
detection = struct( ...
    'meas_type', 'range_az_el_rdot', ...
    'meas_value', [10e3, 0, 0, 0], ...
    'meas_cov', diag([30, 0.2 * pi / 180, ...
    0.2 * pi / 180, 3].^2), ...
    'local_track_id', 1000 + station_id, ...
    'target_id_true', 7, ...
    'attributes', struct('rcs', 5, 'type', 2, ...
    'friendfoe', 2, 'military', 1, 'interClass', 1));
end

function assert_link_accounting(link_stats)
% ASSERT_LINK_ACCOUNTING 校验每条链路的发送、接收、在途和丢包统计守恒。
%
% 输入：
%   link_stats - run_system_fusion第三输出中的链路诊断数组。
%
% 守恒关系：
%   sent_count = received_count + queue_depth + drop_count。
% 阶段C没有报文位于队列之外的隐藏容器，因此任何不相等都表示入队、出队、
% 扩容或统计更新存在漏记/重复记账。
for station_index = 1:numel(link_stats)
    item = link_stats(station_index);
    assert(item.sent_count == item.received_count + ...
        item.queue_depth + item.drop_count, ...
        '雷达站%d的数据链统计不满足发送守恒关系。', item.station_id);
end
end

function cleanup_test_directory(original_directory, test_directory)
% CLEANUP_TEST_DIRECTORY 恢复工作目录并删除阶段C测试生成的临时结果。
%
% 输入：
%   original_directory - 测试开始前工作目录；
%   test_directory     - 本测试独占的临时目录。
%
% onCleanup保证断言成功或失败时均清除run_system_fusion persistent状态，
% 恢复当前目录并删除临时results文件，避免污染后续统一回归。
clear run_system_fusion
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
