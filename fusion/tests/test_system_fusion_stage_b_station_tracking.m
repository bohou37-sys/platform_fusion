function test_system_fusion_stage_b_station_tracking()
% TEST_SYSTEM_FUSION_STAGE_B_STATION_TRACKING 验证阶段B站库、批号和复合身份。
%
% 本测试覆盖三个阶段B核心结果：
%   1. 四个雷达站同时对同一目标建轨时，各自在独立航迹库中产生批号1；
%   2. 只有某一站出现第二目标时，仅该站批号池推进到2，其他站保持不变；
%   3. 两个站的数据链航迹均为批号1时，接收缓存不会互相覆盖；阶段E在
%      保留复合身份的同时把同一目标汇聚为一个20000+盲区体系ID。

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

ref_lla = [30, 110, 1000];
station_ids = [1, 2, 5, 9];
sim_config = test_config(ref_lla, station_ids);

% 前三帧每站只报告同一个目标。站内命中数达到3后，raw_gr_tracks应同时
% 出现四条“站号不同、本站批号都为1”的确认航迹。
raw_tracks = struct([]);
for time_second = 0:2
    sim_config.reset_tracks = time_second == 0;
    reports = multi_station_reports( ...
        time_second, station_ids, false, ref_lla);
    [~, raw_tracks] = run_system_fusion([], reports, sim_config);
end
assert_station_track_pairs(raw_tracks, [1, 1; 2, 1; 5, 1; 9, 1], ...
    '四站首次起批必须彼此独立且全部从1开始。');

% t=3..5仅地面站2增加第二个目标。该目标应只消耗站2的批号2，不得使
% 其他站的next_track_id或既有批号发生变化。
for time_second = 3:5
    sim_config.reset_tracks = false;
    reports = multi_station_reports( ...
        time_second, station_ids, true, ref_lla);
    [~, raw_tracks] = run_system_fusion([], reports, sim_config);
end
assert_station_track_pairs(raw_tracks, ...
    [1, 1; 2, 1; 2, 2; 5, 1; 9, 1], ...
    '站2新增目标不得推进或改写其他雷达站的独立批号池。');

% 不clear函数而只使用正式reset重启一轮，确认每站批号池和站级航迹库均
% 被重建，而不是沿用上一轮站2已经推进到3的状态。
for time_second = 0:2
    sim_config.reset_tracks = time_second == 0;
    reports = multi_station_reports( ...
        time_second, station_ids, false, ref_lla);
    [~, raw_tracks] = run_system_fusion([], reports, sim_config);
end
assert_station_track_pairs(raw_tracks, [1, 1; 2, 1; 5, 1; 9, 1], ...
    'reset后每个雷达站都必须重新从批号1开始。');

% 用两个站各自的航迹1关联两条不同平台航迹，验证T2TF账本也真正使用复合
% 身份。如果仍只按ground_id=1查找，第二条记录会覆盖第一条或无法确认。
clear run_system_fusion
two_station_ids = [1, 2];
sim_config = test_config(ref_lla, two_station_ids);
station_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
target_one_ecef = ned_to_ecef([10e3, 0, 0], station_ecef, ref_lla);
target_two_ned = [30e3 * cos(0.5), 30e3 * sin(0.5), 0];
target_two_ecef = ned_to_ecef(target_two_ned, station_ecef, ref_lla);
system_tracks = struct([]);
for time_second = 0:24
    sim_config.reset_tracks = time_second == 0;
    reports = distinct_station_reports(time_second, two_station_ids);
    platform_tracks = distinct_platform_tracks( ...
        time_second, target_one_ecef, target_two_ecef);
    [system_tracks, ~] = run_system_fusion( ...
        platform_tracks, reports, sim_config);
end
assert_platform_binding(system_tracks, 101, 7, 1);
assert_platform_binding(system_tracks, 102, 8, 1);

% 独立验证两个站同号数据链成员的接收与盲区体系ID。本测试显式把正式
% 阶段C链路配置锁定为8s发送、8s时延，以保持阶段B原定向时序：t=8发送、
% t=16到达并产生第一次候选归属，t=24第二次到达通过2/3确认。阶段E正式
% 语义下应只输出一条盲区体系航迹，同时发布两个站各自的批号1绑定。
clear run_system_fusion
sim_config = test_config(ref_lla, two_station_ids);
system_tracks = struct([]);
for time_second = 0:24
    sim_config.reset_tracks = time_second == 0;
    reports = multi_station_reports( ...
        time_second, two_station_ids, false, ref_lla);
    [system_tracks, ~] = run_system_fusion([], reports, sim_config);
end

blind_tracks = system_tracks([system_tracks.id] >= 20000);
assert(isscalar(blind_tracks) && blind_tracks.id == 20000, ...
    '阶段E应汇聚为盲区体系航迹20000；实际数量=%d，ID=%s。', ...
    numel(blind_tracks), mat2str([blind_tracks.id]));
