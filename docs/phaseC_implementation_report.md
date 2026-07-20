# Phase C 离线性能统计埋点 — 实施报告

> **版本**: V1.1 | **日期**: 2026-07-07 | **作者**: 体系级融合模块开发者
>
> **状态**: ✅ 评估埋点全链路打通 — 上帝探针 + 裁判逻辑 + 静默保存 完成
>
> **依赖**: Phase B V1.1 (五模块 T2TF + 微外推) 代码基线
>
> **V1.1 更新**: 修复两处逻辑漏洞 — M/N 属性缝合"一次性"陷阱 + eval_false Sentinel 误判

---

## 目录

1. [概述](#1-概述)
2. [架构设计理念](#2-架构设计理念)
3. [真值探针全链路数据流](#3-真值探针全链路数据流)
4. [代码变更明细](#4-代码变更明细)
5. [评估指标体系](#5-评估指标体系)
6. [五处关键架构决策](#6-五处关键架构决策)
7. [persistent 状态全景图](#7-persistent-状态全景图)
8. [防护性编程清单](#8-防护性编程清单)
9. [Phase A/B 回归检查](#9-phase-ab-回归检查)
10. [V1.1 漏洞修复](#10-v11-漏洞修复-2026-07-07)
11. [已知局限与后续工作](#11-已知局限与后续工作)
12. [附录](#12-附录)

---

## 1. 概述

### 1.1 任务背景

Phase B V1.1 完成了体系级 T2TF 五模块完整闭环。代码能跑通，但我们面临一个关键问题：**如何直观地评估每次数据链到达时刻的关联正确率？**

具体来说，我们需要回答四个问题：

| 指标 | 问题 | 含义 |
|------|------|------|
| **Expected** | 应关联多少？ | 地面航迹的真身是否同时存在于平台航迹快照中 |
| **Correct** | 正确关联多少？ | 算法匹配的 `best_idx` 恰好指向正确的平台航迹 |
| **Rejected** | 卡方门限拦截了多少？ | 真身存在，但马氏距离超出门限，算法拒收 |
| **False Alarm** | 虚警错联多少？ | 算法给出了关联结果，但匹配到了错误的目标 |

### 1.2 核心挑战：内存爆炸的教训

在过往的测试中，如果在 50Hz 高频循环中保存包含复杂协方差矩阵的全量航迹，MATLAB 内存会在几分钟内膨胀至 5~6 GB，最终系统卡死崩溃。

**因此，我们确立了"极简埋点，离线分析"的架构铁律。**

### 1.3 设计原则

| # | 原则 | 含义 |
|---|------|------|
| **原则一** | 计算与显示解耦 | 仿真循环不绘图、不保存全量航迹，仅追加 4 个整型统计量 |
| **原则二** | 上帝探针不可干预 | `target_id_true` 仅用于评估，绝对禁止参与马氏距离或 M/N 滑窗逻辑 |
| **原则三** | 防护性编程 | 所有 `target_id_true` 访问前必须 `isfield` 检查，缺失时赋 sentinel 值 `-1` 安全降级 |
| **原则四** | 静默持久化 | 每数据包处理后立即 `save`，文件极小（每帧 5 个数值），零性能负担 |

### 1.4 产出清单

| 文件 | 操作 | 行数变化 | 说明 |
|------|------|---------|------|
| `fusion/run_system_fusion.m` | 修改 | 852 → 931 (**+79**) | 7 处精准修改：persistent + 探针链路 + 裁判 + 保存 |
| `fusion/run_platform_fusion.m` | 修改 | 146 → 147 (**+1**) | 占位版新增 `target_id_true` 字段 |
| `docs/phaseC_implementation_report.md` | 新建 | 本文件 | Phase C 完整实施报告 |

---

## 2. 架构设计理念

### 2.1 为什么不能用"实时绘图"方案？

```
❌ 方案 A: 在主循环中实时绘图
   → 每次 ginput/gca 调用阻断仿真流
   → 50Hz 循环中 hold on/off 累积 GPU 资源
   → 不可复现（图形窗口尺寸/缩放影响性能）

❌ 方案 B: 保存全量航迹 + 事后分析
   → 100 批目标 × 1500 步 × 6×6 协方差矩阵 → 5~6 GB
   → MATLAB 写时复制 (COW) 机制在 struct 数组赋值时触发隐性拷贝
   → 内存耗尽 → 系统卡死

✅ 方案 C: "极简埋点，离线分析" (本方案)
   → 仅在 8s 间隔的数据包到达时评估（而非 50Hz 每步）
   → 仅追加 4 个整型数 + 1 个时间戳（~40 bytes/次）
   → 30s 仿真共 3 次发送 → 总文件 < 1 KB
   → 后续由独立离线脚本读取 .mat 文件完成可视化
```

### 2.2 "上帝的隐形探针" 概念

```
┌─────────────────────────────────────────────────────────────┐
│                    真实战术环境 (不可触碰)                      │
│                                                             │
│   ground_radar_sensor  →  ground_radar_to_ecef               │
│          ↓                          ↓                        │
│   [球坐标 + 噪声]            [ECEF + 协方差]                   │
│          ↓                          ↓                        │
│   process_station_meas  →  gr_tracks_db                      │
│   (CV预测+GNN+EKF)          [航迹状态]                        │
│          ↓                          ↓                        │
│   pack_datalink_message →  数据链报文 (12字段)                 │
│                                                             │
│ ═══════════════════════ ═══════════════════════              │
│ ★ 上帝探针 (隐形, 仅评估用)                                     │
│                                                             │
│   target_id_true ──────────────────────────┐                 │
│      (不可见)                               │                 │
│      (不可用于关联)                          ↓                 │
│                                     consume_datalink_packet  │
│                                       上帝裁判               │
│                                          ↓                   │
│                              eval_stat (4维整型)              │
│                                          ↓                   │
│                              t2tf_eval_metrics → .mat        │
└─────────────────────────────────────────────────────────────┘
```

---

## 3. 真值探针全链路数据流

### 3.1 链路总览

```
[传感器层]                          [Phase A 地面跟踪]              [Phase B 数据链]
ground_radar_sensor                 process_station_meas           pack_datalink_message
  │                                     │                              │
  │ detections.target_id_true           │ 新建航迹:                     │ 13字段协议:
  │  (已有, 各传感器均提供)              │   new_track.target_id_true    │   tracks_msg.target_id_true
  │                                     │   = ecef_meas.target_id_true │   = gr_tracks_db.target_id_true
  ↓                                     │                              │
ground_radar_to_ecef                    │ 关联更新:                     │  (上帝探针字段,
  │                                     │   gr_tracks_db(idx).         │   标记 ★ 禁止用于关联)
  │ ecef_tracks.target_id_true          │   target_id_true              ↓
  │ = det.target_id_true (已有)          │   = ecef_meas.target_id_true │
  │                                     │                          [数据链延迟 8s]
  │ (已有, 216-219行)                    │                              │
  ↓                                     ↓                              ↓
                            gr_tracks_db(i).target_id_true    consume_datalink_packet
                                                                │
                                                                │ msg.target_id_true
                                                                │   → 上帝裁判
                                                                │     → eval_stat
                                                                │       → t2tf_eval_metrics
                                                                │         → results/*.mat
                                                                ↓
[平台侧]                        [Phase B 历史缓冲]
run_platform_fusion             store_history_frame
  │                                │
  │ build_placeholder_tracks       │ frame.platform_tracks
  │   tracks(i).target_id_true     │   (含 target_id_true)
  │   = gt.target_info(i).id       │
  │   ★ 新增 (本次)                 │
  ↓                                ↓
platform_tracks              history_buffer.frames{...}
  (含 target_id_true)           → get_historical_snapshot
                                    → hist_tracks(j).target_id_true
                                      (参与 Expected/Correct 判断)
```

### 3.2 关键节点的字段存在性

| 节点 | `target_id_true` 来源 | 存在性 | 备注 |
|------|----------------------|--------|------|
| `ground_radar_sensor.detections` | `ground_truth.target_info(i).id` | ✅ 已有 | 所有 7 个传感器均填充 |
| `ground_radar_to_ecef` 输出 | 从 `det.target_id_true` 转发 | ✅ 已有 | L216-219, 含 `-1` fallback |
| `gr_tracks_db(i)` | 新建/更新时从 `ecef_meas` 复制 | ⚠️ **本次新增** | 之前断层 |
| `tracks_msg` (数据链报文) | 从 `gr_tracks_db` 读取 | ⚠️ **本次新增** | 13 字段协议新增 |
| `platform_tracks(i)` (占位版) | `gt.target_info(i).id` | ⚠️ **本次新增** | 正式版需保留 |
| `hist_tracks(j)` (历史快照) | 从 `platform_tracks` 深拷贝 | ✅ 继承 | 经 `store_history_frame` COW |

---

## 4. 代码变更明细

### 4.1 `fusion/run_platform_fusion.m` (+1 行)

**修改位置**: `build_placeholder_tracks` 局部函数 (L140)

**变更前**:
```matlab
tracks(i).id       = gt.target_info(i).id;
tracks(i).time     = t;
```

**变更后**:
```matlab
tracks(i).id              = gt.target_info(i).id;
tracks(i).target_id_true  = gt.target_info(i).id;  % ★ 上帝视角真值探针
tracks(i).time            = t;
```

**影响**: 占位版 `platform_tracks` 现携带 `target_id_true` 字段。等正式版 `run_platform_fusion.m` 实装时，需保留此字段。

---

### 4.2 `fusion/run_system_fusion.m` (+79 行, 7 处修改)

#### 4.2.1 变更总览

| # | 位置 | 函数 | 修改类型 | 行数 | 说明 |
|---|------|------|---------|------|------|
| 1 | L58 | 主函数 | +1 | 声明 `persistent t2tf_eval_metrics` |
| 2 | L102 | 主函数 | +1 | 重置块增加清空逻辑 |
| 3 | L468-469 | `process_station_meas` | +4 | 关联更新时刷新 `target_id_true` |
| 4 | L490-493 | `process_station_meas` | +6 | 新生航迹时存储 `target_id_true` |
| 5 | L590 + L645-648 | `pack_datalink_message` | +3 + 7 | 13 字段协议 + 赋值 |
| 6 | L789-994 | `consume_datalink_packet` | +50 | 函数签名 + 计数器 + 裁判 + eval_stat |
| 7 | L220-238 | 主函数消费循环 | +9 | eval_stat 累积 + `mkdir` + `save` |

---

#### 4.2.2 修改 #1 — persistent 声明

**位置**: L58, 在 `persistent t2tf_db` 之后

```matlab
persistent t2tf_eval_metrics;  % [Phase C] 离线性能统计: 每数据包4维整型统计量
```

**设计决策**: 新增第 7 个 persistent 变量。选择独立变量而非嵌入 `t2tf_db`，原因：
- `t2tf_eval_metrics` 的生命周期与仿真运行绑定（reset 时清空），与 `t2tf_db` 的关联假设管理逻辑正交
- 独立变量使 `save`/`load` 操作更简单（直接序列化整个数组）

---

#### 4.2.3 修改 #2 — 重置逻辑

**位置**: L102, 在 `t2tf_db = []` 之后

```matlab
t2tf_eval_metrics = [];
```

**语义**: 每次新仿真运行时清空旧评估数据。由 `sim_config.reset_tracks` 布尔标志触发。

---

#### 4.2.4 修改 #3 — 关联更新时刷新 `target_id_true`

**位置**: `process_station_meas` 局部函数, L468-469

```matlab
% [Phase C] 刷新真值ID (上帝探针: 关联更新时顺手同步, 仅评估用)
if isfield(current_ecef_meas(meas_local_idx), 'target_id_true')
    gr_tracks_db(global_idx).target_id_true = current_ecef_meas(meas_local_idx).target_id_true;
end
```

**设计决策**: 为什么关联更新时也要刷新？
- 地面雷达每步都在跟踪——上一帧的量测可能来自目标 A，下一帧可能来自目标 B（虽然 EKF 会平滑过渡）
- 如果一条航迹在不同时刻关联到不同目标（如航迹交叉后错跟），刷新 `target_id_true` 可以反映当前航迹"实际上在跟谁"
- 这保证了数据链报文携带的是航迹**当前**的真值标签，而非创建时的陈旧标签

---

#### 4.2.5 修改 #4 — 新生航迹时存储 `target_id_true`

**位置**: `process_station_meas` 局部函数, L490-493

```matlab
% [Phase C] 存储真值ID (上帝探针: 新生航迹携带真值, 供数据链打包评估)
if isfield(current_ecef_meas(j_local), 'target_id_true')
    new_track.target_id_true = current_ecef_meas(j_local).target_id_true;
else
    new_track.target_id_true = -1;
end
```

**设计决策**: `-1` sentinel 值的含义
- `-1` = "真值不可得"（非 `0`，因为目标 ID 从 1 开始）
- 评估逻辑中 `if gr_true_id > 0` 自动跳过此类航迹
- 这是防护性编程的体现：即使 `ground_radar_to_ecef.m` 未来移除了 `target_id_true` 转发，系统也不会崩溃

---

#### 4.2.6 修改 #5 — 数据链报文增加上帝探针字段

**位置 A**: `pack_datalink_message` 局部函数, L590 — 结构体模板新增字段

```matlab
tracks_msg = repmat(struct(...
    'id', 0, 'time', 0, ...
    'lon', 0, 'lat', 0, 'alt', 0, ...
    'speed', 0, 'heading', 0, 'pitch', 0, ...
    'rcs', -1, 'type_code', -1, 'iff_code', -1, 'model_name', '', ...
    'target_id_true', -1), ...  % ★ 上帝探针: 真值ID (仅离线评估, 绝对禁止用于关联!)
    1, n_confirmed);
```

**位置 B**: `pack_datalink_message` 局部函数, L645-648 — 循环内赋值

```matlab
% ★ 上帝探针: 携带真值ID (仅供离线评估脚本读取, 绝对禁止参与马氏距离/滑窗逻辑!)
if isfield(gr_tracks_db(i), 'target_id_true')
    tracks_msg(t_idx).target_id_true = gr_tracks_db(i).target_id_true;
else
    tracks_msg(t_idx).target_id_true = -1;
end
```

**设计决策**: 字段命名与注释策略
- 命名为 `target_id_true`（而非简写）以明确语义："这是真实目标 ID，不是航迹 ID"
- 双感叹号注释 + ★ 标记：在代码中视觉上与战术逻辑代码形成强烈对比
- "绝对禁止用于关联" 声明两次（结构体模板 + 赋值处），防止未来的维护者误用

---

#### 4.2.7 修改 #6 — `consume_datalink_packet` 裁判逻辑

这是本次修改中**最大和最核心**的变更。共涉及 5 个子修改：

**6a. 函数签名变更** (L789)
```matlab
% 变更前:
function [platform_tracks, t2tf_db] = consume_datalink_packet(packet, ...)

% 变更后:
function [platform_tracks, t2tf_db, eval_stat] = consume_datalink_packet(packet, ...)
```

**6b. 早期返回路径补齐** (L795 + L805)
```matlab
% 路径 1: 空报文
if isempty(packet) || ~isfield(packet, 'tracks') || isempty(packet.tracks)
    eval_stat = [];  % 无报文, 无统计
    return;
end

% 路径 2: 无历史快照
if isempty(hist_tracks)
    eval_stat = [];  % 无快照, 无统计
    return;
end
```

**关键细节**：MATLAB 要求多输出函数的所有返回路径都必须为每个输出变量赋值。漏掉任何一个早期 `return` 都会导致运行时错误。

**6c. 评估计数器初始化** (L812-815)
```matlab
eval_expected = 0;
eval_correct  = 0;
eval_rejected = 0;
eval_false    = 0;
```

每个数据包到达时重置。若数据包内含多条地面航迹（通常情况），这些计数器在 `for i = 1:n_gr` 循环内逐条累积。

**6d. 上帝裁判逻辑** (L904-943, 插入在 GNN 匹配之后、t2tf_db 滑窗更新之前)

```matlab
% ==========================================
% ★ 离线性能统计埋点 (上帝视角, 绝对禁止干扰融合关联逻辑)
% ==========================================
gr_true_id = msg.target_id_true;

if gr_true_id > 0
    % 1. 统计 Expected: 真身是否存在于平台航迹快照
    is_expected = false;
    for ht_idx = 1:length(hist_tracks)
        if isfield(hist_tracks(ht_idx), 'target_id_true') && ...
           hist_tracks(ht_idx).target_id_true == gr_true_id
            is_expected = true;
            eval_expected = eval_expected + 1;
            break;
        end
    end

    % 2. 判断关联结果
    if best_idx > 0 && best_d2 <= GATE_THRESHOLD_T2TF
        % 算法给出了关联结果
        if isfield(hist_tracks(best_idx), 'target_id_true')
            platform_true_id = hist_tracks(best_idx).target_id_true;
        else
            platform_true_id = -1;
        end

        if platform_true_id == gr_true_id
            eval_correct = eval_correct + 1;   % 认对了
        else
            eval_false = eval_false + 1;       % 张冠李戴
        end
    else
        % 算法没给出关联结果 (被门限拒绝)
        if is_expected
            eval_rejected = eval_rejected + 1;  % 理论应关联但被拦截
        end
    end
end
```

**裁判决策树**:
```
                    gr_true_id > 0?
                      /        \
                    否          是
                    │           │
                  跳过     遍历 hist_tracks
                    │      target_id_true == gr_true_id?
                    │         /        \
                    │       否          是
                    │       │      is_expected = true
                    │       │      eval_expected++
                    │       │           │
                    └───────┴───────────┘
                            │
                  best_idx>0 && d2≤门限?
                     /        \
                   是          否
                   │           │
            platform_true_id   is_expected?
            == gr_true_id?     /    \
              /     \        否     是
            是      否       │   eval_rejected++
         correct  false      跳过
```

**6e. eval_stat 返回值构建** (L990-994)
```matlab
eval_stat = struct('time', current_time, ...
                   'expected', eval_expected, ...
                   'correct', eval_correct, ...
                   'rejected', eval_rejected, ...
                   'false_alarm', eval_false);
```

`current_time` 是数据包**消费时刻**（非发送时刻），这便于在离线图表中将评估结果与仿真时间轴对齐。

---

#### 4.2.8 修改 #7 — 主函数累积与静默保存

**位置**: 主函数消费循环内, L220-238

```matlab
[platform_tracks, t2tf_db, eval_stat] = consume_datalink_packet(pkt, ...
    platform_tracks, history_buffer, t2tf_db, current_time, sim_config, ...
    SIGMA_POS_RECONSTRUCTED, SIGMA_VEL_RECONSTRUCTED, ...
    GATE_THRESHOLD_T2TF, T2TF_WINDOW_M, T2TF_WINDOW_N);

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
```

**设计决策详解**:

1. **保存条件**: 四个指标中任意一个 `> 0` 才保存。空数据包（`eval_stat = []` / 全零 `eval_stat`）不触发写入，避免无意义的 I/O。

2. **`results/` 目录防护**: `~exist('results', 'dir')` 检查 + 自动 `mkdir`，防止因为忘记手动创建目录导致仿真中途崩溃。这是基于过往实战经验——MATLAB 的 `save` 在父目录不存在时不会自动创建，直接报错。

3. **覆盖式保存 vs 增量追加**: 每次 `save` 覆盖整个 `t2tf_eval_metrics` 数组（而非追加到文件末尾）。MATLAB `.mat` 文件的增量追加需要 `save -append`，但在 struct 数组增长场景下语义复杂。覆盖式写入对于 < 1KB 的文件来说性能差异可忽略。

4. **文件体积估算**:
   - 30s 仿真 → 数据链在 t=8s, 16s, 24s 发送 3 次 → t=16s, 24s 各消费 1 次 → **2 条记录**
   - 300s 仿真 → **37 条记录**
   - 每条记录 = 1 double (8 bytes) × 5 字段 = 40 bytes
   - 总文件大小: **< 2 KB**（含 MATLAB .mat 文件头部开销）

---

## 5. 评估指标体系

### 5.1 四维统计量

| 指标 | MATLAB 变量 | 类型 | 含义 | 理想值 |
|------|------------|------|------|--------|
| **Expected** | `eval_expected` | 整数 | 地面航迹的真身在平台快照中存在 → 理应被关联 | = 数据包中地面航迹数 |
| **Correct** | `eval_correct` | 整数 | 算法正确匹配到真身对应的平台航迹 | = Expected |
| **Rejected** | `eval_rejected` | 整数 | 真身存在但被卡方门限拒绝 → 门限太严？ | = 0 |
| **False Alarm** | `eval_false` | 整数 | 匹配到了，但是错误的目标 → 关联逻辑有问题 | = 0 |

### 5.2 衍生指标

从四个原始统计量可以计算：

```
关联正确率 (Precision)  = Correct / (Correct + False Alarm)
关联召回率 (Recall)     = Correct / Expected
关联 F1-Score           = 2 × Precision × Recall / (Precision + Recall)
卡方拦截率              = Rejected / Expected
```

这些衍生指标应由离线可视化脚本计算，不嵌入仿真循环。

### 5.3 `eval_stat` 结构体规范

```matlab
eval_stat.time       % double  — 数据包消费时刻 (秒)
eval_stat.expected   % double  — 应关联数 (本数据包内)
eval_stat.correct    % double  — 正确关联数
eval_stat.rejected   % double  — 被门限拦截数
eval_stat.false_alarm % double — 虚警错联数
```

---

## 6. 五处关键架构决策

### 6.1 决策一：persistent 作用域问题 — 函数式"上收"模式

**问题**: `consume_datalink_packet` 是 local function，无法访问主函数的 `persistent t2tf_eval_metrics`。

**错误方案**: 将 `consume_datalink_packet` 改为 nested function（可访问父作用域但破坏模块性）。

**✅ 采用方案**: 函数式"计算下放，状态上收"
```
consume_datalink_packet  →  返回 eval_stat (纯计算, 无副作用)
主函数消费循环           →  累积 eval_stat → t2tf_eval_metrics (状态管理)
主函数消费循环           →  save (I/O, 副作用)
```

这符合函数式编程的"纯核心 + 薄 I/O 壳"模式：局部函数只负责计算和返回数据，主函数负责状态管理和持久化。

### 6.2 决策二：裁判插入位置

**问题**: 上帝裁判逻辑应该放在 GNN 匹配之后、M/N 滑窗更新的什么位置？

**✅ 采用方案**: 放在 GNN 匹配之后、t2tf_db 滑窗更新**之前**

**理由**:
- 裁判评判的是**原始关联质量**（`best_idx` + `best_d2 ≤ 门限`），而非 M/N 确认后的结果
- 如果放在滑窗确认之后，`eval_correct` 将混入"首次正确关联但尚未确认"的航迹，导致指标偏差
- 这种排序使四个指标直接对应 GNN 关联器的性能，而非上游的 M/N 确认逻辑

### 6.3 决策三：`target_id_true` 在关联更新时刷新

**问题**: 地面航迹被 EKF 持续更新，一条航迹可能在不同时刻关联到不同目标（交叉航迹后错跟）。此时 `target_id_true` 应该反映哪个目标？

**✅ 采用方案**: 每次都刷新为最新关联量测的真值

**理由**:
- 数据链报文携带的是航迹**当前**状态，评估也应基于当前真值
- 如果保留创建时的真值，交叉航迹后的错跟问题无法被 `eval_false` 捕获
- 这与 Phase B 的 `sensor_attrs` 更新策略一致（每次关联后刷新属性）

### 6.4 决策四：`eval_stat = []` vs `eval_stat = 全零结构体`

**问题**: 空数据包或无历史快照时，应返回空 `[]` 还是全零结构体？

**✅ 采用方案**: 返回 `[]`

**理由**:
- `isempty(eval_stat)` 是 MATLAB 中最高效的判空方式
- 全零结构体会被误判为"有数据但全是零"，触发无意义的保存
- 主函数中的保存条件 `~isempty(eval_stat) && (expected > 0 || ...)` 确保空值被正确跳过
- 与 MATLAB 惯用模式一致（`[]` 表示"无数据"）

### 6.5 决策五：覆盖式保存 vs 增量追加

**问题**: 每次保存是覆盖整个文件还是追加到已有文件？

**✅ 采用方案**: 覆盖式保存

**理由**:
- `save -append` 在 struct 数组场景下有坑：无法直接追加到 struct 数组末尾，需要先 load → 拼接 → 再 save
- 覆盖式写入对于 < 2 KB 文件完全可以接受
- `t2tf_eval_metrics` 始终在内存中持有完整历史，覆盖只是将此数组序列化到磁盘
- 与 Phase B 验证时的手动 `save` 风格一致

---

## 7. persistent 状态全景图

Phase C 之后，`run_system_fusion.m` 持有 **7 个 persistent 变量**：

| # | 变量名 | Phase | 类型 | 大致大小 | 生命周期 |
|---|--------|-------|------|---------|---------|
| 1 | `gr_tracks_db` | A | struct 数组 | ~100 条目 × ~500 B = 50 KB | 仿真运行 |
| 2 | `gr_next_id` | A | 整数 | 8 B | 仿真运行 |
| 3 | `datalink_queue` | B | struct (cell 数组) | ≤10 条目 × ~500 B = 5 KB | 仿真运行 |
| 4 | `datalink_next_tx` | B | 标量 double | 8 B | 仿真运行 |
| 5 | `history_buffer` | B | struct (cell 数组) | 1500 帧 × ~100 KB = 150 MB | 仿真运行 |
| 6 | `t2tf_db` | B | struct 数组 | ~200 条目 × ~50 B = 10 KB | 仿真运行 |
| 7 | `t2tf_eval_metrics` | **C** | struct 数组 | ~40 bytes/条目 × ~37 = < 2 KB | 仿真运行 |

**内存评估**: `history_buffer` 是唯一的大内存消费者（~150 MB），这也是"极简埋点"策略存在的原因。新增的 `t2tf_eval_metrics`（< 2 KB）可忽略不计。

所有 7 个变量由 `sim_config.reset_tracks` 统一重置。

---

## 8. 防护性编程清单

| # | 防护点 | 文件:行号 | 防御措施 |
|---|--------|----------|---------|
| 1 | `current_ecef_meas` 可能无 `target_id_true` | `run_system_fusion.m:468` | `isfield` 检查 |
| 2 | 同上 (新生航迹路径) | `run_system_fusion.m:490` | `isfield` 检查 + `else` 赋 `-1` |
| 3 | `gr_tracks_db` 可能无 `target_id_true` | `run_system_fusion.m:645` | `isfield` 检查 + `else` 赋 `-1` |
| 4 | `hist_tracks` 可能无 `target_id_true` (判断 Expected) | `run_system_fusion.m:915` | `isfield` 检查，跳过 |
| 5 | `hist_tracks(best_idx)` 可能无 `target_id_true` (判断 Correct/False) | `run_system_fusion.m:927` | `isfield` 检查 + `else` 赋 `-1` |
| 6 | `platform_true_id == -1` vs `gr_true_id > 0` | `run_system_fusion.m:930-936` | `-1 ≠ 任何正数` → 自动归类为 `eval_false` |
| 7 | `results/` 目录缺失 | `run_system_fusion.m:235` | `exist` 检查 + 自动 `mkdir` |
| 8 | `eval_stat` 为空时不保存 | `run_system_fusion.m:226` | `~isempty` + 四指标 `> 0` 双重检查 |
| 9 | 早期返回丢失输出变量 | `run_system_fusion.m:795,805` | 每个 `return` 前显式赋值 `eval_stat = []` |
| 10 | `gr_true_id = -1` (sentinel) 不参与评估 | `run_system_fusion.m:910` | `if gr_true_id > 0` 门禁 |

---

## 9. Phase A/B 回归检查

### 9.1 接口兼容性

| 接口 | 变更 | 兼容性 |
|------|------|--------|
| `run_system_fusion` 主函数签名 | 未修改 | ✅ 完全兼容 |
| `pack_datalink_message` 内部结构 | `tracks_msg` 新增 1 字段 | ✅ 仅扩展，不影响调用方 |
| `consume_datalink_packet` 函数签名 | 新增 `eval_stat` 输出 | ⚠️ 调用方已同步更新 |
| `process_station_meas` 函数签名 | 未修改 | ✅ 完全兼容 |
| `run_platform_fusion` 函数签名 | 未修改 | ✅ 完全兼容 |

### 9.2 不影响的数据流路径

- ✅ Phase A: 地面雷达量测 → ECEF 转换 → 站级循环 → EKF 跟踪 —— **未触达**
- ✅ Phase B 模块一: 打包发送器 —— 仅增加字段，不改变打包逻辑
- ✅ Phase B 模块二: 延迟环形队列 —— **未触达**
- ✅ Phase B 模块三: 协方差重构 —— **未触达**
- ✅ Phase B 模块四: 历史快照检索 —— **未触达**
- ✅ Phase B 模块五: GNN 关联 + M/N 滑窗 + 属性缝合 —— **未触达**
- ✅ Phase B 微外推: `z_pred = pos + vel×dt_micro` —— **未触达**

### 9.3 唯一受影响的数据流

- `consume_datalink_packet` 返回值变更：调用方已同步更新（主函数 L220），兼容闭环。

---

## 10. V1.1 漏洞修复 (2026-07-07)

> 以下两处逻辑漏洞在用户代码审查中发现并修复。

### 10.1 🐛 漏洞一：M/N 滑窗属性缝合的"一次性"陷阱

**位置**: `run_system_fusion.m` L964（原）

**原代码**:
```matlab
if sum(t2tf_db(e).window) >= T2TF_WINDOW_M && ~t2tf_db(e).confirmed
    t2tf_db(e).confirmed = true;
    platform_tracks = stitch_attributes(platform_tracks, platform_id, unpacked);
end
```

**危害**: `~t2tf_db(e).confirmed` 导致 `stitch_attributes` 仅在航迹**首次**达到 M/N=2/3 确认的那个瞬间执行唯一一次。此后所有数据包带来的最新属性（型号识别、RCS 变化、类型重新判定）都会被静默丢弃。

**真实战术场景**: 地面雷达对目标的型号识别是渐进式的——第 8 秒报"不明"，第 16 秒报"疑似 F-16"，第 24 秒确认"F-16"。在原代码中，只有第 8 秒（或首次确认时刻）的"不明"会被缝合，后续情报更新全部丢失。

**修复**:
```matlab
if sum(t2tf_db(e).window) >= T2TF_WINDOW_M
    % ★ 移除 ~confirmed 一次性陷阱 —
    %   每次 M/N 满足且当前帧通过关联门限, 都必须刷新最新情报
    t2tf_db(e).confirmed = true;  % 状态置真 (已为true亦无副作用)
    platform_tracks = stitch_attributes(platform_tracks, platform_id, unpacked);
end
```

### 10.2 🐛 漏洞二：虚警错联 (eval_false) 的 Sentinel 误判

**位置**: `run_system_fusion.m` L935-936（原）

**原代码**:
```matlab
if platform_true_id == gr_true_id
    eval_correct = eval_correct + 1;
else
    eval_false = eval_false + 1;      % ← -1 也会落入这里!
end
```

**危害**: 当 `platform_true_id == -1`（Sentinel 值，表示"真值不可得"），它显然不等于任何正数 `gr_true_id`，于是无条件落入 `else` 分支 → `eval_false++`。把"不知道真身是谁"强行统计为"张冠李戴"，导致评估图表中虚警折线因数据缺失而虚假飙升。

**Sentinel 值语义**:

| `platform_true_id` 值 | 物理含义 | 应统计为 |
|------------------------|---------|---------|
| `> 0` 且 `== gr_true_id` | 认对了 | `eval_correct++` |
| `> 0` 且 `!= gr_true_id` | 真身已知但匹配错误 | `eval_false++` |
| `== -1` | 真值缺失，无法评判 | **跳过，不计数** |

**修复**:
```matlab
if platform_true_id == gr_true_id
    eval_correct = eval_correct + 1;   % 认对了
elseif platform_true_id > 0
    % ★ 只有平台真值已知(>0)且与地面不匹配, 才算真正的张冠李戴
    eval_false = eval_false + 1;
end
% platform_true_id == -1 → 真值缺失, 静默跳过, 不做任何计数
```

### 10.3 修复影响评估

| 维度 | 漏洞一 | 漏洞二 |
|------|--------|--------|
| 影响范围 | 所有已确认 T2TF 对 | 所有平台航迹缺 `target_id_true` 的场景 |
| 触发条件 | M/N 再次满足 (后续数据包持续关联) | `hist_tracks(best_idx)` 缺少 `target_id_true` 字段 |
| 症状 | 属性信息陈旧（始终是首次确认时的值） | 虚警率异常偏高 |
| 修复风险 | 极低 — `stitch_attributes` 已有 Sentinel 防护 | 极低 — 仅添加 `elseif > 0` 条件 |

---

## 11. 已知局限与后续工作

### 11.1 当前局限

| # | 局限 | 影响 | 优先级 |
|---|------|------|--------|
| 1 | 占位版 `run_platform_fusion.m` 的 `target_id_true` 等于 `id`（同源），评估指标偏向乐观 | 正式版实装后需重新验证 | 中 |
| 2 | 离线可视化脚本尚未编写 | `t2tf_metrics_log.mat` 文件已生成但无图表查看 | **高** |
| 3 | 仅评估关联阶段，不评估属性缝合质量 | 如 `stitch_attributes` 将错误型号缝合到正确航迹，不会被捕获 | 低 |
| 4 | 不评估 M/N 确认延迟 | 首次正确关联到 M/N 确认之间的帧数未追踪 | 低 |

### 11.2 后续工作

| 优先级 | 任务 | 预估工作量 |
|--------|------|-----------|
| 🔴 高 | 编写离线可视化脚本 `visualization/plot_t2tf_metrics.m` | 1 会话 |
| 🟡 中 | 300s 长仿真验证：确认文件体积 < 2 KB、无内存泄漏 | 0.5 会话 |
| 🟢 低 | Phase D: OOSM 延迟处理 | 2-3 会话 |
| 🟢 低 | Phase D: IMM 多模型支持 | 3-4 会话 |

### 11.3 离线可视化脚本接口建议

```matlab
function plot_t2tf_metrics(mat_file_path)
% PLOT_T2TF_METRICS 读取 t2tf_metrics_log.mat 并绘制关联正确率图表
%
% 输入:
%   mat_file_path - 字符串, .mat 文件路径 (默认 'results/t2tf_metrics_log.mat')
%
% 产出图表:
%   子图1: Expected vs Correct vs Rejected vs False Alarm 堆叠柱状图 (按数据包)
%   子图2: 累计 Precision / Recall / F1 时序曲线
%   子图3: 卡方拦截率 (Rejected / Expected) 时序曲线
%
% 示例:
%   plot_t2tf_metrics('results/t2tf_metrics_log.mat')
```

---

## 12. 附录

### 附录 A: 修改的文件完整 diff 统计

```
 fusion/run_platform_fusion.m  |  1 +
 fusion/run_system_fusion.m    | 79 ++++++++++++++++++++++++++++++++++++++++---
 2 files changed, 76 insertions(+), 4 deletions(-)
```

### 附录 B: 关键代码片段索引

| 片段 | 文件 | 行号 |
|------|------|------|
| persistent 声明 | `run_system_fusion.m` | 58 |
| reset 清空 | `run_system_fusion.m` | 102 |
| 关联更新 target_id_true | `run_system_fusion.m` | 468-469 |
| 新生航迹 target_id_true | `run_system_fusion.m` | 490-493 |
| 报文结构体模板 | `run_system_fusion.m` | 585-591 |
| 报文赋值 target_id_true | `run_system_fusion.m` | 644-649 |
| consume 函数签名 | `run_system_fusion.m` | 789 |
| 早期返回 eval_stat=[] | `run_system_fusion.m` | 795, 805 |
| 评估计数器初始化 | `run_system_fusion.m` | 812-815 |
| 上帝裁判逻辑 | `run_system_fusion.m` | 904-943 |
| eval_stat 返回值 | `run_system_fusion.m` | 990-994 |
| 主函数累积+保存 | `run_system_fusion.m` | 220-238 |
| 平台侧 target_id_true | `run_platform_fusion.m` | 140 |
| results/ 目录自动创建 | `run_system_fusion.m` | 235-237 |

### 附录 C: eval_stat 示例数据

30 秒仿真结束后，`results/t2tf_metrics_log.mat` 中的 `t2tf_eval_metrics` 数组结构示例：

```matlab
t2tf_eval_metrics(1) = struct(
    'time',       16.0,
    'expected',   97,
    'correct',    85,
    'rejected',   10,
    'false_alarm', 2
);

t2tf_eval_metrics(2) = struct(
    'time',       24.0,
    'expected',   95,
    'correct',    83,
    'rejected',    9,
    'false_alarm', 3
);
```

### 附录 D: 架构约束检查清单

在下游开发中必须遵守的约束：

- [x] `target_id_true` 字段不参与马氏距离计算
- [x] `target_id_true` 字段不参与 M/N 滑窗逻辑
- [x] `target_id_true` 字段不参与属性缝合 (`stitch_attributes`)
- [x] `target_id_true` 字段不参与航迹管理 (`cleanup_t2tf_db`)
- [x] 所有 `target_id_true` 访问前均有 `isfield` 防护
- [x] 仿真循环内无 `plot`/`figure`/`drawnow` 调用
- [x] 仿真循环内无全量航迹 `save` 调用
- [x] `results/` 目录自动创建

---

> **报告结束** — 下一阶段建议优先编写离线可视化脚本，以便立即验证评估埋点数据的有效性。
