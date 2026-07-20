# Phase B 体系级 T2TF 实现计划 — 详尽设计报告

> **版本**: V1.0 | **日期**: 2026-07-06 | **作者**: 体系级融合模块开发者
>
> **最高优先级指令**: 本模块开发必须严格遵循所有战术边界设定。所有看似"不完美"的数据截断、延迟和静态补偿，均是为了模拟真实的恶劣战场通信环境（带宽受限、高延迟）。**绝不允许**出于算法优化的目的，擅自修改数据链报文结构、打包历史轨迹或进行超前时间外推。

---

## 目录

1. [Phase A 现状回顾](#1-phase-a-现状回顾)
2. [核心战术背景与物理约束](#2-核心战术背景与物理约束)
3. [五模块架构总览](#3-五模块架构总览)
4. [数据流与时间线](#4-数据流与时间线)
5. [模块零：前置依赖修改](#5-模块零前置依赖修改)
6. [模块一：数据链打包与定时发送器](#6-模块一数据链打包与定时发送器)
7. [模块二：空中延迟队列](#7-模块二空中延迟队列)
8. [模块三：解析与协方差先验重构](#8-模块三解析与协方差先验重构)
9. [模块四：1500帧平台航迹历史缓冲区](#9-模块四1500帧平台航迹历史缓冲区)
10. [模块五：M/N离散序贯关联与属性旁路融合](#10-模块五mn离散序贯关联与属性旁路融合)
11. [Persistent 状态全景图](#11-persistent-状态全景图)
12. [代码变更清单](#12-代码变更清单)
13. [边界情况与错误处理](#13-边界情况与错误处理)
14. [验证策略](#14-验证策略)

---

## 1. Phase A 现状回顾

### 1.1 已完成功能

`run_system_fusion.m` (410行) 已实现：

| 功能 | 状态 | 说明 |
|------|------|------|
| 地面雷达 ECEF 转换 | ✅ | `ground_radar_to_ecef.m` — 球坐标→ECEF + 雅可比协方差变换 |
| 站级物理隔离 | ✅ | GR1↔GR1航迹, GR2↔GR2航迹, 严禁跨站 cost_matrix |
| CV 预测 | ✅ | F=[I₃,dt·I₃;0₃,I₃], PCWA过程噪声 (q=50²) |
| GNN 关联 | ✅ | 3D位置马氏距离, χ²₀.₉₉₉(3)=16.27, Hungarian matchpairs |
| EKF 更新 | ✅ | H=I₆(全状态观测), K=P/(P+R), 对称化保护 |
| M/N 航迹管理 | ✅ | hit_count≥3确认, miss_count>5删除 |
| 三情况分支 | ✅ | 未采样(跳过) / 空扫描(预测+老化) / 正常(完整流水线) |
| persistent 状态 | ✅ | `gr_tracks_db` + `gr_next_id` 跨步保持 |
| 输出拼接 | ✅ | platform_tracks + 确认地面航迹 → system_tracks |

### 1.2 已知局限 (Phase A 遗留)

- **站间航迹未去重**: GR1和GR2探测同一目标 → 两条独立航迹
- **平台-地面未融合**: platform_tracks 和 gr_tracks 简单拼接，无 T2TF
- **数据链延迟未模拟**: datalink_latency 已记录但仅存储，未实际延迟
- **dt<0 乱序量测**: 直接跳过

### 1.3 当前 persistent 变量

```matlab
persistent gr_tracks_db;   % 结构体数组, 所有存活地面雷达航迹
persistent gr_next_id;      % 地面航迹 ID 生成器 (起始 20000)
```

### 1.4 当前 gr_tracks_db 字段

| 字段 | 类型 | 说明 |
|------|------|------|
| `id` | 整数 | 地面航迹编号 (≥20000) |
| `state` | [6×1] | 状态向量 [x,y,z,vx,vy,vz]' |
| `cov` | [6×6] | 状态协方差矩阵 |
| `time` | 标量 | 航迹最近更新时刻 (s) |
| `hit_count` | 整数 | 累计关联命中次数 |
| `miss_count` | 整数 | 连续未关联次数 |
| `source` | 字符串 | 来源雷达站 ('GR1'/'GR2'/...) |

### 1.5 当前 system_tracks 输出格式

```matlab
system_tracks(i).id                   % 整数, 航迹编号
system_tracks(i).time                 % 标量, 最近更新时刻 (s)
system_tracks(i).pos_ecef             % [1×3] ECEF位置 (m)
system_tracks(i).vel_ecef             % [1×3] ECEF速度 (m/s)
system_tracks(i).cov                  % [6×6] 状态协方差
system_tracks(i).status               % 字符串 'confirmed'/'tentative'/'coasting'
system_tracks(i).source               % 字符串, 传感器来源标识
system_tracks(i).contributing_sources % cell, 贡献来源列表
system_tracks(i).sensor_attrs         % struct (adsb_info, iff_code, esm_info)
```

---

## 2. 核心战术背景与物理约束

### 2.1 单帧快照限制 (Single-Frame Snapshot)

> 由于数据链带宽极其有限，每一次打包发送的"数据链数据包"，**只能**包含所有被跟踪目标在**当前那一瞬间**的一次状态估计。**绝对禁止**在数据包中塞入目标的"历史轨迹序列"或"多帧状态"。

### 2.2 强制传输延迟 (Transmission Latency)

> 雷达站生成数据包后，由于加密、排队、中继传输等物理原因，数据包**必须**经过一段不可忽略的延迟（数据链时延 = **8 秒**）才能到达载机平台。接收端收到的永远是"旧情报"。

### 2.3 信息降维约束 (Information Degradation)

> 甲方协议严格规定了数据包**只能**包含 **12 个基础物理/属性字段**，**不包含**状态估计的协方差矩阵。接收端必须具备在信息残缺下进行先验重构的能力。

### 2.4 12 字段协议定义

| # | 字段名 | 类型 | 说明 | 来源 |
|---|--------|------|------|------|
| 1 | `id` | 整数 | 地面航迹编号 | gr_tracks_db.id |
| 2 | `time` | 标量 | 绝对采样时间 (s) | gr_tracks_db.time |
| 3 | `lon` | 标量 | 经度 (deg) | ECEF→WGS84转换 |
| 4 | `lat` | 标量 | 纬度 (deg) | ECEF→WGS84转换 |
| 5 | `alt` | 标量 | 海拔高度 (m) | ECEF→WGS84转换 |
| 6 | `speed` | 标量 | 地速 (m/s) | ECEF速度→NED→地速 |
| 7 | `heading` | 标量 | 航向角 (deg, 北偏东为正) | ECEF速度→NED→atan2(ve,vn) |
| 8 | `pitch` | 标量 | 俯仰角 (deg, 上升为正) | ECEF速度→NED→atan2(-vd, sqrt(vn²+ve²)) |
| 9 | `rcs` | 标量 | 雷达散射截面 (m²) | sensor_attrs.rcs |
| 10 | `type_code` | 整数 | 目标类型分组码 | sensor_attrs.type_code (地面雷达不可得 → -1) |
| 11 | `iff_code` | 整数 | 敌我识别码 | sensor_attrs.iff_code (地面雷达不可得 → -1) |
| 12 | `model_name` | 字符串 | 目标型号名 | sensor_attrs.model_name (不可得 → '') |

---

## 3. 五模块架构总览

```
┌─────────────────────────────────────────────────────────────────────┐
│                    run_system_fusion.m (主函数)                       │
│                                                                     │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ 已有: Phase A 地面雷达航迹跟踪子系统                            │   │
│  │   ground_radar_meas → [ECEF转换] → [站级循环] → gr_tracks_db   │   │
│  └──────────────────────────────────────────────────────────────┘   │
│                              │                                      │
│                              ▼                                      │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ 模块四: 1500帧历史缓冲区 (每步执行)                            │   │
│  │   platform_tracks → [深拷贝] → history_buffer[write_ptr++]     │   │
│  └──────────────────────────────────────────────────────────────┘   │
│                              │                                      │
│                              ▼                                      │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ 模块一: 数据链打包发送器 (每8秒触发)                           │   │
│  │   gr_tracks_db → [过滤确认航迹] → [12字段打包] → packet        │   │
│  └──────────────────────────────────────────────────────────────┘   │
│                              │                                      │
│                              ▼                                      │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ 模块二: 空中延迟队列 (环形缓冲, 容量10)                        │   │
│  │   packet → [打时间戳 arrival_time = t+8s] → datalink_queue     │   │
│  └──────────────────────────────────────────────────────────────┘   │
│                              │                                      │
│                              ▼ (8秒后)                              │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ 模块三: 消费者 — 解析与协方差重构                              │   │
│  │   packet ← [dequeue] → [WGS84→ECEF] + [静态P=diag(150²,30²)]  │   │
│  └──────────────────────────────────────────────────────────────┘   │
│                              │                                      │
│                              ▼                                      │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ 模块五: M/N序贯关联 + 属性旁路缝合                             │   │
│  │   [历史快照对齐] → [3D马氏距离] → [M/N=2/3滑窗] → [属性缝合]   │   │
│  └──────────────────────────────────────────────────────────────┘   │
│                              │                                      │
│                              ▼                                      │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ 输出组装: platform_tracks(属性已富化) + gr_confirmed            │   │
│  └──────────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────────┘
```

### 模块执行顺序 (每仿真步)

```
Step 0: 提取当前仿真时间 (从 ground_radar_meas 或 platform_tracks)
Step 1: [Phase A] 地面雷达量测处理 → 更新 gr_tracks_db
Step 2: [模块四] 存储当前 platform_tracks → history_buffer (每步)
Step 3: [模块一] 若 current_time 跨过 8s 整数倍 → 打包数据链报文
Step 4: [模块二] 报文推入 datalink_queue (arrival_time = t + 8s)
Step 5: [模块三] 检查队列头部 → 若 arrival_time ≤ current_time → 解包
Step 6: [模块四] 解包时调用 get_historical_snapshot(sample_time) → 历史平台航迹
Step 7: [模块五] 对每对 (地面航迹, 历史平台航迹) 计算 3D 马氏距离 → 更新 M/N 滑窗
Step 8: [模块五] M≥2/3 确认 → 属性缝合到当前 platform_tracks
Step 9: 清理 t2tf_db (双重标准: 平台即时删除 + 地面15s超时删除)
Step 10: 输出组装
```

---

## 4. 数据流与时间线

### 4.1 完整时间线 (以 dt=0.02s, 仿真 300s 为例)

```
t=0.00   仿真开始
         - history_buffer 开始记录 (write_ptr=1)
         - datalink_next_tx = 8.0 (首次传输预定)
         - gr_tracks_db 为空 (尚无确认航迹)
         - datalink_queue 为空

t=0.02 ~ t=7.98
         - 每步: 地面雷达采样 → gr_tracks_db 逐步积累航迹
         - 每步: history_buffer 持续记录 platform_tracks
         - 每步: 检查 datalink_queue → 为空, 无消费

t=8.00   ★ 第一次数据链触发
         - 检查: current_time(8.00) >= datalink_next_tx(8.0) - dt/2? → YES
         - 模块一: 遍历 gr_tracks_db 确认航迹 (hit_count≥3)
           → 若存在: 每航迹打包为 12 字段 struct
         - 模块二: payload 推入队列, arrival_time = 8.0 + 8.0 = 16.0s
         - datalink_next_tx = 8.0 + 8.0 = 16.0

t=8.02 ~ t=15.98
         - 数据包在队列中"静置" (arrival_time=16.0 > current_time)
         - 地面雷达继续更新 gr_tracks_db
         - history_buffer 继续记录
         - Module 3 检查队列 → arrival_time 未到, 无消费

t=16.00 ★ 第一次数据链消费 + 第二次数据链触发
         - [消费] 检查队列: head.arrival_time(16.0) <= current_time(16.0)? → YES
         - 模块三: dequeue → 解包
           → 对每条地面航迹: WGS84→ECEF + 静态协方差 diag(150²,30²)
         - 模块四: get_historical_snapshot(sample_time=8.0)
           → 从 history_buffer 中查找 t≈8.0s 时的 platform_tracks 快照
         - 模块五: 对每对 (地面航迹, 历史平台航迹) 计算 3D 马氏距离
           → 距离 ≤ 16.27? → t2tf_db 滑窗推入 True
           → 否则 → 推入 False
           → 滑窗内 True 计数 < 2 → 尚未确认, 等待更多证据
         
         - [发送] 第二次数据链触发 (t=16.0 是 8s 的整数倍)
         - 模块一/二: 再次打包 → arrival_time = 24.0s

t=24.00 ★ 第二次数据链消费 + 第三次发送
         - [消费] 解包 t=16.0 时的地面航迹
         - 模块四: 查历史快照 t≈16.0s
         - 模块五: 更新滑窗
           → 若某对连续两次通过门限 → M=2/3 ✓ → 确认关联!
         - 模块五: 属性缝合
           → 从地面航迹提取 rcs/type_code/iff_code/model_name
           → 写入 **当前** platform_tracks 的 sensor_attrs
           → contributing_sources 追加重叠 'GR1'/'GR2'

         - [发送] 第三次数据链触发 → arrival_time = 32.0s

t=32.00 及之后
         - 模式稳定: 每 8 秒消费一次, 每 8 秒发送一次
         - t2tf_db 中已确认的关联持续维持
         - 新出现的目标需要 2-3 个数据链周期 (16-24s) 来确认关联
```

### 4.2 M/N=2/3 滑窗确认时序

```
数据链周期    报文采样时间    报文到达时间    滑窗状态           确认?
─────────────────────────────────────────────────────────────────
第1周期       t=8            t=16           [T, _, _]         否 (M=1)
第2周期       t=16           t=24           [T, T, _] 或      是 (若两次通过)
                                            [T, F, _]         否 (若第二次失败)
第3周期       t=24           t=32           [T, F, T]         是 (M=2)
第4周期       t=32           t=40           [F, T, T]         是 (M=2, 滑动)
```

---

## 5. 模块零：前置依赖修改

在实现模块一至五之前，需要先完成两项基础修改。

### 5.1 修改 ground_radar_to_ecef.m — 转发传感器属性

**位置**: `fusion/ground_radar_to_ecef.m` 输出结构体组装处 (约第 206 行)

**当前状态**: `ecef_tracks` 输出不包含原始量测的 `attributes` 字段。地面雷达量测的 `detections(d).attributes` 中包含 `rcs_meas` 等关键信息，但在 ECEF 转换后丢失。

**修改内容**:
```matlab
% 在 ecef_tracks 输出组装处 (第 206 行 station_lla 之后) 增加:
if isfield(det, 'attributes')
    ecef_tracks(track_idx).attributes = det.attributes;
else
    ecef_tracks(track_idx).attributes = struct();
end
```

**影响范围**: 仅增加 4 行代码，不影响现有逻辑。下游 `process_station_meas` 将能从此字段读取 `rcs_meas`。

### 5.2 扩展 gr_tracks_db — 增加 sensor_attrs 字段

**位置**: `fusion/run_system_fusion.m` 中 `process_station_meas` 局部函数

**当前状态**: `gr_tracks_db` 仅存储运动学状态 (state, cov) 和管理计数器 (hit_count, miss_count)，不存储传感器属性。

**修改内容**:

1. **新生航迹时** (约第 353-369 行): 创建 `new_track` 时增加 `sensor_attrs` 字段:
   ```matlab
   % 从 ECEF 量测中提取属性, 缺失则填 sentinel 值
   new_track.sensor_attrs = struct(...
       'rcs', -1, ...
       'type_code', -1, ...
       'iff_code', -1, ...
       'model_name', '');
   if isfield(current_ecef_meas(j_local), 'attributes')
       attrs = current_ecef_meas(j_local).attributes;
       if isfield(attrs, 'rcs_meas')
           new_track.sensor_attrs.rcs = attrs.rcs_meas;
       end
   end
   ```

2. **航迹更新时** (约第 321-350 行, EKF 更新循环内): 用最新量测刷新 `sensor_attrs`:
   ```matlab
   % 在 hit_count 更新之后 (第 349 行附近) 增加:
   if isfield(current_ecef_meas(meas_local_idx), 'attributes')
       attrs = current_ecef_meas(meas_local_idx).attributes;
       if isfield(attrs, 'rcs_meas')
           gr_tracks_db(global_idx).sensor_attrs.rcs = attrs.rcs_meas;
       end
   end
   ```

**Sentinel 值约定**:
| 字段 | Sentinel | 含义 |
|------|----------|------|
| `rcs` | -1 | 未知 RCS |
| `type_code` | -1 | 未知类型 |
| `iff_code` | -1 | 未知敌我 |
| `model_name` | '' | 未知型号 |

> **⚠️ 战术约束**: 绝不编写推断/猜测逻辑。地面雷达不能提供的属性，永远填 sentinel 值。这模拟的是真实战场中异构传感器信息不对称的常态。

---

## 6. 模块一：数据链打包与定时发送器 (The Producer)

### 6.1 触发机制

**触发条件**: `current_time >= datalink_next_tx - sim_config.dt / 2`

使用半步容差避免浮点精度问题。例如 dt=0.02s 时，t=7.99 不触发，t=8.00 触发。

**首次触发**: `datalink_next_tx` 初始化为 **8.0 秒**。不在 t=0 发送 (此时尚无航迹)。

**触发后**: `datalink_next_tx = datalink_next_tx + 8.0`，预定下一次传输。

### 6.2 打包逻辑 (pack_datalink_message 局部函数)

```matlab
function packet = pack_datalink_message(gr_tracks_db, current_time, HIT_CONFIRM, sim_config)
% 输入:
%   gr_tracks_db  - 地面航迹数据库 (persistent)
%   current_time  - 当前仿真绝对时间
%   HIT_CONFIRM   - 确认阈值 (3)
%   sim_config    - 仿真配置 (含 .ref_lla 用于坐标转换)
%
% 输出:
%   packet        - struct, 若为空则返回 []
%     .sample_time  - 采样时间 (s)
%     .arrival_time - 到达时间 = sample_time + 8.0
%     .tracks       - [1×N] struct 数组, 每元素 12 字段
```

### 6.3 打包步骤 (逐航迹)

对 `gr_tracks_db` 中每个 `hit_count >= HIT_CONFIRM` 的航迹:

```
Step 1: 提取状态
  state = gr_tracks_db(i).state  % [6×1] = [x,y,z,vx,vy,vz]'

Step 2: ECEF位置 → WGS-84 (lon, lat, alt)
  调用 ecef_to_wgs84(state(1), state(2), state(3))
  → lon(deg), lat(deg), alt(m)

Step 3: ECEF速度 → NED速度
  使用 sim_config.ref_lla 作为参考点:
  调用 ecef_to_ned(state(1:3)' + state(4:6)', state(1:3)', sim_config.ref_lla) 计算 NED 偏移
  实际上: vel_ned = ecef_to_ned_velocity(state(4:6), sim_config.ref_lla)
  
  简化做法: 利用 ecef_to_ned 的旋转矩阵 R, vel_ned = R * state(4:6)

Step 4: NED速度 → speed, heading, pitch
  vn = vel_ned(1), ve = vel_ned(2), vd = vel_ned(3)
  speed   = sqrt(vn² + ve² + vd²)          % 地速 (m/s)
  heading = atan2(ve, vn) * 180/pi         % 航向 (deg, 北偏东)
  pitch   = atan2(-vd, sqrt(vn²+ve²)) * 180/pi  % 俯仰 (deg)

Step 5: 提取属性 (缺失填 sentinel)
  rcs        = gr_tracks_db(i).sensor_attrs.rcs         % 默认 -1
  type_code  = gr_tracks_db(i).sensor_attrs.type_code   % 默认 -1
  iff_code   = gr_tracks_db(i).sensor_attrs.iff_code    % 默认 -1
  model_name = gr_tracks_db(i).sensor_attrs.model_name  % 默认 ''

Step 6: 组装 12 字段 struct
  track_msg.id         = gr_tracks_db(i).id
  track_msg.time       = current_time
  track_msg.lon        = lon
  track_msg.lat        = lat
  track_msg.alt        = alt
  track_msg.speed      = speed
  track_msg.heading    = heading
  track_msg.pitch      = pitch
  track_msg.rcs        = rcs
  track_msg.type_code  = type_code
  track_msg.iff_code   = iff_code
  track_msg.model_name = model_name
```

### 6.4 空 payload 处理

若 `gr_tracks_db` 中没有 `hit_count >= HIT_CONFIRM` 的航迹，`pack_datalink_message` 返回 `[]`，**不推入队列**。

### 6.5 新局部函数签名

```matlab
function packet = pack_datalink_message(gr_tracks_db, current_time, HIT_CONFIRM, sim_config)
```

预估行数: ~50 行

---

## 7. 模块二：空中延迟队列 (The Network)

### 7.1 数据结构

```matlab
% persistent 变量
persistent datalink_queue;

% 初始化 (首次调用时)
if isempty(datalink_queue)
    datalink_queue = struct();
    datalink_queue.buffer    = cell(1, 10);   % 环形缓冲单元
    datalink_queue.head      = 1;              % 队首索引 (下一个要消费的)
    datalink_queue.tail      = 1;              % 队尾索引 (下一个要写入的)
    datalink_queue.count     = 0;              % 当前队列元素数
    datalink_queue.capacity  = 10;             % 固定容量
end
```

### 7.2 入队操作

```matlab
function datalink_queue = enqueue_packet(datalink_queue, packet)
% packet: struct with .sample_time, .arrival_time, .tracks

if datalink_queue.count >= datalink_queue.capacity
    % 容量已满: 丢弃最旧的数据包 (环形覆盖)
    % 并发出警告 (正常情况下不应发生, 10容量@8s间隔=80s缓冲)
    warning('[run_system_fusion] 数据链队列溢出! 丢弃最旧报文.');
    datalink_queue.head = mod(datalink_queue.head, datalink_queue.capacity) + 1;
    datalink_queue.count = datalink_queue.count - 1;
end

datalink_queue.buffer{datalink_queue.tail} = packet;
datalink_queue.tail = mod(datalink_queue.tail, datalink_queue.capacity) + 1;
datalink_queue.count = datalink_queue.count + 1;
```

### 7.3 出队操作

```matlab
function [datalink_queue, packet] = dequeue_packet(datalink_queue)
% 取出队首 packet, 若队列为空则 packet=[]

packet = [];
if datalink_queue.count == 0
    return;
end

packet = datalink_queue.buffer{datalink_queue.head};
datalink_queue.buffer{datalink_queue.head} = [];  % 释放引用
datalink_queue.head = mod(datalink_queue.head, datalink_queue.capacity) + 1;
datalink_queue.count = datalink_queue.count - 1;
```

### 7.4 检查队首到达时间

```matlab
function [is_ready, arrival_time] = peek_head_arrival(datalink_queue)
is_ready = false;
arrival_time = inf;
if datalink_queue.count == 0
    return;
end
pkt = datalink_queue.buffer{datalink_queue.head};
if ~isempty(pkt)
    arrival_time = pkt.arrival_time;
end
```

### 7.5 容量分析

- 间隔 8s 发送一次 → 80 秒缓冲窗口 (10 × 8s)
- 正常情况队列深度不会超过 2（一个在等待，一个刚推入）
- 容量 10 仅用于吸收极端调度抖动，防止越界

### 7.6 重置处理

当 `sim_config.reset_tracks == true` 时，`datalink_queue` 也需清空重置。

### 7.7 新局部函数签名

```matlab
function datalink_queue = enqueue_packet(datalink_queue, packet)
function [datalink_queue, packet] = dequeue_packet(datalink_queue)
```

两个函数各 ~15 行。

---

## 8. 模块三：解析与协方差先验重构 (The Consumer)

### 8.1 触发条件

在主循环中 (每个仿真步)，持续检查队列头部:

```matlab
while datalink_queue.count > 0
    pkt = datalink_queue.buffer{datalink_queue.head};
    if isempty(pkt) || pkt.arrival_time > current_time
        break;  % 队首报文尚未到达预定时间
    end

    % 出队并处理
    [datalink_queue, pkt] = dequeue_packet(datalink_queue);
    [platform_tracks, t2tf_db] = consume_datalink_packet(...
        pkt, platform_tracks, history_buffer, t2tf_db, sim_config);
end
```

> **注意**: 使用 `while` 而非 `if`，因为理论上可能出现多个报文同时到达的情况 (如在暂停后恢复仿真)。

### 8.2 解包与坐标重构

对报文中的每条地面航迹 `pkt.tracks(j)`:

```
Step 1: WGS-84 → ECEF
  调用 wgs84_to_ecef(track_msg.lat, track_msg.lon, track_msg.alt)
  → pos_ecef [1×3] (m)

Step 2: Speed/Heading/Pitch → ECEF 速度
  speed   = track_msg.speed
  heading = track_msg.heading * pi/180
  pitch   = track_msg.pitch   * pi/180

  NED 速度分量:
    vn = speed * cos(pitch) * cos(heading)
    ve = speed * cos(pitch) * sin(heading)
    vd = -speed * sin(pitch)

  NED→ECEF 速度旋转:
    使用 sim_config.ref_lla 的逆旋转矩阵 R' (即 R_ned2ecef):
    vel_ecef = (R_ned2ecef * [vn; ve; vd])'
```

### 8.3 静态协方差重构

```matlab
% 常量定义
SIGMA_POS_RECONSTRUCTED = 150;   % 位置先验标准差 (m)
SIGMA_VEL_RECONSTRUCTED = 30;    % 速度先验标准差 (m/s)

% 对角协方差矩阵 (6×6)
P_reconstructed = diag([
    SIGMA_POS_RECONSTRUCTED^2, ...  % σ_x²
    SIGMA_POS_RECONSTRUCTED^2, ...  % σ_y²
    SIGMA_POS_RECONSTRUCTED^2, ...  % σ_z²
    SIGMA_VEL_RECONSTRUCTED^2, ...  % σ_vx²
    SIGMA_VEL_RECONSTRUCTED^2, ...  % σ_vy²
    SIGMA_VEL_RECONSTRUCTED^2 ...   % σ_vz²
]);
```

> **Why 150²/30²**: 地面雷达标称测距精度 ~90m (sensor_params)，乘以 ~1.7 倍裕度覆盖坐标转换误差和 8 秒延迟期间的机动不确定性。速度 30m/s 对应 ~108km/h 的不确定性，合理覆盖亚音速到超音速目标。

### 8.4 完成解包后的数据结构

```matlab
% unpacked_track (每条地面航迹解包后)
unpacked.id          = pkt.tracks(j).id;
unpacked.time        = pkt.tracks(j).time;       % 原始采样时间
unpacked.pos_ecef    = [x, y, z];                % ECEF 位置
unpacked.vel_ecef    = [vx, vy, vz];             % ECEF 速度
unpacked.cov         = diag([150²,150²,150²,30²,30²,30²]);
unpacked.rcs         = pkt.tracks(j).rcs;
unpacked.type_code   = pkt.tracks(j).type_code;
unpacked.iff_code    = pkt.tracks(j).iff_code;
unpacked.model_name  = pkt.tracks(j).model_name;
unpacked.source      = 'GR*';                    % 地面雷达来源标记
```

### 8.5 新局部函数签名

```matlab
function [platform_tracks, t2tf_db] = consume_datalink_packet(...
    packet, platform_tracks, history_buffer, t2tf_db, sim_config)
```

预估行数: ~80 行 (含 WGS84→ECEF, 速度重构, 协方差初始化, 调用模块五关联)

---

## 9. 模块四：1500 帧平台航迹历史缓冲区 (The Time Machine)

### 9.1 数据结构

```matlab
% persistent 变量
persistent history_buffer;

% 初始化
if isempty(history_buffer)
    history_buffer = struct();
    history_buffer.frames    = cell(1, 1500);   % 环形缓冲
    history_buffer.write_ptr = 1;                % 下一个写入位置
    history_buffer.count     = 0;                % 有效帧数
    history_buffer.capacity  = 1500;             % 固定容量
end
```

### 9.2 存储操作 (每步执行)

```matlab
function history_buffer = store_history_frame(history_buffer, platform_tracks, current_time)
% 深拷贝当前 platform_tracks 到缓冲区

frame.platform_tracks = deep_copy_tracks(platform_tracks);  % 深拷贝
frame.time            = current_time;

history_buffer.frames{history_buffer.write_ptr} = frame;
history_buffer.write_ptr = mod(history_buffer.write_ptr, history_buffer.capacity) + 1;

if history_buffer.count < history_buffer.capacity
    history_buffer.count = history_buffer.count + 1;
end
```

### 9.3 深拷贝策略

MATLAB 中 struct 数组的赋值通常是写时复制 (Copy-on-Write)，但为了安全起见，在将 `platform_tracks` 存入 cell 数组时显式确保完整拷贝:

```matlab
function tracks_copy = deep_copy_tracks(platform_tracks)
if isempty(platform_tracks)
    tracks_copy = [];
    return;
end
% MATLAB cell 赋值 + struct 字段访问触发写时复制
tracks_copy = platform_tracks;  % 赋值触发深拷贝 (MATLAB lazy copy 机制)
% 为确保完全独立，额外触碰所有字段:
for i = 1:length(tracks_copy)
    tracks_copy(i).pos_ecef = tracks_copy(i).pos_ecef;  % 触发 COW
end
end
```

> 实际上 MATLAB 的 `platform_tracks` 赋值给 cell 元素时会自动触发写时复制。`deep_copy_tracks` 是防御性封装。

### 9.4 检索操作

```matlab
function hist_tracks = get_historical_snapshot(history_buffer, target_time)
% 从缓冲区中检索最接近 target_time 的那一帧平台航迹
%
% 输入:
%   history_buffer - 历史缓冲区
%   target_time    - 目标采样时间 (来自数据链报文的 .time 字段)
%
% 输出:
%   hist_tracks    - 最接近 target_time 的平台航迹 struct 数组
%                    若缓冲区为空或 target_time 超出范围, 返回 []

hist_tracks = [];
if history_buffer.count == 0
    return;
end

% 收集所有有效帧的时间戳
valid_times = zeros(1, history_buffer.count);
ptr = history_buffer.write_ptr;
for i = 1:history_buffer.count
    ptr = ptr - 1;
    if ptr < 1
        ptr = history_buffer.capacity;
    end
    f = history_buffer.frames{ptr};
    if ~isempty(f)
        valid_times(i) = f.time;
    end
end

% 找最近时间戳
[~, idx] = min(abs(valid_times - target_time));

% 检索对应帧
ptr = history_buffer.write_ptr;
for i = 1:history_buffer.count
    ptr = ptr - 1;
    if ptr < 1
        ptr = history_buffer.capacity;
    end
    if i == idx
        f = history_buffer.frames{ptr};
        if ~isempty(f)
            hist_tracks = f.platform_tracks;
        end
        break;
    end
end
```

### 9.5 边界情况

| 情况 | 处理 |
|------|------|
| 缓冲区为空 | 返回 `[]`，该报文无法关联 |
| target_time 早于最早帧 | 返回最老帧 |
| target_time 晚于最新帧 | 返回最新帧 |
| 请求帧的 platform_tracks 为空 | 返回 `[]` |

### 9.6 容量分析

- 仿真步长 dt = 0.02s (50Hz)
- 1500 帧 × 0.02s = **30 秒**历史窗口
- 数据链延迟 8s → 目标采样时间最多回溯 8s
- 30s 窗口提供 3.75× 安全裕度

### 9.7 内存估算

- 每帧: ~100 批目标 × ~500 字节/track ≈ 50KB
- 1500 帧 × 50KB ≈ **75MB** (可接受)

### 9.8 新局部函数签名

```matlab
function history_buffer = store_history_frame(history_buffer, platform_tracks, current_time)
function hist_tracks = get_historical_snapshot(history_buffer, target_time)
```

两个函数各 ~30 行。

---

## 10. 模块五：M/N 离散序贯关联与属性旁路融合 (The Matchmaker)

### 10.1 t2tf_db 数据结构

```matlab
% persistent 变量
persistent t2tf_db;

% 初始化
if isempty(t2tf_db)
    t2tf_db = struct(...
        'platform_id',     {}, ...   % 平台航迹 ID
        'ground_id',       {}, ...   % 地面航迹 ID
        'window',          {}, ...   % [1×3] logical 滑动窗口
        'window_ptr',      {}, ...   % 当前写入位置 (1-3)
        'confirmed',       {}, ...   % 是否已确认关联
        'last_update_time',{});      % 最后一次被数据链报文评估的时间 (s)
                                     % ★ 用于超时清理: 区分"在空中飞行"与"真正死亡"
end
```

> **⚠️ `last_update_time` 的战术意义**: 地面航迹在 `gr_tracks_db` 中被删除，不等于它的数据链报文已全部到达。报文可能在 `datalink_queue` 中飞行长达 8 秒。`last_update_time` 记录了该条目最后一次被数据包"触碰"的时间——只要这个时间不超过超时门限，说明空中可能还有它的"遗书"在飞，条目必须保留。

### 10.2 关联流水线 (consume_datalink_packet 内部)

```
对报文中的每条地面航迹 unpacked(i):

  ┌─ Step A: 获取历史平台快照
  │   hist_tracks = get_historical_snapshot(history_buffer, unpacked(i).time)
  │   若 hist_tracks 为空 → 跳过此地面航迹 (无法关联)
  │
  ├─ Step B: 计算 3D 马氏距离矩阵
  │   for j = 1:length(hist_tracks)
  │       z_meas  = unpacked(i).pos_ecef          % [1×3] 地面航迹 ECEF 位置
  │       R_meas  = unpacked(i).cov(1:3, 1:3)     % [3×3] 静态位置协方差
  │       z_pred  = hist_tracks(j).pos_ecef        % [1×3] 平台航迹位置
  │       P_pred  = hist_tracks(j).cov(1:3, 1:3)   % [3×3] 平台航迹位置协方差
  │
  │       innovation = (z_meas - z_pred)'          % [3×1]
  │       S = P_pred + R_meas                      % [3×3] 新息协方差
  │       d2 = innovation' * inv(S) * innovation   % 马氏距离平方
  │
  │       cost_matrix(i, j) = d2
  │
  ├─ Step C: 卡方门限过滤 + 最优匹配
  │   for each ground_track i:
  │       找 j* = argmin(cost_matrix(i, :))
  │       若 cost_matrix(i, j*) <= GATE_THRESHOLD (= 16.27)
  │         → pair (i, j*) 通过门限
  │       否则
  │         → 地面航迹 i 本轮无匹配
  │
  │   注意: 这里使用"最优匹配"而非 Hungarian，因为:
  │     - 报文中的地面航迹数量可能不同于历史平台航迹数量
  │     - M/N 滑窗本身提供抗错联能力
  │     - 每个地面航迹独立寻找最佳平台匹配
  │
  ├─ Step D: 更新 M/N 滑窗 + 刷新 last_update_time
  │   for each matched pair (ground_track_i, platform_track_j):
  │       entry = find_or_create_t2tf_entry(t2tf_db, ...
  │                   hist_tracks(j).id, unpacked(i).id, current_time);
  │
  │       % ★ 无论匹配与否, 只要被数据包"触碰"就刷新超时计时器
  │       entry.last_update_time = current_time;
  │
  │       % 推入当前结果到滑窗
  │       entry.window(entry.window_ptr) = true;  % 通过门限
  │       entry.window_ptr = mod(entry.window_ptr, 3) + 1;
  │
  │       % 检查确认条件: M ≥ 2 (N = 3)
  │       if sum(entry.window) >= 2 && ~entry.confirmed
  │           entry.confirmed = true;
  │           % ★ 触发属性缝合 (Step E)
  │       end
  │
  │   for each unmatched ground_track_i:
  │       % 遍历 t2tf_db 中该 ground_id 的所有条目
  │       for each entry with entry.ground_id == unpacked(i).id:
  │           entry.last_update_time = current_time;  % ★ 触碰刷新
  │           entry.window(entry.window_ptr) = false;
  │           entry.window_ptr = mod(entry.window_ptr, 3) + 1;
  │
  └─ Step E: 属性旁路缝合 (仅对刚确认的关联)
      for each entry where confirmed just became true:
          % 找到当前 platform_tracks 中匹配的平台航迹
          pt_idx = find([platform_tracks.id] == entry.platform_id);
          if isempty(pt_idx)
              continue;  % 平台航迹已消亡
          end
          
          % 找到对应的地面航迹信息 (从 unpacked 中)
          gr_info = unpacked(ground_idx_of(entry.ground_id));
          
          % ★ 属性缝合 (不修改运动学!)
          platform_tracks(pt_idx).sensor_attrs.rcs ...
              = max(platform_tracks(pt_idx).sensor_attrs.rcs, gr_info.rcs);
          % 仅当平台已有 rcs 为 -1 时才用地面值覆盖
          
          % type_code, iff_code: 用非 -1 值覆盖
          if gr_info.type_code ~= -1
              platform_tracks(pt_idx).sensor_attrs.type_code = gr_info.type_code;
          end
          if gr_info.iff_code ~= -1
              platform_tracks(pt_idx).sensor_attrs.iff_code = gr_info.iff_code;
          end
          
          % model_name: 拼接或覆盖
          if ~isempty(gr_info.model_name)
              platform_tracks(pt_idx).sensor_attrs.model_name = gr_info.model_name;
          end
          
          % contributing_sources: 追加重叠
          platform_tracks(pt_idx).contributing_sources{end+1} = gr_info.source;
          
          % ★ 绝对禁止: 修改 pos_ecef, vel_ecef, cov
```

### 10.3 find_or_create_t2tf_entry

```matlab
function t2tf_db = find_or_create_t2tf_entry(t2tf_db, platform_id, ground_id, current_time)
% 查找现有条目，若不存在则创建
% current_time: 用于初始化 last_update_time (超时清理用)

% 查找已有条目
for i = 1:length(t2tf_db)
    if t2tf_db(i).platform_id == platform_id && ...
       t2tf_db(i).ground_id == ground_id
        return;  % 已存在, 直接返回
    end
end

% 创建新条目
new_entry.platform_id      = platform_id;
new_entry.ground_id        = ground_id;
new_entry.window           = false(1, 3);   % 初始全 False
new_entry.window_ptr       = 1;
new_entry.confirmed        = false;
new_entry.last_update_time = current_time;  % ★ 用于超时清理

if isempty(t2tf_db)
    t2tf_db = new_entry;
else
    t2tf_db(end+1) = new_entry;
end
```

### 10.4 t2tf_db 清理逻辑 — 混合生命周期管理

> **⚠️ 核心原则**: 平台航迹是实时的（无传输延迟），地面航迹有 8 秒数据链延迟。
> 地面端在 `gr_tracks_db` 中被删除，**不等于**空中没有它的报文在飞。
> 因此必须采用 **"双重标准"** 清理策略。

#### 10.4.1 致命错误演示：为什么不能用 gr_tracks_db 实时状态清理

```
t=48s  地面雷达采样 → ID=20004 正常关联 → miss_count=0
       数据链打包 → 20004 在报文中 → arrival_time=56s ← "遗书"发出

t=50s  地面雷达连续第6次漏检 20004 → miss_count=6 > 5
       Phase A: gr_tracks_db 中删除 20004

       ❌ 若此时用 gr_tracks_db 做清理:
          cleanup 发现 gr_tracks_db 没有 20004 → 删除 t2tf_db 条目E
          → 条目E 的滑窗 [T,T,F] 被销毁! 账本消失!

t=56s  报文到达! (t=48s 发送, 飞了 8 秒)
       解包: 20004 的位置/属性
       查 t2tf_db: ground_id=20004 → 不存在!

       💥 灾难: 被迫重建条目, 窗口重置为 [T, _, _]
       本应 M=2/3 立即确认 → 退化为 M=1/3, 需再等 16-24 秒
```

**核心教训**: "在地面端死亡 ≠ 在空中死亡"。空中还飘着它的遗书（数据包）。

#### 10.4.2 正确的双重标准

| 航迹来源 | 延迟特性 | 清理策略 | 理由 |
|---------|---------|---------|------|
| **平台航迹** | 实时 (无传输延迟) | **即时清理** | platform_tracks 消失 = 属性缝合目标不存在, 条目立即作废 |
| **地面航迹** | 8 秒数据链延迟 | **超时清理** (15s) | gr_tracks_db 删除 ≠ 空中无报文。必须等所有在飞报文到达后方可清理 |

#### 10.4.3 实现：t2tf_db 条目新增 `last_update_time` 字段

**创建/刷新时机**:

```matlab
% 1. find_or_create_t2tf_entry — 创建时初始化
new_entry.last_update_time = current_time;

% 2. consume_datalink_packet / process_t2tf_association — 评估时刷新
%    无论马氏距离是否通过门限, 只要该条目被数据包"触碰"过, 就刷新:
entry.last_update_time = current_time;
```

#### 10.4.4 重写的 cleanup_t2tf_db 函数

```matlab
function t2tf_db = cleanup_t2tf_db(t2tf_db, platform_tracks, current_time)
% CLEANUP_T2TF_DB 混合生命周期清理: 即时(平台) + 超时(地面)
%
% ★ 双重标准:
%   条件1 — 平台航迹即时清理: platform_id 不在 platform_tracks 中 → 立即删除
%   条件2 — 地面航迹超时清理: last_update_time 超过 TIMEOUT 未刷新 → 延迟删除
%
%   绝不依据 gr_tracks_db 的实时状态清理地面侧条目!

% 超时阈值: 8s(发送间隔) + 7s(冗余) = 15s
% 覆盖场景: 地面航迹被删除后, 最后一份报文在空中飞 8s → 到达 →
%           最后一次评估刷新 last_update_time → 此后 15s 无新报文 → 安全清理
TIMEOUT_THRESHOLD = 15.0;  % 秒

if isempty(t2tf_db)
    return;
end

% 收集当前活跃的平台航迹 ID (仅用于条件1)
if isempty(platform_tracks)
    alive_platform_ids = [];
else
    alive_platform_ids = [platform_tracks.id];
end

% 逐条判定
delete_mask = false(1, length(t2tf_db));
for i = 1:length(t2tf_db)
    % ---- 条件1: 平台航迹即时清理 ----
    % 平台侧是实时的, 没有延迟。platform_tracks 中没有 → 立即删除
    if ~ismember(t2tf_db(i).platform_id, alive_platform_ids)
        delete_mask(i) = true;
        continue;
    end

    % ---- 条件2: 地面航迹超时清理 ----
    % 地面侧有 8s 数据链延迟, 必须用超时而非实时 gr_tracks_db 状态
    % 超过 TIMEOUT 秒未被任何报文触碰 → 空中已无"遗书" → 安全删除
    if (current_time - t2tf_db(i).last_update_time) > TIMEOUT_THRESHOLD
        delete_mask(i) = true;
    end
end

t2tf_db(delete_mask) = [];
```

#### 10.4.5 正确场景验证：同一例子用新逻辑

```
t=48s  find_or_create → entry.last_update_time = 48 (若新建)
       数据链打包 → 20004 在报文中 → arrival_time=56s

t=50s  地面雷达漏检 → miss_count>5 → gr_tracks_db 删除 20004
       
       ✅ 新逻辑: cleanup_t2tf_db 执行
          条件1: platform_id 还在? → 是 → 不删
          条件2: current_time(50) - last_update_time(48) = 2s < 15s → 不删
          → 条目E 保留! 账本完好!

t=56s  报文到达!
       解包 → 20004 的位置/属性
       查 t2tf_db → 条目E 存在! window=[T,T,F], window_ptr=3
       计算马氏距离 → 通过门限 → window=[T,T,T] → sum=3 ≥ M=2
       ✅ 立即确认! 属性缝合成功!
       
       刷新: entry.last_update_time = 56s (最后一次被触碰)

t=64s  下一次数据链发送 → 20004 不在报文中 (gr_tracks_db 已无此航迹)

t=71s  cleanup_t2tf_db:
          current_time(71) - last_update_time(56) = 15s > 15s
          → ★ 超时! 条目E 被安全清理
          
       此时距离地面航迹删除 (t=50s) 已过 21 秒,
       空中所有遗书早已落地, 清理绝对安全。
```

#### 10.4.6 超时阈值分析：为什么是 15 秒

```
最坏情况时间线:
  t₀     地面航迹最后一次被打包 (数据链发送)
  t₀+8s  报文到达载机 → 评估 → last_update_time 刷新
  t₀+8s  地面航迹在 gr_tracks_db 中可能已被删除
  t₀+8s+15s = t₀+23s  超时 → 条目被清理

时间裕度分析:
  - 数据链发送间隔: 8s
  - 传输延迟: 8s
  - 超时: 15s (8s 间隔 + 7s 冗余)
  - 总窗口: 23s (从最后一次打包到清理)
  
  23s 窗口足够容纳:
    ✓ 最后一份报文的 8s 飞行时间
    ✓ 可能的 1 个周期抖动 (报文迟到 8s)
    ✓ 处理延迟余量
```

> **⚠️ 注意**: `cleanup_t2tf_db` 的函数签名改为只接收 `platform_tracks` 和 `current_time`，**不再接收 `gr_tracks_db`**。这是刻意的——防止任何开发者无意中将地面端实时状态用于清理判定。

### 10.5 属性缝合 — Sentinel 覆盖规则

| 平台已有值 | 地面值 | 结果 | 规则 |
|-----------|--------|------|------|
| 有效值 | 有效值 | 平台值保持 | 不覆盖已有有效信息 |
| -1 / '' | 有效值 | 地面值 | 地面补全缺失信息 |
| 有效值 | -1 / '' | 平台值保持 | 地面无新增信息 |
| -1 / '' | -1 / '' | -1 / '' | 双方都无信息 |

> 平台的机载传感器 (IFF/ESM/ADS-B) 通常能提供更高置信度的属性，所以地面值仅在平台缺失时补充。

### 10.6 新局部函数签名

```matlab
function t2tf_db = find_or_create_t2tf_entry(t2tf_db, platform_id, ground_id, current_time)
% 新增 current_time 参数 — 初始化 last_update_time

function [platform_tracks, t2tf_db] = process_t2tf_association(...
    unpacked_tracks, platform_tracks, current_time, t2tf_db)
% 新增 current_time 参数 — 刷新 last_update_time

function t2tf_db = cleanup_t2tf_db(t2tf_db, platform_tracks, current_time)
% ★ 签名变更: 移除 gr_tracks_db 参数 — 地面侧使用超时清理, 不依赖实时状态
```

三个函数各 ~25/85/35 行。

---

## 11. Persistent 状态全景图

Phase B 完成后，`run_system_fusion.m` 将维护 **6 个 persistent 变量**:

| # | 变量名 | 类型 | 用途 | 初始化条件 | 重置条件 |
|---|--------|------|------|-----------|---------|
| 1 | `gr_tracks_db` | struct 数组 | 地面雷达航迹数据库 | `isempty` | `reset_tracks==true` |
| 2 | `gr_next_id` | 整数 | 地面航迹 ID 生成器 | `isempty` | `reset_tracks==true` |
| 3 | `datalink_queue` | struct (环形缓冲) | 数据链延迟队列 | `isempty` | `reset_tracks==true` |
| 4 | `datalink_next_tx` | 标量 | 下次数据链传输时刻 | `isempty` | `reset_tracks==true` |
| 5 | `history_buffer` | struct (环形缓冲) | 平台航迹历史快照 | `isempty` | `reset_tracks==true` |
| 6 | `t2tf_db` | struct 数组 | T2TF 关联假设数据库 | `isempty` | `reset_tracks==true` |

### 重置逻辑

```matlab
if isfield(sim_config, 'reset_tracks') && sim_config.reset_tracks
    gr_tracks_db      = [];
    gr_next_id        = 20000;
    datalink_queue    = [];
    datalink_next_tx  = [];
    history_buffer    = [];
    t2tf_db           = [];
end
```

`sim_config.reset_tracks` 由 `simulation_gui.m` 在首步设为 `true`，后续步设为 `false` (Phase A 已实现)。

---

## 12. 代码变更清单

### 12.1 修改文件

| 文件 | 变更类型 | 变更量 | 说明 |
|------|---------|--------|------|
| `fusion/ground_radar_to_ecef.m` | 修改 | +4 行 | 转发 attributes 字段 |
| `fusion/run_system_fusion.m` | 大幅重写 | +~400 行 | 全部五模块实现 |

### 12.2 不修改文件

| 文件 | 原因 |
|------|------|
| `fusion/run_fusion.m` | 无需修改 — 当前时间从 ground_radar_meas(1).time 提取 |
| `fusion/run_platform_fusion.m` | 同事负责，不触及 |
| `simulation_gui.m` | Phase A 已添加 reset_tracks，Phase B 不需要额外修改 |
| `preprocessing/run_preprocessing.m` | 量测分离逻辑 Phase A 已实现 |

### 12.3 run_system_fusion.m 新结构

```
主函数 (L1-L250):
  ├─ 文件头注释 (更新至 Phase B)
  ├─ persistent 声明 (6 个变量)
  ├─ 常量定义 (新增门限/协方差参数)
  ├─ Step 0: 时间提取 + 初始化/重置
  ├─ Step 1: [Phase A] ECEF 转换 + 站级循环
  ├─ Step 2: [模块四] 存储历史帧
  ├─ Step 3: [模块一] 数据链发送检查
  ├─ Step 4: [模块三] 队列消费循环
  ├─ Step 5: [Phase A] 输出组装 (platform_tracks 已富化 + gr_confirmed)
  └─ Step 6: [模块五] t2tf_db 清理

局部辅助函数:
  ├─ predict_station_tracks         (已有, 修改: 无)
  ├─ associate_station              (已有, 修改: 无)
  ├─ process_station_meas           (已有, 修改: +sensor_attrs)
  ├─ predict_and_age_station        (已有, 修改: 无)
  ├─ pack_datalink_message          (新增, ~50 行)
  ├─ enqueue_packet                 (新增, ~15 行)
  ├─ dequeue_packet                 (新增, ~15 行)
  ├─ store_history_frame            (新增, ~30 行)
  ├─ get_historical_snapshot        (新增, ~30 行)
  ├─ consume_datalink_packet        (新增, ~80 行)
  ├─ find_or_create_t2tf_entry      (新增, ~25 行, +last_update_time)
  ├─ process_t2tf_association       (新增, ~85 行, +last_update_time刷新)
  └─ cleanup_t2tf_db                (新增, ~35 行, 双重标准: 平台即时+地面超时)
```

### 12.4 新增常量

```matlab
% Phase B 新增常量
DATALINK_INTERVAL       = 8.0;    % 数据链发送间隔 (s)
DATALINK_LATENCY        = 8.0;    % 数据链传输延迟 (s)
DATALINK_QUEUE_CAPACITY = 10;     % 环形队列容量
HISTORY_BUFFER_SIZE     = 1500;   % 历史帧缓冲区大小
SIGMA_POS_RECONSTRUCTED = 150;    % 重构位置标准差 (m)
SIGMA_VEL_RECONSTRUCTED = 30;     % 重构速度标准差 (m/s)
T2TF_WINDOW_N           = 3;      % M/N 滑窗 N
T2TF_WINDOW_M           = 2;      % M/N 滑窗 M
GATE_THRESHOLD_T2TF     = 16.27;  % χ²(3) 卡方门限 (复用 Phase A 值)
```

---

## 13. 边界情况与错误处理

### 13.1 仿真启动阶段 (t < 8s)

| 情况 | 处理 |
|------|------|
| datalink_queue 为空 | 跳过消费 |
| history_buffer 帧数不足 | get_historical_snapshot 返回最老可用帧 |
| gr_tracks_db 无确认航迹 | pack_datalink_message 返回 []，不发送 |

### 13.2 空数据场景

| 情况 | 处理 |
|------|------|
| 无地面雷达站配置 | 全程跳过数据链逻辑 |
| ground_radar_meas 为空 | 仅执行模块四 (历史缓冲) + 模块三 (队列消费) |
| platform_tracks 为空 | get_historical_snapshot 返回 [] → 无法关联 → 报文丢弃 |
| 所有航迹均未确认 | 报文为空 → 不发送 |

### 13.3 数值稳定性

| 情况 | 处理 |
|------|------|
| 马氏距离 S 矩阵奇异 | `S \ innovation` 使用反斜杠算子 (MATLAB 自动处理) |
| 协方差非对称 | 所有协方差更新后强制对称化: `(P + P') / 2` |
| 浮点时间比较 | 使用 `>= target - dt/2` 容差比较 |
| 零速度 heading 计算 | `atan2(0, 0)` → 0 (MATLAB 定义) |

### 13.4 边界时间条件

| 情况 | 处理 |
|------|------|
| dt 大于 DATALINK_INTERVAL | 触发检查 `current_time >= next_tx - dt/2` 保证不遗漏 |
| 多个 8s 周期被跳过 | while 循环检查: `while current_time >= next_tx - dt/2` 逐次追赶 |
| 仿真暂停后恢复 | `datalink_next_tx` 保留在 persistent 中，恢复后正确继续 |

### 13.5 t2tf_db 一致性

| 情况 | 处理 |
|------|------|
| 平台航迹 ID 重复 (理论上不应发生) | 取第一个匹配 |
| 地面航迹被删除后重分配同 ID | cleanup_t2tf_db 已删除旧条目 → 新条目独立创建 |
| 同一 (platform_id, ground_id) 多次创建 | find_or_create 先查找再创建 |

### 13.6 数据链队列溢出

| 情况 | 处理 |
|------|------|
| 队列满 (count == 10) | 丢弃最旧报文 + warning |
| 队列中报文 arrival_time 乱序 (不应发生) | 使用简单的 FIFO 出队 (不按 arrival_time 排序) |

> 队列溢出理论上不应发生: 8s 间隔发送, 8s 延迟, 稳态时队列深度 = 1 (一个报文在飞行)。容量 10 = 80s 缓冲。

---

## 14. 验证策略

### 14.1 单元级验证 (代码审查)

| 检查项 | 方法 |
|--------|------|
| 12 字段协议完整性 | 逐字段核对 pack_datalink_message 输出 |
| 坐标转换正反一致性 | ECEF→WGS84→ECEF 往返精度 < 1mm |
| 协方差矩阵对称性 | 断言 `all(all(abs(P - P') < 1e-10))` |
| Sentinel 值不泄漏 | 断言地面值 ≠ -1 时不会错误覆盖已有有效值 |
| persistent 重置 | 首步 reset_tracks=true 后所有 6 个 persistent 变量均已初始化 |

### 14.2 集成级验证 (仿真运行)

| 场景 | 预期行为 |
|------|---------|
| 15s 仿真 (t=0→15) | t=8 首次发送，t=16 首次消费 (若仿真够长) |
| 60s 仿真 | 7 次发送 (8,16,24,32,40,48,56)，6 次消费 (16,24,32,40,48,56) |
| 地面航迹首次确认 (hit_count≥3) | 下一次 8s 周期被打包 |
| 连续 3 次马氏距离通过 | M=2/3 → 属性缝合触发 |
| 地面航迹被删除 | t2tf_db 中对应条目同步删除 |
| 平台航迹消亡 | t2tf_db 中对应条目同步删除 |

### 14.3 回归验证

| Phase A 功能 | 验证 |
|-------------|------|
| 地面雷达跟踪 (EKF) | 航迹数量与 Phase A 一致 |
| 站级隔离 | GR1/GR2 航迹不混 |
| 输出格式兼容 | system_tracks 字段与 Phase A 定义一致 |

### 14.4 推荐的调试输出

在开发阶段可在关键路径添加 `fprintf` 日志:
```matlab
% 数据链触发
fprintf('[T2TF] t=%.2f 数据链发送: %d 条地面航迹\n', current_time, n_packed);

% 数据链消费
fprintf('[T2TF] t=%.2f 收到报文 (采样时间=%.2f, 延迟=%.2fs)\n', ...
    current_time, packet.sample_time, current_time - packet.sample_time);

% 关联确认
fprintf('[T2TF] 确认关联: 平台ID=%d ↔ 地面ID=%d\n', platform_id, ground_id);
```

---

## 附录 A: 关键设计决策汇总

| # | 决策 | 理由 |
|---|------|------|
| 1 | 时间从量测提取，不修改 sim_config 接口 | 保持接口纯洁性 |
| 2 | 空 payload 跳过不发送 | 节省数据链带宽 |
| 3 | 3D 位置马氏距离 (非 6D) | 8s 延迟后速度维不可靠 |
| 4 | 属性缝合不做 CI 运动学融合 | 避免旧坐标"拖拽"当前航迹 (Rubber-banding) |
| 5 | 静态协方差 150²/30² | 甲方协议无协方差 → 经验重构 |
| 6 | M/N=2/3 布尔滑窗 | 抗单帧误关联，稀疏数据环境下鲁棒 |
| 7 | t2tf_db 双重标准清理 (平台即时+地面超时) | 防止"遗书"报文到达前账本被销毁 + 防止内存泄漏 |
| 8 | 环形队列容量 10 | 80s 缓冲窗口，仅防抖动 |
| 9 | 历史缓冲区 1500 帧 | 30s 窗口，3.75× 安全裕度 |
| 10 | Sentinel -1 表示未知属性 | 不做推断，模拟真实信息不对称 |

---

## 附录 B: 函数调用关系图

```
run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
│
├─ ground_radar_to_ecef(ground_radar_meas, sim_config)
│   └─ [修改] +attributes 转发
│
├─ process_station_meas(...)                    [Phase A, 修改: +sensor_attrs]
│   ├─ predict_station_tracks(...)
│   ├─ associate_station(...)
│   └─ (EKF update + track management)
│
├─ store_history_frame(history_buffer, platform_tracks, t)  [模块四, 新增]
│
├─ pack_datalink_message(gr_tracks_db, t, HIT_CONFIRM, sim_config)  [模块一, 新增]
│   ├─ ecef_to_wgs84(x, y, z)                  [坐标转换]
│   └─ (speed/heading/pitch 计算)
│
├─ enqueue_packet(datalink_queue, packet)       [模块二, 新增]
│
├─ dequeue_packet(datalink_queue)               [模块二, 新增]
│
├─ consume_datalink_packet(packet, platform_tracks, ...)  [模块三+五, 新增]
│   ├─ get_historical_snapshot(history_buffer, sample_time)  [模块四]
│   ├─ wgs84_to_ecef(lat, lon, alt)            [坐标转换]
│   └─ process_t2tf_association(unpacked, platform_tracks, t2tf_db)  [模块五]
│       └─ find_or_create_t2tf_entry(t2tf_db, p_id, g_id)
│
├─ cleanup_t2tf_db(t2tf_db, platform_tracks, current_time)  [模块五, 新增]
│   ★ 双重标准: 平台即时删除 + 地面15s超时 (不依赖 gr_tracks_db)
│
└─ (输出组装: platform_tracks(富化) + gr_confirmed)
```

---

> **报告结束** — 所有设计细节已经就绪，等待确认后开始编码实现。
