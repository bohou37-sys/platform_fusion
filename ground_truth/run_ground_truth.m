function ground_truth = run_ground_truth(ownship, targets, sim_config)
% RUN_GROUND_TRUTH 真相层主函数: 生成所有实体的真实轨迹
%
% 输入:
%   ownship    - struct, 本机实体 (由create_ownship生成)
%   targets    - struct数组, 目标实体数组 (由create_target生成)
%   sim_config - struct, 仿真配置
%
% 输出:
%   ground_truth - struct:
%     .ownship_traj - struct, 本机轨迹 (由generate_trajectory生成)
%     .target_traj  - struct数组, 各目标轨迹
%     .n_targets    - 整数, 目标数量
%     .timestamps   - [1 x n_steps], 时间戳 (s)
%     .sim_config   - 仿真配置副本

    if sim_config.verbose
        fprintf('[真相层] 开始生成真实轨迹...\n');
    end

    % 设置随机种子
    rng(sim_config.rng_seed);

    % 生成本机轨迹
    if sim_config.verbose
        fprintf('[真相层] 生成本机轨迹 (运动模型: %s)...\n', ownship.motion_model);
    end
    ground_truth.ownship_traj = generate_trajectory(ownship, sim_config);

    % 生成各目标轨迹
    n_targets = length(targets);
    ground_truth.n_targets = n_targets;

    for i = 1:n_targets
        if sim_config.verbose
            fprintf('[真相层] 生成目标 %d 轨迹 (型号: %s, 运动模型: %s)...\n', ...
                targets(i).id, targets(i).model_name, targets(i).motion_model);
        end
        uses_relative_path = isfield(targets(i), 'relative_path') && ...
            isstruct(targets(i).relative_path) && ...
            isfield(targets(i).relative_path, 'enabled') && ...
            targets(i).relative_path.enabled;
        if uses_relative_path
            ground_truth.target_traj(i) = generate_relative_trajectory( ...
                targets(i), ground_truth.ownship_traj, sim_config);
        else
            ground_truth.target_traj(i) = generate_trajectory(targets(i), sim_config);
        end

        % 保存目标属性 (供后续传感器和评估使用)
        ground_truth.target_info(i).id          = targets(i).id;
        ground_truth.target_info(i).type_code   = targets(i).type_code;
        ground_truth.target_info(i).affiliation = targets(i).affiliation;
        ground_truth.target_info(i).military    = targets(i).military;
        ground_truth.target_info(i).interClass  = targets(i).interClass;
        ground_truth.target_info(i).model_name  = targets(i).model_name;
        ground_truth.target_info(i).rcs         = targets(i).rcs;
        ground_truth.target_info(i).has_iff     = targets(i).has_iff;
        ground_truth.target_info(i).has_adsb    = targets(i).has_adsb;
        ground_truth.target_info(i).is_emitter  = targets(i).is_emitter;
        ground_truth.target_info(i).emitter_params = targets(i).emitter_params;
        ground_truth.target_info(i).icao_code   = targets(i).icao_code;
        ground_truth.target_info(i).callsign    = targets(i).callsign;
        ground_truth.target_info(i).motion_model = targets(i).motion_model;
        if uses_relative_path
            ground_truth.target_info(i).trajectory_mode = 'relative_bounded';
        else
            ground_truth.target_info(i).trajectory_mode = 'standard';
        end
    end

    % 时间戳
    ground_truth.timestamps = (1:sim_config.n_steps) * sim_config.dt;
    ground_truth.sim_config = sim_config;

    if sim_config.verbose
        fprintf('[真相层] 轨迹生成完成. 本机1架 + 目标%d个, 共%d步.\n', ...
            n_targets, sim_config.n_steps);
    end

end
