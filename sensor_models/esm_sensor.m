function sensor_meas = esm_sensor(ground_truth, ownship_state, esm_params, t, k)
% ESM_SENSOR ESM电子支援措施传感器仿真模型
%
% 模拟被动截获辐射源信号:
% - 仅探测主动辐射的目标 (is_emitter=true)
% - 输出方位角/俯仰角 + 辐射源特征参数
%
% 输入:
%   ground_truth  - struct, 真相数据
%   ownship_state - struct, 当前本机状态
%   esm_params    - struct, ESM参数
%   t             - 标量, 当前仿真时间 (s)
%   k             - 整数, 当前时间步索引
%
% 输出:
%   sensor_meas - struct
%     .detections(d).meas_type = 'az_el_emitter'
%     .detections(d).meas_value = [az, el] (rad)
%     .detections(d).attributes = struct (freq, pri, pw, emitter_type)

    sensor_meas.sensor_id    = 3;
    sensor_meas.sensor_type  = 'esm';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    if mod(t, 1/esm_params.data_rate) > ground_truth.sim_config.dt/2
        return;
    end

    det_count = 0;
    for i = 1:ground_truth.n_targets
        % ESM只能探测辐射源目标
        if ~ground_truth.target_info(i).is_emitter
            continue;
        end

        target_pos_ecef = ground_truth.target_traj(i).pos_ecef(:, k)';
        pos_ned = ecef_to_ned(target_pos_ecef, ownship_state.pos_ecef, ownship_state.pos_lla);
        [range_true, az_true, el_true] = cartesian_to_spherical(pos_ned(1), pos_ned(2), pos_ned(3));

        if range_true > esm_params.max_range || range_true < 1
            continue;
        end

        % 截获概率
        if rand() > esm_params.poi
            continue;
        end

        % 添加测向噪声
        sigma_az = esm_params.sigma_az * pi / 180;
        sigma_el = esm_params.sigma_el * pi / 180;

        az_meas = az_true + sigma_az * randn();
        el_meas = el_true + sigma_el * randn();

        meas_cov = diag([sigma_az^2, sigma_el^2]);

        % 辐射源特征 (从真相数据获取并加噪)
        emitter_p = ground_truth.target_info(i).emitter_params;
        attrs = struct();
        if isfield(emitter_p, 'freq')
            attrs.freq = emitter_p.freq * (1 + 0.001*randn()); % 频率加微小扰动
        end
        if isfield(emitter_p, 'pri')
            attrs.pri = emitter_p.pri * (1 + 0.005*randn());
        end
        if isfield(emitter_p, 'pw')
            attrs.pw = emitter_p.pw * (1 + 0.005*randn());
        end
        if isfield(emitter_p, 'emitter_type')
            attrs.emitter_type = emitter_p.emitter_type;
        end

        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).meas_value     = [az_meas, el_meas];
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'az_el_emitter';
        sensor_meas.detections(det_count).attributes     = attrs;
    end

    sensor_meas.n_detections = det_count;

end
