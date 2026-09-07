function [system_tracks, raw_gr_tracks] = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
% RUN_SYSTEM_FUSION 体系级融合: 融合平台级航迹 + 地面雷达量测 (Phase B)
%
% =========================================================================
% 功能说明
% =========================================================================
% 在平台内融合的基础上，将本机平台航迹与地面固定雷达站量测融合，
% 产生体系级统一目标航迹（第二级融合）。
%
% =========================================================================
% Phase A (V2.2) — 已完成: 地面雷达航迹跟踪子系统
% =========================================================================
%   按雷达站物理隔离，独立维护各站航迹:
%     - persistent 状态管理（gr_tracks_db + gr_next_id）
%     - 站级循环: 预测(CV) → GNN关联 → EKF更新 → M/N管理
%     - 尊重量测自身时间戳，不做超前外推
%     - 空扫描处理: 预测 + 老化 + 删除
%
% =========================================================================
% Phase B (V3.0) — 体系级 T2TF: 五模块数据链融合
% =========================================================================
%   背景: 真实数据链环境
%     - 单帧快照: 每包仅含当前瞬时状态，无历史序列
%     - 强制延迟: 数据链传输 8s (加密/排队/中继)
%     - 信息降维: 12字段协议，不含协方差矩阵
%
%   五模块架构:
%     模块一 — 数据链打包发送器 (每8s触发, 12字段报文)
%     模块二 — 数据包延迟队列   (环形缓冲, 容量10)
%     模块三 — 根据先验知识建立数据链估计误差协方差矩阵 (WGS84→ECEF + 静态P=diag(150²,30²))
%     模块四 — 1500帧历史缓冲区 (30s窗口, 时空对齐)
%     模块五 — M/N序贯关联     (3D马氏距离 + 2/3滑窗 + 属性旁路缝合)
%
% =========================================================================
% Phase D — 物理隔离重构: 接收端盲区缓存 + 盲推外推 (Dead Reckoning)
% =========================================================================
%   修复"上帝视角"漏洞: 输出组装不再直接读取无延迟的 gr_tracks_db,
%   盲区目标唯一情报源为数据链报文解包结果 (unpacked_array):
%     - rx_gr_tracks: 接收端独立缓存 (persistent), 双重时间语义
%         .time         — 物理采样时间 (用于盲推 dt 计算)
%         .last_rx_time — 网络接收时间 (用于 15s 超时清理, 唯一清理判据)
%     - 输出抑制与缓存保留解耦: ID 在 t2tf_db 中 (不论 confirmed) 即抑制
%       独立输出 (防重影); 降级/剔除后下一帧无缝恢复 (无闪烁、无空窗)
%     - 盲推外推: pos_ecef += vel_ecef * (current_time - 采样时间),
%       消除 8~16s 链路延迟造成的空间误差, 对齐当前仿真时间步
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
%   system_tracks - 体系级航迹: [platform_tracks(属性已富化), 盲区盲推航迹]
%                   盲区航迹 .id >= 20000, 源自数据链接收缓存 rx_gr_tracks,
%                   位置经盲推外推对齐当前时刻, .time = current_time
%                   平台航迹 .sensor_attrs 可能含地面雷达缝合的属性
%   raw_gr_tracks - 地面雷达确认航迹真值抓取 (gr_tracks_db 内部格式,
%                   .state 6x1 列向量), 仅供 run_fusion.m 离线 3D 诊断快照,
%                   严禁参与实时态势拼接
% =========================================================================

% =========================================================================
% 持久化内存 (跨仿真步保持, 共11个)
% =========================================================================
persistent gr_tracks_db;      % [Phase A] 地面雷达航迹数据库
persistent gr_next_id;         % [Phase A] 地面航迹 ID 生成器
persistent datalink_queue;     % [Phase B] 数据链延迟环形队列
persistent datalink_next_tx;   % [Phase B] 下次数据链传输时刻 (s)
persistent history_buffer;     % [Phase B] 平台航迹历史快照环形缓冲
persistent t2tf_db;            % [Phase B] T2TF 关联假设数据库
persistent t2tf_eval_metrics;  % [Phase C] 离线性能统计: 每数据包4维整型统计量
persistent t2tf_micro_logs;    % [Phase C] 微观埋点: 逐事件详细日志 (Gantt图数据源)
persistent t2tf_raw_gr_logs;   % [Phase C.3] 供离线分析的无删减全量地面航迹
persistent last_raw_log_time;  % [Phase C.3.1] 1Hz 落盘时间锁，防止 I/O 爆炸
persistent rx_gr_tracks;       % [Phase D] 接收端盲区目标缓存 (仅由数据链报文喂入, 物理隔离)

% =========================================================================
% 可配置常量
% =========================================================================
% --- Phase A 常量 ---
GATE_THRESHOLD  = 60;       % (地面雷达跟踪)点-航迹关联统计量关联判定门限
COST_NON_ASSOC  = 60;       % matchpairs 非分配代价
PROCESS_NOISE_Q = 10^2;     % 连续时间白噪声加速度强度 (m/s^2)^2
MISS_DELETE     = 5;        % 连续未关联超此值 -> 删除
HIT_CONFIRM     = 3;        % hit_count 超此值 -> 确认航迹
DT_EPS          = 1e-5;     % 时间差忽略阈值 (s)

% --- Phase B 常量 ---
DATALINK_INTERVAL       = 8.0;      % 数据链发送间隔 (s)
DATALINK_LATENCY        = 8.0;      % 数据链传输延迟 (s)
DATALINK_QUEUE_CAPACITY = 10;       % 环形队列容量 (80s缓冲窗口)
HISTORY_BUFFER_SIZE     = 1500;     % 历史帧缓冲区大小 (30s@50Hz)
SIGMA_POS_RECONSTRUCTED = 150;      % 重构位置标准差 (m)
SIGMA_VEL_RECONSTRUCTED = 30;       % 重构速度标准差 (m/s)
T2TF_WINDOW_N           = 3;        % M/N 滑窗 N
T2TF_WINDOW_M           = 2;        % M/N 滑窗 M
GATE_THRESHOLD_T2TF     = 200;    % chi2(6) 卡方门限 (T2TF关联, 6D马氏距离, 安全网)
%GATE_THRESHOLD_T2TF     = 16.27;    % chi2(3) 卡方门限 (T2TF关联)
T2TF_TIMEOUT            = 15.0;     % 地面航迹超时清理阈值 (s)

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

% --- 重置检查 ---
if isfield(sim_config, 'reset_tracks') && sim_config.reset_tracks
    gr_tracks_db     = [];
    gr_next_id       = 20000;
    datalink_queue   = [];
    datalink_next_tx = [];
    history_buffer   = [];
    t2tf_db          = [];
    t2tf_eval_metrics = [];
    t2tf_micro_logs   = empty_t2tf_micro_events();
    t2tf_raw_gr_logs   = [];
    last_raw_log_time  = -1;
    rx_gr_tracks       = struct([]);  % 空结构体数组锁定类型, 严禁 []

    % ---- [Phase C.3.2] 静默保存轻量级真值与配置 (仅在仿真首步执行一次) ----
    lite_results.sim_config = sim_config;
    if isfield(sim_config, 'ground_truth_ref')
        lite_results.ground_truth = sim_config.ground_truth_ref;
    end
    if ~exist('results', 'dir')
        mkdir('results');
    end
    save('results/sim_results_lite.mat', 'lite_results');
    % 重置时立即覆盖旧微观日志，避免新一轮仿真早期误读上一轮事件。
    save_t2tf_micro_log(t2tf_micro_logs, DATALINK_INTERVAL, ...
        DATALINK_LATENCY, T2TF_WINDOW_M, T2TF_WINDOW_N);
