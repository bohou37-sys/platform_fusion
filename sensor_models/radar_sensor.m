function sensor_meas = radar_sensor(ground_truth, ownship_state, radar_params, t, k)
% RADAR_SENSOR 雷达传感器仿真模型
%
% 模拟机载雷达的主动探测过程:
% 1. 对每个目标计算相对位置 (NED坐标系)
% 2. 判断可见性 (距离/视场角/遮挡)
% 3. 基于雷达方程计算SNR, 判断是否检测到
% 4. 添加测量噪声, 输出带误差的量测值
%
% 输入:
%   ground_truth  - struct, 真相数据
%   ownship_state - struct, 当前时刻本机状态
%                   .pos_ecef, .pos_lla, .vel_ecef, .attitude
%   radar_params  - struct, 雷达参数 (见sensor_params.m)
%   t             - 标量, 当前仿真时间 (s)
%   k             - 整数, 当前时间步索引
%
% 输出:
%   sensor_meas - struct:
%     .sensor_id    - 传感器编号
%     .sensor_type  - 'radar'
%     .time         - 量测时间
%     .updated      - 逻辑值, 本步是否到达该传感器采样时刻 (见 sensor_update_due.m);
%                     false 时 n_detections 恒为0, 表示"未采样"而非"采样到0个目标"
%     .n_detections - 检测到的目标数
%     .detections   - struct数组, 每个检测到的目标:
%       .target_id_true - 真实目标ID (仿真评估用)
%       .meas_value     - [range, az, el, range_rate] (m, rad, rad, m/s)
%       .meas_cov       - [4x4] 量测协方差矩阵
%       .meas_type      - 'range_az_el_rdot'
%       .attributes     - struct, 统一识别属性 (.rcs/.type/.friendfoe/.military/.interClass)

    % 初始化输出
    sensor_meas.sensor_id    = 1;
    sensor_meas.sensor_type  = 'radar';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    % 检查数据率 (本步是否到达该传感器采样时刻; 按步数分频, 与dt取值无关)
    sensor_meas.updated = sensor_update_due(k, ground_truth.sim_config.dt, radar_params.data_rate);
    if ~sensor_meas.updated
        return;
    end

    n_targets = ground_truth.n_targets;
    det_count = 0;

    for i = 1:n_targets
        % 获取目标真实位置
        target_pos_ecef = ground_truth.target_traj(i).pos_ecef(:, k)';
        target_vel_ecef = ground_truth.target_traj(i).vel_ecef(:, k)';
        target_rcs      = ground_truth.target_info(i).rcs;

        % 计算目标在本机NED坐标系中的位置
        pos_ned = ecef_to_ned(target_pos_ecef, ownship_state.pos_ecef, ownship_state.pos_lla);

        % 转换为极坐标 (距离/方位角/俯仰角)
        [range_true, az_true, el_true] = cartesian_to_spherical(pos_ned(1), pos_ned(2), pos_ned(3));

        % ===== 可见性判断 =====
        % RCS 自适应探测距离 (雷达方程: R ∝ RCS^0.25), 不超过 max_range 上限
        eff_range = radar_params.max_range;
        if isfield(radar_params, 'ref_range')
            ref_rcs = 5;
            if isfield(radar_params, 'ref_rcs'); ref_rcs = radar_params.ref_rcs; end
            exp_r = 0.25;
            if isfield(radar_params, 'range_rcs_exp'); exp_r = radar_params.range_rcs_exp; end
            eff_range = min(radar_params.max_range, ...
                radar_params.ref_range * (max(target_rcs, 1e-3) / ref_rcs) ^ exp_r);
        end
        if range_true > eff_range || range_true < 1
            continue;
        end

        % 角度覆盖判断 (前方扇区 ±90° / 俯仰 ±30°, 以本机航向为中心)
        az_deg = az_true * 180 / pi;
        el_deg = el_true * 180 / pi;
        if ~in_sensor_coverage(az_deg, el_deg, radar_params, ownship_state)
            continue;
        end

        % ===== 检测概率判断 =====
        % 简化模型: 使用固定Pd (可扩展为基于SNR的Pd计算)
        if rand() > radar_params.pd
            continue;
        end

        % ===== 计算径向速度 =====
        % 目标相对速度和视线方向统一在ECEF坐标系中计算。
        rel_vel = target_vel_ecef - ownship_state.vel_ecef;
        los_unit_ecef = (target_pos_ecef - ownship_state.pos_ecef) / range_true;
        range_rate_true = dot(rel_vel, los_unit_ecef);

        % ===== 添加测量噪声 =====
        sigma_r    = radar_params.sigma_range;
        sigma_az   = radar_params.sigma_az * pi / 180;   % deg → rad
        sigma_el   = radar_params.sigma_el * pi / 180;   % deg → rad
        sigma_rdot = radar_params.sigma_rdot;

        range_meas = range_true + sigma_r * randn();
        az_meas    = az_true    + sigma_az * randn();
        el_meas    = el_true    + sigma_el * randn();
        rdot_meas  = range_rate_true + sigma_rdot * randn();

        % 确保距离非负
        range_meas = max(range_meas, 0);

        % 量测协方差矩阵
        meas_cov = diag([sigma_r^2, sigma_az^2, sigma_el^2, sigma_rdot^2]);

        % ===== 存储检测结果 =====
        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).local_track_id = ...
            sensor_local_track_id(ground_truth, sensor_meas.sensor_type, ...
            ground_truth.target_info(i).id);
        sensor_meas.detections(det_count).meas_value     = [range_meas, az_meas, el_meas, rdot_meas];
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'range_az_el_rdot';
        attrs = empty_recognition_attributes();
        attrs.rcs = makeRCSMeasurement(target_rcs);
        % 目标类型上报 (v2规范: 1战斗机/2非战斗机/3导弹/4舰船/5其它/0未知)
        if ~isfield(radar_params, 'report_type_code') || radar_params.report_type_code
            correctProb = getRecognitionCorrectProb(radar_params, 0.80);
            attrs.type = simulate_recognition_code( ...
                ground_truth.target_info(i).type_code, 1:5, correctProb);
            attrs.interClass = simulate_recognition_code( ...
                ground_truth.target_info(i).interClass, 1, correctProb);
        end
        attrs = complete_recognition_attributes(attrs);
        sensor_meas.detections(det_count).attributes = attrs;
    end

    sensor_meas.n_detections = det_count;

end

function attrs = empty_recognition_attributes()
    attrs = struct('rcs', [], 'type', [], 'friendfoe', [], ...
        'military', [], 'interClass', []);
end

function rcs = makeRCSMeasurement(targetRCS)
    rcs = max(0, targetRCS * (0.8 + 0.4 * rand()));
end

function correctProb = getRecognitionCorrectProb(params, defaultValue)
    correctProb = defaultValue;
    if isfield(params, 'recognition_correct_prob') && ~isempty(params.recognition_correct_prob)
        correctProb = params.recognition_correct_prob;
    end
end
