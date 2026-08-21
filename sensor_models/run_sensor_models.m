function all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t, k)
% RUN_SENSOR_MODELS 传感器层主调用函数
%
% 在当前时间步调用所有已配置的传感器模型, 收集量测数据
%
% 输入:
%   ground_truth  - struct, 真相数据
%   ownship_state - struct, 当前时刻本机状态
%   sensor_config - struct, 传感器参数配置 (由sensor_params()生成)
%   t             - 标量, 当前仿真时间 (s)
%   k             - 整数, 当前时间步索引
%
% 输出:
%   all_sensor_meas - struct数组, 各传感器的量测结果
%     all_sensor_meas(j).sensor_type = ...
%     all_sensor_meas(j).detections  = ...

    sensor_list = ownship_state.sensors;
    n_sensors = length(sensor_list);
    all_sensor_meas = struct('sensor_id',{},'source_uid',{},'sensor_type',{},'time',{},...
                             'updated',{},'n_detections',{},'detections',{});
    idx = 0;

    % 每次新仿真从空的传感器本地批号表开始；后续采样帧持续复用该表。
    if k == 1
        sensor_local_track_id(ground_truth, '__reset__', 0);
    end

    for j = 1:n_sensors
        sensor_type = sensor_list{j};

        switch sensor_type
            case 'radar'
                idx = idx + 1;
                all_sensor_meas(idx) = radar_sensor(ground_truth, ownship_state, ...
                    sensor_config.radar, t, k);
            case 'eoir'
                idx = idx + 1;
                all_sensor_meas(idx) = eoir_sensor(ground_truth, ownship_state, ...
                    sensor_config.eoir, t, k);
            case 'esm'
                idx = idx + 1;
                all_sensor_meas(idx) = esm_sensor(ground_truth, ownship_state, ...
                    sensor_config.esm, t, k);
            case 'iff'
                idx = idx + 1;
                all_sensor_meas(idx) = iff_sensor(ground_truth, ownship_state, ...
                    sensor_config.iff, t, k);
            case 'adsb'
                idx = idx + 1;
                all_sensor_meas(idx) = adsb_sensor(ground_truth, ownship_state, ...
                    sensor_config.adsb, t, k);
            case 'tcas'
                idx = idx + 1;
                all_sensor_meas(idx) = tcas_sensor(ground_truth, ownship_state, ...
                    sensor_config.tcas, t, k);
            otherwise
                warning('未知传感器类型: %s', sensor_type);
        end
    end

end
