# 体系级融合模块 (Phase A) 编码指令白皮书

> **版本**：V2.2（最终版）  
> **日期**：2026-07-03  
> **执行对象**：编程 Agent / 算法开发者  
> **任务目标**：在 `run_system_fusion.m` 内部实现一套**物理独立、按雷达站隔离的地面雷达航迹跟踪子系统**

---

## 0. 项目约定速查

| 项目 | 约定 |
|---|---|
| 状态向量排列 | `[x, y, z, vx, vy, vz]`（先位置后速度，**非交错排列**） |
| 坐标系 | ECEF 地心地固坐标系 |
| 单位 | 距离 m，速度 m/s，时间 s |
| 编程范式 | 纯函数式，使用 struct 传递数据，使用 `persistent` 保持状态 |
| 地面航迹 ID 起始 | **20000**（严禁与平台航迹 ID 冲突） |

---

## 1. 核心原则

### 1.1 时空因果性

地面雷达的跟踪滤波必须在**量测自身的历史时间戳**下完成，严禁在此时将地面航迹强行外推至载机当前仿真时间 `t`。

> **设计说明**：地面雷达量测带有 `datalink_latency`（默认 8 s），到达本机时描述的是过去时刻的目标状态。Phase A 在 `meas_time`（量测时间）下独立完成滤波，输出航迹的 `.time` 字段保留真实的延迟物理属性。数据链延迟的 OOSM（Out-of-Sequence Measurement）回溯更新留待 Phase C 处理。

### 1.2 雷达站物理隔离

**不同地面雷达站的量测与航迹严禁跨站匹配。** 每个站维护自己独立的航迹集合，各自执行预测→关联→更新→管理流水线。站间去重与融合留待 Phase B（体系级 T2TF）解决。

> **设计说明**：不同雷达站具有不同的安装位置、测量偏差、数据链延迟和覆盖区域。强制分站处理避免了 Phase A 阶段的错误跨站关联。

### 1.3 未更新 ≠ 空扫描

| 状态 | 含义 | 处理 |
|---|---|---|
| `meas.updated == false` | 该站本步未到采样时刻 | 彻底跳过，该站航迹时间静止 |
| `meas.updated == true` 且 `n_detections == 0` | 该站采样但看到空情 | 预测 + 老化（miss_count++） |
| `meas.updated == true` 且 `n_detections > 0` | 该站采样且有检测 | 完整流水线（预测→关联→更新→管理） |

---

## 2. 持久化内存设计

### 2.1 变量声明

```matlab
persistent gr_tracks_db   % 结构体数组，存储所有存活的地面雷达航迹（跨站混合存储）
persistent gr_next_id     % 整数，地面航迹 ID 生成器
```

### 2.2 初始化

首次运行或 `isempty(gr_tracks_db)` 时：

```matlab
gr_tracks_db = [];        % 空结构体数组
gr_next_id   = 20000;     % 起始 ID，与平台航迹 ID 隔离
```

### 2.3 `gr_tracks_db` 核心字段

| 字段 | 类型 | 说明 |
|---|---|---|
| `id` | 整数 | 唯一编号，≥ 20000 |
| `state` | 6×1 **列向量** | `[x; y; z; vx; vy; vz]`，ECEF 坐标系 |
| `cov` | 6×6 矩阵 | 预测误差协方差矩阵 |
| `time` | 标量 | 该航迹最近一次被更新的**量测时间戳**（不是全局仿真时间） |
| `miss_count` | 整数 | 连续未关联次数 |
| `hit_count` | 整数 | 历史成功关联次数（简单累加器） |
| `source` | 字符串 | 来源标识，如 `'GR1'`，**用于按站筛选** |

> **注意**：`hit_count` 使用简单累加器（非 M/N 滑动窗口），`hit_count >= 3` 即确认。这与严格的 M=3/N=5 逻辑不同，但对地面雷达 Pd=0.92 场景足够且更简洁。

---

## 3. 算法流水线（站级隔离循环）

### 总体结构