assert_blind_binding(blind_tracks, 7, 1);
assert_blind_binding(blind_tracks, 8, 1);
assert(all(ismember({'GR1_datalink_1', 'GR2_datalink_1'}, ...
    blind_tracks.contributing_sources)), ...
    '唯一盲区航迹必须同时列出两个站的复合数据链来源。');

clear run_system_fusion
fprintf('TEST_SYSTEM_FUSION_STAGE_B_STATION_TRACKING_OK\n');
end

function reports = distinct_station_reports(time_second, station_ids)
% DISTINCT_STATION_REPORTS 生成两个站各自观测不同目标的复合账本测试量测。
%
% 输入：
%   time_second - 当前采样时刻(s)；
%   station_ids - 必须为[1,2]，分别报告目标7和目标8。
%
% 输出：
%   reports     - 两站ground_radar报告。两个站的正式站级航迹批号都会是1，
%                 但球坐标位置和真值不同，用于验证账本不会因同号而覆盖。
assert(isequal(station_ids, [1, 2]), ...
    '复合账本定向测试要求雷达站编号为[1,2]。');
reports = repmat(struct( ...
    'sensor_id', 0, 'sensor_type', 'ground_radar', ...
    'time', time_second, 'updated', true, ...
    'n_detections', 1, 'detections', struct([])), 1, 2);
reports(1).sensor_id = 1;
reports(1).detections = detection_template(10e3, 0, 7, 7001);
reports(2).sensor_id = 2;
reports(2).detections = detection_template(30e3, 0.5, 8, 8001);
end

function tracks = distinct_platform_tracks( ...
    time_second, target_one_ecef, target_two_ecef)
% DISTINCT_PLATFORM_TRACKS 构造与两个站级同号航迹分别对应的平台航迹。
%
% 输入：
%   time_second     - 当前平台航迹时刻(s)；
%   target_one_ecef - 真值7对应ECEF位置(m)；
%   target_two_ecef - 真值8对应ECEF位置(m)。
%
% 输出：
%   tracks          - 平台航迹101和102。两条航迹保持静止和足够合理的协方差，
%                     使T2TF可以依据运动状态而非真值完成一对一关联。
template = struct( ...
    'id', 0, 'time', time_second, ...
    'pos_ecef', [0, 0, 0], 'vel_ecef', [0, 0, 0], ...
    'cov', diag([100, 100, 100, 20, 20, 20].^2), ...
    'status', 'confirmed', 'source', 'platform_fusion', ...
    'sensor_attrs', struct(), ...
    'contributing_sources', {{'platform_fusion'}}, ...
    'target_id_true', -1);
tracks = repmat(template, 1, 2);
tracks(1).id = 101;
tracks(1).pos_ecef = target_one_ecef;
tracks(1).target_id_true = 7;
tracks(2).id = 102;
tracks(2).pos_ecef = target_two_ecef;
tracks(2).target_id_true = 8;
end

function assert_platform_binding( ...
    system_tracks, platform_id, sensor_id, station_track_id)
% ASSERT_PLATFORM_BINDING 校验平台航迹获得指定雷达站的数据链批号绑定。
%
% 输入：
%   system_tracks    - 当前体系航迹输出；
%   platform_id      - 待检查的平台航迹ID；
%   sensor_id        - 期望地面来源编号(6+station_id)；
%   station_track_id - 期望发布的本站数据链航迹批号。
platform_index = find([system_tracks.id] == platform_id, 1, 'first');
assert(~isempty(platform_index), '体系输出缺少平台航迹%d。', platform_id);
bindings = system_tracks(platform_index).sensor_batch_bindings;
binding_index = find([bindings.sensor_id] == sensor_id, 1, 'first');
assert(~isempty(binding_index), ...
    '平台航迹%d缺少sensor_id=%d的地面绑定。', platform_id, sensor_id);
assert(bindings(binding_index).sensor_batch_id == station_track_id, ...
    '平台航迹%d发布的站级数据链批号错误。', platform_id);
end

function sim_config = test_config(ref_lla, station_ids)
% TEST_CONFIG 构造阶段B多站定向测试所需的最小仿真配置。
%
% 输入：
%   ref_lla     - 所有测试站共享的WGS-84位置[lat,lon,alt]；
%   station_ids - 可包含非连续值的雷达站编号向量。
%
% 输出：
%   sim_config  - dt=1s、各站链路显式配置为8s发送和8s时延的最小配置。
%                 阶段C专项测试另行验证正式默认1Hz；本测试固定旧时序是为了
%                 只验收阶段B的站库、复合身份和盲区编号，不与调度改造耦合。
radars = repmat(struct('id', 0, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 8)), 1, numel(station_ids));
for index = 1:numel(station_ids)
    radars(index).id = station_ids(index);
end
sim_config = struct( ...
    'dt', 1, ...
    'ref_lla', ref_lla, ...
    'reset_tracks', true, ...
    'ground_radars', radars, ...
    'system_fusion', struct( ...
        'datalink_interval_s', 8, ...
        'ground_track_reporting', permissive_reporting_options(), ...
        'platform_assoc', struct( ...
            'window_m', 2, 'window_n', 3, 'timeout_s', 15), ...
        'blind_assoc', struct( ...
            'window_m', 2, 'window_n', 3, ...
            'member_timeout_s', 15, 'track_delete_timeout_s', 24)));