end

% --- 初始化各 persistent 变量 ---
if isempty(gr_tracks_db)
    gr_tracks_db = [];
end
if isempty(gr_next_id)
    gr_next_id = 20000;
end
if isempty(datalink_queue)
    datalink_queue = struct();
    datalink_queue.buffer   = cell(1, DATALINK_QUEUE_CAPACITY);
    datalink_queue.head     = 1;
    datalink_queue.tail     = 1;
    datalink_queue.count    = 0;
    datalink_queue.capacity = DATALINK_QUEUE_CAPACITY;
end
if isempty(datalink_next_tx)
    datalink_next_tx = DATALINK_INTERVAL;  % 首次发送在 t=8s
end
if isempty(history_buffer)
    history_buffer = struct();
    history_buffer.frames    = cell(1, HISTORY_BUFFER_SIZE);
    history_buffer.write_ptr = 1;
    history_buffer.count     = 0;
    history_buffer.capacity  = HISTORY_BUFFER_SIZE;
end
if isempty(t2tf_db)
    t2tf_db = struct('platform_id',{},'ground_id',{},...
        'window',{},'window_ptr',{},'confirmed',{},'last_update_time',{});
end
if isempty(t2tf_micro_logs)
    t2tf_micro_logs = empty_t2tf_micro_events();
end
if isempty(rx_gr_tracks)
    rx_gr_tracks = struct([]);  % persistent 首次进入为 [], 统一锚定为空结构体数组
end

% =========================================================================
% 1. [Phase A] 全局 ECEF 转换
% =========================================================================
all_ecef_tracks = ground_radar_to_ecef(ground_radar_meas, sim_config);

% =========================================================================
% 2. [Phase A] 站级循环: 按雷达站物理隔离处理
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

        % ---- 筛选本站历史航迹 ----
        if isempty(gr_tracks_db)
            stn_track_idx = [];
        else
            stn_track_idx = find(strcmp({gr_tracks_db.source}, station_source));
        end

        % ---- 筛选本站当前帧量测 ----
        if isempty(all_ecef_tracks)
            current_ecef_meas = [];
        else
            meas_mask = [all_ecef_tracks.station_id] == station_id;
            current_ecef_meas = all_ecef_tracks(meas_mask);
        end

        % ---- 情况 B: 空扫描 (采样但无检测) ----
        if isempty(current_ecef_meas)
            gr_tracks_db = predict_and_age_station(gr_tracks_db, stn_track_idx, ...
                meas_time, MISS_DELETE, PROCESS_NOISE_Q, DT_EPS);
            continue;
        end

        % ---- 情况 C: 正常量测 ----
        [gr_tracks_db, gr_next_id] = process_station_meas(gr_tracks_db, ...
            stn_track_idx, current_ecef_meas, meas_time, station_source, ...
            gr_next_id, GATE_THRESHOLD, COST_NON_ASSOC, ...
            PROCESS_NOISE_Q, MISS_DELETE, DT_EPS);
    end
end

% =========================================================================
% 3. [模块四] 存储当前平台航迹到历史缓冲区 (每步执行)
% =========================================================================
history_buffer = store_history_frame(history_buffer, platform_tracks, current_time);

% =========================================================================
% 4. [模块一] 数据链定时发送检查
% =========================================================================
% 使用半步容差防止浮点精度导致漏触发
while current_time >= (datalink_next_tx - sim_config.dt / 2)
    % 打包当前地面雷达确认航迹
    packet = pack_datalink_message(gr_tracks_db, current_time, ...
        HIT_CONFIRM, sim_config);
    if ~isempty(packet)
        datalink_queue = enqueue_packet(datalink_queue, packet);
    end
    datalink_next_tx = datalink_next_tx + DATALINK_INTERVAL;
end

% =========================================================================
% 5. [模块三] 数据链队列消费循环
% =========================================================================
while datalink_queue.count > 0
    % 检查队首报文是否到达预定时间
    pkt = datalink_queue.buffer{datalink_queue.head};
    if isempty(pkt) || pkt.arrival_time > current_time
        break;
    end

    % 出队
    [datalink_queue, pkt] = dequeue_packet(datalink_queue);

    % 消费: 解包 + 协方差重构 + 历史对齐 + M/N关联 + 属性缝合
    % [Phase D] 第5返回值 unpacked_array: 解包后的报文数据, 接收端唯一合法情报源
    [platform_tracks, t2tf_db, eval_stat, micro_events, unpacked_array] = consume_datalink_packet(pkt, ...
        platform_tracks, history_buffer, t2tf_db, current_time, sim_config, ...
        SIGMA_POS_RECONSTRUCTED, SIGMA_VEL_RECONSTRUCTED, ...
        GATE_THRESHOLD_T2TF, T2TF_WINDOW_M, T2TF_WINDOW_N);

    % ---- [Phase D] 刷新接收端盲区目标缓存 rx_gr_tracks ----
    % 双重时间语义:
    %   .time         — 物理采样时间 (来自报文, 用于盲推外推 dt 计算)
    %   .last_rx_time — 网络接收时间 (= current_time, 用于 15s 超时清理)
    % 注意: 此处无条件缓存全部解包目标 (缓存保留与输出抑制解耦,
    %       防重影抑制在模块六组装时按 t2tf_db 成员资格执行)
    for upi = 1:length(unpacked_array)
        entry = unpacked_array(upi);
        entry.last_rx_time = current_time;  % 先补齐字段再赋值, 防 dissimilar structures 崩溃

        rx_idx = [];
        if ~isempty(rx_gr_tracks)
            rx_idx = find([rx_gr_tracks.id] == entry.id, 1);
        end

        if ~isempty(rx_idx)
            rx_gr_tracks(rx_idx) = entry;       % 已存在: 覆盖更新
        elseif isempty(rx_gr_tracks)
            rx_gr_tracks = entry;               % 首元素: 类型锚定
        else
            rx_gr_tracks(end+1) = entry;        % 追加
        end
    end

    % [Phase C] 累积评估统计量并静默保存 (4个整型数, 体积极小)
    if ~isempty(eval_stat) && (eval_stat.expected > 0 || eval_stat.correct > 0 || ...
                               eval_stat.rejected > 0 || eval_stat.false_alarm > 0)
        if isempty(t2tf_eval_metrics)
            t2tf_eval_metrics = eval_stat;
        else
            t2tf_eval_metrics(end+1) = eval_stat;
        end

        % 极速静默覆盖保存 (文件极小, 毫无内存与性能负担)
        if ~exist('results', 'dir')
            mkdir('results');
        end
        save('results/t2tf_metrics_log.mat', 't2tf_eval_metrics');
    end

    % [Phase C] 累积微观事件日志并静默保存 (Gantt图数据源)
    if ~isempty(micro_events)
        if isempty(t2tf_micro_logs)
            t2tf_micro_logs = micro_events;
        else
            t2tf_micro_logs(end+1:end+length(micro_events)) = micro_events;
        end

        if ~exist('results', 'dir')
            mkdir('results');
        end
        save_t2tf_micro_log(t2tf_micro_logs, DATALINK_INTERVAL, ...
            DATALINK_LATENCY, T2TF_WINDOW_M, T2TF_WINDOW_N);
    end
