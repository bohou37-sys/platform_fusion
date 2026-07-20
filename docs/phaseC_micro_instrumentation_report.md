# Phase C 微观事件埋点 — 实施报告

> **版本**: V1.0 | **日期**: 2026-07-08 | **作者**: 体系级融合模块开发者
>
> **状态**: ✅ 微观埋点全链路打通 — 逐事件记录 + 静默落盘 完成
>
> **依赖**: Phase C V1.2 (评估埋点 + 漏洞修复 + 防航迹重影) 代码基线 (957行)
>
> **产出**: `results/t2tf_micro_log.mat` — 供下游甘特图可视化脚本消费

---

## 目录

1. [概述](#1-概述)
2. [设计理念：从宏观统计到微观诊断](#2-设计理念从宏观统计到微观诊断)
3. [埋点位置：上帝裁判的三个"断头台"](#3-埋点位置上旁裁判的三个断头台)
4. [数据结构定义](#4-数据结构定义)
5. [代码变更明细 (12处)](#5-代码变更明细-12处)
6. [数据流：从关联计算到磁盘落盘](#6-数据流从关联计算到磁盘落盘)
7. [persistent 状态全景图 (8个变量)](#7-persistent-状态全景图-8个变量)
8. [防护性编程清单](#8-防护性编程清单)
9. [回归检查](#9-回归检查)
10. [与 eval_metrics 的关系](#10-与-eval_metrics-的关系)
11. [下游消费接口](#11-下游消费接口)
12. [附录：验证命令](#12-附录验证命令)

---

## 1. 概述

### 1.1 任务背景

Phase C V1.0/V1.1 已实现 `t2tf_eval_metrics`，在每个数据包到达时刻统计四维宏观指标：

| 指标 | 语义 |
|------|------|
| `expected` | 地面目标真身存在于平台快照中的数量 |
| `correct` | 马氏距离过关 + 真值一致 |
| `rejected` | 真身存在但被卡方门限拦截 |
| `false_alarm` | 马氏距离过关但真值不一致（张冠李戴） |

然而，这套统计只能回答"**第16秒发生了2次错联**"，无法回答"**谁和谁牵错了线？马氏距离当时是多少？是距离太近还是门限太窄？**"。诊断底层算法 Bug 必须下钻到逐事件级别。

### 1.2 设计目标

在不破坏现有 `t2tf_eval_metrics` 的前提下：

1. **记录每一条地面航迹的每一次裁判结果**（而非按数据包聚合）
2. **极轻量**：每条记录仅6个标量字段，无协方差矩阵、无轨迹序列
3. **静默落盘**：沿用"小文件覆盖保存"模式，零内存负担
4. **数据即接口**：落盘 `.mat` 文件即为下游可视化脚本（甘特图）的消费契约

---

## 2. 设计理念：从宏观统计到微观诊断

```
Phase C V1.0 (eval_metrics)           Phase C V1.3 (micro_logs, 本次)
─────────────────────────────         ─────────────────────────────────
粒度: 数据包级 (每8s一条)      →      粒度: 事件级 (每条地面航迹一条)
维度: 4个整数计数器            →      维度: 6个标量字段 (身份+距离+状态)
用途: 画柱状图看趋势            →      用途: 甘特图标出每次错联的具体对象
```

**战术价值**：

- 点击甘特图上的红叉，即刻看到："地面ID 20042 的真实目标是42号机，但算法把它缝合到了18号平台航迹（真身是89号机）上，当时马氏距离 d²=12.45"
- 这就是"一眼看全局，一键查微观"的数据基础

---

## 3. 埋点位置：上帝裁判的三个"断头台"

埋点插入在 `consume_datalink_packet` 的裁判逻辑中（原有 eval 计数器旁边），三个分支各埋一条：

```
for each ground_track in data_link_packet:
    │
    ├─ 遍历历史平台快照，计算马氏距离 → best_d2, best_idx
    │
    ├─ if gr_true_id > 0  ─── 上帝探针有效，进入裁判
    │   │
    │   ├─ is_expected? → 遍历历史快照，查真身是否存在
    │   │
    │   ├─ [分支A] best_idx>0 && best_d2 <= GATE && platform_true_id == gr_true_id
    │   │   └─ ★ Correct  ✅   micro_event.status = 'correct'
    │   │       platform_id = hist_tracks(best_idx).id
    │   │
    │   ├─ [分支B] best_idx>0 && best_d2 <= GATE && platform_true_id > 0 && != gr_true_id
    │   │   └─ ★ False Alarm ❌  micro_event.status = 'false_alarm'
    │   │       platform_id = hist_tracks(best_idx).id  (错配给了谁)
    │   │
    │   └─ [分支C] (best_idx<=0 || best_d2 > GATE) && is_expected
    │       └─ ★ Rejected  ⚫   micro_event.status = 'rejected'
    │           platform_id = -1  (无人认领)
    │
    └─ 更新 t2tf_db 滑窗 (关联逻辑，不受埋点影响)
```

### 不记录的情况

| 情况 | 原因 |
|------|------|
| `gr_true_id <= 0` | 报文缺少上帝探针，无法评判 |
| `platform_true_id == -1` 且通过门限 | 平台航迹缺 `target_id_true` 字段（占位版），静默跳过 |
| `is_expected == false` 且门限外 | 地面目标在平台快照中本就不存在，无"拒收"一说 |

---

## 4. 数据结构定义

### 4.1 单条事件

```matlab
micro_event = struct(...
    'time',        current_time,      % 仿真时间 (s) — 甘特图 X 轴
    'true_id',     gr_true_id,        % 地面目标的真实身份 — 甘特图 Y 轴锚点
    'ground_id',   msg.id,            % 地面雷达航迹 ID (≥20000)
    'platform_id', -1,                % 配对的平台航迹 ID (-1 = 未关联)
    'd2',          best_d2,           % 最小马氏距离 (inf = 无任何匹配)
    'status',      'correct' | 'false_alarm' | 'rejected');
```

### 4.2 三种状态下各字段的值

| 字段 | Correct | False Alarm | Rejected |
|------|---------|-------------|----------|
| `time` | 当前仿真时刻 | 同 | 同 |
| `true_id` | 地面真身 ID | 同 | 同 |
| `ground_id` | `msg.id` | 同 | 同 |
| `platform_id` | `hist_tracks(best_idx).id` | 同（但真身不匹配！） | **-1** |
| `d2` | ≤ GATE (100) | ≤ GATE (100) | > GATE 或 **inf** |
| `status` | `'correct'` | `'false_alarm'` | `'rejected'` |

**关键诊断字段**：
- **False Alarm 的 `platform_id`** 揭示了"错配给了谁"——这是定位关联逻辑缺陷的核心线索
- **Rejected 的 `d2`** 可能是 `inf`（`best_idx == -1`，无任何匹配），也可能是一个大有限值（最佳匹配超出门限）——区分这两种情况对调参至关重要

### 4.3 持久化数组

```matlab
persistent t2tf_micro_logs   % struct 数组, 跨步累积
% 落盘: results/t2tf_micro_log.mat
% 变量名: t2tf_micro_logs
% 每次数据包消费后覆盖保存 (~几 KB)
```

---

## 5. 代码变更明细 (12处)

基线上一个版本: **957 行** → 本次: **1171 行 (+214 行)**

### 变更清单

| # | 行号 | 类型 | 代码片段 | 说明 |
|---|------|------|----------|------|
| 1 | 59 | 新增 | `persistent t2tf_micro_logs;` | 第8个 persistent 变量 |
| 2 | 105 | 新增 | `t2tf_micro_logs = [];` | 重置区清零 |
| 3 | 137-139 | 新增 | `if isempty(t2tf_micro_logs) ... end` | 首次运行防护，仿 `t2tf_db` 模式 |
| 4 | 838 | 修改 | `function [... , micro_events] = consume_datalink_packet(...` | 返回签名 +1 |
| 5 | 845 | 新增 | `micro_events = [];` | 早退分支1：无报文 |
| 6 | 856 | 新增 | `micro_events = [];` | 早退分支2：无历史快照 |
| 7 | 871-873 | 新增 | `micro_events = struct('time',{},...);` | 本地收集器初始化 |
| 8 | 993-1000 | 新增 | Correct 分支 `micro_event...status='correct'` | 正确关联埋点 |
| 9 | 1007-1014 | 新增 | False Alarm 分支 `micro_event...status='false_alarm'` | 虚警错联埋点 |
| 10 | 1022-1029 | 新增 | Rejected 分支 `micro_event...status='rejected'` | 门限拒绝埋点 |
| 11 | 227 | 修改 | 调用方加 `micro_events` 第4输出 | 接收 |
| 12 | 248-260 | 新增 | 累积 + `save('results/t2tf_micro_log.mat', ...)` | 静默落盘 |

### 变更 8-10 详细代码（裁判埋点核心）

```matlab
% ──── 分支 A: 正确关联 ────
if platform_true_id == gr_true_id
    eval_correct = eval_correct + 1;  % 原有计数器不变

    % [Phase C] 微观埋点: 正确关联事件
    micro_event.time        = current_time;
    micro_event.true_id     = gr_true_id;
    micro_event.ground_id   = msg.id;
    micro_event.platform_id = hist_tracks(best_idx).id;
    micro_event.d2          = best_d2;
    micro_event.status      = 'correct';
    micro_events(end+1)     = micro_event;          % ★ 追加到本地数组

% ──── 分支 B: 虚警错联 ────
elseif platform_true_id > 0
    eval_false = eval_false + 1;      % 原有计数器不变

    % [Phase C] 微观埋点: 虚警错联事件
    micro_event.time        = current_time;
    micro_event.true_id     = gr_true_id;
    micro_event.ground_id   = msg.id;
    micro_event.platform_id = hist_tracks(best_idx).id;  % 错配的ID
    micro_event.d2          = best_d2;
    micro_event.status      = 'false_alarm';
    micro_events(end+1)     = micro_event;
end

% ──── 分支 C: 门限拒绝 ────
% (在 else 块内)
if is_expected
    eval_rejected = eval_rejected + 1;

    % [Phase C] 微观埋点: 门限拒绝事件
    micro_event.time        = current_time;
    micro_event.true_id     = gr_true_id;
    micro_event.ground_id   = msg.id;
    micro_event.platform_id = -1;       % 无匹配
    micro_event.d2          = best_d2;  % 可能是 inf
    micro_event.status      = 'rejected';
    micro_events(end+1)     = micro_event;
end
```

### 变更 12 详细代码（累积与落盘）

```matlab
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
    save('results/t2tf_micro_log.mat', 't2tf_micro_logs');
end
```

> **设计决策**：与 `eval_metrics` 的保存逻辑**独立且平行**（各自检查各自保存），互不干扰。两个文件可独立存在、独立被消费。

---

## 6. 数据流：从关联计算到磁盘落盘

```
run_system_fusion 主循环 (每 0.02s)
│
├─ 模块一/二: 数据链打包/入队
│
├─ while datalink_queue.count > 0  ── 仅约每 8s 有报文
│   │
│   ├─ dequeue_packet()
│   │
│   ├─ consume_datalink_packet()  ── 核心裁判函数
│   │   │
│   │   ├─ 遍历 packet.tracks (1~N 条地面航迹)
│   │   │   │
│   │   │   ├─ 马氏距离计算 (遍历历史快照) → best_d2, best_idx
│   │   │   ├─ 上帝裁判 (gr_true_id > 0)
│   │   │   │   ├─ Correct    → micro_event + eval_correct++
│   │   │   │   ├─ False Alarm → micro_event + eval_false++
│   │   │   │   └─ Rejected    → micro_event + eval_rejected++
│   │   │   │
│   │   │   └─ 更新 t2tf_db 滑窗 (关联本身不受埋点影响)
│   │   │
│   │   └─ 返回 micro_events (struct数组, 可能为空)
│   │
│   ├─ 累积 eval_stat → t2tf_eval_metrics → save(...)
│   │
│   └─ 累积 micro_events → t2tf_micro_logs → save(...)  ★ 新增
│
├─ 输出组装 (防重影 + 拼接)
│
└─ 返回 system_tracks
```

**关键时序**：
- `consume_datalink_packet` 每次被调用时（约每 8s），`micro_events` 数组长度 = 该报文中 `gr_true_id > 0` 的地面航迹数量（通常是该数据包的所有地面航迹）
- `t2tf_micro_logs` 在每次 `micro_events` 非空时**立即覆盖保存**到磁盘
- 单次保存的数据量 ≈ N × 6 个标量 × 8 bytes ≈ 几十到几百 bytes

---

## 7. persistent 状态全景图 (8个变量)

| # | 变量名 | 阶段 | 职责 | 大小 |
|---|--------|------|------|------|
| 1 | `gr_tracks_db` | Phase A | 地面雷达航迹数据库 | ~N×struct |
| 2 | `gr_next_id` | Phase A | 地面航迹 ID 生成器 | 1 标量 |
| 3 | `datalink_queue` | Phase B | 数据链延迟环形队列 | 容量10 |
| 4 | `datalink_next_tx` | Phase B | 下次发送时刻 | 1 标量 |
| 5 | `history_buffer` | Phase B | 平台航迹历史快照 | 容量1500 |
| 6 | `t2tf_db` | Phase B | T2TF 关联假设数据库 | ~N×struct |
| 7 | `t2tf_eval_metrics` | Phase C | 宏观4维统计 | ~38×struct |
| 8 | **`t2tf_micro_logs`** | **Phase C** | **逐事件微观日志** | **~N×6标量** |

全部 8 个变量在 `sim_config.reset_tracks == true` 时统一清零。

---

## 8. 防护性编程清单

| # | 防护措施 | 位置 |
|---|----------|------|
| 1 | 所有 3 个早退路径均赋值 `micro_events = []` | 第845, 856行 + consume_datalink_packet 结束 |
| 2 | `gr_true_id > 0` 守卫：无上帝探针时不记录 | 第967行 |
| 3 | `platform_true_id > 0` 守卫：平台真值缺失时仅在 False 分支跳过 | 第1001行 |
| 4 | `~isempty(micro_events)` 守卫：无事件时不累积/不保存 | 第249行 |
| 5 | `isempty(t2tf_micro_logs)` 首帧保护：空数组的 `end+1` 追加 | 第250-253行 |
| 6 | `~exist('results','dir')` 目录保护 | 第256行 |
| 7 | 原有 `eval_correct/eval_false/eval_rejected` 计数器完全保留 | 第991,1005,1020行 |
| 8 | `is_expected` 判定逻辑完全保留（不受埋点代码影响） | 第969-977行 |

---

## 9. 回归检查

| 检查项 | 状态 |
|--------|------|
| `eval_correct/eval_false/eval_rejected` 计数逻辑 | ✅ 未修改 |
| `t2tf_db` 滑窗更新逻辑 | ✅ 未修改 |
| `stitch_attributes` 属性缝合 | ✅ 未修改 |
| 防航迹重影动态过滤 (Step 6.1) | ✅ 未修改 |
| `t2tf_metrics_log.mat` 保存逻辑 | ✅ 未修改（独立于新保存逻辑） |
| `consume_datalink_packet` 早退行为 | ✅ 保持（仅增加 `micro_events = []`） |
| 函数签名兼容性 | ✅ 仅本地函数内部调用，无外部接口变化 |

---

## 10. 与 eval_metrics 的关系

```
                    ┌──────────────────────┐
                    │  consume_datalink_   │
                    │  packet()            │
                    │                      │
                    │  for each msg:       │
                    │    ├─ 马氏距离        │
                    │    ├─ 上帝裁判        │
                    │    │                  │
                    │    │  ┌────────────┐  │
                    │    │  │ Correct    │──┼──→ eval_correct++     (宏观)
                    │    │  │            │──┼──→ micro_event ✅      (微观)
                    │    │  ├────────────┤  │
                    │    │  │ False Alarm│──┼──→ eval_false++       (宏观)
                    │    │  │            │──┼──→ micro_event ❌      (微观)
                    │    │  ├────────────┤  │
                    │    │  │ Rejected   │──┼──→ eval_rejected++    (宏观)
                    │    │  │            │──┼──→ micro_event ⚫      (微观)
                    │    │  └────────────┘  │
                    │    └─ 更新 t2tf_db    │
                    └──────────────────────┘
```

**两个系统并行不悖**：
- `eval_metrics` 按数据包聚合（一行 = 一个8s报文），适合画柱状图
- `micro_logs` 按事件展开（一行 = 一条地面航迹），适合画甘特图

**交叉验证**：
```matlab
sum([t2tf_eval_metrics.correct])   ≈ sum(strcmp({t2tf_micro_logs.status}, 'correct'))
sum([t2tf_eval_metrics.false_alarm]) ≈ sum(strcmp({t2tf_micro_logs.status}, 'false_alarm'))
sum([t2tf_eval_metrics.rejected])  ≈ sum(strcmp({t2tf_micro_logs.status}, 'rejected'))
```
> 注：每包 `expected` 可能 > `correct+false_alarm+rejected`（因为 `platform_true_id == -1` 的条目被静默跳过）

---

## 11. 下游消费接口

### 11.1 文件格式

```matlab
% 文件: results/t2tf_micro_log.mat
% 变量: t2tf_micro_logs  (struct 数组)

load('results/t2tf_micro_log.mat');

% 示例访问
ev = t2tf_micro_logs(1);
ev.time         % 仿真时间 (s)
ev.true_id      % 真实目标ID (1~100)
ev.ground_id    % 地面航迹ID (≥20000)
ev.platform_id  % 平台航迹ID (-1 = 未关联)
ev.d2           % 马氏距离
ev.status       % 'correct' | 'false_alarm' | 'rejected'
```

### 11.2 甘特图渲染建议

给可视化同事的参考：

```
X 轴: micro_event.time       (仿真时间, 范围 0~300s)
Y 轴: micro_event.true_id    (真实目标 ID, 范围 1~100)

散点样式:
  status == 'correct'      → 绿色实心圆 (MarkerFaceColor [0.2 0.7 0.2])
  status == 'false_alarm'  → 红色大十字  (Marker 'x', MarkerSize 12, Color [0.9 0.2 0.2])
  status == 'rejected'     → 黑色空心圆 (MarkerFaceColor 'none', MarkerEdgeColor [0.15 0.15 0.15])

点击交互:
  最近邻搜索 (X/Y 归一化后欧氏距离) → 展示 6 字段 + 诊断文本
```

### 11.3 卡方门限常量

当前激活的门限值为 `GATE_THRESHOLD_T2TF = 100`（`run_system_fusion.m` 第80行）。甘特图详情面板中显示此值时应与此处保持一致。

---

## 12. 附录：验证命令

仿真完成后，在 MATLAB 命令行执行以下命令验证埋点数据：

```matlab
% 1. 加载数据
load('results/t2tf_micro_log.mat');
fprintf('总事件数: %d\n', length(t2tf_micro_logs));

% 2. 按状态分组统计
fprintf('Correct:     %d\n', sum(strcmp({t2tf_micro_logs.status}, 'correct')));
fprintf('False Alarm: %d\n', sum(strcmp({t2tf_micro_logs.status}, 'false_alarm')));
fprintf('Rejected:    %d\n', sum(strcmp({t2tf_micro_logs.status}, 'rejected')));

% 3. 确认无 unknown 状态
assert(~any(strcmp({t2tf_micro_logs.status}, 'unknown')), ...
    '发现 status=unknown 的异常记录!');

% 4. 查看第一条记录
disp(t2tf_micro_logs(1));

% 5. 查看第一条错联记录
fa = t2tf_micro_logs(strcmp({t2tf_micro_logs.status}, 'false_alarm'));
if ~isempty(fa)
    disp(fa(1));
end

% 6. 交叉验证 (与宏观统计对比)
load('results/t2tf_metrics_log.mat');
micro_correct = sum(strcmp({t2tf_micro_logs.status}, 'correct'));
macro_correct = sum([t2tf_eval_metrics.correct]);
fprintf('微观 Correct: %d  ≈  宏观 Correct: %d  (差异: %d)\n', ...
    micro_correct, macro_correct, micro_correct - macro_correct);

% 7. 时间范围
fprintf('时间跨度: %.1fs ~ %.1fs\n', ...
    min([t2tf_micro_logs.time]), max([t2tf_micro_logs.time]));
```

---

> **下一步**: 将 `results/t2tf_micro_log.mat` 交给可视化同事，开发主从联动甘特图脚本。
