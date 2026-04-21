function preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config)
% RUN_PREPROCESSING 多传感器量测预处理主调用函数
%
% =========================================================================
% 功能说明
% =========================================================================
% 对本步所有传感器的原始量测进行预处理, 输出标准化结构体供融合层使用。
% 完整流程包含以下子步骤 (待实现):
%
%   [1] 时间同步   — 将各传感器量测对齐到当前仿真时刻
%   [2] 坐标转换   — 统一转换到 ECEF 或本机 NED 坐标系
%   [3] 格式标准化 — 统一量测结构体字段
%   [4] 误差校正   — 系统偏差估计与补偿 (可选)
%   [5] 量测质量筛选 — 过滤明显异常量测 (可选)
%
% =========================================================================
% 输入
% =========================================================================
%   all_sensor_meas - struct数组, 本步所有传感器原始量测
%                     每个元素来自对应传感器模型的输出, 字段包括:
%                       .sensor_id      - 整数, 传感器编号
%                       .sensor_type    - 字符串, 类型标识:
%                                         'radar' / 'eoir' / 'esm' /
%                                         'iff' / 'adsb' / 'tcas' /
%                                         'ground_radar'
%                       .time           - 量测时刻 (s)
%                       .n_detections   - 本步检测目标数
%                       .detections     - struct数组, 每个检测:
%                         .target_id_true  - 真实目标ID (仅仿真可用)
%                         .meas_type       - 量测类型:
%                                           'range_az_el_rdot' → [m, rad, rad, m/s]
%                                           'az_el'            → [rad, rad]
%                                           'az_el_emitter'    → [rad, rad]
%                                           'range_az_identity'→ [m, rad]
%                                           'pos_vel_alt'      → [deg,deg,m,m/s,m/s,m/s]
%                                           'range_alt_bearing'→ [m, m, rad]
%                         .meas_value      - 行向量, 量测值
%                         .meas_cov        - 量测协方差矩阵
%                         .attributes      - struct, 附加属性
%
%   ownship_state - struct, 本机当前状态
%                     .pos_ecef  - [1x3] ECEF位置 (m)
%                     .pos_lla   - [1x3] 经纬高 (deg,deg,m)
%                     .vel_ecef  - [1x3] ECEF速度 (m/s)
%                     .attitude  - [1x3] 姿态 (roll,pitch,yaw, rad)
%                     .sensors   - cell, 本机已启用传感器名列表
%                     .time      - 当前时刻 (s)
%                     .step      - 当前步索引
%
%   sim_config    - struct, 仿真配置 (见 default_sim_config.m)
%                     .dt              - 步长 (s)
%                     .ref_lla         - 参考原点 [lat,lon,alt]
%                     .ground_radars   - 地面雷达站配置
%                     .ground_truth_ref- 真相数据 (调试用)
%
% =========================================================================
% 输出
% =========================================================================
%   preprocessed - struct, 预处理结果, 直接传入 run_fusion.m
%     .meas            - struct数组, 处理后量测 (与输入 all_sensor_meas 结构相同,
%                        经坐标转换/时间同步后填充)
%     .ownship_state   - struct, 同输入 ownship_state (透传)
%     .sim_config      - struct, 同输入 sim_config (透传)
%     .time            - 标量, 当前仿真时刻 (s)
%     .step            - 整数, 当前步索引
%     .ground_truth_ref- struct, 真相数据 (来自 sim_config, 调试占位用)
%
% =========================================================================
% 占位实现说明 (待替换)
% =========================================================================
% 当前版本: 直接将输入透传到输出, 不做任何处理
% 目的:     保持融合层可运行, 验证数据流通路
% 注意:     生产版本中应在此完成坐标系转换和时间同步
% =========================================================================

    % =====================================================================
    % TODO: 在此处实现预处理流程
    %
    %   step1 = time_synchronize(all_sensor_meas, ownship_state.time);
    %   step2 = convert_to_ecef(step1, ownship_state);
    %   step3 = normalize_measurements(step2);
    %   step4 = correct_systematic_errors(step3, sim_config);
    %   preprocessed.meas = step4;
    % =====================================================================

    % --- 占位实现: 直接透传 ---
    preprocessed = struct();
    preprocessed.meas          = all_sensor_meas;
    preprocessed.ownship_state = ownship_state;
    preprocessed.sim_config    = sim_config;

    if isfield(ownship_state, 'time')
        preprocessed.time = ownship_state.time;
    end
    if isfield(ownship_state, 'step')
        preprocessed.step = ownship_state.step;
    end
    if isfield(sim_config, 'ground_truth_ref')
        preprocessed.ground_truth_ref = sim_config.ground_truth_ref;
    end

    % --- 按传感器来源分离量测 ---
    % .onboard_meas      — 机载传感器: radar/eoir/esm/iff/adsb/tcas
    % .ground_radar_meas — 地面固定雷达站: ground_radar
    onboard_list      = {};
    ground_radar_list = {};
    if ~isempty(all_sensor_meas)
        for mi = 1:length(all_sensor_meas)
            if strcmpi(all_sensor_meas(mi).sensor_type, 'ground_radar')
                ground_radar_list{end+1} = all_sensor_meas(mi); %#ok<AGROW>
            else
                onboard_list{end+1} = all_sensor_meas(mi); %#ok<AGROW>
            end
        end
    end
    % 转换为数组 (空时为 [])
    if isempty(onboard_list)
        preprocessed.onboard_meas = [];
    else
        preprocessed.onboard_meas = [onboard_list{:}];
    end
    if isempty(ground_radar_list)
        preprocessed.ground_radar_meas = [];
    else
        preprocessed.ground_radar_meas = [ground_radar_list{:}];
    end

end
