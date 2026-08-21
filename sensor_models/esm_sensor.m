function sensor_meas = esm_sensor(ground_truth, ownship_state, esm_params, t, k)
% ESM_SENSOR ESM电子支援措施传感器仿真模型
%
% 模拟被动截获辐射源信号:
% - 仅探测主动辐射的目标 (is_emitter=true)
% - 仅输出方位角 + 辐射源特征参数；俯仰角仅用于内部覆盖判定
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
%     .detections(d).meas_type = 'az_emitter'   (规范: 雷达告警仅方位)
%     .detections(d).meas_value = az (rad, 标量)
%     .detections(d).attributes = struct (rcs, type, friendfoe, military, interClass,
%                                 freq, pri, pw, emitter_type, model_name, confidence)

    sensor_meas.sensor_id    = 3;
    sensor_meas.sensor_type  = 'esm';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    sensor_meas.updated = sensor_update_due(k, ground_truth.sim_config.dt, esm_params.data_rate);
    if ~sensor_meas.updated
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

        % 角度覆盖判断 (规范: 方位360°, 俯仰±30°)
        az_deg = az_true * 180 / pi;
        el_deg = el_true * 180 / pi;
        if ~in_sensor_coverage(az_deg, el_deg, esm_params, ownship_state)
            continue;
        end

        % 截获概率
        if rand() > esm_params.poi
            continue;
        end

        % 添加测向噪声 (规范: 雷达告警仅方位, 无测距/测速/俯仰)
        sigma_az = esm_params.sigma_az * pi / 180;
        az_meas  = az_true + sigma_az * randn();
        meas_cov = sigma_az^2;

        % 辐射源特征 (从真相数据获取并加噪)
        emitter_p = ground_truth.target_info(i).emitter_params;
        attrs = empty_recognition_attributes();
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

        correctProb = getRecognitionCorrectProb(esm_params, 0.70);
        attrs.confidence = correctProb;

        % 敌我属性上报 (v2规范: 0未知/1敌方/2我方/3友方)
        if ~isfield(esm_params, 'report_affiliation') || esm_params.report_affiliation
            attrs.friendfoe = simulate_recognition_code( ...
                ground_truth.target_info(i).affiliation, 1:3, correctProb);
        end

        % 目标类型上报 (v2规范: 1战斗机/2非战斗机/3导弹/4舰船/5其它/0未知)
        if ~isfield(esm_params, 'report_type_code') || esm_params.report_type_code
            attrs.type = simulate_recognition_code( ...
                ground_truth.target_info(i).type_code, 1:5, correctProb);
        end
        attrs.military = simulate_recognition_code( ...
            ground_truth.target_info(i).military, 1:2, correctProb);
        attrs.interClass = simulate_recognition_code( ...
            ground_truth.target_info(i).interClass, 1:3, correctProb);

        attrs.model_name = ground_truth.target_info(i).model_name;
        attrs = complete_recognition_attributes(attrs);

        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).local_track_id = ...
            sensor_local_track_id(ground_truth, sensor_meas.sensor_type, ...
            ground_truth.target_info(i).id);
        sensor_meas.detections(det_count).meas_value     = az_meas;          % 仅方位 (rad)
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'az_emitter';
        sensor_meas.detections(det_count).attributes     = attrs;
    end

    sensor_meas.n_detections = det_count;

end

function attrs = empty_recognition_attributes()
    attrs = struct('rcs', [], 'type', [], 'friendfoe', [], ...
        'military', [], 'interClass', []);
end

function correctProb = getRecognitionCorrectProb(params, defaultValue)
    correctProb = defaultValue;
    if isfield(params, 'recognition_correct_prob') && ~isempty(params.recognition_correct_prob)
        correctProb = params.recognition_correct_prob;
    end
end
