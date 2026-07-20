# 体系级融合模块 (`run_system_fusion.m`) 开发状态报告

> **撰写人**：体系级融合模块负责人  
> **日期**：2026-07-03  
> **版本**：v1.0  
> **用途**：团队内部对齐——模块当前状态、已识别问题、技术方案与实施路线

---

## 1. 模块概述

### 1.1 模块定位

`run_system_fusion.m` 是融合层（第4层）的**第二级融合模块**，位于 `run_platform_fusion`（平台内融合）之后、`run_identification`（综合识别）之前。

其核心职责是：**将本机平台航迹 (`platform_tracks`) 与地面雷达站量测 (`ground_radar_meas`) 进行体系级融合，输出统一的目标航迹 (`system_tracks`)**。

### 1.2 在融合流水线中的位置

```
run_fusion.m 调度顺序:
  (1) run_platform_fusion   → platform_tracks   [平台内融合，另一位同事负责]
  (2) run_system_fusion     → system_tracks     [← 本模块]
  (3) run_identification    → identity          [另一位同事负责]
  (4) run_threat_assessment → threat            [另一位同事负责]
```

### 1.3 模块职责范围

本模块**仅负责体系级融合**，即"地面雷达数据链信息的接入、处理与融合"。综合识别与威胁评估不在本模块范围内。

---

## 2. 输入/输出接口

### 2.1 函数签名（当前约定）

```matlab
system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
```

### 2.2 输入

| 参数 | 类型 | 来源 | 说明 |
|---|---|---|---|
| `platform_tracks` | struct数组 | `run_platform_fusion` 输出 | 本机6种机载传感器融合后的平台航迹列表 |
| `ground_radar_meas` | struct数组 | `run_preprocessing.ground_radar_meas` | 各站地面雷达当前步量测（球坐标） |
| `sim_config` | struct | GUI → 全流程透传 | 含 `.dt`, `.ref_lla`, `.ground_radars` 站点配置 |

### 2.3 输出

| 字段 | 类型 | 说明 |
|---|---|---|
| `system_tracks(i).id` | 整数 | 体系级航迹编号 |
| `.time` | 标量 | 最近更新时刻 (s) |
| `.pos_ecef` | [1×3] | 融合后ECEF位置 (m) |
| `.vel_ecef` | [1×3] | 融合后ECEF速度 (m/s) |
| `.cov` | [6×6] | 位置+速度协方差矩阵 |
| `.status` | 字符串 | `'tentative'` / `'confirmed'` / `'coasting'` |
| `.source` | 字符串 | 贡献来源，如 `'onboard+GR1+GR2'` |
| `.contributing_sources` | cell数组 | 各贡献节点标识 |
| `.sensor_attrs` | struct | 继承自 `platform_tracks`，含 `adsb_info` / `iff_code` / `esm_info` |

---

## 3. 已完成工作

### 3.1 阶段1：地面雷达球坐标量测 → ECEF坐标转换 ✅

**文件**：`fusion/ground_radar_to_ecef.m`（330行，已完成）

**功能**：将各地面雷达站的球坐标检测 `[range, az, el, rdot]` 转换为与平台航迹统一的 ECEF 坐标系，为后续关联与融合提供坐标系基础。

**实现的处理步骤**：

| 步骤 | 操作 | 方法 |
|---|---|---|
| ① 球坐标 → NED偏移 | `spherical_to_cartesian(range, az, el)` | 标准三角函数变换 |
| ② NED偏移 → ECEF位置 | `ned_to_ecef(pos_ned, station_ecef, station_lla)` | 旋转矩阵变换 |
| ③ 协方差变换 (3×3) | 雅可比链式法则：`J_ecef = R_ned2ecef × J_ned_spherical`，然后 `P_ecef = J × P_spherical × J'` | 解析雅可比矩阵 |
| ④ 径向速度 → ECEF速度 | LOS方向单位向量投影：`vel_ecef = rdot × los_ecef` | 视线方向投影 |
| ⑤ 速度协方差 (3×3) | 沿LOS方向=σ²_rdot，正交方向=大先验 σ²_unobserved=500² | 未观测分量以大协方差表达不确定性 |
| ⑥ 组装6×6全状态协方差 | `P_full = blkdiag(P_pos, P_vel)` | 位置与速度解耦假设 |

**输出结构体字段**（每个地面雷达检测一条）：

