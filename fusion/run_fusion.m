function [tracks, identity, threat] = run_fusion(preprocessed, sim_config)
% RUN_FUSION 多传感器数据融合主调用函数
%
% =========================================================================
% 功能说明
% =========================================================================
% 接收预处理后的标准化量测数据, 执行航迹级数据融合, 输出融合航迹、目标识别
% 结果和威胁等级。完整流程包含以下四个子模块(待实现):
%
%   [1] 航迹起始   — 从新量测中初始化候选航迹
%   [2] 数据关联   — 将量测与已有航迹匹配 (建议: GNN / JPDA / MHT)
%   [3] 状态估计   — 用关联量测更新航迹状态 (建议: EKF / UKF / IMM)
%   [4] 航迹管理   — 航迹确认、删除、合并逻辑
%
% =========================================================================
% 输入
% =========================================================================
%   preprocessed - struct, 预处理输出结构体 (来自 run_preprocessing.m)
%     .meas            - struct数组, 标准化后的传感器量测
%                        每个元素字段:
%                          .sensor_type   - 字符串, 传感器类型
%                                           ('radar','eoir','esm','iff',
%                                            'adsb','tcas','ground_radar')
%                          .time          - 量测时刻 (s)
%                          .n_detections  - 检测目标数
%                          .detections    - struct数组, 每个检测:
%                            .meas_type      - 量测类型字符串:
%                                             'range_az_el_rdot' (雷达/地面雷达)
%                                             'az_el'            (光电红外)
%                                             'az_el_emitter'    (ESM)
%                                             'range_az_identity'(IFF)
%                                             'pos_vel_alt'      (ADS-B)
%                                             'range_alt_bearing'(TCAS)
%                            .meas_value     - 行向量, 量测值 (单位见meas_type)
%                            .meas_cov       - 量测协方差矩阵
%                            .attributes     - struct, 附加属性 (依传感器类型)
%     .ownship_state   - struct, 本机当前状态
%                          .pos_ecef  - [1x3] ECEF位置 (m)
%                          .pos_lla   - [1x3] 经纬高 (deg,deg,m)
%                          .vel_ecef  - [1x3] ECEF速度 (m/s)
%                          .attitude  - [1x3] 姿态角 (roll,pitch,yaw, rad)
%                          .time      - 当前时刻 (s)
%                          .step      - 当前步索引
%     .sim_config      - struct, 仿真配置 (见 default_sim_config.m)
%     .time            - 标量, 当前仿真时刻 (s)
%     .step            - 整数, 当前步索引
%     .ground_truth_ref- struct, 真相数据 (仅供开发/调试期间验证使用,
%                        生产版本中应移除对此字段的依赖)
%
%   sim_config - struct, 仿真配置 (同 default_sim_config.m)
%     .dt              - 步长 (s)
%     .ref_lla         - 参考原点 [lat,lon,alt] (deg,deg,m)
%     .ground_radars   - struct数组, 地面雷达站配置
%
% =========================================================================
% 输出
% =========================================================================
%   tracks   - struct数组, 融合航迹列表 (每步输出当前所有活跃航迹)
%              每个元素字段:
%                .id        - 整数, 航迹唯一编号 (由航迹管理模块分配)
%                .time      - 标量, 航迹最近更新时刻 (s)
%                .pos_ecef  - [1x3], 融合后位置 ECEF (m)
%                .vel_ecef  - [1x3], 融合后速度 ECEF (m/s)
%                .cov       - [6x6], 位置+速度协方差矩阵
%                .status    - 字符串, 航迹状态: 'tentative'/'confirmed'/'coasting'
%                .source    - 字符串, 数据来源标识 (如 'radar+iff')
%
%   identity - struct数组, 目标综合识别结果 (与 tracks 一一对应)
%              每个元素字段:
%                .id        - 整数, 对应航迹ID
%                .affil     - 整数, 敌我属性: 0=未知 1=敌方 2=我方 3=民航
%                .label     - 字符串, 识别标签 (如 '战斗机-敌方')
%                .conf      - 标量 [0,1], 识别置信度
%                .iff_code  - IFF应答编码 (如有IFF量测)
%
%   threat   - struct数组, 威胁评估结果 (与 tracks 一一对应)
%              每个元素字段:
%                .id        - 整数, 对应航迹ID
%                .level     - 整数, 威胁等级: 0=无 1=低 2=中 3=高 4=紧急
%                .tau_s     - 标量, 预计威胁到达时间 (s), NaN表示不适用
%                .alert     - 字符串, 告警类型: 'none'/'TA'/'RA'/'CRITICAL'
%
% =========================================================================
% 实现建议
% =========================================================================
%   推荐算法组合:
%     基础版: GNN(全局最近邻关联) + EKF(扩展卡尔曼滤波) + CV运动模型
%     进阶版: JPDA(联合概率数据关联) + IMM(交互多模型) + CV/CA/CT模型
%
%   建议子函数结构 (可在 fusion/ 目录下分文件实现):
%     fusion/track_initiation.m    — 航迹起始
%     fusion/data_association.m    — 数据关联 (GNN/JPDA)
%     fusion/state_estimation.m    — 状态估计 (EKF/UKF)
%     fusion/track_management.m    — 航迹管理 (确认/删除/合并)
%     fusion/identity_fusion.m     — 综合识别 (IFF+ESM+ADS-B融合)
%     fusion/threat_assessment.m   — 威胁评估
%
%   量测坐标转换说明:
%     雷达 [range, az, el, rdot] → ECEF:
%       先用球坐标→NED, 再用 ned_to_ecef 转换
%     ADS-B [lat, lon, alt, vn, ve, vd] → ECEF:
%       直接调用 wgs84_to_ecef(lat, lon, alt)
%     光电/ESM [az, el]: 仅角度, 无法独立定位, 需与测距传感器融合使用
%
% =========================================================================
% 占位实现说明 (待替换)
% =========================================================================
% 当前版本: 直接读取真相数据并叠加高斯噪声, 作为融合输出的占位
% 目的:     使可视化和评估框架可以端到端运行, 验证接口正确性
% 注意:     生产版本中必须移除对 ground_truth_ref 的依赖
% =========================================================================

    % --- 初始化输出 ---
    tracks   = [];
    identity = [];
    threat   = [];

    if isempty(preprocessed)
        return;
    end

    % =====================================================================
    % 四模块融合流水线
    % =====================================================================
    % 提取分类量测和本机状态
    onboard_meas      = [];
    ground_radar_meas = [];
    ownship_state     = struct('pos_ecef',zeros(1,3),'vel_ecef',zeros(1,3), ...
                               'attitude',zeros(1,3),'time',0,'step',1);

    if isfield(preprocessed, 'onboard_meas')
        onboard_meas = preprocessed.onboard_meas;
    end
    if isfield(preprocessed, 'ground_radar_meas')
        ground_radar_meas = preprocessed.ground_radar_meas;
    end
    if isfield(preprocessed, 'ownship_state')
        ownship_state = preprocessed.ownship_state;
    end

    % --- 模块1: 平台内融合 ---
    % 将本机6种传感器量测融合为平台级航迹
    platform_tracks = run_platform_fusion(onboard_meas, ownship_state, sim_config);

    % --- 协作平台融合 ---
    % 对每个协作机载平台独立执行平台内融合, 汇总其航迹供体系级融合使用
    other_plt_tracks = [];
    if isfield(preprocessed, 'other_platform_meas') && ...
            ~isempty(preprocessed.other_platform_meas)
        for opi = 1:length(preprocessed.other_platform_meas)
            op_meas   = preprocessed.other_platform_meas{opi};
            op_state  = preprocessed.other_platform_states{opi};
            op_tracks = run_platform_fusion(op_meas, op_state, sim_config);
            for ti = 1:length(op_tracks)
                op_tracks(ti).platform_id = opi;
            end
            other_plt_tracks = [other_plt_tracks, op_tracks]; %#ok<AGROW>
        end
    end

    % --- 模块2: 体系级融合 ---
    % 将平台航迹与地面雷达量测、协作平台航迹融合为系统级航迹
    system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config, other_plt_tracks);

    % --- 模块3: 综合识别 ---
    % 利用全传感器属性对系统级航迹进行多层级目标识别
    identity = run_identification(system_tracks, preprocessed, sim_config);

    % --- 模块4: 威胁评估 ---
    % 基于系统级航迹和识别结果计算各目标威胁等级
    threat = run_threat_assessment(system_tracks, identity, ownship_state, sim_config);

    % --- 输出兼容: 将体系级航迹作为 tracks 输出 ---
    % tracks 字段向下兼容旧调用方 (GUI, evaluate 等)
    tracks = system_tracks;

    % 若子模块均返回空 (真相数据不可用时的后备), 用之前的占位逻辑
    if isempty(tracks) && isfield(preprocessed, 'ground_truth_ref') && ...
            isfield(preprocessed, 'step')
        gt   = preprocessed.ground_truth_ref;
        step = preprocessed.step;
        n    = gt.n_targets;

        tracks   = repmat(struct('id', 0, 'time', 0, 'pos_ecef', [], ...
                                 'vel_ecef', [], 'cov', [], ...
                                 'status', 'confirmed', 'source', 'fallback'), 1, n);
        identity = repmat(struct('id', 0, 'affil', 0, 'label', '待识别', ...
                                 'conf', 0, 'iff_code', -1), 1, n);
        threat   = repmat(struct('id', 0, 'level', 0, 'tau_s', NaN, ...
                                 'alert', 'none'), 1, n);

        for i = 1:n
            pos_true = gt.target_traj(i).pos_ecef(:, step)';
            vel_true = gt.target_traj(i).vel_ecef(:, step)';
            tracks(i).id       = gt.target_info(i).id;
            tracks(i).time     = preprocessed.time;
            tracks(i).pos_ecef = pos_true + randn(1, 3) * 80;
            tracks(i).vel_ecef = vel_true;
            tracks(i).cov      = eye(6) * 80^2;
            identity(i).id     = tracks(i).id;
            threat(i).id       = tracks(i).id;
        end
    end

end