end

function options = permissive_reporting_options()
% PERMISSIVE_REPORTING_OPTIONS 隔离阶段B站库测试与生产上报预热策略。
%
% 输出options允许确认航迹按旧定向时刻进入8s报文，使本测试只评价站库隔离、
% 独立批号和复合身份；一次性预热策略由专项测试单独验收。
options = struct('min_warmup_s', 0);
end

function reports = multi_station_reports( ...
    time_second, station_ids, add_second_to_station_two, ref_lla)
% MULTI_STATION_REPORTS 生成同一仿真时刻的多雷达站测试量测数组。
%
% 输入：
%   time_second              - 当前物理采样时刻(s)；
%   station_ids              - 需要生成报告的雷达站编号；
%   add_second_to_station_two- true时仅为station_id=2增加第二个远离目标；
%   ref_lla                  - 本测试中所有站的固定WGS-84位置。
%
% 输出：
%   reports                  - 1×N ground_radar量测结构数组。每个站始终报告
%                              第一目标；可选第二目标只出现在站2。
%
% local_track_id故意使用1000+站号等数值，与正式站级批号1/2明显不同，
% 用于证明阶段B起批和对外绑定不依赖原始传感器批号飞线。
report_template = struct( ...
    'sensor_id', 0, ...
    'sensor_type', 'ground_radar', ...
    'time', time_second, ...
    'updated', true, ...
    'n_detections', 0, ...
    'detections', struct([]));
reports = repmat(report_template, 1, numel(station_ids));

for index = 1:numel(station_ids)
    station_id = station_ids(index);
    first = detection_template(10e3, 0, 7, 1000 + station_id);
    detections = first;
    if add_second_to_station_two && station_id == 2
        second = detection_template(30e3, 0.5, 8, 9002);
        detections(2) = second;
    end
    reports(index).sensor_id = station_id;
    reports(index).time = time_second;
    reports(index).n_detections = numel(detections);
    reports(index).detections = detections;
end

% ref_lla由调用者同时写入sim_config.ground_radars；此处显式保留参数，
% 提醒测试量测的球坐标原点必须与配置站位置一致。
assert(numel(ref_lla) == 3, '测试雷达站位置必须是三元素LLA。');
end

function detection = detection_template(range_m, az_rad, truth_id, local_track_id)
% DETECTION_TEMPLATE 构造一条地面雷达球坐标测试检测。
%
% 输入：
%   range_m       - 斜距(m)；
%   az_rad        - 方位角(rad)；
%   truth_id      - 仅用于离线验证的仿真真值ID；
%   local_track_id- 故意与正式站级批号不同的传感器原始批号。
%
% 输出：
%   detection     - 符合ground_radar_to_ecef输入协议的检测struct。
detection = struct( ...
    'meas_type', 'range_az_el_rdot', ...
    'meas_value', [range_m, az_rad, 0, 0], ...
    'meas_cov', diag([30, 0.2 * pi / 180, ...
    0.2 * pi / 180, 3].^2), ...
    'local_track_id', local_track_id, ...
    'target_id_true', truth_id, ...
    'attributes', struct('rcs', 5, 'type', 2, ...
    'friendfoe', 2, 'military', 1, 'interClass', 1));
end

function assert_station_track_pairs(raw_tracks, expected_pairs, message)
% ASSERT_STATION_TRACK_PAIRS 校验raw诊断航迹的复合身份集合。
%
% 输入：
%   raw_tracks     - run_system_fusion输出的确认地面诊断航迹；
%   expected_pairs - K×2期望矩阵[station_id, station_track_id]；
%   message        - 失败时显示的测试说明。
actual_pairs = sortrows([[raw_tracks.station_id]', [raw_tracks.id]']);
assert(isequal(actual_pairs, sortrows(expected_pairs)), message);
end

function assert_blind_binding(blind_track, sensor_id, batch_id)
% ASSERT_BLIND_BINDING 校验唯一盲区体系航迹的一条地面来源绑定。
%
% 输入：
%   blind_track  - 阶段E去重后的唯一盲区体系输出；
%   sensor_id    - 期望对外地面传感器编号；
%   batch_id     - 期望发布的station_track_id。
bindings = blind_track.sensor_batch_bindings;
binding_index = find([bindings.sensor_id] == sensor_id, 1, 'first');
assert(~isempty(binding_index), ...
    '唯一盲区航迹缺少sensor_id=%d地面绑定。', sensor_id);
assert(bindings(binding_index).sensor_batch_id == batch_id, ...
    'sensor_id=%d发布的站级数据链批号错误。', sensor_id);
end

function cleanup_test_directory(original_directory, test_directory)
% CLEANUP_TEST_DIRECTORY 恢复工作目录并删除阶段B测试临时输出。
%
% onCleanup无论测试成功或抛错都会调用本函数，防止persistent状态、临时
% results目录或当前工作目录污染后续MATLAB回归。
clear run_system_fusion
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