```matlab
ecef_track.id               % 暂为0，由融合层分配
ecef_track.time             % 量测时刻
ecef_track.pos_ecef         % [1×3] ECEF位置
ecef_track.vel_ecef         % [1×3] ECEF速度（仅径向分量可靠）
ecef_track.cov              % [6×6] 状态协方差
ecef_track.status           % 'tentative'
ecef_track.source           % 如 'GR1'
ecef_track.station_id       % 来源雷达站编号
ecef_track.datalink_latency % 数据链时延 (s)
ecef_track.meas_spherical   % 原始球坐标（调试用）
ecef_track.target_id_true   % 真实目标ID（仅验证用）
```

**当前集成状态**：`run_system_fusion.m` 第99行已调用 `ground_radar_to_ecef`，将转换后的 `gr_tracks` 追加到 `system_tracks` 尾部（字段对齐后拼接），并为每条航迹标记 `contributing_sources`。

---

## 4. 未完成工作

### 4.1 阶段2：量测-航迹关联 ⬜

**依赖文件**：`fusion/data_association.m`（目前为占位，74行）

**需求描述**：
- 将当前步的地面雷达ECEF检测（来自 `ground_radar_to_ecef`）与已维护的体系航迹列表进行关联
- 关联方法：GNN（全局最近邻）+ 马氏距离门限 + Hungarian算法
- 未关联的量测用于航迹起始，未关联的航迹进入 coasting 状态
- **进阶需求**：体系级T2TF（航迹-航迹关联）时，需要实现**序贯航迹关联法**（何友），利用前N帧（建议N=6~10）的归一化距离累积量 λ_ij ~ χ²(N·dim(x)) 进行双门限判决

### 4.2 阶段3：状态估计与滤波 ⬜

**依赖文件**：`fusion/state_estimation.m`（目前为占位，92行，仅含CV预测骨架）

**需求描述**：
- 对已关联的航迹执行 EKF 预测→更新循环
- 状态向量：x = [px, py, pz, vx, vy, vz]'（ECEF, 6维）
- 运动模型：CV（匀速），过程噪声 Q
- 量测模型：位置量测 h(x) = [px, py, pz]'（线性），速度量测同样线性
- **多站联合滤波**：当同一目标被多个地面雷达站同时检测时，需要序贯处理多个量测更新

### 4.3 阶段4：航迹管理与数据链延迟处理 ⬜

**依赖文件**：`fusion/track_management.m`（目前为占位，57行）

**需求描述**：
- M/N 航迹确认逻辑（建议 M=3, N=5）
- 连续未关联超阈值（建议10步）→ 航迹删除
- 航迹合并（距离过近 → 保留协方差更小者）
- **数据链延迟**：地面雷达量测具有 `datalink_latency` 字段（默认8s），当前转换时已记录但未在融合中处理。需要实现延迟量测的**回溯更新**（out-of-sequence measurement update）

---

## 5. 已识别的关键技术问题

### 5.1 核心问题：融合层函数无状态保持能力

**现象**：

当前 `run_system_fusion` 的调用模式为每仿真步被 `run_fusion` 同步调用一次：

```matlab
% simulation_gui.m 主循环中每步执行:
[tracks, identity, threat] = run_fusion(preprocessed, sim_config);
```

每次进入 `run_system_fusion` 时，函数内部的所有局部变量均为"全新"——上一帧的航迹状态（位置、速度、协方差、关联历史）全部丢失，无法跨仿真步持续跟踪。

**影响**：

跟踪融合本质上是**有状态**的递推过程：航迹的生命周期跨越数百个仿真步，必须跨调用保持以下信息：

- 每条航迹的当前状态估计 (pos_ecef, vel_ecef, cov)
- 航迹状态机 (tentative/confirmed/coasting)
- 确认/删除计数器 (hits, misses)
- 序贯关联所需的历史帧窗口数据

当前架构下，上述数据无处存放，导致无法实现真正的关联-滤波-管理闭环。

### 5.2 依赖模块尚未实现

本模块的阶段2-4**直接依赖于**以下模块的可用实现：

| 模块 | 当前状态 | 对本模块的影响 |
|---|---|---|
| `data_association.m` | 占位（所有量测标记为未关联） | 无法执行量测-航迹匹配 |
| `state_estimation.m` | 占位（仅CV预测，不使用量测更新） | 无法用新量测修正航迹状态 |
| `track_management.m` | 占位（不做任何操作） | 无航迹确认/删除/合并逻辑 |

