function test_system_fusion_stage_d_multi_station_platform_association()
% TEST_SYSTEM_FUSION_STAGE_D_MULTI_STATION_PLATFORM_ASSOCIATION 验证多站对一平台关联。
%
% 测试目标：
%   阶段D要求四个雷达站的独立数据链航迹可以同时确认关联到同一
%   条平台航迹，但对外仍只发布一条平台system_track。测试同时验收：
%     1. 每站独立从station_track_id=1起批，跨站同号不串账；
%     2. 四站对平台航迹101均通过2/3确认，账本存在四条跨站多对一记录；
%     3. 平台输出保留机载绑定，并增加sensor_id=7..10的四个地面绑定；
%     4. contributing_sources列出四个含站号和站级批号的数据链来源；
%     5. datalink_attribute_reports按站号稳定列出四份未平均的原始RCS；
%     6. 平台pos_ecef、vel_ecef、cov和sensor_attrs不被地面数据链改写；
%     7. 微观日志、耗时日志和原始地面日志保留旧字段，并新增复合身份接口。
%
% 测试时序：
%   dt=1s，四条链路的发送间隔和时延分别为1s和0s；专项配置把一次性预热
%   设为0，因此站级航迹从t=1首个发送边界进入报文。平台关联在连续两次命中
%   后达到2/3确认；测试运行到t=4s，每站关系共经历四次成功结算。
%
% 隔离与真值边界：
%   测试在临时目录运行，不覆盖工程results。target_id_true只用于验证离线日志
%   是否正确，不参与代价矩阵、M/N窗口或输出组装。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(fullfile(project_root, 'ground_truth')), '-begin');
addpath(fullfile(project_root, 'fusion'), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_test_directory( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);
% 统一回归入口会把工程results目录加入MATLAB搜索路径。因此本测试不能
% 依赖exist('results','dir')判断自己的隔离目录是否存在，而是在调用被测函数前
% 显式创建临时results。生产结果路径的集中解析属于阶段G。
mkdir(fullfile(test_directory, 'results'));
clear run_system_fusion

ref_lla = [30, 110, 1000];
station_ids = [1, 2, 3, 4];
sim_config = stage_d_test_config(ref_lla, station_ids);
station_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
target_ecef = ned_to_ecef([10e3, 0, 0], station_ecef, ref_lla);

system_tracks = struct([]);
diagnostics = struct();
expected_platform = stage_d_platform_track(0, target_ecef);
for time_second = 0:4
    sim_config.reset_tracks = time_second == 0;
    expected_platform = stage_d_platform_track(time_second, target_ecef);
    reports = stage_d_ground_reports(time_second, station_ids);
    [system_tracks, ~, diagnostics] = run_system_fusion( ...
        expected_platform, reports, sim_config);
end

platform_track = track_by_id(system_tracks, 101);
assert_platform_state_unchanged(platform_track, expected_platform);
assert_multi_station_bindings(platform_track, station_ids);
assert_multi_station_sources(platform_track, station_ids);
assert_multi_station_attribute_reports(platform_track, station_ids);
assert_multi_station_ledger(diagnostics, station_ids);
assert_stage_d_log_interfaces(test_directory, station_ids);

% 另起一轮单独验证惩罚隔离：GR1航迹1和GR2航迹1的数值批号都是1，
% 但GR2目标远离唯一平台航迹并持续被拒绝。GR2的未匹配结算不得因为
% ground_id数值相同而向GR1的账本窗口推入false。
assert_cross_station_penalty_isolation(ref_lla, target_ecef);

clear run_system_fusion
fprintf('TEST_SYSTEM_FUSION_STAGE_D_MULTI_STATION_PLATFORM_ASSOCIATION_OK\n');
end

function assert_cross_station_penalty_isolation(ref_lla, target_ecef)
% ASSERT_CROSS_STATION_PENALTY_ISOLATION 验证未匹配惩罚不跨站作用于同号航迹。
%
% 输入：
%   ref_lla     - 测试雷达站和坐标转换的WGS-84参考点；
%   target_ecef - 与GR1目标和平台航迹101一致的ECEF位置，单位m。
%
% 输出：
%   无。通过assert验证最终账本与平台输出。
%
% 场景：
%   GR1和GR2在reset后都从station_track_id=1起批。GR1航迹位于10km处，
%   可关联平台101；GR2航迹位于40km处，在T2TF门外。如果全局罚机制仅按
%   station_track_id查找，GR2航迹1的拒绝会破坏GR1的2/3确认。
clear run_system_fusion
station_ids = [1, 2];
sim_config = stage_d_test_config(ref_lla, station_ids);
system_tracks = struct([]);
diagnostics = struct();
for time_second = 0:4
    sim_config.reset_tracks = time_second == 0;
    reports = stage_d_isolation_reports(time_second);
    [system_tracks, ~, diagnostics] = run_system_fusion( ...
        stage_d_platform_track(time_second, target_ecef), ...
        reports, sim_config);
end
platform_track = track_by_id(system_tracks, 101);
bindings = platform_track.sensor_batch_bindings;
assert(any([bindings.sensor_id] == 7) && ...
    ~any([bindings.sensor_id] == 8), ...
    '跨站同号惩罚隔离失效：GR1绑定丢失或GR2被错误发布。');
confirmed = diagnostics.platform_associations( ...
    [diagnostics.platform_associations.confirmed]);
assert(isscalar(confirmed) && confirmed.station_id == 1 && ...
    confirmed.station_track_id == 1 && confirmed.platform_id == 101, ...
    'GR2航迹1的未匹配惩罚错误降级了GR1同号账本。');
end

function reports = stage_d_isolation_reports(time_second)
% STAGE_D_ISOLATION_REPORTS 构造一近一远的两站同号航迹惩罚隔离量测。
%
% 输入：
%   time_second - 当前采样时刻，单位s。
%
% 输出：
%   reports     - 1×2 ground_radar报告；GR1量测距离10km的真值7，GR2
%                 量测距离40km的真值8。两站均从本站批号1建轨。
%
% 约束：
%   两条量测使用不同local_track_id和真值仅为诊断；在线关联仍只使用
%   运动状态、协方差、站号和正式站级批号。
reports = repmat(struct( ...
    'sensor_id', 0, 'sensor_type', 'ground_radar', ...
    'time', time_second, 'updated', true, ...
    'n_detections', 1, 'detections', struct([])), 1, 2);
for station_id = 1:2
    range_m = 10e3;
    truth_id = 7;
    if station_id == 2
        range_m = 40e3;
        truth_id = 8;
    end
    reports(station_id).sensor_id = station_id;
    reports(station_id).detections = struct( ...
        'meas_type', 'range_az_el_rdot', ...
        'meas_value', [range_m, 0, 0, 0], ...
        'meas_cov', diag([30, 0.2 * pi / 180, ...
            0.2 * pi / 180, 3].^2), ...
        'local_track_id', 2000 + station_id, ...
        'target_id_true', truth_id, ...
        'attributes', struct('rcs', 20 + station_id, ...
        'type', station_id, 'friendfoe', mod(station_id, 3), ...
        'military', 1 + mod(station_id, 2), 'interClass', 1));
end
end

function sim_config = stage_d_test_config(ref_lla, station_ids)
% STAGE_D_TEST_CONFIG 构造四站多对一平台关联的最小正式配置。
%
% 输入：
%   ref_lla     - 1×3 WGS-84参考点[lat(deg), lon(deg), alt(m)]；
%   station_ids - 1×N雷达站正整数编号，本测试使用[1,2,3,4]。
%
% 输出：
%   sim_config  - dt=1s、逐站0s时延、1s发送、2/3平台确认和5s超时的
%                 最小仿真配置。
%
% 约束：
%   雷达站配置数组顺序在本测试中与station_ids一致，但运行程序仍必须
%   使用radar.id而不是数组下标确定站身份。
radars = repmat(struct('id', 0, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 0)), 1, numel(station_ids));
for station_index = 1:numel(station_ids)
    radars(station_index).id = station_ids(station_index);
