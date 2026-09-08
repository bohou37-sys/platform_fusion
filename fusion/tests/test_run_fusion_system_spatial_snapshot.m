function test_run_fusion_system_spatial_snapshot()
% TEST_RUN_FUSION_SYSTEM_SPATIAL_SNAPSHOT 验证1 Hz体系输出轻量空间快照。
%
% 测试范围：
%   1. run_fusion在既有t2tf_3d_spatial_log中为每个快照保留system_tracks字段；
%   2. 地面目标完成站级起批、数据链传输和盲区M/N确认后，空间日志包含非空
%      体系最终输出，而不仅是raw ground_tracks；
%   3. 单条快照只发布离线空间诊断所需字段，不复制cov、sensor_attrs、逐站
%      属性报告或批号绑定等大对象；
%   4. 新增字段不要求GUI读取，也不改变run_fusion的四个正式输出。
%
% 隔离：
%   测试在tempname目录运行并预建results，结束后恢复原工作目录、清除被测函数
%   persistent状态并删除临时目录，不接触工程正式results。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
mkdir(fullfile(test_directory, 'results'));
cleanup_guard = onCleanup(@() cleanup_test_environment( ... %#ok<NASGU>
    original_directory, test_directory));
cd(test_directory);
clear run_fusion run_platform_fusion run_system_fusion;

sim_config = default_sim_config();
sim_config.dt = 1;
sim_config.t_total = 6;
sim_config.n_steps = 6;
sim_config.ground_radars = sim_config.ground_radars(1);
sim_config.ground_radars(1).params.datalink_latency = 0;
sim_config.system_fusion.default_datalink_latency_s = 0;
sim_config.system_fusion.datalink_interval_s = 1;
sim_config.system_fusion.result_save_interval_s = 1;
% 本测试只验证空间日志接口，显式关闭生产默认的10s预热以维持6s定向时序；
% 上报门控行为由test_system_fusion_ground_track_reporting_gate专项覆盖。
sim_config.system_fusion.ground_track_reporting = struct( ...
    'min_warmup_s', 0);
sim_config.memory_monitor.enabled = false;

for current_time = 0:5
    sim_config.reset_tracks = current_time == 0;
    ownship_state = struct( ...
        'pos_ecef', wgs84_to_ecef(sim_config.ref_lla(1), ...
            sim_config.ref_lla(2), sim_config.ref_lla(3)), ...
        'pos_lla', sim_config.ref_lla, 'vel_ecef', [0, 0, 0], ...
        'attitude', [0, 0, 0], 'time', current_time, ...
        'step', current_time + 1);
    preprocessed = struct( ...
        'onboard_meas', [], ...
        'ground_radar_meas', ground_report(current_time), ...
        'ownship_state', ownship_state, ...
        'time', current_time, 'step', current_time + 1);
    [tracks, identity, threat, diagnostics] = ...
        run_fusion(preprocessed, sim_config); %#ok<ASGLU>
end

log_file = fullfile(test_directory, 'results', ...
    't2tf_3d_spatial_log.mat');
assert(exist(log_file, 'file') == 2, ...
    'run_fusion必须继续生成既有1 Hz三维空间日志。');
saved = load(log_file, 't2tf_3d_spatial_log');
snapshots = saved.t2tf_3d_spatial_log.snapshots;
assert(numel(snapshots) == 6 && isfield(snapshots, 'system_tracks'), ...
    '每个1 Hz空间快照都必须包含体系最终输出字段。');

nonempty_mask = arrayfun(@(item) isstruct(item.system_tracks) && ...
    ~isempty(item.system_tracks), snapshots);
assert(any(nonempty_mask), ...
    '站级起批及盲区确认完成后，system_tracks空间快照不应始终为空。');
snapshot_tracks = snapshots(find(nonempty_mask, 1, 'last')).system_tracks;
required_fields = {'id', 'time', 'pos_ecef', 'vel_ecef', 'status', ...
    'source', 'is_blind_output', 'target_id_true'};
for field_index = 1:numel(required_fields)
    assert(isfield(snapshot_tracks, required_fields{field_index}), ...
        '体系空间快照缺少轻量诊断字段%s。', required_fields{field_index});
end
for forbidden_field = {'cov', 'sensor_attrs', 'sensor_batch_bindings', ...
        'datalink_attribute_reports'}
    assert(~isfield(snapshot_tracks, forbidden_field{1}), ...
        '体系空间快照不得复制大字段%s。', forbidden_field{1});
end
assert(any([snapshot_tracks.is_blind_output]) && ...
    any([snapshot_tracks.target_id_true] == 7), ...
    '测试目标应以20000+盲区体系输出及真值探针7写入轻量快照。');

fprintf('TEST_RUN_FUSION_SYSTEM_SPATIAL_SNAPSHOT_OK\n');
end

function report = ground_report(current_time)
% GROUND_REPORT 构造单站同一目标的1 Hz地面雷达报告。
%
% 输入current_time为报告物理时刻(s)；输出符合预处理接口的1×1量测报告。
% local_track_id仅是上游探针，正式站级起批仍由体系模块自行分配。
detection = struct( ...
    'meas_type', 'range_az_el_rdot', ...
    'meas_value', [10e3, 0, 0, 0], ...
    'meas_cov', diag([30, 0.2 * pi / 180, ...
        0.2 * pi / 180, 3].^2), ...
    'local_track_id', 7001, 'target_id_true', 7, ...
    'attributes', struct('rcs', 5, 'type', 2, ...
        'friendfoe', 2, 'military', 1, 'interClass', 1));
report = struct('sensor_id', 1, 'sensor_type', 'ground_radar', ...
    'time', current_time, 'updated', true, 'n_detections', 1, ...
    'detections', detection);
end

function cleanup_test_environment(original_directory, test_directory)
% CLEANUP_TEST_ENVIRONMENT 恢复目录并删除本测试创建的临时文件。
%
% 输入原工作目录和已知tempname目录。先清除三个融合入口的persistent状态，
% 再回到原目录并递归删除仅由本测试创建的临时目录。
clear run_fusion run_platform_fusion run_system_fusion;
cd(original_directory);
if exist(test_directory, 'dir') == 7
    rmdir(test_directory, 's');
end
end