```
run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
│
├── 0. 重置检查 (sim_config.reset_tracks)
├── 1. 全局 ECEF 转换: all_ecef = ground_radar_to_ecef(ground_radar_meas, sim_config)
│
├── 2. 站级循环: for g = 1:length(ground_radar_meas)
│   ├── 2.0 获取该站信息: meas_time, station_source, updated 状态
│   ├── 2.1 筛选: 本站历史航迹 + 本站当前量测
│   │
│   ├── [情况A] meas.updated == false
│   │   └── 彻底跳过，该站航迹时间静止
│   │
│   ├── [情况B] meas.updated == true, current_ecef_meas 为空 (空扫描)
│   │   ├── Step 2: 预测本站航迹 → meas_time
│   │   ├── Step 5B: 老化 (miss_count++) + 删除
│   │
│   └── [情况C] meas.updated == true, current_ecef_meas 非空 (正常)
│       ├── Step 2: 预测本站航迹 → meas_time
│       ├── Step 3: 构建本站专属代价矩阵 → GNN 关联
│       ├── Step 4: 线性卡尔曼更新
│       └── Step 5: 新生航迹 + 老化 + 删除
│
└── 3. Step 6: 输出组装 (确认航迹格式转换 + 拼接 platform_tracks)
```

---

### Step 1：全局量测转换与站级循环入口

```matlab
% 1.1 一次性转换所有地面雷达量测
all_ecef_tracks = ground_radar_to_ecef(ground_radar_meas, sim_config);

% 1.2 站级循环（严禁跨站）
for g = 1:length(ground_radar_meas)
    meas = ground_radar_meas(g);

    % ---- 情况A: 该站本步未采样 ----
    if ~meas.updated
        continue;  % 该站航迹时间静止，不做任何处理
    end

    % ---- 获取该站时间戳与来源标识 ----
    meas_time      = meas.time;                            % ← 来自 meas，非 ecef_tracks!
    station_id     = meas.sensor_id;
    station_source = sprintf('GR%d', station_id);

    % ---- 筛选本站历史航迹 ----
    if isempty(gr_tracks_db)
        stn_track_idx = [];  % 该站暂无航迹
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

    % ---- 情况B: 空扫描 ----
    if isempty(current_ecef_meas)
        % → 执行 Step 2 + Step 5B
        [gr_tracks_db] = predict_and_age_station(gr_tracks_db, stn_track_idx, ...
            meas_time, station_source);
        continue;
    end

    % ---- 情况C: 正常量测 ----
    % → 执行 Step 2 → Step 3 → Step 4 → Step 5
    [gr_tracks_db, gr_next_id] = process_station_meas(gr_tracks_db, ...
        stn_track_idx, current_ecef_meas, meas_time, station_source, gr_next_id);
end
```

---

### Step 2：独立时空状态预测（站内）

**目标**：将本站历史航迹预测至 `meas_time`。

```matlab
function [gr_tracks_db] = predict_station_tracks(gr_tracks_db, stn_track_idx, meas_time)

GATE_DT = 1e-5;

for idx = stn_track_idx
    dt = meas_time - gr_tracks_db(idx).time;

    if abs(dt) <= GATE_DT
        continue;       % 时间几乎相同，无需预测
    end
    if dt < 0
        continue;       % 量测比航迹旧（OOSM），Phase C 处理
    end

    % 状态转移矩阵 F = [I₃, dt·I₃; 0₃, I₃]
    F = [eye(3), dt * eye(3);
         zeros(3),   eye(3)];

    % 过程噪声 Qd（连续时间白噪声加速度模型）
    q  = 50^2;
    Qc = q * eye(3);
    Gamma = [dt^2/2 * eye(3); dt * eye(3)];
    Qd = Gamma * Qc * Gamma';

    % 预测
    gr_tracks_db(idx).state = F * gr_tracks_db(idx).state;
    gr_tracks_db(idx).cov   = F * gr_tracks_db(idx).cov * F' + Qd;
    gr_tracks_db(idx).cov   = (gr_tracks_db(idx).cov + gr_tracks_db(idx).cov') / 2;
end
end
```