end
sim_config = struct( ...
    'dt', 1, ...
    'ref_lla', ref_lla, ...
    'reset_tracks', true, ...
    'ground_radars', radars, ...
    'system_fusion', struct( ...
        'datalink_interval_s', 1, ...
        'default_datalink_latency_s', 0, ...
        'ground_track_reporting', permissive_reporting_options(), ...
        'platform_assoc', struct( ...
            'window_m', 2, 'window_n', 3, 'timeout_s', 5)));
end

function options = permissive_reporting_options()
% PERMISSIVE_REPORTING_OPTIONS 隔离阶段D多站平台关联与生产默认预热。
%
% 输出options保持原定向场景在短仿真内产生数据链航迹，使断言只验证逐站
% 一对一结算、确认窗口和属性列举，不重复测试一次性预热策略。
options = struct('min_warmup_s', 0);
end

function reports = stage_d_ground_reports(time_second, station_ids)
% STAGE_D_GROUND_REPORTS 构造四个站对同一静止目标的同步量测报告。
%
% 输入：
%   time_second - 当前物理采样时刻，单位s；
%   station_ids - 需要生成量测的雷达站编号。
%
% 输出：
%   reports     - 1×N ground_radar量测数组。每站观测距离10km、方位/仰角
%                 /径向速度均为0的同一目标，但上报不同RCS。
%
% 身份与属性设计：
%   local_track_id=1000+station_id故意与正式station_track_id=1不同，验证
%   测试飞线没有恢复。RCS=10+station_id用于验证各站属性没有求平均。
template = struct( ...
    'sensor_id', 0, ...
    'sensor_type', 'ground_radar', ...
    'time', time_second, ...
    'updated', true, ...
    'n_detections', 1, ...
    'detections', struct([]));
