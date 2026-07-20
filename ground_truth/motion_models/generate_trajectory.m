function trajectory = generate_trajectory(entity, sim_config)
% GENERATE_TRAJECTORY 根据实体配置生成完整运动轨迹
%
% 根据实体的运动模型和航路点，生成整个仿真时间内的轨迹
%
% 输入:
%   entity     - struct, 实体结构体 (ownship 或 target)
%                必须包含: .pos_ecef, .vel_ecef (或 .pos_lla, .vel_ned),
%                          .motion_model, .waypoints
%   sim_config - struct, 仿真配置 (包含 .dt, .n_steps)
%
% 输出:
%   trajectory - struct:
%     .pos_ecef - [3 x n_steps], 每步ECEF位置 (m)
%     .vel_ecef - [3 x n_steps], 每步ECEF速度 (m/s)
%     .pos_lla  - [3 x n_steps], 每步经纬高 [lat;lon;alt] (deg/deg/m)
%     .time     - [1 x n_steps], 时间戳 (s)
%     .entity_id - 实体ID

    dt      = sim_config.dt;
    n_steps = sim_config.n_steps;

    % 预分配
    trajectory.pos_ecef = zeros(3, n_steps);
    trajectory.vel_ecef = zeros(3, n_steps);
    trajectory.pos_lla  = zeros(3, n_steps);
    trajectory.time     = (1:n_steps) * dt;
    trajectory.entity_id = entity.id;

    % 初始化状态 (使用NED坐标系进行运动递推, 最后转换到ECEF)
    % 获取参考点用于NED坐标转换
    ref_lla = entity.pos_lla;

    % 初始状态向量 (在NED坐标系中)
    switch upper(entity.motion_model)
        case 'CV'
            state = [0, 0, 0, entity.vel_ned(1), entity.vel_ned(2), entity.vel_ned(3)];
        case 'CA'
            state = [0, 0, 0, entity.vel_ned(1), entity.vel_ned(2), entity.vel_ned(3), ...
                     entity.acc_ned(1), entity.acc_ned(2), entity.acc_ned(3)];
        case 'CT'
            state = [0, 0, 0, entity.vel_ned(1), entity.vel_ned(2), entity.vel_ned(3)];
        case 'COMPOSITE'
            state = [0, 0, 0, entity.vel_ned(1), entity.vel_ned(2), entity.vel_ned(3)];
        otherwise
            error('未知运动模型: %s', entity.motion_model);
    end

    % 如果有航路点，构建航段信息
    waypoints = entity.waypoints;
    segments = build_segments(waypoints, entity, sim_config);

    % 逐步递推
    for k = 1:n_steps
        t = k * dt;

        % 存储当前状态 (NED → ECEF/LLA 转换)
        pos_ned = state(1:3);
        vel_ned_k = state(4:6);

        % NED偏移量转为LLA (近似: 适用于短距离)
        d_lat = pos_ned(1) / 111320;  % 北向偏移转纬度变化 (deg)
        d_lon = pos_ned(2) / (111320 * cosd(ref_lla(1)));  % 东向偏移转经度变化 (deg)
        d_alt = -pos_ned(3);  % 下向偏移转高度变化 (m)

        cur_lla = [ref_lla(1) + d_lat, ref_lla(2) + d_lon, ref_lla(3) + d_alt];
        cur_ecef = wgs84_to_ecef(cur_lla(1), cur_lla(2), cur_lla(3));

        trajectory.pos_lla(:, k) = cur_lla(:);
        trajectory.pos_ecef(:, k) = cur_ecef(:);
        % 速度是向量，只做本时刻局部NED到ECEF的旋转，不叠加位置平移。
        vel_ecef_k = ned_vector_to_ecef(vel_ned_k, cur_lla);
        trajectory.vel_ecef(:, k) = vel_ecef_k(:);

        % 获取当前航段的运动模型
        seg = get_current_segment(segments, t);

        % 状态递推
        switch upper(seg.model)
            case 'CV'
                if length(state) > 6
                    state6 = state(1:6);
                else
                    state6 = state;
                end
                state6 = motion_cv(state6, dt);
                state = state6;
            case 'CA'
                if length(state) < 9
                    state = [state, 0, 0, 0];
                end
                state = motion_ca(state, dt);
            case 'CT'
                if length(state) > 6
                    state6 = state(1:6);
                else
                    state6 = state;
                end
                omega = seg.omega;
                state6 = motion_ct(state6, omega, dt);
                state = state6;
            otherwise
                state(1:3) = state(1:3) + state(4:6) * dt; % 默认CV
        end
    end

end

function segments = build_segments(waypoints, entity, sim_config)
% 根据航路点构建航段信息列表
% 如果没有航路点，返回单一航段

    if isempty(waypoints)
        % 整个仿真时间使用同一运动模型
        segments(1).t_start = 0;
        segments(1).t_end   = sim_config.t_total;
        segments(1).model   = entity.motion_model;
        segments(1).omega   = 0;
        if isfield(entity, 'omega')
            segments(1).omega = entity.omega;
        end
    else
        % 根据航路点构建航段
        n_wp = size(waypoints, 1);
        for i = 1:(n_wp - 1)
            segments(i).t_start = waypoints(i, 1);
            segments(i).t_end   = waypoints(i+1, 1);
            segments(i).model   = entity.motion_model; % 可扩展为每段不同
            segments(i).omega   = 0;
            if isfield(entity, 'omega')
                segments(i).omega = entity.omega;
            end
        end
        % 最后一段延续到仿真结束
        if waypoints(end, 1) < sim_config.t_total
            segments(end).t_end = sim_config.t_total;
        end
    end
end

function seg = get_current_segment(segments, t)
% 获取当前时间对应的航段
    seg = segments(end); % 默认最后一段
    for i = 1:length(segments)
        if t >= segments(i).t_start && t < segments(i).t_end
            seg = segments(i);
            return;
        end
    end
end
