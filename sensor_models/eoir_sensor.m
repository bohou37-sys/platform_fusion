function sensor_meas = eoir_sensor(ground_truth, ownship_state, eoir_params, t, k)
% EOIR_SENSOR 光电/红外传感器仿真模型
%
% 模拟被动光学/红外探测:
% - 仅输出方位角和俯仰角 (无测距能力)
% - 受天气影响, 探测距离随天气变化
%
% 输入:
%   ground_truth  - struct, 真相数据
%   ownship_state - struct, 当前本机状态
%   eoir_params   - struct, 光电/红外参数
%   t             - 标量, 当前仿真时间 (s)
%   k             - 整数, 当前时间步索引
%
% 输出:
%   sensor_meas - struct (见radar_sensor.m注释)
%     .detections(d).meas_type = 'az_el'
%     .detections(d).meas_value = [az, el] (rad)

    sensor_meas.sensor_id    = 2;
    sensor_meas.sensor_type  = 'eoir';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    if mod(t, 1/eoir_params.data_rate) > ground_truth.sim_config.dt/2
        return;
    end

    % 根据天气确定最大探测距离
    switch eoir_params.weather
        case 'clear'
            max_range = eoir_params.max_range_clear;
        case 'haze'
            max_range = eoir_params.max_range_haze;
        case 'rain'
            max_range = eoir_params.max_range_rain;
        otherwise
            max_range = eoir_params.max_range_clear;
    end

    det_count = 0;
    for i = 1:ground_truth.n_targets
        target_pos_ecef = ground_truth.target_traj(i).pos_ecef(:, k)';
        pos_ned = ecef_to_ned(target_pos_ecef, ownship_state.pos_ecef, ownship_state.pos_lla);
        [range_true, az_true, el_true] = cartesian_to_spherical(pos_ned(1), pos_ned(2), pos_ned(3));

        if range_true > max_range || range_true < 1
            continue;
        end

        % 视场角判断
        fov = eoir_params.fov_wide / 2 * pi / 180; % 半视场角 (rad)
        if abs(el_true) > fov || abs(az_true - pi) > fov
            % 简化: 假设光电传感器朝前方
        end

        if rand() > eoir_params.pd
            continue;
        end

        % 添加角度噪声
        sigma_az = eoir_params.sigma_az * pi / 180;
        sigma_el = eoir_params.sigma_el * pi / 180;

        az_meas = az_true + sigma_az * randn();
        el_meas = el_true + sigma_el * randn();

        meas_cov = diag([sigma_az^2, sigma_el^2]);

        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).meas_value     = [az_meas, el_meas];
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'az_el';
        sensor_meas.detections(det_count).attributes     = struct();
    end

    sensor_meas.n_detections = det_count;

end