reports = repmat(template, 1, numel(station_ids));
for station_index = 1:numel(station_ids)
    station_id = station_ids(station_index);
    reports(station_index).sensor_id = station_id;
    reports(station_index).detections = struct( ...
        'meas_type', 'range_az_el_rdot', ...
        'meas_value', [10e3, 0, 0, 0], ...
        'meas_cov', diag([30, 0.2 * pi / 180, ...
            0.2 * pi / 180, 3].^2), ...
        'local_track_id', 1000 + station_id, ...
        'target_id_true', 7, ...
        'attributes', struct('rcs', 10 + station_id, ...
        'type', station_id, 'friendfoe', mod(station_id, 3), ...
        'military', 1 + mod(station_id, 2), 'interClass', 1));
end
end

function track = stage_d_platform_track(time_second, target_ecef)
% STAGE_D_PLATFORM_TRACK 构造一条与四站地面航迹对应的平台航迹。
%
% 输入：
%   time_second - 平台航迹当前时标，单位s；
%   target_ecef - 1×3静止目标ECEF位置，单位m。
%
% 输出：
%   track       - platform_id=101的确认航迹，包含一条机载sensor_id=1绑定和
%                 一个只能来自平台模块的sensor_attrs标记。
%
% 验收用途：
%   本函数每帧重新构造输入，使测试可精确判断体系模块是否越权改写
%   平台位置、速度、协方差或sensor_attrs。
onboard_binding = struct( ...
    'sensor_id', 1, ...
    'sensor_name', 'radar', ...
    'sensor_batch_id', 17, ...
    'platform_fusion_batch_id', 101, ...
    'last_association_time', time_second, ...
    'association_count', 9);