**F 矩阵展开**：

```
    ┌                ┐
    │ 1  0  0  dt 0  0 │
    │ 0  1  0  0  dt 0 │
F = │ 0  0  1  0  0  dt │
    │ 0  0  0  1  0  0 │
    │ 0  0  0  0  1  0 │
    │ 0  0  0  0  0  1 │
    └                ┘
```

**Qd 矩阵展开**：

```
         ┌ dt⁴/4   0      0    dt³/2   0      0   ┐
         │   0   dt⁴/4    0      0   dt³/2    0   │
Qd = q × │   0     0   dt⁴/4    0     0    dt³/2 │
         │ dt³/2   0      0    dt²    0      0   │
         │   0   dt³/2    0      0   dt²     0   │
         │   0     0   dt³/2    0     0     dt²  │
         └                                        ┘
```

> **修正说明（V2→V2.1）**：原计划中 `Q = blkdiag(0₃, 50²·I₃)` 是 6×6 矩阵，无法与 6×3 的 Γ 矩阵相乘。正确做法：连续噪声强度 `q` 为标量，`Qc = q·I₃` 为 3×3。

---

### Step 3：站内 GNN 数据关联

**关键约束**：代价矩阵仅涉及**本站航迹** × **本站量测**，严禁跨站。

```matlab
function [assignments, unassoc_track_idx, unassoc_meas_idx] = ...
    associate_station(stn_tracks, current_ecef_meas)

GATE_THRESHOLD = 16.27;    % χ²_{0.999}(3)，99.9% 置信度
COST_NON_ASSOC = 16.27;    % 非分配代价

n_tracks = length(stn_tracks);
n_meas   = length(current_ecef_meas);
cost_matrix = inf(n_tracks, n_meas);

for i = 1:n_tracks
    z_pred = stn_tracks(i).state(1:3);        % 3×1 位置
    P_pred = stn_tracks(i).cov(1:3, 1:3);     % 3×3 位置协方差

    for j = 1:n_meas
        z_meas = current_ecef_meas(j).pos_ecef(:);   % 3×1
        R_meas = current_ecef_meas(j).cov(1:3, 1:3);  % 3×3

        innovation = z_meas - z_pred;          % 3×1
        S = P_pred + R_meas;                   % 3×3 残差协方差
        d2 = innovation' * (S \ innovation);   % 马氏距离平方

        if d2 <= GATE_THRESHOLD
            cost_matrix(i, j) = d2;
        end
    end
end

% Hungarian 最优匹配
[assignments, ~] = matchpairs(cost_matrix, COST_NON_ASSOC);

% 提取未匹配索引
matched_track_idx = assignments(:, 1);
matched_meas_idx  = assignments(:, 2);
unassoc_track_idx = setdiff(1:n_tracks, matched_track_idx);
unassoc_meas_idx  = setdiff(1:n_meas,  matched_meas_idx);
end
```

---

### Step 4：站内线性卡尔曼更新

仅对 `assignments` 中成功配对的航迹-量测对执行。

```matlab
for a = 1:size(assignments, 1)
    track_local_idx = assignments(a, 1);   % 在 stn_tracks 子集中的索引
    meas_local_idx  = assignments(a, 2);

    % 映射回全局 gr_tracks_db 索引
    global_idx = stn_track_idx(track_local_idx);

    % 提取量测 (6×1 列向量)
    z = [current_ecef_meas(meas_local_idx).pos_ecef';
         current_ecef_meas(meas_local_idx).vel_ecef'];   % 6×1
    R = current_ecef_meas(meas_local_idx).cov;           % 6×6

    % 提取预测状态
    x_pred = gr_tracks_db(global_idx).state;              % 6×1
    P_pred = gr_tracks_db(global_idx).cov;                % 6×6

    % 卡尔曼增益 (H = I₆ₓ₆)
    K = P_pred / (P_pred + R);

    % 状态更新
    gr_tracks_db(global_idx).state = x_pred + K * (z - x_pred);

    % 协方差更新
    P_new = P_pred - K * P_pred;
    gr_tracks_db(global_idx).cov = (P_new + P_new') / 2;

    % 维护计数器
    gr_tracks_db(global_idx).time       = meas_time;
    gr_tracks_db(global_idx).miss_count = 0;
    gr_tracks_db(global_idx).hit_count  = gr_tracks_db(global_idx).hit_count + 1;
end
```

