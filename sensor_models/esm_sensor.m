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
%     .detections(d).attributes = struct (freq, pri, pw, emitter_type,
%                                 affiliation_code, target_type_code, model_name, confidence)

    sensor_meas.sensor_id    = 3;
    sensor_meas.source_uid   = 'onboard_esm_3';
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

        % 先验可信度 (库内已知 vs 库外未知雷达)
        conf_known   = 0.95; if isfield(esm_params, 'conf_known');   conf_known   = esm_params.conf_known;   end
        conf_unknown = 0.70; if isfield(esm_params, 'conf_unknown'); conf_unknown = esm_params.conf_unknown; end
        in_library = rand() < 0.7;   % 简化: 70% 辐射源在库
        if in_library
            attrs.confidence = conf_known;
        else
            attrs.confidence = conf_unknown;
        end

        % 敌我属性上报 (规范: 0不明/1敌/2我/3友/4中立)
        if ~isfield(esm_params, 'report_affiliation') || esm_params.report_affiliation
            if in_library
                attrs.affiliation_code = esm_affiliation_code(ground_truth.target_info(i).affiliation);
            else
                attrs.affiliation_code = 0;   % 库外: 不明
            end
        end

        % 目标类型上报 (规范: 1飞机/2舰船/3巡航导弹/4其他)
        if ~isfield(esm_params, 'report_type_code') || esm_params.report_type_code
            attrs.target_type_code = esm_type_code(ground_truth.target_info(i).type_code);
        end

        % 型号上报 (库内有则上报)
        if in_library
            attrs.model_name = ground_truth.target_info(i).model_name;
        else
            attrs.model_name = '';
        end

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

function c = esm_affiliation_code(aff)
% 内部敌我属性 → 雷达告警上报码 (0不明/1敌/2我/3友/4中立)
    switch aff
        case 1; c = 1;   % 敌方
        case 2; c = 2;   % 我方
        case 3; c = 4;   % 民航→中立
        otherwise; c = 0;
    end
end

function c = esm_type_code(type_code)
% 内部类型编码 → 雷达告警上报码 (1飞机/2舰船/3巡航导弹/4其他)
    switch type_code
        case 4; c = 3;   % 巡航导弹
        case {1,2,3,5,6,7,8}; c = 1;   % 各类飞机
        otherwise; c = 4;
    end
end