track = struct( ...
    'id', 101, ...
    'time', time_second, ...
    'pos_ecef', target_ecef, ...
    'vel_ecef', [0, 0, 0], ...
    'cov', diag([100, 110, 120, 20, 21, 22].^2), ...
    'status', 'confirmed', ...
    'source', 'radar+eoir', ...
    'contributing_sources', {{'radar+eoir'}}, ...
    'sensor_attrs', struct('platform_marker', 4321), ...
    'sensor_batch_bindings', onboard_binding, ...
    'target_id_true', 7);
end

function track = track_by_id(tracks, track_id)
% TRACK_BY_ID 从体系输出中取得指定数值ID的唯一航迹。
%
% 输入：
%   tracks   - system_tracks结构体数组；
%   track_id - 期望存在且唯一的体系/平台航迹ID。
%
% 输出：
%   track    - 指定ID的1×1航迹。
%
% 异常行为：
%   未找到或同时找到多条时立即使测试失败，因为四站多对一后对外必须
%   仍只存在一条平台目标。
indices = find([tracks.id] == track_id);
assert(isscalar(indices), ...
    '体系输出中航迹%d的数量不是1。', track_id);
track = tracks(indices);
end

function assert_platform_state_unchanged(actual, expected)
% ASSERT_PLATFORM_STATE_UNCHANGED 校验体系模块未改写平台运动状态与属性。
%
% 输入：
%   actual   - 最终system_tracks中的平台航迹；
%   expected - 同一仿真帧传入run_system_fusion的平台航迹。
%
% 验收字段：
%   pos_ecef、vel_ecef和cov必须数值完全一致；source仍是平台主来源；
%   sensor_attrs中的platform_marker必须保留，且不得出现地面RCS填充字段。
assert(isequal(actual.pos_ecef, expected.pos_ecef) && ...
    isequal(actual.vel_ecef, expected.vel_ecef) && ...
    isequal(actual.cov, expected.cov), ...
    '阶段D不得修改平台航迹位置、速度或协方差。');
assert(strcmp(actual.source, expected.source), ...
    '平台source必须保留平台级主来源。');
assert(isequal(actual.sensor_attrs, expected.sensor_attrs), ...
    '地面数据链属性不得填入或改写平台sensor_attrs。');
end

function assert_multi_station_bindings(platform_track, station_ids)
% ASSERT_MULTI_STATION_BINDINGS 校验平台航迹的机载与四站数据链批号绑定。
%
% 输入：
%   platform_track - 已完成阶段D贡献重建的平台system_track；
%   station_ids    - 期望发布地面来源的站号数组。
%
% 验收规则：
%   sensor_id=1的机载批号17保留；对每个站k，sensor_id=6+k、sensor_name
%   ='groundk'、sensor_batch_id=1。量测local_track_id=1000+k和20000+盲区ID都
%   不得进入平台地面绑定。
bindings = platform_track.sensor_batch_bindings;
assert(numel(bindings) == numel(station_ids) + 1, ...
    '平台航迹应包含1条机载绑定和%d条地面绑定。', numel(station_ids));
onboard = bindings([bindings.sensor_id] == 1);
assert(isscalar(onboard) && onboard.sensor_batch_id == 17, ...
    '阶段D贡献重建丢失或改写了机载批号绑定。');
assert(onboard.platform_fusion_batch_id == platform_track.id, ...
    '阶段D不得丢失机载绑定的平台融合批号。');
for station_id = station_ids
    item = bindings([bindings.sensor_id] == 6 + station_id);
    assert(isscalar(item) && item.sensor_batch_id == 1 && ...
        item.platform_fusion_batch_id == platform_track.id && ...
        strcmp(item.sensor_name, sprintf('ground%d', station_id)), ...
        '雷达站%d的正式站级批号绑定错误。', station_id);
end
end

function assert_multi_station_sources(platform_track, station_ids)
% ASSERT_MULTI_STATION_SOURCES 校验source与contributing_sources的阶段D语义。
%
% 输入：
%   platform_track - 待检查的平台system_track；
%   station_ids    - 期望出现的地面站号。
%
% 验收规则：
%   source仍为'radar+eoir'；contributing_sources中该平台来源只出现一次，
%   并且每站分别出现'GRk_datalink_1'，不能把四站合并为一个模糊来源。
assert(strcmp(platform_track.source, 'radar+eoir'), ...
    '平台主source被数据链来源覆盖。');
