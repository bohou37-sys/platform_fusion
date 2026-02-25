function preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config)
% RUN_PREPROCESSING 预处理层主调用函数
%
% 对所有传感器量测进行预处理:
% 1. 坐标系转换 — 统一到本机NED坐标系
% 2. 时间同步 — 对齐到统一时间轴
% 3. 数据格式统一 — 标准化量测结构
% 4. 误差校正 — 系统误差补偿
%
% 输入:
%   all_sensor_meas - struct数组, 各传感器量测
%   ownship_state   - struct, 本机当前状态
%   sim_config      - struct, 仿真配置
%
% 输出:
%   preprocessed - struct数组, 预处理后的量测数据

    % TODO: 实现预处理流程
    preprocessed = struct();
    preprocessed.meas = all_sensor_meas; % 暂时直接传递
    preprocessed.ownship_state = ownship_state;
    preprocessed.sim_config = sim_config;
    if isfield(ownship_state, 'time')
        preprocessed.time = ownship_state.time;
    end
    if isfield(ownship_state, 'step')
        preprocessed.step = ownship_state.step;
    end
    if isfield(sim_config, 'ground_truth_ref')
        preprocessed.ground_truth_ref = sim_config.ground_truth_ref;
    end

end
