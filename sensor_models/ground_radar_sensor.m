function sensor_meas = ground_radar_sensor(ground_truth, radar_site, t, k)
% GROUND_RADAR_SENSOR 地面固定雷达传感器仿真模型
%
% 输入:
%   ground_truth - struct, 真相数据
%   radar_site   - struct, 雷达站信息
%                 .id, .pos_lla, .params
%   t            - 标量, 当前仿真时间 (s)
%   k            - 整数, 当前时间步索引
%
% 输出:
%   sensor_meas - struct, 量测结果

    radar_params = radar_site.params;
    sensor_meas.sensor_id    = radar_site.id;
    sensor_meas.sensor_type  = 'ground_radar';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    sensor_meas.updated = sensor_update_due(k, ground_truth.sim_config.dt, radar_params.data_rate);
    if ~sensor_meas.updated
        return;
    end

    radar_pos_ecef = wgs84_to_ecef(radar_site.pos_lla(1), radar_site.pos_lla(2), radar_site.pos_lla(3));
    radar_vel_ecef = [0, 0, 0];

    n_targets = ground_truth.n_targets;
    det_count = 0;

    for i = 1:n_targets
        target_pos_ecef = ground_truth.target_traj(i).pos_ecef(:, k)';
        target_vel_ecef = ground_truth.target_traj(i).vel_ecef(:, k)';

        pos_ned = ecef_to_ned(target_pos_ecef, radar_pos_ecef, radar_site.pos_lla);
        [range_true, az_true, el_true] = cartesian_to_spherical(pos_ned(1), pos_ned(2), pos_ned(3));

        if range_true > radar_params.max_range || range_true < 1
            continue;
        end

        az_deg = az_true * 180 / pi;
        el_deg = el_true * 180 / pi;
        if az_deg < radar_params.scan_az_range(1) || az_deg > radar_params.scan_az_range(2)
            continue;
        end
        if el_deg < radar_params.scan_el_range(1) || el_deg > radar_params.scan_el_range(2)
            continue;
        end

        if rand() > radar_params.pd
            continue;
        end

        rel_vel = target_vel_ecef - radar_vel_ecef;
        los_unit_ecef = (target_pos_ecef - radar_pos_ecef) / range_true;
        range_rate_true = dot(rel_vel, los_unit_ecef);

        sigma_r    = radar_params.sigma_range;
        sigma_az   = radar_params.sigma_az * pi / 180;
        sigma_el   = radar_params.sigma_el * pi / 180;
        sigma_rdot = radar_params.sigma_rdot;

        range_meas = max(range_true + sigma_r * randn(), 0);
        az_meas    = az_true + sigma_az * randn();
        el_meas    = el_true + sigma_el * randn();
        rdot_meas  = range_rate_true + sigma_rdot * randn();

        meas_cov = diag([sigma_r^2, sigma_az^2, sigma_el^2, sigma_rdot^2]);

        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).local_track_id = ...
            sensor_local_track_id(ground_truth, sensor_meas.sensor_type, ...
            ground_truth.target_info(i).id);
        sensor_meas.detections(det_count).meas_value     = [range_meas, az_meas, el_meas, rdot_meas];
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'range_az_el_rdot';
        attrs = empty_recognition_attributes();
        correctProb = getRecognitionCorrectProb(radar_params, 0.85);
        attrs.type = simulate_recognition_code( ...
            ground_truth.target_info(i).type_code, 1:5, correctProb);
        attrs.friendfoe = simulate_recognition_code( ...
            ground_truth.target_info(i).affiliation, 1:3, correctProb);
        attrs.military = simulate_recognition_code( ...
            ground_truth.target_info(i).military, 1:2, correctProb);
        attrs.interClass = simulate_recognition_code( ...
            ground_truth.target_info(i).interClass, 1:3, correctProb);
        attrs = complete_recognition_attributes(attrs);
        sensor_meas.detections(det_count).attributes = attrs;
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
