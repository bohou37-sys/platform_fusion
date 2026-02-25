function main_simulation()
% MAIN_SIMULATION 仿真主入口
%
% 执行完整的空域仿真流程:
% 1. 加载配置与场景
% 2. 生成真相轨迹 (第1层)
% 3. 仿真主循环: 传感器仿真 (第2层) → 数据预处理 (第3层) → 融合 (第4层)
% 4. 结果评估与可视化 (第5层)
%
% 用法:
%   main_simulation()

    fprintf('========================================\n');
    fprintf('  空域仿真与多传感器融合追踪系统\n');
    fprintf('========================================\n\n');

    % 添加所有子目录到路径
    addpath(genpath(pwd));

    % ===== 1. 加载配置 =====
    fprintf('[主控] 加载仿真配置...\n');
    sim_config = default_sim_config();

    % 设置随机种子
    rng(sim_config.rng_seed);

    % ===== 2. 加载场景 =====
    fprintf('[主控] 加载仿真场景: 多目标密集空域...\n');
    [ownship, targets, sensor_config] = scenario_dense_airspace(sim_config);
    fprintf('[主控] 本机搭载传感器: %s\n', strjoin(ownship.sensors, ', '));
    fprintf('[主控] 目标数量: %d\n', length(targets));

    % ===== 3. 生成真相轨迹 (第1层) =====
    fprintf('\n[主控] === 第1层: 生成真相轨迹 ===\n');
    ground_truth = run_ground_truth(ownship, targets, sim_config);

    % ===== 4. 仿真主循环 =====
    fprintf('\n[主控] === 开始仿真主循环 ===\n');
    fprintf('[主控] 总时间: %.1f秒, 步长: %.3f秒, 总步数: %d\n', ...
        sim_config.t_total, sim_config.dt, sim_config.n_steps);

    % 预分配结果存储
    results = struct();
    results.sensor_meas_history = cell(sim_config.n_steps, 1);

    for k = 1:sim_config.n_steps
        t = k * sim_config.dt;

        % 获取当前本机状态
        ownship_state = struct();
        ownship_state.pos_ecef  = ground_truth.ownship_traj.pos_ecef(:, k)';
        ownship_state.pos_lla   = ground_truth.ownship_traj.pos_lla(:, k)';
        ownship_state.vel_ecef  = ground_truth.ownship_traj.vel_ecef(:, k)';
        ownship_state.attitude  = ownship.attitude;
        ownship_state.sensors   = ownship.sensors;

        % 第2层: 传感器仿真
        all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t, k);

        % 存储传感器量测
        results.sensor_meas_history{k} = all_sensor_meas;

        % TODO: 第3层 数据预处理
        % preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config);

        % TODO: 第4层 融合处理
        % [tracks, identity, threat] = run_fusion(preprocessed, sim_config);

        % 进度显示
        if mod(k, round(sim_config.n_steps/10)) == 0
            pct = k / sim_config.n_steps * 100;
            n_total_det = 0;
            if ~isempty(all_sensor_meas)
                for s = 1:length(all_sensor_meas)
                    n_total_det = n_total_det + all_sensor_meas(s).n_detections;
                end
            end
            fprintf('[主控] 进度: %.0f%% (t=%.1fs, 本步检测数: %d)\n', pct, t, n_total_det);
        end
    end

    % ===== 5. 结果保存 =====
    results.ground_truth = ground_truth;
    results.sim_config   = sim_config;

    fprintf('\n[主控] ========================================\n');
    fprintf('[主控] 仿真完成!\n');
    fprintf('[主控] ========================================\n');

    % TODO: 可视化与评估
    % plot_3d_scene(ground_truth, results, sim_config);
    % rmse_result = compute_rmse(ground_truth, results);

end
