function [tracks, identity, threat, diagnostics] = run_fusion(preprocessed, sim_config)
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
    diagnostics = struct( ...
        'platform_tracks', [], 'system_tracks', [], 'ground_tracks', [], ...
        'timing', struct('platform_s', NaN, 'system_s', NaN, ...
                         'identification_s', NaN, 'threat_s', NaN, ...
                         'total_s', NaN), ...
        'memory', empty_fusion_memory_diagnostics());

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
    total_timer = tic;
    sample_memory = fusion_memory_sample_due(sim_config, ownship_state);
    if sample_memory
        fusion_memory_before = memory_snapshot();
    end
    module_timer = tic;
    platform_tracks = run_platform_fusion(onboard_meas, ownship_state, sim_config);
    diagnostics.timing.platform_s = toc(module_timer);
    if sample_memory
        fusion_memory_after_platform = memory_snapshot();
    end

    % --- 模块2: 体系级融合 ---
    % 将本机平台航迹与地面雷达站量测融合为系统级航迹
    module_timer = tic;
    [system_tracks, raw_gr_tracks] = run_system_fusion(platform_tracks, ground_radar_meas, sim_config);
    diagnostics.timing.system_s = toc(module_timer);
    if sample_memory
        fusion_memory_after_system = memory_snapshot();
    end

    % --- 模块3: 综合识别 ---
    % 利用全传感器属性对系统级航迹进行多层级目标识别
    module_timer = tic;
    identity = run_identification(system_tracks, preprocessed, sim_config);
    diagnostics.timing.identification_s = toc(module_timer);
    if sample_memory
        fusion_memory_after_identification = memory_snapshot();
    end

    % --- 模块4: 威胁评估 ---
    % 基于系统级航迹和识别结果计算各目标威胁等级
    module_timer = tic;
    threat = run_threat_assessment(system_tracks, identity, ownship_state, sim_config);
    diagnostics.timing.threat_s = toc(module_timer);
    if sample_memory
        fusion_memory_after_threat = memory_snapshot();
        diagnostics.memory = build_fusion_memory_diagnostics( ...
            fusion_memory_before, fusion_memory_after_platform, ...
            fusion_memory_after_system, fusion_memory_after_identification, ...
            fusion_memory_after_threat);
    end

    % --- 输出兼容: 将体系级航迹作为 tracks 输出 ---
    % tracks 字段向下兼容旧调用方 (GUI, evaluate 等)
    tracks = system_tracks;
    diagnostics.platform_tracks = platform_tracks;
    diagnostics.system_tracks = system_tracks;
    diagnostics.ground_tracks = raw_gr_tracks;

    % =====================================================================
    % [Phase C] 1Hz 三维空间全息快照静默落盘
    % =====================================================================
    persistent t2tf_3d_spatial_log;
    persistent is_spatial_init;
    persistent next_snapshot_time;

    if isfield(sim_config, 'reset_tracks') && sim_config.reset_tracks
        t2tf_3d_spatial_log = struct('static', [], 'snapshots', {});
        is_spatial_init = false;
        next_snapshot_time = 0;
    end

    if isempty(next_snapshot_time)
        next_snapshot_time = 0;
    end

    % 提取当前仿真时间
    if isfield(ownship_state, 'time')
        current_t = ownship_state.time;

        % 严格通过时间锁进行 1Hz 降采样触发，规避浮点精度问题
        if current_t >= (next_snapshot_time - sim_config.dt / 2)

            % 1. 初始化静态场景参数 (仅存一次)
            if isempty(is_spatial_init) || ~is_spatial_init
                t2tf_3d_spatial_log(1).static.ref_lla = sim_config.ref_lla;
                t2tf_3d_spatial_log(1).static.radars = [];
                if isfield(sim_config, 'ground_radars') && ~isempty(sim_config.ground_radars)
                    for r_idx = 1:length(sim_config.ground_radars)
                        lla = sim_config.ground_radars(r_idx).pos_lla;
                        t2tf_3d_spatial_log(1).static.radars(r_idx).id = sim_config.ground_radars(r_idx).id;
                        t2tf_3d_spatial_log(1).static.radars(r_idx).pos_ecef = wgs84_to_ecef(lla(1), lla(2), lla(3));
                    end
                end
                is_spatial_init = true;
            end

            % 2. 构建当前时刻动态快照
            snapshot.time = current_t;
            snapshot.ownship_pos_ecef = ownship_state.pos_ecef;

            % 提取真实物理目标 3D 坐标
            snapshot.true_targets = [];
            if isfield(preprocessed, 'ground_truth_ref') && ~isempty(preprocessed.ground_truth_ref)
                gt = preprocessed.ground_truth_ref;
                step = ownship_state.step;
                for t_idx = 1:gt.n_targets
                    snapshot.true_targets(t_idx).id = gt.target_info(t_idx).id;
                    snapshot.true_targets(t_idx).pos_ecef = gt.target_traj(t_idx).pos_ecef(:, step)';
                end
            end

            % 提取机载平台航迹 3D 坐标
            snapshot.platform_tracks = [];
            if ~isempty(platform_tracks)
                for p_idx = 1:length(platform_tracks)
                    snapshot.platform_tracks(p_idx).id = platform_tracks(p_idx).id;
                    snapshot.platform_tracks(p_idx).pos_ecef = platform_tracks(p_idx).pos_ecef;
                end
            end

            % 提取体系级最终输出的轻量1 Hz快照。该字段记录真正交给识别、
            % 威胁评估和GUI实时态势的system_tracks，而不是原始地面站航迹。
            % 为控制历史内存和MAT文件体积，只保存离线空间诊断所需的身份、
            % 运动状态、来源和仿真真值探针；不复制6×6协方差、属性树、逐站
            % 报告或绑定表。现有GUI不读取该新增字段，因此显示逻辑保持不变。
            snapshot.system_tracks = [];
            if ~isempty(system_tracks)
                for s_idx = 1:length(system_tracks)
                    snapshot.system_tracks(s_idx).id = system_tracks(s_idx).id;
                    snapshot.system_tracks(s_idx).time = system_tracks(s_idx).time;
                    snapshot.system_tracks(s_idx).pos_ecef = ...
                        system_tracks(s_idx).pos_ecef;
                    snapshot.system_tracks(s_idx).vel_ecef = ...
                        system_tracks(s_idx).vel_ecef;
                    snapshot.system_tracks(s_idx).status = ...
                        system_tracks(s_idx).status;
                    snapshot.system_tracks(s_idx).source = ...
                        system_tracks(s_idx).source;
                    snapshot.system_tracks(s_idx).is_blind_output = ...
                        system_tracks(s_idx).id >= 20000;
                    if isfield(system_tracks(s_idx), 'target_id_true')
                        snapshot.system_tracks(s_idx).target_id_true = ...
                            system_tracks(s_idx).target_id_true;
                    else
                        snapshot.system_tracks(s_idx).target_id_true = -1;
                    end
                end
            end

            % 提取地面雷达确认航迹 3D 坐标 (★ 绕过重影过滤，使用全量航迹)
            snapshot.ground_tracks = [];
            if exist('raw_gr_tracks', 'var') && ~isempty(raw_gr_tracks)
                for gr_idx = 1:length(raw_gr_tracks)
                    snapshot.ground_tracks(gr_idx).id = raw_gr_tracks(gr_idx).id;
                    % raw_gr_tracks 内部 state 是列向量 [x;y;z;vx;vy;vz]
                    snapshot.ground_tracks(gr_idx).pos_ecef = raw_gr_tracks(gr_idx).state(1:3)';
                end
            end

            % 3. 追加保存并更新时间锁
            t2tf_3d_spatial_log(1).snapshots(end+1) = snapshot;
            next_snapshot_time = next_snapshot_time + 1.0;

            if ~exist('results', 'dir')
                mkdir('results');
            end
            save('results/t2tf_3d_spatial_log.mat', 't2tf_3d_spatial_log');
        end
    end

    

    diagnostics.system_tracks = tracks;
    diagnostics.timing.total_s = toc(total_timer);

