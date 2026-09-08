function test_system_fusion_stage_e_blind_multi_link_fusion()
% TEST_SYSTEM_FUSION_STAGE_E_BLIND_MULTI_LINK_FUSION 验证盲区跨链唯一航迹。
%
% =========================================================================
% 测试目标
% =========================================================================
% 本测试同时覆盖阶段E在线主流程和纯盲区航迹库更新器：
%   1. 四个雷达站的station_track_id均为1且报告同一盲区目标时，只建立一条
%      blind_track_id=20000的体系航迹；
%   2. 默认2/3盲区成员窗口达到确认后，对外只输出这一条航迹，并列出四条
%      地面批号绑定、四个贡献来源和四份互不平均的原始属性；
%   3. 四站基于冻结预测快照独立关联，诊断账本含四条跨站多对一确认关系；
%   4. 最佳来源只使用数据链采样新鲜度：候选连续两次明显更优才切换，切换
%      前后blind_track_id不变；测试不提供雷达站位置给纯更新器；
%   5. 故意给同一运动状态设置不同target_id_true仍会聚为一个目标，证明真值
%      不参与在线聚类；
%   6. A-B、B-C兼容但A-C不兼容时，完整一致性聚类不能把三者链式合并；
%   7. 同一个雷达站的两条成员即使状态完全相同也不能进入同一新生簇。
%
% =========================================================================
% 环境与副作用
% =========================================================================
% 在线集成场景在临时目录运行，隔离run_system_fusion的相对results写盘。
% onCleanup保证异常时也恢复工作目录、删除临时结果并清理persistent状态。

