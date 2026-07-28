function trajectory = generate_relative_trajectory(entity, ownship_traj, sim_config)
% GENERATE_RELATIVE_TRAJECTORY 生成相对本机的有界目标轨迹
%
% 目标相对本机的NED坐标运动，并随本机平移。该模式用于交叉调试场景，
% 相对路径以场景给定的局部中心为基准；中心可位于本机任意方位。

    dt = sim_config.dt;
    n_steps = sim_config.n_steps;
    path = entity.relative_path;

    trajectory.pos_ecef = zeros(3, n_steps);
    trajectory.vel_ecef = zeros(3, n_steps);
    trajectory.pos_lla = zeros(3, n_steps);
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
            case 'eastbound_linear'
                north_rel_m = path.center_n_m + path.lane_offset_m - ...
                    path.own_speed_mps * (t - path.cross_time_s);
                east_rel_m = path.longitudinal_offset_m + ...
                    path.target_speed_mps * (t - path.cross_time_s);
                vel_rel_ned = [-path.own_speed_mps, path.target_speed_mps, 0];
            case 'northbound_linear'
                north_rel_m = path.center_n_m + path.longitudinal_offset_m + ...
                    (path.target_speed_mps - path.own_speed_mps) * ...
                    (t - path.cross_time_s);
                east_rel_m = path.lane_offset_m;
                vel_rel_ned = [path.target_speed_mps - path.own_speed_mps, 0, 0];
            otherwise
                error('未知相对轨迹方向: %s', path.direction);
        end

        % center_e_m 为可选字段。旧场景未设置时保持原有 east=0 行为。
        if isfield(path, 'center_e_m')
            east_rel_m = east_rel_m + path.center_e_m;
        end

        own_lla = ownship_traj.pos_lla(:, k)';
        pos_lla = [ ...
            own_lla(1) + north_rel_m / 111320, ...
            own_lla(2) + east_rel_m / (111320 * cosd(own_lla(1))), ...
            target_alt_m];

        trajectory.pos_lla(:, k) = pos_lla(:);
        trajectory.pos_ecef(:, k) = wgs84_to_ecef(pos_lla(1), pos_lla(2), pos_lla(3));

        % 将相对NED速度转换为当前局部ECEF后叠加本机真实ECEF速度。
        rel_vel_ecef = ned_vector_to_ecef(vel_rel_ned, pos_lla);
        trajectory.vel_ecef(:, k) = ownship_traj.vel_ecef(:, k) + rel_vel_ecef(:);
    end
end
