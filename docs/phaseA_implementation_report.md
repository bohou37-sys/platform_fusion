# 体系级融合模块 Phase A 编码实施报告

> **模块**：`run_system_fusion.m` — 地面雷达航迹跟踪子系统  
> **版本**：Phase A V2.2  
> **日期**：2026-07-03  
> **编写人**：体系级融合模块负责人

---

## 目录

1. [任务概述](#1-任务概述)
2. [变更清单](#2-变更清单)
3. [架构设计](#3-架构设计)
4. [函数结构详解](#4-函数结构详解)
5. [算法数学细节](#5-算法数学细节)
6. [数据流追踪](#6-数据流追踪)
7. [关键参数配置](#7-关键参数配置)
8. [边界情况处理](#8-边界情况处理)
9. [已知局限与后续计划](#9-已知局限与后续计划)
10. [接口契约](#10-接口契约)
11. [验证指南](#11-验证指南)
12. [附录：代码行统计](#12-附录代码行统计)

---

## 1. 任务概述

### 1.1 背景

在空域仿真与多传感器融合追踪系统中，`run_system_fusion.m` 是融合层（第 4 层）的第二级融合模块。其职责是将本机平台航迹（`platform_tracks`）与地面雷达站量测（`ground_radar_meas`）进行体系级融合，输出统一的系统航迹（`system_tracks`）。

Phase A 阶段目标：在 `run_system_fusion.m` 内部建立一套**物理独立、按雷达站隔离的地面雷达航迹跟踪子系统**，将各地面雷达站的球坐标点量测转换为持续跟踪的 ECEF 航迹。

### 1.2 实施范围

| 范围 | 说明 |
|---|---|
| **实施** | 地面雷达航迹跟踪（量测→航迹）：预测、GNN 关联、EKF 更新、航迹管理 |
| **不实施** | 站间航迹去重、本体-地面 T2TF 融合、数据链延迟 OOSM 处理（留待 Phase B/C） |
| **不涉及** | 综合识别（`run_identification`）、威胁评估（`run_threat_assessment`） |

---

## 2. 变更清单

### 2.1 修改文件

| 文件 | 变更类型 | 行数变化 | 说明 |
|---|---|---|---|
| `fusion/run_system_fusion.m` | **重写** | 177 → 410 (+233) | Phase A 核心实现 |
| `simulation_gui.m` | **修改** | +2 行 | 添加 `reset_tracks` 标志 |
| `docs/run_system_fusion_phaseA_implementation_plan.md` | **新增** | — | V2.2 编码指令白皮书 |
| `docs/run_system_fusion_status_report.md` | **新增** | — | 模块开发状态报告（对齐用） |
| `docs/phaseA_implementation_report.md` | **新增** | — | 本文档 |

### 2.2 未修改文件

| 文件 | 原因 |
|---|---|
| `fusion/ground_radar_to_ecef.m` | Phase A 仅调用其输出，无需修改 |
| `fusion/run_fusion.m` | 调度逻辑无需修改，函数签名不变 |
| `fusion/run_platform_fusion.m` | 其他同事负责 |
| `fusion/data_association.m` | Phase A 使用内联 GNN 逻辑 |
| `fusion/state_estimation.m` | Phase A 使用内联 EKF 逻辑 |
| `fusion/track_management.m` | Phase A 使用内联航迹管理 |

---

## 3. 架构设计

### 3.1 核心设计原则

```
原则 1: 时空因果性
  └── 地面雷达滤波在量测自身时间戳 meas_time 下完成，严禁外推至载机当前时间

原则 2: 雷达站物理隔离
  └── GR1 量测 ↔ GR1 航迹，GR2 量测 ↔ GR2 航迹，严禁跨站 cost_matrix

原则 3: 有状态递推
  └── 通过 MATLAB persistent 变量跨仿真步保持航迹数据库
```

### 3.2 persistent 状态管理模型

```
┌─────────────────────────────────────────────────┐
│         run_system_fusion.m 内部                 │
│                                                 │
│  ┌──────────────────────────────┐               │
│  │  persistent gr_tracks_db     │ ← 跨步保持    │
│  │  persistent gr_next_id       │               │
│  └──────────┬───────────────────┘               │
│             │                                   │
│  第 k 步:   │  读取 k-1 步航迹状态               │
│             │  → 预测 → 关联 → 更新 → 管理       │
│             │  → 写回 persistent                │
│             │                                   │
│  第 k+1 步: │  读取第 k 步更新后的航迹状态        │
│             │  → ...循环                        │
└─────────────────────────────────────────────────┘
```

### 3.3 站级循环总览

```
run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
│
├── [0] 重置检查: sim_config.reset_tracks → 清空 persistent
│
├── [1] 全局 ECEF 转换: all_ecef = ground_radar_to_ecef(ground_radar_meas)
│
├── [2] 站级循环: for g = 1:length(ground_radar_meas)
│   │
│   ├── 提取: meas_time = meas.time
│   │         station_source = sprintf('GR%d', meas.sensor_id)
│   │
│   ├── 筛选: stn_track_idx = find(strcmp({gr_tracks_db.source}, station_source))
│   │         current_ecef_meas = all_ecef(station_id == meas.sensor_id)
│   │
│   ├── [情况A] ~meas.updated
│   │   └── continue (该站航迹时间完全静止)
│   │
│   ├── [情况B] meas.updated && isempty(current_ecef_meas)
│   │   └── predict_and_age_station()
│   │       ├── 预测本站航迹 → meas_time
│   │       ├── 全部航迹 miss_count++
│   │       └── 删除 miss_count > 5 的航迹
│   │
│   └── [情况C] meas.updated && ~isempty(current_ecef_meas)
│       └── process_station_meas()
│           ├── Step 2: predict_station_tracks()
│           ├── Step 3: associate_station() → 本站专属 cost_matrix
│           ├── Step 4: EKF 更新 (H=I₆)
│           └── Step 5: 新生航迹 + 老化 + 删除
│
└── [3] 输出组装
    ├── 筛选: hit_count ≥ 3 → 确认航迹
    ├── 格式转换: state(1:3)' → pos_ecef, state(4:6)' → vel_ecef
    ├── 字段对齐: setdiff 双向补齐
    └── 拼接: system_tracks = [platform_tracks, gr_system_tracks]
```

---

## 4. 函数结构详解

### 4.1 主函数 (`run_system_fusion`)

**位置**：L1–L188

**职责**：

| 代码段 | 行号 | 功能 |
|---|---|---|
| 常量定义 | L44–L49 | 门限、噪声强度、删除/确认参数 |
| 初始化/重置 | L54–L62 | `isempty` 检查 + `reset_tracks` 强制重置 |
| ECEF 转换 | L67 | 调用 `ground_radar_to_ecef` |
| 站级循环 | L72–L114 | 遍历 `ground_radar_meas`，三分支处理 |
| 输出组装 | L121–L186 | 确认筛选 → 格式转换 → 字段对齐 → 拼接 |

### 4.2 局部辅助函数 1：`predict_station_tracks()`

**位置**：L193–L232  
**对应计划**：Step 2 — 独立时空状态预测

**输入**：`gr_tracks_db`（in/out）、`stn_track_idx`（本站航迹全局索引）、`meas_time`、`PROCESS_NOISE_Q`、`DT_EPS`

**处理流程**：

```
for each track in station:
    dt = meas_time - track.time
    if |dt| ≤ 1e-5  → continue  (时间相同)
    if dt < 0       → continue  (OOSM，Phase C)
    
    F     = [I₃, dt·I₃; 0₃, I₃]
    Qd    = Γ · Qc · Γ'  (Γ = [dt²/2·I₃; dt·I₃], Qc = q·I₃)
    state = F * state
    cov   = F * cov * F' + Qd
    cov   = (cov + cov') / 2   (对称化)
    time  = meas_time
```

### 4.3 局部辅助函数 2：`associate_station()`

**位置**：L237–L285  
**对应计划**：Step 3 — 站内 GNN 数据关联

**输入**：`stn_tracks`（本站航迹子集）、`current_ecef_meas`（本站量测）、`GATE_THRESHOLD`、`COST_NON_ASSOC`

**输出**：`assignments`（N×2 匹配对）、`unassoc_track_local`、`unassoc_meas_local`（均为局部索引）

**代价矩阵构建**：

```
cost_matrix = inf(n_tracks, n_meas)
for i=1:n_tracks:
    for j=1:n_meas:
        z_pred = track.state(1:3)
        P_pred = track.cov(1:3,1:3)
        z_meas = meas.pos_ecef(:)
        R_meas = meas.cov(1:3,1:3)
        
        d² = (z_meas - z_pred)' · (P_pred + R_meas)⁻¹ · (z_meas - z_pred)
        
        if d² ≤ 16.27:
            cost_matrix(i,j) = d²
        
[assignments, ~] = matchpairs(cost_matrix, 16.27)
```

**匈牙利算法**：使用 MATLAB 内置 `matchpairs()`，自动处理非方阵、多对一约束。

### 4.4 局部辅助函数 3：`process_station_meas()`

**位置**：L290–L381  
**对应计划**：情况 C 完整流水线（Step 2 → Step 3 → Step 4 → Step 5）

**内部步骤**：

| 子步骤 | 行号 | 操作 |
|---|---|---|
| Step 2 | L296–L297 | `predict_station_tracks()` |
| Step 3 | L301–L316 | 提取本站航迹子集 → `associate_station()` |
| Step 4 | L319–L348 | EKF 更新：`K = P/(P+R)`，`x = x + K(z-x)`，`P = P - KP` |
| Step 5.1 | L351–L367 | 未匹配量测 → 新生航迹（`id = gr_next_id++`） |
| Step 5.2 | L370–L374 | 未匹配航迹 → `miss_count++` |
| Step 5.3 | L377–L380 | 全局删除 `miss_count > 5` |

**EKF 更新细节**：

```matlab
z = [ecef_meas.pos_ecef'; ecef_meas.vel_ecef']  % 6×1 量测
R = ecef_meas.cov                                % 6×6 量测噪声
x_pred, P_pred                                   % 预测状态与协方差

K = P_pred / (P_pred + R)                        % 卡尔曼增益 (H=I₆)
x_new = x_pred + K * (z - x_pred)                % 状态更新
P_new = P_pred - K * P_pred                      % 协方差更新
P_new = (P_new + P_new') / 2                     % 强制对称
```

> **说明**：使用 `H = I₆ₓ₆`（全状态观测），量测与状态同处 ECEF 坐标系，简化了量测方程。这是正确的，因为 `ground_radar_to_ecef` 已将球坐标量测转换为完整的 6 维 ECEF 状态估计。

### 4.5 局部辅助函数 4：`predict_and_age_station()`

**位置**：L386–L409  
**对应计划**：情况 B 空扫描处理

**处理流程**：

```
if isempty(stn_track_idx) → return (该站无航迹，无需处理)

predict_station_tracks()         → 预测所有本站航迹至 meas_time
for each track: miss_count++     → 全部老化
delete miss_count > 5            → 删除过期航迹
```

---

## 5. 算法数学细节

### 5.1 状态向量定义

```
x = [x, y, z, vx, vy, vz]ᵀ  ∈ ℝ⁶

其中:
  x, y, z    — ECEF 位置 (m)
  vx, vy, vz — ECEF 速度 (m/s)
```

> **排列方式**：位置在前、速度在后，**非交错排列**。与 `motion_cv.m` 一致。

### 5.2 状态转移矩阵 (CV 模型)

```
    ┌                ┐
    │ 1  0  0  dt 0  0 │
    │ 0  1  0  0  dt 0 │
F = │ 0  0  1  0  0  dt │
    │ 0  0  0  1  0  0 │
    │ 0  0  0  0  1  0 │
    │ 0  0  0  0  0  1 │
    └                ┘

即:  F = ┌ I₃   dt·I₃ ┐
         └ 0₃    I₃   ┘

预测:  x_{k+1|k} = F · x_{k|k}
```

### 5.3 过程噪声模型

采用**连续时间白噪声加速度模型** (Piecewise Constant White Acceleration, PCWA)：

```
连续过程噪声强度:  q = 50² = 2500  (m/s²)²

连续噪声矩阵:     Qc = q · I₃       (3×3)

噪声输入矩阵:     Γ = ┌ dt²/2 · I₃ ┐   (6×3)
                      └  dt · I₃   ┘

离散噪声协方差:   Qd = Γ · Qc · Γᵀ   (6×6)

展开:
         ┌ dt⁴/4   0      0    dt³/2   0      0   ┐
         │   0   dt⁴/4    0      0   dt³/2    0   │
Qd = q × │   0     0   dt⁴/4    0     0    dt³/2 │
         │ dt³/2   0      0    dt²    0      0   │
         │   0   dt³/2    0      0   dt²     0   │
         │   0     0   dt³/2    0     0     dt²  │
         └                                        ┘
```

> **修正记录 (V2→V2.1)**：原计划中 `Q = blkdiag(0₃, 50²·I₃)` 为 6×6 矩阵，无法与 6×3 的 Γ 相乘。正确做法：连续噪声强度 q 为标量，Qc 为 3×3。

### 5.4 马氏距离与关联门限

```
马氏距离平方:  d² = (z - ẑ)ᵀ · (P_pred + R)⁻¹ · (z - ẑ)

其中:
  z      — 量测位置 [x, y, z]ᵀ  (3×1)
  ẑ      — 预测位置 (3×1)
  P_pred — 预测位置协方差 (3×3)
  R      — 量测位置协方差 (3×3)

关联门限:  d² ≤ 16.27  →  接受关联

16.27 = χ²₀.₉₉₉(3)   (3 自由度, 99.9% 置信度)
```

### 5.5 卡尔曼更新

```
量测方程:  z = H·x + v,  H = I₆,  v ~ N(0, R)

新息:             ν = z - x̂
新息协方差:        S = P + R
卡尔曼增益:        K = P · (P + R)⁻¹ = P / (P + R)
状态更新:          x̂⁺ = x̂ + K·ν
协方差更新:        P⁺ = P - K·P
                  P⁺ = (P⁺ + P⁺ᵀ) / 2  (对称化)
```

---

## 6. 数据流追踪

### 6.1 单步完整数据流

```
simulation_gui.m 主循环 (步 k)
│
├── sim_config.reset_tracks = true   ← 首步
├── run_sensor_models()              → onboard_meas
├── run_ground_radar_models()        → ground_meas
├── run_preprocessing()              → preprocessed
│   ├── preprocessed.onboard_meas
│   └── preprocessed.ground_radar_meas
│
├── run_fusion(preprocessed, sim_config)
│   │
│   ├── run_platform_fusion(onboard_meas, ...)
│   │   └── → platform_tracks (暂为占位: 真值+噪声)
│   │
│   ├── run_system_fusion(platform_tracks, ground_radar_meas, sim_config)  ← 本模块
│   │   │
│   │   ├── ground_radar_to_ecef(ground_radar_meas)
│   │   │   对于每个站的每个检测:
│   │   │     [range, az, el] → NED → ECEF
│   │   │     [rdot] → LOS投影 → vel_ecef
│   │   │     cov → 雅可比链式 → cov_ecef (6×6)
│   │   │   └── → all_ecef_tracks
│   │   │
│   │   ├── 站级循环 (GR1, GR2, ...)
│   │   │   对每个站:
│   │   │     ├── 筛选本站历史航迹 (by .source)
│   │   │     ├── 筛选本站当前量测 (by .station_id)
│   │   │     ├── predict_station_tracks()  → CV预测
│   │   │     ├── associate_station()       → GNN关联
│   │   │     ├── EKF 更新                  → 状态修正
│   │   │     └── 新生/老化/删除             → 生命周期
│   │   │   └── → 更新 persistent gr_tracks_db
│   │   │
│   │   └── 输出组装
│   │       ├── 筛选 hit_count ≥ 3 → gr_confirmed
│   │       ├── state → pos_ecef/vel_ecef 格式转换
│   │       └── [platform_tracks, gr_system_tracks] 拼接
│   │       └── → system_tracks
│   │
│   ├── run_identification(system_tracks, ...)
│   └── run_threat_assessment(system_tracks, ...)
│
└── sim_config.reset_tracks = false   ← 后续步
```

### 6.2 跨越仿真步的状态传递

```
步 k=1:
  persistent gr_tracks_db = []      (初始化)
  → ground_radar_to_ecef            → 3 个检测 (GR1)
  → process_station_meas            → 创建 3 条 tentative 航迹
  → gr_tracks_db = [track₁, track₂, track₃]  (hit_count=1)
  → 输出: gr_system_tracks = []     (hit_count < 3, 不确认)

步 k=2:
  persistent gr_tracks_db = [track₁, track₂, track₃]  (继承自上一步!)
  → ground_radar_to_ecef            → 3 个检测 (GR1)
  → predict_station_tracks          → 预测 3 条航迹到新 meas_time
  → associate_station               → 量测-航迹匹配
  → EKF 更新                        → 状态修正, hit_count=2
  → 输出: gr_system_tracks = []     (hit_count < 3)

步 k=3:
  persistent gr_tracks_db = [track₁, track₂, track₃]  (hit_count=2)
  → ...关联成功...
  → EKF 更新                        → hit_count=3 ✓
  → 输出: gr_system_tracks = [track₁, track₂, track₃]  ← 首次输出确认航迹!

步 k=150 (GR2 检测到新目标):
  persistent gr_tracks_db 包含 GR1 的 3 条航迹
  → GR2 量测到达
  → 筛选: stn_track_idx 中无 source='GR2' → 全部量测为新生
  → gr_tracks_db = [..., track₄_gr2] (hit_count=1, source='GR2')
```

---

## 7. 关键参数配置

| 参数 | 值 | 数学含义 | 代码变量 |
|---|---|---|---|
| 关联门限 | 16.27 | χ²₀.₉₉₉(3)，3D 位置 99.9% 置信度 | `GATE_THRESHOLD` |
| 非分配代价 | 16.27 | matchpairs 中量测不分配给任何航迹的代价 | `COST_NON_ASSOC` |
| 过程噪声强度 | 2500 (m/s²)² | 等价最大机动加速度 ~50 m/s² (~5g) | `PROCESS_NOISE_Q` |
| 删除门限 | 5 步 | 连续未关联超过 5 步 → 删除航迹 | `MISS_DELETE` |
| 确认门限 | 3 步 | 历史关联次数 ≥ 3 → 确认为稳定航迹 | `HIT_CONFIRM` |
| 时间容差 | 1×10⁻⁵ s | dt 小于此值不执行预测 | `DT_EPS` |
| 地面航迹 ID 起始 | 20000 | 与平台航迹 ID 隔离 | `gr_next_id` 初始值 |

### 7.1 参数调优建议

| 参数 | 当前值 | 调整场景 |
|---|---|---|
| `PROCESS_NOISE_Q` | 2500 | 目标机动性强 → 增大（如 100²=10000）；匀速场景 → 减小（如 10²=100） |
| `MISS_DELETE` | 5 | 数据率低（如 0.5Hz）→ 减小；数据率高（如 10Hz）→ 增大 |
| `HIT_CONFIRM` | 3 | 数据率高 → 增大以降低虚警率；数据率低 → 保持 3 |
| `GATE_THRESHOLD` | 16.27 | 密集目标场景 → 可降至 χ²₀.₉₅(3)=7.81 以减少模糊关联 |

---

## 8. 边界情况处理

### 8.1 输入为空

| 场景 | 处理 | 代码位置 |
|---|---|---|
| `ground_radar_meas` 为空 | 跳过站级循环，输出仅为 `platform_tracks` | L72 |
| `gr_tracks_db` 为空 | 所有 `strcmp` 前检查 `isempty`，返回空索引 | L87–L88 |
| `all_ecef_tracks` 为空 | `current_ecef_meas` 设为空，进入空扫描分支 | L94–L95 |
| 某站无历史航迹 | `stn_track_idx = []`，所有量测直接起始为新航迹 | L301–L311 |
| 某站无当前量测 + 无历史航迹 | `predict_and_age_station` 中 `isempty(stn_track_idx)` → 直接返回 | L389–L391 |

### 8.2 时间异常

| 场景 | 处理 |
|---|---|
| `dt ≤ 1e-5`（量测与航迹时间几乎相同） | 跳过预测，直接使用当前状态 |
| `dt < 0`（量测比航迹旧，OOSM） | 跳过预测，保留航迹状态不变，Phase C 处理 |
| 首步（无历史时间戳） | 航迹 `.time = meas_time`，下次才能计算有效 dt |

### 8.3 数值稳定性

| 操作 | 保护措施 | 频率 |
|---|---|---|
| 协方差矩阵 | 每次预测和更新后执行 `P = (P+P')/2` 对称化 | 每次 |
| 马氏距离 | 使用 `S \ innovation`（反斜杠算子）而非 `inv(S)` | 每对 track-meas |
| 空结构体 | 插入前检查 `isempty(gr_tracks_db)`，使用直接赋值 vs `end+1` | 每次新生航迹 |
| 协方差正定性 | 若 `min(eig(P)) < 0`，理论上不会出现（对称化保护），极端情况可重置为初始大先验 | 未实现（可选增强） |

### 8.4 多站场景

| 场景 | 处理 |
|---|---|
| 两站同时检测同一物理目标 | Phase A 产生两条独立航迹（不同 id，不同 source），Phase B T2TF 合并 |
| 某站有检测、另一站空扫描 | 各自独立处理，互不影响 |
| 某站 `~updated`（未到采样时刻） | 该站航迹时间完全静止，不做任何操作 |

---

## 9. 已知局限与后续计划

### 9.1 当前局限

| 局限 | 影响 | 后续阶段 |
|---|---|---|
| 站间航迹去重未实现 | GR1 和 GR2 对同一目标的航迹在输出中重复 | Phase B: T2TF |
| 本体-地面航迹未融合 | `system_tracks` = platform_tracks + gr_tracks（简单拼接） | Phase B: T2TF |
| 数据链延迟未处理 | `datalink_latency` 已记录但未用于回溯更新 | Phase C: OOSM |
| 仅 CV 运动模型 | 不能很好跟踪机动目标 | Phase C: IMM |
| hit_count 为简单累加器 | 非标准 M/N 滑动窗口（如 3/5） | 可配置化 |
| dt < 0 直接跳过 | 乱序到达量测被忽略 | Phase C: OOSM |
| `ground_radar_to_ecef` 验证模式 | 当前依赖 `sim_config.ground_truth_ref` | 正式版移除真值依赖 |

### 9.2 Phase B 展望（体系级 T2TF）

```
当前 Phase A 输出:
  system_tracks = [platform_tracks, GR1_tracks, GR2_tracks]
  (同一物理目标可能出现 3 条航迹)

Phase B 将实现:
  ① 序贯航迹关联 (N 帧滑动窗口 + 卡方双门限)
  ② 协方差交叉 (CI) 融合
  ③ 体系航迹合并
  → system_tracks 中每个物理目标仅一条航迹
```

---

## 10. 接口契约

### 10.1 函数签名（不变）

```matlab
system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
```

### 10.2 输出 struct 字段（不变）

```matlab
system_tracks(i).id                   % 整数，< 20000=平台，≥ 20000=地面
system_tracks(i).time                 % 标量，地面航迹为 meas_time
system_tracks(i).pos_ecef             % [1×3] ECEF 位置 (m)
system_tracks(i).vel_ecef             % [1×3] ECEF 速度 (m/s)
system_tracks(i).cov                  % [6×6] 协方差
system_tracks(i).status               % 'confirmed' (地面航迹仅输出确认态)
system_tracks(i).source               % 如 'GR1'
system_tracks(i).contributing_sources % cell, 如 {'GR1'}
system_tracks(i).sensor_attrs         % struct (adsb_info, iff_code, esm_info)
```

### 10.3 时间戳不一致须知

地面航迹 `.time` = `meas_time`（量测发生的过去时刻，含数据链延迟）；平台航迹 `.time` = 载机当前仿真时间。下游模块（`run_identification`、`run_threat_assessment`）读取 `.time` 字段时需注意可能不一致。

### 10.4 sim_config 新增字段

```matlab
sim_config.reset_tracks    % bool, true = 强制重置 persistent 状态
```

由 `simulation_gui.m` 在仿真循环前设置为 `true`、首步后设置为 `false`。

---

## 11. 验证指南

### 11.1 前置条件

```matlab
% 清除旧 persistent 状态
clear functions;

% 设置路径
addpath(genpath('D:\CodeStation\Matlab\Master\track-master'));
```

### 11.2 运行

启动 `simulation_gui.m`，使用默认参数（100 批目标，默认地面雷达站配置），点击"运行仿真"。

### 11.3 检查项目

| 检查项 | 方法 | 预期 |
|---|---|---|
| 地面航迹 ID 范围 | `[tracks([tracks.id]>=20000).id]` | 所有 ≥ 20000 |
| 按站分组 | `unique({gr_tracks.source})` | 如 `{'GR1', 'GR2'}` |
| 航迹时间 | `[tracks([tracks.id]>=20000).time]` | 应略小于载机当前仿真时间 |
| 位置合理性 | `[tracks([tracks.id]>=20000).pos_ecef]` | 在地面雷达覆盖范围内 |
| 协方差正定性 | `min(eig(tracks(i).cov))` | > 0 |
| 多次运行不污染 | 连续运行两次，比较地面航迹数 | 应一致（reset 生效） |
| 航迹生成延迟 | 观察首个 `id>=20000` 出现的步数 | ≥ 3 步（确认延迟） |

### 11.4 调试命令

```matlab
% 在 run_system_fusion.m 中临时添加调试输出:
fprintf('[GR] step=%d, n_tracks_db=%d, n_confirmed=%d\n', ...
    ownship_state.step, length(gr_tracks_db), n_gr);

% 查看某条地面航迹的完整状态:
track_i = gr_tracks_db(1);
fprintf('id=%d, source=%s, hit=%d, miss=%d, time=%.2f\n', ...
    track_i.id, track_i.source, track_i.hit_count, track_i.miss_count, track_i.time);
fprintf('pos=[%.0f, %.0f, %.0f], vel=[%.1f, %.1f, %.1f]\n', ...
    track_i.state(1), track_i.state(2), track_i.state(3), ...
    track_i.state(4), track_i.state(5), track_i.state(6));
```

---

## 12. 附录：代码行统计

| 组成部分 | 行号 | 行数 |
|---|---|---|
| 文件头注释 | L1–L33 | 33 |
| 常量与初始化 | L35–L62 | 28 |
| ECEF 转换 + 站级循环 | L64–L114 | 51 |
| 输出组装 | L116–L187 | 72 |
| **主函数合计** | L1–L188 | **188** |
| | | |
| `predict_station_tracks()` | L193–L232 | 40 |
| `associate_station()` | L237–L285 | 49 |
| `process_station_meas()` | L290–L381 | 92 |
| `predict_and_age_station()` | L386–L409 | 24 |
| **辅助函数合计** | L190–L409 | **220** |
| | | |
| **文件总计** | | **410** |

### 关键算法行数

| 算法组件 | 行数 |
|---|---|
| CV 预测 (F + Qd) | 10 |
| 马氏距离代价矩阵 | 18 |
| EKF 更新 (K + x⁺ + P⁺) | 18 |
| 航迹新生/老化/删除 | 30 |

---

> **文档版本**：v1.0  
> **生成日期**：2026-07-03  
> **关联文档**：
> - `docs/run_system_fusion_status_report.md` — 模块开发状态报告
> - `docs/run_system_fusion_phaseA_implementation_plan.md` — V2.2 编码指令白皮书
> - `PROJECT_WORD_PLAN.md` — 项目总体方案文档
