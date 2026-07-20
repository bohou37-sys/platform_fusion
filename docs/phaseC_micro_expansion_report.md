# Phase C 微观埋点扩容 + 3D 空间快照 — 实施报告

> **版本**: V2.0 | **日期**: 2026-07-08 | **作者**: 体系级融合模块开发者
>
> **状态**: ✅ 微观埋点 6→9 字段扩容 + 1Hz 3D 空间快照全链路打通
>
> **依赖**: Phase C V1.3 (微观埋点 6 字段基线, 1171 行)
>
> **产出**:
> - `results/t2tf_micro_log.mat` — 9 字段逐事件日志 (含 `platform_true_id`, `window_str`, `ground_pos_ecef`)
> - `results/t2tf_3d_spatial_log.mat` — 1Hz 降采样 3D 空间全息快照

---

## 目录

1. [架构意图](#1-架构意图)
2. [变更 1: 微观事件日志扩容 (run_system_fusion.m)](#2-变更-1-微观事件日志扩容-run_system_fusionm)
3. [变更 2: 1Hz 3D 空间快照 (run_fusion.m)](#3-变更-2-1hz-3d-空间快照-run_fusionm)
4. [数据产出规格](#4-数据产出规格)
5. [防护性编程清单](#5-防护性编程清单)
6. [回归检查](#6-回归检查)
7. [下游消费接口](#7-下游消费接口)
8. [附录: 验证命令](#8-附录-验证命令)

---

## 1. 架构意图

### 1.1 从一维甘特图到三维物理空间

Phase C V1.3 的微观埋点 (6 字段) 解决了"何时、谁"的问题，但无法支撑 3D 空间复盘：

| 痛点 | 根因 | 对策 |
|------|------|------|
| 无法定位肇事真身 | False Alarm 时不知道平台航迹对应的物理目标 | 追加 `platform_true_id` |
| 无法透视 M/N 滑窗时序 | 不知道错联是瞬时抖动还是连续虚警 | 追加 `window_str` |
| 无法标定错联空间位置 | 不知道数据链下发时地面雷达的 3D 坐标 | 追加 `ground_pos_ecef` |
| 全量 3D 数据导致崩溃 | 50Hz 记录太密 (~2M points @ 300s) | 1Hz 降采样 (~300 snapshots) |

### 1.2 两个文件的职责分工

```
run_system_fusion.m                  run_fusion.m
┌────────────────────────┐          ┌──────────────────────────┐
│ consume_datalink_packet│          │ 融合管线外层             │
│                        │          │                          │
│ 每 8s 数据包到达时:     │          │ 每 0.02s 仿真步:         │
│  ├─ 上帝裁判 (逐航迹)   │          │  ├─ 检查时间锁 (1Hz)     │
│  ├─ 记录 micro_event   │          │  ├─ 截取全战场快照       │
│  │   (9 字段, 逐事件)  │          │  │   本机+真相+平台+地面  │
│  └─ 提取 window_str    │          │  └─ 覆盖落盘             │
│                        │          │                          │
│ 产出: micro_log.mat    │          │ 产出: 3d_spatial_log.mat │
└────────────────────────┘          └──────────────────────────┘
```

---

## 2. 变更 1: 微观事件日志扩容 (run_system_fusion.m)

**基线**: 1171 行 → **变更后**: 1202 行 (+31)

### 2.1 结构体字段演进

```
V1.3 (6 字段)              V2.0 (9 字段)
─────────────────          ─────────────────────────────────
time                   →   time
true_id                →   true_id
ground_id              →   ground_id
platform_id            →   platform_id
d2                     →   d2
status                 →   status
                             + platform_true_id   ★ 肇事真身
                             + window_str         ★ 滑窗时序
                             + ground_pos_ecef    ★ 3D坐标
```

### 2.2 修改点清单 (6 处)

| # | 行号 | 操作 | 内容 |
|---|------|------|------|
| 1 | 140 | 扩容 | `t2tf_micro_logs` 持久化初始化 6→9 字段 |
| 2 | 874 | 扩容 | `micro_events` 本地初始化 6→9 字段 |
| 3 | 1002-1004 | 新增 | Correct 分支: `platform_true_id`=真身, `ground_pos_ecef`=unpacked, `window_str`='' |
| 4 | 1019-1021 | 新增 | False Alarm 分支: `platform_true_id`=真身(≠gr_true_id), 其余同上 |
| 5 | 1037-1039 | 新增 | Rejected 分支: `platform_true_id`=-1, 其余同上 |
| 6 | 1091-1110 | 新增 | for 循环末尾: window_str 提取逻辑 |

### 2.3 三种状态下新字段的值

| 字段 | Correct | False Alarm | Rejected |
|------|---------|-------------|----------|
| `platform_true_id` | `== gr_true_id` | `!= gr_true_id` (>0) | **-1** |
| `ground_pos_ecef` | `unpacked.pos_ecef` (数据链下发的 WGS84→ECEF 坐标) | 同 | 同 |
| `window_str` | `[✅ ❌ ✅]` 格式 | 同 | 同 (或 `[无记录]`) |

### 2.4 window_str 提取逻辑

```matlab
% 位置: for i = 1:n_gr 循环末尾 (t2tf_db 更新后)
% 安全守卫: micro_events(end).ground_id == msg.id
%           ↓ 防止 platform_true_id==-1 静默跳过时的跨迭代污染

if gr_true_id > 0 && ~isempty(micro_events) && micro_events(end).ground_id == msg.id
    % 搜索 t2tf_db 查找对应条目的 window 布尔数组
    for e = 1:length(t2tf_db)
        if t2tf_db(e).ground_id == curr_gr
            if curr_plat == -1 || t2tf_db(e).platform_id == curr_plat
                w = t2tf_db(e).window;           % [true, false, true]
                w_strs = {'❌', '❌', '❌'};      % 默认全否
                w_strs(w) = {'✅'};              % 逻辑索引替换
                win_str = sprintf('[%s %s %s]', ...);
                break;
            end
        end
    end
    micro_events(end).window_str = win_str;
end
```

**关键安全守卫分析**:

```
迭代 i=1: gr_true_id=42 → 记录 micro_event(1) ✅
         → window_str 提取成功 (ground_id 匹配)

迭代 i=2: gr_true_id=43, platform_true_id=-1 → 静默跳过, 不记录
         → micro_events 仍只有 [event(1)]
         → 守卫 micro_events(end).ground_id == msg.id 阻止
         → event(1).window_str 不会被误写 ✔
```

### 2.5 完整 micro_event 字段表 (9 字段)

| # | 字段名 | 类型 | 说明 |
|---|--------|------|------|
| 1 | `time` | double | 仿真时间 (s), 甘特图 X 轴 |
| 2 | `true_id` | int | 地面目标真实身份, 甘特图 Y 轴锚点 |
| 3 | `ground_id` | int | 地面雷达航迹 ID (≥20000) |
| 4 | `platform_id` | int | 配对的平台航迹 ID (-1=未关联) |
| 5 | `d2` | double | 最小马氏距离 (inf=无任何匹配) |
| 6 | `status` | char | `'correct'` / `'false_alarm'` / `'rejected'` |
| 7 | `platform_true_id` | int | 平台航迹的真实身份 (诊断"错配给了谁") |
| 8 | `window_str` | char | M/N 滑窗状态串: `[✅ ❌ ✅]` |
| 9 | `ground_pos_ecef` | [1×3] double | 数据链下发的 3D ECEF 坐标 (高亮定位点) |

---

## 3. 变更 2: 1Hz 3D 空间快照 (run_fusion.m)

**基线**: 189 行 → **变更后**: 254 行 (+65)

### 3.1 插入位置

```matlab
% run_fusion.m 数据流:

platform_tracks = run_platform_fusion(...);     % 模块1
system_tracks   = run_system_fusion(...);        % 模块2
identity        = run_identification(...);        % 模块3
threat          = run_threat_assessment(...);     % 模块4
tracks          = system_tracks;                  % 输出赋值

% ★★★ 1Hz 3D 空间快照 — 在此处插入 ★★★

% fallback 占位逻辑 ...
```

选择此位置的原因：此时 `platform_tracks`、`system_tracks`、`ownship_state`、`preprocessed` 均已完成计算，数据最新鲜。

### 3.2 时间锁机制 (替代 `mod()`)

```matlab
persistent next_snapshot_time;   % 初始值 0

% 触发条件: 当前时间 ≥ 时间锁 - dt/2 (容差)
if current_t >= (next_snapshot_time - sim_config.dt / 2)
    % ... 采集快照 ...
    next_snapshot_time = next_snapshot_time + 1.0;  % 推进至下一秒
end
```

**为什么不用 `mod(time, 1)`**：
- 浮点累积误差在 15000 步后可能达到 ~0.03s，导致 `mod(300.0, 1)` ≠ 0
- 时间锁以整数步进，完全免疫浮点累积误差
- 50Hz 采样率保证每 1.0s 恰好被触发一次

### 3.3 快照数据结构

```matlab
t2tf_3d_spatial_log(1).static          % 静态场景 (仅存一次)
    .ref_lla                           % 参考原点 [lat, lon, alt]
    .radars(r).id                      % 地面雷达站 ID
    .radars(r).pos_ecef                % 地面雷达站 ECEF [1×3]

t2tf_3d_spatial_log(1).snapshots(k)    % 动态快照 (每秒一条, k=1..~300)
    .time                              % 当前仿真时刻 (s)
    .ownship_pos_ecef                  % 本机 ECEF [1×3]
    .true_targets(t).id                % 真实目标 ID
    .true_targets(t).pos_ecef          % 真实目标 ECEF [1×3]
    .platform_tracks(p).id             % 机载平台航迹 ID
    .platform_tracks(p).pos_ecef       % 平台航迹 ECEF [1×3]
    .ground_tracks(g).id               % 地面雷达航迹 ID (≥20000)
    .ground_tracks(g).pos_ecef         % 地面航迹 ECEF [1×3]
```

### 3.4 数据量估算

| 参数 | 值 |
|------|-----|
| 仿真时长 | 300s |
| 快照频率 | 1Hz |
| 快照总数 | ~300 条 |
| 每快照含目标 | 100 真值 + ~100 平台 + ~N 地面 |
| 每快照大小 | ~(1+100+100+N)×3×8 ≈ 5-10 KB |
| 总文件大小 | ~1.5-3 MB |

对比 50Hz: ~75-150 MB，降采样节省约 **50 倍**。

---

## 4. 数据产出规格

### 4.1 文件清单

| 文件 | 变量名 | 更新频率 | 大小 |
|------|--------|----------|------|
| `results/t2tf_micro_log.mat` | `t2tf_micro_logs` | 每数据包 (约每 8s) | ~几十 KB |
| `results/t2tf_3d_spatial_log.mat` | `t2tf_3d_spatial_log` | 每秒 | ~1.5-3 MB |
| `results/t2tf_metrics_log.mat` | `t2tf_eval_metrics` | 每数据包 | ~几 KB |

### 4.2 三文件关系

```
t2tf_metrics_log.mat  ── 宏观统计 (柱状图)
t2tf_micro_log.mat    ── 微观事件 (甘特图)  ← 本次扩容至 9 字段
t2tf_3d_spatial_log.mat ── 3D 空间快照 (态势图)  ← 本次新增
```

三者在相同时间戳下可通过 `time` 字段联表分析。

---

## 5. 防护性编程清单

| # | 防护措施 | 位置 |
|---|----------|------|
| 1 | `micro_events(end).ground_id == msg.id` 安全守卫 | run_system_fusion.m:1091 |
| 2 | `isempty(next_snapshot_time)` 首帧保护 | run_fusion.m:174 |
| 3 | `isfield(sim_config, 'reset_tracks')` 重置保护 | run_fusion.m:168 |
| 4 | `isempty(is_spatial_init) || ~is_spatial_init` 双重检查 | run_fusion.m:186 |
| 5 | `exist('results', 'dir')` 目录保护 | 两处 |
| 6 | `isfield(ownship_state, 'time')` 字段守卫 | run_fusion.m:179 |
| 7 | `isfield(preprocessed, 'ground_truth_ref')` 真相可用性检查 | run_fusion.m:203 |
| 8 | 三个早退分支均赋值 `micro_events = []` | run_system_fusion.m:845,856 |
| 9 | `gr_true_id > 0` 上帝探针有效守卫 | 多处 |
| 10 | `curr_plat == -1 || t2tf_db(e).platform_id == curr_plat` Rejected 容错 | run_system_fusion.m:1097 |

---

## 6. 回归检查

| 检查项 | 状态 |
|--------|------|
| `eval_correct/eval_false/eval_rejected` 计数逻辑 | ✅ 未修改 |
| `t2tf_db` 滑窗更新逻辑 | ✅ 未修改 |
| `stitch_attributes` 属性缝合 | ✅ 未修改 |
| 防航迹重影动态过滤 | ✅ 未修改 |
| `t2tf_metrics_log.mat` 保存 | ✅ 独立于新逻辑 |
| `t2tf_micro_log.mat` 保存 (V1.3) | ✅ 字段扩容向后兼容 (旧 6 字段→新 9 字段) |
| `consume_datalink_packet` 函数签名 | ✅ 未变化 (仍为 4 输出) |
| `run_fusion` 函数签名 | ✅ 未变化 (仍为 3 输出) |
| Phase A/B 核心融合逻辑 | ✅ 未修改 |

---

## 7. 下游消费接口

### 7.1 微观事件日志 (9 字段)

```matlab
load('results/t2tf_micro_log.mat');
ev = t2tf_micro_logs(1);
% ev.time, ev.true_id, ev.ground_id, ev.platform_id
% ev.d2, ev.status
% ev.platform_true_id   ← NEW: 肇事真身
% ev.window_str         ← NEW: M/N 滑窗状态
% ev.ground_pos_ecef    ← NEW: 3D 坐标
```

### 7.2 3D 空间快照

```matlab
load('results/t2tf_3d_spatial_log.mat');
% t2tf_3d_spatial_log.static.ref_lla       — 参考原点
% t2tf_3d_spatial_log.static.radars        — 地面雷达站
% t2tf_3d_spatial_log.snapshots(k).time    — 第 k 秒
% t2tf_3d_spatial_log.snapshots(k).ownship_pos_ecef
% t2tf_3d_spatial_log.snapshots(k).true_targets   — 真值 3D
% t2tf_3d_spatial_log.snapshots(k).platform_tracks — 平台航迹 3D
% t2tf_3d_spatial_log.snapshots(k).ground_tracks   — 地面航迹 3D
```

### 7.3 3D 态势图渲染建议 (给美工同事)

```
场景元素:
  本机:             ownship_pos_ecef (蓝色三角)
  真实目标 (100个):  true_targets(t).pos_ecef (绿色点)
  平台航迹:         platform_tracks(p).pos_ecef (青色点)
  地面航迹 (≥20000): ground_tracks(g).pos_ecef (橙色点)
  地面雷达站:        static.radars(r).pos_ecef (橙色三角, 静态)

错误高亮 (从 micro_log 读取):
  时间匹配:  spatial_log.snapshots(k).time ≈ micro_log(n).time
  空间定位:  micro_log(n).ground_pos_ecef → 在 3D 场景中画红色高亮球
  肇事标注:  micro_log(n).platform_true_id → 连线至对应的 true_target
```

---

## 8. 附录: 验证命令

仿真运行后在 MATLAB 命令行执行：

```matlab
% ===== 1. 验证微观日志 9 字段完整性 =====
load('results/t2tf_micro_log.mat');
fprintf('总事件数: %d\n', length(t2tf_micro_logs));
fprintf('字段数: %d\n', numel(fieldnames(t2tf_micro_logs)));  % 应为 9

% 确认新字段存在且非空
assert(isfield(t2tf_micro_logs, 'platform_true_id'), '缺 platform_true_id!');
assert(isfield(t2tf_micro_logs, 'window_str'),       '缺 window_str!');
assert(isfield(t2tf_micro_logs, 'ground_pos_ecef'),  '缺 ground_pos_ecef!');

% ===== 2. 验证 window_str 格式 =====
ws = {t2tf_micro_logs.window_str};
fprintf('window_str 示例: %s\n', ws{1});
% 预期输出类似: [✅ ❌ ✅] 或 [❌ ❌ ❌] 或 [无记录]

% ===== 3. 验证 3D 空间快照 =====
load('results/t2tf_3d_spatial_log.mat');
fprintf('快照数: %d\n', length(t2tf_3d_spatial_log.snapshots));
fprintf('静态雷达站数: %d\n', length(t2tf_3d_spatial_log.static.radars));

% 检查第一条快照
s0 = t2tf_3d_spatial_log.snapshots(1);
fprintf('t=%.1fs, 本机: [%.0f,%.0f,%.0f]\n', ...
    s0.time, s0.ownship_pos_ecef);
fprintf('  真值目标: %d, 平台航迹: %d, 地面航迹: %d\n', ...
    length(s0.true_targets), length(s0.platform_tracks), length(s0.ground_tracks));

% ===== 4. 交叉验证: 两种日志的时间对应 =====
micro_times = unique([t2tf_micro_logs.time]);
snap_times  = [t2tf_3d_spatial_log.snapshots.time];
fprintf('微观事件时间跨度: %.1f~%.1fs (%d个唯一时刻)\n', ...
    min(micro_times), max(micro_times), length(micro_times));
fprintf('空间快照时间跨度: %.1f~%.1fs (%d条)\n', ...
    min(snap_times), max(snap_times), length(snap_times));

% ===== 5. 验证各状态数量 =====
fprintf('Correct:     %d\n', sum(strcmp({t2tf_micro_logs.status}, 'correct')));
fprintf('False Alarm: %d\n', sum(strcmp({t2tf_micro_logs.status}, 'false_alarm')));
fprintf('Rejected:    %d\n', sum(strcmp({t2tf_micro_logs.status}, 'rejected')));
```

---

> **下一步**: 将两份 `.mat` 文件交给可视化同事，分别开发 `plot_track_gantt.m` 和 3D 态势图联动视图。