---

### Step 5：站内航迹管理

#### 5.1 新生航迹（未匹配的本站量测）

```matlab
for j = unassoc_meas_idx
    new_track.id         = gr_next_id;
    gr_next_id           = gr_next_id + 1;
    new_track.state      = [current_ecef_meas(j).pos_ecef';
                            current_ecef_meas(j).vel_ecef'];  % 6×1
    new_track.cov        = current_ecef_meas(j).cov;          % 6×6
    new_track.time       = meas_time;
    new_track.hit_count  = 1;
    new_track.miss_count = 0;
    new_track.source     = station_source;  % 如 'GR1'

    if isempty(gr_tracks_db)
        gr_tracks_db = new_track;
    else
        gr_tracks_db(end+1) = new_track;
    end
end
```

#### 5.2 航迹老化（未匹配的本站已有航迹）

```matlab
for local_i = unassoc_track_idx
    global_idx = stn_track_idx(local_i);
    gr_tracks_db(global_idx).miss_count = gr_tracks_db(global_idx).miss_count + 1;
    gr_tracks_db(global_idx).time       = meas_time;  % 确认已预测至此时间
end
```

#### 5.3 航迹删除（全局删除）

```matlab
if ~isempty(gr_tracks_db)
    delete_mask = [gr_tracks_db.miss_count] > 5;
    gr_tracks_db(delete_mask) = [];
end
```

#### 5B：空扫描处理（情况B专用）

当 `meas.updated == true` 但本站无检测时，预测本站航迹后全部老化：

```matlab
function gr_tracks_db = predict_and_age_station(gr_tracks_db, stn_track_idx, ...
    meas_time, station_source) %#ok<INUSD>

% Step 2: 预测
gr_tracks_db = predict_station_tracks(gr_tracks_db, stn_track_idx, meas_time);

% Step 5B: 全部老化（无关联、无新生）
for idx = stn_track_idx
    gr_tracks_db(idx).miss_count = gr_tracks_db(idx).miss_count + 1;
    gr_tracks_db(idx).time       = meas_time;
end

% 删除
if ~isempty(gr_tracks_db)
    delete_mask = [gr_tracks_db.miss_count] > 5;
    gr_tracks_db(delete_mask) = [];
end
end
```

---

### Step 6：体系级输出组装

#### 6.1 筛选确认地面航迹

```matlab
if isempty(gr_tracks_db)
    gr_system_tracks = [];
else
    confirmed_mask = [gr_tracks_db.hit_count] >= 3;
    gr_confirmed = gr_tracks_db(confirmed_mask);
end
```

#### 6.2 格式转换：gr_tracks_db → system_tracks struct

```matlab
n_gr = length(gr_confirmed);
gr_system_tracks = repmat(struct(...
    'id', 0, 'time', 0, ...
    'pos_ecef', zeros(1,3), 'vel_ecef', zeros(1,3), ...
    'cov', zeros(6,6), 'status', 'confirmed', ...
    'source', '', 'contributing_sources', {{}}, ...
    'sensor_attrs', struct('adsb_info',[],'iff_code',-1,'esm_info',[])), ...
    1, n_gr);

for i = 1:n_gr
    gr_system_tracks(i).id          = gr_confirmed(i).id;
    gr_system_tracks(i).time        = gr_confirmed(i).time;        % meas_time!
    gr_system_tracks(i).pos_ecef    = gr_confirmed(i).state(1:3)'; % 列→行
    gr_system_tracks(i).vel_ecef    = gr_confirmed(i).state(4:6)'; % 列→行
    gr_system_tracks(i).cov         = gr_confirmed(i).cov;
    gr_system_tracks(i).status      = 'confirmed';
    gr_system_tracks(i).source      = gr_confirmed(i).source;
    gr_system_tracks(i).contributing_sources = {gr_confirmed(i).source};
end
```

