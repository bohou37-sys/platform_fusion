function [system_tracks, raw_gr_tracks, fusion_diagnostics] = run_system_fusion( ...
    platform_tracks, ground_radar_meas, sim_config)
% schema v11：盲区独立动态权重/切换证据随state持久化，报文头含空心跳；
% 冲突仅在盲区发布层抑制。此入口仍不修改平台运动状态，平台策略函数独立维护。

% RUN_SYSTEM_FUSION 体系级融合：融合平台级航迹与多站独立地面数据链。
%
% =========================================================================
% 功能说明
% =========================================================================
% 在平台内融合的基础上，将本机平台航迹与地面固定雷达站量测融合，
% 产生体系级统一目标航迹（第二级融合）。
% 平台T2TA默认采用guarded_competition+age：原始门内全矩阵竞争，当前确认边
% 按连续健康时长获得0.5～1权重，其余边为1；足够更优且局部损失受限的同一
% 替换组连续3份有效报文后原子提交。首次确认2/3，健康解除独立于竞争。
% 候选与生效身份及状态分开保存；真值只进入离线评价。legacy_direct供对照。
% guarded_competition在同一核心内增加替换收益、局部损失和有限次重解审核；
% fixed/age权重可独立配置。诊断分别保留原始提议、最终提议、审核过程和生效关系，
% 不将被拒绝候选发布为关联，也不因重解多次累计同一报文证据。
% age仅使用连续健康时长，未建模残差方差；weighted_competition+fixed+0.7保留旧对照。
% 同平台单关系替换允许未确认新成员连续3份有效优势证据后接替无去向旧成员；
% 等待期继续发布旧绑定，提交期原子交接，旧接收成员保留供后续平台/盲区处理。
%
% =========================================================================
% Phase A (真值分组基准版) — 地面雷达站级航迹生成
% =========================================================================
%   按雷达站物理隔离，独立维护各站航迹:
%     - 每站独立状态管理（system_fusion_v3_state.station_states）
%     - 站级循环: 预测(CV) → 按target_id_true确定量测归属 → KF更新
%     - target_id_true只在仿真站级航迹生成边界内使用，下游体系关联、
%       盲区聚类、来源选择和融合决策仍只读取正式复合身份与运动状态
%     - 尊重量测自身时间戳，不做超前外推
%     - 空扫描处理: 预测 + 老化 + 删除
%
% =========================================================================
% Phase B (V3.0) — 体系级 T2TF: 五模块数据链融合
% =========================================================================
%   背景: 真实数据链环境
%     - 单帧快照: 每包仅含当前瞬时状态，无历史序列
%     - 配置时延: 各雷达站独立设置链路时延，默认8s
%     - 信息降维: 13字段目标协议，不含协方差矩阵
%
%   五模块架构:
%     模块一 — 逐站数据链打包发送器 (默认每1s触发, schema v4报文)
%     模块二 — 逐站独立延迟队列 (可扩容环形缓冲, 容量按时延计算)
%     模块三 — 根据先验知识建立数据链估计误差协方差矩阵 (WGS84→ECEF + 静态P=diag(150²,30²))
%     模块四 — 1500帧历史缓冲区 (30s窗口, 时空对齐)
%     模块五 — 6D加权竞争 + 首次2/3确认 + 连续3包整组切换
%
% =========================================================================
% 旧版Phase D — 物理隔离基础: 接收端盲区缓存 + 盲推外推
% =========================================================================
%   修复"上帝视角"漏洞: 输出组装不直接读取无延迟的站级航迹数据库,
%   盲区目标唯一情报源为数据链报文解包结果 (unpacked_array):
%     - system_fusion_v3_state.rx_link_tracks: 正式接收端缓存, 复合身份管理
%         .sample_time  — 物理采样时间 (用于盲推 dt 计算)
%         .last_rx_time — 网络接收时间 (用于配置化超时清理)
%     - 输出抑制与缓存保留解耦: 阶段F起只有双账本正式确认形成的
%       platform_owned才抑制独立输出；未确认平台候选不抑制。接管期间盲区
%       航迹继续影子维护，确认支持消失后以原blind_track_id恢复
%     - 盲推外推: pos_ecef += vel_ecef * (current_time - 采样时间),
%       补偿配置链路延迟造成的空间误差, 对齐当前仿真时间步
%     - raw_gr_tracks 仅供离线 3D 诊断, 严禁参与 system_tracks 拼接
%
% =========================================================================
% 输入
% =========================================================================
%   platform_tracks    - 平台内融合航迹 (来自 run_platform_fusion.m)
%   ground_radar_meas  - 地面雷达站量测 (来自 run_preprocessing)
%   sim_config         - 仿真配置 (.dt, .ref_lla, .ground_radars, .reset_tracks)
%
% =========================================================================
% 输出
% =========================================================================
%   system_tracks - 体系级航迹: [platform_tracks(来源已投影), 唯一盲区体系航迹]
%                   阶段E起盲区输出只来自blind_tracks_db，不再逐条遍历
%                   rx_link_tracks；同一目标的多站成员共享一个.id>=20000，
%                   运动状态采用最佳数据链来源并外推到current_time
%   计时诊断：每个处理步记录接收端完整耗时，覆盖解包、关联、盲区、接管、
%       输出和内存诊断；地面站输入生成/发送仿真、初始化、磁盘保存和绘图不计。
%       耗时ms、仿真时刻s；原algo_time_ms仍为逐站单包的嵌套关联明细。
%                   平台航迹 .sensor_attrs 保持平台级原值，地面属性不写入该字段
%                   .sensor_batch_bindings 透传机载1..6号来源；确认关联的
%                   平台航迹及独立盲区航迹均追加地面站
%                   sensor_id=6+station_id，批号取该站数据链航迹批号
%                   .datalink_attribute_reports 对平台和盲区目标均按站列举
%                   未投票、未平均的原始属性
%   raw_gr_tracks - 各站确认航迹的只读展平诊断视图，.id是本站批号，
%                   必须与.station_id共同解释；.state为6x1列向量，
%                   仅供run_fusion.m离线3D诊断快照，严禁参与实时态势拼接
%   fusion_diagnostics
%                 - 可选只读运行诊断struct。第三输出只用于自动化测试、链路
%                   监视和离线排障，不参与任何在线融合决策，包含当前时刻、
%                   每站发送/接收/队列统计、本步到期报文顺序，以及
%                   当前平台/盲区关联账本、盲区航迹和本步盲区分配的轻量快照。
%
% 多数据链正式版阶段B说明:
%   - system_fusion_v3_state.station_states已接管站级跟踪；每站拥有独立
%     tracks_db/next_track_id，并在reset后分别从station_track_id=1起批；
%   - 站级数据链身份已改为(station_id, station_track_id)，接收缓存、平台
%     关联账本、确认直分配、惩罚和盲区抑制均使用复合身份；
%   - 盲区对外体系ID由独立blind_next_id从20000开始分配，不再直接复用
%     每站从1开始的数据链航迹批号；
%   - 原始local_track_id飞线保持撤销，地面sensor_batch_id正式表示本站
%     station_track_id。
%
% 多数据链正式版阶段C说明:
%   - system_fusion_v3_state.link_channels已正式接管逐站发送时钟、序列号、
%     时延、环形队列和收发/丢包/峰值深度统计；
%   - 每站默认按sim_config.system_fusion.datalink_interval_s=1s独立打包，
%     报文头station_id与目标id共同构成正式数据链身份；
%   - 无已完成10 s预热的站级航迹时仍发送空报文头作为链路心跳；空包计入
%     链路统计，但不会
%     进入目标关联、接收缓存或盲区航迹库；
%   - 每步收集全部链路中已经到期的报文，并按sample_time、station_id、
%     sequence_number稳定排序后逐包解包，运行结果不依赖配置数组排列顺序；
%   - 单链队列达到容量时先按两倍扩容，绝不静默覆盖旧报文。
%
% 多数据链正式版阶段D说明:
%   - 每份站级报文内部独立执行一对一分配，不同站可同时关联同一平台航迹；
%   - 账本以(station_id, station_track_id, platform_id)为假设键，惩罚与冲突
%     降级严格限定在本站，不影响其他站的同号航迹；
%   - 所有到期报文结算后，从确认账本和接收缓存统一重建平台的多站批号绑定、
%     contributing_sources与datalink_attribute_reports；
%   - 平台位置、速度、协方差和sensor_attrs不接受地面数据链更新；
%   - 旧日志字段保持，新增station_track_id、packet_sequence、分配方式和逐站属性，
%     为阶段G多站分析脚本保留完整数据接口。
%
% 多数据链正式版阶段E说明:
%   - blind_link_assoc_db和blind_tracks_db已正式接管盲区跨链归属及唯一输出；
%   - 所有站基于同一份current_time冻结预测快照分别执行一对一Hungarian，
%     汇总后统一更新，允许不同站多对一归属同一blind_track_id；
%   - 全部未匹配成员先执行跨站完整一致性聚类，每个新生簇只分配一个20000+
%     体系ID，禁止A-B、B-C兼容但A-C不兼容的链式误合并；
%   - 盲区运动状态不做CI或跨站平均，只采用物理采样时间更新的最佳来源，并
%     通过评分裕量和连续次数抑制频繁切换；不使用雷达站位置或原始量测；
%   - 盲区绑定和属性按全部活动确认成员逐站原样列举，sensor_attrs保持空模板。
%
% 多数据链正式版阶段F说明:
%   - 平台—盲区接管必须由同一复合成员在盲区账本和平台账本中同时confirmed
%     触发；平台侧仅有候选假设时，盲区输出和维护均不受影响；
%   - 接管只改变所有权与对外可见性，不删除盲区体系航迹。被接管航迹继续按
%     数据链更新状态、成员和逐站属性，平台支持消失后以原20000+ ID恢复；
%   - 一个盲区航迹同时支持多个平台时，若当前所有者仍有支持则保持并诊断
%     冲突；否则保守不接管，禁止按较小平台ID或真值强制合并；
%   - 被接管盲区航迹的其余活动确认成员可投影为平台地面贡献；同站直接平台
%     关联优先于间接投影，运动状态、协方差和sensor_attrs始终不被改写。
%
% 阶段G保存与分析边界:
%   - 平台/盲区在线判决仍完全沿用阶段A～F语义；阶段G只整理诊断数据与写盘；
%   - 同一秒内各站报文先在内存中全部结算，主流程末尾再集中保存一次；
%   - 微观、耗时和原始站级日志均发布复合身份schema，离线程序不得再把
%     station_track_id解释为跨站全局唯一编号。
%
% 低内存版本迁移边界：
%   - 本函数仍直接接收run_platform_fusion输出的完整platform_tracks，在线
%     贡献投影可以正常读取并透传sensor_batch_bindings；
%   - 只有体系融合内部用于“数据链采样时刻对齐”的30 s环形历史会调用
%     fusion/system_fusion/compact_system_fusion_platform_history.m压缩，只保留
%     id/time/pos_ecef/vel_ecef/cov/target_id_true六个关联与评估必需字段；
%   - 该内部压缩不会改写输入platform_tracks，也不改变GUI历史、回放、磁盘
%     日志或平台级融合模块，因而不会越过体系级关联融合的职责边界。
% =========================================================================

% =========================================================================
% 持久化内存 (跨仿真步保持)
% =========================================================================
persistent history_buffer;     % [Phase B] 平台航迹历史快照环形缓冲
persistent t2tf_frame_metrics; % 每个接收端处理步的完整耗时，独立于逐包关联指标
persistent t2tf_eval_metrics;  % [阶段D] 离线性能统计: 逐站报文身份、决策计数和耗时
persistent t2tf_micro_logs;    % [Phase C] 微观埋点: 逐事件详细日志 (Gantt图数据源)
persistent t2tf_raw_gr_logs;   % [阶段G] 1Hz原始站级确认航迹快照（允许空快照）
persistent t2tf_state_diagnostic_logs; % [阶段G] 1Hz链路/账本/盲区/接管只读快照
persistent t2tf_blind_algorithm_logs; % [诊断] 盲区逐事件候选/聚类/状态/所有权旁路日志
persistent system_fusion_v3_state; % [多链路阶段C] 正式站级/链路/账本/缓存状态

% =========================================================================
% 可配置常量
% =========================================================================
% --- Phase A 常量 ---
PROCESS_NOISE_Q = 10^2;     % 连续时间白噪声加速度强度 (m/s^2)^2
MISS_DELETE     = 5;        % 连续未关联超此值 -> 删除
HIT_CONFIRM     = 3;        % hit_count 超此值 -> 确认航迹
DT_EPS          = 1e-5;     % 时间差忽略阈值 (s)

% --- 历史对齐与状态重构常量 ---
% 数据链发送间隔、逐站时延和队列容量自多链路阶段C起全部来自正式
% system_fusion_v3_state.link_channels，不再在主函数中保留共享常量。
HISTORY_BUFFER_SIZE     = 1500;     % 历史帧缓冲区大小 (30s@50Hz)
SIGMA_POS_RECONSTRUCTED = 150;      % 重构位置标准差 (m)
SIGMA_VEL_RECONSTRUCTED = 30;       % 重构速度标准差 (m/s)
GATE_THRESHOLD_T2TF     = 200;    % chi2(6) 卡方门限 (T2TF关联, 6D马氏距离, 安全网)
%GATE_THRESHOLD_T2TF     = 16.27;    % chi2(3) 卡方门限 (T2TF关联)

% =========================================================================
% 0. 提取当前仿真时间 + 初始化与重置
% =========================================================================
% 从量测或航迹中提取当前时间 (不修改 sim_config 接口)
current_time = 0;
if ~isempty(ground_radar_meas)
    current_time = ground_radar_meas(1).time;
elseif ~isempty(platform_tracks)
    current_time = platform_tracks(1).time;
end
results_dir = resolve_analysis_results_dir(sim_config);

% --- 重置检查 ---
if isfield(sim_config, 'reset_tracks') && sim_config.reset_tracks
    history_buffer   = [];
    t2tf_eval_metrics = [];
    t2tf_frame_metrics = repmat(frame_timing_template(), 1, 0);
    t2tf_micro_logs   = empty_t2tf_micro_events();
    t2tf_raw_gr_logs   = [];
    t2tf_state_diagnostic_logs = empty_system_fusion_diagnostic_logs();
    t2tf_blind_algorithm_logs = empty_blind_algorithm_diagnostic_logs();
    system_fusion_v3_state = init_system_fusion_state(sim_config);

    % ---- [Phase C.3.2] 静默保存轻量级真值与配置 (仅在仿真首步执行一次) ----
    lite_results.sim_config = sim_config;
    if isfield(sim_config, 'ground_truth_ref')
        lite_results.ground_truth = sim_config.ground_truth_ref;
    end
    if ~exist(results_dir, 'dir')
        mkdir(results_dir);
    end
    save(fullfile(results_dir, 'sim_results_lite.mat'), 'lite_results');
    % 重置时立即用类型稳定的空数据覆盖上一轮五类体系分析日志。这里属于
    % 仿真事务初始化，不计入运行期“每秒最多一次”的集中保存节拍。
    reset_platform_options = ...
        system_fusion_v3_state.options.platform_assoc;
    save_system_fusion_analysis_logs(results_dir, prepare_system_fusion_analysis_logs(t2tf_micro_logs, ...
        t2tf_eval_metrics, t2tf_raw_gr_logs, t2tf_state_diagnostic_logs, ...
        t2tf_blind_algorithm_logs, ...
        system_fusion_v3_state.link_channels, ...
        reset_platform_options.window_m, ...
        reset_platform_options.window_n, ...
        system_fusion_v3_state.options.result_save_interval_s, ...
        system_fusion_v3_state.options.ground_track_reporting, ...
        system_fusion_v3_state.options.blind_assoc, ...
        system_fusion_v3_state.options.blind_state, ...
        system_fusion_v3_state.options.platform_assoc));
end

% --- 初始化各 persistent 变量 ---
if isempty(history_buffer)
    history_buffer = struct();
    history_buffer.frames    = cell(1, HISTORY_BUFFER_SIZE);
    history_buffer.write_ptr = 1;
    history_buffer.count     = 0;
    history_buffer.capacity  = HISTORY_BUFFER_SIZE;
end
if isempty(t2tf_frame_metrics)
    t2tf_frame_metrics = repmat(frame_timing_template(), 1, 0);
end
if isempty(t2tf_micro_logs)
    t2tf_micro_logs = empty_t2tf_micro_events();
end
if isempty(t2tf_state_diagnostic_logs)
    t2tf_state_diagnostic_logs = empty_system_fusion_diagnostic_logs();
end
if isempty(t2tf_blind_algorithm_logs)
    t2tf_blind_algorithm_logs = empty_blind_algorithm_diagnostic_logs();
end
if isempty(system_fusion_v3_state)
    system_fusion_v3_state = init_system_fusion_state(sim_config);
end

% 阶段D起平台关联的M/N窗口和生命周期由正式配置统一管理。
% 变量名仍保留T2TF前缀，是为了减少本次结构重构中与算法无关的改名
% 噪声；其数值已不再是主函数硬编码常量。
platform_assoc_options = system_fusion_v3_state.options.platform_assoc;
T2TF_WINDOW_M = platform_assoc_options.window_m;
T2TF_WINDOW_N = platform_assoc_options.window_n;
T2TF_TIMEOUT = platform_assoc_options.timeout_s;
GATE_THRESHOLD_T2TF = platform_assoc_options.gate_threshold_6d;
blind_assoc_options = system_fusion_v3_state.options.blind_assoc;
ground_reporting_options = ...
    system_fusion_v3_state.options.ground_track_reporting;
RX_TRACK_TIMEOUT = max(T2TF_TIMEOUT, ...
    blind_assoc_options.member_timeout_s);

% 阶段B开始由正式状态统一持有平台关联账本和数据链接收缓存。这里建立局部
% 工作副本，沿用现有函数式调用链；本步末尾再写回persistent正式状态。
t2tf_db = system_fusion_v3_state.platform_link_assoc_db;
rx_gr_tracks = system_fusion_v3_state.rx_link_tracks;

% =========================================================================
% 1. [Phase A] 全局 ECEF 转换
% =========================================================================
all_ecef_tracks = ground_radar_to_ecef(ground_radar_meas, sim_config);

% =========================================================================
% 2. [多链路阶段B] 站级循环: 正式独立航迹库与独立批号池
% =========================================================================
if ~isempty(ground_radar_meas)
    for g = 1:length(ground_radar_meas)
        meas = ground_radar_meas(g);

        % ---- 情况 A: 该站本步未采样 ----
        if ~meas.updated
            continue;
        end

        % ---- 获取该站信息 ----
        meas_time      = meas.time;
        station_id     = meas.sensor_id;
        station_source = sprintf('GR%d', station_id);

        % ---- 定位本站正式状态 ----
        % station_id是真实身份，不能把g或其他数组下标当作雷达站编号。
        station_state_index = find_station_state_index( ...
            system_fusion_v3_state.station_states, station_id);
        station_state = ...
            system_fusion_v3_state.station_states(station_state_index);

        % ---- 筛选本站当前帧量测 ----
        if isempty(all_ecef_tracks)
            current_ecef_meas = [];
        else
            meas_mask = [all_ecef_tracks.station_id] == station_id;
            current_ecef_meas = all_ecef_tracks(meas_mask);
        end

        % ---- 情况 B: 空扫描 (采样但无检测) ----
        if isempty(current_ecef_meas)
            station_state.tracks_db = predict_and_age_station( ...
                station_state.tracks_db, ...
                meas_time, MISS_DELETE, PROCESS_NOISE_Q, DT_EPS, ...
                ground_reporting_options);
            station_state.last_measurement_time = meas_time;
            system_fusion_v3_state.station_states(station_state_index) = ...
                station_state;
            continue;
        end

        % ---- 情况 C: 正常量测 ----
        [station_state.tracks_db, station_state.next_track_id] = ...
            process_truth_grouped_station_meas( ...
            station_state.tracks_db, ...
            current_ecef_meas, meas_time, station_id, station_source, ...
            station_state.next_track_id, PROCESS_NOISE_Q, MISS_DELETE, ...
            DT_EPS, ground_reporting_options);
        station_state.last_measurement_time = meas_time;
        system_fusion_v3_state.station_states(station_state_index) = ...
            station_state;
    end
end

% 运行状态始终保存在各站独立tracks_db中。阶段C的逐站打包直接读取对应
% station_state；这里只为raw_gr_tracks和既有离线空间日志建立只读展平视图，
% 严禁把该视图写回成共享航迹数据库。
all_station_tracks = flatten_station_tracks( ...
    system_fusion_v3_state.station_states);

% =========================================================================
% 3. [模块四] 存储当前平台航迹到历史缓冲区 (每步执行)
% =========================================================================
% 历史缓存属于接收端；中间的地面站打包发送仿真不进入计时。
frame_timing = frame_timing_template();
frame_timing.time = current_time;
frame_timing.frame_index = numel(t2tf_frame_metrics) + 1;
history_timer = tic;
history_buffer = store_history_frame(history_buffer, platform_tracks, current_time);
history_time_ms = toc(history_timer) * 1000;

% =========================================================================
% 4. [多链路阶段C] 每站独立1 Hz打包、发送与入队
% =========================================================================
% 每个link_channel拥有独立next_tx_time/tx_sequence/latency/queue。即使本站
% 没有完成预热的站级航迹也发送空心跳，使“本站暂无可上报目标”与
% “链路没有报文”可区分。
[system_fusion_v3_state.link_channels, ...
    system_fusion_v3_state.station_states] = schedule_station_link_packets( ...
    system_fusion_v3_state.link_channels, ...
    system_fusion_v3_state.station_states, current_time, sim_config.dt, ...
    ground_reporting_options, sim_config, ...
    system_fusion_v3_state.templates);

% =========================================================================
% 5. [多链路阶段C] 批量收集、稳定排序并逐包消费全部到期报文
% =========================================================================
receiver_timer = tic;
[system_fusion_v3_state.link_channels, arrived_packets] = ...
    collect_arrived_link_packets( ...
    system_fusion_v3_state.link_channels, current_time);

frame_timing.packet_count = numel(arrived_packets);
if ~isempty(arrived_packets)
    frame_timing.station_ids = unique([arrived_packets.station_id], 'sorted');
    frame_timing.target_count = sum(arrayfun(@(p) numel(p.tracks), arrived_packets));
end
checkpoint_ms = toc(receiver_timer) * 1000;
frame_timing.input_ms = history_time_ms + checkpoint_ms;

for packet_index = 1:numel(arrived_packets)
    pkt = arrived_packets(packet_index);

    % 消费: 解包 + 协方差重构 + 历史对齐 + 本站M/N关联结算。
    % 阶段D不再在单包内直接改写平台输出属性；待本步全部站级报文都
    % 结算完成后，再从确认账本与接收缓存统一重建多站贡献视图。
    % [Phase D] 第5返回值 unpacked_array: 解包后的报文数据, 接收端唯一合法情报源
    channel_index = find([system_fusion_v3_state.link_channels.station_id] == pkt.station_id, 1);
    packet_interval = system_fusion_v3_state.link_channels(channel_index).interval;
    [platform_tracks, t2tf_db, eval_stat, micro_events, unpacked_array, ...
        system_fusion_v3_state.platform_competition_state] = consume_datalink_packet(pkt, ...
        platform_tracks, history_buffer, t2tf_db, current_time, sim_config, ...
        SIGMA_POS_RECONSTRUCTED, SIGMA_VEL_RECONSTRUCTED, ...
        GATE_THRESHOLD_T2TF, T2TF_WINDOW_M, T2TF_WINDOW_N, ...
        platform_assoc_options, system_fusion_v3_state.platform_competition_state, packet_interval);

    % ---- [阶段B] 按复合身份刷新正式接收端缓存 ----
    % 双重时间语义:
    %   .time         — 物理采样时间 (来自报文, 用于盲推外推 dt 计算)
    %   .last_rx_time — 网络接收时间 (= current_time, 用于 15s 超时清理)
    % 注意: 此处无条件缓存全部解包目标 (缓存保留与输出抑制解耦,
    %       防重影抑制在模块六组装时按 t2tf_db 成员资格执行)
    for upi = 1:length(unpacked_array)
        rx_gr_tracks = upsert_rx_link_track( ...
            rx_gr_tracks, unpacked_array(upi), current_time);
    end

    % [阶段D] 累积逐站报文评估统计；旧的time/expected/correct/
    % rejected/false_alarm/algo_time_ms字段继续保留，同时增加站号、
    % 包序号、采样时间和分配方式计数，供阶段G多站分析使用。
    if ~isempty(eval_stat) % 每个接受的报文均留诊断，不依赖离线真值是否可评价
        if isempty(t2tf_eval_metrics)
            t2tf_eval_metrics = eval_stat;
        else
            t2tf_eval_metrics(end+1) = eval_stat;
        end

    end

    % [阶段G] 这里只累积微观事件，不在逐包分支内执行磁盘I/O。当前仿真步
    % 所有站级报文全部结算后，主流程末尾按1 Hz统一保存一致性快照。
    if ~isempty(micro_events)
        if isempty(t2tf_micro_logs)
            t2tf_micro_logs = micro_events;
        else
            t2tf_micro_logs(end+1:end+length(micro_events)) = micro_events;
        end
    end
end

% 本区间包含全部到期包（含空包/无历史快照包）的消费、缓存与内存记录。
elapsed_ms = toc(receiver_timer) * 1000;
frame_timing.packet_ms = elapsed_ms - checkpoint_ms;
checkpoint_ms = elapsed_ms;

% =========================================================================
% 6. 输出组装: 平台航迹(属性已富化) + 接收端盲区航迹盲推拼接 [Phase D]
% =========================================================================

% --- Step 6.1: 真值抓取 raw_gr_tracks (仅供离线 3D 诊断使用) ---
% [Phase D] 物理隔离铁律: 各station_states(i).tracks_db是地面站实时库，
% 载机无权访问。本区块仅从all_station_tracks只读展平视图中截取确认航迹，
% 供run_fusion.m离线3D快照与Phase C.3落盘使用；严禁raw_gr_tracks参与
% 下方任何system_tracks实时态势拼接。
raw_gr_tracks = [];

if ~isempty(all_station_tracks)
    % 基础门限: 提取所有 hit_count >= 3 的确认航迹 (诊断口径, 与历史日志一致)
    confirmed_mask = [all_station_tracks.hit_count] >= HIT_CONFIRM;
    raw_gr_tracks = all_station_tracks(confirmed_mask);

end

% --- Step 6.2: 接收缓存与平台账本清理 ---
% 接收缓存同时服务平台贡献和阶段E盲区成员，因此按两类关联超时的较大值
% 保留；具体盲区成员资格仍由blind_assoc.member_timeout_s独立判断。这里不
% 读取任何无延迟站级航迹库，也不因平台关联发生移交删除。
if ~isempty(rx_gr_tracks)
    stale_mask = (current_time - [rx_gr_tracks.last_rx_time]) > ...
        RX_TRACK_TIMEOUT;
    rx_gr_tracks(stale_mask) = [];
end

% 平台即时消失或地面成员长时间未被报文触碰时，必须先清理账本，
% 再组装当前system_tracks。这一顺序保证已超时的来源不会在输出中额外
% 多保留一帧，同时使盲区抑制与平台贡献重建读取同一份有效账本。
t2tf_db = cleanup_t2tf_db( ...
    t2tf_db, platform_tracks, current_time, T2TF_TIMEOUT);

% --- 定义唯一的 12 字段白名单空结构体模板 (单一真相来源, 上下游共享) ---
empty_sys_track = struct(...
    'id', [], 'time', [], 'pos_ecef', [], 'vel_ecef', [], 'cov', [], ...
    'status', [], 'source', [], 'contributing_sources', [], ...
    'sensor_attrs', [], 'sensor_batch_bindings', empty_sensor_batch_bindings(), ...
    'datalink_attribute_reports', empty_datalink_attribute_reports(), ...
    'target_id_true', []);

% --- Step 6.3: [阶段E/F] 盲区冻结关联、跨站聚类与影子维护 ---
% 核心更新器只把last_rx_time等于本步current_time的成员作为新证据推进M/N；
% 缓存中的旧成员仍可维持最佳来源和生命周期，但不会在50Hz循环中重复命中。
[system_fusion_v3_state.blind_tracks_db, ...
    system_fusion_v3_state.blind_link_assoc_db, ...
    rx_gr_tracks, system_fusion_v3_state.blind_next_id, ...
    blind_step_diagnostics, system_fusion_v3_state.blind_competition_state] = update_blind_track_bank( ...
    system_fusion_v3_state.blind_tracks_db, ...
    system_fusion_v3_state.blind_link_assoc_db, rx_gr_tracks, t2tf_db, ...
    system_fusion_v3_state.blind_next_id, current_time, ...
    system_fusion_v3_state.options, system_fusion_v3_state.blind_competition_state, ...
    blind_station_report_headers(arrived_packets, system_fusion_v3_state.link_channels));