### 5.3 体系级融合的公共信息问题

体系级 T2TF 融合（本机航迹 + 地面雷达航迹）面临**公共先验信息**（common prior information）问题：两条航迹可能共享相同的传感器量测历史或运动模型先验，导致其估计误差**不独立**。朴素融合（如简单卡尔曼增益加权）会产生过分自信的协方差估计。推荐使用**协方差交叉（CI）融合**作为保守融合策略。

### 5.4 数据链延迟的异步处理

地面雷达站量测带有 `datalink_latency`（默认8s），意味着到达本机融合中心时描述的是**过去时刻**的目标状态。标准 EKF 要求量测按时间顺序处理；延迟量测（OOSM, Out-of-Sequence Measurement）需要特殊处理（如回溯重滤波或滞后平滑）。

---

## 6. 技术方案

### 6.1 状态保持方案：采用 `persistent` 变量

在 `run_system_fusion.m` 内部使用 MATLAB `persistent` 关键字维护跨调用状态：

```matlab
function system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
    persistent system_tracks_state   % struct数组，体系级航迹列表
    persistent next_track_id         % 自增航迹ID计数器
    persistent assoc_window          % struct数组，序贯关联滑动窗口（环形缓冲区）
    persistent window_head           % 环形缓冲区写指针
    persistent track_age             % 各航迹存在步数

    % 首次调用初始化
    if isempty(system_tracks_state)
        system_tracks_state = [];
        next_track_id = 1001;
        assoc_window = repmat(struct('track_states',[],'track_covs',[]), 1, N_window);
        window_head = 0;
    end
```

**理由**：
- 与项目"不使用 classdef"的约束完全一致
- MATLAB `persistent` 是过程式范式下的标准状态保持机制
- 变量作用域仅限于本函数，信息隐藏良好
- 在 `sim_config.reset_tracks` 标志位控制下可重置

### 6.2 序贯航迹关联的滑动窗口方案

采用**环形缓冲区**存储最近N帧（建议 N=6~10）的航迹状态与协方差：

```
帧 k-N+1    帧 k-N+2    ...    帧 k-1      帧 k     ← 滑动窗口
  ↓           ↓                  ↓           ↓
 ε_ij(1)    ε_ij(2)            ε_ij(N-1)   ε_ij(N)   ← 每帧归一化距离
  └──────────┴─────── ... ──────┴───────────┘
                   ↓
       λ_ij = Σ ε_ij(n)  ~ χ²(N × dim(x))
```

每帧写入环形缓冲区，关联时遍历窗口内全部有效帧累加距离统计量。当窗口未填满时（冷启动阶段），按实际帧数调整卡方自由度。

### 6.3 地面雷达独立跟踪子流水线

建议将地面雷达跟踪独立为一个子模块 `run_ground_radar_tracking.m`（或内联在 `run_system_fusion.m` 中），其内部 `persistent` 管理地面雷达专属航迹，流程如下：

```
每帧 ground_radar_meas 进入:
  ① 预测已有地面雷达航迹 → 当前时刻 (CV)
  ② ground_radar_to_ecef → ECEF检测列表
  ③ GNN 关联：马氏距离门限 + Hungarian 匹配
  ④ EKF 更新：关联成功的 track ← meas
  ⑤ 单点起始：未关联量测 → 新 tentative 航迹
  ⑥ M/N 航迹管理：确认/coasting/删除
  ⑦ 输出：地面雷达确认航迹列表 → 供体系级 T2TF 使用
```

### 6.4 体系级 T2TF 融合流程

地面雷达确认航迹生成后，与本机平台航迹做 T2TF：

```
  本机 platform_tracks (ECEF)
       +
  地面雷达 confirmed tracks (ECEF)
       ↓
  序贯航迹关联 (N帧滑动窗口)
       ↓
  协方差交叉 (CI) 融合
       ↓
  体系航迹管理 (合并/去重)
       ↓
  system_tracks 输出
```

---

## 7. 接口依赖与协调事项

### 7.1 对其他模块的依赖