#### 6.3 拼接输出

```matlab
system_tracks = [platform_tracks, gr_system_tracks];
```

> **重要提示**：
> - 地面航迹的 `.time` 字段为 `meas_time`（过去时刻），而 `platform_tracks` 的 `.time` 为本机当前仿真时间。`system_tracks` 中不同航迹的 `.time` 可能不同，下游模块（识别/威胁评估）需能处理这种时间不一致。
> - **已知设计取舍**：Phase A 不做本站间航迹合并与本体-地面航迹 T2TF。若 GR1 与 GR2 同时检测同一目标，`system_tracks` 中会出现描述同一目标的多条地面航迹（各有不同 `id` 和 `source`）。此问题将在 Phase B 通过序贯航迹关联 + 协方差交叉融合解决。

---

## 4. 补充约定

### 4.1 状态重置接口

```matlab
if isfield(sim_config, 'reset_tracks') && sim_config.reset_tracks
    gr_tracks_db = [];
    gr_next_id   = 20000;
end
```

> **建议**：在 `simulation_gui.m` 的"运行"按钮回调中，仿真循环前设置 `sim_config.reset_tracks = true`，触发重置后置回 `false`。

### 4.2 数值稳定性

| 操作 | 指令 |
|---|---|
| 协方差对称化 | `P = (P + P') / 2`（每次预测和更新后） |
| 马氏距离中 S 奇异 | 使用 `S \ innovation`（MATLAB 反斜杠）而非 `inv(S)` |
| 协方差正定性保护 | 若 `min(eig(P)) < 0`，重置该航迹协方差为初始大先验值 |
| 空 `gr_tracks_db` 防护 | 所有索引操作前检查 `isempty(gr_tracks_db)` |

### 4.3 编码建议

为保持 `.m` 文件不超过合理长度（建议 ≤ 500 行），站内处理逻辑（Step 2-5）应封装为**局部辅助函数**（与主函数同文件，使用 `function` ... `end` 嵌套）：

```matlab
function system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
    % ... 主逻辑（Step 1 循环 + Step 6 输出）...
end

% ===== 局部辅助函数 =====
function [gr_tracks_db] = predict_station_tracks(gr_tracks_db, stn_track_idx, meas_time)
    % ... Step 2 ...
end

function [assignments, unassoc_track, unassoc_meas] = associate_station(stn_tracks, current_ecef_meas)
    % ... Step 3 ...
end

function gr_tracks_db = predict_and_age_station(gr_tracks_db, stn_track_idx, meas_time, ~)
    % ... Step 2 + Step 5B（空扫描）...
end
```

---

## 5. 附录：关键参数速查表

| 参数 | 值 | 说明 |
|---|---|---|
| `gr_next_id` 起始 | 20000 | 地面航迹 ID 起始值 |
| `GATE_THRESHOLD` | 16.27 | χ²_{0.999}(3) |
| `COST_NON_ASSOC` | 16.27 | matchpairs 非分配代价 |
| `q` | 2500 (=50²) | 连续过程噪声加速度强度 (m/s²)² |
| `MISS_DELETE` | 5 | 连续未关联超过此值删除 |
| `HIT_CONFIRM` | 3 | hit_count 超过此值确认 |
| `DT_EPS` | 1e-5 | 时间差忽略阈值 (s) |

---

> **编码完成后请执行**：
> 1. 运行 `simulation_gui.m`，使用默认随机场景验证地面雷达航迹能否正常生成
> 2. 检查 `system_tracks` 中 `id >= 20000` 的航迹是否具有合理的位置/速度/协方差
> 3. 按站分组检查：`unique({gr_system_tracks.source})` 是否与配置的地面雷达站一致
> 4. 确认多次运行不会残留上次的 persistent 状态
