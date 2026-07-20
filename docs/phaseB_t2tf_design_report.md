# 体系级 T2TF 航迹融合模块 — Phase B 详细设计报告

> **文档编号**：TRACK-FUSION-PHASEB-001
> **版本**：V1.0
> **日期**：2026-07-06
> **作者**：体系级融合模块开发组
> **状态**：待审批

---

## 目录

1. [执行摘要](#1-执行摘要)
2. [背景与问题陈述](#2-背景与问题陈述)
3. [技术方案](#3-技术方案)
4. [架构与数据结构](#4-架构与数据结构)
5. [子函数详细设计](#5-子函数详细设计)
6. [主流程变更](#6-主流程变更)
7. [接口规范](#7-接口规范)
8. [实施计划](#8-实施计划)
9. [验证策略](#9-验证策略)
10. [风险与缓解](#10-风险与缓解)
11. [与后续阶段的衔接](#11-与后续阶段的衔接)
12. [附录](#12-附录)

---

## 1. 执行摘要

### 1.1 项目背景

本项目在 MATLAB 环境下开发空域仿真与多传感器融合追踪系统。体系级融合模块（`run_system_fusion.m`）负责将本机平台航迹与地面雷达站量测进行二级融合，产生统一的系统级航迹。

### 1.2 Phase A 成果

Phase A（已于 2026-07-03 完成）建立了地面雷达站级航迹跟踪子系统：
- 按雷达站物理隔离，独立维护各站航迹数据库（`gr_tracks_db`）
- 实现了 CV 预测 → GNN 关联 → EKF 更新 → M/N 航迹管理的完整流水线
- 代码量：410 行，含 4 个局部辅助函数

### 1.3 Phase A 遗留问题

当前输出仅为 `[platform_tracks, gr_system_tracks]` 的简单拼接。同一物理目标若被多个信息源同时追踪（本机平台 + GR1 + GR2），输出中将存在**重复航迹**，导致：

- 下游识别模块收到同一目标的多条航迹，造成身份混淆
- 威胁评估模块对同一目标重复计算威胁等级
- 可视化界面出现重叠的航迹线条
- 评估指标无法正确匹配航迹到真实目标

### 1.4 Phase B 目标

1. **站间航迹去重**：检测 GR1 与 GR2 中描述同一物理目标的航迹对，融合为一条
2. **平台-地面航迹融合**：检测本机平台航迹与地面雷达航迹的对应关系，CI 融合
3. **输出统一**：产生无重复的 `system_tracks`，供下游识别、威胁评估、可视化消费

### 1.5 核心技术

| 技术 | 用途 | 理论基础 |
|------|------|----------|
| 何友序贯航迹关联 | 判断两条航迹是否描述同一目标 | 卡方检验 + N帧滑窗 M/N 确认 |
| 协方差交叉融合 (CI) | 在互相关未知时保守融合两条航迹 | 最小化 det(P_CI) 确定最优权重 ω |
| CV 时间对齐 | 将不同时间戳的航迹对齐到同一时刻 | 匀速运动模型预测 |

---

## 2. 背景与问题陈述

### 2.1 系统架构中的位置

```
run_fusion.m (融合调度器)
  ├── run_platform_fusion.m  → platform_tracks   (平台内融合, 当前占位)
  ├── run_system_fusion.m    → system_tracks     (★ 本模块)
  ├── run_identification.m   → identity          (综合识别)
  └── run_threat_assessment.m → threat           (威胁评估)
```

`run_system_fusion.m` 是体系级融合的**唯一入口**，负责将平台内融合结果与地面雷达量测整合为系统级统一航迹。

### 2.2 问题形式化

设第 k 步输出为：

```
system_tracks(k) = [platform_tracks(k), gr_system_tracks(k)]
```

其中：
- `platform_tracks(k)`：占位生成（真值+噪声），每步重新生成，**无跨步状态**
- `gr_system_tracks(k)`：由 `gr_tracks_db` 中 `hit_count ≥ 3` 的确认航迹转换而来

**问题**：存在映射 `f: system_tracks → physical_targets` 是多对一的。即对于物理目标 T₁：
- `platform_track₃` 可能描述 T₁
- `gr_system_track₇`（来自 GR1）可能描述 T₁
- `gr_system_track₁₂`（来自 GR2）可能描述 T₁

### 2.3 当前数据流（Phase A）

```
                    ┌─────────────────────┐
                    │  run_system_fusion  │
                    │                     │
platform_tracks ───→│  Step 1: ECEF转换   │
ground_radar_meas ─→│  Step 2: 站级循环    │
                    │    ├ GR1: 跟踪       │
                    │    └ GR2: 跟踪       │
                    │  Step 3: 简单拼接    │──→ system_tracks (含重复!)
                    └─────────────────────┘
```

### 2.4 Phase B 目标数据流

```
                    ┌──────────────────────────────────┐
                    │        run_system_fusion          │
                    │                                   │
platform_tracks ───→│  Step 1: ECEF转换                 │
ground_radar_meas ─→│  Step 2: 站级循环 (不变)           │
                    │  Step 3: 提取确认地面航迹          │
                    │  Step 4: ★ 站间T2TF (GR1↔GR2)    │
                    │  Step 5: ★ 平台-地面T2TF          │
                    │  Step 6: 输出组装 (去重后)         │──→ system_tracks (无重复)
                    └──────────────────────────────────┘
```

---

## 3. 技术方案

### 3.1 何友序贯航迹关联算法

#### 3.1.1 逐帧卡方检验

对两条来自不同信息源的航迹 A 和 B，在时刻 k：

| 符号 | 含义 | 维度 |
|------|------|------|
| x̂_A(k), x̂_B(k) | 航迹状态估计 | 6×1 |
| P_A(k), P_B(k) | 状态协方差矩阵 | 6×6 |
| Δ(k) = x̂_A(k) − x̂_B(k) | 状态差向量 | 6×1 |
| T(k) = P_A(k) + P_B(k) | 保守差协方差 | 6×6 |
| α(k) = Δ(k)ᵀ · T(k)⁻¹ · Δ(k) | 卡方检验统计量 | 标量 |

在 H₀ 假设（两航迹描述同一目标）下，α(k) 服从自由度为 6 的卡方分布：

```
α(k) ~ χ²(6)
```

**逐帧判决**：

```
d(k) = 1,  if α(k) < η    (本帧通过检验)
d(k) = 0,  otherwise       (本帧未通过)
```

其中 η = χ²ₚ(6) 为给定置信度 p 下的卡方临界值。

> **为什么用 T(k) = P_A + P_B 而非 P_A + P_B − P_AB − P_BA？**
>
> 两条航迹来自不同传感器（或不同雷达站），它们共享共同的过程噪声（目标运动的不确定性），因此存在未知的互相关 P_AB。由于 P_AB 难以实时估计，使用 P_A + P_B 是**保守近似**——它高估了差向量的不确定性，降低了误关联率（以增加漏关联率为代价）。

#### 3.1.2 N 帧滑窗确认

维护一个长度为 N 的二进制滑窗，记录最近 N 帧的逐帧判决结果：

```
W(k) = [d(k−N+1), d(k−N+2), ..., d(k)]
```

**M/N 确认准则**：

```
m(k) = Σ_{i=1}^{N} W_i(k)     (滑窗内通过检验的帧数)
if m(k) ≥ M → 确认关联 (两航迹为同一目标)
```

**参数配置**：

| 参数 | 默认值 | 物理含义 |
|------|--------|----------|
| N | 6 | 滑窗长度。地面雷达更新率 1 Hz，6 帧 = 6 秒观测窗口 |
| M | 4 | 确认阈值。6 帧中需 ≥4 帧通过 = 要求 67% 一致性 |
| η (95%) | 12.59 | χ²₀.₉₅(6)。95% 置信度，平衡误关联与漏关联 |
| η (99%) | 16.81 | χ²₀.₉₉(6)。更高置信度备选 |
| η (99.9%) | 22.46 | χ²₀.₉₉₉(6)。最保守备选 |

**为什么用 6/4 而非 3/3（全票通过）？**
地面雷达检测概率 Pd=0.92，单帧存在约 8% 的漏检。若要求 6/6 全票通过，则漏检一帧即重置计数器，导致确认延迟过长。6/4 容忍最多 2 帧未通过（可能因漏检或短暂遮挡），在确认速度与误关联率之间取得平衡。

### 3.2 协方差交叉融合（Covariance Intersection）

#### 3.2.1 算法原理

当两条航迹被确认关联后，需要将其状态和协方差融合为一条更精确的航迹。由于航迹间存在**未知的互相关**（来自共同的过程噪声和历史信息共享），传统的卡尔曼融合（假设独立）会产生**过于乐观**（协方差过小）的估计。

CI 融合通过引入权重 ω ∈ [0,1] 来保证**一致性**（融合协方差不会低估真实误差）：

```
P_CI⁻¹ = ω · P_A⁻¹ + (1−ω) · P_B⁻¹
x_CI   = P_CI · [ω · P_A⁻¹ · x_A + (1−ω) · P_B⁻¹ · x_B]
```

#### 3.2.2 最优权重选择

ω 通过最小化融合协方差的**行列式**（信息矩阵的逆行列式）来确定：

```
ω* = argmin  det(P_CI(ω))
      ω∈[0,1]
```

**为什么最小化 det(P)？**
det(P) 与状态估计的不确定椭球体积成正比。最小化 det(P_CI) 意味着在 CI 保守性约束下，使融合后的不确定度尽可能小——即从两条航迹中提取尽可能多的信息而不违反一致性。

#### 3.2.3 数值实现

使用 MATLAB `fminbnd`（基于黄金分割搜索和抛物线插值）在 ω ∈ [0.01, 0.99] 上优化：

```matlab
% 预计算协方差的逆 (避免目标函数内重复求逆)
Pa_inv = cov_a \ eye(6);
Pb_inv = cov_b \ eye(6);

% 目标函数
objective = @(w) det(inv(w * Pa_inv + (1-w) * Pb_inv));

% 优化
[omega, ~] = fminbnd(objective, 0.01, 0.99);

% 融合
P_CI_inv = omega * Pa_inv + (1-omega) * Pb_inv;
P_CI = inv(P_CI_inv);
P_CI = (P_CI + P_CI') / 2;  % 对称化
x_CI = P_CI * (omega * Pa_inv * x_a + (1-omega) * Pb_inv * x_b);
```

> ω 区间限制在 [0.01, 0.99] 而非 [0, 1]，避免在端点处协方差奇异（当某条航迹的某个方向方差为无穷大时）。

### 3.3 时间对齐策略

不同地面雷达站的更新时间可能略有偏差（如 GR1 在 t=10.00s，GR2 在 t=10.02s），在进行 T2TF 卡方检验前需要将两条航迹对齐到同一时刻。

**策略**：将时间戳较早的航迹用 CV 模型预测到较晚航迹的时刻。

```
if |dt| ≤ MAX_INTER_STATION_DT (=2.0s):
    对较早的航迹: state ← F(dt) * state, cov ← F*P*F' + Q(dt)
    然后进行卡方检验
else:
    跳过该对 (时间差过大，预测误差不可忽略)
```

这里使用的 F 和 Q 与站级跟踪完全一致（CV 模型 + PCWA 噪声），保证了算法的一致性。

### 3.4 平台-地面融合的特殊处理

由于 `run_platform_fusion.m` 当前为占位实现（每步从真值+噪声重新生成，无持久状态），平台航迹**没有跨步连续性**。因此：

- **站间 T2TF（GR1↔GR2）**：使用完整的序贯关联（N=6, M=4）——两侧均有持久状态
- **平台-地面 T2TF（platform↔GR）**：使用**单帧卡方门控 + 即时 CI 融合**（等效于 N=1, M=1）

架构设计上，平台-地面 T2TF 调用与站间 T2TF **相同的代码路径**，仅 N/M 参数不同。当 `run_platform_fusion.m` 后续实现持久航迹后，只需将 N 从 1 改为 6 即可自动升级为序贯关联。

---

## 4. 架构与数据结构

### 4.1 持久化变量全景

`run_system_fusion.m` 中的所有 `persistent` 变量（跨仿真步保持状态）：

```
┌─────────────────────────────────────────────────────────┐
│                  run_system_fusion.m                     │
│                                                         │
│  Phase A (已有):                                        │
│    persistent gr_tracks_db     % 地面雷达航迹数据库      │
│    persistent gr_next_id       % 地面航迹ID生成器        │
│                                                         │
│  Phase B (新增):                                        │
│    persistent t2tf_db          % T2TF关联假设数据库      │
│    persistent fused_tracks_db  % 融合航迹数据库          │
│    persistent t2tf_next_fused_id % 融合航迹ID生成器      │
│                                                         │
│  Phase A (已有, 新增字段):                               │
│    gr_tracks_db(i).fused_to    % 标记已被融合             │
└─────────────────────────────────────────────────────────┘
```

### 4.2 `t2tf_db` — T2TF 关联假设数据库

每条记录代表一对跨源航迹的"可能为同一目标"的假设。

| 字段 | 类型 | 默认值 | 说明 |
|------|------|--------|------|
| `id_a` | 整数 | — | 航迹 A 的 ID |
| `id_b` | 整数 | — | 航迹 B 的 ID |
| `source_a` | 字符串 | — | 航迹 A 来源：`'platform'` / `'GR1'` / `'GR2'` / … |
| `source_b` | 字符串 | — | 航迹 B 来源 |
| `pair_type` | 字符串 | — | `'inter_station'` (站间) 或 `'platform_ground'` (平台-地面) |
| `window` | [1×N] logical | `false(1,N)` | 最近 N 帧关联标志（循环缓冲区） |
| `window_idx` | 整数 | 1 | 当前写入位置指针 |
| `confirmed` | logical | `false` | 是否已达到 M/N 确认 |
| `omega` | 标量 | `NaN` | 缓存的 CI 最优权重 |
| `last_update_time` | 标量 | — | 最近评估时刻（用于超时清理） |
| `fused_id` | 整数 | 0 | 确认后分配的融合航迹 ID |

**生命周期**：
1. **创建**：首次在两组航迹间检测到卡方门控通过 → 新建条目，window 仅含当前帧结果
2. **更新**：每帧评估 → 写入 window → 检查 M/N → 若达标则标记 confirmed
3. **融合**：confirmed 后 → 执行 CI 融合 → 创建 `fused_tracks_db` 条目 → `fused_id` 回填
4. **消亡**：任一构成航迹被删除 → 标记失效；超过 TIMEOUT 未更新 → 清理

### 4.3 `fused_tracks_db` — 融合航迹数据库

存储已确认并完成 CI 融合的航迹，跨步持久维护。

| 字段 | 类型 | 说明 |
|------|------|------|
| `id` | 整数 | 融合航迹 ID（≥30000） |
| `state` | [6×1] double | 融合状态向量 [x; y; z; vx; vy; vz] |
| `cov` | [6×6] double | 融合协方差矩阵 |
| `time` | 标量 | 最近更新时刻 |
| `status` | 字符串 | `'confirmed'` |
| `source` | 字符串 | 融合来源标识，如 `'GR1+GR2'` |
| `contributing_sources` | cell | 贡献源列表，如 `{'GR1', 'GR2'}` |
| `sensor_attrs` | struct | 合并后的传感器属性 |
| `constituent_ids` | struct数组 | 源航迹追溯：`.source` 和 `.track_id` |
| `hit_count` | 整数 | 累计被 T2TF 更新的次数 |
| `miss_count` | 整数 | 连续未被更新的次数（超阈值则删除） |

**维护策略**：每步对 `fused_tracks_db` 中所有航迹执行 CV 预测（与站级跟踪相同），若航迹的构成源均已消亡且连续 `miss_count > MISS_DELETE`，则删除该融合航迹。

### 4.4 `gr_tracks_db` 扩展字段

| 字段 | 类型 | 默认值 | 说明 |
|------|------|--------|------|
| `fused_to` | 整数 | 0 | 若 >0，表示该地面航迹已被融合到该 ID 的融合航迹中 |

此字段防止同一条地面航迹被重复融合到多条融合航迹中。

### 4.5 ID 命名空间

```
      0 ──────────────────────────────────────────────
          平台航迹 (run_platform_fusion 分配)
  19999 ──────────────────────────────────────────────
          地面雷达站航迹 (Phase A, gr_next_id 起始)
  29999 ──────────────────────────────────────────────
          T2TF 融合航迹 (Phase B, t2tf_next_fused_id 起始)
  30000+ ──────────────────────────────────────────────
```

---

## 5. 子函数详细设计

所有子函数为 `run_system_fusion.m` 文件内的局部函数，遵循 Phase A 的代码组织模式（主函数在前，局部辅助函数在后，用 `% ====` 分隔）。

### 5.1 `gate_value = get_chi2_gate(p, dof)`

**功能**：获取卡方分布逆 CDF 值，带 Statistics Toolbox 自动检测。

**输入**：
- `p`：置信度（如 0.95）
- `dof`：自由度（如 6）

**输出**：
- `gate_value`：卡方临界值

**实现逻辑**：
```
try
    gate_value = chi2inv(p, dof);
catch
    查预置表: [dof=6, p=0.95→12.59; p=0.99→16.81; p=0.999→22.46]
    若 p/dof 不在表中: 用最接近的保守值
end
```

### 5.2 `[t2tf_db, confirmed_pairs] = update_t2tf_window(...)`

**功能**：更新 T2TF 关联假设数据库的滑动窗口，返回新确认的关联对。

**输入**：

| 参数 | 类型 | 说明 |
|------|------|------|
| `t2tf_db` | struct数组 | 当前假设数据库 |
| `tracks_a` | struct数组 | 源 A 的航迹列表 |
| `tracks_b` | struct数组 | 源 B 的航迹列表 |
| `source_a` | 字符串 | 源 A 标识 |
| `source_b` | 字符串 | 源 B 标识 |
| `gate_threshold` | 标量 | 卡方门限 η |
| `N_window` | 整数 | 滑窗长度 |
| `M_confirm` | 整数 | 确认阈值 |
| `current_time` | 标量 | 当前仿真时刻 |

**输出**：
- `t2tf_db`：更新后的假设数据库
- `confirmed_pairs`：[K×2] 矩阵，每行为 `[id_a, id_b]`，新确认的关联对

**处理流程**：

```
1. 构建存活ID集合:
   alive_a = [tracks_a.id]
   alive_b = [tracks_b.id]

2. 更新已有假设:
   for each hyp in t2tf_db:
     if hyp.id_a in alive_a AND hyp.id_b in alive_b:
       track_a = find_track(tracks_a, hyp.id_a)
       track_b = find_track(tracks_b, hyp.id_b)
       时间对齐 (若需要)
       alpha = compute_chi2(track_a, track_b)
       hyp.window(hyp.window_idx) = (alpha < gate_threshold)
       hyp.window_idx = mod(hyp.window_idx, N_window) + 1
       if sum(hyp.window) >= M_confirm:
         hyp.confirmed = true
         confirmed_pairs ← [hyp.id_a, hyp.id_b]
     else:
       hyp.last_update_time = current_time (但不更新window)

3. 发现新候选对:
   for each (a, b) in alive_a × alive_b:
     if (a, b) not in t2tf_db:
       track_a = find_track(tracks_a, a)
       track_b = find_track(tracks_b, b)
       时间对齐 (若需要)
       alpha = compute_chi2(track_a, track_b)
       创建新hyp条目: window仅含当前帧, window_idx=1
       if alpha < gate_threshold:
         hyp.window(1) = true

4. 清理失效假设:
   删除 last_update_time 超时 (TIMEOUT) 的条目
   删除 confirmed=false 且构成航迹均不存在的条目
```

### 5.3 `[fused_state, fused_cov, omega] = fuse_ci(state_a, cov_a, state_b, cov_b, min_omega, max_omega)`

**功能**：CI 融合两条航迹的状态和协方差（纯数学函数，无副作用）。

**输入**：

| 参数 | 类型 | 说明 |
|------|------|------|
| `state_a`, `state_b` | [6×1] | 两条航迹的状态向量 |
| `cov_a`, `cov_b` | [6×6] | 两条航迹的协方差矩阵 |
| `min_omega` | 标量 | ω 搜索下界（默认 0.01） |
| `max_omega` | 标量 | ω 搜索上界（默认 0.99） |

**输出**：

| 参数 | 类型 | 说明 |
|------|------|------|
| `fused_state` | [6×1] | 融合后的状态向量 |
| `fused_cov` | [6×6] | 融合后的协方差矩阵（已对称化） |
| `omega` | 标量 | 最优 CI 权重 |

**数值稳定性措施**：
- 使用 `\` 算子而非 `inv()` 计算协方差的逆
- 融合后执行对称化：`P = (P + P') / 2`
- `fminbnd` 的 `MaxFunEvals` 设为 50（6×6 矩阵的行列式计算量适中）

### 5.4 `fused_track = build_fused_track(track_a, track_b, fused_state, fused_cov, fused_id, current_time)`

**功能**：从两条源航迹和 CI 融合结果，构建符合 `system_tracks` 接口的输出航迹。

**字段合并策略**：

| 输出字段 | 合并规则 |
|----------|----------|
| `id` | 使用 `fused_id` |
| `time` | `max(track_a.time, track_b.time)` |
| `pos_ecef` | `fused_state(1:3)'` (列转行) |
| `vel_ecef` | `fused_state(4:6)'` (列转行) |
| `cov` | `fused_cov` |
| `status` | `'confirmed'` |
| `source` | `'GR1+GR2'` 或 `'platform+GR1'` 等拼接 |
| `contributing_sources` | `union(track_a.contributing_sources, track_b.contributing_sources)` |
| `sensor_attrs` | 见 §5.4.1 |
| `is_fused` | `true`（新增字段） |

#### 5.4.1 sensor_attrs 合并策略

| 子字段 | 合并规则 |
|--------|----------|
| `adsb_info` | 优先采用非空的。若都非空，优先平台航迹的（ADS-B 通常仅平台接收） |
| `iff_code` | 多数表决。若两个源一致 → 采用；若冲突 → `-1`（未知）；若仅一个有值 → 采用该值 |
| `esm_info` | 保留所有非空来源的并集（struct 数组合并） |

### 5.5 `[tracks_out, t2tf_db, next_fused_id] = run_t2tf_on_pair(...)`

**功能**：对两组航迹执行完整的 T2TF 流程——这是站间去重和平台-地面融合的**通用引擎**。

**输入**：`tracks_a`, `tracks_b`, `source_a`, `source_b`, `t2tf_db`, `next_fused_id`, `params`, `current_time`

**处理流程**：

```
1. 调用 update_t2tf_window → 获取新确认的关联对

2. 对每个确认对 [id_a, id_b]:
   a. 提取 track_a (从 tracks_a), track_b (从 tracks_b)
   b. 时间对齐 (预测较早者到较晚者的时刻)
   c. 调用 fuse_ci → fused_state, fused_cov
   d. 调用 build_fused_track → fused_track
   e. 将 fused_track 加入输出列表
   f. 标记源航迹: track_a.fused_to = fused_id, track_b.fused_to = fused_id
   g. 回填 t2tf_db: hyp.fused_id = fused_id

3. 对未关联的航迹: 透传到输出 (保持原ID)

4. 多路融合: 若 N>2 条航迹关联同一目标 → 两两顺序 CI 融合
```

---

## 6. 主流程变更

### 6.1 修改位置

在 `run_system_fusion.m` 的 Step 2（站级循环）和 Step 3（输出组装）之间，插入三个新步骤。

### 6.2 变更后的完整流程

```
run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
│
├── 0. 初始化与重置 (persistent 变量管理)
│     gr_tracks_db, gr_next_id        (Phase A)
│     t2tf_db, fused_tracks_db,       (Phase B 新增)
│     t2tf_next_fused_id              (Phase B 新增)
│     若 sim_config.reset_tracks → 全部重置
│
├── 1. 全局 ECEF 转换
│     all_ecef_tracks = ground_radar_to_ecef(ground_radar_meas, sim_config)
│
├── 2. 站级循环 (Phase A — 完全不变)
│     for each ground_radar_meas station:
│       case ~updated: continue
│       case updated + 空扫描: predict_and_age_station
│       case updated + 正常: process_station_meas
│           (predict → GNN → EKF → init/age/delete)
│
├── 3. [NEW] 提取确认地面航迹
│     将 gr_tracks_db 中 hit_count ≥ HIT_CONFIRM 且 fused_to == 0 的航迹
│     按 source 分组: gr_gr1 = tracks from GR1, gr_gr2 = tracks from GR2
│
├── 4. [NEW] 站间去重 T2TF
│     if gr_gr1 非空 AND gr_gr2 非空:
│       [gr_deduped, t2tf_db, fused_id] = run_t2tf_on_pair(
│           gr_gr1, gr_gr2, 'GR1', 'GR2', t2tf_db, ...)
│       将融合结果存入 fused_tracks_db
│       更新 gr_tracks_db 中被融合航迹的 .fused_to 字段
│     else:
│       gr_deduped = [gr_gr1, gr_gr2]
│
├── 5. [NEW] 平台-地面 T2TF (单帧模式)
│     if platform_tracks 非空 AND gr_deduped 非空:
│       对每对 (platform_track, gr_track) 计算单帧卡方
│       对门控通过的对: CI融合 → 存入 fused_tracks_db
│       更新 gr_tracks_db 中被融合航迹的 .fused_to
│       未关联的 platform_tracks → 保留为 unfused_platform
│
├── 6. [NEW] fused_tracks_db 维护
│     对所有 fused_tracks_db 航迹执行 CV 预测 (对齐到当前时刻)
│     更新 miss_count
│     删除 miss_count > MISS_DELETE 的融合航迹
│
├── 7. 输出组装
│     将以下航迹转换为 system_tracks 格式并拼接:
│       - fused_tracks_db 中的确认融合航迹
│       - 未被融合的平台航迹 (unfused_platform)
│       - 未被融合的地面航迹 (gr_tracks_db 中 fused_to==0 且 hit_count≥3)
│     字段对齐、补全 (保持与 Phase A 兼容)
│
└── 8. 返回 system_tracks
```

### 6.3 与 Phase A 的兼容性

- Step 0-2 **完全不变**，所有 Phase A 功能（站级跟踪、GNN、EKF、M/N 管理）不受影响
- Step 7 输出格式**向后兼容**：字段集合是 Phase A 的超集（新增 `is_fused` 字段）
- 已有的 `reset_tracks` 机制同步重置所有新增 persistent 变量
- 下游模块（`run_identification`, `run_threat_assessment`, 可视化）不需要任何修改

---

## 7. 接口规范

### 7.1 输入接口（不变）

```matlab
system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
```

| 参数 | 类型 | 说明 |
|------|------|------|
| `platform_tracks` | struct数组 | 平台内融合航迹。字段：`.id, .time, .pos_ecef[1×3], .vel_ecef[1×3], .cov[6×6], .status, .source, .sensor_attrs` |
| `ground_radar_meas` | struct数组 | 地面雷达原始量测。字段：`.sensor_id, .sensor_type, .time, .updated, .n_detections, .detections` |
| `sim_config` | struct | 仿真配置。关键字段：`.dt, .ref_lla, .ground_radars, .reset_tracks` |

### 7.2 输出接口（兼容扩展）

| 字段 | 类型 | Phase A | Phase B |
|------|------|---------|---------|
| `id` | 整数 | 1~29999 | 1~29999（未融合），30000+（已融合） |
| `time` | 标量 | ✓ | ✓ |
| `pos_ecef` | [1×3] | ✓ | ✓ |
| `vel_ecef` | [1×3] | ✓ | ✓ |
| `cov` | [6×6] | ✓ | ✓ |
| `status` | 字符串 | ✓ | ✓ |
| `source` | 字符串 | ✓ | ✓（融合航迹为多源拼接） |
| `contributing_sources` | cell | ✓ | ✓（融合航迹为并集） |
| `sensor_attrs` | struct | ✓ | ✓（融合航迹为合并结果） |
| `is_fused` | logical | — | **新增**：标记是否为 T2TF 融合航迹 |

### 7.3 下游兼容性

下游模块仅需 `.id` 和 `.pos_ecef`（可视化）或 `.id` + `.pos_ecef` + `.vel_ecef` + `.cov` + `.sensor_attrs`（识别/威胁评估），新增的 `is_fused` 字段为可选消费：

- `compute_fusion_metrics.m`：通过 `.id` 匹配真值目标，Phase B 的融合航迹 ID 映射由内部 `constituent_ids` 保证可追溯
- `run_identification.m`：读取 `.sensor_attrs`，融合航迹的合并属性优于单源
- `run_threat_assessment.m`：读取 `.pos_ecef` 和 `.vel_ecef`，CI 融合后协方差更精确
- 可视化：仅用 `.id` 和 `.pos_ecef`，不受影响

---

## 8. 实施计划

### 8.1 9步实施序列

按依赖关系排列，每步可独立编译和单元测试：

| 步 | 内容 | 依赖 | 预计代码量 | 预估工时 |
|----|------|------|-----------|----------|
| **1** | **CI 融合核心** `fuse_ci` — 纯数学函数，无状态依赖 | 无 | ~50 行 | 1h |
| **2** | **卡方检验** `compute_t2tf_chi2` — 逐帧检验统计量 | 无 | ~20 行 | 0.5h |
| **3** | **卡方门限** `get_chi2_gate` — chi2inv 自动检测+查表回退 | 无 | ~20 行 | 0.5h |
| **4** | **假设数据库** `update_t2tf_window` + 确认提取 + 失效清理 | 步2,3 | ~100 行 | 2h |
| **5** | **站间门控** — 扫描 gr_tracks_db，时间对齐 + 批量卡方门控 | 步2,3 | ~60 行 | 1.5h |
| **6** | **平台-地面门控** — 单帧卡方门控（N=1 模式） | 步2,3 | ~40 行 | 1h |
| **7** | **构建融合航迹** `build_fused_track` + `run_t2tf_on_pair` | 步1,4 | ~80 行 | 1.5h |
| **8** | **主流程集成** — 修改主体，插入 T2TF 步骤 + fused_tracks_db 维护 | 步1-7 | ~60 行 | 1.5h |
| **9** | **验证脚本** `tests/verify_phaseB.m` — 覆盖 §9 所有验证项 | 步1-8 | ~150 行 | 2h |

**总代码量**：约 580 行（含验证脚本），`run_system_fusion.m` 总长约 900-950 行。
**总预估工时**：约 11.5 小时（含测试）。

### 8.2 里程碑

| 里程碑 | 完成标志 | 对应步骤 |
|--------|----------|----------|
| M1: CI 融合可用 | `fuse_ci` 通过单元测试 | 步1-3 |
| M2: 序贯关联可用 | 假设数据库滑动窗口逻辑通过测试 | 步4 |
| M3: 站间去重可运行 | GR1↔GR2 T2TF 端到端可运行 | 步5,7,8 |
| M4: 平台-地面融合可运行 | 单帧 CI 融合端到端可运行 | 步6,8 |
| M5: 全功能验证通过 | `verify_phaseB.m` 全部通过 | 步9 |

---

## 9. 验证策略

### 9.1 单元测试（`tests/verify_phaseB.m`）

#### 测试1：CI 融合正确性

| 测试用例 | 输入 | 预期输出 |
|----------|------|----------|
| 相同航迹 | x_A = x_B, P_A = P_B | x_CI ≈ x_A, P_CI ≈ P_A, ω ≈ 0.5 |
| 一精一粗 | P_A ≪ P_B (精确度差10倍) | x_CI 更接近 x_A, ω → 1.0 |
| 保守性 | 任意有效 P_A, P_B | det(P_CI) ≤ min(det(P_A), det(P_B)) |
| 对称性 | CI(A,B) vs CI(B,A) | 结果一致 |

#### 测试2：卡方检验正确性

| 测试用例 | 输入 | 预期输出 |
|----------|------|----------|
| 零差 | Δ = 0 | α = 0, 总是通过 |
| 远距离 | Δ ≫ √(P_A+P_B) | α ≫ η, 总是不通过 |
| 边界值 | Δ = √η × √(diag(P_A+P_B)) | α ≈ η |

#### 测试3：M/N 滑窗逻辑

```
给定: N=6, M=4
序列: [T,T,T,T,F,F]  → m=4 → 应确认
序列: [T,T,T,F,F,F]  → m=3 → 不应确认
序列: [T,T,T,T,T,F]  → m=5 → 应确认
序列: [F,F,F,T,T,T]  → m=3 → 不应确认
滚动: 第7帧=T, 滑窗=[T,T,T,F,F,T] → m=4 → 应确认
```

#### 测试4：假设数据库生命周期

- 创建假设 → 数据库增长
- 删除构成航迹 → 假设被清理
- 超时未更新 → 假设被清理
- 确认标志正确翻转

#### 测试5：输出格式兼容性

- 融合航迹包含所有必需的 `system_tracks` 字段
- `contributing_sources` cell 数组正确填充
- `sensor_attrs` 合并符合 §5.4.1 规则
- 下游函数不因新增字段报错

### 9.2 集成测试

使用 `scenario_crossing_groups20.m` 场景（20 目标，A/B 双组垂直交叉）：

1. **去重验证**：同一目标在 GR1 和 GR2 的重叠区内不应产生两条 `system_tracks`
2. **精度验证**：融合航迹的 RMSE 应低于任一单站航迹的 RMSE
3. **航迹计数**：`numel(system_tracks) ≤ numel(platform_tracks) + numel(gr_confirmed)`

### 9.3 蒙特卡洛验证

- 运行 N=20 次随机种子仿真（`scenario_random_airspace.m`, 100 目标, 2 地面站）
- 统计指标：
  - 平均融合航迹数 vs. 期望值（应接近对多站可见的目标数）
  - 融合航迹 RMSE 改善百分比
  - 航迹纯度：正确融合同目标航迹的比例（利用 `target_id_true` 真相标注）

### 9.4 回归验证

- Phase A 所有功能正常：站级跟踪、GNN 关联、EKF 更新、M/N 管理
- GUI 启动、运行、可视化无报错
- 已有的 `verify_stage1.m` 测试全部通过

---

## 10. 风险与缓解

| 风险 | 影响 | 概率 | 缓解措施 |
|------|------|------|----------|
| `fminbnd` 在无 Optimization Toolbox 的环境不可用 | CI 融合无法优化 ω | 低 | `fminbnd` 是基础 MATLAB 函数（非 toolbox），已验证可用。备选：20 点线性扫描 |
| `chi2inv` 在无 Statistics Toolbox 的环境不可用 | 无法动态计算门限 | 中 | 硬编码常用值查表回退（§3.1.2），已在 Phase A 中使用硬编码值 |
| 协方差矩阵接近奇异时 `inv()` 失败 | CI 融合崩溃 | 中 | ω 限制在 [0.01, 0.99]；使用 `\` 算子；添加 try-catch + 正则化回退 |
| 站间航迹时间戳差异过大 | 预测误差导致误关联 | 中 | `MAX_INTER_STATION_DT = 2.0s` 门限，超过则跳过 |
| `t2tf_db` 随仿真时间无限增长 | 内存泄漏 | 中 | 定期超时清理 + 容量上限 `T2TF_MAX_HYPOTHESES = 500` |
| 平台航迹占位导致平台-地面 T2TF 效果有限 | 平台-地面融合精度不高 | 高（已知） | 已设计为 N=1 模式，文档明确标注平台持久化后自动升级 |
| 三站以上场景（GR1+GR2+GR3） | 融合顺序影响结果 | 低（当前仅 2 站） | 顺序两两 CI 融合，架构支持扩展到 N 站 |

---

## 11. 与后续阶段的衔接

### 11.1 Phase C（鲁棒性增强）

| Phase C 任务 | Phase B 准备 |
|-------------|-------------|
| 数据链延迟 OOSM 处理 | `datalink_latency` 字段已由 `ground_radar_to_ecef.m` 计算并存储 |
| IMM 多模型支持 | CI 融合和序贯关联均为模型无关算法，可直接使用 |
| 评估与调参 | `compute_fusion_metrics` 已就绪，融合航迹 ID 可通过 `constituent_ids` 追溯 |

### 11.2 平台融合就绪后

当 `run_platform_fusion.m` 实现持久航迹后：
- 平台-地面 T2TF 从 N=1 升级为 N=6，无需修改 T2TF 引擎代码
- 仅需将调用参数从 `N=1, M=1` 改为 `N=6, M=4`
- `t2tf_db` 的 `pair_type = 'platform_ground'` 自动适配

### 11.3 多源信息去相关融合

`contributing_sources` 和 `constituent_ids` 字段为 Phase C/D 的信息去相关（IDF）融合提供了完整的航迹溯源链。

---

## 12. 附录

### 附录 A：符号对照表

| 符号 | 含义 |
|------|------|
| x̂ | 状态估计向量 [x,y,z,vx,vy,vz]ᵀ |
| P | 状态协方差矩阵 [6×6] |
| Δ | 状态差向量 |
| T | 差协方差矩阵 |
| α | 卡方检验统计量 |
| η | 卡方临界值 |
| ω | CI 融合权重 |
| N | 序贯关联滑窗长度 |
| M | 确认阈值 |
| d(k) | 第 k 帧关联标志 |

### 附录 B：术语缩写

| 缩写 | 全称 | 中文 |
|------|------|------|
| T2TF | Track-to-Track Fusion | 航迹到航迹融合 |
| T2TA | Track-to-Track Association | 航迹到航迹关联 |
| CI | Covariance Intersection | 协方差交叉 |
| GNN | Global Nearest Neighbor | 全局最近邻 |
| EKF | Extended Kalman Filter | 扩展卡尔曼滤波 |
| CV | Constant Velocity | 匀速运动模型 |
| PCWA | Piecewise Constant White Acceleration | 分段常数白加速度 |
| OOSM | Out-of-Sequence Measurement | 乱序量测 |
| IMM | Interacting Multiple Model | 交互多模型 |
| ECEF | Earth-Centered Earth-Fixed | 地心地固坐标系 |
| ENU | East-North-Up | 东北天坐标系 |

### 附录 C：参考资料

1. 何友, 王国宏, 等. "多传感器信息融合及应用." 电子工业出版社, 2000.
2. Julier, S.J., Uhlmann, J.K. "A Non-divergent Estimation Algorithm in the Presence of Unknown Correlations." ACC, 1997.
3. Bar-Shalom, Y., Willett, P.K., Tian, X. "Tracking and Data Fusion: A Handbook of Algorithms." YBS Publishing, 2011.
4. 项目文档：`CLAUDE.md` — 空域仿真与多传感器融合追踪参考文档
5. Phase A 实施报告：`docs/phaseA_implementation_report.md`
6. 信源性能参数：`config/sensor_params.m`（依据《信源性能参数0611(外发版)》）
