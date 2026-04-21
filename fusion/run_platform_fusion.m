function platform_tracks = run_platform_fusion(onboard_meas, ownship_state, sim_config)
% RUN_PLATFORM_FUSION 平台内融合: 融合本机6种机载传感器数据生成平台级航迹
%
% =========================================================================
% 功能说明
% =========================================================================
% 将雷达/光电红外/ESM/IFF/ADS-B/TCAS的原始量测融合，产生本机平台内
% 的统一目标航迹（第一级融合）。
%
% 每种传感器在融合中的角色:
%   雷达(radar)    — 主定位传感器: 提供[距离/方位/俯仰/径向速度]
%   ADS-B(adsb)    — 协作目标精确位置: 提供[经纬高/速度/ICAO/航班号]
%   IFF(iff)       — 敌我识别: 不参与位置融合, 更新 sensor_attrs.iff_code
%   ESM(esm)       — 被动测向+辐射源: 提供[方位/俯仰/频率/PRI/PW]
%                    单独无法定位, 辅助航迹关联+emissor类型判定
%   光电/红外(eoir) — 被动角度: 提供[方位/俯仰], 辅助近距跟踪
%   TCAS(tcas)     — 相对位置: 提供[相对距离/高度差/方位], 防撞辅助
%
% =========================================================================
% 输入
% =========================================================================
%   onboard_meas  - struct数组, 本机机载传感器量测 (来自 run_preprocessing.onboard_meas)
%                   传感器类型: 'radar'/'eoir'/'esm'/'iff'/'adsb'/'tcas'
%                   每个元素字段:
%                     .sensor_id     - 整数, 传感器编号
%                     .sensor_type   - 字符串, 传感器类型
%                     .time          - 量测时刻 (s)
%                     .n_detections  - 本步检测目标数 (0表示本步未刷新)
%                     .detections    - struct数组, 每个检测:
%                       .target_id_true - 真实目标ID (仅仿真可用)
%                       .meas_type      - 量测类型:
%                                         'range_az_el_rdot' [m, rad, rad, m/s]
%                                         'az_el'            [rad, rad]
%                                         'az_el_emitter'    [rad, rad]
%                                         'range_az_identity'[m, rad]
%                                         'pos_vel_alt'      [deg,deg,m,m/s,m/s,m/s]
%                                         'range_alt_bearing'[m, m, rad]
%                       .meas_value     - 行向量, 量测值
%                       .meas_cov       - 量测协方差矩阵
%                       .attributes     - struct, 附加属性:
%                                         (IFF)  .identity_code, .altitude
%                                         (ADS-B).icao, .callsign, .type_code
%                                         (ESM)  .freq, .pri, .pw, .emitter_type
%
%   ownship_state - struct, 本机当前状态
%                     .pos_ecef  - [1x3] ECEF位置 (m)
%                     .vel_ecef  - [1x3] ECEF速度 (m/s)
%                     .attitude  - [1x3] 姿态角 (roll,pitch,yaw, rad)
%                     .time      - 当前时刻 (s)
%                     .step      - 当前步索引
%
%   sim_config    - struct, 仿真配置
%                     .dt, .ref_lla, .ground_truth_ref (调试用)
%
% =========================================================================
% 输出
% =========================================================================
%   platform_tracks - struct数组, 平台级融合航迹 (每步输出所有活跃航迹)
%                     每个元素字段:
%                       .id           - 整数, 平台内航迹编号
%                       .time         - 最近更新时刻 (s)
%                       .pos_ecef     - [1x3] 位置 ECEF (m)
%                       .vel_ecef     - [1x3] 速度 ECEF (m/s)
%                       .cov          - [6x6] 位置+速度协方差 (m², m²/s²)
%                       .status       - 字符串: 'tentative'/'confirmed'/'coasting'
%                       .source       - 贡献传感器列表 (如 'radar+iff+adsb')
%                       .sensor_attrs - struct, 各传感器提供的属性信息:
%                         .adsb_info  - struct或[], ADS-B关联信息
%                                         .icao, .callsign, .type_code
%                         .iff_code   - 整数或-1, IFF应答编码
%                         .esm_info   - struct或[], ESM辐射源特征
%                                         .freq, .pri, .pw, .emitter_type
%
% =========================================================================
% 融合算法建议 (待实现)
% =========================================================================
%   基础版: 单传感器(雷达) GNN + EKF + CV
%     persistent tracks_state;  % 跨步保持航迹状态
%     [assoc, new_meas] = data_association(radar_meas, tracks_state, sim_config);
%     tracks_state = state_estimation(tracks_state, assoc, sim_config);
%     tracks_state = track_management(tracks_state, assoc, sim_config);
%     % IFF/ADS-B/ESM量测更新 sensor_attrs 字段(不更新位置)
%     platform_tracks = tracks_state;
%
%   进阶版: 多传感器异步融合
%     - 雷达/ADS-B 参与位置状态更新 (EKF更新步)
%     - ESM 参与航迹关联(以方位角辅助门限判断), 属性存入sensor_attrs
%     - IFF 属性存入sensor_attrs.iff_code
%     - EOIR 参与近距角度跟踪 (当目标在100km以内时)
%     - TCAS 用于近距碰撞告警横向验证
%
% 子函数:
%   track_initiation.m  — 从未关联测量中初始化新航迹
%   data_association.m  — GNN/JPDA关联 (马氏距离门)
%   state_estimation.m  — EKF/UKF状态更新
%   track_management.m  — M/N确认, 连续N步未关联则删除
%
% =========================================================================
% 占位实现 (待替换)
% =========================================================================
% 当前: 直接读取真相数据并叠加高斯噪声 (仅用于验证接口流通)
% =========================================================================

    platform_tracks = [];
    if isempty(onboard_meas)
        return;
    end

    % TODO: 实现平台内融合
    %   radar_meas = filter_by_type(onboard_meas, 'radar');
    %   adsb_meas  = filter_by_type(onboard_meas, 'adsb');
    %   [assoc, new_meas] = data_association(radar_meas, platform_tracks, sim_config);
    %   platform_tracks   = state_estimation(platform_tracks, assoc, sim_config);
    %   platform_tracks   = track_management(platform_tracks, sim_config);
    %   platform_tracks   = enrich_attributes(platform_tracks, onboard_meas);

    % --- 占位实现: 从真相+噪声构建航迹 ---
    if isfield(sim_config, 'ground_truth_ref') && ~isempty(sim_config.ground_truth_ref)
        gt   = sim_config.ground_truth_ref;
        step = ownship_state.step;
        n    = gt.n_targets;
        platform_tracks = build_placeholder_tracks(gt, step, n, ...
            ownship_state.time, 80, 'onboard');
    end

end

% =========================================================================
% 本地辅助函数 (占位用, 实现后可删除)
% =========================================================================
function tracks = build_placeholder_tracks(gt, step, n, t, noise_m, src)
    tracks = repmat(struct( ...
        'id', 0, 'time', 0, ...
        'pos_ecef', zeros(1,3), 'vel_ecef', zeros(1,3), ...
        'cov', eye(6), 'status', 'confirmed', ...
        'source', src, 'sensor_attrs', struct( ...
            'adsb_info', [], 'iff_code', -1, 'esm_info', [])), 1, n);
    for i = 1:n
        tracks(i).id       = gt.target_info(i).id;
        tracks(i).time     = t;
        tracks(i).pos_ecef = gt.target_traj(i).pos_ecef(:, step)' + randn(1,3) * noise_m;
        tracks(i).vel_ecef = gt.target_traj(i).vel_ecef(:, step)';
        tracks(i).cov      = eye(6) * noise_m^2;
    end
end