elapsed_ms = toc(receiver_timer) * 1000;
frame_timing.blind_ms = elapsed_ms - checkpoint_ms;
checkpoint_ms = elapsed_ms;

% --- Step 6.4: [阶段F] 平台—盲区正式所有权结算 ---
% 所有权证据必须是同一复合成员(station_id, station_track_id)同时出现在
% 已确认盲区账本和已确认平台账本中。单帧/未确认平台候选不会触发接管。
% 接管仅设置platform_owned并隐藏盲区对外输出，blind_track_id及其成员、状态、
% 属性仍在内部影子维护；平台确认支持消失时，原盲区ID可在同一步直接恢复。
[system_fusion_v3_state.blind_tracks_db, ...
    handover_ownership_diagnostics] = update_platform_blind_handover( ...
    system_fusion_v3_state.blind_tracks_db, ...
    system_fusion_v3_state.blind_link_assoc_db, t2tf_db, current_time);

% --- Step 6.5: [阶段D/F] 重建平台直接贡献并补充接管盲区的间接贡献 ---
% 阶段D在每个仿真步根据“有效确认账本 + 正式接收缓存”统一重建多站
% 平台贡献。这里只增补来源、站级批号绑定和逐站原始属性报告，绝不
% 改写平台pos_ecef、vel_ecef、cov或sensor_attrs。
platform_tracks = apply_confirmed_datalink_contributions( ...
    platform_tracks, t2tf_db, rx_gr_tracks, current_time, T2TF_TIMEOUT);

% 阶段F随后把被平台接管盲区航迹中的其余活动确认成员投影到所有者平台。
% 同一复合成员去重；若平台已有同站直接确认的另一批号，直接平台关系优先，
% 间接盲区贡献只记录冲突而不覆盖。该步骤仍不执行运动状态融合或属性投票。
[platform_tracks, handover_projection_diagnostics] = ...
    apply_platform_owned_blind_contributions( ...
    platform_tracks, system_fusion_v3_state.blind_tracks_db);

% --- Step 6.6: [阶段E/F] 从权威盲区库构造唯一对外盲区输出 ---
% tentative候选不发布；confirmed和短时coasting航迹保持稳定20000+体系ID。
% 正式接管及ownership_status=conflict（按配置）的航迹隐藏输出，内部仍维护。
gr_system_tracks = assemble_blind_system_tracks( ...
    system_fusion_v3_state.blind_tracks_db, ...
    system_fusion_v3_state.blind_link_assoc_db, t2tf_db, current_time, ...
    blind_assoc_options.suppress_conflict_output);
[system_fusion_v3_state.blind_output_state, blind_step_diagnostics.output_suppression] = ...
    observe_blind_output_suppression(system_fusion_v3_state.blind_output_state, ...
    system_fusion_v3_state.blind_tracks_db, system_fusion_v3_state.blind_link_assoc_db, ...
    t2tf_db, gr_system_tracks, current_time, blind_assoc_options.suppress_conflict_output);

% 构造与在线状态完全解耦的盲区算法逐事件诊断。该帧只复制阶段E/F已经产生的
% 结果，不向blind_step_diagnostics、盲区库、两类账本或对外航迹回写任何值。
blind_algorithm_frame = build_blind_algorithm_diagnostic_frame( ...
    current_time, blind_step_diagnostics, handover_ownership_diagnostics, ...
    system_fusion_v3_state.blind_tracks_db, gr_system_tracks);
if blind_algorithm_diagnostic_frame_has_event(blind_algorithm_frame)
    if isempty(t2tf_blind_algorithm_logs)
        t2tf_blind_algorithm_logs = blind_algorithm_frame;
    else
        t2tf_blind_algorithm_logs(end + 1) = blind_algorithm_frame;
    end
end

% --- 清洗输入的 platform_tracks ---
n_plat = length(platform_tracks);
clean_platform_tracks = repmat(empty_sys_track, n_plat, 1); % N×1 列向量

for i = 1:n_plat
    clean_platform_tracks(i).id       = platform_tracks(i).id;
    clean_platform_tracks(i).time     = platform_tracks(i).time;
    clean_platform_tracks(i).pos_ecef = platform_tracks(i).pos_ecef;
    clean_platform_tracks(i).vel_ecef = platform_tracks(i).vel_ecef;
    clean_platform_tracks(i).cov      = platform_tracks(i).cov;
    clean_platform_tracks(i).status   = platform_tracks(i).status;
    clean_platform_tracks(i).source   = platform_tracks(i).source;
    clean_platform_tracks(i).sensor_attrs = platform_tracks(i).sensor_attrs;
    if isfield(platform_tracks(i), 'sensor_batch_bindings')
        clean_platform_tracks(i).sensor_batch_bindings = ...
            platform_tracks(i).sensor_batch_bindings;
    end
    if isfield(platform_tracks(i), 'datalink_attribute_reports')
        clean_platform_tracks(i).datalink_attribute_reports = ...
            platform_tracks(i).datalink_attribute_reports;
    end
    % target_id_true 为仿真专用探针, 非仿真环境下可能缺失
    if isfield(platform_tracks(i), 'target_id_true')
        clean_platform_tracks(i).target_id_true = platform_tracks(i).target_id_true;
    else
        clean_platform_tracks(i).target_id_true = -1;
    end

    % 规范化 contributing_sources
    if ~isfield(platform_tracks(i), 'contributing_sources') || ...
       isempty(platform_tracks(i).contributing_sources)
        clean_platform_tracks(i).contributing_sources = {platform_tracks(i).source};
    else
        clean_platform_tracks(i).contributing_sources = ...
            platform_tracks(i).contributing_sources;
    end
    % 有意忽略: identifier, affiliation, quality 等违规占位字段
end

% --- 最终拼接 (列向量展平, 杜绝 vertcat 维度报错) ---
if isempty(clean_platform_tracks) && isempty(gr_system_tracks)
    system_tracks = repmat(empty_sys_track, 0, 1);
else
    % 使用 (:) 操作符确保双方都是列向量, 绝对杜绝维度崩溃
    system_tracks = [clean_platform_tracks(:); gr_system_tracks(:)];
end

% 将本步局部工作副本写回正式persistent状态。阶段B之后，关联账本和接收
% 缓存不再由独立persistent变量维护，避免reset或后续多链迁移时出现双源。
system_fusion_v3_state.platform_link_assoc_db = t2tf_db;
system_fusion_v3_state.rx_link_tracks = rx_gr_tracks;

frame_timing.platform_count = numel(platform_tracks);
frame_timing.blind_count = numel(system_fusion_v3_state.blind_tracks_db);
frame_timing.published_blind_count = numel(gr_system_tracks);
elapsed_ms = toc(receiver_timer) * 1000;
frame_timing.output_ms = elapsed_ms - checkpoint_ms;
checkpoint_ms = elapsed_ms;

% =========================================================================
% 7. [阶段G] 1 Hz一致性集中保存
% =========================================================================
% 保存触发放在所有站报文消费、盲区更新、平台接管和最终输出组装之后，确保
% 同一保存时刻的微观事件、耗时统计与原始站级快照属于同一个完整仿真步。
% 即使本秒没有确认站级航迹，也追加tracks为空的快照，从而让离线程序能够
% 区分“本秒确实保存但没有航迹”和“文件缺帧/尚未写盘”。
save_due = system_fusion_results_save_due( ...
    system_fusion_v3_state, current_time, sim_config);
% 零时长仿真也需保存唯一完整帧，不能只留下reset阶段的空计时日志。
if frame_timing.frame_index == 1 && isfield(sim_config,'t_total') && ...
        isequal(sim_config.t_total,0) && current_time == 0
    save_due = true;
end
if save_due
    frame_log = build_raw_ground_log_frame(current_time, raw_gr_tracks);
    if isempty(t2tf_raw_gr_logs)
        t2tf_raw_gr_logs = frame_log;
    else
        t2tf_raw_gr_logs(end + 1) = frame_log;
    end

    % 与原始站级快照取自同一个完整仿真步，固化链路、平台/盲区账本、
    % 盲区航迹和平台—盲区接管摘要，供后续离线分析而无需依赖GUI历史缓存。
    diagnostic_frame = build_system_fusion_diagnostics( ...
        system_fusion_v3_state, arrived_packets, current_time, ...
        blind_step_diagnostics, handover_ownership_diagnostics, ...
        handover_projection_diagnostics, HIT_CONFIRM);
    if isempty(t2tf_state_diagnostic_logs)
        t2tf_state_diagnostic_logs = diagnostic_frame;
    else
        t2tf_state_diagnostic_logs(end + 1) = diagnostic_frame;
    end

    log_payload = prepare_system_fusion_analysis_logs(t2tf_micro_logs, ...
        t2tf_eval_metrics, t2tf_raw_gr_logs, t2tf_state_diagnostic_logs, ...
        t2tf_blind_algorithm_logs, ...
        system_fusion_v3_state.link_channels, ...
        T2TF_WINDOW_M, T2TF_WINDOW_N, ...
        system_fusion_v3_state.options.result_save_interval_s, ...
        ground_reporting_options, blind_assoc_options, ...
        system_fusion_v3_state.options.blind_state, ...
        system_fusion_v3_state.options.platform_assoc);
    log_payload.t2tf_frame_timing_meta.simulation_step_s = sim_config.dt;
    system_fusion_v3_state = advance_results_save_clock( ...
        system_fusion_v3_state, current_time, sim_config.dt);
end

% 可选第三输出只发布链路统计和本步报文元数据，不暴露队列中的完整目标内容，
% 也不允许调用方通过返回值反向修改persistent正式状态。
if nargout >= 3
    fusion_diagnostics = build_system_fusion_diagnostics( ...
        system_fusion_v3_state, arrived_packets, current_time, ...
        blind_step_diagnostics, handover_ownership_diagnostics, ...
        handover_projection_diagnostics, HIT_CONFIRM);
end

% 同一连续秒表的相邻检查点构成互斥阶段，总量不重复叠加逐包algo_time_ms。
elapsed_ms = toc(receiver_timer) * 1000;
frame_timing.diagnostic_ms = elapsed_ms - checkpoint_ms;
frame_timing.total_ms = history_time_ms + elapsed_ms;
t2tf_frame_metrics(end + 1) = frame_timing;
if nargout >= 3
    fusion_diagnostics.frame_timing = frame_timing;
end
if save_due
    log_payload.t2tf_frame_metrics = t2tf_frame_metrics;
    save_system_fusion_analysis_logs(results_dir, log_payload);
end
end

function bindings = empty_sensor_batch_bindings()
% EMPTY_SENSOR_BATCH_BINDINGS 创建类型稳定的空传感器批号绑定数组。
%
% 输出：
%   bindings - 0×1 struct数组，字段为sensor_id、sensor_name、
%              sensor_batch_id、platform_fusion_batch_id、
%              last_association_time和association_count。
%
% 用途与约束：
%   体系输出、平台透传和地面来源追加必须共享完全相同的字段顺序。返回带字段
%   空struct而不是普通[]，可以避免平台/盲区航迹拼接和后续纵向追加时出现
%   dissimilar structures错误。本函数不分配任何真实传感器编号。
bindings = repmat(struct('sensor_id', 0, 'sensor_name', '', ...
    'sensor_batch_id', 0, 'platform_fusion_batch_id', 0, ...
    'last_association_time', NaN, ...
    'association_count', 0), 0, 1);
end

function reports = empty_datalink_attribute_reports()
% EMPTY_DATALINK_ATTRIBUTE_REPORTS 创建类型稳定的空逐站数据链属性列表。
%
% 输出：
%   reports - 0×1 struct数组，预声明数据链复合身份、来源、双时间戳、累计
%             次数及rcs/type_code/friendfoe/military原始属性字段。
%
% 阶段边界：
%   阶段A～C只发布该空接口；阶段D/E按站填充时必须原样列举各来源属性，
%   不得在本结构中投票、平均、中位数处理或跨站覆盖。
reports = repmat(struct( ...
    'station_id', 0, 'station_name', '', 'station_track_id', 0, ...
    'source', '', 'sample_time', NaN, 'last_rx_time', NaN, ...
    'association_count', 0, 'rcs', -1, 'type_code', -1, ...
    'friendfoe', -1, 'military', -1), 0, 1);
end

function rx_tracks = upsert_rx_link_track(rx_tracks, incoming, current_time)
% UPSERT_RX_LINK_TRACK 按(站号,站级批号)更新正式数据链接收缓存。
%
% 输入：
%   rx_tracks    - 当前接收端缓存，每项代表一个唯一数据链成员；
%   incoming     - 本次刚解包的一条数据链航迹；
%   current_time - 报文实际到达/消费时刻(s)。
%
% 输出：
%   rx_tracks    - 更新后的缓存。阶段E只在本字段中保留blind_track_id只读
%                  镜像，权威归属由blind_link_assoc_db统一重建。
%
% 核心规则：
%   1. 查找键必须同时比较station_id和station_track_id；不同站的航迹1不能
%      互相覆盖；
%   2. 已存在成员保留上一步由阶段E账本投影的blind_track_id镜像并累计
%      datalink_rx_count；
%   3. 新成员的blind_track_id保持NaN，不在接收缓存层消耗20000号段；
%   4. sample_time保留发送端物理时刻，last_rx_time写当前接收时刻；
%   5. 只有跨站新生聚类真正创建blind_tracks_db条目时才分配体系ID。
%
% 异常处理：
%   站号或站级批号非法说明内部报文身份已经损坏，继续缓存会产生无法清理的
%   匿名成员，因此直接抛错，不使用source字符串或target_id_true猜测身份。
if ~isfield(incoming, 'station_id') || ...
        ~is_valid_ground_station_id(incoming.station_id) || ...
        ~isfield(incoming, 'station_track_id') || ...
        ~is_valid_station_track_id(incoming.station_track_id)
    error('run_system_fusion:InvalidReceivedTrackIdentity', ...
        '数据链接收航迹缺少合法的(station_id, station_track_id)身份。');
end

incoming.last_rx_time = current_time;
incoming.datalink_rx_count = 1;
matching_index = [];
if ~isempty(rx_tracks)
    same_station = [rx_tracks.station_id] == incoming.station_id;
    same_track = [rx_tracks.station_track_id] == ...
        incoming.station_track_id;
    matching_index = find(same_station & same_track, 1, 'first');
end

if ~isempty(matching_index)
    previous = rx_tracks(matching_index);
    % 阶段C每站序列号独立递增。重复包或旧序包可能来自上层重复投递、未来
    % 网络乱序模型或日志回放；它们不得用更旧状态覆盖当前缓存，也不得虚增
    % datalink_rx_count。序号0仅表示旧兼容报文未知序号，此时继续按到达顺序
    % 接受，以免阶段C升级前的历史测试报文被永久拒绝。
    if isfinite(previous.last_sequence_number) && ...
            previous.last_sequence_number > 0 && ...
            isfinite(incoming.last_sequence_number) && ...
            incoming.last_sequence_number > 0 && ...
            incoming.last_sequence_number <= previous.last_sequence_number
        return;
    end
    incoming.blind_track_id = previous.blind_track_id;
    if isfinite(previous.datalink_rx_count) && ...
            previous.datalink_rx_count >= 0
        incoming.datalink_rx_count = previous.datalink_rx_count + 1;
    end
    rx_tracks(matching_index) = incoming;
    return;
end

incoming.blind_track_id = NaN;
if isempty(rx_tracks)
    rx_tracks = incoming;
else
    rx_tracks(end + 1, 1) = incoming;
end
end

function station_id = ground_station_id_from_track(track)
% GROUND_STATION_ID_FROM_TRACK 从站级航迹中取得合法的雷达站真实编号。
%
% 输入：
%   track      - 一条站级航迹struct。正式阶段B/C结构应直接含station_id；
%                旧结构可能只含形如'GR2'的source字符串。
%
% 输出：
%   station_id - 合法时返回正整数double；无法确定时返回NaN。
%
% 兼容边界：
%   正式运行优先使用数值station_id。source解析只为旧诊断/热更新结构兼容，
%   不得用于数据链接收身份、关联账本或传感器绑定的反向猜测。函数不读取
%   target_id_true，也不把数组下标当作站号。
station_id = NaN;
if isstruct(track) && isfield(track, 'station_id') && ...
        is_valid_ground_station_id(track.station_id)
    station_id = double(track.station_id);
    return;
end
if ~isstruct(track) || ~isfield(track, 'source') || isempty(track.source)
    return;
end
token = regexp(char(string(track.source)), '^GR(\d+)$', 'tokens', 'once');
if isempty(token)
    return;
end
candidate = str2double(token{1});
if is_valid_ground_station_id(candidate)
    station_id = candidate;
end
end

function tf = is_valid_ground_station_id(station_id)
% IS_VALID_GROUND_STATION_ID 判断数值是否可作为地面雷达站正式编号。
%
% 输入：
%   station_id - 任意MATLAB值。
%
% 输出：
%   tf         - 仅当输入是有限数值标量、>=1且在1e-9容差内为整数时为true。
%
% 说明：
%   1e-9只吸收浮点表示误差，不会把普通小数自动取整。函数不检查编号是否
%   已配置或是否重复；配置集合一致性由init_system_fusion_state负责。
tf = isnumeric(station_id) && isscalar(station_id) && ...
    isfinite(station_id) && station_id >= 1 && ...
    abs(station_id - round(station_id)) < 1e-9;
end

function binding = make_ground_sensor_binding(station_id, station_track_id, ...
    platform_fusion_batch_id, last_association_time, association_count)
% MAKE_GROUND_SENSOR_BINDING 构造一条正式地面数据链来源绑定。
%
% 输入：
%   station_id           - 地面雷达站真实编号；
%   station_track_id     - 目标在该站航迹库/数据链中的批号；
%   platform_fusion_batch_id - 当前确认接收该来源的平台融合航迹批号；
%   last_association_time- 最近成功关联报文的物理采样时刻(s)；
%   association_count    - 该复合成员累计成功关联或接收次数。
%
% 输出：
%   binding              - 0×1或1×1 sensor_batch_bindings结构数组。
%
% 对外兼容语义：
%   机载传感器继续占用sensor_id=1..6；地面站k映射为sensor_id=6+k、
%   sensor_name='groundk'。字段名sensor_batch_id为兼容综合识别接口而保留，
%   对地面来源的正式含义是station_track_id，不是传感器local_track_id，
%   也不是20000+盲区体系航迹ID。platform_fusion_batch_id沿用远程最新版
%   正式接口，直接写入当前所属平台航迹ID。
%
% 非法身份返回类型稳定空数组；无效时间和累计次数分别回退NaN和0。
binding = empty_sensor_batch_bindings();
if ~is_valid_ground_station_id(station_id) || ...
        ~is_valid_station_track_id(station_track_id) || ...
        ~is_valid_platform_track_id(platform_fusion_batch_id)
    return;
end
if ~isnumeric(last_association_time) || ...
        ~isscalar(last_association_time) || ~isfinite(last_association_time)
    last_association_time = NaN;
end
if ~isnumeric(association_count) || ~isscalar(association_count) || ...
        ~isfinite(association_count) || association_count < 0
    association_count = 0;
end
station_id = round(double(station_id));
item = struct( ...
    'sensor_id', 6 + station_id, ...
    'sensor_name', sprintf('ground%d', station_id), ...
    'sensor_batch_id', double(station_track_id), ...
    'platform_fusion_batch_id', double(platform_fusion_batch_id), ...
    'last_association_time', double(last_association_time), ...
    'association_count', double(association_count));
binding(end + 1, 1) = item;
end

function tf = is_valid_platform_track_id(platform_track_id)
% IS_VALID_PLATFORM_TRACK_ID 判断数值是否可作为平台融合航迹批号。
%
% 输入可以是任意MATLAB值；仅有限、数值、正整数标量返回true。该检查只
% 保护远程最新版platform_fusion_batch_id正式接口，不读取或推断真值。
tf = isnumeric(platform_track_id) && isscalar(platform_track_id) && ...
    isfinite(platform_track_id) && platform_track_id > 0 && ...
    abs(platform_track_id - round(platform_track_id)) < 1e-9;
end

function tf = is_valid_station_track_id(station_track_id)
% IS_VALID_STATION_TRACK_ID 判断数值是否可作为站级数据链航迹批号。
%
% 合法批号必须是有限、数值、标量、正整数；1e-9容差仅用于吸收浮点表示
% 误差。函数不检查跨站唯一性，因为station_track_id只在所属station_id内
% 唯一，跨模块使用时必须始终与station_id组成复合身份。
tf = isnumeric(station_track_id) && isscalar(station_track_id) && ...
    isfinite(station_track_id) && station_track_id > 0 && ...
    abs(station_track_id - round(station_track_id)) < 1e-9;
end

function bindings = merge_sensor_batch_binding(bindings, incoming)
% MERGE_SENSOR_BATCH_BINDING 按sensor_id合并一条最新传感器批号绑定。
%
% 输入：
%   bindings - 当前0×1或N×1绑定数组，可包含机载1..6号及地面7号以上来源；
%   incoming - 待合并的0×1或1×1绑定，本函数只使用第一项。
%
% 输出：
%   bindings - 合并后的列向量绑定数组。
%
% 合并规则：
%   - 新sensor_id直接追加；
%   - 同sensor_id且同批号时刷新较新关联时间，并保留较大累计次数；
%   - 同sensor_id但批号变化时，仅在incoming时间不早于现有绑定时切换；
%   - 不按sensor_batch_id跨传感器合并，因为不同站允许存在相同批号。
if isempty(incoming)
    return;
end
if isempty(bindings)
    bindings = incoming(:);
    return;
end
bindings = bindings(:);
incoming = incoming(1);
same_sensor = find([bindings.sensor_id] == incoming.sensor_id, 1);
if isempty(same_sensor)
    bindings(end + 1, 1) = incoming;
    return;
end

existing = bindings(same_sensor);
if existing.sensor_batch_id == incoming.sensor_batch_id
    if ~isfinite(existing.last_association_time) || ...
            (isfinite(incoming.last_association_time) && ...
            incoming.last_association_time >= existing.last_association_time)
        bindings(same_sensor).last_association_time = ...
            incoming.last_association_time;
    end
    bindings(same_sensor).association_count = max( ...
        existing.association_count, incoming.association_count);
    bindings(same_sensor).sensor_name = incoming.sensor_name;
    bindings(same_sensor).platform_fusion_batch_id = ...
        incoming.platform_fusion_batch_id;
    return;
end

% 同一地面站只发布一个当前批号；发生批号切换时采用时间更新者。
if ~isfinite(existing.last_association_time) || ...
        (isfinite(incoming.last_association_time) && ...
        incoming.last_association_time >= existing.last_association_time)
    bindings(same_sensor) = incoming;
end
end

function platform_tracks = apply_confirmed_datalink_contributions( ...
    platform_tracks, t2tf_db, rx_tracks, current_time, timeout_second)
% APPLY_CONFIRMED_DATALINK_CONTRIBUTIONS 统一重建平台航迹的多站数据链贡献。
%
% 职责：
%   阶段D将“在每份报文中就地修改平台输出”改为“全部到期报文结算后
%   统一投影”。本函数以platform_link_assoc_db为关联决策权威源，以
%   rx_link_tracks为最新原始属性权威源，为每条平台航迹重建：
%     1. 当前有效的地面sensor_batch_bindings；
%     2. 当前有效的数据链contributing_sources；
%     3. 按站原样列举的datalink_attribute_reports。
%
% 输入：
%   platform_tracks - 当前平台级航迹数组。其source、sensor_attrs和1..6号
%                     机载传感器绑定由平台级模块负责；
%   t2tf_db         - 平台—数据链关联账本。唯一假设键为
%                     (station_id, station_track_id, platform_id)；
%   rx_tracks       - 正式数据链接收缓存，每条记录保存一个站级成员
%                     最新原始属性和采样/接收双时间；
%   current_time    - 当前仿真处理时刻，单位s；
%   timeout_second  - 确认来源最大未更新保持时间，单位s。
%
% 输出：
%   platform_tracks - 与输入航迹一一对应的富化结果。pos_ecef、vel_ecef、
%                     cov、source和sensor_attrs完全保持平台级原值。
%
% 多站约束：
%   - 同一platform_id允许同时接收多个不同station_id的来源；
%   - 同一platform_id对同一station_id最多发布一条当前来源；
%   - 若账本中意外残留同站冲突确认条目，优先发布last_update_time最新者，
%     其余条目由关联结算中的冲突降级逻辑继续处理。
%
% 属性边界：
%   本函数不对rcs求平均，不对type_code/friendfoe/military投票，不在不同站间
%   填补缺失值，也不把地面属性写入平台sensor_attrs。
if isempty(platform_tracks)
    return;
end

% 每个仿真步都先撤销旧的地面投影，再从当前有效账本重建。这使来源
% 超时、换批或降级后不会在平台输出中残留。机载1..6号绑定始终保留。
for platform_index = 1:numel(platform_tracks)
    platform_tracks(platform_index).sensor_batch_bindings = ...
        onboard_sensor_batch_bindings(platform_tracks(platform_index));
    platform_tracks(platform_index).datalink_attribute_reports = ...
        empty_datalink_attribute_reports();
    platform_tracks(platform_index).contributing_sources = ...
        platform_base_contributing_sources(platform_tracks(platform_index));
end

if isempty(t2tf_db)
    return;
end
required_fields = {'station_id', 'station_track_id', 'platform_id', ...
    'confirmed', 'last_update_time', 'last_sample_time', ...
    'association_count'};
if ~all(isfield(t2tf_db, required_fields))
    error('run_system_fusion:InvalidPlatformAssociationLedger', ...
        '平台关联账本缺少阶段D必需字段。');
end