project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(fullfile(project_root, 'ground_truth')), '-begin');
addpath(fullfile(project_root, 'fusion'), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
mkdir(fullfile(test_directory, 'results'));
cleanup = onCleanup(@() cleanup_test_directory( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);

assert_integrated_four_station_blind_output();
assert_best_source_hysteresis_without_station_position();
assert_complete_consistency_newborn_clustering();
assert_same_station_members_do_not_share_newborn_track();

clear run_system_fusion
fprintf('TEST_SYSTEM_FUSION_STAGE_E_BLIND_MULTI_LINK_FUSION_OK\n');
end

function assert_integrated_four_station_blind_output()
% ASSERT_INTEGRATED_FOUR_STATION_BLIND_OUTPUT 验证主流程四站唯一盲区输出。
%
% 输入/输出：无。函数构造dt=1s、四站1Hz、零链路时延场景，运行t=0..3；
% 专项配置关闭预热，t=1形成第一次盲区证据，t=2第二次证据达到2/3确认。
% 断言覆盖最终system_tracks、逐站属性、空sensor_attrs和盲区诊断接口。
clear run_system_fusion
ref_lla = [30, 110, 1000];
station_ids = [1, 2, 3, 4];
sim_config = integrated_test_config(ref_lla, station_ids);
system_tracks = struct([]);
diagnostics = struct();
for time_second = 0:3
    sim_config.reset_tracks = time_second == 0;
    reports = integrated_ground_reports(time_second, station_ids);
    [system_tracks, ~, diagnostics] = run_system_fusion( ...
        struct([]), reports, sim_config);
end

blind_tracks = system_tracks([system_tracks.id] >= 20000);
assert(isscalar(blind_tracks) && blind_tracks.id == 20000, ...
    '四站同一盲区目标达到2/3后必须只输出blind_track_id=20000。');
track = blind_tracks(1);
assert(strcmp(track.status, 'confirmed') && ...
    strcmp(track.source, 'ground_datalink_fusion'), ...
    '阶段E盲区输出状态或统一source语义错误。');
assert(isequal(track.contributing_sources(:), ...
    {'GR1_datalink_1'; 'GR2_datalink_1'; ...
    'GR3_datalink_1'; 'GR4_datalink_1'}), ...
    '四站贡献来源必须按站号稳定列出且均包含本站批号。');

bindings = track.sensor_batch_bindings;
assert(isequal([bindings.sensor_id], 7:10) && ...
    isequal([bindings.sensor_batch_id], ones(1, 4)), ...
    '四站地面绑定必须发布sensor_id=7..10和各站station_track_id=1。');
reports = track.datalink_attribute_reports;
assert(isequal([reports.station_id], station_ids) && ...
    isequal([reports.station_track_id], ones(1, 4)) && ...
    isequal([reports.rcs], 11:14) && ...
    isequal([reports.type_code], station_ids) && ...
    isequal([reports.friendfoe], mod(station_ids, 3)) && ...
    isequal([reports.military], 1 + mod(station_ids, 2)), ...
    '盲区逐站属性报告未保留四份不同原始RCS或稳定复合身份。');
assert(all(arrayfun(@(item) item.association_count == 3, reports)), ...
    '四站盲区成员在t=1至t=3应各累计三次归属命中。');
assert(track.sensor_attrs.radar_info.rcs_meas == -1 && ...
    track.sensor_attrs.iff_code == -1, ...
    '阶段E不得把四站地面属性缝入聚合sensor_attrs。');

assert(isfield(diagnostics, 'blind_associations') && ...
    numel(diagnostics.blind_associations) == 4 && ...
    all([diagnostics.blind_associations.confirmed]), ...
    '盲区诊断必须发布四条跨站多对一确认归属。');
assert(all([diagnostics.blind_associations.blind_track_id] == 20000) && ...
    isequal([diagnostics.blind_associations.station_id], station_ids), ...
    '盲区诊断复合身份或统一blind_track_id错误。');
assert(isfield(diagnostics, 'blind_tracks') && ...
    isscalar(diagnostics.blind_tracks) && ...
    diagnostics.blind_tracks.confirmed_member_count == 4 && ...
    diagnostics.blind_tracks.primary_station_id == 1, ...
    '等新鲜度四站应确定性选择站1为初始主来源并保留四个确认成员。');
end

function assert_best_source_hysteresis_without_station_position()
% ASSERT_BEST_SOURCE_HYSTERESIS_WITHOUT_STATION_POSITION 验证纯数据链来源切换。
%
% 输入/输出：无。函数直接调用update_blind_track_bank，因此完全不向最佳来源
% 算法传入sim_config、雷达站位置或原始量测。四个复合成员状态相同但真值ID
% 故意不同；t=0、1确认后主来源为站1。t=2和t=3令站1携带明显更老的物理
% sample_time、站2保持最新：第一次优势只登记候选，第二次才切换到站2，ID
% 始终为20000。
[blind_tracks, association_db, ~, next_id, options] = ...
    empty_direct_blind_state();
platform_db = empty_platform_db();
for time_second = 0:1
    rx_tracks = four_direct_members(time_second, time_second, time_second);
    [blind_tracks, association_db, ~, next_id] = ...
        update_blind_track_bank(blind_tracks, association_db, rx_tracks, ...
        platform_db, next_id, time_second, options);
end
assert(isscalar(blind_tracks) && blind_tracks.id == 20000 && ...
    blind_tracks.primary_station_id == 1 && ...
    blind_tracks.ever_confirmed, ...
    '两次同状态报告后应确认唯一盲区20000并确定性选择站1。');

rx_tracks = four_direct_members(2, 0, 2);
[blind_tracks, association_db, ~, next_id] = ...
    update_blind_track_bank(blind_tracks, association_db, rx_tracks, ...
    platform_db, next_id, 2, options);
assert(blind_tracks.primary_station_id == 1 && ...
    blind_tracks.candidate_primary_station_id == 2 && ...
    blind_tracks.candidate_primary_count == 1, ...
    '站2第一次明显更新只能成为待确认候选，不能立即切换主来源。');

% 在下一份1 Hz数据链报文到达前插入一个50 Hz主循环步。输入缓存仍是t=2
% 的同一批数据，last_rx_time并不等于2.02；因此只能刷新预测，不能把同一
% 份站2报文再次解释成第二份连续优胜证据。
[blind_tracks, association_db, ~, next_id] = ...
    update_blind_track_bank(blind_tracks, association_db, rx_tracks, ...
    platform_db, next_id, 2.02, options);
assert(blind_tracks.primary_station_id == 1 && ...
    blind_tracks.candidate_primary_station_id == 2 && ...
    blind_tracks.candidate_primary_count == 1, ...
    '50 Hz重复刷新同一缓存报文时不得虚增最佳来源切换计数。');

rx_tracks = four_direct_members(3, 0, 3);
[blind_tracks, association_db, ~, ~] = ...
    update_blind_track_bank(blind_tracks, association_db, rx_tracks, ...
    platform_db, next_id, 3, options);
assert(blind_tracks.id == 20000 && ...
    blind_tracks.primary_station_id == 2 && ...
    blind_tracks.primary_switch_count == 1 && ...
    blind_tracks.candidate_primary_count == 0, ...
    '站2连续两次明显更新后应切换主来源，但不得改变blind_track_id。');

output = assemble_blind_system_tracks( ...
    blind_tracks, association_db, platform_db, 3);
assert(isscalar(output) && output.id == 20000 && ...
    output.target_id_true == 102, ...
    '真值只应在站2由在线时间信息选为主来源后复制到离线输出。');
end

function assert_complete_consistency_newborn_clustering()
% ASSERT_COMPLETE_CONSISTENCY_NEWBORN_CLUSTERING 验证链式兼容不会三者合并。
%
% 输入/输出：无。三个站成员的X方向位置依次为0、2000、4000m，协方差为
% diag([150m,30m/s]^2)。在门限200下A-B和B-C兼容，而A-C不兼容。完整
% 一致性聚类最多形成{A,B}+{C}，因此必须新建两条而不是一条盲区航迹。
[blind_tracks, association_db, ~, next_id, options] = ...
    empty_direct_blind_state();
rx_tracks = repmat(direct_rx_template(), 3, 1);
positions = [0, 2000, 4000];
for index = 1:3
    rx_tracks(index) = direct_rx_member( ...
        index, 1, positions(index), 0, index + 200);
end
[blind_tracks, association_db, rx_tracks, next_id, diagnostics] = ...
    update_blind_track_bank(blind_tracks, association_db, rx_tracks, ...
    empty_platform_db(), next_id, 0, options); %#ok<ASGLU>
assert(numel(blind_tracks) == 2 && ...
    isequal([blind_tracks.id], [20000, 20001]) && ...
    diagnostics.newborn_cluster_count == 2, ...
    '完整一致性聚类必须阻止A-B-C链式合并并建立两条候选航迹。');
end

function assert_same_station_members_do_not_share_newborn_track()
% ASSERT_SAME_STATION_MEMBERS_DO_NOT_SHARE_NEWBORN_TRACK 验证新生簇同站一对一。
%
% 输入/输出：无。站1航迹1和航迹2状态完全相同；即使6维距离为0，它们也
% 必须分别建立两个候选盲区体系ID，不能因数值相同进入同一新生簇。
[blind_tracks, association_db, ~, next_id, options] = ...
    empty_direct_blind_state();
rx_tracks = repmat(direct_rx_template(), 2, 1);
rx_tracks(1) = direct_rx_member(1, 1, 1000, 0, 301);
rx_tracks(2) = direct_rx_member(1, 2, 1000, 0, 302);
[blind_tracks, association_db, rx_tracks, next_id] = ...
    update_blind_track_bank(blind_tracks, association_db, rx_tracks, ...
    empty_platform_db(), next_id, 0, options); %#ok<ASGLU>
assert(numel(blind_tracks) == 2 && ...
    numel(unique([association_db.blind_track_id])) == 2, ...
    '同站两个站级成员不得共享同一个新生盲区体系航迹。');
end

function config = integrated_test_config(ref_lla, station_ids)
% INTEGRATED_TEST_CONFIG 构造阶段E四站1Hz零时延在线集成配置。
%
% 输入参考LLA和站号向量；输出dt=1s的最小sim_config。各站在仿真量测侧
% 需要pos_lla完成坐标转换，但阶段E最佳来源更新器不会接收或读取这些坐标。
radars = repmat(struct('id', 0, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 0)), 1, numel(station_ids));
for index = 1:numel(station_ids)
    radars(index).id = station_ids(index);
end
config = struct('dt', 1, 'ref_lla', ref_lla, ...
    'reset_tracks', true, 'ground_radars', radars, ...
    'system_fusion', struct( ...
    'datalink_interval_s', 1, 'default_datalink_latency_s', 0, ...
    'ground_track_reporting', permissive_reporting_options(), ...
    'blind_assoc', struct('window_m', 2, 'window_n', 3, ...
    'gate_threshold_6d', 200, 'member_timeout_s', 5, ...
    'track_delete_timeout_s', 10), ...
    'blind_state', struct('mode', 'best_source', ...
    'switch_confirm_count', 2, 'switch_score_margin', 0.10)));
end

function options = permissive_reporting_options()
% PERMISSIVE_REPORTING_OPTIONS 隔离阶段E盲区聚类与生产站级预热策略。
%
% 输出options让短时集成场景继续按既有时刻收到站级航迹；盲区M/N、冻结归属、
% 最佳来源和属性列举仍使用正式配置，一次性预热策略由专项测试负责。
options = struct('min_warmup_s', 0);
end

function reports = integrated_ground_reports(time_second, station_ids)
% INTEGRATED_GROUND_REPORTS 生成四站同一盲区目标的原始雷达量测。
%
% 输入采样时刻(s)和站号；输出每站一条检测。四站运动状态完全相同，RCS
% 分别为11..14，local_track_id故意取1001..1004以证明正式地面绑定发布的
% 是各站航迹库批号1，而不是原始传感器批号。
template = struct('sensor_id', 0, 'sensor_type', 'ground_radar', ...
    'time', time_second, 'updated', true, 'n_detections', 1, ...
    'detections', struct([]));
reports = repmat(template, 1, numel(station_ids));
for index = 1:numel(station_ids)
    station_id = station_ids(index);
    detection = struct('meas_type', 'range_az_el_rdot', ...
        'meas_value', [10e3, 0, 0, 0], ...
        'meas_cov', diag([30, 0.2 * pi / 180, ...
        0.2 * pi / 180, 3].^2), ...
        'local_track_id', 1000 + station_id, ...
        'target_id_true', 77, ...
        'attributes', struct('rcs', 10 + station_id, ...
        'type', station_id, 'friendfoe', mod(station_id, 3), ...
        'military', 1 + mod(station_id, 2), 'interClass', 1));
    reports(index).sensor_id = station_id;
    reports(index).detections = detection;
end
end

function [blind_tracks, association_db, rx_tracks, next_id, options] = ...
        empty_direct_blind_state()
% EMPTY_DIRECT_BLIND_STATE 构造不依赖雷达站坐标的纯阶段E测试初始状态。
%
% 输出空盲区库、空归属账本/接收缓存、20000起始ID和正式归一化配置。
% init配置只声明站号，不提供pos_lla，证明纯更新器与最佳来源选择不需要
% 雷达站位置；链路状态初始化对缺失站参数使用正式默认值。
config = struct('ground_radars', ...
    struct('id', num2cell(1:4)), ...
    'system_fusion', struct('blind_assoc', struct( ...
    'window_m', 2, 'window_n', 3, 'gate_threshold_6d', 200, ...
    'member_timeout_s', 5, 'track_delete_timeout_s', 10), ...
    'blind_state', struct('mode', 'best_source', ...
    'switch_confirm_count', 2, 'switch_score_margin', 0.10)));
state = init_system_fusion_state(config);
blind_tracks = state.blind_tracks_db;
association_db = state.blind_link_assoc_db;
rx_tracks = state.rx_link_tracks;
next_id = state.blind_next_id;
options = state.options;
end

function tracks = four_direct_members(current_time, station_one_sample, other_sample)
% FOUR_DIRECT_MEMBERS 构造四站同状态、不同真值探针的纯数据链成员。
%
% 输入当前接收时刻(s)、站1采样时刻(s)和站2..4采样时刻(s)；输出四条
% rx_link_tracks兼容记录。真值ID为101..104且故意冲突，算法仍应按运动状态
% 聚类；last_rx_time均等于current_time，表示本步确有新报文。
tracks = repmat(direct_rx_template(), 4, 1);
for station_id = 1:4
    if station_id == 1
        sample_time = station_one_sample;
    else
        sample_time = other_sample;
    end
    tracks(station_id) = direct_rx_member( ...
        station_id, 1, 1000, sample_time, 100 + station_id);
    tracks(station_id).last_rx_time = current_time;
end
end

function track = direct_rx_member( ...
        station_id, station_track_id, x_position, sample_time, truth_id)
% DIRECT_RX_MEMBER 构造一条不含雷达站位置的正式接收端成员。
%
% 输入站号、本站批号、ECEF测试X坐标(m)、采样时刻(s)和离线真值探针；输出
% 字段与rx_link_tracks一致的记录。协方差与数据链重构口径一致，速度为0。
track = direct_rx_template();
track.station_id = station_id;
track.station_track_id = station_track_id;
track.sample_time = sample_time;
track.last_rx_time = sample_time;
track.last_sequence_number = 1;
track.pos_ecef = [x_position, 0, 0];
track.vel_ecef = [0, 0, 0];
track.cov = diag([150, 150, 150, 30, 30, 30].^2);
track.source = sprintf('GR%d_datalink_%d', ...
    station_id, station_track_id);
track.rcs = 10 + station_id;
track.type_code = station_id;
track.friendfoe = mod(station_id, 3);
track.military = 1 + mod(station_id, 2);
track.datalink_rx_count = 1;
track.target_id_true = truth_id;
end

function track = direct_rx_template()
% DIRECT_RX_TEMPLATE 返回一条阶段E纯更新器测试接收缓存模板。
%
% 输出字段顺序与init_system_fusion_state中的rx_link_tracks一致，避免结构体数组
% 赋值字段不匹配。blind_track_id初始为NaN，由权威盲区账本投影更新。
track = struct('station_id', 0, 'station_track_id', 0, ...
    'sample_time', NaN, 'last_rx_time', NaN, ...
    'last_sequence_number', 0, 'blind_track_id', NaN, ...
    'pos_ecef', [NaN NaN NaN], 'vel_ecef', [NaN NaN NaN], ...
    'cov', nan(6), 'source', '', 'rcs', -1, 'type_code', -1, ...
    'friendfoe', -1, 'military', -1, 'datalink_rx_count', 0, ...
    'target_id_true', -1);
end

function entries = empty_platform_db()
% EMPTY_PLATFORM_DB 创建字段稳定的空平台关联账本供纯盲区测试使用。
%
% 输出0×1结构体数组。阶段E候选过滤只读取station_id/station_track_id；其余
% 字段保持与正式平台账本一致，防止测试使用普通[]掩盖schema问题。
entries = repmat(struct('station_id', 0, 'station_track_id', 0, ...
    'platform_id', 0, 'window', false(1, 3), 'window_ptr', 1, ...
    'confirmed', false, 'last_update_time', NaN, ...
    'last_sample_time', NaN, 'association_count', 0), 0, 1);
end

function cleanup_test_directory(original_directory, test_directory)
% CLEANUP_TEST_DIRECTORY 恢复目录并删除阶段E集成测试产生的临时文件。
%
% 输入原工作目录和临时目录。函数由onCleanup调用，不论断言成功或异常均清理
% run_system_fusion persistent状态；只删除本测试自己创建的明确临时目录。
clear run_system_fusion
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
