# Phase C.2 OOSM 运动学融合 (信息矩阵融合 + 等效前推) — 实施报告

> **版本**: V1.1 | **日期**: 2026-07-10 | **作者**: 体系级融合模块开发者
>
> **状态**: ✅ 信息矩阵融合 (Naive T2TF) + 等效前推运动学融合全链路打通
>
> **依赖**: Phase C V2.0.1 (微观埋点 9 字段 + 1Hz 3D 快照, 1265 行)
>
> **产出**:
> - `fusion/run_system_fusion.m` — 1265 → 1338 行, 新增 1 个局部辅助函数 `fuse_kinematics_oosm`
> - `results/t2tf_metrics_log.mat` — eval_stat 新增 `fusion_count` / `rmse_pre_sum` / `rmse_post_sum`
>
> **V1.1 修订**: 废弃协方差交叉(CI), 替换为信息矩阵融合 (Naive T2TF) — 修复 CI 在精度悬殊场景下的负 dP 发散陷阱

---

## 目录

1. [架构意图](#1-架构意图)
2. [算法原理](#2-算法原理)
3. [四处代码变更](#3-四处代码变更)
4. [数据流追踪](#4-数据流追踪)
5. [防护性编程清单](#5-防护性编程清单)
6. [与 T2TA 时代的对比](#6-与-t2ta-时代的对比)
7. [验证方法](#7-验证方法)
8. [已知限制与后续方向](#8-已知限制与后续方向)
9. [附录: 关键代码段](#9-附录-关键代码段)

---

## 1. 架构意图

### 1.1 从 T2TA 到 T2TF

Phase B/C 的体系级融合实现了一条完整的 T2TA (Track-to-Track Association) 流水线:

```
地面雷达 → 单站 EKF 跟踪 → 数据链打包 (12字段) → 8s 延迟 →
WGS84→ECEF 解包 → 1500帧历史对齐 → M/N=2/3 序贯关联 →
属性旁路缝合 (rcs/type_code/iff_code/model_name)
```

但这仅仅是 **关联 + 属性缝合**, 运动学状态 (`pos_ecef` / `vel_ecef` / `cov`) **从未被融合修正**。

`stitch_attributes` 函数的注释明确写道:
> ★ 绝对禁止修改: pos_ecef, vel_ecef, cov (不做 CI 运动学融合!)

Phase C.2 的任务就是解除这个禁令 — 在保证数值安全的前提下, 引入真正的运动学状态融合。

### 1.2 核心战术约束

| 约束 | 说明 | 对融合的影响 |
|------|------|-------------|
| **8s 数据链延迟** | 加密/排队/中继造成 | 量测到达时为 OOSM (Out-Of-Sequence Measurement) |
| **12 字段报文协议** | 无协方差矩阵, 含位置/速度/RCS/类型等 | 接收端需静态重构协方差 P=diag(150²,30²) |
| **静态协方差不可靠** | 重构值未反映真实估计质量 | 直接卡尔曼更新 → 传闻效应 (rumor propagation) |
| **单帧快照** | 每包仅含瞬时状态, 无历史序列 | 无法构建时间差分信息 |

### 1.3 为什么是信息矩阵融合 + 等效前推

**信息矩阵融合 (Naive T2TF)**:
- 物理前提: 平台机载传感器与数百公里外的地面雷达站物理绝对独立, 互协方差 P_12 = 0
- 精确最优: 在 P_12 = 0 条件下, 信息矩阵直接相加是理论最优融合 (非保守近似)
- 数学保证: P_fused = (P_p⁻¹ + P_g⁻¹)⁻¹ < min(P_p, P_g), 绝对小于任一方
- 废弃 CI 的原因: CI 在精度悬殊时 (P_p=6400 vs P_g=22500), w=0.5 的凸组合导致 P_CI ≈ 9967 > P_p, dP 变负, 协方差膨胀 → 航迹发散

**等效新息前推 (Equivalent Innovation Forwarding)**:
- 不修改历史: 融合发生在历史时刻 t_d, 只提取增量红利 (dX, dP)
- 一步前推: 通过 CV 模型状态转移矩阵 Φ, 将 t_d 的信息增益传播到 t_k
- 零额外延迟: 收到数据包后立即融合, 不等下一帧

```
t_d (采样时刻, ~8s前)              t_k (当前时刻)
    │                                    │
    ├── InfoFusion(X_p_hist, X_g_hist) ─┐│
    ├── dX = X_fused - X_p_hist        ││
    ├── dP = P_p_hist - P_fused        ││
    │                             │     ││
    │              Φ = [I₃  dt·I₃]│     ││
    │                   [0₃   I₃] │     ││
    │                             ▼     ││
    │                    Φ·dX, Φ·dP·Φ'  ││
    │                             │     ││
    └─────────────────────────────┼─────┤│
                                  ▼     ││
              X_curr_new = X_p_curr + Φ·dX
              P_curr_new = P_p_curr - Φ·dP·Φ'
```

---

## 2. 算法原理

### 2.1 第一步: 历史时刻信息矩阵融合 (Naive T2TF)

在数据采样时刻 t_d, 我们手上有两条独立来源的航迹估计:

- **平台航迹历史快照**: (X_p_hist, P_p_hist) — 来自 1500 帧环形缓冲区
- **地面雷达重构航迹**: (X_g_hist, P_g_hist) — 来自数据链报文解包

**物理前提**: 平台机载传感器与远在数百公里外的地面固定雷达站在物理上绝对独立。它们的量测噪声不存在任何相关性 — 互协方差 P_12 = 0。在此前提下, 信息矩阵融合是精确最优解。

信息矩阵融合公式:

```
P_fused⁻¹ = P_p⁻¹ + P_g⁻¹                              (1)
X_fused   = P_fused · (P_p⁻¹ · X_p + P_g⁻¹ · X_g)       (2)
```

**数学保证**:
- 两个正定矩阵的信息矩阵相加: P_p⁻¹ + P_g⁻¹ 的特征值 > max(λ(P_p⁻¹), λ(P_g⁻¹))
- 倒数后 P_fused 的特征值 < min(λ(P_p), λ(P_g))
- **P_fused 绝对小于任一方协方差** — 不依赖任何权重调参

**为何废弃协方差交叉 (CI)**:
CI 在精度悬殊场景下产生致命反噬。以本项目典型数值为例:

| 量 | 值 | 说明 |
|----|-----|------|
| P_p | 80² = 6400 | 机载雷达高精度 |
| P_g | 150² = 22500 | 地面雷达保守重构 |
| CI(w=0.5): P_CI⁻¹ | 0.5/6400 + 0.5/22500 ≈ 1.00×10⁻⁴ | 凸组合信息矩阵 |
| **P_CI** | **≈ 9967** | **> P_p = 6400! 被"差生"拖累** |
| dP = P_p - P_CI | **< 0 (负矩阵)** | **协方差膨胀而非缩减** |

后果: P_curr_new = P_p_curr - Φ·dP·Φ' = P_p_curr + |Φ·dP·Φ'| → 协方差被放大 → 几次循环后航迹波门彻底发散。

**信息矩阵融合的修正效果**:

| 量 | 值 |
|----|-----|
| P_fused⁻¹ | 1/6400 + 1/22500 ≈ 2.01×10⁻⁴ |
| **P_fused** | **≈ 4983 < P_p = 6400** ✓ |
| dP = P_p - P_fused | **> 0 (绝对正半定)** ✓ |

### 2.2 第二步: 提取增量红利

```
dX = X_fused - X_p_hist                                 (3)
dP = P_p_hist - P_fused                                 (4)
```

**关键性质**:
- dX: 地面雷达数据对平台估计的修正量 (位置 + 速度)
- dP: 融合带来的不确定性缩减量 (**数学上绝对正半定**: P_fused < P_p_hist 严格保证)
- 只提取"增量"而非直接用 X_fused: 因为 X_fused 是历史状态, 而我们需要修正的是当前状态

### 2.3 第三步: 状态转移矩阵前推

```
Φ = [I₃   dt·I₃]                                       (5)
    [0₃    I₃ ]

X_curr_new = X_p_curr + Φ · dX                          (6)
P_curr_new = P_p_curr - Φ · dP · Φ'                     (7)
```

**物理直觉**:
- 如果地面雷达说"目标在 t_d 时比你估计的偏东 100m", 那么在 t_k 时, 这个偏差应该沿速度方向传播: `100m + v_east · dt`
- Φ 矩阵恰好完成了这个传播: 位置修正量被速度修正量放大 dt 倍
- 协方差缩减量同样通过 Φ 传播, 保证 P_curr_new 的物理一致性

**为什么是"减"而非"加"?**
- dP = P_p_hist - P_CI ≥ 0 (融合降低了不确定性)
- P_curr_new = P_p_curr - Φ·dP·Φ' (当前协方差也相应减小)
- 这是信息增益的传播, 而非过程噪声的累积

### 2.4 对称化保障

```matlab
P_fused = (P_fused + P_fused') / 2;          % 步骤1后强制对称
P_curr_new = (P_curr_new + P_curr_new') / 2; % 步骤4后强制对称
```

MATLAB 的 `inv()` 在条件数较大时可能产生微小的非对称性 (~1e-15 量级)。
虽然微小, 但协方差矩阵的非对称会破坏后续的马氏距离计算 (S 矩阵必须对称正定)。
两步对称化以几乎零成本消除了这个隐患。

---

## 3. 四处代码变更

### 3.1 变更 1: RMSE 统计量初始化 (L875-877)

**位置**: `consume_datalink_packet` 函数, 性能统计埋点区域

```matlab
% 原有 (4 个计数器):
eval_expected = 0;
eval_correct  = 0;
eval_rejected = 0;
eval_false    = 0;

% 新增 (3 个 RMSE 统计量):
eval_fusion_count  = 0;   % 本数据包内执行融合的次数
eval_rmse_pre_sum  = 0;   % 融合前位置误差累计 (m)
eval_rmse_post_sum = 0;   % 融合后位置误差累计 (m)
```

**字段语义**:

| 字段 | 含义 | 用途 |
|------|------|------|
| `fusion_count` | 触发运动学融合的航迹数 | 归一化分母 (rmse_post_sum/fusion_count) |
| `rmse_pre_sum` | Σ‖X_p_curr(1:3) - true_pos‖ | 平台航迹原始误差 |
| `rmse_post_sum` | Σ‖X_curr_new(1:3) - true_pos‖ | CI 融合后误差 |

**评估结论判据**: 若 `rmse_post_sum / fusion_count < rmse_pre_sum / fusion_count`, 则融合产生了正向增益。

### 3.2 变更 2: 运动学融合植入 (L1084-1133)

**位置**: `consume_datalink_packet` → 模块五 M/N 滑窗确认块内 → `stitch_attributes` 之后

**控制流位置**:

```
for i = 1:n_gr                                    % 遍历每个地面航迹
    ...
    if best_idx > 0 && best_d2 <= GATE_THRESHOLD   % 通过关联门限
        ...
        if sum(window) >= T2TF_WINDOW_M            % M/N 确认
            t2tf_db(e).confirmed = true;
            stitch_attributes(...);                % ← 属性缝合 (保留)
            ┌─────────────────────────────────┐
            │ ★ 新增: CI + 等效前推融合       │  ← Phase C.2 插入点
            │   - 安全锁1: curr_pt_idx 存在性 │
            │   - 安全锁2: dt_delay ∈ (0,15)  │
            │   - 构建 6D 状态向量            │
            │   - 调用 fuse_kinematics_oosm   │
            │   - RMSE 刺探 (仅仿真模式)      │
            │   - 写回 platform_tracks        │
            └─────────────────────────────────┘
        end
    end
    ...
end
```

**关键变量来源**:

| 变量 | 来源 | 说明 |
|------|------|------|
| `hist_tracks(best_idx)` | 1500 帧历史缓冲区 | 平台航迹在 t_d 的快照 |
| `unpacked` | 数据链报文解包 | 地面雷达航迹在 t_d 的估计 |
| `platform_tracks(curr_pt_idx)` | 当前平台航迹数组 | 平台航迹在 t_k 的最新状态 |
| `sample_time` | `packet.sample_time` | 数据采样时刻 (~t_k - 8s) |
| `current_time` | 函数参数 | 当前仿真时刻 |
| `gr_true_id` | `msg.target_id_true` | 上帝探针真值 (仅仿真) |

### 3.3 变更 3: eval_stat 字段扩充 (L1173-1181)

```matlab
% 原有 (5 字段):
eval_stat = struct('time', current_time, ...
                   'expected', eval_expected, ...
                   'correct', eval_correct, ...
                   'rejected', eval_rejected, ...
                   'false_alarm', eval_false);

% 新增 3 字段:
eval_stat = struct('time', current_time, ...
                   'expected', eval_expected, ...
                   'correct', eval_correct, ...
                   'rejected', eval_rejected, ...
                   'false_alarm', eval_false, ...
                   'fusion_count', eval_fusion_count, ...      % ★
                   'rmse_pre_sum', eval_rmse_pre_sum, ...      % ★
                   'rmse_post_sum', eval_rmse_post_sum);       % ★
```

新增字段随 `t2tf_metrics_log.mat` 一同静默落盘。下游消费脚本可按如下方式读取:

```matlab
metrics = load('results/t2tf_metrics_log.mat');
for i = 1:length(metrics.t2tf_eval_metrics)
    m = metrics.t2tf_eval_metrics(i);
    if m.fusion_count > 0
        avg_rmse_pre  = m.rmse_pre_sum  / m.fusion_count;
        avg_rmse_post = m.rmse_post_sum / m.fusion_count;
        fprintf('t=%.1f: RMSE %.1f→%.1f m (%d fusions)\n', ...
            m.time, avg_rmse_pre, avg_rmse_post, m.fusion_count);
    end
end
```

### 3.4 变更 4: 新增 fuse_kinematics_oosm 函数 (L1323-1402)

**位置**: `run_system_fusion.m` 文件末尾, 局部辅助函数 #14

**函数签名**:

```matlab
function [X_curr_new, P_curr_new] = fuse_kinematics_oosm(...
    X_p_hist, P_p_hist, X_g_hist, P_g_hist, X_p_curr, P_p_curr, dt)
```

**输入/输出规范**:

| 参数 | 维度 | 说明 |
|------|------|------|
| `X_p_hist` | [6×1] | 平台航迹历史状态 [px;py;pz;vx;vy;vz] |
| `P_p_hist` | [6×6] | 平台航迹历史协方差 |
| `X_g_hist` | [6×1] | 地面雷达航迹历史状态 |
| `P_g_hist` | [6×6] | 地面雷达航迹协方差 (重构值) |
| `X_p_curr` | [6×1] | 平台航迹当前状态 |
| `P_p_curr` | [6×6] | 平台航迹当前协方差 |
| `dt` | 标量 | t_k - t_d (~8s) |
| `X_curr_new` | [6×1] | 融合修正后的当前状态 |
| `P_curr_new` | [6×6] | 融合修正后的当前协方差 |

**参考文献**:
- S. J. Julier and J. K. Uhlmann, "A non-divergent estimation algorithm in the presence of unknown correlations," *ACC 1997*. (CI 原始文献)
- Y. Bar-Shalom, "Update with out-of-sequence measurements in tracking: exact solution," *IEEE T-AES 2004*. (OOSM A1 算法启发)

---

## 4. 数据流追踪

### 4.1 端到端时序

```
t = t_d (采样)                    t = t_k (当前, t_k = t_d + ~8s)
──────────────────────────────────────────────────────────────────
[平台]
  运行中 ─────────────────────────────► platform_tracks(curr_pt_idx)
  │                                     (X_p_curr, P_p_curr)
  ├── 深拷贝快照存入 history_buffer
  │   (每 0.02s 一步, 30s 窗口 = 1500 帧)
  │
[地面雷达站]
  gr_tracks_db EKF 更新 ──► 打包发送器触发 (每 8s)
  │                          ├── 12字段报文
  │                          ├── sample_time = t_d
  │                          └── 注入延迟队列
  │                               │
  │                          8s 强制延迟
  │                               │
  └───────────────────────────────┼──► consume_datalink_packet(t_k)
                                  │
    [模块三] 解包: WGS84→ECEF
    [模块四] 检索: get_historical_snapshot(t_d) → hist_tracks
    [模块五] 关联: 马氏距离 → best_idx, platform_id
    [模块五] 滑窗: M/N=2/3 → confirmed
    [模块五] 属性: stitch_attributes (保留)
    [模块五] ★ 运动学: fuse_kinematics_oosm ← Phase C.2
              │
              ├── X_curr_new ← X_p_curr + Φ·dX
              ├── P_curr_new ← P_p_curr - Φ·dP·Φ'
              └── 写回 platform_tracks(curr_pt_idx)
```

### 4.2 信息增益传播示意

```
                        不确定度
                          │
    P_p_hist ─────────────┼────────
           ╲              │
            ╲  CI 融合    │  ← dP (不确定性缩减)
             ╲            │
    P_g_hist ─┼────P_CI   │
              │            │
              │  Φ·dP·Φ'  │  ← 前推传播
              │            │
    P_p_curr ─┼────────────┼────────
              ╲            │
               ╲           │  ← 最终缩减
                ╲          │
    P_curr_new ─┼──────────┼────────
                          │
                        时间
              t_d                  t_k
```

---

## 5. 防护性编程清单

### 5.1 两道安全锁

| # | 检查 | 代码 | 防御场景 |
|---|------|------|----------|
| 1 | 平台航迹存活 | `curr_pt_idx = find(...); if ~isempty(curr_pt_idx)` | 历史航迹在 8s 延迟期间被 track_management 删除 |
| 2 | 延迟窗口约束 | `if dt_delay > 0 && dt_delay < 15.0` | 队列错乱/时间戳异常导致 dt 为负或超大 |

### 5.2 协方差兜底

```matlab
if isfield(hist_tracks(best_idx), 'cov') && ~isempty(hist_tracks(best_idx).cov)
    P_p_hist = hist_tracks(best_idx).cov;
else
    P_p_hist = eye(6) * 80^2;   % 占位版平台航迹默认协方差
end
```

当平台融合模块 (`run_platform_fusion`) 处于占位状态时, 航迹可能缺少 `cov` 字段。
兜底值 `eye(6)*80²` 与占位版 `build_placeholder_tracks` 中的噪声标准差 (80m) 一致。

### 5.3 真值探针安全守卫

```matlab
if gr_true_id > 0 && isfield(sim_config, 'ground_truth_ref') ...
   && ~isempty(sim_config.ground_truth_ref)
    gt_idx = find([gt.target_info.id] == gr_true_id, 1);
    if ~isempty(gt_idx)
        step = round(current_time / sim_config.dt);
        if step >= 1 && step <= size(gt.target_traj(gt_idx).pos_ecef, 2)
            % 仅在所有条件满足时才计算 RMSE
        end
    end
end
```

四层嵌套守卫确保:
1. 地面航迹的真值 ID 有效 (>0, 非 sentinel)
2. 仿真配置中有真相数据引用
3. 真值 ID 能在目标列表中找到
4. 步索引在轨迹数组范围内 (步长取整不越界)

### 5.4 数值对称化

| 位置 | 操作 | 原因 |
|------|------|------|
| CI 融合后 | `P_CI = (P_CI + P_CI')/2` | `inv()` 在条件数大时产生 ~1e-15 非对称 |
| 前推更新后 | `P_curr_new = (P_curr_new + P_curr_new')/2` | `Φ*dP*Φ'` 的浮点累积可能破坏对称 |

### 5.5 列向量一致性

MATLAB 中 `pos_ecef` 是 [1×3] 行向量, 但状态向量需要 [6×1] 列向量。
所有构建点使用显式转置 `'` 确保维度正确:

```matlab
X_p_hist = [hist_tracks(best_idx).pos_ecef'; hist_tracks(best_idx).vel_ecef'];
```

### 5.6 不干扰已有逻辑

- 关联逻辑: **零修改** — `best_d2`, `best_idx`, `GATE_THRESHOLD_T2TF` 不变
- 评估埋点: **零修改** — `eval_expected/correct/rejected/false` 计数逻辑不变
- 微观埋点: **零修改** — `micro_events` 结构体和 `window_str` 提取不变
- 属性缝合: **保留** — `stitch_attributes` 仍在运动学融合之前执行

---

## 6. 与 T2TA 时代的对比

| 维度 | Phase B/C (T2TA) | Phase C.2 (T2TA + T2TF) |
|------|------------------|-------------------------|
| **属性融合** | ✅ stitch_attributes | ✅ 保留, 不变 |
| **位置融合** | ❌ 禁止修改 | ✅ 信息矩阵融合 + 等效前推修正 |
| **速度融合** | ❌ 禁止修改 | ✅ 随位置同步修正 |
| **协方差融合** | ❌ 禁止修改 | ✅ 不确定性严格缩减前推 (dP ≥ 0 数学保证) |
| **传闻效应** | N/A (不融合) | ✅ P_12=0 物理前提 + 信息矩阵精确最优 |
| **融合时机** | N/A | ✅ M/N 确认后立即触发 |
| **量化评估** | 关联正确率 | 关联正确率 + 融合前后 RMSE |
| **算法复杂度** | O(1) | O(6³) = O(216) per fusion (6×6 inv) |

---

## 7. 验证方法

### 7.1 静默落盘数据验证

运行仿真后, 检查 `results/t2tf_metrics_log.mat`:

```matlab
metrics = load('results/t2tf_metrics_log.mat');
t2tf = metrics.t2tf_eval_metrics;

% 筛选有融合发生的帧
fusion_frames = t2tf([t2tf.fusion_count] > 0);
fprintf('数据包总数: %d, 触发融合: %d\n', ...
    length(t2tf), length(fusion_frames));

for i = 1:length(fusion_frames)
    m = fusion_frames(i);
    avg_pre  = m.rmse_pre_sum  / m.fusion_count;
    avg_post = m.rmse_post_sum / m.fusion_count;
    pct = (avg_pre - avg_post) / avg_pre * 100;
    fprintf('t=%.1fs: %d次融合, RMSE %.1f→%.1fm (%.1f%%改善)\n', ...
        m.time, m.fusion_count, avg_pre, avg_post, pct);
end
```

### 7.2 关键断言

| 断言 | 验证方式 |
|------|----------|
| P_CI 对称正定 | `all(eig(P_CI) > 0)` — 若失败则 CI 权重或输入异常 |
| P_curr_new 对称正定 | `all(eig(P_curr_new) > 0)` — 若失败则 dP 过大或 dt 异常 |
| dP 正半定 | `all(eig(dP) >= -1e-12)` — 数值容差, CI 理论上保证 dP ≥ 0 |
| RMSE 改善 | `rmse_post_sum < rmse_pre_sum` — 预期大多数帧满足 |
| 协方差缩减 | `trace(P_curr_new) < trace(P_p_curr)` — 融合后不确定性应降低 |

### 7.3 回归检查

- [ ] 地面雷达 EKF 跟踪 (Phase A): 不受影响 (读写独立 persistent)
- [ ] 数据链打包/延迟队列 (模块一/二): 不受影响 (只读)
- [ ] 协方差重构/历史缓冲 (模块三/四): 不受影响 (只读)
- [ ] M/N 序贯关联 (模块五): 不受影响 (GATE_THRESHOLD_T2TF 不变)
- [ ] 微观埋点 (Phase C): 不受影响 (micro_events 结构不变)
- [ ] 3D 空间快照 (Phase C): 受益 — `platform_tracks.pos_ecef` 更精确
- [ ] 综合识别 (run_identification): 受益 — 速度估计更准 → 类型推断更可靠
- [ ] 威胁评估 (run_threat_assessment): 受益 — 位置/速度更准 → tau_s 更精确

---

## 8. 已知限制与后续方向

### 8.1 当前限制

| 限制 | 说明 | 缓解 |
|------|------|------|
| **P_12 = 0 假设** | 假定平台与地面雷达噪声绝对独立 | 物理上合理 (数百km分离, 独立传感器), 但共同过程噪声 (目标机动) 可能引入微弱相关 |
| **CV 模型** | Φ 矩阵假设匀速直线运动 | 8s 窗口内对大多数目标 (非剧烈机动) 合理 |
| **静态 P_g** | 地面雷达协方差 diag(150²,30²) 不反映真实估计质量 | 信息矩阵融合中 P_g 仅作为"软先验", 精确度要求低于 CI |
| **单步前推** | 未考虑过程噪声在 dt 内的累积 | 等效新息前推的理论框架中 dX 不含噪声项 |
| **仅位置 RMSE** | RMSE 刺探只用位置, 未评估速度和协方差质量 | 位置是最终用户最关心的指标 |

### 8.2 后续方向 (Phase D 候选)

1. **P_12 估计与补偿**: 若实测发现性能退化, 可引入互协方差估计
   - 收益: 消除共同过程噪声的微弱相关性
   - 成本: 需在线估计互协方差 (计算量显著增加)

2. **IMM 多模型前推**: 用 CA/CT 模型替代 CV 的 Φ 矩阵
   - 收益: 机动目标 (转弯/加速) 的前推精度大幅提升
   - 成本: 需在历史快照中保存模式概率

3. **过程噪声补偿**: 在 P_curr_new 中加回 dt 窗口的过程噪声
   - `P_curr_new = P_p_curr - Φ*dP*Φ' + Q_dt` (当前版本省略了 +Q_dt)
   - 更保守, 但避免过度自信

4. **自适应信息权重**: P_fused⁻¹ = α·P_p⁻¹ + β·P_g⁻¹
   - 当检测到 P_12 ≠ 0 时, α,β < 1 提供额外鲁棒性

---

## 9. 附录: 关键代码段

### 9.1 fuse_kinematics_oosm 完整实现 (V1.1 信息矩阵融合版)

```matlab
function [X_curr_new, P_curr_new] = fuse_kinematics_oosm(...
    X_p_hist, P_p_hist, X_g_hist, P_g_hist, X_p_curr, P_p_curr, dt)

    % 1. 在历史时刻 (t_d) 进行基于信息矩阵的无偏融合 (Naive T2TF)
    % 物理前提: 平台机载传感器与地面雷达的量测噪声绝对独立
    P_p_inv = inv(P_p_hist);
    P_g_inv = inv(P_g_hist);

    % 信息矩阵直接相加, 绝对保证 P_fused <= P_p_hist
    P_fused = inv(P_p_inv + P_g_inv);
    P_fused = (P_fused + P_fused') / 2;

    % 利用信息矩阵计算最优融合状态
    X_fused = P_fused * (P_p_inv * X_p_hist + P_g_inv * X_g_hist);

    % 2. 提取历史时刻的增量红利
    dX = X_fused - X_p_hist;
    dP = P_p_hist - P_fused; % 此时绝对保证 dP >= 0

    % 3. 构建时空跃迁状态转移矩阵 (6D ECEF CV模型)
    Phi = [eye(3), dt * eye(3);
           zeros(3), eye(3)];

    % 4. 增量等效前推, 注入当前时刻 (t_k)
    X_curr_new = X_p_curr + Phi * dX;
    P_curr_new = P_p_curr - Phi * dP * Phi';
    P_curr_new = (P_curr_new + P_curr_new') / 2;
end
```

### 9.2 调用端完整上下文

```matlab
% consume_datalink_packet 内部, M/N 确认块:
if sum(t2tf_db(e).window) >= T2TF_WINDOW_M
    t2tf_db(e).confirmed = true;

    % 属性旁路缝合 (保留)
    platform_tracks = stitch_attributes(platform_tracks, ...
        platform_id, unpacked);

    % ★ [Phase C.2] 运动学 OOSM 融合
    curr_pt_idx = find([platform_tracks.id] == platform_id);
    if ~isempty(curr_pt_idx)
        dt_delay = current_time - sample_time;
        if dt_delay > 0 && dt_delay < 15.0
            % ... 构建 6D 状态 ...
            [X_curr_new, P_curr_new] = fuse_kinematics_oosm(...
                X_p_hist, P_p_hist, X_g_hist, P_g_hist, ...
                X_p_curr, P_p_curr, dt_delay);

            % RMSE 刺探 (仅仿真模式)
            % ...

            % 写回
            platform_tracks(curr_pt_idx).pos_ecef = X_curr_new(1:3)';
            platform_tracks(curr_pt_idx).vel_ecef = X_curr_new(4:6)';
            platform_tracks(curr_pt_idx).cov      = P_curr_new;
        end
    end
end
```

---

> **报告结束** | 相关文件: `fusion/run_system_fusion.m` (1338 行) | `docs/phaseC2_kinematic_fusion_report.md`
