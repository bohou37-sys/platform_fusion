function sensor_meas = tcas_sensor(ground_truth, ownship_state, tcas_params, t, k)
% TCAS_SENSOR TCAS空中防撞系统传感器仿真模型
%
% 模拟TCAS II系统:
% - 监测邻近配备应答机的飞机
% - 输出相对距离、相对高度、相对方位
% - 根据碰撞时间判断TA/RA告警
%
% 输入:
%   ground_truth  - struct, 真相数据
%   ownship_state - struct, 当前本机状态
%   tcas_params   - struct, TCAS参数
%   t             - 标量, 当前仿真时间 (s)
%   k             - 整数, 当前时间步索引
%
% 输出:
%   sensor_meas - struct
%     .detections(d).meas_type = 'range_alt_bearing'
%     .detections(d).meas_value = [rel_range, rel_alt, bearing] (m, m, rad)
%     .detections(d).attributes = struct (.alert_level: 'none'/'TA'/'RA')

    sensor_meas.sensor_id    = 6;
    sensor_meas.sensor_type  = 'tcas';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    if mod(t, 1/tcas_params.data_rate) > ground_truth.sim_config.dt/2
        return;
    end

    det_count = 0;
    own_alt = ownship_state.pos_lla(3);

    for i = 1:ground_truth.n_targets
        target_pos_ecef = ground_truth.target_traj(i).pos_ecef(:, k)';
        target_pos_lla  = ground_truth.target_traj(i).pos_lla(:, k)';

        % 计算相对位置
        pos_ned = ecef_to_ned(target_pos_ecef, ownship_state.pos_ecef, ownship_state.pos_lla);
        [range_true, bearing_true, ~] = cartesian_to_spherical(pos_ned(1), pos_ned(2), pos_ned(3));

        % 距离判断
        if range_true > tcas_params.max_range
            continue;
        end

        % 相对高度
        rel_alt_true = target_pos_lla(3) - own_alt;

        % 添加测量噪声
        range_meas   = max(range_true + tcas_params.sigma_range * randn(), 0);
        alt_meas     = rel_alt_true + tcas_params.sigma_alt * randn();
        bearing_meas = bearing_true + tcas_params.sigma_bearing * pi / 180 * randn();

        meas_cov = diag([tcas_params.sigma_range^2, tcas_params.sigma_alt^2, ...
                         (tcas_params.sigma_bearing*pi/180)^2]);

        % ===== 告警判断 =====
        % 估计碰撞时间 (Tau): 距离/接近速率
        target_vel_ecef = ground_truth.target_traj(i).vel_ecef(:, k)';
        rel_vel = target_vel_ecef - ownship_state.vel_ecef;
        los_unit = pos_ned / max(range_true, 1);
        closing_rate = -dot(rel_vel, los_unit); % 正值表示接近

        if closing_rate > 0
            tau = range_true / closing_rate; % 碰撞时间 (s)
        else
            tau = inf; % 远离中
        end

        alert_level = 'none';
        if tau < tcas_params.ra_threshold && abs(rel_alt_true) < 300
            alert_level = 'RA';
        elseif tau < tcas_params.ta_threshold && abs(rel_alt_true) < 600
            alert_level = 'TA';
        end

        attrs = struct();
        attrs.alert_level = alert_level;
        attrs.tau_estimate = tau;

        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).meas_value     = [range_meas, alt_meas, bearing_meas];
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'range_alt_bearing';
        sensor_meas.detections(det_count).attributes     = attrs;
    end

    sensor_meas.n_detections = det_count;

end