| 依赖项 | 负责方 | 状态 | 影响 |
|---|---|---|---|
| `platform_tracks` 输出格式 | 平台内融合负责人 | 接口已定义，实现为占位 | 本模块可先用占位数据测试，后续对接 |
| `ground_radar_meas` 数据格式 | 预处理/传感器层 | ✅ 已稳定 | 可直接使用 |
| `data_association.m` | 双方共用 | 占位 | **需要协调**：可能需要提供两个版本（单帧GNN + 序贯T2TF） |
| `state_estimation.m` | 双方共用 | 占位 | **需要协调**：接口统一，CV/EKF/UKF 可选 |
| `track_management.m` | 双方共用 | 占位 | **需要协调**：M/N参数可能不同（本机 vs 地面雷达 vs 体系级） |

### 7.2 建议的协调方式

底层共用模块（`data_association`、`state_estimation`、`track_management`）由双方**分别实现初始版本**，之后对齐接口合并。当前建议：

1. 本模块先内联实现最小可用版本，让地面雷达跟踪流水线尽快跑通
2. 平台内融合负责人同步实现其版本
3. 双方对齐后，提取公共逻辑到 `fusion/` 目录下的共用函数

### 7.3 本模块不涉及的输出

以下输出由其他同事负责，本模块仅需保证 `system_tracks` 的数据质量：

- `identity`：目标综合识别（`run_identification`）
- `threat`：威胁评估（`run_threat_assessment`）

---

## 8. 实施路线图

### 8.1 阶段划分

```
Phase A: 地面雷达独立跟踪
  ├── A1: 实现 data_association (GNN + 马氏距离 + Hungarian)
  ├── A2: 实现 state_estimation (EKF 预测+更新, CV模型)
  ├── A3: 实现 track_initiation (单点起始)
  ├── A4: 实现 track_management (M/N确认/删除)
  └── 集成: run_system_fusion 内 persistent + 地面雷达跟踪子流水线

Phase B: 体系级 T2TF
  ├── B1: 序贯航迹关联 (滑动窗口 + 卡方双门限)
  ├── B2: 协方差交叉 (CI) 融合
  └── B3: 体系航迹管理 (合并/去重)

Phase C: 鲁棒性增强
  ├── C1: 数据链延迟 (OOSM) 处理
  ├── C2: 多模型 (IMM) 支持
  └── C3: 评估与调参
```

### 8.2 当前可立即启动的工作

- **Phase A1 + A2**（GNN关联 + EKF滤波）是后续所有工作的基础，建议优先实施
- 可在 `run_system_fusion.m` 内部以 inline 子函数形式实现，先行验证，后续再抽取到共用文件

---

## 9. 风险与缓解

| 风险 | 概率 | 影响 | 缓解措施 |
|---|---|---|---|
| 底层共用模块接口与平台内融合方不兼容 | 中 | 高 | 双方先独立实现再对齐；接口遵循现有 struct 字段约定 |
| 序贯关联法窗口长度 N 的选择需要实测调优 | 高 | 中 | 提供可配置参数，初期用 N=6 跑通后优化 |
| 数据链延迟处理（OOSM）实现复杂度超预期 | 中 | 中 | Phase C 处理，不影响 Phase A/B 的主流程 |
| persistent 变量导致 MATLAB 状态污染（多次运行不清理） | 低 | 中 | 提供 `sim_config.reset_tracks` 重置接口；GUI 每次"运行"前调用 `clear functions` |

---

## 10. 附录：当前代码文件清单

| 文件 | 行数 | 状态 | 责任人 |
|---|---|---|---|
| `fusion/run_system_fusion.m` | 177 | 占位（透传+拼接） | 本模块负责人 |
| `fusion/ground_radar_to_ecef.m` | 330 | ✅ 完成 | 本模块负责人 |
| `fusion/run_fusion.m` | 189 | 架构完成 | 融合层 |
| `fusion/run_platform_fusion.m` | 145 | 占位 | 平台内融合负责人 |
| `fusion/data_association.m` | 74 | 占位 | 待协调 |
| `fusion/state_estimation.m` | 92 | 占位 | 待协调 |
| `fusion/track_fusion.m` | 62 | 占位 | 待协调 |
| `fusion/track_initiation.m` | 65 | 占位 | 待协调 |
| `fusion/track_management.m` | 57 | 占位 | 待协调 |
| `fusion/run_identification.m` | 135 | 占位 | 识别负责人 |
| `fusion/run_threat_assessment.m` | 160 | 占位 | 威胁评估负责人 |
| `preprocessing/run_preprocessing.m` | 128 | 分流透传 | 预处理负责人 |

---

> **下一步行动**：请各相关方审阅本报告，就第7节（接口依赖与协调）和第8节（实施路线图）达成一致后，启动 Phase A 开发。