end

function memory_info = empty_fusion_memory_diagnostics()
    memory_info = struct( ...
        'sampled', false, ...
        'baseline_mb', NaN, ...
        'platform_delta_mb', NaN, ...
        'system_delta_mb', NaN, ...
        'identification_delta_mb', NaN, ...
        'threat_delta_mb', NaN, ...
        'after_platform_mb', NaN, ...
        'after_system_mb', NaN, ...
        'after_identification_mb', NaN, ...
        'after_threat_mb', NaN);
end

function should_sample = fusion_memory_sample_due(sim_config, ownship_state)
    should_sample = false;
    if ~isstruct(sim_config) || ~isfield(sim_config, 'memory_monitor') || ...
            ~isstruct(sim_config.memory_monitor) || ...
            ~isfield(sim_config.memory_monitor, 'enabled') || ...
            ~sim_config.memory_monitor.enabled
        return;
    end
    step = field_or(ownship_state, 'step', 0);
    stride = field_or(sim_config.memory_monitor, 'sample_stride', 100);
    if ~isfinite(step) || ~isfinite(stride) || step < 1
        return;
    end
    stride = max(1, round(stride));
    should_sample = step == 1 || mod(step - 1, stride) == 0;
end

function memory_info = build_fusion_memory_diagnostics(before, platform, system, identification, threat)
    memory_info = empty_fusion_memory_diagnostics();
    memory_info.sampled = before.available && platform.available && ...
        system.available && identification.available && threat.available;
    memory_info.baseline_mb = bytes_to_mb(before.matlab_bytes);
    memory_info.after_platform_mb = bytes_to_mb(platform.matlab_bytes);
    memory_info.after_system_mb = bytes_to_mb(system.matlab_bytes);
    memory_info.after_identification_mb = bytes_to_mb(identification.matlab_bytes);
    memory_info.after_threat_mb = bytes_to_mb(threat.matlab_bytes);
    memory_info.platform_delta_mb = memory_info.after_platform_mb - memory_info.baseline_mb;
    memory_info.system_delta_mb = memory_info.after_system_mb - memory_info.after_platform_mb;
    memory_info.identification_delta_mb = memory_info.after_identification_mb - ...
        memory_info.after_system_mb;
    memory_info.threat_delta_mb = memory_info.after_threat_mb - ...
        memory_info.after_identification_mb;
end

function value = field_or(data, field_name, default_value)
    value = default_value;
    if isstruct(data) && isfield(data, field_name) && ~isempty(data.(field_name))
        value = data.(field_name);
    end
end

function mb = bytes_to_mb(bytes)
    if isempty(bytes) || ~isfinite(bytes)
        mb = NaN;
    else
        mb = double(bytes) / 1024 / 1024;
    end
end
