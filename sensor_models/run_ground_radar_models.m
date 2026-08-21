function ground_meas = run_ground_radar_models(ground_truth, sim_config, t, k)
% RUN_GROUND_RADAR_MODELS 调用地面固定雷达站进行量测
%
% 输入:
%   ground_truth - struct, 真相数据
%   sim_config   - struct, 仿真配置
%   t            - 标量, 当前仿真时间 (s)
%   k            - 整数, 当前时间步索引
%
% 输出:
%   ground_meas  - struct数组, 地面雷达量测结果

    ground_meas = struct('sensor_id',{},'source_uid',{},'sensor_type',{},'time',{},...
                         'updated',{},'n_detections',{},'detections',{});

    if ~isfield(sim_config, 'ground_radars') || isempty(sim_config.ground_radars)
        return;
    end

    idx = 0;
    for ri = 1:length(sim_config.ground_radars)
        idx = idx + 1;
        ground_meas(idx) = ground_radar_sensor(ground_truth, sim_config.ground_radars(ri), t, k);
    end
end
