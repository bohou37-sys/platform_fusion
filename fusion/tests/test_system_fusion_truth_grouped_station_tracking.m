function test_system_fusion_truth_grouped_station_tracking()
% TEST_SYSTEM_FUSION_TRUTH_GROUPED_STATION_TRACKING 验证固定真值分组站级滤波。
%
% 职责：
%   验证地面雷达站级航迹生成已经彻底绕开GNN/Hungarian空间关联，并以
%   (station_id,target_id_true)确定原始量测归属，同时保留本站独立批号、
%   卡尔曼滤波、短时漏检保持、超时删除和重新起批语义。
%
% 输入/输出：
%   无。测试自行构造1 Hz地面雷达球坐标量测；全部断言通过时打印完成标志，
%   失败时由assert或被测函数异常终止。
%
% 隔离与单位：
%   测试在临时目录保存体系日志，结束后恢复工作目录并删除临时文件。距离m、
%   角度rad、时间s。target_id_true只用于本站量测分组和断言，不参与下游
%   平台关联或盲区聚类。

project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_test_directory( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);

ref_lla = [30, 110, 1000];
sim_config = test_config(ref_lla);

% 两个目标在连续三帧中交换远近位置。旧空间关联可能交换身份或因大跳变
% 重新起批；真值分组后，批号1必须始终属于T7，批号2必须始终属于T8。
clear run_system_fusion
ranges_by_time = [10e3, 30e3; 29e3, 11e3; 12e3, 28e3];
raw_tracks = struct([]);
for sample_index = 1:size(ranges_by_time, 1)
    sample_time = sample_index - 1;
    sim_config.reset_tracks = sample_time == 0;
    detections = [ ...
        detection_template(ranges_by_time(sample_index, 1), 0.00, 7), ...
        detection_template(ranges_by_time(sample_index, 2), 0.02, 8)];
    [~, raw_tracks] = run_system_fusion( ...
        [], station_report(sample_time, detections), sim_config);
end
assert(numel(raw_tracks) == 2, ...
    '两个连续真值序列在三次命中后应只形成两条确认站级航迹。');
assert_track_truth(raw_tracks, 1, 7);
assert_track_truth(raw_tracks, 2, 8);

% 一次真实空扫描只增加漏检计数，不应删除或改变已经确认的批号；恢复命中后
% T7仍使用批号1。
sim_config.reset_tracks = false;
[~, raw_tracks] = run_system_fusion( ...
    [], station_report(3, struct([])), sim_config);
assert_track_truth(raw_tracks, 1, 7);
[~, raw_tracks] = run_system_fusion([], station_report(4, ...
    detection_template(15e3, 0.01, 7)), sim_config);
assert_track_truth(raw_tracks, 1, 7);

% 连续六次真实空扫描超过MISS_DELETE=5后删除；同一真值再次出现应使用新的
% 本站批号，而不是永久把真值ID直接当成对外批号。
clear run_system_fusion
for sample_time = 0:2
    sim_config.reset_tracks = sample_time == 0;
    [~, raw_tracks] = run_system_fusion([], station_report(sample_time, ...
        detection_template(10e3 + sample_time * 100, 0, 7)), sim_config);
end
assert_track_truth(raw_tracks, 1, 7);
for sample_time = 3:8
    sim_config.reset_tracks = false;
    [~, raw_tracks] = run_system_fusion( ...
        [], station_report(sample_time, struct([])), sim_config);
end
assert(isempty(raw_tracks), ...
    '连续六次真实扫描漏检后，旧站级航迹必须按既有生命周期删除。');
for sample_time = 9:11
    [~, raw_tracks] = run_system_fusion([], station_report(sample_time, ...
        detection_template(12e3 + sample_time * 100, 0, 7)), sim_config);
end
assert_track_truth(raw_tracks, 2, 7);

% 真值缺失以及同站同帧同真值重复都必须显式报错，不能静默退回空间关联。
clear run_system_fusion
sim_config.reset_tracks = true;
missing_truth_detection = rmfield( ...
    detection_template(10e3, 0, 7), 'target_id_true');
assert_error_identifier(@() run_system_fusion([], ...
    station_report(0, missing_truth_detection), sim_config), ...
    'run_system_fusion:InvalidGroundTruthId');

clear run_system_fusion
sim_config.reset_tracks = true;
duplicate_detections = [ ...
    detection_template(10e3, 0, 7), ...
    detection_template(11e3, 0.01, 7)];
assert_error_identifier(@() run_system_fusion([], ...
    station_report(0, duplicate_detections), sim_config), ...
    'run_system_fusion:DuplicateGroundTruthMeasurement');