end

% =========================================================================
% 6. 输出组装: 平台航迹(属性已富化) + 接收端盲区航迹盲推拼接 [Phase D]
% =========================================================================

% --- Step 6.1: 真值抓取 raw_gr_tracks (仅供离线 3D 诊断使用) ---
% [Phase D] 物理隔离铁律: gr_tracks_db 是地面站的实时数据库, 载机无权访问。
% 本区块仅为外部离线诊断 (run_fusion.m 1Hz 3D快照 + Phase C.3 落盘) 截留数据,
% 保持 gr_tracks_db 内部格式 (.state 6x1 列向量) 输出;
% ★ 严禁 raw_gr_tracks / gr_tracks_db 参与下方任何 system_tracks 拼接。
raw_gr_tracks = [];

if ~isempty(gr_tracks_db)
    % 基础门限: 提取所有 hit_count >= 3 的确认航迹 (诊断口径, 与历史日志一致)
    confirmed_mask = [gr_tracks_db.hit_count] >= HIT_CONFIRM;
    raw_gr_tracks = gr_tracks_db(confirmed_mask);

    % ---- [Phase C.3] 将本帧全量地面确认航迹静默落盘 (加上 1Hz 时间锁防爆) ----
    % 只有当距离上次记录时间超过 1 秒时，才执行落盘，彻底消除 I/O 爆炸
    if ~isempty(raw_gr_tracks) && (current_time - last_raw_log_time >= 1.0)
        last_raw_log_time = current_time; % 触碰更新时间锁

        % 提取关键字段，保持日志轻量化
        frame_log.time = current_time;
        frame_log.tracks = repmat(struct('id',0,'state',zeros(6,1),'source','','true_id',-1), 1, length(raw_gr_tracks));

        for tr_i = 1:length(raw_gr_tracks)
            frame_log.tracks(tr_i).id     = raw_gr_tracks(tr_i).id;
            frame_log.tracks(tr_i).state  = raw_gr_tracks(tr_i).state;
            frame_log.tracks(tr_i).source = raw_gr_tracks(tr_i).source;

            % 记录真值探针，供分析脚本做单目标剥离追踪
            if isfield(raw_gr_tracks(tr_i), 'target_id_true')
                frame_log.tracks(tr_i).true_id = raw_gr_tracks(tr_i).target_id_true;
            end
        end

        if isempty(t2tf_raw_gr_logs)
            t2tf_raw_gr_logs = frame_log;
        else
            t2tf_raw_gr_logs(end+1) = frame_log;
        end

        if ~exist('results', 'dir')
            mkdir('results');
        end
        save('results/t2tf_raw_gr_log.mat', 't2tf_raw_gr_logs');
    end
end

% --- Step 6.2: [Phase D] 接收端缓存清理 (仅网络超时, 无移交删除) ---
% 唯一判据: 网络接收时间超时 (current_time - last_rx_time > 15s)。
% 绝不做"移交删除": 只要网络未超时, 条目就钉在 rx_gr_tracks 里充当数据锚点,
% 这样 t2tf_db 降级/剔除后, 下一帧可无缝恢复盲推输出 (无闪烁、无空窗)。
if ~isempty(rx_gr_tracks)
    stale_mask = (current_time - [rx_gr_tracks.last_rx_time]) > T2TF_TIMEOUT;
    rx_gr_tracks(stale_mask) = [];
end

% --- 定义唯一的 10 字段白名单空结构体模板 (单一真相来源, 上下游共享) ---
empty_sys_track = struct(...
    'id', [], 'time', [], 'pos_ecef', [], 'vel_ecef', [], 'cov', [], ...
    'status', [], 'source', [], 'contributing_sources', [], ...
    'sensor_attrs', [], 'sensor_batch_bindings', empty_sensor_batch_bindings(), ...
    'target_id_true', []);

% --- Step 6.3: [Phase D] 盲区航迹组装 + 盲推外推 (Dead Reckoning) ---
% 输出抑制 (防重影, 与缓存保留解耦): 地面航迹 ID 若存在于 t2tf_db 中
% (不论 confirmed 与否), 说明它已落入某个平台航迹的卡方波门 → 本机已捕获
% → 静默跳过独立组装, 防止态势图上同一目标出现两个航迹符号。
if isempty(t2tf_db)
    t2tf_ground_ids = [];
else
    t2tf_ground_ids = [t2tf_db.ground_id];
end

gr_system_tracks = repmat(empty_sys_track, 0, 1); % 强制 0×1 列向量
n_rx = length(rx_gr_tracks);
if n_rx > 0
    tmp_tracks = repmat(empty_sys_track, n_rx, 1); % 统一使用模板, 强制 N×1 列向量
    n_out = 0;

    for rxi = 1:n_rx
        rx = rx_gr_tracks(rxi);

        % 防重影抑制: 已进入本机融合视野的目标不独立输出
        if ismember(rx.id, t2tf_ground_ids)
            continue;
        end

        n_out = n_out + 1;

        % ---- 盲推外推: 报文位置是采样时刻的旧位置 (含8s链路延迟),
        %      用报文速度做线性运动学补偿, 对齐到当前仿真时间步 ----
        dt_dr = current_time - rx.time;  % 物理时差 (采样时间语义)

        tmp_tracks(n_out).id       = rx.id;
        tmp_tracks(n_out).time     = current_time;  % 时间戳刷新为当前步
        tmp_tracks(n_out).pos_ecef = rx.pos_ecef(:)' + rx.vel_ecef(:)' * dt_dr;
        tmp_tracks(n_out).vel_ecef = rx.vel_ecef(:)';  % 速度保持不变
        tmp_tracks(n_out).cov      = rx.cov;           % 显式透传重构协方差
        tmp_tracks(n_out).status   = 'confirmed';
        tmp_tracks(n_out).source   = rx.source;
        tmp_tracks(n_out).contributing_sources = {rx.source};
        tmp_tracks(n_out).target_id_true = rx.target_id_true;

        % ---- 分散注入: 将数据链扁平字段精确投递到嵌套 sensor_attrs ----
        attrs = create_empty_sensor_attrs();
        if rx.rcs > 0, attrs.radar_info.rcs_meas = rx.rcs; end
        if rx.type_code > 0
            attrs.radar_info.target_type_code = rx.type_code;
            attrs.esm_info.target_type_code = rx.type_code;
        end
        if ~isempty(rx.model_name), attrs.esm_info.model_name = rx.model_name; end
        if rx.iff_code > 0, attrs.iff_code = rx.iff_code; end
        tmp_tracks(n_out).sensor_attrs = attrs;
    end

    if n_out > 0
        gr_system_tracks = tmp_tracks(1:n_out); % 切片后依然是 N×1 列向量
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