sources = platform_track.contributing_sources;
assert(sum(strcmp(sources, 'radar+eoir')) == 1, ...
    '平台级来源在contributing_sources中缺失或重复。');
for station_id = station_ids
    expected_source = sprintf('GR%d_datalink_1', station_id);
    assert(sum(strcmp(sources, expected_source)) == 1, ...
        '平台贡献来源缺少%s或出现重复。', expected_source);
end
end

function assert_multi_station_attribute_reports(platform_track, station_ids)
% ASSERT_MULTI_STATION_ATTRIBUTE_REPORTS 校验逐站原始属性的列举式输出。
%
% 输入：
%   platform_track - 待检查的平台system_track；
%   station_ids    - 期望报告的站号，本测试为[1,2,3,4]。
%
% 验收规则：
%   报告数量等于站数且按station_id升序；每份r报告的station_track_id=1、
%   source='GRk_datalink_1'、rcs=10+k。若体系层对RCS求平均，四份报告
%   将无法同时通过该断言。
reports = platform_track.datalink_attribute_reports;
assert(numel(reports) == numel(station_ids), ...
    '平台航迹未按站列出全部原始数据链属性。');
assert(isequal([reports.station_id], station_ids), ...
    '逐站属性报告未按station_id稳定排序。');
for report_index = 1:numel(reports)
    station_id = station_ids(report_index);
    report = reports(report_index);
    assert(report.station_track_id == 1 && ...
        strcmp(report.source, sprintf('GR%d_datalink_1', station_id)) && ...
        abs(report.rcs - (10 + station_id)) < 1e-12 && ...
        report.type_code == station_id && ...
        report.friendfoe == mod(station_id, 3) && ...
        report.military == 1 + mod(station_id, 2) && ...
        report.association_count == 4, ...
        '雷达站%d的原始属性、来源身份或关联次数错误。', station_id);
end
end

function assert_multi_station_ledger(diagnostics, station_ids)
% ASSERT_MULTI_STATION_LEDGER 校验可选诊断输出中的平台复合关联快照。
%
% 输入：
%   diagnostics - run_system_fusion第三输出；
%   station_ids - 期望与platform_id=101确认关联的全部站号。
%
% 验收规则：
%   快照必须显式含station_track_id，并且四条(1,1,101)..(4,1,101)记录
%   同时confirmed=true。这一断言直接验证“跨站多对一”没有被旧的全局
%   platform_claimed限制阻断。
assert(isfield(diagnostics, 'platform_associations'), ...
    '阶段D诊断输出缺少platform_associations接口。');
ledger = diagnostics.platform_associations;
confirmed = ledger([ledger.confirmed] & [ledger.platform_id] == 101);
assert(numel(confirmed) == numel(station_ids), ...
    '平台航迹101未同时保留四个已确认站级成员。');
