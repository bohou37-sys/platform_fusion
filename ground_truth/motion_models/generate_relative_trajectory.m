function trajectory = generate_relative_trajectory(entity, ownship_traj, sim_config)
% GENERATE_RELATIVE_TRAJECTORY 生成相对本机有界轨迹
%
% 供检测包线调试场景使用。目标在本机前方的NED相对坐标系内运动，
% 随本机平移，确保整个仿真期间不会因本机持续前飞而落到后向区域。
%
% entity.relative_path 必须包含:
%   .enabled / .direction ('eastbound'|'southbound')
%   .center_n_m / .lane_offset_m / .longitudinal_offset_m
%   .amplitude_m / .cross_time_s / .duration_s

    dt = sim_config.dt;
    n_steps = sim_config.n_steps;
    path = entity.relative_path;

    trajectory.pos_ecef = zeros(3, n_steps);
    trajectory.vel_ecef = zeros(3, n_steps);
    trajectory.pos_lla  = zeros(3, n_steps);
    trajectory.time = (1:n_steps) * dt;
    trajectory.entity_id = entity.id;

    duration_s = max(path.duration_s, dt);
    omega = pi / duration_s;
    target_alt_m = entity.pos_lla(3);

    for k = 1:n_steps
        t = trajectory.time(k);
        phase = omega * (t - path.cross_time_s);
        wave = sin(phase);
        wave_rate = omega * cos(phase);

        switch path.direction
            case 'eastbound'
                north_rel_m = path.center_n_m + path.lane_offset_m;
                east_rel_m = path.longitudinal_offset_m + path.amplitude_m * wave;
                vel_rel_ned = [0, path.amplitude_m * wave_rate, 0];
            case 'southbound'
                north_rel_m = path.center_n_m + path.longitudinal_offset_m ...
                    - path.amplitude_m * wave;
                east_rel_m = path.lane_offset_m;
                vel_rel_ned = [-path.amplitude_m * wave_rate, 0, 0];
            otherwise
                error('未知相对轨迹方向: %s', path.direction);
        end

        own_lla = ownship_traj.pos_lla(:, k)';
        lat = own_lla(1) + north_rel_m / 111320;
        lon = own_lla(2) + east_rel_m / (111320 * cosd(own_lla(1)));
        pos_lla = [lat, lon, target_alt_m];

        % 本项目真值层将vel_ecef近似存储为NED速度, 此处保持同一接口约定。
        own_vel_ned = ownship_traj.vel_ecef(:, k)';
        vel_ned = own_vel_ned + vel_rel_ned;

        trajectory.pos_lla(:, k) = pos_lla(:);
        trajectory.pos_ecef(:, k) = wgs84_to_ecef(pos_lla(1), pos_lla(2), pos_lla(3));
        trajectory.vel_ecef(:, k) = vel_ned(:);
    end
end