for platform_index = 1:numel(platform_tracks)
    platform_id = platform_tracks(platform_index).id;
    candidate_indices = find([t2tf_db.platform_id] == platform_id & ...
        [t2tf_db.confirmed] & ...
        (current_time - [t2tf_db.last_update_time]) <= timeout_second);
    if isempty(candidate_indices)
        continue;
    end

    % 首先按站号升序，同站冲突时再按最近接收更新和采样时刻降序。
    % 这一排序既使冲突回退确定，又使最终多站数组在不同运行中可复现。
    sort_values = [[t2tf_db(candidate_indices).station_id]', ...
        -[t2tf_db(candidate_indices).last_update_time]', ...
        -[t2tf_db(candidate_indices).last_sample_time]', ...
        [t2tf_db(candidate_indices).station_track_id]'];
    [~, candidate_order] = sortrows(sort_values, [1, 2, 3, 4]);
    candidate_indices = candidate_indices(candidate_order);

    published_station_ids = zeros(1, 0);
    for entry_index = candidate_indices
        entry = t2tf_db(entry_index);
        if any(published_station_ids == entry.station_id)
            continue;
        end
        published_station_ids(end + 1) = entry.station_id; %#ok<AGROW>

        binding = make_ground_sensor_binding( ...
            entry.station_id, entry.station_track_id, ...
            platform_id, ...
            entry.last_sample_time, entry.association_count);
        platform_tracks(platform_index).sensor_batch_bindings = ...
            merge_sensor_batch_binding( ...
            platform_tracks(platform_index).sensor_batch_bindings, binding);

        rx_index = find_rx_link_track_index( ...
            rx_tracks, entry.station_id, entry.station_track_id);
        report = make_datalink_attribute_report(entry, rx_tracks, rx_index);
        platform_tracks(platform_index).datalink_attribute_reports( ...
            end + 1, 1) = report;

        sources = platform_tracks(platform_index).contributing_sources;
        if ~any(strcmp(sources, report.source))
            sources{end + 1, 1} = report.source; %#ok<AGROW>
            platform_tracks(platform_index).contributing_sources = sources;
        end
    end

    bindings = platform_tracks(platform_index).sensor_batch_bindings;
    if ~isempty(bindings)
        [~, order] = sort([bindings.sensor_id]);
        platform_tracks(platform_index).sensor_batch_bindings = ...
            bindings(order(:));
    end
end
end

function bindings = onboard_sensor_batch_bindings(platform_track)
% ONBOARD_SENSOR_BATCH_BINDINGS 从平台航迹中保留机载1..6号传感器绑定。
%
% 输入：
%   platform_track - 单条平台航迹；可以不含sensor_batch_bindings。
%
% 输出：
%   bindings       - 字段稳定的列向量绑定数组，只保留sensor_id=1..6。
%
% 设计原因：
%   正式接口已约定1..6由机载传感器占用，7号起是体系模块生成的地面
%   数据链投影。每帧删除旧的7号以上条目并重建，可避免断链后遗留过期批号。
bindings = empty_sensor_batch_bindings();
if ~isfield(platform_track, 'sensor_batch_bindings') || ...
        isempty(platform_track.sensor_batch_bindings)
    return;
end
incoming = platform_track.sensor_batch_bindings(:);
if ~all(isfield(incoming, {'sensor_id', 'sensor_name', ...
        'sensor_batch_id', 'platform_fusion_batch_id', ...
        'last_association_time', 'association_count'}))
    error('run_system_fusion:InvalidSensorBatchBindings', ...
        '平台航迹sensor_batch_bindings字段与正式接口不一致。');
end
sensor_ids = [incoming.sensor_id];
keep = isfinite(sensor_ids) & sensor_ids >= 1 & sensor_ids <= 6;
bindings = incoming(keep);
bindings = bindings(:);
end

function sources = platform_base_contributing_sources(platform_track)
% PLATFORM_BASE_CONTRIBUTING_SOURCES 归一化平台自身来源并移除旧地面投影。
%
% 输入：
%   platform_track - 单条平台航迹，可含source和contributing_sources。
%
% 输出：
%   sources        - N×1 cellstr。保留平台级原有来源，删除形如
%                    GR2_datalink_17的旧地面条目，并去除重复值。
%
% 异常/缺省：
%   contributing_sources缺失或不能解释时，回退为平台source；source也
%   缺失时返回类型稳定空ccell数组。来源字符串只用于显示投影清理，不参与
%   数值身份或关联决策。
raw_sources = {};
if isfield(platform_track, 'contributing_sources') && ...
        ~isempty(platform_track.contributing_sources)
    value = platform_track.contributing_sources;
    if iscell(value)
        raw_sources = value(:);
    elseif ischar(value)
        raw_sources = cellstr(value);
    elseif isstring(value)
        raw_sources = cellstr(value(:));
    end
end
if isempty(raw_sources) && isfield(platform_track, 'source') && ...
        ~isempty(platform_track.source)
    raw_sources = {char(string(platform_track.source))};
end

sources = cell(0, 1);
for source_index = 1:numel(raw_sources)
    if isempty(raw_sources{source_index})
        continue;
    end
    source = char(string(raw_sources{source_index}));
    if ~isempty(regexp(source, '^GR\d+_datalink_\d+$', 'once'))
        continue;
    end
    if ~any(strcmp(sources, source))
        sources{end + 1, 1} = source; %#ok<AGROW>
    end
end
if isempty(sources) && isfield(platform_track, 'source') && ...
        ~isempty(platform_track.source)
    sources = {char(string(platform_track.source))};
end
end

function rx_index = find_rx_link_track_index( ...
    rx_tracks, station_id, station_track_id)
% FIND_RX_LINK_TRACK_INDEX 按复合身份查找正式数据链接收缓存。
%
% 输入：
%   rx_tracks        - rx_link_tracks结构体数组；
%   station_id      - 地面雷达站编号；
%   station_track_id- 目标在该站航迹库/数据链中的批号。
%
% 输出：
%   rx_index         - 首个精确匹配的数组下标；未找到时返回[]。
%
% 关键约束：
%   不同站允许同时存在station_track_id=1，因此禁止只按数值批号查找，
%   也禁止从source字符串或target_id_true反推在线身份。
rx_index = [];
if isempty(rx_tracks)
    return;
end
rx_index = find([rx_tracks.station_id] == station_id & ...
    [rx_tracks.station_track_id] == station_track_id, 1, 'first');
end

function report = make_datalink_attribute_report(entry, rx_tracks, rx_index)
% MAKE_DATALINK_ATTRIBUTE_REPORT 为一条确认平台成员构造逐站原始属性报告。
%
% 输入：
%   entry     - 平台关联账本条目，提供站号、站级批号、最近成功
%               采样时刻和累计关联次数；
%   rx_tracks - 数据链接收缓存，提供该来源最新的未经跨站处理属性；
%   rx_index  - 指向复合身份匹配缓存的索引；可为[]。
%
% 输出：
%   report    - 1×1正式datalink_attribute_report。属性数值缺失使用-1，
%               last_rx_time无缓存时为NaN。
%
% 属性原样性：
%   rcs、type_code、friendfoe和military只从本来源rx记录复制，不读取平台
%   sensor_attrs，不用其他站填补，不做投票、平均、中位数或覆盖。
report = struct( ...
    'station_id', entry.station_id, ...
    'station_name', sprintf('ground%d', round(entry.station_id)), ...
    'station_track_id', entry.station_track_id, ...
    'source', sprintf('GR%d_datalink_%d', ...
        round(entry.station_id), round(entry.station_track_id)), ...
    'sample_time', entry.last_sample_time, ...
    'last_rx_time', NaN, ...
    'association_count', entry.association_count, ...
    'rcs', -1, ...
    'type_code', -1, ...
    'friendfoe', -1, ...
    'military', -1);
if isempty(rx_index)
    return;
end
rx = rx_tracks(rx_index);
report.source = rx.source;
report.sample_time = rx.sample_time;
report.last_rx_time = rx.last_rx_time;
report.rcs = rx.rcs;
report.type_code = rx.type_code;
report.friendfoe = rx.friendfoe;
report.military = rx.military;
end

% =========================================================================
% 局部辅助函数 1: 站级正式状态查找 [多链路阶段B]
% =========================================================================
function state_index = find_station_state_index(station_states, station_id)
% FIND_STATION_STATE_INDEX 按真实站号查找唯一的站级正式状态。
%
% 输入：
%   station_states - N×1站级状态结构数组；
%   station_id     - 当前地面雷达量测携带的真实雷达站编号。
%
% 输出：
%   state_index    - station_states中的唯一数组下标。
%
% 设计原因：
%   雷达站编号可以是[1,2,5,9]等非连续值，因此不能用station_id直接作为
%   数组下标，也不能用当前量测循环变量代替站号。量测来自未配置站或正式
%   状态中意外出现重复站号时，继续运行会造成站间串库，故直接报错。
matches = find([station_states.station_id] == station_id);
if isempty(matches)
    error('run_system_fusion:UnknownGroundStation', ...
        '收到未在sim_config.ground_radars中配置的地面雷达站ID=%g。', ...
        double(station_id));
end
if numel(matches) ~= 1
    error('run_system_fusion:DuplicateStationState', ...
        '正式站级状态中雷达站ID=%g不是唯一项。', double(station_id));
end
state_index = matches(1);
end

% =========================================================================
% 局部辅助函数 2: 展平各站航迹只读视图 [多链路阶段B]
% =========================================================================
function tracks = flatten_station_tracks(station_states)
% FLATTEN_STATION_TRACKS 将各站独立航迹库拼成类型稳定的只读边界视图。
%
% 输入：
%   station_states - N×1正式站级状态数组，每个元素含独立tracks_db。
%
% 输出：
%   tracks         - 汇总后的地面航迹struct数组；若所有站均为空则返回
%                    struct([])。每条航迹仍保留station_id和本站id。
%
% 使用边界：
%   本函数只服务于阶段B仍保留的聚合数据链打包器和离线raw_gr_tracks诊断。
%   输出不是权威数据库，禁止修改后回写，也禁止仅按.id跨站查找。正式运行
%   状态始终保存在station_states(i).tracks_db中。
tracks = struct([]);
for station_index = 1:numel(station_states)
    station_tracks = station_states(station_index).tracks_db;
    if isempty(station_tracks)
        continue;
    end
    if isempty(tracks)
        tracks = station_tracks(:);
    else
        tracks = [tracks(:); station_tracks(:)]; %#ok<AGROW>
    end
end
end

% =========================================================================
% 局部辅助函数 3: 预测本站独立航迹库至量测时刻 [多链路阶段B]
% =========================================================================
function station_tracks = predict_station_tracks(station_tracks, ...
    meas_time, PROCESS_NOISE_Q, DT_EPS)
% PREDICT_STATION_TRACKS 使用CV模型预测同一雷达站的全部航迹。
%
% 输入：
%   station_tracks  - 单个雷达站的独立航迹库；
%   meas_time       - 本站当前量测物理时刻(s)；
%   PROCESS_NOISE_Q - 连续白噪声加速度强度；
%   DT_EPS          - 忽略极小时间差的容差(s)。
%
% 输出：
%   station_tracks  - 预测到meas_time后的同一站航迹库。
%
% 关键边界：
%   本函数不接收站级索引，因为输入已经物理隔离为一个站的数据库。旧量测
%   导致dt<0时不执行倒推；|dt|<DT_EPS时也不重复传播。函数只改变运动状态、
%   协方差和航迹时间，不改变批号、命中/失配计数或来源身份。
if isempty(station_tracks)
    return;
end

for track_index = 1:numel(station_tracks)
    dt = meas_time - station_tracks(track_index).time;

    % 时间几乎相同，无需预测
    if abs(dt) <= DT_EPS
        continue;
    end

    % 量测比航迹旧 (OOSM)，暂不做处理
    if dt < 0
        continue;
    end

    % 状态转移矩阵 F = [I3, dt*I3; 03, I3]
    F = [eye(3), dt * eye(3);
         zeros(3),   eye(3)];

    % 过程噪声 Qd = Gamma * Qc * Gamma'  (连续时间白噪声加速度模型)
    Qc    = PROCESS_NOISE_Q * eye(3);
    Gamma = [dt^2/2 * eye(3); dt * eye(3)];
    Qd    = Gamma * Qc * Gamma';

    % 预测
    station_tracks(track_index).state = ...
        F * station_tracks(track_index).state;
    station_tracks(track_index).cov = ...
        F * station_tracks(track_index).cov * F' + Qd;
    station_tracks(track_index).cov = ...
        (station_tracks(track_index).cov + ...
        station_tracks(track_index).cov') / 2;

    % 更新航迹时间戳至预测时刻
    station_tracks(track_index).time = meas_time;
end
end

% =========================================================================
% 局部辅助函数 2: 真值分组站级航迹生成与卡尔曼滤波
% =========================================================================
function [station_tracks, next_track_id] = ...
    process_truth_grouped_station_meas( ...
    station_tracks, current_ecef_meas, meas_time, station_id, ...
    station_source, next_track_id, PROCESS_NOISE_Q, MISS_DELETE, ...
    DT_EPS, reporting_options)
% PROCESS_TRUTH_GROUPED_STATION_MEAS 按仿真真值归属生成本站滤波航迹。
%
% 输入：
%   station_tracks    - 本站独立活动航迹库；每条航迹的target_id_true在其
%                       生命周期内必须是唯一且不可变的正整数；
%   current_ecef_meas - 本站当前真实扫描的ECEF量测数组，位置单位m、速度
%                       单位m/s，每条量测必须携带合法target_id_true；
%   meas_time         - 本次雷达扫描的物理采样时刻(s)；
%   station_id        - 当前雷达站真实正整数编号；
%   station_source    - 当前雷达站可读来源字符串，例如GR2；
%   next_track_id     - 本站下一可分配批号；
%   PROCESS_NOISE_Q   - CV预测连续白噪声加速度强度(m/s^2)^2；
%   MISS_DELETE       - 连续真实扫描漏检删除阈值；miss_count大于该值时删除；
%   DT_EPS            - 时间比较容差(s)；
%   reporting_options - 站级数据链一次性预热配置。
%
% 输出：
%   station_tracks    - 完成预测、真值确定归属、KF更新、新生、老化和删除后
%                       的本站航迹库；
%   next_track_id     - 按新生航迹数量推进后的本站下一批号。
%
% 算法边界：
%   本函数是仿真专用的高质量数据链输入生成器。它只在站级航迹生成阶段用
%   target_id_true替代原GNN/Hungarian空间关联，不把真值ID作为对外批号，
%   也不向平台关联、盲区聚类或体系融合提供任何真值判决。正式数据链身份仍
%   是(station_id, station_track_id)。真值缺失、同帧重复或活动库重复时直接
%   抛错，禁止静默退回已删除的站内GNN逻辑。

validate_truth_grouped_measurements( ...
    current_ecef_meas, station_id, meas_time);

% 先将全部活动航迹传播到当前真实扫描时刻，再按不可变真值键确定归属。
station_tracks = predict_station_tracks(station_tracks, ...
    meas_time, PROCESS_NOISE_Q, DT_EPS);
track_truth_ids = validate_active_truth_grouped_tracks( ...
    station_tracks, station_id, meas_time);
matched_track_mask = false(1, numel(station_tracks));
assignments = zeros(0, 2);
unassoc_meas_local = zeros(1, 0);

for meas_local_idx = 1:numel(current_ecef_meas)
    truth_id = double(current_ecef_meas(meas_local_idx).target_id_true);
    track_local_idx = find(track_truth_ids == truth_id, 1, 'first');
    if isempty(track_local_idx)
        unassoc_meas_local(end + 1) = meas_local_idx; %#ok<AGROW>
    else
        assignments(end + 1, :) = ...
            [track_local_idx, meas_local_idx]; %#ok<AGROW>
        matched_track_mask(track_local_idx) = true;
    end
end
unassoc_track_local = find(~matched_track_mask);

% 对同一真值序列沿用原六维线性卡尔曼更新，确保本版本只改变量测归属。
for a = 1:size(assignments, 1)
    track_local_idx = assignments(a, 1);
    meas_local_idx  = assignments(a, 2);

    z = [current_ecef_meas(meas_local_idx).pos_ecef';
         current_ecef_meas(meas_local_idx).vel_ecef'];
    R = current_ecef_meas(meas_local_idx).cov;

    x_pred = station_tracks(track_local_idx).state;
    P_pred = station_tracks(track_local_idx).cov;
    innovation = z - x_pred;

    K = P_pred / (P_pred + R);

    station_tracks(track_local_idx).state = x_pred + K * innovation;

    P_new = P_pred - K * P_pred;
    station_tracks(track_local_idx).cov = (P_new + P_new') / 2;

    station_tracks(track_local_idx).time       = meas_time;
    station_tracks(track_local_idx).miss_count = 0;
    station_tracks(track_local_idx).hit_count = ...
        station_tracks(track_local_idx).hit_count + 1;
    station_tracks(track_local_idx) = ...
        update_ground_track_reporting_after_hit( ...
        station_tracks(track_local_idx), innovation, P_pred, R, ...
        meas_time, reporting_options);

    % 真值键在航迹生命周期内不可改变；量测归属已由前面的严格校验保证。
    if station_tracks(track_local_idx).target_id_true ~= ...
            current_ecef_meas(meas_local_idx).target_id_true
        error('run_system_fusion:TruthGroupedIdentityChanged', ...
            ['雷达站%d在t=%.6fs试图把真值目标%d更新到真值目标%d的活动' ...
             '批号%d。'], station_id, meas_time, ...
            current_ecef_meas(meas_local_idx).target_id_true, ...
            station_tracks(track_local_idx).target_id_true, ...
            station_tracks(track_local_idx).id);
    end

    % [Phase B] 更新 sensor_attrs: 用最新量测刷新属性
    station_tracks(track_local_idx) = update_sensor_attrs_from_meas( ...
        station_tracks(track_local_idx), current_ecef_meas(meas_local_idx));
end

% ---- Step 5.1: 新生航迹 (未匹配的本站量测) ----
for j_local = unassoc_meas_local
    new_track = struct();
    new_track.id         = next_track_id;
    next_track_id        = next_track_id + 1;
    new_track.state      = [current_ecef_meas(j_local).pos_ecef';
                            current_ecef_meas(j_local).vel_ecef'];
    new_track.cov        = current_ecef_meas(j_local).cov;
    new_track.time       = meas_time;
    new_track.hit_count  = 1;
    new_track.miss_count = 0;
    new_track.source     = station_source;
    new_track.station_id = station_id;
    new_track = initialize_ground_track_reporting_fields( ...
        new_track, meas_time, reporting_options);

    % 真值仅作为本站原始量测序列的分组键及离线评估探针；对外批号仍为id。
    new_track.target_id_true = ...
        double(current_ecef_meas(j_local).target_id_true);

    % 地面站内部属性采用正式四字段数据链schema。-1表示当前量测没有提供
    % 对应字段；上游明确报告的0仍应原样保留，表示“已上报但识别未知”。
    new_track.sensor_attrs = struct('rcs', -1, 'type_code', -1, ...
        'friendfoe', -1, 'military', -1);
    new_track = update_sensor_attrs_from_meas(new_track, current_ecef_meas(j_local));

    if isempty(station_tracks)
        station_tracks = new_track;
    else
        station_tracks(end+1) = new_track;
    end
end

% ---- Step 5.2: 航迹老化 (未匹配的本站已有航迹) ----
for i_local = unassoc_track_local
    station_tracks(i_local).miss_count = ...
        station_tracks(i_local).miss_count + 1;
    station_tracks(i_local) = mark_ground_track_reporting_missed( ...
        station_tracks(i_local), meas_time, reporting_options);
end

% ---- Step 5.3: 本站航迹删除 ----
if ~isempty(station_tracks)
    delete_mask = [station_tracks.miss_count] > MISS_DELETE;
    station_tracks(delete_mask) = [];
end
end

% =========================================================================
% 局部辅助函数 2a: 校验一帧真值分组量测
% =========================================================================
function validate_truth_grouped_measurements( ...
    current_ecef_meas, station_id, meas_time)
% VALIDATE_TRUTH_GROUPED_MEASUREMENTS 校验本站当前帧真值分组输入契约。
%
% 输入：
%   current_ecef_meas - 本站当前扫描转换后的ECEF量测数组；
%   station_id        - 当前雷达站编号；
%   meas_time         - 当前扫描物理时刻(s)。
%
% 输出：
%   无。输入合法时静默返回；字段缺失、非正整数真值、量测站号不一致或同帧
%   同真值重复时抛出带站号、时刻和量测下标的明确异常。
%
% 关键约束：
%   当前仿真传感器对一个真实目标每次扫描至多产生一条检测。重复真值量测
%   表示上游数据契约已被破坏，不能任意挑选一条，否则会掩盖数据生成错误。
truth_ids = zeros(1, numel(current_ecef_meas));
for meas_index = 1:numel(current_ecef_meas)
    measurement = current_ecef_meas(meas_index);
    if ~isfield(measurement, 'station_id') || ...
            measurement.station_id ~= station_id
        error('run_system_fusion:TruthGroupedStationMismatch', ...
            '雷达站%d在t=%.6fs收到站号不一致的第%d条ECEF量测。', ...
            station_id, meas_time, meas_index);
    end
    if ~isfield(measurement, 'target_id_true') || ...
            ~is_valid_truth_group_id(measurement.target_id_true)
        error('run_system_fusion:InvalidGroundTruthId', ...
            ['雷达站%d在t=%.6fs的第%d条原始量测缺少合法target_id_true；' ...
             '真值分组版本不允许回退到空间关联。'], ...
            station_id, meas_time, meas_index);
    end
    truth_ids(meas_index) = double(measurement.target_id_true);
    duplicate_index = find( ...
        truth_ids(1:max(meas_index - 1, 0)) == truth_ids(meas_index), ...
        1, 'first');
    if ~isempty(duplicate_index)
        error('run_system_fusion:DuplicateGroundTruthMeasurement', ...
            ['雷达站%d在t=%.6fs的第%d和第%d条量测具有相同真值ID=%d；' ...
             '同站同帧不允许同一真实目标出现多条量测。'], ...
            station_id, meas_time, duplicate_index, meas_index, ...
            truth_ids(meas_index));
    end
end
end

% =========================================================================
% 局部辅助函数 2b: 校验活动真值分组航迹库
% =========================================================================
function truth_ids = validate_active_truth_grouped_tracks( ...
    station_tracks, station_id, meas_time)
% VALIDATE_ACTIVE_TRUTH_GROUPED_TRACKS 校验本站活动航迹真值键唯一性。
%
% 输入：
%   station_tracks - 预测到当前时刻的本站活动航迹数组；
%   station_id     - 当前雷达站编号；
%   meas_time      - 当前扫描物理时刻(s)。
%
% 输出：
%   truth_ids      - 1×N double行向量，与station_tracks逐项对应。
%
% 异常行为与边界：
%   任一活动批号缺失合法真值键，或同一真值同时对应多个活动批号时立即抛错。
%   该检查防止历史错误状态被继续传播，也保证find按真值最多返回一个批号。
truth_ids = zeros(1, numel(station_tracks));
for track_index = 1:numel(station_tracks)
    if ~isfield(station_tracks(track_index), 'target_id_true') || ...
            ~is_valid_truth_group_id( ...
            station_tracks(track_index).target_id_true)
        error('run_system_fusion:InvalidActiveGroundTruthId', ...
            ['雷达站%d在t=%.6fs的活动批号%d缺少合法target_id_true；' ...
             '请以reset重建真值分组航迹库。'], ...
            station_id, meas_time, station_tracks(track_index).id);
    end
    truth_ids(track_index) = ...
        double(station_tracks(track_index).target_id_true);
    duplicate_index = find( ...
        truth_ids(1:max(track_index - 1, 0)) == truth_ids(track_index), ...
        1, 'first');
    if ~isempty(duplicate_index)
        error('run_system_fusion:DuplicateActiveGroundTruthTrack', ...
            ['雷达站%d在t=%.6fs同时存在真值ID=%d的活动批号%d和%d；' ...
             '真值分组航迹库已违反唯一性约束。'], ...
            station_id, meas_time, truth_ids(track_index), ...
            station_tracks(duplicate_index).id, ...
            station_tracks(track_index).id);
    end
end
end

% =========================================================================
% 局部辅助函数 2c: 判断真值分组ID是否合法
% =========================================================================
function tf = is_valid_truth_group_id(value)
% IS_VALID_TRUTH_GROUP_ID 判断仿真量测真值分组键是否为有限正整数。
%
% 输入：
%   value - 待校验target_id_true候选值，无单位。
%
% 输出：
%   tf    - logical标量；仅有限、数值、标量、正整数返回true。
%
% 默认与异常行为：
%   函数不转换字符串、不四舍五入非整数，也不接受0、负数、NaN或Inf。1e-9
%   容差只用于吸收浮点正整数表示误差。
tf = isnumeric(value) && isscalar(value) && isreal(value) && ...
    isfinite(value) && value > 0 && ...
    abs(double(value) - round(double(value))) < 1e-9;
end

% =========================================================================
% 局部辅助函数 3a: 初始化站级航迹数据链可上报状态
% =========================================================================
function track = initialize_ground_track_reporting_fields( ...
    track, meas_time, reporting_options)
% INITIALIZE_GROUND_TRACK_REPORTING_FIELDS 初始化新生站级航迹的上报门控字段。
%
% 输入：
%   track             - 刚由当前真实量测建立的站级航迹；
%   meas_time         - 新生量测物理时刻(s)；
%   reporting_options - 可上报配置；当前仅使用min_warmup_s，单位s。
%
% 输出：
%   track             - 增加出生/最近命中时间、诊断残差、可上报标志、首次
%                       上报时刻和抑制原因后的航迹。
%
% 判定边界：
%   新生批号从birth_time重新累计一次10 s预热；预热完成后，后续漏检、连续
%   命中数和预测残差均不再撤销资格。残差与连续命中字段仅保留为离线诊断和
%   旧日志兼容信息，不参与上报判定。函数不改变滤波状态、站号或批号。
track.birth_time = meas_time;
track.last_hit_time = meas_time;
track.consecutive_hit_count = 1;
track.consecutive_stable_count = NaN;
track.last_prediction_d2 = NaN;
track.last_position_residual_m = NaN;
track.last_velocity_residual_mps = NaN;
track.reportable = false;
track.first_report_time = NaN;
track.report_suppression_reason = 'warmup_incomplete';
[track.reportable, track.report_suppression_reason] = ...
    evaluate_ground_track_reportability( ...
    track, meas_time, reporting_options);
end

% =========================================================================
% 局部辅助函数 3b: 记录命中诊断并刷新站级上报状态
% =========================================================================
function track = update_ground_track_reporting_after_hit( ...
    track, innovation, predicted_cov, measurement_cov, meas_time, ...
    reporting_options)
% UPDATE_GROUND_TRACK_REPORTING_AFTER_HIT 记录真实命中诊断并刷新上报状态。
%
% 输入：
%   track             - 已完成本帧KF状态更新且miss_count已清零的站级航迹；
%   innovation        - KF更新前量测减预测的6×1残差[m;m/s]；
%   predicted_cov     - 更新前6×6预测协方差；
%   measurement_cov   - 当前6×6量测协方差；
%   meas_time         - 当前真实雷达扫描时刻(s)；
%   reporting_options - 可上报配置；当前仅使用min_warmup_s，单位s。
%
% 输出：
%   track             - 连续命中、最近残差和可上报状态更新后的航迹。
%
% 关键约束：
%   六维归一化残差和位置/速度残差继续按滤波前预测值记录，以便离线诊断站级
%   跟踪质量；它们不再构成数据链门限。上报资格只由birth_time到当前时刻的
%   航迹年龄决定，因而一次异常残差不会重新触发预热。
innovation = innovation(:);
track.last_hit_time = meas_time;
if ~isfield(track, 'consecutive_hit_count') || ...
        ~isfinite(track.consecutive_hit_count)
    track.consecutive_hit_count = 0;
end
track.consecutive_hit_count = track.consecutive_hit_count + 1;
track.last_position_residual_m = norm(innovation(1:3));
track.last_velocity_residual_mps = norm(innovation(4:6));
track.last_prediction_d2 = safe_mahalanobis_squared( ...
    innovation, predicted_cov + measurement_cov);
track.consecutive_stable_count = NaN;
[track.reportable, track.report_suppression_reason] = ...
    evaluate_ground_track_reportability( ...
    track, meas_time, reporting_options);
end

% =========================================================================
% 局部辅助函数 3c: 在真实漏检时维持年龄型上报资格
% =========================================================================
function track = mark_ground_track_reporting_missed( ...
    track, meas_time, reporting_options)
% MARK_GROUND_TRACK_REPORTING_MISSED 处理真实漏检但不撤销成熟上报资格。
%
% 输入：
%   track             - miss_count已经递增的站级航迹；
%   meas_time         - 当前真实空扫描或未分配扫描时刻(s)；
%   reporting_options - 可上报配置；当前仅使用min_warmup_s，单位s。
%
% 输出：
%   track             - 连续命中诊断清零、上报资格按航迹年龄重算后的航迹。
%
% 阶段边界：
%   本函数只可由updated=true的真实雷达扫描调用。成熟航迹在MISS_DELETE删除
%   前继续用站级滤波器预测状态上报；漏检不会撤销资格，也不会重新累计10 s。
%   50 Hz主循环中的未采样帧不得调用，否则会错误增加站级miss_count。
track.consecutive_hit_count = 0;
track.consecutive_stable_count = NaN;
[track.reportable, track.report_suppression_reason] = ...
    evaluate_ground_track_reportability( ...
    track, meas_time, reporting_options);
end

% =========================================================================
% 局部辅助函数 3d: 计算站级航迹当前数据链可上报资格
% =========================================================================
function [reportable, reason] = evaluate_ground_track_reportability( ...
    track, sample_time, reporting_options)
% EVALUATE_GROUND_TRACK_REPORTABILITY 按一次性预热规则计算上报资格。
%
% 输入：
%   track             - 含birth_time的站级航迹；
%   sample_time       - 待评估的物理采样/发送时刻(s)；
%   reporting_options - 仅含最短预热时间min_warmup_s的配置。
%
% 输出：
%   reportable        - logical标量，true表示允许装入该采样时刻的数据链报文；
%   reason            - 可读状态码。成功为reportable，失败指出首个主要原因。
%
% 判定与异常行为：
%   唯一条件为sample_time-birth_time >= min_warmup_s。站级确认、连续命中、
%   当前漏检、残差稳定及状态新鲜度均不参与判定；只要该批号仍在tracks_db中，
%   预热完成后便持续上报其更新或预测状态。缺失/非法时间字段按预热未完成处理。
reportable = false;
reason = 'warmup_incomplete';
if ~isfield(track, 'birth_time') || ~isfinite(track.birth_time) || ...
        ~isfinite(sample_time) || ~isstruct(reporting_options) || ...
        ~isfield(reporting_options, 'min_warmup_s') || ...
        ~isfinite(reporting_options.min_warmup_s)
    return;
end
track_age = sample_time - track.birth_time;
if track_age < -1e-9 || ...
        track_age + 1e-9 < reporting_options.min_warmup_s
    return;
end
reportable = true;
reason = 'reportable';
end

% =========================================================================
% 局部辅助函数 3e: 稳健计算六维马氏距离平方
% =========================================================================
function d2 = safe_mahalanobis_squared(innovation, residual_cov)
% SAFE_MAHALANOBIS_SQUARED 计算预测残差的六维归一化距离平方。
%
% 输入：
%   innovation  - 6×1残差向量，前三维m、后三维m/s；
%   residual_cov- 6×6残差协方差P_pred+R，单位与各状态维度相匹配。
%
% 输出：
%   d2          - 非负无量纲马氏距离平方；输入非有限、维度错误或矩阵近奇异
%                 时返回Inf，使该帧明确判为不稳定而不是传播NaN或伪通过。
d2 = Inf;
if numel(innovation) ~= 6 || ~isequal(size(residual_cov), [6, 6]) || ...
        any(~isfinite(innovation)) || any(~isfinite(residual_cov(:)))
    return;
end
residual_cov = (residual_cov + residual_cov') / 2;
if rcond(residual_cov) <= eps
    return;
end
candidate = real(innovation' * (residual_cov \ innovation));
if isfinite(candidate)
    d2 = max(0, candidate);
end
end

% =========================================================================
% 局部辅助函数 3f: 从 ECEF 量测更新 gr_tracks_db 条目的 sensor_attrs [Phase B]
% =========================================================================
function track = update_sensor_attrs_from_meas(track, ecef_meas)
% UPDATE_SENSOR_ATTRS_FROM_MEAS 将地面雷达原始识别属性写入站级航迹。
%
% 输入：
%   track     - 1×1站级航迹，必须含sensor_attrs，其中正式属性字段为
%               rcs、type_code、friendfoe和military；
%   ecef_meas - 1×1 ECEF量测。attributes来自ground_radar_to_ecef对传感器
%               原始attributes的无损转发。
%
% 输出：
%   track     - 更新后的站级航迹。存在且为有限数值标量的最新属性覆盖旧值；
%               缺失或非法字段不清空上一份有效报告。
%
% 字段映射：
%   attributes.rcs        -> sensor_attrs.rcs
%   attributes.type       -> sensor_attrs.type_code
%   attributes.friendfoe  -> sensor_attrs.friendfoe
%   attributes.military   -> sensor_attrs.military
%
% 兼容边界：
%   rcs_meas、type_code、target_type_code和iff_code只作为旧测试/旧输入别名
%   读取；正式数据链输出不再发布iff_code或model_name。读取别名不改变原始
%   数值，也不执行类型推断、敌我换算、投票或跨站补值。
%
% 哨兵语义：
%   -1表示发送端没有提供字段；0是上游v2识别接口的“未知”编码，必须原样
%   透传。特别地，当前地面雷达模型把未生成的RCS补为0，本函数不会把0伪装
%   成有效RCS，也不会在体系级自行生成RCS。

if ~isfield(ecef_meas, 'attributes')
    return;
end
attrs = ecef_meas.attributes;

[value, found] = first_finite_scalar_attribute(attrs, {'rcs', 'rcs_meas'});
if found
    track.sensor_attrs.rcs = value;
end

[value, found] = first_finite_scalar_attribute( ...
    attrs, {'type', 'type_code', 'target_type_code'});
if found
    track.sensor_attrs.type_code = value;
end

[value, found] = first_finite_scalar_attribute(attrs, {'friendfoe', 'iff_code'});
if found
    track.sensor_attrs.friendfoe = value;
end

[value, found] = first_finite_scalar_attribute(attrs, {'military'});
if found
    track.sensor_attrs.military = value;
end
end

function [value, found] = first_finite_scalar_attribute(attrs, field_names)
% FIRST_FINITE_SCALAR_ATTRIBUTE 按优先级读取首个合法数值属性。
%
% 输入：
%   attrs       - 1×1原始属性struct；非struct输入视为没有可用属性；
%   field_names - 1×N cell字符向量，按正式字段到旧别名的优先顺序排列。
%
% 输出：
%   value       - 找到时为原始有限数值标量；未找到时为-1占位值；
%   found       - logical标量，表示是否找到了可直接透传的字段。
%
% 关键约束：
%   本函数只解决字段命名兼容，不做单位换算、编码重映射、取整、限幅或缺失值
%   猜测。上游明确提供的0属于合法原始值，不能因为它可能表示“未知”而跳过。
value = -1;
found = false;
if ~isstruct(attrs) || ~iscell(field_names)
    return;
end
for field_index = 1:numel(field_names)
    field_name = field_names{field_index};
    if ~isfield(attrs, field_name) || isempty(attrs.(field_name))
        continue;
    end
    candidate = attrs.(field_name);
    if isnumeric(candidate) && isscalar(candidate) && isfinite(candidate)
        value = candidate;
        found = true;
        return;
    end
end
end

% =========================================================================
% 局部辅助函数 4: 空扫描处理 [Phase A]
% =========================================================================
function station_tracks = predict_and_age_station(station_tracks, ...
    meas_time, MISS_DELETE, PROCESS_NOISE_Q, DT_EPS, ...
    reporting_options)
% PREDICT_AND_AGE_STATION 处理某雷达站“已采样但零检测”的空扫描。
%
% 输入/输出：
%   station_tracks - 单站独立航迹库；输出为预测、miss累计和删除后的同一库。
%   meas_time      - 本次空扫描的物理时刻(s)；
%   MISS_DELETE    - 连续失配删除阈值；
%   PROCESS_NOISE_Q/DT_EPS - CV预测参数；
%   reporting_options - 每条站级航迹的一次性最短预热时间配置。
%
% 行为：
%   先将本站全部航迹预测到meas_time，再为每条航迹增加一次miss_count，最后
%   删除miss_count>MISS_DELETE的航迹。已完成预热但尚未删除的航迹仍以预测
%   状态进入1 Hz数据链报文，短时漏检不再暂停上报。未采样帧不会调用本函数。

if isempty(station_tracks)
    return;
end

station_tracks = predict_station_tracks(station_tracks, ...
    meas_time, PROCESS_NOISE_Q, DT_EPS);

for track_index = 1:numel(station_tracks)
    station_tracks(track_index).miss_count = ...
        station_tracks(track_index).miss_count + 1;
    station_tracks(track_index) = mark_ground_track_reporting_missed( ...
        station_tracks(track_index), meas_time, reporting_options);
end

if ~isempty(station_tracks)
    delete_mask = [station_tracks.miss_count] > MISS_DELETE;
    station_tracks(delete_mask) = [];
end
end

% =========================================================================
% 局部辅助函数 5: 每站独立数据链发送调度 [多链路阶段C]
% =========================================================================
function [link_channels, station_states] = schedule_station_link_packets( ...
    link_channels, station_states, current_time, sim_dt, ...
    reporting_options, sim_config, templates)
% SCHEDULE_STATION_LINK_PACKETS 推进全部雷达站的独立发送时钟并完成入队。
%
% 职责：
%   遍历每条正式link_channel，按照本站next_tx_time判断是否到达发送时刻；
%   每跨过一个发送时刻就为该站生成一份独立报文、分配本站序列号、加入本站
%   队列并更新发送统计。即使本站没有确认航迹，也会生成tracks为空的心跳包。
%
% 输入：
%   link_channels - N×1正式链路状态，每站独立保存时钟、序号、时延和队列；
%   station_states- N×1站级跟踪状态，通过station_id与链路一一对应；
%   current_time  - 当前仿真处理时刻(s)；
%   sim_dt        - 仿真步长(s)，用于构造半步浮点触发容差；
%   reporting_options
%                 - 每条站级航迹的一次性最短预热时间配置；
%   sim_config    - 提供ECEF/NED参考原点等打包配置；
%   templates     - init_system_fusion_state生成的正式报文和目标模板集合。
%
% 输出：
%   link_channels - 发送时钟、序号、队列、sent_count和峰值深度更新后的状态；
%   station_states- 更新每条航迹当前上报资格、抑制原因与首次上报时刻后的
%                   站级状态。滤波状态、批号和命中/漏检计数均不在此修改。
%
% 时序规则：
%   1. tx_sequence初值为0；每次发送前递增，因此本站首包序号为1；
%   2. packet.sample_time使用计划发送时刻next_tx_time，而不是网络到达时刻；
%   3. packet.arrival_time=sample_time+本站latency；
%   4. 使用while处理一次函数调用跨越多个发送时刻的情况，避免永久漏包；
%   5. 正式仿真dt应远小于1s，因此常规运行每站每步至多发送一包。若调用方
%      使用很大dt跨越多个时刻，补发报文会复用当前站级状态快照，这是离散
%      调度保序兜底，不应被解释为重建了缺失时刻的历史雷达状态。
%
% 异常行为：
%   非法interval/next_tx_time会造成无限循环或错误时序，因此直接抛出稳定
%   identifier；未知站号由find_station_state_index拒绝，禁止按数组下标猜站。
if isempty(link_channels)
    return;
end
time_tolerance = max(abs(double(sim_dt)) / 2, 1e-9);
for channel_index = 1:numel(link_channels)
    channel = link_channels(channel_index);
    if ~isnumeric(channel.interval) || ~isscalar(channel.interval) || ...
            ~isfinite(channel.interval) || channel.interval <= 0 || ...
            ~isnumeric(channel.next_tx_time) || ...
            ~isscalar(channel.next_tx_time) || ...
            ~isfinite(channel.next_tx_time)
        error('run_system_fusion:InvalidLinkSchedule', ...
            '雷达站%d的数据链发送间隔或下一发送时刻非法。', ...
            channel.station_id);
    end

    station_index = find_station_state_index( ...
        station_states, channel.station_id);
    station_state = station_states(station_index);
    while current_time >= channel.next_tx_time - time_tolerance
        scheduled_sample_time = channel.next_tx_time;
        channel.tx_sequence = channel.tx_sequence + 1;
        [packet, station_state] = pack_station_datalink_packet( ...
            station_state, channel, scheduled_sample_time, ...
            reporting_options, sim_config, templates);
        channel = enqueue_link_packet(channel, packet);
        channel.sent_count = channel.sent_count + 1;
        channel.next_tx_time = channel.next_tx_time + channel.interval;
    end
    link_channels(channel_index) = channel;
    station_states(station_index) = station_state;
end
end

% =========================================================================
% 局部辅助函数 6: 单雷达站正式数据链报文打包 [多链路阶段C]
% =========================================================================
function [packet, station_state] = pack_station_datalink_packet( ...
    station_state, channel, sample_time, reporting_options, ...
    sim_config, templates)
% PACK_STATION_DATALINK_PACKET 将一个雷达站的成熟可上报航迹打成独立报文。
%
% 输入：
%   station_state - 1×1本站正式跟踪状态，含station_id和独立tracks_db；
%   channel       - 1×1本站链路状态，tx_sequence已经为本包分配完成；
%   sample_time   - 本包计划物理采样/发送时刻(s)；
%   reporting_options
%                 - 每条站级航迹的一次性最短预热时间配置；
%   sim_config    - 提供ref_lla等坐标转换参数；
%   templates     - 正式packet/link_track模板。
%
% 输出：
%   packet         - 1×1 schema v4报文。即使没有成熟航迹也返回合法空心跳包，
%                    其tracks是0×1类型稳定结构数组，而不是普通数值[]；
%   station_state  - 写回本次逐航迹资格、抑制原因和首次上报时刻后的本站状态。
%
% 正式身份与字段规则：
%   - packet.station_id是本包唯一发送站身份；
%   - track.id是目标在本站航迹库中的station_track_id；
%   - 目标结构不再重复station_id，接收端以报文头站号和目标id组成复合键；
%   - 不发送sensor_batch_id或local_track_id飞线；
%   - target_id_true只作为仿真离线评估副本，不参与在线关联。
%
% 异常行为：
%   station_state与channel站号不一致表示状态树内部串线，直接报错；本函数不
%   通过source字符串修复站号，也不允许把其他雷达站航迹装入本包。
if station_state.station_id ~= channel.station_id
    error('run_system_fusion:LinkStationMismatch', ...
        '链路站号%d与站级状态站号%d不一致。', ...
        channel.station_id, station_state.station_id);
end

packet = templates.packet;
packet.station_id = channel.station_id;
packet.sequence_number = channel.tx_sequence;
packet.sample_time = sample_time;
packet.arrival_time = sample_time + channel.latency;

station_tracks = station_state.tracks_db;
if isempty(station_tracks)
    return;
end
reportable_mask = false(1, numel(station_tracks));
for track_index = 1:numel(station_tracks)
    [station_tracks(track_index).reportable, ...
        station_tracks(track_index).report_suppression_reason] = ...
        evaluate_ground_track_reportability( ...
        station_tracks(track_index), sample_time, reporting_options);
    reportable_mask(track_index) = station_tracks(track_index).reportable;
    if reportable_mask(track_index) && ...
            (~isfield(station_tracks(track_index), 'first_report_time') || ...
            ~isfinite(station_tracks(track_index).first_report_time))
        station_tracks(track_index).first_report_time = sample_time;
    end
end
station_state.tracks_db = station_tracks;
reportable_index = find(reportable_mask);
if isempty(reportable_index)
    return;
end

n_reportable = numel(reportable_index);
tracks_msg = repmat(templates.link_track, n_reportable, 1);
ref_lla = sim_config.ref_lla;
R_ned = get_ned_rotation_matrix(ref_lla);

for output_index = 1:n_reportable
    track_index = reportable_index(output_index);
    station_track = station_tracks(track_index);
    if ground_station_id_from_track(station_track) ~= channel.station_id
        error('run_system_fusion:CrossStationPacketTrack', ...
            '雷达站%d的报文中发现属于其他站的航迹。', channel.station_id);
    end
    state = station_track.state(:);  % [x,y,z,vx,vy,vz]，位置m、速度m/s

    % 位置从体系内部ECEF转换为正式报文使用的WGS-84经纬高。
    [lat, lon, alt] = ecef_to_wgs84(state(1), state(2), state(3));

    % 速度先旋转到NED，再转换为速率、航向和俯仰。航向以北为0°并顺时针
    % 增大；俯仰以上升为正，与接收端逆变换严格对应。
    vel_ned = R_ned * state(4:6);
    vn = vel_ned(1);
    ve = vel_ned(2);
    vd = vel_ned(3);
    speed = sqrt(vn^2 + ve^2 + vd^2);
    heading = atan2(ve, vn) * 180 / pi;
    if heading < 0
        heading = heading + 360;
    end
    if speed > 1e-6
        pitch = atan2(-vd, sqrt(vn^2 + ve^2)) * 180 / pi;
    else
        pitch = 0;
    end

    tracks_msg(output_index).id = station_track.id;
    tracks_msg(output_index).time = sample_time;
    tracks_msg(output_index).lon = lon;
    tracks_msg(output_index).lat = lat;
    tracks_msg(output_index).alt = alt;
    tracks_msg(output_index).speed = speed;
    tracks_msg(output_index).heading = heading;
    tracks_msg(output_index).pitch = pitch;
    tracks_msg(output_index).rcs = station_track.sensor_attrs.rcs;
    tracks_msg(output_index).type_code = ...
        station_track.sensor_attrs.type_code;
    tracks_msg(output_index).friendfoe = ...
        station_track.sensor_attrs.friendfoe;
    tracks_msg(output_index).military = ...
        station_track.sensor_attrs.military;
    if isfield(station_track, 'target_id_true')
        tracks_msg(output_index).target_id_true = ...
            station_track.target_id_true;
    end
end
packet.tracks = tracks_msg;
end

% =========================================================================
% 局部辅助函数 5a: 获取 NED 旋转矩阵 [模块一]
% =========================================================================
function R = get_ned_rotation_matrix(ref_lla)
% GET_NED_ROTATION_MATRIX 构造ECEF速度到局部NED速度的旋转矩阵。
%
% 输入：
%   ref_lla - 1×3参考点[lat(deg),lon(deg),alt(m)]。本旋转只使用经纬度，
%             高度不影响局部坐标轴方向。
%
% 输出：
%   R       - 3×3正交旋转矩阵，满足vel_ned=R*vel_ecef；NED分量顺序为
%             [north,east,down]，输入输出速度单位均为m/s。
%
% 使用边界：
%   打包端用R把ECEF速度转换为速率/航向/俯仰；解包端使用R'恢复ECEF速度。
%   两端必须共享同一ref_lla角度约定，否则会产生系统性速度方向误差。
lat_rad = ref_lla(1) * pi / 180;
lon_rad = ref_lla(2) * pi / 180;

R = [-sin(lat_rad)*cos(lon_rad), -sin(lat_rad)*sin(lon_rad),  cos(lat_rad);
     -sin(lon_rad),               cos(lon_rad),                0;
     -cos(lat_rad)*cos(lon_rad), -cos(lat_rad)*sin(lon_rad), -sin(lat_rad)];
end

% =========================================================================
% 局部辅助函数 7: 独立链路报文入队与安全扩容 [多链路阶段C]
% =========================================================================
function channel = enqueue_link_packet(channel, packet)
% ENQUEUE_LINK_PACKET 将一份完整报文加入所属雷达站的独立环形队列。
%
% 输入：
%   channel - 1×1链路状态，含queue和链路统计；
%   packet  - 1×1正式报文，其station_id必须与channel.station_id一致。
%
% 输出：
%   channel - 队列内容、tail/count和max_queue_depth更新后的链路状态。
%
% 满队列策略：
%   队列满时先调用grow_packet_queue按两倍容量扩容并保持FIFO顺序，绝不静默
%   覆盖最旧报文。因此正常运行drop_count保持0；若系统最终引入工程硬上限，
%   应在本函数显式记录drop_count和告警，而不能恢复旧的无声覆盖行为。
if ~isfield(packet, 'station_id') || packet.station_id ~= channel.station_id
    error('run_system_fusion:PacketChannelMismatch', ...
        '报文站号与待入队链路站号不一致。');
end
if channel.queue.count >= channel.queue.capacity
    channel.queue = grow_packet_queue(channel.queue, ...
        max(2, 2 * channel.queue.capacity));
end

channel.queue.buffer{channel.queue.tail} = packet;
channel.queue.tail = mod(channel.queue.tail, channel.queue.capacity) + 1;
channel.queue.count = channel.queue.count + 1;
channel.max_queue_depth = max( ...
    channel.max_queue_depth, channel.queue.count);
end

% =========================================================================
% 局部辅助函数 8: 环形队列扩容并保持FIFO顺序 [多链路阶段C]
% =========================================================================
function expanded_queue = grow_packet_queue(queue, requested_capacity)
% GROW_PACKET_QUEUE 将环形报文队列扩容为更大的连续逻辑队列。
%
% 输入：
%   queue              - 当前环形队列，head/tail使用MATLAB 1基索引；
%   requested_capacity - 期望新容量，必须严格大于当前capacity且不小于count。
%
% 输出：
%   expanded_queue     - 容量增大后的队列。有效报文按旧队列从head开始的FIFO
%                        顺序复制到buffer{1:count}，新head=1，tail=count+1。
%
% 设计原因：
%   旧实现满队列时删除最早报文，会把传输层丢包伪装成关联算法漏检。阶段C
%   优先保存全部在途报文；扩容只复制cell中的struct引用，MATLAB写时复制可
%   避免无必要深拷贝目标数组。
if ~isnumeric(requested_capacity) || ~isscalar(requested_capacity) || ...
        ~isfinite(requested_capacity) || ...
        requested_capacity <= queue.capacity || ...
        requested_capacity < queue.count
    error('run_system_fusion:InvalidQueueExpansion', ...
        '新队列容量必须是大于当前容量且能容纳全部有效报文的整数。');
end
requested_capacity = ceil(double(requested_capacity));
expanded_queue = struct( ...
    'buffer', {cell(1, requested_capacity)}, ...
    'head', 1, ...
    'tail', queue.count + 1, ...
    'count', queue.count, ...
    'capacity', requested_capacity);
for offset = 1:queue.count
    old_index = mod(queue.head + offset - 2, queue.capacity) + 1;
    expanded_queue.buffer{offset} = queue.buffer{old_index};
end
if expanded_queue.tail > expanded_queue.capacity
    expanded_queue.tail = 1;
end
end

% =========================================================================
% 局部辅助函数 9: 收集并稳定排序全部链路到期报文 [多链路阶段C]
% =========================================================================
function [link_channels, arrived_packets] = collect_arrived_link_packets( ...
    link_channels, current_time)
% COLLECT_ARRIVED_LINK_PACKETS 从所有独立队列取出当前已经到达的完整报文。
%
% 输入：
%   link_channels - N×1链路状态；
%   current_time  - 当前仿真处理时刻(s)。
%
% 输出：
%   link_channels - 各队列完成出队且received_count更新后的链路状态；
%   arrived_packets- K×1到期报文数组，已按sample_time、station_id、
%                    sequence_number和收集原序号进行确定性稳定排序。
%
% 处理原则：
%   - 空心跳包也属于成功到达的链路报文，必须出队并计入received_count；
%   - 只要队首arrival_time<=current_time就持续出队，不能每站每步只取一包；
%   - 到期判断使用1e-9s容差吸收浮点表示误差；
%   - 本函数只管理传输顺序，不执行目标解包、关联或缓存更新。
arrived_packets = struct([]);
arrival_tolerance = 1e-9;
for channel_index = 1:numel(link_channels)
    channel = link_channels(channel_index);
    while channel.queue.count > 0
        packet = channel.queue.buffer{channel.queue.head};
        if isempty(packet)
            error('run_system_fusion:CorruptLinkQueue', ...
                '雷达站%d的非空队列头部缺少报文。', channel.station_id);
        end
        if packet.arrival_time > current_time + arrival_tolerance
            break;
        end
        [channel.queue, packet] = dequeue_link_packet(channel.queue);
        channel.received_count = channel.received_count + 1;
        if isempty(arrived_packets)
            arrived_packets = packet;
        else
            arrived_packets(end + 1, 1) = packet; %#ok<AGROW>
        end
    end
    link_channels(channel_index) = channel;
end
arrived_packets = sort_arrived_packets(arrived_packets);
end

% =========================================================================
% 局部辅助函数 10: 从环形队列头部取出一份报文 [多链路阶段C]
% =========================================================================
function [queue, packet] = dequeue_link_packet(queue)
% DEQUEUE_LINK_PACKET 按FIFO顺序从一条独立链路队列取出一份完整报文。
%
% 输入：
%   queue  - 当前环形队列。
%
% 输出：
%   queue  - head/count更新后的队列；被取槽位置恢复为空cell；
%   packet - 取出的1×1报文；空队列时返回普通空数组且队列不变。
packet = [];
if queue.count == 0
    return;
end
packet = queue.buffer{queue.head};
queue.buffer{queue.head} = [];
queue.head = mod(queue.head, queue.capacity) + 1;
queue.count = queue.count - 1;
end

% =========================================================================
% 局部辅助函数 11: 到期报文确定性排序 [多链路阶段C]
% =========================================================================
function packets = sort_arrived_packets(packets)
% SORT_ARRIVED_PACKETS 按正式多链消费键稳定排序同一步到达的全部报文。
%
% 输入/输出：
%   packets - K×1正式报文数组。空数组或单包直接原样返回；多包按
%             sample_time→station_id→sequence_number排序。
%
% 稳定性：
%   第四列加入收集原序号作为最终确定性键，即使前三项完全相同也保持原有
%   FIFO次序，避免排序实现版本差异改变处理结果。
if numel(packets) <= 1
    return;
end
original_order = (1:numel(packets))';
sort_keys = [[packets.sample_time]', [packets.station_id]', ...
    [packets.sequence_number]', original_order];
[~, order] = sortrows(sort_keys, [1, 2, 3, 4]);
packets = packets(order);
end

% =========================================================================
% 局部辅助函数 8: 存储历史帧 [模块四]
% =========================================================================
function history_buffer = store_history_frame(history_buffer, platform_tracks, current_time)
% STORE_HISTORY_FRAME 将当前平台航迹快照写入固定帧数环形历史缓冲区。
%
% 输入：
%   history_buffer - 含frames/write_ptr/count/capacity的历史环形缓冲；
%   platform_tracks- 当前仿真时刻的平台级航迹struct数组，可为空；
%   current_time   - 当前平台状态物理时刻(s)。
%
% 输出：
%   history_buffer - 写入一帧并推进write_ptr后的缓冲；count增长到capacity后
%                    保持不变，后续写入覆盖最旧历史帧。
%
% 设计原因：
%   数据链报文存在时延，T2TF必须在packet.sample_time使用当时的平台状态，
%   不能直接拿到达时刻平台状态比较。MATLAB struct赋值采用值语义/写时复制，
%   后续修改输入platform_tracks不会回写已保存历史。

% 这里只保存T2TF历史对齐真正需要的轻量字段。完整platform_tracks包含
% sensor_attrs、sensor_batch_bindings、contributing_sources等在线接口信息，
% 将它们连续保留1500帧既不会改善关联，又会抵消当前版本的内存优化。
% 压缩函数返回独立struct数组，不改写本帧仍将继续用于输出投影的完整输入。
frame.platform_tracks = compact_system_fusion_platform_history( ...
    platform_tracks, current_time);
frame.time = current_time;

history_buffer.frames{history_buffer.write_ptr} = frame;
history_buffer.write_ptr = mod(history_buffer.write_ptr, history_buffer.capacity) + 1;

if history_buffer.count < history_buffer.capacity
    history_buffer.count = history_buffer.count + 1;
end
end

% =========================================================================
% 局部辅助函数 9: 检索历史快照 [模块四]
% =========================================================================
function hist_tracks = get_historical_snapshot(history_buffer, target_time)
% GET_HISTORICAL_SNAPSHOT 查找最接近指定物理时刻的平台航迹快照。
%
% 输入：
%   history_buffer - store_history_frame维护的环形历史缓冲；
%   target_time    - 数据链报文物理采样时刻(s)。
%
% 输出：
%   hist_tracks    - 最近且时间误差不超过0.05s的平台航迹数组；无历史、最近
%                    帧超差或对应帧为空时返回普通空数组。
%
% 容差与阶段边界：
%   0.05s用于限制高速目标的时空错位。函数宁可跳过本包平台关联，也不使用
%   数秒外的错误快照；解包结果仍会由consume_datalink_packet带出并进入盲区
%   接收缓存，因此“没有平台历史”不会造成整包数据链目标丢失。

hist_tracks = [];
if history_buffer.count == 0
    return;
end

% 收集所有有效帧的时间戳 (从 write_ptr-1 反向遍历)
valid_times = zeros(1, history_buffer.count);
ptr = history_buffer.write_ptr;
for i = 1:history_buffer.count
    ptr = ptr - 1;
    if ptr < 1
        ptr = history_buffer.capacity;
    end
    f = history_buffer.frames{ptr};
    if ~isempty(f)
        valid_times(i) = f.time;
    else
        valid_times(i) = inf;  % 空帧不参与匹配
    end
end

% 找最近时间戳
[min_diff, idx] = min(abs(valid_times - target_time));

% ==========================================
% ★ 核心防线：时间容差保护
% ==========================================
% 若最近帧与目标时间的偏差超过容差, 说明缓冲区中不存在足够精确的
% 同时空快照。对于高速目标(如超音速战斗机 680m/s), 0.05s 偏差 = 34m
% 位置误差仍在可接受范围; 但若偏差达数秒, 位置误差将达公里级,
% 必然导致正确关联被拒收。因此宁可丢弃报文, 也绝不强行错位匹配。
TIME_TOLERANCE = 0.05;  % 最大允许的毫秒级时间偏差 (s)
if min_diff > TIME_TOLERANCE
    hist_tracks = [];
    return;
end

% 检索对应帧
ptr = history_buffer.write_ptr;
for i = 1:history_buffer.count
    ptr = ptr - 1;
    if ptr < 1
        ptr = history_buffer.capacity;
    end
    if i == idx
        f = history_buffer.frames{ptr};
        if ~isempty(f)
            hist_tracks = f.platform_tracks;
        end
        break;
    end
end
end

% =========================================================================
% =========================================================================
% 局部辅助函数 10: 消费数据链报文 [模块三+模块五] — 6D+匈牙利重构
% =========================================================================
% 2026-07-14 重构 (三大升级):
%   (1) 3D位置贪婪关联 → 6D运动学全局最优关联 (位置+速度)
%   (2) 贪婪最近邻 → 匈牙利算法 (matchpairs) 强制一对一映射
%   (3) 全局罚机制: 数据包内地面航迹若未匹配到历史配对平台, 强制推false
% 物理原理: 多普勒径向速度 (σ≈4.0m/s) 在交叉瞬间产生数千量级的d²差异,
%          从物理源头掐灭航迹互换; 匈牙利消除多对一抢夺。
% =========================================================================
function [platform_tracks, t2tf_db, eval_stat, micro_events, unpacked_array, competition_state] = consume_datalink_packet(packet, ...
    platform_tracks, history_buffer, t2tf_db, current_time, sim_config, ...
    SIGMA_POS_RECONSTRUCTED, SIGMA_VEL_RECONSTRUCTED, ...
    GATE_THRESHOLD_T2TF, T2TF_WINDOW_M, T2TF_WINDOW_N, ...
    platform_assoc_options, competition_state, packet_interval)
% CONSUME_DATALINK_PACKET 解包一份站级独立报文并执行当前T2TF关联流水线。
%
% 输入：
%   packet          - 阶段C schema v4站级独立数据链报文；报文头station_id
%                     给出发送站，tracks(i).id给出本站station_track_id；
%   platform_tracks - 当前平台航迹，用于确认后属性补充；
%   history_buffer  - 平台航迹历史快照，按packet.sample_time完成时空对齐；
%   t2tf_db         - 正式复合身份平台关联账本；
%   current_time    - 报文到达/消费时刻(s)；
%   sim_config      - 提供参考坐标的仿真配置；
%   其余参数        - 数据链协方差重构、首次T2TF门限、M/N窗口以及确认
%                     直分配软复核/硬打破配置。首次确认门限与M/N语义不因
%                     本次状态机升级而改变。
%
% 输出：
%   platform_tracks - 完整透传输入平台航迹。阶段D不再在单包消费中就地修改
%                     平台输出；多站贡献由主函数在全部报文结算后统一重建；
%   t2tf_db         - 更新命中、惩罚、确认和降级后的复合身份账本；
%   eval_stat       - 本包离线关联统计；无可统计项时为空；
%   micro_events    - 逐事件离线诊断日志；
%   unpacked_array  - 全部解包成员，供正式接收缓存更新。即使没有平台历史
%                     快照，也必须返回该数组以保证纯盲区目标不会整包丢失。
%
% 复合身份规则：
%   所有在线账本查找、确认直分配、全局惩罚和滑窗状态回填，都必须使用
%   (station_id, station_track_id)。ground_id字段仅在旧诊断日志中作为
%   station_track_id兼容名称保留，不能再单独作为全局身份。
%
% 阶段D规则与后续边界：
%   每一个单站报文内部仍执行一对一Hungarian，因此同站两条航迹不能占用
%   同一平台；不同站的报文分别调用本函数，可合法更新指向同一platform_id的
%   不同复合身份账本条目。本函数只处理平台关联；盲区跨链成员关联由阶段E实现。
%   target_id_true只在关联完成后统计，禁止进入代价矩阵。
% 加权模式：competition_state输入/输出为分站替换证据；packet_interval为本站
% 周期(s)。候选由完整矩阵产生，正式关系由事务提交；旧模式仅用于显式回放。
% 保护模式：guarded_competition与weighted_competition共用消费与发布接口。
% 核心先完成健康检查、候选审核和有限重解，再返回最终assignments/groups；
% original_assignments/original_groups/guard_attempts保留在逐包诊断中。
% 微事件只追加当前旧关系权重、连续健康时长(s)、健康包数、重解次数及建立原因，
% 不重复复制整组矩阵。summary级别移除矩阵但保留这些审核原因与最终正式身份。

if isempty(packet) || ~isfield(packet, 'tracks') || isempty(packet.tracks)
    eval_stat    = [];
    micro_events = empty_t2tf_micro_events();
    unpacked_array = struct([]);  % [Phase D] 防崩溃空返回
    return;
end

sample_time = packet.sample_time;
packet_sequence_number = resolve_packet_sequence_number(packet);

% ---- 常量准备 (解包依赖, 随 STEP 1 一并上移) ----
n_gr = length(packet.tracks);

% 静态重构协方差矩阵 (6x6)
P_reconstructed = diag([...
    SIGMA_POS_RECONSTRUCTED^2 * ones(1,3), ...
    SIGMA_VEL_RECONSTRUCTED^2 * ones(1,3)]);

% NED→ECEF 速度旋转矩阵
ref_lla = sim_config.ref_lla;
R_ned = get_ned_rotation_matrix(ref_lla);
R_ned2ecef = R_ned';

% =========================================================================
% STEP 1: 预处理与解包 — 将所有地面航迹一次性解包为结构体数组
% =========================================================================
% [Phase D] 结构倒置: 解包上移至历史快照检查之前 — 即使平台无历史快照
% (如仿真早期平台航迹为空), 解包结果也能作为第5返回值带出,
% 保证纯盲区目标进入接收端缓存 rx_gr_tracks, 不再整包丢失。
unpacked_array = repmat(struct( ...
    'station_id', 0, ...
    'station_track_id', 0, ...
    'sample_time', NaN, ...
    'last_rx_time', NaN, ...
    'last_sequence_number', 0, ...
    'blind_track_id', NaN, ...
    'pos_ecef', [NaN NaN NaN], ...
    'vel_ecef', [NaN NaN NaN], ...
    'cov', nan(6), ...
    'source', '', ...
    'rcs', -1, ...
    'type_code', -1, ...
    'friendfoe', -1, ...
    'military', -1, ...
    'datalink_rx_count', 0, ...
    'target_id_true', -1), 1, n_gr);
packet_station_ids = zeros(1, n_gr);
packet_station_track_ids = zeros(1, n_gr);

for i = 1:n_gr
    msg = packet.tracks(i);
    station_id = resolve_packet_station_id(packet, msg);

    % WGS-84 → ECEF 位置
    pos_ecef = wgs84_to_ecef(msg.lat, msg.lon, msg.alt);

    % Speed/Heading/Pitch → ECEF 速度
    hdg_rad = msg.heading * pi / 180;
    ptc_rad = msg.pitch   * pi / 180;
    vn = msg.speed * cos(ptc_rad) * cos(hdg_rad);
    ve = msg.speed * cos(ptc_rad) * sin(hdg_rad);
    vd = -msg.speed * sin(ptc_rad);
    vel_ned = [vn; ve; vd];
    vel_ecef = (R_ned2ecef * vel_ned)';

    unpacked_array(i).pos_ecef = pos_ecef;
    unpacked_array(i).vel_ecef = vel_ecef;
    unpacked_array(i).cov = P_reconstructed;
    unpacked_array(i).station_track_id = msg.id;
    unpacked_array(i).station_id = station_id;
    unpacked_array(i).last_sequence_number = packet_sequence_number;
    unpacked_array(i).source = sprintf('GR%d_datalink_%d', ...
        round(station_id), msg.id);
    unpacked_array(i).sample_time = msg.time;
    unpacked_array(i).rcs        = msg.rcs;
    unpacked_array(i).type_code  = msg.type_code;
    unpacked_array(i).friendfoe  = msg.friendfoe;
    unpacked_array(i).military   = msg.military;
    unpacked_array(i).target_id_true = msg.target_id_true;

    packet_station_ids(i) = unpacked_array(i).station_id;
    packet_station_track_ids(i) = msg.id;
end

% ---- 模块四: 获取历史平台快照 ----
hist_tracks = get_historical_snapshot(history_buffer, sample_time);
if isempty(hist_tracks)
    eval_stat    = [];
    micro_events = empty_t2tf_micro_events();
    return;  % unpacked_array 已完成赋值, 安全带出 (仅跳过关联)
end

% ==========================================
% ★ 离线性能统计埋点计数器
% ==========================================
eval_expected = 0;
eval_correct  = 0;
eval_rejected = 0;
eval_false    = 0;
% ==========================================
% ★ 微观埋点收集器
% ==========================================
micro_events = empty_t2tf_micro_events();

n_hist = length(hist_tracks);

% =========================================================================
% ★ 性能统计埋点：启动算法高精度秒表 (跳过数据解包开销)
% [Phase D] tic 锚定在 STEP 2 之前 (不随解包上移), 保持耗时统计口径不变
% =========================================================================
algo_timer_start = tic;

% =========================================================================
% STEP 2: 构建 6D 关联代价矩阵 (n_gr × n_hist)
% =========================================================================
cost_matrix = inf(n_gr, n_hist);
distance_matrix = inf(n_gr, n_hist);
platform_assoc_states = nan(6, n_hist);
platform_state_times = nan(1, n_hist);
platform_covariances = nan(6,6,n_hist);

for i = 1:n_gr
    z_meas = [unpacked_array(i).pos_ecef(:); unpacked_array(i).vel_ecef(:)];  % 6x1
    R_meas = unpacked_array(i).cov(1:6, 1:6);                                   % 6x6

    for j = 1:n_hist
        % --- 6D 预测状态 (含毫秒级位置微外推, 速度不变, 协方差不扩展) ---
        if isfield(hist_tracks(j), 'time') && isfield(hist_tracks(j), 'vel_ecef') ...
           && ~isempty(hist_tracks(j).vel_ecef)
            dt_micro = sample_time - hist_tracks(j).time;
            z_pred = [hist_tracks(j).pos_ecef(:) + hist_tracks(j).vel_ecef(:) * dt_micro;
                      hist_tracks(j).vel_ecef(:)];
        else
            z_pred = [hist_tracks(j).pos_ecef(:); zeros(3,1)];
        end
        % 缓存与 d2 完全相同的历史预测状态，供离线 RMSE 精确复现。
        platform_assoc_states(:, j) = z_pred;
        if isfield(hist_tracks(j), 'time') && ...
                isscalar(hist_tracks(j).time) && isfinite(hist_tracks(j).time)
            platform_state_times(j) = hist_tracks(j).time;
        end

        % --- 6D 预测协方差 (含维度校验防越界) ---
        if isfield(hist_tracks(j), 'cov') && ~isempty(hist_tracks(j).cov) ...
           && size(hist_tracks(j).cov, 1) >= 6
            P_pred = hist_tracks(j).cov(1:6, 1:6);
        else
            P_pred = eye(6) * 80^2;
        end

        platform_covariances(:,:,j) = P_pred;
        innovation = z_meas - z_pred;          % 6x1 新息
        S = P_pred + R_meas;                   % 6x6 残差协方差
        d2 = innovation' * (S \ innovation);   % 6维马氏距离平方
        distance_matrix(i, j) = d2;

        if d2 <= GATE_THRESHOLD_T2TF
            cost_matrix(i, j) = d2;
        end
    end
end

% =========================================================================
% STEP 3: 独立健康复核 + 门内全矩阵竞争 + 连续组证据原子切换
% =========================================================================
% 默认所有门内候选共同竞争；当前健康关系仅获得代价优惠，不预占主矩阵。
% 保护模式由同一核心审核收益、局部损失与重解；legacy_direct仅用于旧策略对照。
weighted_mode = any(strcmp(platform_assoc_options.assignment_mode, ...
    {'weighted_competition','guarded_competition'}));
competition_diagnostic = struct();
if weighted_mode
    position_gaps = nan(n_gr,n_hist);
    for gi=1:n_gr
        position_gaps(gi,:) = vecnorm(platform_assoc_states(1:3,:) - unpacked_array(gi).pos_ecef(:),2,1);
    end
    comparison_packet = struct('station_id',packet_station_ids(1), ...
        'ground_ids',packet_station_track_ids,'platform_ids',[hist_tracks.id], ...
        'alive_platform_ids',[platform_tracks.id], ...
        'd2',distance_matrix,'position_gap_m',position_gaps, ...
        'sample_time',sample_time,'arrival_time',current_time, ...
        'packet_sequence',packet_sequence_number,'station_interval_s',packet_interval);
    [t2tf_db,competition_state,competition_diagnostic] = update_platform_weighted_association( ...
        t2tf_db,competition_state,comparison_packet,platform_assoc_options);
    if ~competition_diagnostic.accepted_packet
        eval_stat=[]; micro_events=empty_t2tf_micro_events(); return;
    end
    assignments=competition_diagnostic.assignments;
    solver_assignments=assignments; forced_assignments=zeros(0,2);
    assignment_entry_indices=zeros(size(assignments,1),1);
    assignment_methods=repmat({'weighted_proposal'},size(assignments,1),1);
    direct_revalidation_summary=competition_diagnostic.health;
    competition_diagnostic.ground_ids=packet_station_track_ids;
    competition_diagnostic.platform_ids=[hist_tracks.id];
    competition_diagnostic.raw_d2=distance_matrix;
    competition_diagnostic.position_gap_m=position_gaps;
    competition_diagnostic.options=platform_assoc_options;
    if strcmp(platform_assoc_options.diagnostic_level,'replay')
        competition_diagnostic.ground_states=[reshape([unpacked_array.pos_ecef],3,[]); reshape([unpacked_array.vel_ecef],3,[])];
        competition_diagnostic.ground_states=reshape(competition_diagnostic.ground_states,[],n_gr);
        competition_diagnostic.platform_states=platform_assoc_states;
        competition_diagnostic.platform_covariances=platform_covariances;
        competition_diagnostic.ground_covariance=P_reconstructed;
    elseif strcmp(platform_assoc_options.diagnostic_level,'summary')
        % 各级别均保留审核和生效关系语义；仅剔除实际存在的大矩阵，兼容空候选。
        competition_diagnostic=rmfield(competition_diagnostic, ...
            intersect({'raw_d2','position_gap_m','weighted_cost'}, ...
                fieldnames(competition_diagnostic)));
    end
else
[t2tf_db, direct_revalidation_summary] = ...
    revalidate_confirmed_t2tf_associations(t2tf_db, packet.tracks, ...
    hist_tracks, packet_station_ids, unpacked_array, ...
    platform_assoc_states, distance_matrix, current_time, ...
    platform_assoc_options);
[forced_assignments, forced_entry_indices] = confirmed_t2tf_assignments( ...
    t2tf_db, packet.tracks, hist_tracks, packet_station_ids);
solver_cost_matrix = cost_matrix;
if ~isempty(forced_assignments)
    solver_cost_matrix(forced_assignments(:, 1), :) = inf;
    solver_cost_matrix(:, forced_assignments(:, 2)) = inf;
end
[solver_assignments, ~, ~] = matchpairs( ...
    solver_cost_matrix, GATE_THRESHOLD_T2TF + 1);
assignments = [forced_assignments; solver_assignments];
assignment_entry_indices = [forced_entry_indices; ...
    zeros(size(solver_assignments, 1), 1)];
assignment_methods = [repmat({'confirmed_direct'}, ...
    size(forced_assignments, 1), 1); ...
    repmat({'hungarian'}, size(solver_assignments, 1), 1)];
end
unassoc_gr = setdiff((1:n_gr)', assignments(:, 1), 'stable');
unassoc_plat = setdiff((1:n_hist)', assignments(:, 2), 'stable'); %#ok<NASGU>

% 构建匹配对快速查找表: ((station_id, station_track_id) → platform_id)
matched_station_ids = zeros(1, size(assignments, 1));
matched_station_track_ids = zeros(1, size(assignments, 1));
matched_plat_ids = zeros(1, size(assignments, 1));
for a = 1:size(assignments, 1)
    matched_station_ids(a) = packet_station_ids(assignments(a, 1));
    matched_station_track_ids(a) = ...
        packet.tracks(assignments(a, 1)).id;
    matched_plat_ids(a) = hist_tracks(assignments(a, 2)).id;
end

% =========================================================================
% STEP 4A: 结算命中 (Hits) — 推true + 属性缝合 + OOSM融合
% =========================================================================
for a = 1:size(assignments, 1)
    gr_idx   = assignments(a, 1);
    plat_idx = assignments(a, 2);

    unpacked = unpacked_array(gr_idx);
    msg      = packet.tracks(gr_idx);
    gr_true_id   = msg.target_id_true;
    platform_id  = hist_tracks(plat_idx).id;
    best_d2      = distance_matrix(gr_idx, plat_idx);
    position_gap_m = norm(unpacked.pos_ecef(:) - ...
        platform_assoc_states(1:3, plat_idx));

    % --- 上帝探针离线评估 (仅统计, 绝不参与关联逻辑) ---
    if gr_true_id > 0
        is_expected = false;
        expected_platform_id = -1;
        for ht_idx = 1:n_hist
            if isfield(hist_tracks(ht_idx), 'target_id_true') && ...
               hist_tracks(ht_idx).target_id_true == gr_true_id
                is_expected = true;
                expected_platform_id = hist_tracks(ht_idx).id;
                eval_expected = eval_expected + 1;
                break;
            end
        end

        if isfield(hist_tracks(plat_idx), 'target_id_true')
            platform_true_id = hist_tracks(plat_idx).target_id_true;
        else
            platform_true_id = -1;
        end

        if platform_true_id == gr_true_id
            eval_correct = eval_correct + 1;

            micro_event = t2tf_micro_event_template();
            micro_event.time        = current_time;
            micro_event.arrival_time = current_time;
            micro_event.sample_time = sample_time;
            micro_event.packet_sequence = packet_sequence_number;
            micro_event.true_id     = gr_true_id;
            micro_event.station_id  = unpacked.station_id;
            micro_event.ground_id   = msg.id;
            micro_event.station_track_id = msg.id;
            micro_event.platform_id = platform_id;
            micro_event.blind_track_id = -1;
            micro_event.association_stage = 'platform';
            micro_event.assignment_method = assignment_methods{a};
            micro_event.d2          = best_d2;
            micro_event.status      = 'correct';
            micro_event.platform_true_id = platform_true_id;
            micro_event.expected_platform_present = is_expected;
            micro_event.expected_platform_id = expected_platform_id;
            micro_event.source      = unpacked.source;
            micro_event.rcs         = unpacked.rcs;
            micro_event.type_code   = unpacked.type_code;
            micro_event.friendfoe   = unpacked.friendfoe;
            micro_event.military    = unpacked.military;
            micro_event.ground_pos_ecef  = unpacked.pos_ecef;
            micro_event.platform_assoc_pos_ecef = ...
                platform_assoc_states(1:3, plat_idx)';
            micro_event.platform_assoc_vel_ecef = ...
                platform_assoc_states(4:6, plat_idx)';
            micro_event.platform_state_time = platform_state_times(plat_idx);
            micro_event.window_str       = '';
            micro_events(end+1)     = micro_event;
        elseif platform_true_id > 0
            eval_false = eval_false + 1;

            micro_event = t2tf_micro_event_template();
            micro_event.time        = current_time;
            micro_event.arrival_time = current_time;
            micro_event.sample_time = sample_time;
            micro_event.packet_sequence = packet_sequence_number;
            micro_event.true_id     = gr_true_id;
            micro_event.station_id  = unpacked.station_id;
            micro_event.ground_id   = msg.id;
            micro_event.station_track_id = msg.id;
            micro_event.platform_id = platform_id;
            micro_event.blind_track_id = -1;
            micro_event.association_stage = 'platform';
            micro_event.assignment_method = assignment_methods{a};
            micro_event.d2          = best_d2;
            micro_event.status      = 'false_alarm';
            micro_event.platform_true_id = platform_true_id;
            micro_event.expected_platform_present = is_expected;
            micro_event.expected_platform_id = expected_platform_id;
            micro_event.source      = unpacked.source;
            micro_event.rcs         = unpacked.rcs;
            micro_event.type_code   = unpacked.type_code;
            micro_event.friendfoe   = unpacked.friendfoe;
            micro_event.military    = unpacked.military;
            micro_event.ground_pos_ecef  = unpacked.pos_ecef;
            micro_event.platform_assoc_pos_ecef = ...
                platform_assoc_states(1:3, plat_idx)';
            micro_event.platform_assoc_vel_ecef = ...
                platform_assoc_states(4:6, plat_idx)';
            micro_event.platform_state_time = platform_state_times(plat_idx);
            micro_event.window_str       = '';
            micro_events(end+1)     = micro_event;
        end
        % platform_true_id == -1 → 真值缺失, 静默跳过
    end

    if weighted_mode, continue; end % 候选/正式账本已在竞争事务中结算
    % --- 更新 t2tf_db 滑窗: 推入 true ---
    t2tf_db = find_or_create_t2tf_entry(t2tf_db, platform_id, msg.id, ...
        unpacked.station_id, current_time, sample_time, T2TF_WINDOW_N);
    for e = 1:length(t2tf_db)
        if t2tf_db(e).platform_id == platform_id && ...
                t2tf_db(e).station_id == unpacked.station_id && ...
                t2tf_db(e).station_track_id == msg.id
            t2tf_db(e).last_update_time = current_time;
            t2tf_db(e).station_id = unpacked.station_id;
            t2tf_db(e).last_sample_time = sample_time;
            t2tf_db(e).association_count = ...
                t2tf_db(e).association_count + 1;
            % 仅通过本帧软门限的关系才刷新“最近有效”证据。suspect直分配
            % 是为抑制单帧抖动保留的一帧迟滞，不能把异常帧伪装成健康命中。
            is_suspect_direct = assignment_entry_indices(a) > 0 && ...
                strcmp(t2tf_db(e).health_state, 'suspect');
            if ~is_suspect_direct
                t2tf_db(e).health_state = 'tentative';
                t2tf_db(e).consecutive_validation_failures = 0;
                t2tf_db(e).last_validation_time = current_time;
                t2tf_db(e).last_valid_time = current_time;
                t2tf_db(e).last_validation_d2 = best_d2;
                t2tf_db(e).last_position_gap_m = position_gap_m;
            end
            t2tf_db(e).window(t2tf_db(e).window_ptr) = true;
            t2tf_db(e).window_ptr = mod(t2tf_db(e).window_ptr, T2TF_WINDOW_N) + 1;

            if sum(t2tf_db(e).window) >= T2TF_WINDOW_M
                t2tf_db(e).confirmed = true;
                if ~is_suspect_direct
                    t2tf_db(e).health_state = 'confirmed';
                end
                % 阶段D强制“同站一对一、跨站多对一”。一旦本假设成为
                % 当前胜者，立即降级同一站内与其冲突的确认假设；不同站
                % 对同一platform_id的确认条目不属于冲突，必须保留。
                t2tf_db = demote_conflicting_platform_associations( ...
                    t2tf_db, e, current_time);
            end
            break;
        end
    end
end

% =========================================================================
% STEP 4B: 结算未匹配地面航迹 — 上帝探针 rejected 埋点
% =========================================================================
for u = 1:length(unassoc_gr)
    gr_idx = unassoc_gr(u);
    msg = packet.tracks(gr_idx);
    unpacked = unpacked_array(gr_idx);
    gr_true_id = msg.target_id_true;

    if gr_true_id > 0
        is_expected = false;
        expected_platform_id = -1;
        for ht_idx = 1:n_hist
            if isfield(hist_tracks(ht_idx), 'target_id_true') && ...
               hist_tracks(ht_idx).target_id_true == gr_true_id
                is_expected = true;
                expected_platform_id = hist_tracks(ht_idx).id;
                eval_expected = eval_expected + 1;
                break;
            end
        end

        if is_expected
            eval_rejected = eval_rejected + 1;
        end

        % 阶段G对所有具有真值探针的未分配站级成员记录事件，而不再静默
        % 无论平台库中是否存在同真值目标，都保留本次未分配事件。
        % expected_platform_present明确区分“应关联而被拒绝”和“正确拒绝”；
        % 该真值探针只用于离线评估，绝不反馈在线门限或账本。
        min_d2 = min(cost_matrix(gr_idx, :));
        micro_event = t2tf_micro_event_template();
        micro_event.time        = current_time;
        micro_event.arrival_time = current_time;
        micro_event.sample_time = sample_time;
        micro_event.packet_sequence = packet_sequence_number;
        micro_event.true_id     = gr_true_id;
        micro_event.station_id  = unpacked.station_id;
        micro_event.ground_id   = msg.id;
        micro_event.station_track_id = msg.id;
        micro_event.platform_id = -1;
        micro_event.blind_track_id = -1;
        micro_event.association_stage = 'platform';
        micro_event.assignment_method = 'unassigned';
        micro_event.d2          = min_d2;
        micro_event.status      = 'rejected';
        micro_event.platform_true_id = -1;
        micro_event.expected_platform_present = is_expected;
        micro_event.expected_platform_id = expected_platform_id;
        micro_event.source      = unpacked.source;
        micro_event.rcs         = unpacked.rcs;
        micro_event.type_code   = unpacked.type_code;
        micro_event.friendfoe   = unpacked.friendfoe;
        micro_event.military    = unpacked.military;
        micro_event.ground_pos_ecef  = unpacked.pos_ecef;
        micro_event.window_str       = '';
        micro_events(end+1)     = micro_event;
    end
end

% =========================================================================
% STEP 4C: 全局罚机制 — 数据包内地面航迹未匹配到历史配对平台则推false
% =========================================================================
% 修复"状态机冻结Bug": 地面航迹G从上帧的平台A切换到本帧的平台B时,
% (A,G)条目必须被罚false; 否则G换回A瞬间绕过M/N校验直接confirmed。
if ~weighted_mode
for e = 1:length(t2tf_db)
    entry_station_id = t2tf_db(e).station_id;
    entry_station_track_id = t2tf_db(e).station_track_id;
    member_in_packet = any( ...
        packet_station_ids == entry_station_id & ...
        packet_station_track_ids == entry_station_track_id);
    if ~member_in_packet
        continue;  % 不在本数据包内, 不罚
    end

    plat_id = t2tf_db(e).platform_id;

    % 检查复合成员与plat_id是否在本帧匈牙利结果中
    pair_matched = false;
    for k = 1:length(matched_station_track_ids)
        if matched_station_ids(k) == entry_station_id && ...
                matched_station_track_ids(k) == entry_station_track_id && ...
                matched_plat_ids(k) == plat_id
            pair_matched = true;
            break;
        end
    end

    if ~pair_matched
        % 在数据包中但未匹配给该历史平台 → 罚false
        t2tf_db(e).last_update_time = current_time;
        t2tf_db(e).window(t2tf_db(e).window_ptr) = false;
        t2tf_db(e).window_ptr = mod(t2tf_db(e).window_ptr, T2TF_WINDOW_N) + 1;

        % ★ 状态机降级闭环: 滑窗不满足M时强制降级confirmed
        if sum(t2tf_db(e).window) < T2TF_WINDOW_M
            t2tf_db(e).confirmed = false;
            if ~strcmp(t2tf_db(e).health_state, 'broken')
                t2tf_db(e).health_state = 'tentative';
                t2tf_db(e).consecutive_validation_failures = 0;
            end
        end
    end
end

end % legacy M/N降级仅用于旧直分配模式

% =========================================================================
% STEP 4D: 为所有微观埋点事件回填滑窗状态字符串 (所有t2tf_db更新完成后)
% =========================================================================
for m = 1:length(micro_events)
    curr_station = micro_events(m).station_id;
    curr_gr   = micro_events(m).ground_id;
    curr_plat = micro_events(m).platform_id;
    win_str   = '[无记录]';
    window_hits = 0;
    association_confirmed = false;
    effective_platform_id = -1;
    effective_platform_true_id = -1;
    selected_entry_index = [];

    same_member = find([t2tf_db.station_id] == curr_station & ...
        [t2tf_db.station_track_id] == curr_gr);
    if curr_plat > 0
        selected_entry_index = same_member( ...
            [t2tf_db(same_member).platform_id] == curr_plat);
        if ~isempty(selected_entry_index)
            selected_entry_index = selected_entry_index(1);
        end
    elseif ~isempty(same_member)
        % 未分配事件本身没有platform_id，但历史2/3窗口可能仍维持一个生效
        % 绑定。优先选择confirmed条目；异常存在多个时按最近更新时间确定，
        % 仅用于离线解释，不反向改写在线账本。
        confirmed_member = same_member([t2tf_db(same_member).confirmed]);
        if isempty(confirmed_member)
            candidates = same_member;
        else
            candidates = confirmed_member;
        end
        [~, newest] = max([t2tf_db(candidates).last_update_time]);
        selected_entry_index = candidates(newest);
    end

    if weighted_mode
        active_member = same_member([t2tf_db(same_member).confirmed]);
        if ~isempty(active_member), selected_entry_index=active_member(1); end
    end
    if ~isempty(selected_entry_index)
        entry = t2tf_db(selected_entry_index);
        w = entry.window;
        window_hits = sum(w);
        win_str = format_association_window(w);
        association_confirmed = logical(entry.confirmed);
        micro_events(m).relation_health_state = entry.health_state;
        micro_events(m).direct_validation_failures = ...
            entry.consecutive_validation_failures;
        micro_events(m).last_direct_validation_d2 = ...
            entry.last_validation_d2;
        micro_events(m).last_direct_position_gap_m = ...
            entry.last_position_gap_m;
        micro_events(m).direct_break_reason = entry.last_break_reason;
        micro_events(m).direct_break_count = entry.direct_break_count;
        if association_confirmed
            effective_platform_id = entry.platform_id;
            platform_match = find([hist_tracks.id] == effective_platform_id, ...
                1, 'first');
            if ~isempty(platform_match) && ...
                    isfield(hist_tracks(platform_match), 'target_id_true')
                effective_platform_true_id = ...
                    hist_tracks(platform_match).target_id_true;
            elseif curr_plat == effective_platform_id
                effective_platform_true_id = ...
                    micro_events(m).platform_true_id;
            end
        end
    end
    micro_events(m).window_str = win_str;
    micro_events(m).window_hits = window_hits;
    micro_events(m).association_confirmed = association_confirmed;
    micro_events(m).effective_platform_id = effective_platform_id;
    micro_events(m).effective_platform_true_id = effective_platform_true_id;
    micro_events(m).effective_association_confirmed = ...
        association_confirmed;
    micro_events(m).algorithm_mode=platform_assoc_options.assignment_mode;
    ep=find([hist_tracks.id]==effective_platform_id,1);
    if association_confirmed && ~isempty(ep)
        micro_events(m).effective_platform_assoc_pos_ecef=platform_assoc_states(1:3,ep)';
        micro_events(m).effective_platform_assoc_vel_ecef=platform_assoc_states(4:6,ep)';
        micro_events(m).effective_platform_state_time=sample_time;
        if ~isempty(selected_entry_index)
            micro_events(m).confirmation_reason=t2tf_db(selected_entry_index).confirmation_reason;
            micro_events(m).relation_epoch=t2tf_db(selected_entry_index).relation_epoch;
        end
    end
    if weighted_mode
        row=find(packet_station_track_ids==curr_gr,1);
        micro_events(m).incumbent_platform_id=competition_diagnostic.incumbent_platform_id(row);
        micro_events(m).incumbent_raw_d2=competition_diagnostic.incumbent_raw_d2(row);
        micro_events(m).incumbent_weighted_cost=competition_diagnostic.incumbent_weighted_cost(row);
        micro_events(m).incumbent_weight=competition_diagnostic.incumbent_weight(row);
        micro_events(m).incumbent_healthy_age_s=competition_diagnostic.incumbent_healthy_age_s(row);
        micro_events(m).incumbent_healthy_samples=competition_diagnostic.incumbent_healthy_samples(row);
        micro_events(m).switch_resolve_count=competition_diagnostic.resolve_count;
        micro_events(m).establishment_reason=competition_diagnostic.establishment_reasons{row};
        micro_events(m).switch_required_count=platform_assoc_options.switch_confirm_count;
        col=find([hist_tracks.id]==curr_plat,1);
        if ~isempty(col)
            micro_events(m).proposal_weighted_cost=competition_diagnostic.proposal_cost(row);
        end
        micro_events(m).effective_support_kind='normal';
        if association_confirmed && strcmp(micro_events(m).relation_health_state,'suspect')
            micro_events(m).effective_support_kind='soft_grace';
        elseif association_confirmed && isempty(ep)
            micro_events(m).effective_support_kind='missing_state_hold';
        elseif association_confirmed && curr_plat~=effective_platform_id
            micro_events(m).effective_support_kind='competitive_hold';
        end
        for cg=1:numel(competition_diagnostic.groups)
            group=competition_diagnostic.groups(cg);
            if any(group.new_pairs(:,1)==curr_gr) || ...
                any(group.old_pairs(:,1)==curr_gr)
                micro_events(m).switch_group_id=group.key;
                micro_events(m).switch_streak=group.streak;
                micro_events(m).switch_action=group.action;
                micro_events(m).switch_reason=group.reason;
                micro_events(m).switch_kind=group.kind;
                micro_events(m).switch_required_count=group.required_count;
                micro_events(m).replacement_platform_id=group.replacement_platform_id;
                micro_events(m).replacement_old_ground_id=group.replacement_old_ground_id;
                micro_events(m).replacement_new_ground_id=group.replacement_new_ground_id;
                micro_events(m).replacement_old_cost=group.replacement_old_cost;
                micro_events(m).replacement_new_cost=group.replacement_new_cost;
                micro_events(m).replacement_gain=group.replacement_gain;
                micro_events(m).switch_required_gain=group.required_gain;
                micro_events(m).group_old_cost=group.old_cost;
                micro_events(m).group_new_cost=group.new_cost;
                break;
            end
        end
    end
    micro_events(m).decision_outcome = classify_t2ta_decision_outcome( ...
        micro_events(m));
end

% =========================================================================
% ★ 性能统计埋点：停止秒表并计算算法净耗时 (毫秒)
% =========================================================================
algo_time_ms = toc(algo_timer_start) * 1000;

% --- 汇总本帧统计结果并返回 ---
eval_stat = struct('time', current_time, ...
                   'arrival_time', current_time, ...
                   'sample_time', sample_time, ...
                   'station_id', resolve_packet_station_id(packet, packet.tracks(1)), ...
                   'packet_sequence', packet_sequence_number, ...
                   'track_count', n_gr, ...
                   'direct_assignment_count', size(forced_assignments, 1), ...
                   'direct_revalidation_count', ...
                       direct_revalidation_summary.checked_count, ...
                   'direct_suspect_count', ...
                       direct_revalidation_summary.suspect_count, ...
                   'direct_break_count', ...
                       direct_revalidation_summary.break_count, ...
                   'direct_hard_break_count', ...
                       direct_revalidation_summary.hard_break_count, ...
                   'direct_soft_break_count', ...
                       direct_revalidation_summary.soft_break_count, ...
                   'hungarian_assignment_count', size(solver_assignments, 1), ...
                   'confirmed_count', sum([t2tf_db.confirmed] & ...
                       [t2tf_db.station_id] == packet_station_ids(1)), ...
                   'expected', eval_expected, ...
                   'correct', eval_correct, ...
                   'rejected', eval_rejected, ...
                   'false_alarm', eval_false, ...
                   'algo_time_ms', algo_time_ms, ...
                   'algorithm_mode', platform_assoc_options.assignment_mode, ...
                   'competition_diagnostic', competition_diagnostic);
end

function sequence_number = resolve_packet_sequence_number(packet)
% RESOLVE_PACKET_SEQUENCE_NUMBER 读取并校验本站独立数据链报文序号。
%
% 输入：
%   packet          - 待消费的数据链报文。
%
% 输出：
%   sequence_number - 非负整数。schema v3及以上正式报文必须提供合法字段；缺少
%                     schema_version的旧兼容报文允许返回0表示“序号未知”。
%
% 设计原因：
%   序号用于接收缓存拒绝重复/旧序状态，同时不同雷达站的序号池彼此独立，
%   因此本函数只验证数值合法性，不试图建立跨站全局序号。
is_formal_v3 = isfield(packet, 'schema_version') && ...
    isnumeric(packet.schema_version) && isscalar(packet.schema_version) && ...
    isfinite(packet.schema_version) && packet.schema_version >= 3;
if isfield(packet, 'sequence_number') && ...
        isnumeric(packet.sequence_number) && ...
        isscalar(packet.sequence_number) && ...
        isfinite(packet.sequence_number) && packet.sequence_number >= 0 && ...
        abs(packet.sequence_number - round(packet.sequence_number)) < 1e-9
    sequence_number = round(double(packet.sequence_number));
    return;
end
if is_formal_v3
    error('run_system_fusion:InvalidPacketSequence', ...
        'schema v3及以上数据链报文缺少合法的本站序列号。');
end
sequence_number = 0;
end

function station_id = resolve_packet_station_id(packet, track_message)
% RESOLVE_PACKET_STATION_ID 解析一条报文目标所属的唯一雷达站编号。
%
% 输入：
%   packet        - 当前数据链报文；阶段C正式格式在报文头提供station_id；
%   track_message - 当前目标字段；旧阶段B聚合报文可能在目标内携带station_id。
%
% 输出：
%   station_id    - 合法正整数雷达站编号。
%
% 正式与兼容规则：
%   1. schema v3及以上以packet.station_id为权威来源，目标内不再重复站号；
%   2. 若热更新前旧报文没有正式报文头，可暂时读取目标内station_id；
%   3. 两处都存在时必须一致，冲突说明报文身份损坏，直接报错；
%   4. 不从source字符串、数组下标或target_id_true猜测站号。
header_valid = isfield(packet, 'station_id') && ...
    is_valid_ground_station_id(packet.station_id);
track_valid = isfield(track_message, 'station_id') && ...
    is_valid_ground_station_id(track_message.station_id);
is_formal_v3 = isfield(packet, 'schema_version') && ...
    isnumeric(packet.schema_version) && isscalar(packet.schema_version) && ...
    isfinite(packet.schema_version) && packet.schema_version >= 3;

if header_valid && track_valid && ...
        round(double(packet.station_id)) ~= ...
        round(double(track_message.station_id))
    error('run_system_fusion:ConflictingPacketStationId', ...
        '报文头站号与目标内兼容站号不一致。');
end
if header_valid
    station_id = round(double(packet.station_id));
    return;
end
if is_formal_v3
    error('run_system_fusion:InvalidPacketStationId', ...
        'schema v3及以上数据链报文缺少合法的报文头station_id。');
end
if track_valid
    station_id = round(double(track_message.station_id));
    return;
end
error('run_system_fusion:UnknownPacketStationId', ...
    '数据链报文无法确定目标所属雷达站。');
end

function [t2tf_db, summary] = revalidate_confirmed_t2tf_associations( ...
        t2tf_db, ground_tracks, platform_tracks, ground_station_ids, ...
        unpacked_tracks, platform_assoc_states, distance_matrix, ...
        current_time, options)
% REVALIDATE_CONFIRMED_T2TF_ASSOCIATIONS 复核并按迟滞规则打破异常确认直分配。
%
% 职责：
%   在确认关系进入强制分配列表之前，逐条复核当前单站报文中仍可找到两端ID的
%   已确认关系。正常关系继续保持；首次软门限异常进入suspect并只容忍一帧；
%   连续软异常或任一硬异常立即解除confirmed、清空原M/N窗口，并释放双方参加
%   当前帧Hungarian。该函数只处理“确认后的失效”，不改变首次候选门限、
%   M/N=2/3确认逻辑、最优/次优竞争或跨站一致性。
%
% 输入：
%   t2tf_db             - 平台关联账本；唯一键为(station_id,
%                         station_track_id, platform_id)；
%   ground_tracks       - 当前单站报文航迹数组；id为本站批号；
%   platform_tracks     - 报文物理采样时刻对应的平台历史航迹；
%   ground_station_ids  - 与ground_tracks同序的雷达站编号；
%   unpacked_tracks     - 与ground_tracks同序的ECEF解包状态，位置单位m；
%   platform_assoc_states
%                       - 6×N平台预测状态矩阵，前三维为ECEF位置(m)；
%   distance_matrix     - 地面行×平台列的6维马氏距离平方矩阵；
%   current_time        - 当前报文到达/结算时刻，单位s；
%   options             - 已归一化platform_assoc配置，必须含软复核门限、
%                         硬马氏门限、硬位置门限和连续软异常次数。
%
% 输出：
%   t2tf_db             - 已更新健康状态、诊断值及必要降级的关联账本；
%   summary             - 本包复核计数：checked/suspect/break/hard/soft。
%
% 状态与异常边界：
%   - d2或位置差非有限时按硬异常处理，避免数值异常继续锁定关系；
%   - 两端ID任一不在当前报文/历史快照时不在本函数猜测，仍由既有全局罚和
%     生命周期机制处理；
%   - 硬条件优先于软条件，因此即使d2偶然偏小，绝对位置差越过硬门限仍会
%     立即打破，防止膨胀协方差掩盖数十千米错联；
%   - 打破只作用于当前复合身份关系，不跨雷达站连带降级。
summary = struct('checked_count', 0, 'suspect_count', 0, ...
    'break_count', 0, 'hard_break_count', 0, ...
    'soft_break_count', 0);
if isempty(t2tf_db) || isempty(ground_tracks) || isempty(platform_tracks)
    return;
end
if numel(ground_station_ids) ~= numel(ground_tracks) || ...
        numel(unpacked_tracks) ~= numel(ground_tracks)
    error('run_system_fusion:DirectRevalidationIdentitySizeMismatch', ...
        '确认直分配复核的地面航迹、站号和解包状态数量不一致。');
end

required_options = {'direct_recheck_gate_6d', ...
    'direct_hard_break_gate_6d', 'direct_hard_break_position_m', ...
    'direct_soft_failure_limit'};
if ~isstruct(options) || ~all(isfield(options, required_options))
    error('run_system_fusion:MissingDirectRevalidationOptions', ...
        'platform_assoc缺少确认直分配复核状态机配置。');
end

ground_ids = [ground_tracks.id];
platform_ids = [platform_tracks.id];
confirmed_indices = find([t2tf_db.confirmed]);
for entry_index = confirmed_indices
    ground_index = find(ground_station_ids == ...
        t2tf_db(entry_index).station_id & ground_ids == ...
        t2tf_db(entry_index).station_track_id, 1, 'first');
    platform_index = find(platform_ids == ...
        t2tf_db(entry_index).platform_id, 1, 'first');
    if isempty(ground_index) || isempty(platform_index)
        continue;
    end

    d2 = distance_matrix(ground_index, platform_index);
    position_gap_m = norm(unpacked_tracks(ground_index).pos_ecef(:) - ...
        platform_assoc_states(1:3, platform_index));
    summary.checked_count = summary.checked_count + 1;
    t2tf_db(entry_index).last_validation_time = current_time;
    t2tf_db(entry_index).last_validation_d2 = d2;
    t2tf_db(entry_index).last_position_gap_m = position_gap_m;

    hard_failure = ~isfinite(d2) || ~isfinite(position_gap_m) || ...
        d2 > options.direct_hard_break_gate_6d || ...
        position_gap_m > options.direct_hard_break_position_m;
    if hard_failure
        t2tf_db(entry_index).consecutive_validation_failures = ...
            t2tf_db(entry_index).consecutive_validation_failures + 1;
        if ~isfinite(d2) || ~isfinite(position_gap_m)
            break_reason = 'nonfinite_revalidation';
        elseif position_gap_m > options.direct_hard_break_position_m
            break_reason = 'position_hard_limit';
        else
            break_reason = 'mahalanobis_hard_limit';
        end
        t2tf_db = break_confirmed_t2tf_relation( ...
            t2tf_db, entry_index, current_time, break_reason);
        summary.break_count = summary.break_count + 1;
        summary.hard_break_count = summary.hard_break_count + 1;
        continue;
    end

    if d2 <= options.direct_recheck_gate_6d
        t2tf_db(entry_index).health_state = 'confirmed';
        t2tf_db(entry_index).consecutive_validation_failures = 0;
        t2tf_db(entry_index).last_valid_time = current_time;
        continue;
    end

    t2tf_db(entry_index).consecutive_validation_failures = ...
        t2tf_db(entry_index).consecutive_validation_failures + 1;
    if t2tf_db(entry_index).consecutive_validation_failures >= ...
            options.direct_soft_failure_limit
        t2tf_db = break_confirmed_t2tf_relation(t2tf_db, entry_index, ...
            current_time, 'soft_gate_consecutive');
        summary.break_count = summary.break_count + 1;
        summary.soft_break_count = summary.soft_break_count + 1;
    else
        % 首次软异常仍保留一帧直分配，但不刷新last_valid_time。下一份本站
        % 报文若仍异常，将在进入分配器前打破，不会被本帧命中反向清零。
        t2tf_db(entry_index).health_state = 'suspect';
        summary.suspect_count = summary.suspect_count + 1;
    end
end
end

function t2tf_db = break_confirmed_t2tf_relation( ...
        t2tf_db, entry_index, current_time, reason)
% BREAK_CONFIRMED_T2TF_RELATION 原子化解除一条异常平台确认关系。
%
% 输入：
%   t2tf_db      - 平台关联账本；
%   entry_index  - 待解除条目的有效数组下标；
%   current_time - 主动打破发生时刻，单位s；
%   reason       - 稳定的字符原因码，用于运行诊断和离线复盘。
%
% 输出：
%   t2tf_db      - 指定条目已置broken、confirmed=false且原M/N窗口已清空的
%                  账本；其他站、其他批号和其他平台关系完全不变。
%
% 关键约束：
%   本函数不删除账本条目，使后续诊断仍能解释打破原因；若同一组合日后重新
%   进入波门，必须由普通Hungarian重新向清空窗口累积M/N证据。
if isempty(t2tf_db) || ~isscalar(entry_index) || ...
        entry_index < 1 || entry_index > numel(t2tf_db) || ...
        entry_index ~= round(entry_index)
    error('run_system_fusion:InvalidDirectBreakEntryIndex', ...
        '确认直分配打破函数收到非法账本下标。');
end
if ~(ischar(reason) && ~isempty(reason))
    error('run_system_fusion:InvalidDirectBreakReason', ...
        '确认直分配打破原因必须是非空字符向量。');
end
t2tf_db(entry_index).confirmed = false;
t2tf_db(entry_index).window(:) = false;
t2tf_db(entry_index).window_ptr = 1;
t2tf_db(entry_index).health_state = 'broken';
t2tf_db(entry_index).last_update_time = current_time;
t2tf_db(entry_index).last_break_time = current_time;
t2tf_db(entry_index).last_break_reason = reason;
t2tf_db(entry_index).direct_break_count = ...
    t2tf_db(entry_index).direct_break_count + 1;
end

function [assignments, entry_indices] = confirmed_t2tf_assignments( ...
        t2tf_db, ground_tracks, platform_tracks, ground_station_ids)
% CONFIRMED_T2TF_ASSIGNMENTS 将有效的复合身份确认绑定转换为直分配。
%
% 输入：
%   t2tf_db        - 平台关联账本，地面侧身份为(station_id,
%                    station_track_id)；
%   ground_tracks  - 当前单站报文中的地面数据链航迹；
%   platform_tracks- 物理采样时刻对应的平台历史航迹。
%   ground_station_ids
%                  - 1×N与ground_tracks同序的发送站号。阶段C正式报文把
%                    station_id放在报文头，因此本函数不再要求目标内重复站号。
%
% 输出：
%   assignments    - K×2索引矩阵，[地面报文行, 平台历史航迹行]。
%   entry_indices  - K×1账本下标，与assignments逐行对应，供命中结算保留
%                    suspect迟滞状态而不把该异常帧误记为健康复核。
%
% 规则：
%   本函数只接收已由REVALIDATE_CONFIRMED_T2TF_ASSOCIATIONS复核后仍保持
%   confirmed的关系。健康和首帧suspect关系只要两端仍存在即可直分配；
%   broken关系已在调用前降级，不会占用地面行或平台列。
%   若异常历史状态中残留冲突，优先采用最近更新的记录，同时维持本数据包内
%   一条地面报告和一条平台航迹最多被直分配一次。阶段C后每份正式报文只含
%   一个站，所以platform_claimed只实施“同站一对一”；其他站的报文会独立调用
%   本函数，因而可以合法直分配给同一platform_id。
assignments = zeros(0, 2);
entry_indices = zeros(0, 1);
if isempty(t2tf_db) || isempty(ground_tracks) || isempty(platform_tracks)
    return;
end
if numel(ground_station_ids) ~= numel(ground_tracks)
    error('run_system_fusion:GroundIdentitySizeMismatch', ...
        '地面报文航迹数量与站号身份向量长度不一致。');
end
confirmed_index = find([t2tf_db.confirmed]);
if isempty(confirmed_index)
    return;
end

% 若历史状态中意外残留冲突绑定，优先采用最近更新的一对，其他条目
% 留给后续全局罚机制降级，避免同一局部航迹被直接分给两条系统航迹。
[~, order] = sort([t2tf_db(confirmed_index).last_update_time], 'descend');
confirmed_index = confirmed_index(order);
ground_station_track_id = [ground_tracks.id];
platform_id = [platform_tracks.id];
ground_claimed = false(1, numel(ground_tracks));
platform_claimed = false(1, numel(platform_tracks));
for entry_index = confirmed_index
    ground_index = find(ground_station_ids == ...
        t2tf_db(entry_index).station_id & ...
        ground_station_track_id == ...
        t2tf_db(entry_index).station_track_id, 1, 'first');
    platform_index = find(platform_id == ...
        t2tf_db(entry_index).platform_id, 1, 'first');
    if isempty(ground_index) || isempty(platform_index) || ...
            ground_claimed(ground_index) || ...
            platform_claimed(platform_index)
        continue;
    end
    assignments(end + 1, :) = [ground_index, platform_index]; %#ok<AGROW>
    entry_indices(end + 1, 1) = entry_index; %#ok<AGROW>
    ground_claimed(ground_index) = true;
    platform_claimed(platform_index) = true;
end
end

function window_string = format_association_window(window)
% FORMAT_ASSOCIATION_WINDOW 将任意长度逻辑M/N窗口格式化为兼容显示字符串。
%
% 输入：
%   window        - 1×N或N×1逻辑/数值向量；非零表示本窗位命中。
%
% 输出：
%   window_string - 形如'[✅ ❌ ✅]'的字符向量。空窗口返回'[]'。
%
% 兼容原因：
%   现有T2TA_Correct_associationate_rate.m通过统计'✅'字符个数解析
%   历史日志。阶段D将N改为可配置后，仍保持相同字符语义，但不再硬编码
%   三个窗位。该字符串只用于旧界面显示；新分析应优先读取window_hits和
%   association_confirmed精确数值字段。
if isempty(window)
    window_string = '[]';
    return;
end
symbols = repmat({'❌'}, 1, numel(window));
symbols(logical(window(:)')) = {'✅'};
window_string = ['[', strjoin(symbols, ' '), ']'];
end

% =========================================================================
% 局部辅助函数 11: 查找或创建 t2tf_db 条目 [模块五]
% =========================================================================
function t2tf_db = find_or_create_t2tf_entry( ...
    t2tf_db, platform_id, station_track_id, ...
    station_id, current_time, sample_time, window_n)
% FIND_OR_CREATE_T2TF_ENTRY 查找或创建复合地面身份的平台关联假设。
%
% 输入：
%   t2tf_db         - 当前平台关联账本；
%   platform_id     - 平台航迹ID；
%   station_track_id- 目标在发送雷达站航迹库中的批号；
%   station_id      - 发送雷达站编号；
%   current_time    - 报文到达/处理时刻(s)；
%   sample_time     - 报文物理采样时刻(s)。
%   window_n        - 平台关联M/N窗口长度N，必须是正整数。
%
% 输出：
%   t2tf_db         - 已保证存在指定三元身份条目的关联账本。
%
% 唯一键：
%   (platform_id, station_id, station_track_id)。不同雷达站允许具有相同的
%   station_track_id，也允许在后续阶段D同时关联同一个platform_id，因此
%   任何查找都不能省略station_id。
%
% 异常行为：
%   window_n非正整数时直接报错。滑窗长度是关联状态schema的一部分，
%   不允许静默回退到历史硬编码3，以免配置值与实际账本窗口不一致。
if ~isnumeric(window_n) || ~isscalar(window_n) || ...
        ~isfinite(window_n) || window_n < 1 || ...
        abs(window_n - round(window_n)) > 1e-9
    error('run_system_fusion:InvalidPlatformAssociationWindow', ...
        '平台关联账本的window_n必须是正整数。');
end
window_n = round(window_n);

% 查找已有条目
for i = 1:length(t2tf_db)
    if t2tf_db(i).platform_id == platform_id && ...
            t2tf_db(i).station_id == station_id && ...
            t2tf_db(i).station_track_id == station_track_id
        return;
    end
end

% 按正式模板字段顺序创建条目，保证空账本和非空账本结构完全一致。
new_entry = struct( ...
    'station_id', station_id, ...
    'station_track_id', station_track_id, ...
    'platform_id', platform_id, ...
    'window', false(1, window_n), ...
    'window_ptr', 1, ...
    'confirmed', false, ...
    'last_update_time', current_time, ...
    'last_sample_time', sample_time, ...
    'association_count', 0, ...
    'health_state', 'tentative', ...
    'consecutive_validation_failures', 0, ...
    'last_validation_time', NaN, ...
    'last_valid_time', NaN, ...
    'last_validation_d2', NaN, ...
    'last_position_gap_m', NaN, ...
    'last_break_time', NaN, ...
    'last_break_reason', '', ...
    'direct_break_count', 0, 'relation_epoch', 0, 'confirmation_reason', '');

if isempty(t2tf_db)
    t2tf_db = new_entry;
else
    t2tf_db(end+1) = new_entry;
end
end

% =========================================================================
% 局部辅助函数 12: 平台关联冲突降级 [多链路阶段D]
% =========================================================================
function t2tf_db = demote_conflicting_platform_associations( ...
    t2tf_db, winner_index, current_time)
% DEMOTE_CONFLICTING_PLATFORM_ASSOCIATIONS 强制同站一对一关联不变式。
%
% 职责：
%   当某条账本假设通过M/N确认或继续维持确认时，立即找出与它在
%   “同一雷达站”范围内不可同时成立的其他假设，并将冲突假设的
%   confirmed和M/N窗口复位。这防止历史脏状态在输出投影中造成同站重复绑定。
%
% 输入：
%   t2tf_db      - 平台—数据链关联账本；
%   winner_index - 当前胜出账本条目的有效数组下标；
%   current_time - 当前报文结算/到达时刻，单位s。
%
% 输出：
%   t2tf_db      - 冲突假设已降级的账本；胜出条目不改变。
%
% 冲突定义：
%   1. 同一(station_id, station_track_id)指向不同platform_id；
%   2. 同一(station_id, platform_id)由不同station_track_id占用。
%   不同station_id指向同一platform_id是阶段D的正式“跨站多对一”语义，
%   绝对不能降级。
%
% 异常行为：
%   winner_index非法表明调用链内部编程错误，直接抛出明确异常，不静默选择
%   其他胜者。
if isempty(t2tf_db) || ~isscalar(winner_index) || ...
        winner_index < 1 || winner_index > numel(t2tf_db) || ...
        winner_index ~= round(winner_index)
    error('run_system_fusion:InvalidAssociationWinnerIndex', ...
        '平台关联冲突降级收到非法胜者下标。');
end
winner = t2tf_db(winner_index);
for entry_index = 1:numel(t2tf_db)
    if entry_index == winner_index || ...
            t2tf_db(entry_index).station_id ~= winner.station_id
        continue;
    end
    same_member = t2tf_db(entry_index).station_track_id == ...
        winner.station_track_id;
    same_platform_for_station = t2tf_db(entry_index).platform_id == ...
        winner.platform_id;
    if ~same_member && ~same_platform_for_station
        continue;
    end
    t2tf_db(entry_index).confirmed = false;
    t2tf_db(entry_index).window(:) = false;
    t2tf_db(entry_index).window_ptr = 1;
    t2tf_db(entry_index).health_state = 'tentative';
    t2tf_db(entry_index).consecutive_validation_failures = 0;
    t2tf_db(entry_index).last_update_time = current_time;
end
end

% =========================================================================
% 局部辅助函数 13: 清理 t2tf_db [模块五]
% =========================================================================
function t2tf_db = cleanup_t2tf_db(t2tf_db, platform_tracks, current_time, T2TF_TIMEOUT)
% CLEANUP_T2TF_DB 按平台即时存在性和数据链超时清理T2TF关联账本。
%
% 输入：
%   t2tf_db        - 当前平台—数据链关联账本；
%   platform_tracks- 当前实时平台航迹数组；
%   current_time   - 当前仿真时刻(s)；
%   T2TF_TIMEOUT   - 数据链关联条目最大未触碰保持时间(s)。
%
% 输出：
%   t2tf_db        - 删除无平台端或长时间未被报文触碰条目后的账本。
%
% 双重标准：
%   条件1——平台航迹实时无链路延迟，平台ID消失时立即删除对应条目；
%   条件2——地面成员通过配置时延链路到达，只按last_update_time超时判断，
%           绝不读取任何station_states(i).tracks_db实时状态形成上帝视角。

if isempty(t2tf_db)
    return;
end

% 收集当前活跃的平台航迹 ID (仅用于条件1)
if isempty(platform_tracks)
    alive_platform_ids = [];
else
    alive_platform_ids = [platform_tracks.id];
end

delete_mask = false(1, length(t2tf_db));
for i = 1:length(t2tf_db)
    % ---- 条件1: 平台航迹即时清理 ----
    if ~ismember(t2tf_db(i).platform_id, alive_platform_ids)
        delete_mask(i) = true;
        continue;
    end

    % ---- 条件2: 地面航迹超时清理 ----
    % 距离上次被数据包触碰超过 TIMEOUT -> 空中已无"遗书" -> 安全删除
    if (current_time - t2tf_db(i).last_update_time) > T2TF_TIMEOUT
        delete_mask(i) = true;
    end
end

t2tf_db(delete_mask) = [];
end

% =========================================================================
% 局部辅助函数 16: T2TF 微观事件统一模板 [Phase C 精确 RMSE]
% =========================================================================
function event = t2tf_micro_event_template()
% T2TF_MICRO_EVENT_TEMPLATE 返回字段顺序固定的单条T2TF诊断事件模板。
%
% 输出：
%   event - 1×1 struct，记录一次数据链航迹关联、拒绝或误关联事件的报文
%           时刻、复合地面身份、平台身份、距离、确认状态和精确RMSE状态。
%
% 复合身份：
%   station_id与ground_id必须共同解释；阶段B后ground_id只表示本站
%   station_track_id，不再全局唯一。阶段D新增显式station_track_id，但保留
%   数值完全相同的ground_id兼容字段，使现有单站分析程序不因字段改名报错。
%
% 多站扩展：
%   packet_sequence与station_id可唯一定位产生事件的链路报文；
%   association_stage预留'platform'/'blind'阶段分组；assignment_method区分
%   确认直分配、Hungarian分配与未分配。原始属性字段使后续多站离线分析无需
%   从可读source字符串反向猜测或重新运行仿真补数据。
%   relation_health_state及direct_*字段记录确认直分配复核状态、连续异常、
%   最近距离与主动打破原因；这些字段只用于诊断，不参与首次关联决策。
%   incumbent_weight及incumbent_healthy_*记录本包竞争时旧关系实际权重与
%   连续健康证据（时长s、样本数）；switch_resolve_count为本包额外重解次数。
%   establishment_reason说明最终关系保持、待确认、端点占用或受审核限制等原因。
%   无旧关系/旧直分配模式下使用NaN或空字符，不能解释为权重零或确认成功。
%   切换组完整审核过程只保存在逐包competition_diagnostic，避免逐目标重复膨胀。
%   switch_kind区分整组换配和同平台替换；replacement_*记录释放/接替身份、
%   同平台加权代价及收益；switch_required_gain为该组本包所需严格收益门槛。
%
% 真值边界：
%   true_id和platform_true_id只供在线决策完成后的离线正确率/RMSE分析，
%   不得回流到T2TF代价、M/N窗口、确认直分配或属性缝合。
event = struct( ...
    'time', NaN, ...                         % 数据包到达/消费时刻
    'arrival_time', NaN, ...                 % time的显式语义别名
    'sample_time', NaN, ...                  % 数据包物理采样时刻
    'packet_sequence', 0, ...                % 本站独立报文序号
    'true_id', -1, ...
    'station_id', -1, ...                    % 地面成员所属雷达站编号
    'ground_id', -1, ...
    'station_track_id', -1, ...              % ground_id的正式显式别名
    'platform_id', -1, ...
    'blind_track_id', -1, ...                % 阶段E盲区事件预留
    'association_stage', '', ...
    'assignment_method', '', ...
    'd2', Inf, ...
    'status', '', ...
    'platform_true_id', -1, ...
    'expected_platform_present', false, ...
    'expected_platform_id', -1, ...
    'effective_platform_id', -1, ...
    'effective_platform_true_id', -1, ...
    'effective_association_confirmed', false, ...
    'decision_outcome', '', ...
    'source', '', ...
    'rcs', -1, ...
    'type_code', -1, ...
    'friendfoe', -1, ...
    'military', -1, ...
    'window_str', '', ...
    'window_hits', 0, ...
    'association_confirmed', false, ...
    'relation_health_state', '', ...
    'direct_validation_failures', 0, ...
    'last_direct_validation_d2', NaN, ...
    'last_direct_position_gap_m', NaN, ...
    'direct_break_reason', '', ...
    'direct_break_count', 0, ...
    'ground_pos_ecef', [NaN NaN NaN], ...
    'platform_assoc_pos_ecef', [NaN NaN NaN], ...
    'platform_assoc_vel_ecef', [NaN NaN NaN], ...
    'platform_state_time', NaN, ...
    'incumbent_platform_id', NaN, 'incumbent_raw_d2', NaN, ...
    'incumbent_weighted_cost', NaN, 'switch_required_count', NaN, ...
    'incumbent_weight', NaN, 'incumbent_healthy_age_s', NaN, ...
    'incumbent_healthy_samples', NaN, 'switch_resolve_count', 0, ...
    'establishment_reason', '', ...
    'effective_platform_assoc_pos_ecef', nan(1,3), ...
    'effective_platform_assoc_vel_ecef', nan(1,3), ...
    'effective_platform_state_time', NaN, ...
    'algorithm_mode', '', 'confirmation_reason', '', 'relation_epoch', 0, ...
    'proposal_weighted_cost', NaN, 'effective_support_kind', '', ...
    'switch_group_id', '', 'switch_streak', 0, 'switch_action', '', ...
    'switch_reason', '', 'group_old_cost', NaN, 'group_new_cost', NaN, ...
    'switch_kind', '', 'replacement_platform_id', NaN, ...
    'replacement_old_ground_id', NaN, 'replacement_new_ground_id', NaN, ...
    'replacement_old_cost', NaN, 'replacement_new_cost', NaN, ...
    'replacement_gain', NaN, 'switch_required_gain', NaN);
end

% =========================================================================
% 局部辅助函数 17: 规范化T2TA离线判决类别
% =========================================================================
function outcome = classify_t2ta_decision_outcome(event)
% CLASSIFY_T2TA_DECISION_OUTCOME 将原始分配与生效账本状态归一为评估类别。
%
% 输入：
%   event   - 已完成窗口、生效平台和真值字段回填的单条微观事件。
%
% 输出：
%   outcome - 字符向量，取值及语义如下：
%       confirmed_correct    已确认且生效平台真值与地面目标一致；
%       confirmed_wrong      已确认但生效平台属于其他真实目标；
%       confirmed_unknown    已确认但缺少生效平台真值；
%       establishing_correct 单帧正确分配但尚未达到M/N；
%       establishing_wrong   单帧错误分配但尚未达到M/N；
%       rejected_expected    平台库存在同真值航迹但本包未分配；
%       correct_rejection    平台库不存在同真值航迹且本包保持未分配；
%       unevaluable          现有信息不足，不能可靠分类。
%
% 真值隔离：
%   本函数只在在线关联和账本更新完成后运行，其输出只写入离线日志。任何真值
%   字段不得回流到代价矩阵、M/N窗口、确认直分配或盲区聚类。
if event.effective_association_confirmed
    if event.effective_platform_true_id == event.true_id && event.true_id > 0
        outcome = 'confirmed_correct';
    elseif event.effective_platform_true_id > 0
        outcome = 'confirmed_wrong';
    else
        outcome = 'confirmed_unknown';
    end
    return;
end

if strcmp(event.status, 'correct')
    outcome = 'establishing_correct';
elseif strcmp(event.status, 'false_alarm')
    outcome = 'establishing_wrong';
elseif strcmp(event.status, 'rejected') && event.expected_platform_present
    outcome = 'rejected_expected';
elseif strcmp(event.status, 'rejected') && ~event.expected_platform_present
    outcome = 'correct_rejection';
else
    outcome = 'unevaluable';
end
end

% =========================================================================
% 局部辅助函数 18: 创建字段顺序固定的空微观事件数组
% =========================================================================
function events = empty_t2tf_micro_events()
% EMPTY_T2TF_MICRO_EVENTS 创建字段顺序稳定的空T2TF微观事件数组。
%
% 输出：
%   events - 1×0 struct数组，字段与t2tf_micro_event_template完全一致。
%
% 用途：
%   reset时立即覆盖旧日志，并保证后续事件横向追加时结构同构。返回struct空
%   数组而不是普通[]，使零事件日志仍能被分析器读取和校验schema。
events = repmat(t2tf_micro_event_template(), 1, 0);
end

% =========================================================================
% 局部辅助函数 19: 构造只读体系融合运行诊断 [多链路阶段C～F]
% =========================================================================
function diagnostics = build_system_fusion_diagnostics( ...
    fusion_state, arrived_packets, current_time, blind_step_diagnostics, ...
    handover_ownership_diagnostics, handover_projection_diagnostics, ...
    HIT_CONFIRM)
% BUILD_SYSTEM_FUSION_DIAGNOSTICS 构造只读链路、盲区和接管诊断快照。
%
% 输入：
%   fusion_state    - 当前正式体系融合状态；只读取schema、link_channels、
%                     platform_link_assoc_db、blind_link_assoc_db和
%                     blind_tracks_db；
%   arrived_packets - 本仿真步已经出队并按确定性规则排序的报文数组；
%   current_time    - 当前仿真时刻(s)。
%   blind_step_diagnostics
%                   - update_blind_track_bank返回的本步轻量分配摘要。
%   handover_ownership_diagnostics
%                   - update_platform_blind_handover返回的逐盲区所有权事件；
%   handover_projection_diagnostics
%                   - apply_platform_owned_blind_contributions返回的逐接管
%                     航迹贡献追加、去重和同站冲突摘要。
%   HIT_CONFIRM     - 站级确认累计命中门限，用于只读汇总确认航迹数。
%
% 输出：
%   diagnostics     - 1×1 struct：
%       .schema_version       正式状态schema版本；
%       .current_time         当前仿真时刻(s)；
%       .link_stats           每站链路时钟、序号、队列和累计统计；
%       .arrived_packet_order 本步消费报文的头部元数据顺序，不含目标内容；
%       .platform_associations 当前平台关联账本的轻量复合身份/窗口快照。
%       .blind_associations 当前盲区归属账本的轻量复合身份/窗口快照；
%       .blind_tracks       唯一盲区航迹ID、状态、成员数和最佳来源摘要；
%       .blind_step         本步新成员、分配、新生聚类和删除计数；
%       .platform_blind_handover
%                           阶段F所有权结算与贡献投影的只读诊断。
%       .station_reporting 逐站总数、确认数、预热完成数及逐航迹诊断残差。
%
% 只读与安全边界：
%   MATLAB struct采用值语义，本函数重新构造轻量诊断字段，不返回正式queue
%   buffer或接收/关联数据库。调用方修改第三输出不会反向修改persistent状态，
%   也不能通过诊断数据参与在线关联。该输出用于阶段C链路监视，并为阶段D/F
%   后续多站离线分析保留不需真值的平台贡献、接管、恢复及冲突状态接口。
link_template = struct( ...
    'station_id', 0, ...
    'next_tx_time', NaN, ...
    'tx_sequence', 0, ...
    'interval', NaN, ...
    'latency', NaN, ...
    'queue_depth', 0, ...
    'queue_capacity', 0, ...
    'sent_count', 0, ...
    'received_count', 0, ...
    'drop_count', 0, ...
    'max_queue_depth', 0);
link_stats = repmat(link_template, numel(fusion_state.link_channels), 1);
for channel_index = 1:numel(fusion_state.link_channels)
    channel = fusion_state.link_channels(channel_index);
    link_stats(channel_index).station_id = channel.station_id;
    link_stats(channel_index).next_tx_time = channel.next_tx_time;
    link_stats(channel_index).tx_sequence = channel.tx_sequence;
    link_stats(channel_index).interval = channel.interval;
    link_stats(channel_index).latency = channel.latency;
    link_stats(channel_index).queue_depth = channel.queue.count;
    link_stats(channel_index).queue_capacity = channel.queue.capacity;
    link_stats(channel_index).sent_count = channel.sent_count;
    link_stats(channel_index).received_count = channel.received_count;
    link_stats(channel_index).drop_count = channel.drop_count;
    link_stats(channel_index).max_queue_depth = channel.max_queue_depth;
end

packet_template = struct( ...
    'station_id', 0, ...
    'sequence_number', 0, ...
    'sample_time', NaN, ...
    'arrival_time', NaN, ...
    'track_count', 0);
packet_order = repmat(packet_template, numel(arrived_packets), 1);
for packet_index = 1:numel(arrived_packets)
    packet = arrived_packets(packet_index);
    packet_order(packet_index).station_id = packet.station_id;
    packet_order(packet_index).sequence_number = packet.sequence_number;
    packet_order(packet_index).sample_time = packet.sample_time;
    packet_order(packet_index).arrival_time = packet.arrival_time;
    packet_order(packet_index).track_count = numel(packet.tracks);
end

% 诊断快照只发布账本的身份、窗口摘要与时间，不返回可直接改写的
% 正式window向量或数据链属性缓存。这既能支持后续逐站分组，又避免将运行内部
% 数据库完整暴露给调用方。
association_template = struct( ...
    'station_id', 0, ...
    'station_track_id', 0, ...
    'platform_id', 0, ...
    'confirmed', false, ...
    'window_hits', 0, ...
    'window_length', 0, ...
    'last_update_time', NaN, ...
    'last_sample_time', NaN, ...
    'association_count', 0, ...
    'health_state', '', ...
    'consecutive_validation_failures', 0, ...
    'last_validation_time', NaN, ...
    'last_valid_time', NaN, ...
    'last_validation_d2', NaN, ...
    'last_position_gap_m', NaN, ...
    'last_break_time', NaN, ...
    'last_break_reason', '', ...
    'direct_break_count', 0, 'relation_epoch', 0, 'confirmation_reason', '');
ledger = fusion_state.platform_link_assoc_db;
platform_associations = repmat(association_template, numel(ledger), 1);
for association_index = 1:numel(ledger)
    entry = ledger(association_index);
    platform_associations(association_index).station_id = entry.station_id;
    platform_associations(association_index).station_track_id = ...
        entry.station_track_id;
    platform_associations(association_index).platform_id = entry.platform_id;
    platform_associations(association_index).confirmed = logical(entry.confirmed);
    platform_associations(association_index).window_hits = sum(entry.window);
    platform_associations(association_index).window_length = numel(entry.window);
    platform_associations(association_index).last_update_time = ...
        entry.last_update_time;
    platform_associations(association_index).last_sample_time = ...
        entry.last_sample_time;
    platform_associations(association_index).association_count = ...
        entry.association_count;
    platform_associations(association_index).health_state = ...
        entry.health_state;
    platform_associations(association_index).consecutive_validation_failures = ...
        entry.consecutive_validation_failures;
    platform_associations(association_index).last_validation_time = ...
        entry.last_validation_time;
    platform_associations(association_index).last_valid_time = ...
        entry.last_valid_time;
    platform_associations(association_index).last_validation_d2 = ...
        entry.last_validation_d2;
    platform_associations(association_index).last_position_gap_m = ...
        entry.last_position_gap_m;
    platform_associations(association_index).last_break_time = ...
        entry.last_break_time;
    platform_associations(association_index).last_break_reason = ...
        entry.last_break_reason;
    platform_associations(association_index).direct_break_count = ...
        entry.direct_break_count;
    platform_associations(association_index).relation_epoch=entry.relation_epoch;
    platform_associations(association_index).confirmation_reason=entry.confirmation_reason;
end
if ~isempty(platform_associations)
    identity_matrix = [[platform_associations.platform_id]', ...
        [platform_associations.station_id]', ...
        [platform_associations.station_track_id]'];
    [~, order] = sortrows(identity_matrix, [1, 2, 3]);
platform_associations = platform_associations(order);
end

% 阶段E盲区账本诊断沿用平台账本的增量兼容思路：发布三元身份、窗口摘要和
% 时间，不暴露完整接收状态、协方差或原始属性。离线脚本可据此按复合键分析
% 多站成员归属；v11附带关系版本/确认原因及独立竞争运行态，诊断不回流在线决策。
blind_association_template = struct( ...
    'station_id', 0, 'station_track_id', 0, 'blind_track_id', 0, ...
    'confirmed', false, 'window_hits', 0, 'window_length', 0, ...
    'last_update_time', NaN, 'last_sample_time', NaN, ...
    'association_count', 0, 'health_state', '', ...
    'consecutive_validation_failures', 0, ...
    'last_validation_time', NaN, 'last_valid_time', NaN, ...
    'last_validation_d2', NaN, 'last_position_gap_m', NaN, ...
    'last_break_time', NaN, 'last_break_reason', '', ...
    'direct_break_count', 0, 'relation_epoch', 0, 'confirmation_reason', '');
blind_ledger = fusion_state.blind_link_assoc_db;
blind_associations = repmat( ...
    blind_association_template, numel(blind_ledger), 1);
for association_index = 1:numel(blind_ledger)
    entry = blind_ledger(association_index);
    blind_associations(association_index).station_id = entry.station_id;
    blind_associations(association_index).station_track_id = ...
        entry.station_track_id;
    blind_associations(association_index).blind_track_id = entry.blind_track_id;
    blind_associations(association_index).confirmed = logical(entry.confirmed);
    blind_associations(association_index).window_hits = sum(entry.window);
    blind_associations(association_index).window_length = numel(entry.window);
    blind_associations(association_index).last_update_time = ...
        entry.last_update_time;
    blind_associations(association_index).last_sample_time = ...
        entry.last_sample_time;
    blind_associations(association_index).association_count = ...
        entry.association_count;
    blind_associations(association_index).health_state = entry.health_state;
    blind_associations(association_index).consecutive_validation_failures = ...
        entry.consecutive_validation_failures;
    blind_associations(association_index).last_validation_time = ...
        entry.last_validation_time;
    blind_associations(association_index).last_valid_time = ...
        entry.last_valid_time;
    blind_associations(association_index).last_validation_d2 = ...
        entry.last_validation_d2;
    blind_associations(association_index).last_position_gap_m = ...
        entry.last_position_gap_m;
    blind_associations(association_index).last_break_time = ...
        entry.last_break_time;
    blind_associations(association_index).last_break_reason = ...
        entry.last_break_reason;
    blind_associations(association_index).direct_break_count = ...
        entry.direct_break_count;
    blind_associations(association_index).relation_epoch = entry.relation_epoch;
    blind_associations(association_index).confirmation_reason = entry.confirmation_reason;
end
if ~isempty(blind_associations)
    identity_matrix = [[blind_associations.blind_track_id]', ...
        [blind_associations.station_id]', ...
        [blind_associations.station_track_id]'];
    [~, order] = sortrows(identity_matrix, [1, 2, 3]);
    blind_associations = blind_associations(order);
end

blind_track_template = struct( ...
    'blind_track_id', 0, 'status', '', 'confirmed_member_count', 0, ...
    'primary_station_id', NaN, 'primary_station_track_id', NaN, ...
    'primary_score', Inf, 'candidate_primary_station_id', NaN, ...
    'candidate_primary_station_track_id', NaN, ...
    'candidate_primary_count', 0, 'primary_switch_count', 0, ...
    'last_update_time', NaN, ...
    'platform_owned', false, 'platform_id', NaN, ...
    'ownership_status', 'blind', 'platform_owned_since_time', NaN, ...
    'last_platform_support_time', NaN, 'handover_count', 0, ...
    'recovery_count', 0);
blind_db = fusion_state.blind_tracks_db;
blind_track_summaries = repmat(blind_track_template, numel(blind_db), 1);
for track_index = 1:numel(blind_db)
    track = blind_db(track_index);
    blind_track_summaries(track_index).blind_track_id = track.id;
    blind_track_summaries(track_index).status = track.status;
    blind_track_summaries(track_index).confirmed_member_count = ...
        numel(track.members);
    blind_track_summaries(track_index).primary_station_id = ...
        track.primary_station_id;
    blind_track_summaries(track_index).primary_station_track_id = ...
        track.primary_station_track_id;
    blind_track_summaries(track_index).primary_score = track.primary_score;
    blind_track_summaries(track_index).candidate_primary_station_id = ...
        track.candidate_primary_station_id;
    blind_track_summaries(track_index).candidate_primary_station_track_id = ...
        track.candidate_primary_station_track_id;
    blind_track_summaries(track_index).candidate_primary_count = ...
        track.candidate_primary_count;
    blind_track_summaries(track_index).primary_switch_count = ...
        track.primary_switch_count;
    blind_track_summaries(track_index).last_update_time = ...
        track.last_update_time;
    blind_track_summaries(track_index).platform_owned = ...
        logical(track.platform_owned);
    blind_track_summaries(track_index).platform_id = track.platform_id;
    blind_track_summaries(track_index).ownership_status = ...
        track.ownership_status;
    blind_track_summaries(track_index).platform_owned_since_time = ...
        track.platform_owned_since_time;
    blind_track_summaries(track_index).last_platform_support_time = ...
        track.last_platform_support_time;
    blind_track_summaries(track_index).handover_count = ...
        track.handover_count;
    blind_track_summaries(track_index).recovery_count = ...
        track.recovery_count;
end
if ~isempty(blind_track_summaries)
    [~, order] = sort([blind_track_summaries.blind_track_id]);
    blind_track_summaries = blind_track_summaries(order);
end

platform_blind_handover = struct( ...
    'ownership', handover_ownership_diagnostics, ...
    'projection', handover_projection_diagnostics);
station_reporting = build_station_reporting_diagnostics( ...
    fusion_state.station_states, HIT_CONFIRM);
diagnostics = struct( ...
    'schema_version', fusion_state.schema_version, ...
    'current_time', current_time, ...
    'link_stats', link_stats, ...
    'arrived_packet_order', packet_order, ...
    'platform_associations', platform_associations, ...
    'platform_competition', fusion_state.platform_competition_state, ...
    'blind_competition', fusion_state.blind_competition_state, ...
    'blind_associations', blind_associations, ...
    'blind_tracks', blind_track_summaries, ...
    'blind_step', blind_step_diagnostics, ...
    'platform_blind_handover', platform_blind_handover, ...
    'station_reporting', station_reporting);
end

% =========================================================================
% 局部辅助函数 19a: 构造站级航迹数据链可上报诊断
% =========================================================================
function summaries = build_station_reporting_diagnostics( ...
    station_states, HIT_CONFIRM)
% BUILD_STATION_REPORTING_DIAGNOSTICS 构造逐站及逐航迹的上报只读快照。
%
% 输入：
%   station_states - 各雷达站正式独立状态，每站含tracks_db；
%   HIT_CONFIRM    - 站级确认累计命中门限。
%
% 输出：
%   summaries      - N×1逐站摘要。每项含航迹总数、确认/可上报数、预热抑制
%                    计数及逐航迹的出生、命中、残差、资格和首次上报信息。
%
% 安全与异常行为：
%   本函数不发布target_id_true，不返回可修改正式滤波状态的引用，也不参与在线
%   判决。遇到热更新遗留航迹缺少新字段时使用NaN/false/legacy_state_missing，
%   使离线工具能识别旧状态。not_station_confirmed/current_miss/连续命中/残差/
%   新鲜度等旧原因计数字段仅为兼容既有离线脚本保留，在schema v7正常运行中
%   应恒为0；当前唯一有效抑制原因是warmup_incomplete。
track_template = struct( ...
    'station_track_id', 0, 'hit_count', 0, 'miss_count', 0, ...
    'birth_time', NaN, 'last_hit_time', NaN, ...
    'consecutive_hit_count', 0, 'consecutive_stable_count', NaN, ...
    'last_prediction_d2', NaN, 'last_position_residual_m', NaN, ...
    'last_velocity_residual_mps', NaN, 'reportable', false, ...
    'first_report_time', NaN, ...
    'report_suppression_reason', 'legacy_state_missing');
summary_template = struct( ...
    'station_id', 0, 'total_track_count', 0, ...
    'confirmed_track_count', 0, 'reportable_track_count', 0, ...
    'not_station_confirmed_count', 0, 'warmup_incomplete_count', 0, ...
    'current_miss_count', 0, ...
    'insufficient_consecutive_hits_count', 0, ...
    'residual_unstable_count', 0, 'state_not_fresh_count', 0, ...
    'tracks', repmat(track_template, 0, 1));
summaries = repmat(summary_template, numel(station_states), 1);

for station_index = 1:numel(station_states)
    station = station_states(station_index);
    summaries(station_index).station_id = station.station_id;
    db = station.tracks_db;
    summaries(station_index).total_track_count = numel(db);
    if isempty(db)
        continue;
    end
    summaries(station_index).confirmed_track_count = ...
        sum([db.hit_count] >= HIT_CONFIRM);
    track_summaries = repmat(track_template, numel(db), 1);
    for track_index = 1:numel(db)
        track = db(track_index);
        track_summaries(track_index).station_track_id = track.id;
        track_summaries(track_index).hit_count = track.hit_count;
        track_summaries(track_index).miss_count = track.miss_count;
        copy_fields = {'birth_time', 'last_hit_time', ...
            'consecutive_hit_count', 'consecutive_stable_count', ...
            'last_prediction_d2', 'last_position_residual_m', ...
            'last_velocity_residual_mps', 'reportable', ...
            'first_report_time', 'report_suppression_reason'};
        for field_index = 1:numel(copy_fields)
            field_name = copy_fields{field_index};
            if isfield(track, field_name)
                track_summaries(track_index).(field_name) = track.(field_name);
            end
        end
    end
    summaries(station_index).tracks = track_summaries;
    reasons = {track_summaries.report_suppression_reason};
    summaries(station_index).reportable_track_count = ...
        sum([track_summaries.reportable]);
    summaries(station_index).not_station_confirmed_count = ...
        sum(strcmp(reasons, 'not_station_confirmed'));
    summaries(station_index).warmup_incomplete_count = ...
        sum(strcmp(reasons, 'warmup_incomplete'));
    summaries(station_index).current_miss_count = ...
        sum(strcmp(reasons, 'current_miss'));
    summaries(station_index).insufficient_consecutive_hits_count = ...
        sum(strcmp(reasons, 'insufficient_consecutive_hits'));
    summaries(station_index).residual_unstable_count = ...
        sum(strcmp(reasons, 'residual_unstable'));
    summaries(station_index).state_not_fresh_count = ...
        sum(strcmp(reasons, 'state_not_fresh'));
end
end

% =========================================================================
% 局部辅助函数 19: 创建字段固定的空体系状态诊断数组
% =========================================================================
function logs = empty_system_fusion_diagnostic_logs()
% EMPTY_SYSTEM_FUSION_DIAGNOSTIC_LOGS 创建类型稳定的空1 Hz状态诊断数组。
%
% 输入：
%   无。
%
% 输出：
%   logs - 1×0 struct数组，字段与build_system_fusion_diagnostics返回值完全
%          一致；各嵌套值在模板中允许为空，后续可安全追加实际诊断快照。
%
% 用途与边界：
%   reset时用该数组覆盖上一轮MAT文件，使“本轮尚未到首个保存时刻”可与
%   文件缺失区分。该模板只服务离线诊断，不持有或修改正式队列及关联账本。
%   schema v10与正式状态同步，包含健康权重历史、切换保护及同平台替换证据。
template = struct( ...
    'schema_version', 11, ...
    'current_time', NaN, ...
    'link_stats', struct([]), ...
    'arrived_packet_order', struct([]), ...
    'platform_associations', struct([]), ...
    'platform_competition', struct(), ...
    'blind_competition', struct(), ...
    'blind_associations', struct([]), ...
    'blind_tracks', struct([]), ...
    'blind_step', struct(), ...
    'platform_blind_handover', struct(), ...
    'station_reporting', struct([]));
logs = repmat(template, 1, 0);
end

% =========================================================================
% 局部辅助函数 20: 判断阶段G集中保存是否到期
% =========================================================================
function due = system_fusion_results_save_due(state, current_time, sim_config)
% SYSTEM_FUSION_RESULTS_SAVE_DUE 判断当前完整仿真步是否需要集中写盘。
%
% 输入：
%   state        - 体系融合正式persistent状态，必须包含下一次保存时刻与
%                  最近保存时刻；
%   current_time - 当前完整仿真步时刻，单位s；
%   sim_config   - 仿真配置。dt用于浮点跨越容差，t_total用于末帧尾部刷新。
%
% 输出：
%   due          - logical标量。true表示本步末尾应把五类内存日志统一保存。
%
% 判定规则：
%   1. 仿真时间跨越next_results_save_time时触发，而不是按函数调用次数触发；
%   2. 到达仿真末帧时，即使距离上次整数秒不足一个周期也执行尾部刷新；
%   3. 同一时刻已经保存过时禁止重复写盘；
%   4. 本函数只读状态，不执行I/O，也不推进保存时钟。
due = false;
if ~isstruct(state) || ~isfield(state, 'next_results_save_time') || ...
        ~isfield(state, 'last_results_save_time') || ...
        ~isnumeric(current_time) || ~isscalar(current_time) || ...
        ~isfinite(current_time)
    return;
end

dt = 0;
if isstruct(sim_config) && isfield(sim_config, 'dt') && ...
        isnumeric(sim_config.dt) && isscalar(sim_config.dt) && ...
        isfinite(sim_config.dt) && sim_config.dt > 0
    dt = double(sim_config.dt);
end
tolerance = max(1e-9, dt / 2);
clock_due = current_time >= state.next_results_save_time - tolerance;

final_due = false;
if isstruct(sim_config) && isfield(sim_config, 't_total') && ...
        isnumeric(sim_config.t_total) && isscalar(sim_config.t_total) && ...
        isfinite(sim_config.t_total) && sim_config.t_total >= 0
    final_due = current_time >= double(sim_config.t_total) - tolerance;
end

not_duplicate = current_time > state.last_results_save_time + tolerance;
due = logical((clock_due || final_due) && not_duplicate);
end

% =========================================================================
% 局部辅助函数 21: 推进阶段G集中保存时钟
% =========================================================================
function state = advance_results_save_clock(state, current_time, sim_dt)
% ADVANCE_RESULTS_SAVE_CLOCK 在成功保存后推进下一次结果保存时刻。
%
% 输入：
%   state        - 已完成本次写盘的体系融合状态；
%   current_time - 实际保存时刻，单位s；
%   sim_dt       - 仿真基础步长，单位s，仅用于浮点跨越容差。
%
% 输出：
%   state        - 更新last_results_save_time和next_results_save_time后的状态。
%
% 关键约束：
%   当仿真步长、暂停恢复或测试调用使current_time一次跨过多个保存边界时，
%   本函数用while连续推进时钟，但本仿真步仍只写一次盘，不补造不存在的中间
%   状态快照。保存间隔来自state.options.result_save_interval_s。
interval = state.options.result_save_interval_s;
tolerance = max(1e-9, double(sim_dt) / 2);
state.last_results_save_time = current_time;
while state.next_results_save_time <= current_time + tolerance
    state.next_results_save_time = state.next_results_save_time + interval;
end
end

% =========================================================================
% 局部辅助函数 22: 构造轻量原始地面航迹快照
% =========================================================================
function frame_log = build_raw_ground_log_frame(current_time, raw_gr_tracks)
% BUILD_RAW_GROUND_LOG_FRAME 构造一个允许零航迹的1 Hz站级诊断快照。
%
% 输入：
%   current_time  - 快照对应的完整仿真时刻，单位s；
%   raw_gr_tracks - 各雷达站确认航迹的只读展平视图。其id只在本站内唯一，
%                   state为6×1 ECEF状态[x;y;z;vx;vy;vz]。
%
% 输出：
%   frame_log     - 标量struct，字段为time和tracks。tracks中的正式身份是
%                   (station_id, station_track_id)，id仅作为旧脚本兼容别名。
%
% 异常与边界：
%   输入为空时仍返回字段完整、tracks为空的快照；真值字段缺失时写-1。该函数
%   只生成离线诊断数据，不修改原始站级航迹，也不参与在线关联。
track_template = struct( ...
    'station_id', 0, 'id', 0, 'station_track_id', 0, ...
    'state', zeros(6, 1), 'source', '', 'true_id', -1);
frame_log = struct('time', current_time, ...
    'tracks', repmat(track_template, 1, 0));
if isempty(raw_gr_tracks)
    return;
end

frame_log.tracks = repmat(track_template, 1, numel(raw_gr_tracks));
for track_index = 1:numel(raw_gr_tracks)
    track = raw_gr_tracks(track_index);
    frame_log.tracks(track_index).station_id = track.station_id;
    frame_log.tracks(track_index).id = track.id;
    frame_log.tracks(track_index).station_track_id = track.id;
    frame_log.tracks(track_index).state = track.state;
    frame_log.tracks(track_index).source = track.source;
    if isfield(track, 'target_id_true') && ...
            isnumeric(track.target_id_true) && ...
            isscalar(track.target_id_true) && isfinite(track.target_id_true)
        frame_log.tracks(track_index).true_id = track.target_id_true;
    end
end
end

% =========================================================================
% 局部辅助函数 23: 构造盲区算法逐事件旁路诊断
% =========================================================================
function frame = build_blind_algorithm_diagnostic_frame( ...
        current_time, blind_step, ownership, blind_tracks, published_tracks)
% BUILD_BLIND_ALGORITHM_DIAGNOSTIC_FRAME 汇总一次盲区算法事件的只读快照。
% schema v2附带逐站竞争审核与输出抑制进入/退出区间；均为判决后观察值。
%
% 输入：
%   current_time    - 当前体系处理时刻，单位s；
%   blind_step      - update_blind_track_bank返回的候选、聚类、状态跃迁诊断；
%   ownership       - update_platform_blind_handover返回的所有权诊断；
%   blind_tracks    - 所有权结算后的正式盲区库，只读输入；
%   published_tracks- assemble_blind_system_tracks已经生成的盲区对外输出。
%
% 输出：
%   frame - 字段稳定的标量struct，覆盖“输入成员→候选→分配/聚类→状态更新
%           →平台所有权→最终发布”全链路。状态和协方差均为值副本。
%
% 关键约束：
%   本函数在所有在线判决完成后调用，不计算或覆盖任何业务字段，不改变参数、
%   门限、计数器、状态机顺序或发布集合。target_id_true仅作为仿真离线探针。
frame = blind_algorithm_diagnostic_frame_template();
frame.event_time = current_time;
if isstruct(blind_step) && isscalar(blind_step)
    copy_fields = {'fresh_member_count', 'newborn_track_count', ...
        'deleted_track_ids', 'fresh_members', 'frozen_tracks', ...
        'candidate_pairs', 'assignments', 'newborn_clusters', ...
        'track_transitions', 'direct_revalidation', 'competition', 'output_suppression'};
    for field_index = 1:numel(copy_fields)
        field_name = copy_fields{field_index};
        if isfield(blind_step, field_name)
            frame.(field_name) = blind_step.(field_name);
        end
    end
end
frame.ownership = ownership;
frame.final_blind_tracks = compact_blind_algorithm_tracks(blind_tracks);
frame.published_blind_tracks = ...
    compact_published_blind_algorithm_tracks(published_tracks);
end

function has_event = blind_algorithm_diagnostic_frame_has_event(frame)
% BLIND_ALGORITHM_DIAGNOSTIC_FRAME_HAS_EVENT 判断旁路帧是否含有可诊断事件。
% 盲区空心跳审核和输出抑制状态变化同样保存，避免丢失证据中断/恢复原因。
%
% 输入完整诊断帧；输出logical标量。新报文、出生/删除、确认关系复核以及真正
% 改变所有权的事件会保留；50 Hz循环中的纯预测和maintained/conflict_hold
% 重复状态不单独落盘，避免日志膨胀。本判断只控制日志副本是否追加，不影响
% 在线状态或既有1 Hz日志。
has_event = frame.fresh_member_count > 0 || ...
    frame.newborn_track_count > 0 || ~isempty(frame.deleted_track_ids);
if ~has_event && isstruct(frame.direct_revalidation) && ...
        isfield(frame.direct_revalidation, 'checked_count')
    has_event = frame.direct_revalidation.checked_count > 0;
end
if isfield(frame.output_suppression,'events')
    has_event=has_event || ~isempty(frame.output_suppression.events);
end
has_event=has_event || ~isempty(frame.competition);
if has_event || isempty(frame.ownership)
    return;
end
meaningful_events = {'acquired_by_platform', 'released_to_blind', ...
    'reassigned_platform', 'conflict_release_owner'};
has_event = any(ismember({frame.ownership.event}, meaningful_events));
end

function summaries = compact_blind_algorithm_tracks(blind_tracks)
% COMPACT_BLIND_ALGORITHM_TRACKS 压缩所有权结算后的盲区正式状态。
%
% 输入正式blind_tracks；输出逐ID只读摘要，保留6维状态、协方差、生命周期、
% 主来源、所有权、真值探针和确认成员复合身份。属性报告等无关大字段不复制。
% 空输入返回字段稳定的0×1结构数组。
template = blind_algorithm_track_summary_template();
summaries = repmat(template, numel(blind_tracks), 1);
for track_index = 1:numel(blind_tracks)
    track = blind_tracks(track_index);
    summaries(track_index).blind_track_id = track.id;
    summaries(track_index).time = track.time;
    summaries(track_index).state = track.state;
    summaries(track_index).cov = track.cov;
    summaries(track_index).status = track.status;
    summaries(track_index).primary_station_id = track.primary_station_id;
    summaries(track_index).primary_station_track_id = ...
        track.primary_station_track_id;
    summaries(track_index).primary_score = track.primary_score;
    summaries(track_index).primary_switch_count = track.primary_switch_count;
    summaries(track_index).target_id_true = track.target_id_true;
    summaries(track_index).platform_owned = logical(track.platform_owned);
    summaries(track_index).platform_id = track.platform_id;
    summaries(track_index).ownership_status = track.ownership_status;
    summaries(track_index).last_update_time = track.last_update_time;
    if ~isempty(track.members)
        summaries(track_index).member_station_ids = ...
            [track.members.station_id];
        summaries(track_index).member_station_track_ids = ...
            [track.members.station_track_id];
    end
end
end

function summaries = compact_published_blind_algorithm_tracks(tracks)
% COMPACT_PUBLISHED_BLIND_ALGORITHM_TRACKS 压缩本步对外盲区体系输出。
%
% 输入assemble_blind_system_tracks结果；输出位置(m)、速度(m/s)、协方差、
% 状态、来源和真值探针的值副本。该函数不重新判定发布资格；输入为空时返回
% 字段稳定的空数组。
template = published_blind_algorithm_track_template();
summaries = repmat(template, numel(tracks), 1);
for track_index = 1:numel(tracks)
    track = tracks(track_index);
    summaries(track_index).blind_track_id = track.id;
    summaries(track_index).time = track.time;
    summaries(track_index).pos_ecef = track.pos_ecef;
    summaries(track_index).vel_ecef = track.vel_ecef;
    summaries(track_index).cov = track.cov;
    summaries(track_index).status = track.status;
    summaries(track_index).source = track.source;
    summaries(track_index).target_id_true = track.target_id_true;
end
end

function logs = empty_blind_algorithm_diagnostic_logs()
% EMPTY_BLIND_ALGORITHM_DIAGNOSTIC_LOGS 创建空盲区算法逐事件日志数组。
%
% 输入无；输出0×1字段稳定struct。reset时以该值覆盖上一轮MAT文件，保证空
% 仿真与缺失文件可区分。模板只保存诊断副本，不持有正式算法状态引用。
logs = repmat(blind_algorithm_diagnostic_frame_template(), 0, 1);
end

function frame = blind_algorithm_diagnostic_frame_template()
% BLIND_ALGORITHM_DIAGNOSTIC_FRAME_TEMPLATE 创建逐事件日志稳定模板。
%
% 输出schema v2标量struct，新增盲区竞争和冲突输出区间。嵌套空值在实际事件中由盲区核心诊断替换；本模板
% 不提供任何在线默认参数，也不能作为关联状态初始化器使用。
frame = struct('schema_version', 2, 'event_time', NaN, ...
    'fresh_member_count', 0, 'newborn_track_count', 0, ...
    'deleted_track_ids', zeros(1, 0), 'fresh_members', struct([]), ...
    'frozen_tracks', struct([]), 'candidate_pairs', struct([]), ...
    'assignments', struct([]), 'newborn_clusters', struct([]), ...
    'track_transitions', struct([]), 'direct_revalidation', struct(), ...
    'ownership', struct([]), 'final_blind_tracks', struct([]), ...
    'published_blind_tracks', struct([]), ...
    'competition', struct([]), 'output_suppression', struct());
end

function item = blind_algorithm_track_summary_template()
% BLIND_ALGORITHM_TRACK_SUMMARY_TEMPLATE 创建最终盲区状态摘要模板。
%
% 输出字段单位为state=[m;m/s]、cov对应6维状态协方差、time为s。空成员使用
% 0长度数值向量；NaN表示尚无有效主来源或平台所有者。
item = struct('blind_track_id', 0, 'time', NaN, ...
    'state', nan(6, 1), 'cov', nan(6), 'status', '', ...
    'primary_station_id', NaN, 'primary_station_track_id', NaN, ...
    'primary_score', Inf, 'primary_switch_count', 0, ...
    'target_id_true', -1, 'platform_owned', false, ...
    'platform_id', NaN, 'ownership_status', 'blind', ...
    'last_update_time', NaN, 'member_station_ids', zeros(1, 0), ...
    'member_station_track_ids', zeros(1, 0));
end

function item = published_blind_algorithm_track_template()
% PUBLISHED_BLIND_ALGORITHM_TRACK_TEMPLATE 创建对外盲区输出摘要模板。
%
% 输出只含离线空间复盘字段；位置为ECEF m、速度为ECEF m/s、time为s。
item = struct('blind_track_id', 0, 'time', NaN, ...
    'pos_ecef', nan(1, 3), 'vel_ecef', nan(1, 3), ...
    'cov', nan(6), 'status', '', 'source', '', 'target_id_true', -1);
end

% =========================================================================
% 局部辅助函数 24: 集中保存体系融合分析日志
% =========================================================================
function logs = prepare_system_fusion_analysis_logs(t2tf_micro_logs, ...
        t2tf_eval_metrics, t2tf_raw_gr_logs, t2tf_state_diagnostic_logs, ...
        t2tf_blind_algorithm_logs, ...
        link_channels, window_m, window_n, result_save_interval_s, ...
        ground_reporting_options, blind_assoc_options, blind_state_options, platform_options)
% PREPARE_SYSTEM_FUSION_ANALYSIS_LOGS 在内存中封装同一时点的阶段G日志和元数据。
%
% 输入：
%   t2tf_micro_logs    - 逐站、逐目标T2TA微观事件数组；
%   t2tf_eval_metrics  - 逐站报文耗时与宏观计数数组；
%   t2tf_raw_gr_logs   - 1 Hz原始站级确认航迹快照数组；
%   t2tf_state_diagnostic_logs
%                      - 1 Hz链路、双关联账本、盲区航迹和接管诊断快照；
%   t2tf_blind_algorithm_logs
%                      - 盲区候选、聚类、状态跃迁、所有权与发布逐事件旁路日志；
%   link_channels      - 当前全部独立链路，用于生成站号、周期和时延元数据；
%   window_m/window_n  - 平台T2TA确认窗口参数。
%   result_save_interval_s - 阶段G集中保存间隔，单位s，默认配置为1.0。
%   ground_reporting_options
%                      - 站级航迹一次性最短预热时间配置，用于把本轮正式口径
%                        固化到日志元数据。
%   platform_options   - 本轮归一化平台关联配置，含策略、优惠、门限、次数与诊断级别。
%                        同时包含固定/时长权重及收益、局部损失、有限重解保护参数；
%                        保存完整配置以支持相同输入逐包回放。
%   blind_assoc_options/blind_state_options
%                      - 盲区关联、确认直分配复核和最佳来源选择的正式配置
%                        快照，仅写入诊断元数据，绝不反向覆盖在线配置。
%
% 输出：
%   logs - 五类MAT日志所需变量的struct；不执行I/O。时间字段单位s、耗时ms。
%          原逐包algo_time_ms语义不变；逐帧时间变量先置空，由调用方计时后填入。
%
% 阶段边界：
%   仅由reset和主流程末尾调用；运行期内存封装计入完整逐帧耗时。
%   写盘交由save_system_fusion_analysis_logs，在总计时停止后执行。
% 版本：微事件schema v7增加同平台替换身份、加权收益及所需票数；指标v6增加
%       同平台替换计数与有限提交集合；保留原始/最终提议及逐轮审核字段语义。
%       状态诊断schema v10包含健康权重、策略签名及有限替换提交集合；外发报文不变。
[station_ids, station_intervals, station_latencies, ...
    datalink_interval, datalink_latency] = link_log_metadata(link_channels);

t2tf_micro_log_meta = struct( ...
    'schema_version', 7, ...
    'platform_assoc_options', platform_options, ...
    'multi_station_extension_version', 2, ...
    'ground_identity_fields', {{'station_id', 'station_track_id'}}, ...
    'multi_station_ground_identity_fields', ...
        {{'station_id', 'station_track_id'}}, ...
    'legacy_ground_identity_fields', {{'station_id', 'ground_id'}}, ...
    'ground_id_semantics', 'station_track_id_legacy_alias', ...
    'station_track_id_semantics', 'station_local_track_id', ...
    'packet_identity_fields', {{'station_id', 'packet_sequence'}}, ...
    'time_semantics', 'packet_arrival_time', ...
    'arrival_time_field', 'arrival_time', ...
    'sample_time_field', 'sample_time', ...
    'association_stage_field', 'association_stage', ...
    'decision_outcome_field', 'decision_outcome', ...
    'datalink_attribute_fields', ...
        {{'rcs', 'type_code', 'friendfoe', 'military'}}, ...
    'effective_association_fields', ...
        {{'effective_platform_id', 'effective_platform_true_id', ...
          'effective_association_confirmed'}}, ...
    'direct_revalidation_fields', ...
        {{'relation_health_state', 'direct_validation_failures', ...
          'last_direct_validation_d2', 'last_direct_position_gap_m', ...
          'direct_break_reason', 'direct_break_count'}}, ...
    'rmse_time_field', 'sample_time', ...
    'rmse_position_field', 'effective_platform_assoc_pos_ecef', ...
    'candidate_position_field', 'platform_assoc_pos_ecef', ...
    'competition_diagnostics_field', 'competition_diagnostic', ...
    'competition_event_fields', ...
        {{'incumbent_weight','incumbent_healthy_age_s','incumbent_healthy_samples', ...
          'switch_resolve_count','establishment_reason','switch_kind', ...
          'replacement_platform_id','replacement_old_ground_id','replacement_new_ground_id', ...
          'replacement_old_cost','replacement_new_cost','replacement_gain','switch_required_gain'}}, ...
    'competition_assignment_semantics', 'final_audited_proposal_not_effective_relation', ...
    'datalink_interval_s', datalink_interval, ...
    'datalink_latency_s', datalink_latency, ...
    'station_ids', station_ids, ...
    'station_datalink_interval_s', station_intervals, ...
    'station_datalink_latency_s', station_latencies, ...
    'result_save_interval_s', result_save_interval_s, ...
    'window_m', window_m, 'window_n', window_n);

t2tf_metrics_log_meta = struct( ...
    'schema_version', 6, ...
    'platform_assoc_options', platform_options, ...
    'multi_station_extension_version', 2, ...
    'packet_identity_fields', {{'station_id', 'packet_sequence'}}, ...
    'time_field', 'arrival_time', ...
    'sample_time_field', 'sample_time', ...
    'algorithm_time_unit', 'ms', ...
    'algorithm_time_scope', 'single_station_packet_association', ...
    'competition_proposal_fields', ...
        {{'original_assignments','original_groups','assignments','groups'}}, ...
    'competition_guard_fields', {{'guard_attempts','resolve_count'}}, ...
    'competition_assignment_semantics', 'final_audited_proposal_not_effective_relation', ...
    'direct_revalidation_count_fields', ...
        {{'direct_revalidation_count', 'direct_suspect_count', ...
          'direct_break_count', 'direct_hard_break_count', ...
          'direct_soft_break_count'}}, ...
    'station_ids', station_ids, ...
    'station_datalink_interval_s', station_intervals, ...
    'result_save_interval_s', result_save_interval_s);

t2tf_raw_gr_log_meta = struct( ...
    'schema_version', 3, ...
    'multi_station_extension_version', 2, ...
    'legacy_track_id_field', 'id', ...
    'ground_identity_fields', {{'station_id', 'station_track_id'}}, ...
    'track_id_semantics', 'station_local_track_id', ...
    'snapshot_interval_s', result_save_interval_s, ...
    'empty_snapshot_semantics', 'saved_frame_with_zero_confirmed_tracks', ...
    'state_frame', 'ECEF', ...
    'state_units', {{'m', 'm', 'm', 'm/s', 'm/s', 'm/s'}}, ...
    'station_ids', station_ids);

t2tf_state_diagnostic_log_meta = struct( ...
    'schema_version', 11, ...
    'multi_station_extension_version', 2, ...
    'snapshot_interval_s', result_save_interval_s, ...
    'ground_identity_fields', {{'station_id', 'station_track_id'}}, ...
    'packet_identity_fields', {{'station_id', 'sequence_number'}}, ...
    'contains_link_stats', true, ...
    'contains_platform_associations', true, ...
    'contains_platform_competition', true, ...
    'platform_association_contains_direct_revalidation', true, ...
    'contains_blind_associations', true, ...
    'contains_blind_competition', true, ...
    'blind_association_contains_direct_revalidation', true, ...
    'blind_direct_revalidation_fields', ...
        {{'health_state', 'consecutive_validation_failures', ...
          'last_validation_time', 'last_valid_time', ...
          'last_validation_d2', 'last_position_gap_m', ...
          'last_break_time', 'last_break_reason', ...
          'direct_break_count'}}, ...
    'contains_blind_tracks', true, ...
    'contains_platform_blind_handover', true, ...
    'contains_station_reporting', true, ...
    'station_reporting_policy', 'track_age_only', ...
    'station_reporting_active_reasons', ...
        {{'warmup_incomplete', 'reportable'}}, ...
    'station_reporting_retired_reasons', ...
        {{'not_station_confirmed', 'current_miss', ...
          'insufficient_consecutive_hits', 'residual_unstable', ...
          'state_not_fresh'}}, ...
    'station_reporting_fields', ...
        {{'birth_time', 'last_hit_time', 'consecutive_hit_count', ...
          'consecutive_stable_count', 'last_prediction_d2', ...
          'last_position_residual_m', 'last_velocity_residual_mps', ...
          'reportable', 'first_report_time', ...
          'report_suppression_reason'}}, ...
    'ground_track_reporting_options', ground_reporting_options, ...
    'truth_free_operational_diagnostics', true, ...
    'station_ids', station_ids);

% 此日志是严格旁路观察器：候选、代价、聚类一致性、状态更新和最终发布均为
% 在线算法完成后的值副本。target_id_true只用于仿真离线归因，不参与门限、
% 分配、状态机、来源选择或发布。保存正式配置快照是为了保证离线复盘可复现。
t2tf_blind_algorithm_log_meta = struct( ...
    'schema_version', 2, ...
    'diagnostic_only', true, ...
    'algorithm_state_feedback', false, ...
    'event_semantics', 'fresh_datalink_or_state_transition', ...
    'time_field', 'event_time', ...
    'time_unit', 's', ...
    'state_frame', 'ECEF', ...
    'state_units', {{'m', 'm', 'm', 'm/s', 'm/s', 'm/s'}}, ...
    'ground_identity_fields', {{'station_id', 'station_track_id'}}, ...
    'contains_full_candidate_pairs', ~strcmp(blind_assoc_options.diagnostic_level, 'summary'), ...
    'contains_blind_competition', true, ...
    'contains_output_suppression', true, ...
    'contains_newborn_cluster_pairwise_consistency', true, ...
    'contains_pre_post_track_state', true, ...
    'contains_primary_source_state', true, ...
    'contains_platform_blind_ownership', true, ...
    'contains_published_blind_tracks', true, ...
    'truth_probe_fields', ...
        {{'member_target_id_true', 'blind_target_id_true', ...
          'target_ids_true', 'target_id_true_before', ...
          'target_id_true_after', 'selected_source_target_id_true', ...
          'member_target_ids_true', 'target_id_true'}}, ...
    'truth_probe_semantics', ...
        'simulation_offline_diagnosis_only_not_used_by_algorithm', ...
    'blind_assoc_options', blind_assoc_options, ...
    'blind_state_options', blind_state_options, ...
    'result_save_interval_s', result_save_interval_s, ...
    'station_ids', station_ids);

t2tf_frame_timing_meta = struct('schema_version', 1, ...
    'time_unit', 's', 'duration_unit', 'ms', ...
    'scope', 'receiver_frame_processing_excluding_disk_io_and_plotting', ...
    'includes_in_memory_diagnostics', true, ...
    'includes_empty_packet_and_no_packet_frames', true, ...
    'excludes_sender_simulation', true, 'simulation_step_s', NaN, ...
    'phase_fields', {{'input_ms','packet_ms','blind_ms','output_ms','diagnostic_ms'}}, ...
    'phase_labels', {{'输入与接收维护','逐包平台关联处理','盲区与缓存维护', ...
                      '接管与输出','诊断与其余维护'}}, ...
    'total_definition', 'history_buffer_wall_time + continuous_receiver_wall_time', ...
    'legacy_packet_field', 't2tf_eval_metrics.algo_time_ms');
logs = struct('t2tf_micro_logs', {t2tf_micro_logs}, ...
    't2tf_micro_log_meta', t2tf_micro_log_meta, ...
    't2tf_eval_metrics', {t2tf_eval_metrics}, ...
    't2tf_metrics_log_meta', t2tf_metrics_log_meta, ...
    't2tf_frame_metrics', {repmat(frame_timing_template(),1,0)}, ...
    't2tf_frame_timing_meta', t2tf_frame_timing_meta, ...
    't2tf_raw_gr_logs', {t2tf_raw_gr_logs}, 't2tf_raw_gr_log_meta', t2tf_raw_gr_log_meta, ...
    't2tf_state_diagnostic_logs', {t2tf_state_diagnostic_logs}, ...
    't2tf_state_diagnostic_log_meta', t2tf_state_diagnostic_log_meta, ...
    't2tf_blind_algorithm_logs', {t2tf_blind_algorithm_logs}, ...
    't2tf_blind_algorithm_log_meta', t2tf_blind_algorithm_log_meta);
end

% =========================================================================
% 局部辅助函数 25: 提取链路日志元数据
% =========================================================================
function [station_ids, station_intervals, station_latencies, ...
        datalink_interval, datalink_latency] = link_log_metadata(link_channels)
% LINK_LOG_METADATA 从正式链路状态提取确定性多站日志元数据。
%
% 输入：
%   link_channels    - 独立数据链状态数组。
%
% 输出：
%   station_ids      - 1×N真实雷达站编号；
%   station_intervals- 1×N本站发送周期，单位s；
%   station_latencies- 1×N本站链路时延，单位s；
%   datalink_interval- 旧单值兼容字段；各站一致时为共同周期，否则取首站值；
%   datalink_latency - 旧单值兼容字段，取所有站最大时延。
%
% 空输入行为：
%   返回三个空向量和两个NaN，不猜测默认站号或链路参数。
if isempty(link_channels)
    station_ids = zeros(1, 0);
    station_intervals = zeros(1, 0);
    station_latencies = zeros(1, 0);
    datalink_interval = NaN;
    datalink_latency = NaN;
    return;
end
station_ids = [link_channels.station_id];
station_intervals = [link_channels.interval];
station_latencies = [link_channels.latency];
datalink_interval = station_intervals(1);
datalink_latency = max(station_latencies);
end

% =========================================================================
% 局部辅助函数 26: 解析分析结果绝对目录
% =========================================================================
function results_dir = resolve_analysis_results_dir(sim_config)
% RESOLVE_ANALYSIS_RESULTS_DIR 将sim_config.results_dir解析为稳定绝对路径。
%
% 输入：
%   sim_config  - 仿真配置。results_dir可为字符向量、标量字符串、绝对路径
%                 或相对当前仿真工作目录的路径；缺失时使用'results'。
%
% 输出：
%   results_dir - 绝对目录字符向量。函数不创建目录。
%
% 设计原因：
%   所有阶段G日志必须写入同一结果目录，不能依赖MATLAB搜索路径解析同名
%   results文件夹。测试在临时工作目录运行时，相对路径仍按该目录解释。
configured = 'results';
if isstruct(sim_config) && isfield(sim_config, 'results_dir')
    value = sim_config.results_dir;
    if isstring(value) && isscalar(value)
        value = char(value);
    end
    if ischar(value) && ~isempty(strtrim(value))
        configured = value;
    end
end

is_windows_absolute = ~isempty(regexp(configured, ...
    '^[A-Za-z]:[\\/]', 'once'));
is_rooted = startsWith(configured, filesep) || ...
    startsWith(configured, '/') || startsWith(configured, '\\');
if is_windows_absolute || is_rooted
    results_dir = configured;
else
    results_dir = fullfile(pwd, configured);
end
end


function item = frame_timing_template()
% FRAME_TIMING_TEMPLATE 创建类型稳定的接收端逐帧性能记录。
% 输入：无。输出：标量struct，time单位s，各*_ms单位ms，其余为数量/身份。
% 缺省计时为0、站号列表为空；总耗时包括所有运行期内存诊断，不包括发送端
% 仿真、磁盘保存、绘图和记录计时值自身的开销。该记录不参与在线决策。
item = struct('time',0,'frame_index',0,'total_ms',0,'input_ms',0, ...
    'packet_ms',0,'blind_ms',0,'output_ms',0,'diagnostic_ms',0, ...
    'packet_count',0,'station_ids',zeros(1,0),'target_count',0, ...
    'platform_count',0,'blind_count',0,'published_blind_count',0);
end

function save_system_fusion_analysis_logs(results_dir, logs)
% SAVE_SYSTEM_FUSION_ANALYSIS_LOGS 仅将已封装的完整帧日志写入磁盘。
% 输入：results_dir为输出目录；logs为prepare_system_fusion_analysis_logs的
% 返回结构体，运行期逐帧计时由调用方补齐。输出：无，写入五个MAT文件。
% 时间单位沿用各日志元数据；目录不存在则创建，I/O失败由MATLAB正常报错。
% 本函数仅在reset或集中保存时调用，必须位于接收端总计时之外；不更改状态。
if ~exist(results_dir,'dir'), mkdir(results_dir); end
save(fullfile(results_dir,'t2tf_micro_log.mat'),'-struct','logs', ...
    't2tf_micro_logs','t2tf_micro_log_meta');
save(fullfile(results_dir,'t2tf_metrics_log.mat'),'-struct','logs', ...
    't2tf_eval_metrics','t2tf_metrics_log_meta','t2tf_frame_metrics','t2tf_frame_timing_meta');
save(fullfile(results_dir,'t2tf_raw_gr_log.mat'),'-struct','logs', ...
    't2tf_raw_gr_logs','t2tf_raw_gr_log_meta');
save(fullfile(results_dir,'t2tf_state_diagnostics_log.mat'),'-struct','logs', ...
    't2tf_state_diagnostic_logs','t2tf_state_diagnostic_log_meta');
save(fullfile(results_dir,'t2tf_blind_algorithm_diagnostic_log.mat'),'-struct','logs', ...
    't2tf_blind_algorithm_logs','t2tf_blind_algorithm_log_meta');
end