actual_pairs = sortrows([[confirmed.station_id]', ...
    [confirmed.station_track_id]']);
expected_pairs = [station_ids(:), ones(numel(station_ids), 1)];
assert(isequal(actual_pairs, expected_pairs), ...
    '平台复合关联账本身份与四站独立批号不一致。');
end

function assert_stage_d_log_interfaces(test_directory, station_ids)
% ASSERT_STAGE_D_LOG_INTERFACES 校验旧分析可读性与新多站数据完整性。
%
% 输入：
%   test_directory - 本次定向测试的临时工作目录；
%   station_ids    - 期望出现在日志中的雷达站编号。
%
% 验收范围：
%   1. t2tf_micro_log.mat仍含既有变量名，并升级为保护关联接口schema_version=7；
%   2. 旧time/ground_id字段保留，新station_track_id/packet_sequence/分配方式字段已填充；
%   3. t2tf_metrics_log.mat仍含t2tf_eval_metrics.algo_time_ms，并可按站和包序号分组；
%   4. t2tf_raw_gr_log.mat仍保留tracks.id，并新增station_track_id别名和复合键元数据。
%
% 兼容边界：
%   本函数不调用或修改旧分析脚本。它保证旧必需字段不会消失，也保证后续
%   脚本升级为(station_id, station_track_id)分组时不需重新运行仿真补数据。
results_directory = fullfile(test_directory, 'results');

micro = load(fullfile(results_directory, 't2tf_micro_log.mat'), ...
    't2tf_micro_logs', 't2tf_micro_log_meta');
assert(micro.t2tf_micro_log_meta.schema_version == 7 && ...
    micro.t2tf_micro_log_meta.multi_station_extension_version >= 2 && ...
    isequal(micro.t2tf_micro_log_meta.multi_station_ground_identity_fields, ...
        {'station_id', 'station_track_id'}), ...
    '微观日志未提供保护关联接口schema v7和多站复合身份声明。');
events = micro.t2tf_micro_logs;
required_event_fields = {'time', 'ground_id', 'station_id', ...
    'station_track_id', 'packet_sequence', 'arrival_time', ...
    'association_stage', 'assignment_method', 'source', 'rcs', ...
    'type_code', 'friendfoe', 'military'};
assert(all(isfield(events, required_event_fields)), ...
    '阶段D微观日志缺少旧兼容字段或新多站扩展字段。');
latest_events = events(abs([events.time] - 4) < 1e-9 & ...
    [events.platform_id] == 101);
assert(isequal(sort([latest_events.station_id]), station_ids) && ...
    all([latest_events.station_track_id] == [latest_events.ground_id]) && ...
    all(strcmp({latest_events.assignment_method}, 'weighted_proposal')), ...
    '微观日志未逐站记录新策略的最新加权候选事件。');

metrics = load(fullfile(results_directory, 't2tf_metrics_log.mat'), ...
    't2tf_eval_metrics', 't2tf_metrics_log_meta');
assert(isfield(metrics.t2tf_eval_metrics, 'algo_time_ms') && ...
    all(isfield(metrics.t2tf_eval_metrics, ...
        {'station_id', 'packet_sequence', 'sample_time'})) && ...
    metrics.t2tf_metrics_log_meta.schema_version == 6 && ...
    metrics.t2tf_metrics_log_meta.multi_station_extension_version >= 2, ...
    '耗时日志未保留旧algo_time_ms或新逐站报文身份。');

raw = load(fullfile(results_directory, 't2tf_raw_gr_log.mat'), ...
    't2tf_raw_gr_logs', 't2tf_raw_gr_log_meta');
latest_frame = raw.t2tf_raw_gr_logs(end);
assert(all(isfield(latest_frame.tracks, ...
    {'station_id', 'id', 'station_track_id'})) && ...
    all([latest_frame.tracks.id] == ...
        [latest_frame.tracks.station_track_id]) && ...
    isequal(raw.t2tf_raw_gr_log_meta.ground_identity_fields, ...
        {'station_id', 'station_track_id'}), ...
    '原始地面日志未保留旧id或新复合身份接口。');
end

function cleanup_test_directory(original_directory, test_directory)
% CLEANUP_TEST_DIRECTORY 清理阶段D定向测试的临时工作目录。
%
% 输入：
%   original_directory - 测试开始前的MATLAB工作目录；
%   test_directory     - 测试创建的临时目录。
%
% 输出：
%   无。
%
% 异常与安全：
%   首先恢复原工作目录，然后仅递归删除tempname创建的已知测试目录。
%   目录已被外部清理时静默跳过。无论断言成功或失败，onCleanup都会调用
%   本函数，避免影响后续回归用例的相对路径。
cd(original_directory);
clear run_system_fusion
if exist(test_directory, 'dir')
    rmdir(test_directory, 's');
end
end
