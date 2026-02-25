function sensor_meas = iff_sensor(ground_truth, ownship_state, iff_params, t, k)
% IFF_SENSOR IFF敌我识别系统传感器仿真模型
%
% 模拟询问-应答敌我识别过程:
% - 仅对携带IFF应答机的目标有效 (has_iff=true)
% - 输出距离/方位角 + 敌我属性编码
%
% 输入:
%   ground_truth  - struct, 真相数据
%   ownship_state - struct, 当前本机状态
%   iff_params    - struct, IFF参数
%   t             - 标量, 当前仿真时间 (s)
%   k             - 整数, 当前时间步索引
%
% 输出:
%   sensor_meas - struct
%     .detections(d).meas_type = 'range_az_identity'
%     .detections(d).meas_value = [range, az] (m, rad)
%     .detections(d).attributes = struct (.identity_code, .altitude_reported)

    sensor_meas.sensor_id    = 4;
    sensor_meas.sensor_type  = 'iff';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    if mod(t, 1/iff_params.data_rate) > ground_truth.sim_config.dt/2
        return;
    end

    det_count = 0;
    for i = 1:ground_truth.n_targets
        % IFF只对携带应答机的目标有效
        if ~ground_truth.target_info(i).has_iff
            continue;
        end

        target_pos_ecef = ground_truth.target_traj(i).pos_ecef(:, k)';
        pos_ned = ecef_to_ned(target_pos_ecef, ownship_state.pos_ecef, ownship_state.pos_lla);
        [range_true, az_true, ~] = cartesian_to_spherical(pos_ned(1), pos_ned(2), pos_ned(3));

        if range_true > iff_params.max_range
            continue;
        end

        % 应答概率
        if rand() > iff_params.response_prob
            continue;
        end

        % 添加测量噪声
        sigma_r  = iff_params.sigma_range;
        sigma_az = iff_params.sigma_az * pi / 180;

        range_meas = max(range_true + sigma_r * randn(), 0);
        az_meas    = az_true + sigma_az * randn();

        meas_cov = diag([sigma_r^2, sigma_az^2]);

        % 身份信息
        attrs = struct();
        % 应答正确性判断
        if rand() < iff_params.error_prob
            % 错误应答
            attrs.identity_code = 0;  % 0=未知/错误
            attrs.response_correct = false;
        else
            % 正确应答
            attrs.identity_code = ground_truth.target_info(i).affiliation;
            attrs.response_correct = true;
        end
        % 报告高度 (Mode C)
        target_alt = ground_truth.target_traj(i).pos_lla(3, k);
        attrs.altitude_reported = target_alt + 30*randn(); % 高度加噪

        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).meas_value     = [range_meas, az_meas];
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'range_az_identity';
        sensor_meas.detections(det_count).attributes     = attrs;
    end

    sensor_meas.n_detections = det_count;

end