clear run_system_fusion
fprintf('TEST_SYSTEM_FUSION_TRUTH_GROUPED_STATION_TRACKING_OK\n');
end

function sim_config = test_config(ref_lla)
% TEST_CONFIG 构造固定真值分组站级滤波测试的最小仿真配置。
%
% 输入：
%   ref_lla   - 雷达站WGS-84位置[lat(deg),lon(deg),alt(m)]。
%
% 输出：
%   sim_config- 1 s步长、单雷达站、零链路时延和零预热的配置struct。零预热
%               只为缩短测试，不改变生产默认10 s规则。
radar = struct('id', 1, 'pos_lla', ref_lla, ...
    'params', struct('datalink_latency', 0));
sim_config = struct( ...
    'dt', 1, ...
    'ref_lla', ref_lla, ...
    'reset_tracks', true, ...
    'ground_radars', radar, ...
    'system_fusion', struct( ...
        'datalink_interval_s', 1, ...
        'default_datalink_latency_s', 0, ...
        'ground_track_reporting', struct('min_warmup_s', 0)));
end

function report = station_report(sample_time, detections)
% STATION_REPORT 构造雷达站1的一帧原始量测报告。
%
% 输入：
%   sample_time - 真实扫描物理时刻(s)；
%   detections  - 0×0或1×N球坐标检测struct数组。
%
% 输出：
%   report      - updated=true的地面雷达扫描报告；空detections表示真实空扫。
report = struct( ...
    'sensor_id', 1, ...
    'sensor_type', 'ground_radar', ...
    'time', sample_time, ...
    'updated', true, ...
    'n_detections', numel(detections), ...
    'detections', detections);
end

function detection = detection_template(range_m, az_rad, truth_id)
% DETECTION_TEMPLATE 构造一条带真值标记的地面雷达原始检测。
%
% 输入：
%   range_m - 斜距(m)；
%   az_rad  - 方位角(rad)；
%   truth_id- 仿真真实目标正整数ID。
%
% 输出：
%   detection- 距离/方位/俯仰/径向速度量测及协方差、属性和诊断真值。
detection = struct( ...
    'meas_type', 'range_az_el_rdot', ...
    'meas_value', [range_m, az_rad, 0, 0], ...
    'meas_cov', diag([30, 0.2 * pi / 180, ...
    0.2 * pi / 180, 3].^2), ...
    'local_track_id', 9000 + truth_id, ...
    'target_id_true', truth_id, ...
    'attributes', struct('rcs', 5, 'type', 2, ...
    'friendfoe', 2, 'military', 1, 'interClass', 1));
end

function assert_track_truth(raw_tracks, expected_batch_id, expected_truth_id)
% ASSERT_TRACK_TRUTH 校验指定本站批号的不可变真值归属。
%
% 输入：
%   raw_tracks        - run_system_fusion第二输出的确认站级航迹数组；
%   expected_batch_id - 期望station_track_id；
%   expected_truth_id - 期望target_id_true。
%
% 输出：
%   无。批号缺失或真值不符时由assert终止测试。
track_index = find([raw_tracks.id] == expected_batch_id, 1, 'first');
assert(~isempty(track_index), ...
    '确认站级航迹中缺少期望批号%d。', expected_batch_id);
assert(raw_tracks(track_index).target_id_true == expected_truth_id, ...
    '批号%d应固定属于真值目标%d，实际为%d。', ...
    expected_batch_id, expected_truth_id, ...
    raw_tracks(track_index).target_id_true);
end

function assert_error_identifier(callback, expected_identifier)
% ASSERT_ERROR_IDENTIFIER 校验函数调用抛出指定MATLAB异常标识符。
%
% 输入：
%   callback            - 无输入函数句柄；
%   expected_identifier - 期望MException.identifier字符串。
%
% 输出：
%   无。调用未报错或标识符不符时由assert终止测试。
did_throw = false;
try
    callback();
catch exception
    did_throw = true;
    assert(strcmp(exception.identifier, expected_identifier), ...
        '期望异常%s，实际异常%s：%s', expected_identifier, ...
        exception.identifier, exception.message);
end
assert(did_throw, '期望抛出异常%s，但调用正常返回。', expected_identifier);
end

function cleanup_test_directory(original_directory, test_directory)
% CLEANUP_TEST_DIRECTORY 恢复目录并清理真值分组测试临时结果。
%
% 输入：
%   original_directory - 测试开始前的工作目录；
%   test_directory     - 本次测试创建的临时目录。
%
% 输出：
%   无。始终清除run_system_fusion持久状态，再删除临时目录。
clear run_system_fusion
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
