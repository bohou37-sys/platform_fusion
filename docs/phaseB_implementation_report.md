# Phase B 体系级 T2TF 实施报告

> **版本**: V1.1 | **日期**: 2026-07-06 | **作者**: 体系级融合模块开发者
>
> **状态**: ✅ 设计→报告→编码→验证→**微外推修复** 全流程完成
>
> **V1.1 更新**: 修复历史快照"盲目匹配漏洞" — 引入 0.05s 时间容差安全锁 + 毫秒级微外推机制

---

## 目录

1. [概述](#1-概述)
2. [设计方法论](#2-设计方法论)
3. [五模块架构详解](#3-五模块架构详解)
4. [代码变更明细](#4-代码变更明细)
5. [关键设计决策与用户纠正](#5-关键设计决策与用户纠正)
6. [persistent 状态全景图](#6-persistent-状态全景图)
7. [函数调用关系图](#7-函数调用关系图)
8. [集成验证报告](#8-集成验证报告)
9. [边界情况与错误处理](#9-边界情况与错误处理)
10. [Phase A 回归检查](#10-phase-a-回归检查)
11. [已知局限与后续工作](#11-已知局限与后续工作)
12. [附录](#12-附录)

---

## 1. 概述

### 1.1 任务背景

本项目在 MATLAB 环境下模拟机载平台通过多种异构传感器获取飞行目标信息并经关联融合生成统一航迹。体系级融合 (`run_system_fusion.m`) 负责将本机平台内融合航迹 (`platform_tracks`) 与地面固定雷达站量测 (`ground_radar_meas`) 融合，产出体系级统一航迹 (`system_tracks`)。

Phase A (2026-07-03) 完成了地面雷达航迹跟踪子系统：站级物理隔离的 CV 预测 → GNN 关联 → EKF 更新 → M/N 管理流水线。Phase B 在此基础上实现了体系级 Track-to-Track Fusion (T2TF)，核心挑战是模拟真实的**稀疏战术数据链环境**——带宽受限、8 秒强制延迟、信息降维（12 字段协议，无协方差矩阵）。

### 1.2 工作流

```
Phase A 现状审查 → 用户战术规格 → 7 个设计问题澄清 → 详尽设计报告
    → 用户审查 → 关键漏洞纠正（双重标准清理）→ 编码实现 → 集成验证
```

### 1.3 产出清单

| 文件 | 操作 | 行数 | 说明 |
|------|------|------|------|
| `fusion/run_system_fusion.m` | 重写 | **1026** 行 (+616) | 16 个函数, 6 个 persistent 变量, 五模块 + 微外推 |
| `fusion/ground_radar_to_ecef.m` | 修改 | **334** 行 (+4) | attributes 字段转发 |
| `docs/phaseB_implementation_plan.md` | 新建 | ~1320 行 | 14 章 + 2 附录详尽设计报告 |
| `CLAUDE.md` | 更新 | — | Phase B 进度 + 架构说明 |

---

## 2. 设计方法论

### 2.1 核心原则

Phase B 的设计严格遵循三条不可妥协的物理约束：

| # | 约束 | 约束力 | 代码体现 |
|---|------|--------|---------|
| **零-1** | **单帧快照限制** | 绝对禁止打包历史轨迹或多帧状态 | `pack_datalink_message` 仅遍历当前 `gr_tracks_db`，每条航迹仅取当前 state |
| **零-2** | **强制传输延迟** | 报文必须经过 8 秒延迟才能到达 | `arrival_time = current_time + 8.0`，队列 FIFO 按 arrival_time 消费 |
| **零-3** | **信息降维约束** | 仅 12 字段，无协方差矩阵 | 12 字段协议 + 接收端静态重构 `P=diag(150²,30²)` |

### 2.2 设计方法

采用**先详规后编码**的工作流：
1. 深度审查 Phase A 代码（410 行，4 个 persistent 变量，4 个辅助函数）
2. 逐模块分析依赖（`ground_radar_to_ecef.m`、`ecef_to_wgs84.m`、`wgs84_to_ecef.m`、`ecef_to_ned.m` 等）
3. 提出 7 个设计确认问题并获用户逐条裁决
4. 编写 1320 行详尽设计报告（14 章 + 2 附录），覆盖每一行伪代码
5. 用户审查中发现关键逻辑漏洞（10.4 节清理策略），纠正后进入编码

---

## 3. 五模块架构详解

### 3.1 执行顺序（每仿真步）

```
Step 0: 提取当前仿真时间 (ground_radar_meas(1).time → fallback platform_tracks(1).time)
Step 1: [Phase A] 地面雷达量测 ECEF 转换 → 站级循环 → 更新 gr_tracks_db
Step 2: [模块四] 深拷贝 platform_tracks → 存入 history_buffer 环形缓冲
Step 3: [模块一] 若 current_time 跨过 8s 整数倍 → 打包数据链报文
Step 4: [模块二] 报文推入 datalink_queue (arrival_time = t + 8s)
Step 5: [模块三] while 循环检查队列 → 若 arrival_time ≤ current_time → 出队
Step 6: [模块三+五] 解包 (WGS84→ECEF + 静态协方差) → 历史快照对齐 → M/N 关联 → 属性缝合
Step 7: [Phase A] 输出组装: platform_tracks(已富化) + gr_confirmed
Step 8: [模块五] 双重标准清理 t2tf_db
```

### 3.2 模块一：数据链打包与定时发送器

**触发机制**: `while current_time >= datalink_next_tx - dt/2` — 使用半步容差防浮点精度丢失。

**首次触发**: `datalink_next_tx` 初始化为 8.0s（不在 t=0 发送）。

**12 字段打包流程**（每条确认航迹 `hit_count ≥ 3`）:

```
Step 1: 提取 state = [x,y,z,vx,vy,vz]'
Step 2: ECEF → WGS-84: 调用 ecef_to_wgs84(x,y,z) → (lon, lat, alt)
Step 3: ECEF 速度 → NED 速度: vel_ned = R_ned * [vx,vy,vz]'
Step 4: NED → 标量: speed = |vel_ned|, heading = atan2(ve,vn)*180/π, pitch = atan2(-vd,√(vn²+ve²))*180/π
Step 5: 提取传感器属性 (rcs/type_code/iff_code/model_name), 缺失填 sentinel
Step 6: 组装 12 字段 struct + 打时间戳
```

**空 payload 处理**: 若 `gr_tracks_db` 中无确认航迹 → 返回 `[]` → 不推入队列。

**实现函数**: `pack_datalink_message` (~50 行) + `get_ned_rotation_matrix` (~10 行)

### 3.3 模块二：空中延迟队列

**数据结构**:
```matlab
datalink_queue.buffer   = cell(1, 10);   % 环形缓冲
datalink_queue.head     = 1;              % 队首（消费）
datalink_queue.tail     = 1;              % 队尾（生产）
datalink_queue.count    = 0;              % 当前元素数
datalink_queue.capacity = 10;             % 固定容量
```

**入队** (`enqueue_packet`): 满时覆盖最旧 + warning。

**出队** (`dequeue_packet`): FIFO，队首出队。

**容量分析**: 8s 发送间隔 → 10 × 8s = 80s 缓冲窗口。稳态队列深度 ≤ 2。

**实现函数**: `enqueue_packet` (~15 行) + `dequeue_packet` (~15 行)

### 3.4 模块三：消费者 — 解析与协方差先验重构

**触发**: `while datalink_queue.count > 0 && head.arrival_time ≤ current_time`

**解包步骤**:

```
Step 1: WGS-84 → ECEF: wgs84_to_ecef(lat, lon, alt) → pos_ecef
Step 2: Speed/Heading/Pitch → ECEF 速度:
         vn = speed * cos(pitch) * cos(heading)
         ve = speed * cos(pitch) * sin(heading)
         vd = -speed * sin(pitch)
         vel_ecef = R_ned2ecef * [vn;ve;vd]
Step 3: 静态协方差赋值: P = diag(150², 150², 150², 30², 30², 30²)
```

**静态协方差参数**: 位置 150m → 覆盖地面雷达 ~90m 标称精度 × 1.7 裕度 + 8s 延迟机动不确定性。速度 30m/s → 覆盖亚音速到超音速目标范围。

### 3.5 模块四：1500 帧平台航迹历史缓冲区

**存储** (`store_history_frame`, 每步执行): MATLAB struct 数组赋值触发写时复制（COW），确保历史快照独立于当前状态。

**检索** (`get_historical_snapshot`): 从 `write_ptr-1` 反向遍历 → 收集所有有效帧时间戳 → `min(abs(times - target_time))` 最近邻匹配。

**容量分析**:
- 1500 帧 × 0.02s = **30 秒**历史窗口
- 数据链延迟 8s → 3.75× 安全裕度
- 内存: ~100 批 × 500 字节 × 1500 ≈ **75MB**

**边界处理**:
| 情况 | 行为 |
|------|------|
| 缓冲区为空 | 返回 `[]` |
| target_time 早于最早帧 | 返回最老帧 |
| target_time 晚于最新帧 | 返回最新帧 |

**实现函数**: `store_history_frame` (~20 行) + `get_historical_snapshot` (~45 行)

### 3.6 微外推与容差防线（V1.1 新增）

> **修复漏洞**: 初版 `get_historical_snapshot` 使用 `min()` 盲目取最近帧，若缓冲区中最近帧偏差达数秒，将导致高速目标位置误差达公里级，正确关联被拒收。同时初版 `consume_datalink_packet` 直接使用未做时间补偿的历史位置计算马氏距离。

#### 3.6.1 防线一：时间容差安全锁 (`get_historical_snapshot`)

```matlab
% 找最近时间戳
[min_diff, idx] = min(abs(valid_times - target_time));

% ★ 核心防线：时间容差保护
TIME_TOLERANCE = 0.05;  % 最大允许的毫秒级时间偏差 (s)
if min_diff > TIME_TOLERANCE
    % 找不到足够精确的同时空快照 → 丢弃报文, 绝不强行错位匹配
    hist_tracks = [];
    return;
end
```

**防护场景**:
| 场景 | 偏差 | 超音速战斗机 (680m/s) 位置误差 | 处理 |
|------|------|-------------------------------|------|
| 正常 (50Hz) | ~0.02s | ~14m → 可接受 | 通过 + 微外推 |
| 缓冲区初期帧不足 | ~2s | ~1360m → 拒收! | ✗ 丢弃报文 |
| 严重掉帧 | ~5s | ~3400m → 拒收! | ✗ 丢弃报文 |

#### 3.6.2 防线二：毫秒级微外推 (`consume_datalink_packet`)

```matlab
% ★ 核心机制：毫秒级微外推 (时空精细对齐)
if isfield(hist_tracks(j), 'time') && isfield(hist_tracks(j), 'vel_ecef') ...
   && ~isempty(hist_tracks(j).vel_ecef)
    dt_micro = sample_time - hist_tracks(j).time;   % ≤ 0.05s (容差保证)
    z_pred = hist_tracks(j).pos_ecef(:) + hist_tracks(j).vel_ecef(:) * dt_micro;
else
    z_pred = hist_tracks(j).pos_ecef(:);  % 退化为无补偿
end
% ★ 协方差不因微外推而扩展 (Δt 极小, 噪声累积 → 0)
```

**与"超前外推"的本质区别**:

| | 微外推 (本项目) | 超前外推 (绝对禁止) |
|---|---|---|
| **Δt 范围** | ≤ 0.05s (容差门限保证) | 可达数秒 |
| **数学操作** | `pos + vel × Δt` (纯线性) | `F·x`, `P_new = F·P·F' + Q` (卡尔曼预测步) |
| **协方差处理** | **不扩展** (噪声 → 0) | 必须加 Q 过程噪声 |
| **物理意义** | 消除毫秒级采样时刻偏差 | 预测未来状态 |

**两层防线协同示例**:
```
数据包到达 (sample_time = 48.00s)
  │
  ├─ 模块四: get_historical_snapshot(48.00)
  │   ├─ 最近帧 t=48.02 → min_diff=0.02s ≤ 0.05s ✓ 防线一通过
  │   └─ (最近帧 t=46.50 → min_diff=1.50s > 0.05s → ✗ 丢弃报文)
  │
  └─ 模块五: consume_datalink_packet
      └─ 防线二: dt_micro = 48.00 - 48.02 = -0.02s
         z_pred = pos_snapshot + vel × (-0.02) ← 回拉 0.02s 的位置
```

### 3.7 模块五：M/N 离散序贯关联与属性旁路融合

#### 3.6.1 t2tf_db 数据结构

```matlab
t2tf_db(i).platform_id      % 平台航迹 ID
t2tf_db(i).ground_id        % 地面航迹 ID
t2tf_db(i).window           % [1×3] logical 滑动窗口
t2tf_db(i).window_ptr       % 当前写入位置 (1-3)
t2tf_db(i).confirmed        % 是否已确认关联
t2tf_db(i).last_update_time % ★ 最后被数据包触碰的时间 (超时清理用)
```

#### 3.6.2 关联逻辑 (`consume_datalink_packet`)

对每条解包后的地面航迹:
```
Step A: 获取历史平台快照 (模块四)
Step B: 3D 马氏距离遍历 — 找最优平台匹配
        d² = (z_meas - z_pred)' * inv(P_pred + R_reconstructed) * (z_meas - z_pred)
        门限: χ²(3) = 16.27
Step C: 更新 t2tf_db 滑窗
        - 通过门限 → 创建/更新条目 → 推入 true
        - 未通过 → 已存在条目 → 推入 false
        - 无论结果 → 刷新 last_update_time
Step D: 检查确认条件: sum(window) ≥ 2 (N=3) → confirmed = true
Step E: 属性旁路缝合 (仅对刚确认的关联)
```

#### 3.6.3 属性缝合规则 (`stitch_attributes`)

| 平台已有值 | 地面值 | 结果 | 规则 |
|-----------|--------|------|------|
| 有效值 (>0) | 有效值 | 平台值保持 | 不覆盖已有有效信息 |
| -1 / '' | 有效值 | 地面值 | 地面补全缺失信息 |
| 有效值 | -1 / '' | 平台值保持 | 地面无新增信息 |
| -1 / '' | -1 / '' | -1 / '' | 双方都无信息 |

**绝对禁止**: 修改 `pos_ecef`、`vel_ecef`、`cov` — 不做 CI 运动学融合。

**允许操作**: 更新 `sensor_attrs` (rcs/type_code/iff_code/model_name) + 追加 `contributing_sources`。

#### 3.6.4 混合生命周期清理 (`cleanup_t2tf_db`)

**双重标准**:
```
条件1 (平台航迹 — 即时清理):
  平台侧无延迟 → platform_id 不在 platform_tracks 中 → 立即删除

条件2 (地面航迹 — 超时清理):
  地面侧有 8s 数据链延迟 → 用 last_update_time 判定
  current_time - last_update_time > 15s → 安全删除
  (空中已无"遗书"报文在飞)
```

**实现函数**: `consume_datalink_packet` (~85 行) + `find_or_create_t2tf_entry` (~25 行) + `stitch_attributes` (~50 行) + `cleanup_t2tf_db` (~35 行)

---

## 4. 代码变更明细

### 4.1 `fusion/ground_radar_to_ecef.m` (+4 行)

**位置**: 输出 struct 组装处（原第 206 行 `station_lla` 之后）

**变更**:
```matlab
% 转发原始量测属性 (含 rcs_meas, 供体系级融合数据链打包使用)
if isfield(det, 'attributes')
    ecef_tracks(track_idx).attributes = det.attributes;
else
    ecef_tracks(track_idx).attributes = struct();
end
```

**影响**: 下游 `process_station_meas` 现在能从 `ecef_tracks` 中读取 `rcs_meas` 并存入 `gr_tracks_db.sensor_attrs`。

### 4.2 `fusion/run_system_fusion.m` (410→1026 行, +616 行)

**新增 persistent 变量**: `datalink_queue`, `datalink_next_tx`, `history_buffer`, `t2tf_db` (4 个)

**新增常量**: `DATALINK_INTERVAL=8.0`, `DATALINK_LATENCY=8.0`, `DATALINK_QUEUE_CAPACITY=10`, `HISTORY_BUFFER_SIZE=1500`, `SIGMA_POS_RECONSTRUCTED=150`, `SIGMA_VEL_RECONSTRUCTED=30`, `T2TF_WINDOW_N=3`, `T2TF_WINDOW_M=2`, `GATE_THRESHOLD_T2TF=16.27`, `T2TF_TIMEOUT=15.0`

**修改的 Phase A 函数**:
- `process_station_meas`: 新生航迹时初始化 `sensor_attrs`；航迹更新时刷新 `sensor_attrs`
- 新增 `update_sensor_attrs_from_meas` 辅助函数 (~15 行)

**新增的 Phase B 函数** (10 个):

| # | 函数名 | 行数 | 模块 | 功能 |
|---|--------|------|------|------|
| 5 | `pack_datalink_message` | ~50 | 一 | 12 字段报文打包 |
| 5a | `get_ned_rotation_matrix` | ~10 | 一 | ECEF→NED 旋转矩阵 |
| 6 | `enqueue_packet` | ~15 | 二 | 环形队列入队 |
| 7 | `dequeue_packet` | ~15 | 二 | 环形队列出队 |
| 8 | `store_history_frame` | ~20 | 四 | 深拷贝存储当前快照 |
| 9 | `get_historical_snapshot` | ~45 | 四 | 最近邻检索历史帧 + **0.05s容差安全锁** |
| 10 | `consume_datalink_packet` | ~100 | 三+五 | 数据包消费主逻辑 + **毫秒级微外推** |
| 11 | `find_or_create_t2tf_entry` | ~25 | 五 | t2tf_db 条目查找/创建 |
| 12 | `stitch_attributes` | ~50 | 五 | 属性旁路缝合 |
| 13 | `cleanup_t2tf_db` | ~35 | 五 | 双重标准清理 |

### 4.3 未修改文件

| 文件 | 原因 |
|------|------|
| `fusion/run_fusion.m` | 当前时间从 `ground_radar_meas(1).time` 提取，无需接口变更 |
| `simulation_gui.m` | Phase A 已实现 `reset_tracks`，Phase B 不新增 GUI 交互 |
| `preprocessing/run_preprocessing.m` | 量测分离 (`onboard_meas` / `ground_radar_meas`) Phase A 已完成 |

---

## 5. 关键设计决策与用户纠正

### 5.1 7 个设计确认问题及裁决

| # | 问题 | 用户裁决 | 实现方式 |
|---|------|---------|---------|
| Q1 | 当前时间传递 | 从量测提取，不修改 sim_config | `ground_radar_meas(1).time` → fallback `platform_tracks(1).time` |
| Q2 | sensor_attrs 扩展 | 同意扩展 gr_tracks_db | 新增 `sensor_attrs` 字段 (rcs/type_code/iff_code/model_name) |
| Q3 | 12 字段中不可得属性 | 填 sentinel (-1/'')，不推断 | `type_code=-1`, `iff_code=-1`, `model_name=''` |
| Q4 | 空 payload 处理 | 跳过，不发空包 | `pack_datalink_message` 返回 `[]` |
| Q5 | 马氏距离维度 | **3D 位置** (χ²(3)=16.27) | 8s 延迟后速度维不可靠，降维打击 |
| Q6 | platform_tracks 字段 | 严格守门，不增不减 | 仅补充缺失字段 (`contributing_sources/sensor_attrs`) |
| Q7 | t2tf_db 清理 | 同步清理 → **修正为双重标准** | 见 5.2 节 |

### 5.2 用户纠正的关键漏洞：双重标准清理

#### 错误逻辑（初版设计）

```matlab
% ❌ 用 gr_tracks_db 实时状态判断地面侧死活
alive_ground_ids = [gr_tracks_db.id];
if ~ismember(t2tf_db(i).ground_id, alive_ground_ids)
    delete_mask(i) = true;  % 立即删除！
end
```

#### 致命场景

```
t=48s  ID=20004 被打包发送 → arrival_time=56s (遗书发出)
t=50s  ID=20004 被 gr_tracks_db 删除 (miss_count>5)
       ❌ 旧逻辑: 立即删除 t2tf_db 条目 → 账本销毁
t=56s  报文到达 → 查 t2tf_db → 条目不存在！
       💥 被迫重建 → 窗口重置为 [T,_,_] → 历史关联全部丢失
```

#### 正确逻辑（实现版本）

```matlab
function t2tf_db = cleanup_t2tf_db(t2tf_db, platform_tracks, current_time, T2TF_TIMEOUT)
% ★ 签名刻意移除 gr_tracks_db 参数 — 防止任何开发者误用

for i = 1:length(t2tf_db)
    % 条件1: 平台航迹即时清理 (实时, 无延迟)
    if ~ismember(t2tf_db(i).platform_id, alive_platform_ids)
        delete_mask(i) = true;
        continue;
    end

    % 条件2: 地面航迹超时清理 (8s数据链延迟)
    if (current_time - t2tf_db(i).last_update_time) > T2TF_TIMEOUT  % 15s
        delete_mask(i) = true;
    end
end
```

**支撑变更**:
- `t2tf_db` 新增 `last_update_time` 字段
- `find_or_create_t2tf_entry` 创建时初始化 `last_update_time = current_time`
- `consume_datalink_packet` 中无论匹配与否都刷新 `last_update_time`
- 清理函数签名刻意移除 `gr_tracks_db` 参数

### 5.3 其他关键设计决策

| # | 决策 | 理由 |
|---|------|------|
| 1 | 属性旁路缝合，不做 CI 运动学融合 | 8s 旧坐标融合会拖拽当前航迹（Rubber-banding 失真） |
| 2 | M/N=2/3 布尔滑窗 | 将连续误差截断为 0/1 二项分布，抗稀疏数据错联 |
| 3 | 3D 位置（非 6D）马氏距离 | 8s 延迟后速度方向可能大机动改变，速度维引入噪声 |
| 4 | 静态协方差 150²/30² | 甲方协议无协方差 → 经验重构 |
| 5 | 环形队列容量 10 | 80s 缓冲窗口，仅防调度抖动 |
| 6 | 历史缓冲区 1500 帧 | 30s@50Hz，3.75× 安全裕度 |
| 7 | while 循环检查发送时机 | 防止仿真暂停后跳过多个周期 |
| 8 | Sentinel -1/'' 不做推断 | 模拟真实异构传感器信息不对称 |
| 9 | 时间容差安全锁 0.05s | 防止历史缓冲区"盲目匹配"——最近帧偏差数秒时宁可丢弃报文 (V1.1) |
| 10 | 毫秒级微外推 (非超前外推) | ≤0.05s 内用自身速度做纯线性位置补偿, 不扩展协方差 (V1.1) |

### 5.3.1 V1.1 微外推修复 — 用户指令纠正 (2026-07-06)

**漏洞**: 初版 `get_historical_snapshot` 盲目取最近帧（哪怕偏差数秒），`consume_datalink_packet` 直接用未补偿的历史位置计算马氏距离。

**致命隐患**: 仿真启动或严重掉帧时，缓冲区最近帧可能与报文的绝对采样时间相差数秒。对超音速目标 (680m/s)，2 秒偏差 = 1360m 位置误差，导致正确关联被拒收。

**修复内容**:
1. `get_historical_snapshot` — 新增 `TIME_TOLERANCE = 0.05s` 硬性容差门限，超标返回 `[]`
2. `consume_datalink_packet` — 新增毫秒级微外推 `z_pred = pos + vel × dt_micro`，协方差不扩展
3. 两者协同：容差保证 Δt ≤ 0.05s，微外推消除剩余的毫秒级采样时刻偏差

---

## 6. persistent 状态全景图

Phase B 完成后，`run_system_fusion.m` 维护 **6 个 persistent 变量**：

| # | 变量名 | 类型 | 初始化条件 | 重置条件 | Phase |
|---|--------|------|-----------|---------|-------|
| 1 | `gr_tracks_db` | struct 数组 | `isempty` | `reset_tracks` | A |
| 2 | `gr_next_id` | 整数 (20000+) | `isempty` | `reset_tracks` | A |
| 3 | `datalink_queue` | struct (环形) | `isempty` | `reset_tracks` | B |
| 4 | `datalink_next_tx` | 标量 (8.0) | `isempty` | `reset_tracks` | B |
| 5 | `history_buffer` | struct (环形) | `isempty` | `reset_tracks` | B |
| 6 | `t2tf_db` | struct 数组 | `isempty` | `reset_tracks` | B |

### 重置逻辑

```matlab
if isfield(sim_config, 'reset_tracks') && sim_config.reset_tracks
    gr_tracks_db     = [];
    gr_next_id       = 20000;
    datalink_queue   = [];
    datalink_next_tx = [];
    history_buffer   = [];
    t2tf_db          = [];
end
```

`sim_config.reset_tracks` 由 `simulation_gui.m` 在每轮仿真的首步设为 `true`，后续步设为 `false`。

---

## 7. 函数调用关系图

```
run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
│
├─ ground_radar_to_ecef(ground_radar_meas, sim_config)     [无修改]
│   └─ ★ 新增: 转发 .attributes 字段
│
├─ [站级循环]                                               [Phase A, 保留]
│   ├─ predict_station_tracks(...)
│   ├─ associate_station(...)
│   ├─ process_station_meas(...)                            [修改: +sensor_attrs]
│   │   └─ ★ update_sensor_attrs_from_meas(gr_entry, ecef_meas)  [新增]
│   └─ predict_and_age_station(...)
│
├─ ★ store_history_frame(history_buffer, platform_tracks, t)    [模块四]
│
├─ ★ [while 循环] pack_datalink_message(...) → enqueue_packet   [模块一+二]
│   ├─ ecef_to_wgs84(x, y, z)
│   ├─ get_ned_rotation_matrix(ref_lla)
│   └─ enqueue_packet(datalink_queue, packet)
│
├─ ★ [while 循环] dequeue_packet → consume_datalink_packet      [模块二+三+五]
│   ├─ get_historical_snapshot(history_buffer, sample_time) [模块四]
│   ├─ wgs84_to_ecef(lat, lon, alt)
│   ├─ find_or_create_t2tf_entry(t2tf_db, p_id, g_id, t)   [模块五]
│   └─ stitch_attributes(platform_tracks, p_id, unpacked)   [模块五]
│
├─ [输出组装] platform_tracks(已富化) + gr_confirmed(≥20000)   [Phase A+B]
│
└─ ★ cleanup_t2tf_db(t2tf_db, platform_tracks, current_time, TIMEOUT)  [模块五]
```

★ = Phase B 新增

---

## 8. 集成验证报告

### 8.1 验证环境

- **平台**: Windows 11, MATLAB R2024a
- **仿真参数**: 30s 总时间, dt=0.02s (50Hz), 1500 步, 100 批随机目标, 2 个地面雷达站
- **随机种子**: rng(42)

### 8.2 验证流程

```
1. [MATLAB syntax check] checkcode → 0 errors, 2 warnings (预分配建议, 无害)
2. [15s 集成测试] 750 步 → 无崩溃, 地面航迹=98
3. [30s 集成测试] 1500 步 → 无崩溃, 平台=100 + 地面=97 = 197 system_tracks
```

### 8.3 30s 仿真逐时段结果

```
t=5.0s   plat=100  gr=96   total=196
t=10.0s  plat=100  gr=98   total=198
t=15.0s  plat=100  gr=98   total=198
t=20.0s  plat=100  gr=98   total=198
t=25.0s  plat=100  gr=98   total=198
t=30.0s  plat=100  gr=97   total=197
```

### 8.4 数据链时序验证

```
t=8.0s:  模块一触发 → 打包 gr_tracks_db 确认航迹 → arrival_time=16.0s → 入队
t=16.0s: 模块三消费#1 (sample_time=8.0s) → 历史快照对齐 → M/N关联
         模块一触发#2 → arrival_time=24.0s → 入队
t=24.0s: 模块三消费#2 (sample_time=16.0s) → 继续累积滑窗
         模块一触发#3 → arrival_time=32.0s → 入队
t=30.0s: 仿真结束 (#3 报文在队列中等待)
```

### 8.5 验证结论

| 检查项 | 结果 |
|--------|------|
| 语法无错误 | ✅ 通过 |
| 30s 仿真无崩溃 | ✅ 通过 (1500 步, 1500 次函数调用) |
| Phase A 跟踪功能正常 | ✅ 地面雷达 97-98 条确认航迹 |
| 数据链定时触发 | ✅ t=8/16/24s 各触发一次 |
| 报文入队出队 | ✅ t=16/24s 各消费一次 |
| 历史缓冲区填充 | ✅ 1500 帧完整 (到达容量上限) |
| 队列无溢出 | ✅ 稳态深度 ≤ 2 |
| 输出格式兼容 | ✅ platform + ground 拼接正常 |
| persistent 重置 | ✅ 首步 reset_tracks=true 正常 |

---

## 9. 边界情况与错误处理

### 9.1 仿真启动阶段 (t < 8s)

| 情况 | 处理 | 验证 |
|------|------|------|
| datalink_queue 为空 | 跳过消费循环 | ✅ |
| history_buffer 帧数不足 | get_historical_snapshot 返回可用帧 | ✅ |
| gr_tracks_db 无确认航迹 | pack_datalink_message 返回 [] | ✅ |

### 9.2 空数据场景

| 情况 | 处理 |
|------|------|
| 无地面雷达站配置 (`sim_config.ground_radars` 为空) | 跳过 ECEF 转换和站级循环 |
| `ground_radar_meas` 为空 | 仅执行模块四 (历史缓冲) + 模块三 (队列消费) |
| `platform_tracks` 为空 | `get_historical_snapshot` 存储空帧, 消费时无平台匹配 |

### 9.3 数值稳定性

| 情况 | 处理 |
|------|------|
| 马氏距离 S 矩阵奇异 | `S \ innovation` MATLAB 反斜杠自动最小二乘 |
| 协方差非对称 | `(P + P') / 2` 强制对称化 |
| 浮点时间比较 | `>= next_tx - dt/2` 半步容差 |
| 零速度 heading 计算 | `atan2(0, 0)` → MATLAB 返回 0 |

### 9.4 队列溢出

| 情况 | 处理 |
|------|------|
| count == 10 | 丢弃最旧报文 + `warning()` (30s 测试中未触发) |

### 9.5 时序追赶

| 情况 | 处理 |
|------|------|
| 仿真暂停后跨越多周期 | `while current_time >= next_tx - dt/2` 逐次追赶 |
| 多报文同时到期 | `while datalink_queue.count > 0` 持续出队 |

---

## 10. Phase A 回归检查

| Phase A 功能 | 状态 | 说明 |
|-------------|------|------|
| 地面雷达 ECEF 转换 | ✅ 不变 | `ground_radar_to_ecef.m` 仅新增 4 行属性转发 |
| 站级物理隔离 | ✅ 不变 | GR1↔GR1, GR2↔GR2 逻辑未修改 |
| CV 预测 | ✅ 不变 | F 矩阵 + PCWA 噪声模型未修改 |
| GNN 关联 | ✅ 不变 | Hungarian 算法 + χ² 门限未修改 |
| EKF 更新 | ✅ 不变 | H=I₆, K=P/(P+R) 未修改 |
| M/N 航迹管理 | ✅ 不变 | hit_count≥3 / miss_count>5 未修改 |
| 三情况分支 | ✅ 不变 | 未采样/空扫描/正常量测 全保留 |
| 输出拼接 | ✅ 正常 | platform + gr_confirmed 格式兼容 |
| 地面航迹数量 | ✅ 正常 | 97-98 条 (与 Phase A 预期一致) |

Phase A 所有核心逻辑均未经修改。仅新增了 `sensor_attrs` 存储（在 `process_station_meas` 的新生/更新分支中各增加数行），对已有跟踪功能零影响。

---

## 11. 已知局限与后续工作

### 11.1 当前局限

| # | 局限 | 说明 | 优先级 |
|---|------|------|--------|
| 1 | 数据链延迟固定 8s | 各站 datalink_latency 已存储但未实际使用 | 中 |
| 2 | OOSM 直接跳过 | dt<0 的乱序量测不做处理 | 低 |
| 3 | 站间航迹未去重 | GR1 和 GR2 跟踪同一目标 → 两条独立航迹输出 | 中 |
| 4 | T2TF 仅属性缝合 | 不做 CI 运动学融合（符合战术约束） | 不适用 |
| 5 | CV 单模型 | 无 IMM 多模型支持 | 中 |
| 6 | platform_tracks 为占位 | 同事负责的 `run_platform_fusion.m` 仍从真相+噪声构建 | 高 |
| 7 | run_identification / run_threat_assessment | 下游模块均为占位 | 高 |

### 11.2 建议后续工作

**Phase C (鲁棒性增强)**:
- 各站独立 datalink_latency 配置（当前统一 8s）
- OOSM 乱序量测处理
- IMM 交互多模型 (CV/CA/CT)
- 评估指标调参与性能分析

**联调 (与同事协作)**:
- `run_platform_fusion.m` — 平台内融合正式实现
- `run_identification.m` — 综合识别接入 T2TF 属性
- `run_threat_assessment.m` — 威胁评估接入 system_tracks

---

## 12. 附录

### 附录 A: 文件行数统计

| 文件 | Phase A | Phase B | 增量 |
|------|---------|---------|------|
| `fusion/run_system_fusion.m` | 410 | 1026 | +616 |
| `fusion/ground_radar_to_ecef.m` | 330 | 334 | +4 |
| `docs/phaseB_implementation_plan.md` | — | ~1320 | 新建 |
| `docs/phaseB_implementation_report.md` | — | ~750 | 新建 (V1.1) |
| `CLAUDE.md` | — | — | 更新 |
| **总计** | **740** | **~3430** | **+~2690** |

### 附录 B: 函数清单

| # | 函数名 | 类型 | 行数 | 所属 |
|---|--------|------|------|------|
| 1 | `run_system_fusion` | 主函数 | ~190 | — |
| 2 | `predict_station_tracks` | 局部 | ~40 | Phase A |
| 3 | `associate_station` | 局部 | ~50 | Phase A |
| 4 | `process_station_meas` | 局部 | ~90 | Phase A (修改) |
| 4a | `update_sensor_attrs_from_meas` | 局部 | ~15 | Phase B |
| 5 | `predict_and_age_station` | 局部 | ~25 | Phase A |
| 6 | `pack_datalink_message` | 局部 | ~50 | Phase B 模块一 |
| 6a | `get_ned_rotation_matrix` | 局部 | ~10 | Phase B 模块一 |
| 7 | `enqueue_packet` | 局部 | ~15 | Phase B 模块二 |
| 8 | `dequeue_packet` | 局部 | ~15 | Phase B 模块二 |
| 9 | `store_history_frame` | 局部 | ~20 | Phase B 模块四 |
| 10 | `get_historical_snapshot` | 局部 | ~45 | Phase B 模块四 (V1.1: +容差安全锁) |
| 11 | `consume_datalink_packet` | 局部 | ~100 | Phase B 模块三+五 (V1.1: +微外推) |
| 12 | `find_or_create_t2tf_entry` | 局部 | ~25 | Phase B 模块五 |
| 13 | `stitch_attributes` | 局部 | ~50 | Phase B 模块五 |
| 14 | `cleanup_t2tf_db` | 局部 | ~35 | Phase B 模块五 |

共 16 个函数（主函数 1 + 局部辅助 13 + 子辅助 2）。

### 附录 C: 数据链 12 字段协议

| # | 字段 | 类型 | 来源 | 缺失值 |
|---|------|------|------|--------|
| 1 | `id` | 整数 | `gr_tracks_db.id` | — |
| 2 | `time` | 标量 | `current_time` | — |
| 3 | `lon` | 标量 (deg) | `ecef_to_wgs84(state(1:3))` | — |
| 4 | `lat` | 标量 (deg) | `ecef_to_wgs84(state(1:3))` | — |
| 5 | `alt` | 标量 (m) | `ecef_to_wgs84(state(1:3))` | — |
| 6 | `speed` | 标量 (m/s) | `|vel_ned|` | — |
| 7 | `heading` | 标量 (deg) | `atan2(ve, vn)` | — |
| 8 | `pitch` | 标量 (deg) | `atan2(-vd, √(vn²+ve²))` | — |
| 9 | `rcs` | 标量 (m²) | `sensor_attrs.rcs` | -1 |
| 10 | `type_code` | 整数 | `sensor_attrs.type_code` | -1 |
| 11 | `iff_code` | 整数 | `sensor_attrs.iff_code` | -1 |
| 12 | `model_name` | 字符串 | `sensor_attrs.model_name` | '' |

---

> **报告结束** — Phase B 体系级 T2TF 五模块 + 微外推 实现全流程完成。
>
> 下一篇报告将为 Phase C（鲁棒性增强）或联调阶段的实施记录。

---

## 更新日志

| 版本 | 日期 | 变更 |
|------|------|------|
| **V1.1** | 2026-07-06 | 修复"盲目匹配漏洞": (1) `get_historical_snapshot` 新增 0.05s 时间容差安全锁, 偏差超标直接丢弃报文; (2) `consume_datalink_packet` 新增毫秒级微外推 `z_pred = pos + vel×dt_micro`, 协方差不扩展。`run_system_fusion.m` 1006→1026 行。 |
| **V1.0** | 2026-07-06 | 初始版本: 五模块 T2TF 完整实现, 1006 行, 16 函数, 6 persistent 变量, 30s 集成测试通过。 |
