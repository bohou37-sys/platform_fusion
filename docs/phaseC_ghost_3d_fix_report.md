# BugFix: 3D 空间快照中地面雷达航迹消失 — 修复报告

> **版本**: V2.0.1 | **日期**: 2026-07-08 | **作者**: 体系级融合模块开发者
>
> **状态**: ✅ 修复完成 — `raw_gr_tracks` 旁路导出机制全链路打通
>
> **依赖**: Phase C V2.0 (微观埋点 9 字段 + 1Hz 3D 空间快照基线, 1202+254 行)

---

## 目录

1. [Bug 现象与根因](#1-bug-现象与根因)
2. [修复方案](#2-修复方案)
3. [代码变更明细](#3-代码变更明细)
4. [数据流对比 (修复前 vs 修复后)](#4-数据流对比-修复前-vs-修复后)
5. [防护性分析](#5-防护性分析)
6. [回归检查](#6-回归检查)
7. [验证命令](#7-验证命令)

---

## 1. Bug 现象与根因

### 1.1 现象

在 3D 可视化视图中，地面雷达航迹 (G:20xxx) 往往只显示一小段，在成功与机载平台航迹发生关联后，便从 3D 空间中凭空消失。

### 1.2 根因分析

这不是代码运行出错，而是 **"防航迹重影机制" (Ghosting Prevention)** 的意外副作用。

```
┌─────────────────────────────────────────────────────────────────┐
│  run_system_fusion.m — 输出组装 (Step 6.1)                      │
│                                                                 │
│  candidate_gr = 全量确认地面航迹 (例: [GR20042, GR20043, ...])   │
│       │                                                         │
│       ├──→ t2tf_ground_ids 过滤 (剔除已关联的)                   │
│       │                                                         │
│       └──→ gr_confirmed = 纯盲区目标 (例: 仅 [GR20043])         │
│                │                                                │
│                └──→ system_tracks ← run_fusion.m 3D 记录器读取   │
│                     ↑                                           │
│                     └── GR20042 已被剔除！3D 快照中不可见！        │
└─────────────────────────────────────────────────────────────────┘
```

**核心矛盾**: 防重影机制为了态势图清洁，**必须**从 `system_tracks` 中剔除已关联的地面航迹；但 3D 空间快照是为了完整复盘，**必须**看到所有地面航迹（包括已关联的）。两个需求对同一数据源提出了相反的要求。

### 1.3 影响范围

- 仅影响 3D 空间快照 (`results/t2tf_3d_spatial_log.mat`) 中的 `ground_tracks` 字段
- 融合管线 (`system_tracks` → 识别 → 威胁评估) 不受影响
- 微观事件日志 (`t2tf_micro_log.mat`) 不受影响
- 宏观统计 (`t2tf_metrics_log.mat`) 不受影响

---

## 2. 修复方案

### 2.1 设计思路

**不在防重影机制上动手脚**（那会破坏态势图清洁性），而是**在过滤之前截留一份全量副本**，通过新增输出参数旁路传递给 3D 记录器。

```
                     ┌──→ system_tracks (过滤后) → 融合管线
candidate_gr ────────┤
(全量确认航迹)        └──→ raw_gr_tracks (全量)  → 3D 空间快照
                         ★ 新增输出参数
```

### 2.2 接口变更

```matlab
% 修改前:
function system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)

% 修改后:
function [system_tracks, raw_gr_tracks] = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
```

新增输出 `raw_gr_tracks` 包含所有 `hit_count >= 3` 的确认地面航迹（未经防重影过滤的原生 `gr_tracks_db` 子集）。

### 2.3 `raw_gr_tracks` 与 `system_tracks` 的区别

| 属性 | `system_tracks` 中的地面航迹 | `raw_gr_tracks` |
|------|---------------------------|-----------------|
| 数据来源 | `gr_confirmed` (过滤后) | `candidate_gr` (过滤前) |
| 是否包含已关联航迹 | ❌ 被 t2tf_db 过滤剔除 | ✅ 全部保留 |
| 格式 | system_tracks struct (pos_ecef 为行向量) | gr_tracks_db struct (state 为列向量) |
| 用途 | 融合管线 (识别/威胁评估/GUI) | 3D 空间快照落盘 |
| 位置坐标 | `track.pos_ecef` | `track.state(1:3)'` |

---

## 3. 代码变更明细

### 3.1 `run_system_fusion.m` — 3 处修改

#### 变更 1: 函数签名 (第1行)

```matlab
% 修改前:
function system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)

% 修改后:
function [system_tracks, raw_gr_tracks] = run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
```

#### 变更 2: 初始化 (第279行, `gr_confirmed = [];` 之后)

```matlab
gr_confirmed = [];

% ★ 新增：初始化无删减全量航迹输出变量 (供 3D 空间快照使用)
raw_gr_tracks = [];
```

**设计考量**: 在 `if ~isempty(gr_tracks_db)` 之外初始化，确保 `raw_gr_tracks` 在所有代码路径上均有定义（包括 `gr_tracks_db` 为空的情况）。

#### 变更 3: 截留全量数据 (第287行, `candidate_gr` 赋值后)

```matlab
candidate_gr = gr_tracks_db(confirmed_mask);

% ★ 新增：在被防重影过滤前，截留全量数据供 3D 诊断使用
raw_gr_tracks = candidate_gr;
```

**关键时序**: 此行在 Step 6.1 的 t2tf_ground_ids 过滤逻辑**之前**执行，确保 `raw_gr_tracks` 拿到的是未删减的 `candidate_gr`。

### 3.2 `run_fusion.m` — 2 处修改

#### 变更 4: 调用方 (第147行)

```matlab
% 修改前:
system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config);

% 修改后:
[system_tracks, raw_gr_tracks] = run_system_fusion(platform_tracks, ground_radar_meas, sim_config);
```

#### 变更 5: 3D 记录器 ground_tracks 提取 (第223-232行)

```matlab
% 修改前 (读取已过滤的 system_tracks):
snapshot.ground_tracks = [];
gr_idx = 1;
for s_idx = 1:length(system_tracks)
    if system_tracks(s_idx).id >= 20000
        snapshot.ground_tracks(gr_idx).id = system_tracks(s_idx).id;
        snapshot.ground_tracks(gr_idx).pos_ecef = system_tracks(s_idx).pos_ecef;
        gr_idx = gr_idx + 1;
    end
end

% 修改后 (读取全量 raw_gr_tracks):
snapshot.ground_tracks = [];
if exist('raw_gr_tracks', 'var') && ~isempty(raw_gr_tracks)
    for gr_idx = 1:length(raw_gr_tracks)
        snapshot.ground_tracks(gr_idx).id = raw_gr_tracks(gr_idx).id;
        % raw_gr_tracks 内部 state 是列向量 [x;y;z;vx;vy;vz]
        snapshot.ground_tracks(gr_idx).pos_ecef = raw_gr_tracks(gr_idx).state(1:3)';
    end
end
```

**关键差异**:

| 维度 | 修改前 | 修改后 |
|------|--------|--------|
| 数据源 | `system_tracks` (已过滤) | `raw_gr_tracks` (全量) |
| ID 筛选 | `id >= 20000` (运行时判断) | 无需筛选 (均为地面航迹) |
| 坐标提取 | `track.pos_ecef` (已转行向量) | `track.state(1:3)'` (列→行) |
| 防御性 | 无 | `exist('raw_gr_tracks','var')` |

---

## 4. 数据流对比 (修复前 vs 修复后)

### 修复前

```
gr_tracks_db ──→ candidate_gr ──→ [防重影过滤] ──→ gr_confirmed ──→ system_tracks
                                                         │
                                                    GR20042 被剔除!
                                                         │
                                              run_fusion.m 3D 记录器
                                              读取 system_tracks
                                              → ground_tracks 缺失 GR20042 ❌
```

### 修复后

```
gr_tracks_db ──→ candidate_gr ──┬──→ [防重影过滤] ──→ gr_confirmed ──→ system_tracks
                                │                                        (态势图: 清洁)
                                │
                                └──→ raw_gr_tracks (全量副本)
                                         │
                                   run_fusion.m 3D 记录器
                                   读取 raw_gr_tracks
                                   → ground_tracks 完整 ✅
```

---

## 5. 防护性分析

| # | 防护措施 | 位置 |
|---|----------|------|
| 1 | `raw_gr_tracks = []` 在 `if ~isempty(gr_tracks_db)` 之外初始化 | run_system_fusion.m:279 |
| 2 | 空 `gr_tracks_db` 时 `raw_gr_tracks` 保持 `[]` (受初始化保护) | run_system_fusion.m:277-278 |
| 3 | `exist('raw_gr_tracks', 'var')` 防御旧版调用方未接收新输出 | run_fusion.m:225 |
| 4 | `~isempty(raw_gr_tracks)` 空数组短路 | run_fusion.m:225 |
| 5 | 防重影过滤逻辑完全未修改 (零回归风险) | run_system_fusion.m:289-301 |

---

## 6. 回归检查

| 检查项 | 状态 |
|--------|------|
| 防航迹重影动态过滤 (Step 6.1) | ✅ 逻辑未修改，`gr_confirmed` 仍为过滤后结果 |
| `system_tracks` 组装 (Step 6.2) | ✅ 未修改，态势图不出现重影 |
| 识别 / 威胁评估管线 | ✅ 仍使用 `system_tracks`，不受影响 |
| `t2tf_micro_log.mat` 落盘 | ✅ 独立逻辑，不受影响 |
| `t2tf_metrics_log.mat` 落盘 | ✅ 独立逻辑，不受影响 |
| `t2tf_3d_spatial_log.mat` ground_tracks | ✅ 现为全量数据 |
| `t2tf_3d_spatial_log.mat` 其他字段 | ✅ 未修改 |
| 其他调用方 | ✅ `run_system_fusion` 仅被 `run_fusion.m` 调用 |

---

## 7. 验证命令

仿真运行后在 MATLAB 命令行执行：

```matlab
% ===== 1. 加载 3D 空间快照 =====
load('results/t2tf_3d_spatial_log.mat');
fprintf('快照总数: %d\n', length(t2tf_3d_spatial_log.snapshots));

% ===== 2. 检查 ground_tracks 完整性 =====
% 取中间时刻快照 (此时已有航迹关联发生)
mid_k = round(length(t2tf_3d_spatial_log.snapshots) / 2);
snap = t2tf_3d_spatial_log.snapshots(mid_k);
fprintf('t=%.1fs: 真值目标=%d, 平台航迹=%d, 地面航迹=%d\n', ...
    snap.time, ...
    length(snap.true_targets), ...
    length(snap.platform_tracks), ...
    length(snap.ground_tracks));

% ===== 3. 对比首尾快照的地面航迹数 =====
snap_first = t2tf_3d_spatial_log.snapshots(1);
snap_last  = t2tf_3d_spatial_log.snapshots(end);
fprintf('首帧 (t=%.1fs): 地面航迹 %d 条\n', snap_first.time, length(snap_first.ground_tracks));
fprintf('末帧 (t=%.1fs): 地面航迹 %d 条\n', snap_last.time,  length(snap_last.ground_tracks));
% ★ 关键断言: 地面航迹数不应随仿真进行而减少 (修复前会减少)
fprintf('变化: %+d 条 (期望 >= 0, 或为空雷达站时 = 0)\n', ...
    length(snap_last.ground_tracks) - length(snap_first.ground_tracks));

% ===== 4. 验证 system_tracks 仍为过滤后 (态势图清洁性) =====
load('results/simulation_results.mat', 'results');  % 如有保存
if exist('results', 'var') && isfield(results, 'fusion_tracks_history')
    last_tracks = results.fusion_tracks_history{end};
    gr_in_system = sum([last_tracks.id] >= 20000);
    fprintf('system_tracks 中地面航迹数: %d (应 ≤ ground_tracks)\n', gr_in_system);
end

% ===== 5. 验证 raw_gr_tracks 数据格式 =====
% (在 run_fusion.m 中临时添加断点或 disp 验证)
% raw_gr_tracks(i).id       → 整数
% raw_gr_tracks(i).state    → 6×1 double [x;y;z;vx;vy;vz]
% raw_gr_tracks(i).state(1:3)' → 1×3 double (ECEF 位置)
```

---

> **修复总结**: 5 处修改，0 行删除核心逻辑，仅新增 1 个输出参数 + 2 个赋值 + 1 个调用适配 + 1 个数据源切换。防重影机制的态势图清洁性完全保留，3D 空间快照的地面航迹完整性完全恢复。
