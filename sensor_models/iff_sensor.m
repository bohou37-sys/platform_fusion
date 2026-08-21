function sensor_meas = iff_sensor(ground_truth, ownship_state, iff_params, t, k)
% IFF_SENSOR ADI 协同位置上报传感器仿真模型 (规范信源: ADI)
%
% 模拟装备 ADI-out 的军机协同上报:
% - 仅对装备 ADI-out 的目标有效 (沿用 has_iff 字段标识)
% - 规范: 上报飞机位置(经纬高), 精度由机载惯导决定;
%   识别属性只提供我方标识和类间属性。
%
% 输入:
%   ground_truth  - struct, 真相数据
%   ownship_state - struct, 当前本机状态
%   iff_params    - struct, ADI参数
%   t             - 标量, 当前仿真时间 (s)
%   k             - 整数, 当前时间步索引
%
% 输出:
%   sensor_meas - struct
%     .detections(d).meas_type = 'adi_pos'
%     .detections(d).meas_value = [lat, lon, alt] (deg, deg, m)
%     .detections(d).attributes = struct (.target_state, .altitude_reported)

    sensor_meas.sensor_id    = 4;
    sensor_meas.sensor_type  = 'iff';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    sensor_meas.updated = sensor_update_due(k, ground_truth.sim_config.dt, iff_params.data_rate);
    if ~sensor_meas.updated
        return;
    end

    det_count = 0;
    for i = 1:ground_truth.n_targets
        % ADI 只对装备 ADI-out 的目标有效 (沿用 has_iff 标识)
        if ~ground_truth.target_info(i).has_iff
            continue;
        end

        target_pos_ecef = ground_truth.target_traj(i).pos_ecef(:, k)';
        target_pos_lla  = ground_truth.target_traj(i).pos_lla(:, k)';

        % 距离判断 (规范: 作用距离≥80km)
        range_true = norm(target_pos_ecef - ownship_state.pos_ecef);
        if range_true > iff_params.max_range
            continue;
        end

        % 上报成功概率
        if rand() > iff_params.response_prob
            continue;
        end

        % ADI 上报飞机位置 (精度由机载惯导决定)
        sigma_pos = 30; if isfield(iff_params, 'sigma_pos'); sigma_pos = iff_params.sigma_pos; end
        sigma_alt = 20; if isfield(iff_params, 'sigma_alt'); sigma_alt = iff_params.sigma_alt; end

        sigma_lat_deg = sigma_pos / 111320;
        sigma_lon_deg = sigma_pos / ...
            (111320 * cosd(target_pos_lla(1)));
        lat_noise = sigma_lat_deg * randn();
        lon_noise = sigma_lon_deg * randn();
        lat_meas  = target_pos_lla(1) + lat_noise;
        lon_meas  = target_pos_lla(2) + lon_noise;
        alt_meas  = target_pos_lla(3) + sigma_alt * randn();

        meas_value = [lat_meas, lon_meas, alt_meas];
        % 协方差必须使用传感器标准差，而不是本次随机噪声样本的平方。
        meas_cov   = diag([sigma_lat_deg^2, sigma_lon_deg^2, sigma_alt^2]);

        attrs = empty_recognition_attributes();
        correctProb = getRecognitionCorrectProb(iff_params, 0.65);
        attrs.friendfoe = simulate_recognition_code( ...
            ground_truth.target_info(i).affiliation, 2, correctProb);
        attrs.interClass = simulate_recognition_code( ...
            ground_truth.target_info(i).interClass, 1:3, correctProb);
        attrs.target_state      = 1;        % 1=发现 (0不明/1发现/2消失/3暂消/4作废/5改批)
        attrs.altitude_reported = alt_meas;
        attrs = complete_recognition_attributes(attrs);

        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).local_track_id = ...
            sensor_local_track_id(ground_truth, sensor_meas.sensor_type, ...
            ground_truth.target_info(i).id);
        sensor_meas.detections(det_count).meas_value     = meas_value;
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'adi_pos';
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