% =========================================================================
% 7. [模块五] t2tf_db 清理 — 双重标准
% =========================================================================
% 平台航迹: 即时清理 (实时, 无延迟)
% 地面航迹: 超时清理 (15s, 防止"遗书"报文到达前销毁账本)
t2tf_db = cleanup_t2tf_db(t2tf_db, platform_tracks, current_time, T2TF_TIMEOUT);

end

function bindings = empty_sensor_batch_bindings()
bindings = repmat(struct('sensor_id', 0, 'sensor_name', '', ...
    'sensor_batch_id', 0, 'platform_fusion_batch_id', 0, ...
    'last_association_time', NaN, ...
    'association_count', 0), 0, 1);
end

% =========================================================================
% 局部辅助函数 1: 预测本站航迹至 meas_time [Phase A]
% =========================================================================
function gr_tracks_db = predict_station_tracks(gr_tracks_db, stn_track_idx, ...
    meas_time, PROCESS_NOISE_Q, DT_EPS)

if isempty(stn_track_idx)
    return;
end

for i_local = 1:length(stn_track_idx)
    idx = stn_track_idx(i_local);

    dt = meas_time - gr_tracks_db(idx).time;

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
    gr_tracks_db(idx).state = F * gr_tracks_db(idx).state;
    gr_tracks_db(idx).cov   = F * gr_tracks_db(idx).cov * F' + Qd;
    gr_tracks_db(idx).cov   = (gr_tracks_db(idx).cov + gr_tracks_db(idx).cov') / 2;

    % 更新航迹时间戳至预测时刻
    gr_tracks_db(idx).time = meas_time;
end
end

% =========================================================================
% 局部辅助函数 2: 站内 GNN 数据关联 [Phase A] — 6D 马氏距离
% =========================================================================
% 2026-07-14: 从 3D(仅位置) 升级为 6D(位置+速度)。
% 利用多普勒径向速度在交叉瞬间的巨大差异撑爆马氏距离, 从物理源头掐灭航迹互换。
% GATE_THRESHOLD=60 对 chi2_6(0.999)≈22.46 仍为安全宽容门限, 保持不变。
% =========================================================================
function [assignments, unassoc_track_local, unassoc_meas_local] = ...
    associate_station(stn_tracks, current_ecef_meas, GATE_THRESHOLD, COST_NON_ASSOC)

n_tracks = length(stn_tracks);
n_meas   = length(current_ecef_meas);

cost_matrix = inf(n_tracks, n_meas);

for i = 1:n_tracks
    z_pred = stn_tracks(i).state(1:6);        % 6x1 预测状态 [X;Y;Z;Vx;Vy;Vz]
    P_pred = stn_tracks(i).cov(1:6, 1:6);     % 6x6 预测状态协方差

    for j = 1:n_meas
        z_meas = [current_ecef_meas(j).pos_ecef(:); ...
                  current_ecef_meas(j).vel_ecef(:)];   % 6x1 量测状态
        R_meas = current_ecef_meas(j).cov(1:6, 1:6);    % 6x6 量测协方差

        innovation = z_meas - z_pred;          % 6x1 新息
        S = P_pred + R_meas;                   % 6x6 残差协方差

        d2 = innovation' * (S \ innovation);   % 6维马氏距离平方

        if d2 <= GATE_THRESHOLD
            cost_matrix(i, j) = d2;
        end
    end
end

% Hungarian 最优匹配
[assignments, ~] = matchpairs(cost_matrix, COST_NON_ASSOC);

% 提取未匹配索引
if isempty(assignments)
    matched_track_idx = [];
    matched_meas_idx  = [];
else
    matched_track_idx = assignments(:, 1);
    matched_meas_idx  = assignments(:, 2);
end

unassoc_track_local = setdiff(1:n_tracks, matched_track_idx);
unassoc_meas_local  = setdiff(1:n_meas,  matched_meas_idx);
end

% =========================================================================
% 局部辅助函数 3: 情况 C 完整流水线 [Phase A, 修改: +sensor_attrs]
% =========================================================================
function [gr_tracks_db, gr_next_id] = process_station_meas(gr_tracks_db, ...
    stn_track_idx, current_ecef_meas, meas_time, station_source, ...
    gr_next_id, GATE_THRESHOLD, COST_NON_ASSOC, ...
    PROCESS_NOISE_Q, MISS_DELETE, DT_EPS)

% ---- Step 2: 预测本站航迹至 meas_time ----
gr_tracks_db = predict_station_tracks(gr_tracks_db, stn_track_idx, ...
    meas_time, PROCESS_NOISE_Q, DT_EPS);

% ---- Step 3: GNN 关联 ----
if isempty(stn_track_idx)
    stn_tracks = [];
else
    stn_tracks = gr_tracks_db(stn_track_idx);
end

if isempty(stn_tracks)
    assignments     = [];
    unassoc_track_local = [];
    unassoc_meas_local  = 1:length(current_ecef_meas);
else
    [assignments, unassoc_track_local, unassoc_meas_local] = ...
        associate_station(stn_tracks, current_ecef_meas, ...
        GATE_THRESHOLD, COST_NON_ASSOC);
end

% ---- Step 4: 线性卡尔曼更新 (H = I_{6x6}) ----
for a = 1:size(assignments, 1)
    track_local_idx = assignments(a, 1);
    meas_local_idx  = assignments(a, 2);

    global_idx = stn_track_idx(track_local_idx);

    z = [current_ecef_meas(meas_local_idx).pos_ecef';
         current_ecef_meas(meas_local_idx).vel_ecef'];
    R = current_ecef_meas(meas_local_idx).cov;

    x_pred = gr_tracks_db(global_idx).state;
    P_pred = gr_tracks_db(global_idx).cov;

    K = P_pred / (P_pred + R);

    gr_tracks_db(global_idx).state = x_pred + K * (z - x_pred);

    P_new = P_pred - K * P_pred;
    gr_tracks_db(global_idx).cov = (P_new + P_new') / 2;

    gr_tracks_db(global_idx).time       = meas_time;
    gr_tracks_db(global_idx).miss_count = 0;
    gr_tracks_db(global_idx).hit_count  = gr_tracks_db(global_idx).hit_count + 1;

    % [Phase C] 刷新真值ID (上帝探针: 关联更新时顺手同步, 仅评估用)
    if isfield(current_ecef_meas(meas_local_idx), 'target_id_true')
        gr_tracks_db(global_idx).target_id_true = current_ecef_meas(meas_local_idx).target_id_true;
    end

    % [Phase B] 更新 sensor_attrs: 用最新量测刷新属性
    gr_tracks_db(global_idx) = update_sensor_attrs_from_meas(...
        gr_tracks_db(global_idx), current_ecef_meas(meas_local_idx));
end

% ---- Step 5.1: 新生航迹 (未匹配的本站量测) ----
for j_local = unassoc_meas_local
    new_track.id         = gr_next_id;
    gr_next_id           = gr_next_id + 1;
    new_track.state      = [current_ecef_meas(j_local).pos_ecef';
                            current_ecef_meas(j_local).vel_ecef'];
    new_track.cov        = current_ecef_meas(j_local).cov;
    new_track.time       = meas_time;
    new_track.hit_count  = 1;
    new_track.miss_count = 0;
    new_track.source     = station_source;

    % [Phase C] 存储真值ID (上帝探针: 新生航迹携带真值, 供数据链打包评估)
    if isfield(current_ecef_meas(j_local), 'target_id_true')
        new_track.target_id_true = current_ecef_meas(j_local).target_id_true;
    else
        new_track.target_id_true = -1;
    end

    % [Phase B] 初始化 sensor_attrs (sentinel值, 地面雷达不可得则填-1/'')
    new_track.sensor_attrs = struct('rcs', -1, 'type_code', -1, ...
        'iff_code', -1, 'model_name', '');
    new_track = update_sensor_attrs_from_meas(new_track, current_ecef_meas(j_local));

    if isempty(gr_tracks_db)
        gr_tracks_db = new_track;
    else
        gr_tracks_db(end+1) = new_track;
    end
end

% ---- Step 5.2: 航迹老化 (未匹配的本站已有航迹) ----
for i_local = unassoc_track_local
    global_idx = stn_track_idx(i_local);
    gr_tracks_db(global_idx).miss_count = gr_tracks_db(global_idx).miss_count + 1;
end

% ---- Step 5.3: 全局航迹删除 ----
if ~isempty(gr_tracks_db)
    delete_mask = [gr_tracks_db.miss_count] > MISS_DELETE;
    gr_tracks_db(delete_mask) = [];
end
end

% =========================================================================
% 局部辅助函数 3a: 从 ECEF 量测更新 gr_tracks_db 条目的 sensor_attrs [Phase B]
% =========================================================================
function track = update_sensor_attrs_from_meas(track, ecef_meas)
% 从 ECEF 量测中提取属性, 覆盖到航迹的 sensor_attrs
% 地面雷达不可得的属性保留 sentinel 值 (-1 或 '')

if ~isfield(ecef_meas, 'attributes')
    return;
end
attrs = ecef_meas.attributes;

if isfield(attrs, 'rcs_meas') && ~isempty(attrs.rcs_meas)
    track.sensor_attrs.rcs = attrs.rcs_meas;
end
% 地面雷达不提供 type_code/iff_code/model_name, 保持 sentinel 值
end

% =========================================================================
% 局部辅助函数 4: 空扫描处理 [Phase A]
% =========================================================================
function gr_tracks_db = predict_and_age_station(gr_tracks_db, stn_track_idx, ...
    meas_time, MISS_DELETE, PROCESS_NOISE_Q, DT_EPS)

if isempty(stn_track_idx)
    return;
end

gr_tracks_db = predict_station_tracks(gr_tracks_db, stn_track_idx, ...
    meas_time, PROCESS_NOISE_Q, DT_EPS);

for i_local = 1:length(stn_track_idx)
    idx = stn_track_idx(i_local);
    gr_tracks_db(idx).miss_count = gr_tracks_db(idx).miss_count + 1;
end

if ~isempty(gr_tracks_db)
    delete_mask = [gr_tracks_db.miss_count] > MISS_DELETE;
    gr_tracks_db(delete_mask) = [];
end
end

% =========================================================================
% 局部辅助函数 5: 数据链报文打包 [模块一]
% =========================================================================
function packet = pack_datalink_message(gr_tracks_db, current_time, ...
    HIT_CONFIRM, sim_config)
% PACK_DATALINK_MESSAGE 将确认地面航迹打包为 12 字段数据链报文
%
% 12字段协议: id, time, lon, lat, alt, speed, heading, pitch,
%              rcs, type_code, iff_code, model_name

packet = [];

% 筛选确认航迹
if isempty(gr_tracks_db)
    return;
end
confirmed_idx = find([gr_tracks_db.hit_count] >= HIT_CONFIRM);
if isempty(confirmed_idx)
    return;
end

n_confirmed = length(confirmed_idx);
tracks_msg = repmat(struct(...
    'id', 0, 'time', 0, ...
    'lon', 0, 'lat', 0, 'alt', 0, ...
    'speed', 0, 'heading', 0, 'pitch', 0, ...
    'rcs', -1, 'type_code', -1, 'iff_code', -1, 'model_name', '', ...
    'target_id_true', -1), ...  % ★ 上帝探针: 真值ID (仅离线评估, 绝对禁止用于关联!)
    1, n_confirmed);

ref_lla = sim_config.ref_lla;

for t_idx = 1:n_confirmed
    i = confirmed_idx(t_idx);
    state = gr_tracks_db(i).state;  % [x,y,z,vx,vy,vz]'

    % --- 位置: ECEF -> WGS-84 ---
    [lat, lon, alt] = ecef_to_wgs84(state(1), state(2), state(3));

    % --- 速度: ECEF -> NED -> speed/heading/pitch ---
    % 使用 ref_lla 的 NED 旋转矩阵
    vel_ecef = state(4:6);
    R_ned = get_ned_rotation_matrix(ref_lla);
    vel_ned = R_ned * vel_ecef;  % [vn; ve; vd]

    vn = vel_ned(1);
    ve = vel_ned(2);
    vd = vel_ned(3);

    speed   = sqrt(vn^2 + ve^2 + vd^2);
    heading = atan2(ve, vn) * 180 / pi;              % 北偏东 (deg)
    if heading < 0
        heading = heading + 360;
    end
    % 俯仰: 上升为正, 下降为负
    if speed > 1e-6
        pitch = atan2(-vd, sqrt(vn^2 + ve^2)) * 180 / pi;
    else
        pitch = 0;
    end

    % --- 属性 (缺失填 sentinel) ---
    rcs        = gr_tracks_db(i).sensor_attrs.rcs;
    type_code  = gr_tracks_db(i).sensor_attrs.type_code;
    iff_code   = gr_tracks_db(i).sensor_attrs.iff_code;
    model_name = gr_tracks_db(i).sensor_attrs.model_name;

    % --- 组装 12 字段 ---
    tracks_msg(t_idx).id         = gr_tracks_db(i).id;
    tracks_msg(t_idx).time       = current_time;
    tracks_msg(t_idx).lon        = lon;
    tracks_msg(t_idx).lat        = lat;
    tracks_msg(t_idx).alt        = alt;
    tracks_msg(t_idx).speed      = speed;
    tracks_msg(t_idx).heading    = heading;
    tracks_msg(t_idx).pitch      = pitch;
    tracks_msg(t_idx).rcs        = rcs;
    tracks_msg(t_idx).type_code  = type_code;
    tracks_msg(t_idx).iff_code   = iff_code;
    tracks_msg(t_idx).model_name = model_name;

    % ★ 上帝探针: 携带真值ID (仅供离线评估脚本读取, 绝对禁止参与马氏距离/滑窗逻辑!)
    if isfield(gr_tracks_db(i), 'target_id_true')
        tracks_msg(t_idx).target_id_true = gr_tracks_db(i).target_id_true;
    else
        tracks_msg(t_idx).target_id_true = -1;
    end
end

% --- 构建报文 ---
packet.sample_time  = current_time;
packet.arrival_time = current_time + 8.0;  % 强制 8s 延迟
packet.tracks       = tracks_msg;
end

% =========================================================================
% 局部辅助函数 5a: 获取 NED 旋转矩阵 [模块一]
% =========================================================================
function R = get_ned_rotation_matrix(ref_lla)
% 返回旋转矩阵 R, 满足 vel_ned = R * vel_ecef
lat_rad = ref_lla(1) * pi / 180;
lon_rad = ref_lla(2) * pi / 180;

R = [-sin(lat_rad)*cos(lon_rad), -sin(lat_rad)*sin(lon_rad),  cos(lat_rad);
     -sin(lon_rad),               cos(lon_rad),                0;
     -cos(lat_rad)*cos(lon_rad), -cos(lat_rad)*sin(lon_rad), -sin(lat_rad)];
end

% =========================================================================
% 局部辅助函数 6: 数据链入队 [模块二]
% =========================================================================
function datalink_queue = enqueue_packet(datalink_queue, packet)

if datalink_queue.count >= datalink_queue.capacity
    % 队列溢出: 丢弃最旧报文 (正常情况下不应发生, 10容量=80s缓冲)
    warning('[run_system_fusion] 数据链队列溢出! 丢弃最旧报文 (arrival_time=%.1f).', ...
        datalink_queue.buffer{datalink_queue.head}.arrival_time);
    datalink_queue.head = mod(datalink_queue.head, datalink_queue.capacity) + 1;
    datalink_queue.count = datalink_queue.count - 1;
end

datalink_queue.buffer{datalink_queue.tail} = packet;
datalink_queue.tail = mod(datalink_queue.tail, datalink_queue.capacity) + 1;
datalink_queue.count = datalink_queue.count + 1;
end

% =========================================================================
% 局部辅助函数 7: 数据链出队 [模块二]
% =========================================================================
function [datalink_queue, packet] = dequeue_packet(datalink_queue)

packet = [];
if datalink_queue.count == 0
    return;
end

packet = datalink_queue.buffer{datalink_queue.head};
datalink_queue.buffer{datalink_queue.head} = [];
datalink_queue.head = mod(datalink_queue.head, datalink_queue.capacity) + 1;
datalink_queue.count = datalink_queue.count - 1;
end

% =========================================================================
% 局部辅助函数 8: 存储历史帧 [模块四]
% =========================================================================
function history_buffer = store_history_frame(history_buffer, platform_tracks, current_time)

if isempty(platform_tracks)
    frame.platform_tracks = [];
else
    % struct 数组赋值触发 MATLAB 写时复制, 确保独立副本
    frame.platform_tracks = platform_tracks;
end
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
% 从缓冲区中检索最接近 target_time 的那一帧平台航迹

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
function [platform_tracks, t2tf_db, eval_stat, micro_events, unpacked_array] = consume_datalink_packet(packet, ...
    platform_tracks, history_buffer, t2tf_db, current_time, sim_config, ...
    SIGMA_POS_RECONSTRUCTED, SIGMA_VEL_RECONSTRUCTED, ...
    GATE_THRESHOLD_T2TF, T2TF_WINDOW_M, T2TF_WINDOW_N)

if isempty(packet) || ~isfield(packet, 'tracks') || isempty(packet.tracks)
    eval_stat    = [];
    micro_events = empty_t2tf_micro_events();
    unpacked_array = struct([]);  % [Phase D] 防崩溃空返回
    return;
end

sample_time = packet.sample_time;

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
unpacked_array = struct([]);
gr_ids_in_packet = zeros(1, n_gr);

for i = 1:n_gr
    msg = packet.tracks(i);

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

    unpacked_array(i).pos_ecef   = pos_ecef;
    unpacked_array(i).vel_ecef   = vel_ecef;
    unpacked_array(i).cov        = P_reconstructed;
    unpacked_array(i).id         = msg.id;
    unpacked_array(i).time       = msg.time;
    unpacked_array(i).rcs        = msg.rcs;
    unpacked_array(i).type_code  = msg.type_code;
    unpacked_array(i).iff_code   = msg.iff_code;
    unpacked_array(i).model_name = msg.model_name;
    unpacked_array(i).source     = sprintf('GR_datalink_%d', msg.id);
    unpacked_array(i).target_id_true = msg.target_id_true;

    gr_ids_in_packet(i) = msg.id;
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
% STEP 3: 已确认绑定直分配 + 未绑定目标的全局最优分配
% =========================================================================
% 已通过M/N确认的 ground_id <-> platform_id 是稳定绑定。只要两端ID
% 本数据包/历史快照中仍存在，后续直接写回该系统航迹，不再进入波门
% 或匈牙利竞争；剩余未绑定行列才执行常规关联。
forced_assignments = confirmed_t2tf_assignments( ...
    t2tf_db, packet.tracks, hist_tracks);
solver_cost_matrix = cost_matrix;
if ~isempty(forced_assignments)
    solver_cost_matrix(forced_assignments(:, 1), :) = inf;
    solver_cost_matrix(:, forced_assignments(:, 2)) = inf;
end
[solver_assignments, ~, ~] = matchpairs( ...
    solver_cost_matrix, GATE_THRESHOLD_T2TF + 1);
assignments = [forced_assignments; solver_assignments];
unassoc_gr = setdiff((1:n_gr)', assignments(:, 1), 'stable');
unassoc_plat = setdiff((1:n_hist)', assignments(:, 2), 'stable'); %#ok<NASGU>

% 构建匹配对快速查找表: (gr_id → plat_id)
matched_gr_ids  = zeros(1, size(assignments, 1));
matched_plat_ids = zeros(1, size(assignments, 1));
for a = 1:size(assignments, 1)
    matched_gr_ids(a)   = packet.tracks(assignments(a, 1)).id;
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

    % --- 上帝探针离线评估 (仅统计, 绝不参与关联逻辑) ---
    if gr_true_id > 0
        is_expected = false;
        for ht_idx = 1:n_hist
            if isfield(hist_tracks(ht_idx), 'target_id_true') && ...
               hist_tracks(ht_idx).target_id_true == gr_true_id
                is_expected = true;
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
            micro_event.sample_time = sample_time;
            micro_event.true_id     = gr_true_id;
            micro_event.ground_id   = msg.id;
            micro_event.platform_id = platform_id;
            micro_event.d2          = best_d2;
            micro_event.status      = 'correct';
            micro_event.platform_true_id = platform_true_id;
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
            micro_event.sample_time = sample_time;
            micro_event.true_id     = gr_true_id;
            micro_event.ground_id   = msg.id;
            micro_event.platform_id = platform_id;
            micro_event.d2          = best_d2;
            micro_event.status      = 'false_alarm';
            micro_event.platform_true_id = platform_true_id;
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

    % --- 更新 t2tf_db 滑窗: 推入 true ---
    t2tf_db = find_or_create_t2tf_entry(t2tf_db, platform_id, msg.id, current_time);
    for e = 1:length(t2tf_db)
        if t2tf_db(e).platform_id == platform_id && ...
           t2tf_db(e).ground_id == msg.id
            t2tf_db(e).last_update_time = current_time;
            t2tf_db(e).window(t2tf_db(e).window_ptr) = true;
            t2tf_db(e).window_ptr = mod(t2tf_db(e).window_ptr, T2TF_WINDOW_N) + 1;

            if sum(t2tf_db(e).window) >= T2TF_WINDOW_M
                t2tf_db(e).confirmed = true;

                % 属性旁路缝合
                platform_tracks = stitch_attributes(platform_tracks, ...
                    platform_id, unpacked);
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
        for ht_idx = 1:n_hist
            if isfield(hist_tracks(ht_idx), 'target_id_true') && ...
               hist_tracks(ht_idx).target_id_true == gr_true_id
                is_expected = true;
                eval_expected = eval_expected + 1;
                break;
            end
        end

        if is_expected
            eval_rejected = eval_rejected + 1;
            min_d2 = min(cost_matrix(gr_idx, :));  % 该地面航迹的最小马氏距离

            micro_event = t2tf_micro_event_template();
            micro_event.time        = current_time;
            micro_event.sample_time = sample_time;
            micro_event.true_id     = gr_true_id;
            micro_event.ground_id   = msg.id;
            micro_event.platform_id = -1;
            micro_event.d2          = min_d2;
            micro_event.status      = 'rejected';
            micro_event.platform_true_id = -1;
            micro_event.ground_pos_ecef  = unpacked.pos_ecef;
            micro_event.window_str       = '';
            micro_events(end+1)     = micro_event;
        end
    end
end

% =========================================================================
% STEP 4C: 全局罚机制 — 数据包内地面航迹未匹配到历史配对平台则推false
% =========================================================================
% 修复"状态机冻结Bug": 地面航迹G从上帧的平台A切换到本帧的平台B时,
% (A,G)条目必须被罚false; 否则G换回A瞬间绕过M/N校验直接confirmed。
for e = 1:length(t2tf_db)
    gr_id = t2tf_db(e).ground_id;
    if ~ismember(gr_id, gr_ids_in_packet)
        continue;  % 不在本数据包内, 不罚
    end

    plat_id = t2tf_db(e).platform_id;

    % 检查 (plat_id, gr_id) 是否在本帧匈牙利结果中
    pair_matched = false;
    for k = 1:length(matched_gr_ids)
        if matched_gr_ids(k) == gr_id && matched_plat_ids(k) == plat_id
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
        end
    end
end

% =========================================================================
% STEP 4D: 为所有微观埋点事件回填滑窗状态字符串 (所有t2tf_db更新完成后)
% =========================================================================
for m = 1:length(micro_events)
    curr_gr   = micro_events(m).ground_id;
    curr_plat = micro_events(m).platform_id;
    win_str   = '[无记录]';
    window_hits = 0;
    association_confirmed = false;

    for e = 1:length(t2tf_db)
        if t2tf_db(e).ground_id == curr_gr
            if curr_plat == -1
                % 仅为旧版界面保留窗口字符串；rejected 没有确定配对，
                % 精确字段 window_hits/association_confirmed 保持默认值。
                w = t2tf_db(e).window;
                w_strs = {'❌', '❌', '❌'};
                w_strs(w) = {'✅'};
                win_str = sprintf('[%s %s %s]', w_strs{1}, w_strs{2}, w_strs{3});
                break;
            elseif t2tf_db(e).platform_id == curr_plat
                w = t2tf_db(e).window;
                window_hits = sum(w);
                w_strs = {'❌', '❌', '❌'};
                w_strs(w) = {'✅'};
                win_str = sprintf('[%s %s %s]', w_strs{1}, w_strs{2}, w_strs{3});
                association_confirmed = logical(t2tf_db(e).confirmed);
                break;
            end
        end
    end
    micro_events(m).window_str = win_str;
    micro_events(m).window_hits = window_hits;
    micro_events(m).association_confirmed = association_confirmed;
end

% =========================================================================
% ★ 性能统计埋点：停止秒表并计算算法净耗时 (毫秒)
% =========================================================================
algo_time_ms = toc(algo_timer_start) * 1000;

% --- 汇总本帧统计结果并返回 ---
eval_stat = struct('time', current_time, ...
                   'expected', eval_expected, ...
                   'correct', eval_correct, ...
                   'rejected', eval_rejected, ...
                   'false_alarm', eval_false, ...
                   'algo_time_ms', algo_time_ms);
end

function assignments = confirmed_t2tf_assignments( ...
        t2tf_db, ground_tracks, platform_tracks)
%CONFIRMED_T2TF_ASSIGNMENTS 将仍然有效的确定绑定转换为一对一直分配。
assignments = zeros(0, 2);
if isempty(t2tf_db) || isempty(ground_tracks) || isempty(platform_tracks)
    return;
end
confirmed_index = find([t2tf_db.confirmed]);
if isempty(confirmed_index)
    return;
end

% 若历史状态中意外残留冲突绑定，优先采用最近更新的一对，其他条目
% 留给后续全局罚机制降级，避免同一局部航迹被直接分给两条系统航迹。
[~, order] = sort([t2tf_db(confirmed_index).last_update_time], 'descend');
confirmed_index = confirmed_index(order);
ground_id = [ground_tracks.id];
platform_id = [platform_tracks.id];
ground_claimed = false(1, numel(ground_tracks));
platform_claimed = false(1, numel(platform_tracks));
for entry_index = confirmed_index
    ground_index = find(ground_id == ...
        t2tf_db(entry_index).ground_id, 1, 'first');
    platform_index = find(platform_id == ...
        t2tf_db(entry_index).platform_id, 1, 'first');
    if isempty(ground_index) || isempty(platform_index) || ...
            ground_claimed(ground_index) || ...
            platform_claimed(platform_index)
        continue;
    end
    assignments(end + 1, :) = [ground_index, platform_index]; %#ok<AGROW>
    ground_claimed(ground_index) = true;
    platform_claimed(platform_index) = true;
end
end

% =========================================================================
% 局部辅助函数 11: 查找或创建 t2tf_db 条目 [模块五]
% =========================================================================
function t2tf_db = find_or_create_t2tf_entry(t2tf_db, platform_id, ground_id, current_time)

% 查找已有条目
for i = 1:length(t2tf_db)
    if t2tf_db(i).platform_id == platform_id && ...
       t2tf_db(i).ground_id == ground_id
        return;
    end
end

% 创建新条目
new_entry.platform_id      = platform_id;
new_entry.ground_id        = ground_id;
new_entry.window           = false(1, 3);
new_entry.window_ptr       = 1;
new_entry.confirmed        = false;
new_entry.last_update_time = current_time;

if isempty(t2tf_db)
    t2tf_db = new_entry;
else
    t2tf_db(end+1) = new_entry;
end
end

% =========================================================================
% 局部辅助函数 12: 属性旁路缝合 [模块五] — 分散注入版
% =========================================================================
function platform_tracks = stitch_attributes(platform_tracks, platform_id, unpacked)
% STITCH_ATTRIBUTES 将地面航迹的高价值属性缝合到平台航迹
%
% ★ 绝对禁止修改: pos_ecef, vel_ecef, cov (不做 CI 运动学融合!)
% ★ 仅缝合: sensor_attrs + contributing_sources
% ★ 分散注入: 数据链扁平字段 → 嵌套 sensor_attrs 子结构
% ★ Sentinel 覆盖规则: 有效值不被 -1/'' 覆盖

% 查找平台航迹
pt_idx = find([platform_tracks.id] == platform_id);
if isempty(pt_idx)
    return;
end

% 确保 sensor_attrs 为完整嵌套模板 (补齐平台侧可能缺失的子结构)
platform_tracks(pt_idx).sensor_attrs = ...
    ensure_nested_sensor_attrs(platform_tracks(pt_idx).sensor_attrs);

% 确保 contributing_sources 字段存在
if ~isfield(platform_tracks(pt_idx), 'contributing_sources') || ...
   isempty(platform_tracks(pt_idx).contributing_sources)
    platform_tracks(pt_idx).contributing_sources = {};
end

sa = platform_tracks(pt_idx).sensor_attrs;

% --- 分散注入: 将数据链扁平字段精确投递到嵌套子结构 ---
% rcs → radar_info.rcs_meas (平台缺失或无效时用地面值补全)
if ~isfield(sa.radar_info, 'rcs_meas') || isempty(sa.radar_info.rcs_meas) || sa.radar_info.rcs_meas <= 0
    if unpacked.rcs > 0
        sa.radar_info.rcs_meas = unpacked.rcs;
    end
end

% type_code → radar_info.target_type_code + esm_info.target_type_code
if ~isfield(sa.radar_info, 'target_type_code') || isempty(sa.radar_info.target_type_code) || sa.radar_info.target_type_code <= 0
    if unpacked.type_code > 0
        sa.radar_info.target_type_code = unpacked.type_code;
    end
end
if ~isfield(sa.esm_info, 'target_type_code') || isempty(sa.esm_info.target_type_code) || sa.esm_info.target_type_code <= 0
    if unpacked.type_code > 0
        sa.esm_info.target_type_code = unpacked.type_code;
    end
end

% model_name → esm_info.model_name
if ~isfield(sa.esm_info, 'model_name') || isempty(sa.esm_info.model_name)
    if ~isempty(unpacked.model_name)
        sa.esm_info.model_name = unpacked.model_name;
    end
end

% iff_code → 顶层字段 (与 create_empty_sensor_attrs 模板对齐)
if ~isfield(sa, 'iff_code') || isempty(sa.iff_code) || sa.iff_code <= 0
    if unpacked.iff_code > 0
        sa.iff_code = unpacked.iff_code;
    end
end

platform_tracks(pt_idx).sensor_attrs = sa;

% --- contributing_sources: 追加重叠来源 ---
cs = platform_tracks(pt_idx).contributing_sources;
if ~any(strcmp(cs, unpacked.source))
    cs{end+1} = unpacked.source;
    platform_tracks(pt_idx).contributing_sources = cs;
end
end

% =========================================================================
% 局部辅助函数 13: 清理 t2tf_db [模块五]
% =========================================================================
function t2tf_db = cleanup_t2tf_db(t2tf_db, platform_tracks, current_time, T2TF_TIMEOUT)
% CLEANUP_T2TF_DB 混合生命周期清理
%
% 双重标准:
%   条件1 - 平台航迹即时清理: 平台实时无延迟, ID消失立即删除
%   条件2 - 地面航迹超时清理: 8s数据链延迟, 用 last_update_time 判定
%           (绝不依赖 gr_tracks_db 实时状态!)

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
% 局部辅助函数 14: 创建标准的嵌套 sensor_attrs 模板 [Phase D 接口清洗]
% =========================================================================
function attrs = create_empty_sensor_attrs()
    % 创建标准的嵌套 sensor_attrs 模板，缺省值统一为 -1 或空字符串
    attrs.radar_info = struct('rcs_meas', -1, 'target_type_code', -1);
    attrs.eoir_info  = struct('target_type_code', -1);
    attrs.esm_info   = struct('freq', -1, 'pri', -1, 'pw', -1, ...
        'emitter_type', '', 'confidence', 0, 'affiliation_code', -1, ...
        'target_type_code', -1, 'model_name', '');
    attrs.adi_info   = [];
    attrs.tcas_info  = struct('alert_level', 'none', 'tau_estimate', -1, ...
        'alert_type_code', -1, 'sl_level', -1);
    attrs.adsb_info  = struct('icao_code', '', 'callsign', '', ...
        'type_code_adsb', -1, 'nic', -1, 'nacv', -1);
    attrs.iff_code   = -1;
end

% =========================================================================
% 局部辅助函数 15: 确保 sensor_attrs 的嵌套子结构完整 [Phase D 接口清洗]
% =========================================================================
function sa = ensure_nested_sensor_attrs(sa_in)
    % 以 create_empty_sensor_attrs 为蓝本，补齐现有 sensor_attrs
    % 中可能缺失的子结构体字段，保留已有有效值。
    template = create_empty_sensor_attrs();
    if isempty(sa_in) || ~isstruct(sa_in)
        sa = template;
        return;
    end
    sa = sa_in;
    sub_fields = fieldnames(template);
    for f = 1:length(sub_fields)
        fn = sub_fields{f};
        if ~isfield(sa, fn) || isempty(sa.(fn))
            sa.(fn) = template.(fn);
        end
    end
end

% =========================================================================
% 局部辅助函数 16: T2TF 微观事件统一模板 [Phase C 精确 RMSE]
% =========================================================================
function event = t2tf_micro_event_template()
event = struct( ...
    'time', NaN, ...                         % 数据包到达/消费时刻
    'sample_time', NaN, ...                  % 数据包物理采样时刻
    'true_id', -1, ...
    'ground_id', -1, ...
    'platform_id', -1, ...
    'd2', Inf, ...
    'status', '', ...
    'platform_true_id', -1, ...
    'window_str', '', ...
    'window_hits', 0, ...
    'association_confirmed', false, ...
    'ground_pos_ecef', [NaN NaN NaN], ...
    'platform_assoc_pos_ecef', [NaN NaN NaN], ...
    'platform_assoc_vel_ecef', [NaN NaN NaN], ...
    'platform_state_time', NaN);
end

% =========================================================================
% 局部辅助函数 17: 创建字段顺序固定的空微观事件数组
% =========================================================================
function events = empty_t2tf_micro_events()
events = repmat(t2tf_micro_event_template(), 1, 0);
end

% =========================================================================
% 局部辅助函数 18: 保存带 schema 元数据的微观日志
% =========================================================================
function save_t2tf_micro_log(t2tf_micro_logs, datalink_interval, ...
        datalink_latency, window_m, window_n)
t2tf_micro_log_meta = struct( ...
    'schema_version', 2, ...
    'time_semantics', 'packet_arrival_time', ...
    'rmse_time_field', 'sample_time', ...
    'rmse_position_field', 'platform_assoc_pos_ecef', ...
    'datalink_interval_s', datalink_interval, ...
    'datalink_latency_s', datalink_latency, ...
    'window_m', window_m, ...
    'window_n', window_n);
save('results/t2tf_micro_log.mat', ...
    't2tf_micro_logs', 't2tf_micro_log_meta');
end
