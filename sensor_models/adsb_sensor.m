function sensor_meas = adsb_sensor(ground_truth, ownship_state, adsb_params, t, k)
% ADSB_SENSOR ADS-B传感器仿真模型
%
% 模拟接收目标广播的ADS-B信号:
% - 仅对开启ADS-B的目标有效 (has_adsb=true)
% - 输出位置、速度、高度、ICAO地址、航班号等
%
% 输入:
%   ground_truth  - struct, 真相数据
%   ownship_state - struct, 当前本机状态
%   adsb_params   - struct, ADS-B参数
%   t             - 标量, 当前仿真时间 (s)
%   k             - 整数, 当前时间步索引
%
% 输出:
%   sensor_meas - struct
%     .detections(d).meas_type = 'pos_vel_alt'
%     .detections(d).meas_value = [lat, lon, alt, vn, ve, vd] (deg,deg,m,m/s,m/s,m/s)
%     .detections(d).attributes = struct (.rcs, .type, .friendfoe, .military, .interClass,
%                                         .icao_code, .callsign)

    sensor_meas.sensor_id    = 5;
    sensor_meas.sensor_type  = 'adsb';
    sensor_meas.time         = t;
    sensor_meas.n_detections = 0;
    sensor_meas.detections   = [];

    sensor_meas.updated = sensor_update_due(k, ground_truth.sim_config.dt, adsb_params.data_rate);
    if ~sensor_meas.updated
        return;
    end

    det_count = 0;
    for i = 1:ground_truth.n_targets
        % ADS-B仅对开启广播的目标有效
        if ~ground_truth.target_info(i).has_adsb
            continue;
        end

        target_pos_ecef = ground_truth.target_traj(i).pos_ecef(:, k)';
        target_pos_lla  = ground_truth.target_traj(i).pos_lla(:, k)';

        % 距离判断
        d_ecef = target_pos_ecef - ownship_state.pos_ecef;
        range_true = norm(d_ecef);

        if range_true > adsb_params.max_range
            continue;
        end

        % ADS-B位置加噪
        sigma_pos = adsb_params.sigma_pos;
        sigma_vel = adsb_params.sigma_vel;
        sigma_alt = adsb_params.sigma_alt;

        % 位置噪声 (转换为经纬度偏移)
        lat_noise = sigma_pos / 111320 * randn();        % m → deg
        lon_noise = sigma_pos / (111320 * cosd(target_pos_lla(1))) * randn();
        alt_noise = sigma_alt * randn();

        lat_meas = target_pos_lla(1) + lat_noise;
        lon_meas = target_pos_lla(2) + lon_noise;
        alt_meas = target_pos_lla(3) + alt_noise;

        % 速度加噪 (简化: 使用NED速度近似)
        target_vel = ground_truth.target_traj(i).vel_ecef(:, k)';
        vel_meas = target_vel + sigma_vel * randn(1, 3);

        meas_value = [lat_meas, lon_meas, alt_meas, vel_meas(1), vel_meas(2), vel_meas(3)];

        % 协方差 (简化为对角)
        meas_cov = diag([lat_noise^2, lon_noise^2, sigma_alt^2, ...
                         sigma_vel^2, sigma_vel^2, sigma_vel^2]);

        % ADS-B属性信息 (规范: 位置精度经NIC上报, 速度精度经NACv上报, S模式地址)
        attrs = empty_recognition_attributes();
        attrs.icao_code      = ground_truth.target_info(i).icao_code;
        attrs.callsign       = ground_truth.target_info(i).callsign;
        if isfield(adsb_params, 'nic');  attrs.nic  = adsb_params.nic;  end
        if isfield(adsb_params, 'nacv'); attrs.nacv = adsb_params.nacv; end

        det_count = det_count + 1;
        sensor_meas.detections(det_count).target_id_true = ground_truth.target_info(i).id;
        sensor_meas.detections(det_count).local_track_id = ...
            sensor_local_track_id(ground_truth, sensor_meas.sensor_type, ...
            ground_truth.target_info(i).id);
        sensor_meas.detections(det_count).meas_value     = meas_value;
        sensor_meas.detections(det_count).meas_cov       = meas_cov;
        sensor_meas.detections(det_count).meas_type      = 'pos_vel_alt';
        sensor_meas.detections(det_count).attributes     = attrs;
    end

    sensor_meas.n_detections = det_count;

end

function attrs = empty_recognition_attributes()
    attrs = struct('rcs', [], 'type', [], 'friendfoe', [], ...
        'military', [], 'interClass', []);
end
