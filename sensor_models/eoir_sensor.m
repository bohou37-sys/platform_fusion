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

    sensor_meas.updated = sensor_update_due(k, ground_truth.sim_config.dt, eoir_params.data_rate);
    if ~sensor_meas.updated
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

        % 角度覆盖判断 (规范: 方位360°, 俯仰-90~+60°)
        az_deg = az_true * 180 / pi;
        el_deg = el_true * 180 / pi;
        if ~in_sensor_coverage(az_deg, el_deg, eoir_params, ownship_state)
            continue;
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
        sensor_meas.detections(det_count).local_track_id = ...
            sensor_local_track_id(ground_truth, sensor_meas.sensor_type, ...
            ground_truth.target_info(i).id);
        sensor_meas.detections(det_count).meas_value     = [az_meas, el_meas];
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'az_el';
        % 光电告警上报类型和类间属性
        attrs = empty_recognition_attributes();
        if ~isfield(eoir_params, 'report_type_code') || eoir_params.report_type_code
            correctProb = getRecognitionCorrectProb(eoir_params, 0.75);
            attrs.type = simulate_recognition_code( ...
                ground_truth.target_info(i).type_code, 1:5, correctProb);
            attrs.interClass = simulate_recognition_code( ...
                ground_truth.target_info(i).interClass, 1:3, correctProb);
        end
        attrs = complete_recognition_attributes(attrs);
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
