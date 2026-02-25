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
%     .n_detections - 检测到的目标数
%     .detections   - struct数组, 每个检测到的目标:
%       .target_id_true - 真实目标ID (仿真评估用)
%       .meas_value     - [range, az, el, range_rate] (m, rad, rad, m/s)
%       .meas_cov       - [4x4] 量测协方差矩阵
%       .meas_type      - 'range_az_el_rdot'
%       .attributes     - struct, 附加属性 (.rcs_meas)

    % 初始化输出
    sensor_meas.sensor_id    = 1;
    sensor_meas.sensor_type  = 'radar';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    % 检查数据率 (是否在当前时间步更新)
    if mod(t, 1/radar_params.data_rate) > ground_truth.sim_config.dt/2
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
        % 距离判断
        if range_true > radar_params.max_range || range_true < 1
            continue;
        end

        % 视场角判断 (方位)
        az_deg = az_true * 180 / pi;
        el_deg = el_true * 180 / pi;
        if az_deg < radar_params.scan_az_range(1) || az_deg > radar_params.scan_az_range(2)
            continue;
        end
        if el_deg < radar_params.scan_el_range(1) || el_deg > radar_params.scan_el_range(2)
            continue;
        end

        % ===== 检测概率判断 =====
        % 简化模型: 使用固定Pd (可扩展为基于SNR的Pd计算)
        if rand() > radar_params.pd
            continue;
        end

        % ===== 计算径向速度 =====
        % 视线方向单位向量
        los_unit = pos_ned / range_true;
        % 目标相对速度 (NED, 简化)
        rel_vel = target_vel_ecef - ownship_state.vel_ecef;
        % 将相对速度投影到NED (简化处理)
        range_rate_true = dot(rel_vel, los_unit);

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
        sensor_meas.detections(det_count).meas_value     = [range_meas, az_meas, el_meas, rdot_meas];
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'range_az_el_rdot';
        sensor_meas.detections(det_count).attributes.rcs_meas = target_rcs * (0.8 + 0.4*rand()); % RCS起伏
    end

    sensor_meas.n_detections = det_count;

end
