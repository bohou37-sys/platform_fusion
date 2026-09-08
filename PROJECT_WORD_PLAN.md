# 空域仿真与多传感器融合追踪项目方案

> 用途：面向其他模块开发者的接口、结构体、数据流和模块链接说明。本文档是后续转 PDF/Word 的主文档。  
> 当前依据：`D:\track` 代码现状。  
> 更新日期：2026-07-01。

---

## 目录

1. [项目总体架构](#1-项目总体架构)
2. [术语与函数名中文解释](#2-术语与函数名中文解释)
3. [主数据流](#3-主数据流)
4. [时间戳、数据率与可复现性](#4-时间戳数据率与可复现性)
5. [核心结构体](#5-核心结构体)
6. [各传感器量测结构体](#6-各传感器量测结构体)
7. [各模块输入输出](#7-各模块输入输出)
8. [模块链接关系表](#8-模块链接关系表)
9. [当前实现状态与后续建议](#9-当前实现状态与后续建议)
10. [样例数据与 PDF 转换](#10-样例数据与-pdf-转换)

---

## 1. 项目总体架构

本项目是 MATLAB 空域仿真与多传感器融合追踪系统。系统从仿真真值出发，生成本机多传感器量测和地面雷达站量测，再进入预处理、平台内融合、体系级融合、目标识别、威胁评估和结果评估。

当前体系级外部信息源只有 **地面雷达站/地面雷达数据链**。代码和流程中不再保留“外部协作平台/协作机载平台”分支。

```mermaid
flowchart TB
    A["第1层：真相层<br/>实体建模、运动模型、真值轨迹"]
    B["第2层：传感器层<br/>本机6类传感器 + 地面雷达站"]
    C["第3层：预处理层<br/>时间同步、坐标转换、格式统一、误差校正"]
    D["第4层：融合层<br/>平台内融合、体系级融合、目标识别、威胁评估"]
    E["第5层：评估/可视化层<br/>动画、RMSE、样例导出"]

    A --> B --> C --> D --> E
```

### 坐标与单位约定

| 项 | 约定 |
|---|---|
| 内部统一坐标 | WGS-84 / ECEF |
| GUI显示坐标 | ENU |
| 局部相对坐标 | NED |
| 距离 | m |
| 速度 | m/s |
| 角度 | 代码中必须注明 deg/rad |
| 时间 | s |
| 频率/数据率 | Hz |

---

## 2. 术语与函数名中文解释

### 2.1 核心结构体中文解释

| 结构体名 | 中文含义 | 一句话说明 |
|---|---|---|
| `sim_config` | 仿真配置 | 步长、总时长、参考点、随机种子、地面雷达站等全局参数 |
| `ownship` | 本机实体 | 本机初始位置、速度、姿态、传感器清单和运动模型 |
| `target(i)` | 第 i 个目标实体 | 目标初始位置、速度、RCS、类型、敌我属性和应答/辐射特征 |
| `ground_truth` | 真值数据 | 本机和全部目标在全时域的真实轨迹 |
| `ownship_state` | 本机当前状态 | 单个仿真步内本机位置、速度、姿态、时间和步号 |
| `sensor_meas` | 单传感器单步量测 | 一个传感器在当前步的输出，含 `updated`、`time`、`detections` |
| `detections(d)` | 单个探测项 | `sensor_meas` 中第 d 个目标探测量测 |
| `all_sensor_meas` | 单步全部量测集合 | 当前步本机传感器量测和地面雷达量测的集合数组 |
| `ground_radar_meas` | 地面雷达量测 | 每个元素对应一个地面雷达站的当前步输出 |
| `preprocessed` | 预处理输出 | 按来源分流、并预留时间同步/坐标转换后的量测集合 |
| `platform_tracks` | 平台内融合航迹 | 本机机载传感器内部关联和融合后的航迹 |
| `system_tracks` | 体系级融合航迹 | `platform_tracks` 与地面雷达信息融合后的最终航迹 |
| `identity` | 目标识别结果 | 与 `system_tracks` 对应的类型、敌我属性、置信度等识别结果 |
| `threat` | 威胁评估结果 | 基于航迹和识别结果计算的威胁等级、告警和几何因子 |
| `results` | 仿真结果汇总 | 每步量测、融合航迹、识别结果和威胁结果历史 |

### 2.2 主要函数中文解释

| 函数名 | 中文解释 |
|---|---|
| `simulation_gui` | GUI 主入口，也是当前主流程入口 |
| `default_sim_config` | 生成默认仿真配置 |
| `sensor_params` | 生成默认传感器参数，是传感器参数单一可信源 |
| `scenario_random_airspace` | 默认随机空域场景生成函数 |
| `create_ownship` / `create_target` | 创建本机 / 目标实体结构体 |
| `run_ground_truth` | 生成本机和目标真值轨迹 |
| `run_sensor_models` | 调度本机6类传感器模型 |
| `run_ground_radar_models` | 调度地面雷达站模型 |
| `sensor_update_due` | 按传感器数据率判断当前步是否更新 |
| `run_preprocessing` | 预处理主函数，当前主要做来源分流 |
| `run_fusion` | 融合层总调度：平台内融合、体系级融合、识别、威胁评估 |
| `run_platform_fusion` | 平台内融合接口 |
| `run_system_fusion` | 体系级融合接口：本机平台航迹 + 地面雷达量测 |
| `run_identification` | 目标综合识别 |
| `run_threat_assessment` | 威胁评估，输入依赖 `identity` |
| `compute_fusion_metrics` | 融合结果 RMSE 等指标评估 |

---

## 3. 主数据流

### 3.1 主数据流流程图

关键原则：

1. 外部协作平台已移除。体系级融合的外部数据链信息源就是地面雷达站。
2. 本机各传感器量测会在单步内汇总为 `all_sensor_meas`，便于统一预处理和记录；但这不是“跨传感器原始量测数值融合”。真正融合发生在关联/滤波/航迹管理之后。
3. 本机传感器先做内部航迹关联，再做平台内融合，生成 `platform_tracks`。
4. `platform_tracks` 再与地面雷达量测进入体系级融合，生成 `system_tracks`。
5. 融合结果先生成航迹，再基于航迹做目标识别，再基于识别结果做威胁评估。

```mermaid
flowchart TD
    A["GUI / 配置文件<br/>参数、目标、本机、传感器、地面雷达站"] --> B["sim_config / ownship / targets / sensor_config"]
    B --> C["run_ground_truth()"]
    C --> D["ground_truth<br/>本机轨迹 + 目标轨迹 + 目标属性"]

    D --> E{"仿真循环<br/>k = 1 : n_steps"}
    E --> F["构造 ownship_state(k)<br/>含 time / step"]

    D --> G["run_sensor_models()<br/>本机传感器<br/>radar/eoir/esm/iff/adsb/tcas"]
    F --> G
    G --> H["onboard_meas<br/>本机各传感器量测"]

    D --> I["run_ground_radar_models()<br/>地面雷达站/地面数据链"]
    I --> J["ground_radar_meas"]

    H --> K["all_sensor_meas = [onboard_meas, ground_radar_meas]<br/>单步量测集合/记录集合"]
    J --> K

    K --> L["run_preprocessing()<br/>按来源分流，预留时间同步/坐标转换/格式统一"]
    L --> M["preprocessed.onboard_meas"]
    L --> N["preprocessed.ground_radar_meas"]

    M --> O["平台内数据关联<br/>data_association：量测-航迹关联"]
    O --> P["run_platform_fusion()<br/>平台内融合：状态估计 + 航迹管理"]
    P --> Q["platform_tracks"]

    Q --> R["run_system_fusion()<br/>体系级融合：本机航迹 + 地面雷达"]
    N --> R
    R --> S["system_tracks<br/>即对外 tracks"]

    S --> T["run_identification()<br/>基于航迹和属性做目标识别"]
    T --> U["identity"]

    S --> V["run_threat_assessment()<br/>基于航迹 + identity 做威胁评估"]
    U --> V
    V --> W["threat"]

    S --> X["results.fusion_tracks_history{k}"]
    U --> Y["results.fusion_identity_history{k}"]
    W --> Z["results.fusion_threat_history{k}"]
```

### 3.2 单步调用链

```mermaid
sequenceDiagram
    participant GUI as simulation_gui
    participant SM as run_sensor_models
    participant GR as run_ground_radar_models
    participant PRE as run_preprocessing
    participant FUS as run_fusion
    participant PF as run_platform_fusion
    participant SF as run_system_fusion
    participant ID as run_identification
    participant TH as run_threat_assessment

    loop 每个仿真步 k
        GUI->>SM: ground_truth, ownship_state, sensor_config, t, k
        SM-->>GUI: onboard_meas
        GUI->>GR: ground_truth, sim_config, t, k
        GR-->>GUI: ground_radar_meas
        GUI->>PRE: [onboard_meas, ground_radar_meas], ownship_state, sim_config
        PRE-->>GUI: preprocessed
        GUI->>FUS: preprocessed, sim_config
        FUS->>PF: onboard_meas, ownship_state, sim_config
        PF-->>FUS: platform_tracks
        FUS->>SF: platform_tracks, ground_radar_meas, sim_config
        SF-->>FUS: system_tracks
        FUS->>ID: system_tracks, preprocessed, sim_config
        ID-->>FUS: identity
        FUS->>TH: system_tracks, identity, ownship_state, sim_config
        TH-->>FUS: threat
        FUS-->>GUI: tracks, identity, threat
    end
```

---

## 4. 时间戳、数据率与可复现性

### 4.0 真值是否传给其他模块

需要区分两类用途：

| 用途 | 是否可以使用真值 | 当前数据位置 | 说明 |
|---|---:|---|---|
| 传感器仿真 | 可以 | `run_sensor_models(ground_truth, ...)`、`run_ground_radar_models(ground_truth, ...)` | 传感器层用真值生成带噪量测，这是仿真器内部职责 |
| 融合/识别/威胁算法正式输入 | 不应该 | `ground_truth_ref` 仍可能随调试结构透传，但平台融合不读取 | 正式算法不能用真值，否则误差评估失效 |
| 调试占位 | 临时可以 | `sim_config.ground_truth_ref`、`preprocessed.ground_truth_ref` | 仅保留兼容调试字段；`run_platform_fusion` 已移除真值加噪航迹分支 |
| 误差分析/评估 | 应该使用 | `results.ground_truth`、`compute_fusion_metrics(ground_truth, ...)`、样例数据 `sample.ground_truth` | 仅供评估模块和下游开发者离线计算误差 |

因此，真实坐标数据和目标类别会作为**评估真值**随仿真结果和样例数据分发，但不应作为融合、识别、威胁评估算法的业务输入。建议下游模块按以下方式使用：

```matlab
% 算法输入：只能使用量测、航迹和配置
sensor_meas_history
ground_radar_meas_history
tracks / identity / threat

% 评估输入：单独使用真值
ground_truth.target_pos_ecef
ground_truth.target_vel_ecef
ground_truth.target_info.type_code
ground_truth.target_info.affiliation
```

### 4.1 时间戳在哪里体现

| 结构体 | 时间字段 | 说明 |
|---|---|---|
| `sensor_meas` | `.time` | 该传感器本步输出对应的仿真时刻 |
| `ownship_state` | `.time`, `.step` | 当前仿真时刻和步号 |
| `preprocessed` | `.time`, `.step` | 透传自 `ownship_state` |
| `platform_tracks(i)` | `.time` | 平台内航迹最近更新时间 |
| `system_tracks(i)` | `.time` | 体系级航迹最近更新时间 |
| `ground_truth` | `.timestamps` | 全时域时间戳数组 |

当前代码已经在各传感器模型中输出 `sensor_meas.time`，并在 `run_sensor_models` / `run_ground_radar_models` 的预声明结构体中保留该字段。

### 4.2 不同传感器数据率与 `updated` 标志

不同传感器数据率不同。默认 `sim_config.dt = 0.02s`，对应 50Hz 基础仿真时钟，能够表达当前最快的光电告警 `eoir = 48Hz`。

每个 `sensor_meas` 都包含：

```matlab
sensor_meas.time = t;              % 当前仿真时刻，单位 s
sensor_meas.updated = true/false;  % true=本步该传感器采样；false=本步未到采样时刻
sensor_meas.n_detections = N;      % updated=true 时表示本次采样检测数
sensor_meas.detections = struct;   % 检测明细
```

每个 `detections(d)` 还携带 `local_track_id`（传感器本地批号）。它是各传感器完成内部起批后的业务输入，不是评估真值：每个传感器在首次检测到目标时分配下一个本地批号，后续即使漏测、停更或目标重新出现，仍保持同一批号；不同传感器拥有独立编号空间，数值由各自首次发现顺序决定，因此可以不同。例如某目标可被上报为 `radar=1/eoir=9/esm=22/iff=3/adsb=1/tcas=11`。传感器本步未更新或未检测到目标时不产生该项。预处理层原样透传，平台融合量测适配器将其写入原生量测 `trackId`，仅在对应传感器内部的跨帧连续性关联中使用；跨传感器融合仍以量测几何、协方差和属性为准。

`updated` 的意义：

| `updated` | `n_detections` | 含义 |
|---:|---:|---|
| `false` | 0 | 本步未采样，不代表传感器“看到0个目标” |
| `true` | 0 | 本步采样了，但没有检测到目标 |
| `true` | `>0` | 本步采样并检测到目标 |

采样调度由 `sensor_models/sensor_update_due.m` 实现，按采样计数跨越判断：

```matlab
prev_sample_count = floor((k - 1) * data_rate * dt);
curr_sample_count = floor(k * data_rate * dt);
due = (curr_sample_count > prev_sample_count);
```

这种写法能在 `data_rate` 不是基础时钟整数因子时保持长期平均数据率正确。例如 `dt=0.02s` 时，48Hz 光电告警在 15s 中更新 720 次，12Hz 雷达更新 180 次。

### 4.3 预处理是否需要时间戳对齐和插值

需要。正式预处理层应当使用 `sensor_meas.time`、`sensor_meas.updated` 和每类传感器历史缓存，完成以下处理：

| 预处理任务 | 是否需要时间戳 | 当前代码状态 |
|---|---:|---|
| 判断本步是否有新量测 | 需要 `updated` | 已具备标志 |
| 将异步量测对齐到融合时刻 | 需要 `.time` | `time_sync.m` 目前是占位 |
| 低速率传感器保持上一帧或外推 | 需要历史缓存 | 主流程目前只传当前步，尚未实现缓存 |
| 跨传感器量测统一成标准格式 | 需要 `.time` 保留原始时刻 | `data_format_unify.m` 是占位 |
| 基于历史做插值/外推 | 需要历史序列 | 尚未实现 |

也就是说：当前代码已经把时间戳和 `updated` 标志放进数据结构，但 `run_preprocessing.m` 当前主要做“来源分流”，尚未真正做异步对齐、插值或外推。后续如果要实现真实关联/融合，应将 `results.sensor_meas_history` 或一个预处理层缓存传入/维护起来。

### 4.4 同一种子生成的数据是否相同

在同一代码版本、同一 MATLAB 随机数实现、同一调用顺序下，相同 `rng(seed)` 可以生成相同场景。当前 GUI 的随机场景生成已经在目标集合生成之前调用 `rng(seed)`，因此目标集合本身也受种子控制。

正式对外分发时仍建议以导出的 `.mat` / `.json` 文件为准，而不是只告诉其他开发者一个种子。原因是不同代码版本、不同调用顺序或额外 `rand/randn` 调用都会破坏“同种子同数据”的前提。

---

## 5. 核心结构体

### 5.1 `sim_config`

```matlab
sim_config.dt              % 仿真步长，当前默认 0.02s
sim_config.t_total         % 总仿真时长
sim_config.n_steps         % 总步数
sim_config.rng_seed        % 随机种子
sim_config.ref_lla         % 参考点 [lat, lon, alt]
sim_config.ground_radars   % 地面雷达站配置数组
sim_config.scenario        % 随机场景配置
sim_config.ground_truth_ref % 占位调试用真值引用，正式算法不应依赖
```

### 5.2 `ownship_state`

```matlab
ownship_state.pos_ecef   % [1x3] ECEF位置，m
ownship_state.pos_lla    % [1x3] 经纬高，[deg, deg, m]
ownship_state.vel_ecef   % [1x3] ECEF速度，m/s
ownship_state.attitude   % [1x3] roll/pitch/yaw，rad
ownship_state.sensors    % 本机启用传感器列表
ownship_state.time       % 当前时间，s
ownship_state.step       % 当前步号
```

### 5.3 `ground_truth`

```matlab
ground_truth.n_targets
ground_truth.timestamps
ground_truth.ownship_traj.pos_ecef
ground_truth.ownship_traj.pos_lla
ground_truth.ownship_traj.vel_ecef
ground_truth.target_traj(i).pos_ecef
ground_truth.target_traj(i).pos_lla
ground_truth.target_traj(i).vel_ecef
ground_truth.target_info(i).id
ground_truth.target_info(i).type_code
ground_truth.target_info(i).affiliation
ground_truth.target_info(i).model_name
ground_truth.target_info(i).rcs
```

### 5.4 `preprocessed`

```matlab
preprocessed.onboard_meas       % 本机传感器量测
preprocessed.ground_radar_meas  % 地面雷达量测
preprocessed.ownship_state      % 当前本机状态
preprocessed.sim_config         % 仿真配置引用
preprocessed.time               % 当前仿真时刻
preprocessed.step               % 当前步号
preprocessed.ground_truth_ref   % 占位调试用，正式算法不应依赖
```

---

## 6. 各传感器量测结构体

### 6.1 统一外壳 `sensor_meas`

所有传感器输出统一采用：

```matlab
sensor_meas.sensor_id
sensor_meas.source_uid
sensor_meas.sensor_type
sensor_meas.time
sensor_meas.updated
sensor_meas.n_detections
sensor_meas.detections
sensor_meas.status
```

`sensor_id` 不是跨来源的全局唯一编号：机载雷达 `sensor_id=1` 表示机载雷达实例1，
地面雷达 `sensor_id=1` 表示地面站1。跨模块传递、日志索引和关联诊断必须使用
`source_uid`，或至少使用复合键 `sensor_type + sensor_id`，不能只使用 `sensor_id`。

| 字段 | 含义 | 示例 |
|---|---|---|
| `sensor_id` | 类型/来源域内编号；对 `ground_radar` 必须等于站号，用于匹配站点配置 | `1` |
| `source_uid` | 跨来源全局唯一、稳定的量测源标识 | `onboard_radar_1`、`ground_radar_1` |
| `sensor_type` | 传感器类别和来源域 | `radar`、`ground_radar` |

`source_uid` 为新增兼容字段，不替代既有 `sensor_id`。现有算法仍可按
`sensor_type + sensor_id` 工作；地面雷达的 `sensor_id` 不得为了全局去重而改号。

每个检测项统一采用：

```matlab
detections(d).target_id_true  % 仿真真值目标ID，仅离线评估使用
detections(d).local_track_id  % 传感器本地批号，正式平台融合输入
detections(d).meas_type       % 量测类型
detections(d).meas_value      % 量测向量
detections(d).meas_cov        % 量测协方差
detections(d).attributes      % 传感器相关附加属性
```

### 6.2 传感器量测总表

| 传感器 | `sensor_type` | `meas_type` | `meas_value` | `meas_cov` | 附加属性 | 主要用途 |
|---|---|---|---|---|---|---|
| 多功能雷达 | `radar` | `range_az_el_rdot` | `[range, az, el, rdot]`，az/el为rad | `4x4` | `rcs_meas` | 主定位和测速 |
| 光电告警 | `eoir` | `az_el` | `[az, el]`，rad | `2x2` | `target_type_hint` | 被动角度辅助 |
| 雷达告警 | `esm` | `az_emitter` | `az` (标量, rad, **仅方位**) | `1x1` | `emitter_type, freq, pri, pw, affiliation, confidence` | 被动测向和辐射源识别 |
| ADI/IFF字段 | `iff` | `adi_pos` | `[lat, lon, alt]` (deg, deg, m, **仅位置**) | `3x3` (换算为ENU米制) | `target_status` | 协同位置上报, 不上报敌我/类型/型号 |
| ADS-B(in) | `adsb` | `pos_vel_alt` | `[lat, lon, alt, vn, ve, vd]` | `6x6` | `icao, callsign, type_code` | 协同目标精确位置 |
| TCAS | `tcas` | `range_alt_bearing` | `[range, alt_diff, bearing]` | `3x3` | `threat_level` | 防撞相对位置 |
| 地面雷达站 | `ground_radar` | `range_az_el_rdot` | `[range, az, el, rdot]`，rad | `4x4` | `rcs_meas, target_type_code` | 体系级外部数据链来源 |

---

## 7. 各模块输入输出

### 7.1 `run_sensor_models`

函数：

```matlab
all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t, k)
```

| 输入 | 类型 | 说明 |
|---|---|---|
| `ground_truth` | struct | 真值轨迹和目标属性 |
| `ownship_state` | struct | 当前本机状态，含 `.time/.step/.sensors` |
| `sensor_config` | struct | 传感器参数，来自 `sensor_params()` |
| `t` | scalar | 当前仿真时刻，s |
| `k` | integer | 当前步号 |

| 输出 | 类型 | 说明 |
|---|---|---|
| `all_sensor_meas` | struct数组 | 本机启用传感器的 `sensor_meas` 数组 |

### 7.2 `run_ground_radar_models`

```matlab
ground_meas = run_ground_radar_models(ground_truth, sim_config, t, k)
```

| 输入 | 类型 | 说明 |
|---|---|---|
| `ground_truth` | struct | 真值轨迹 |
| `sim_config` | struct | 必须含 `.ground_radars` |
| `t` | scalar | 当前时刻 |
| `k` | integer | 当前步号 |

| 输出 | 类型 | 说明 |
|---|---|---|
| `ground_meas` | struct数组 | 每个元素对应一个地面雷达站的 `sensor_meas` |

### 7.3 `run_preprocessing`

```matlab
preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config)
```

| 输入 | 类型 | 说明 |
|---|---|---|
| `all_sensor_meas` | struct数组 | 本机传感器和地面雷达量测集合 |
| `ownship_state` | struct | 当前本机状态 |
| `sim_config` | struct | 仿真配置 |

| 输出字段 | 说明 |
|---|---|
| `preprocessed.onboard_meas` | `sensor_type ~= 'ground_radar'` 的本机传感器量测 |
| `preprocessed.ground_radar_meas` | `sensor_type == 'ground_radar'` 的地面雷达量测 |
| `preprocessed.time/.step` | 当前融合时刻和步号 |
| `preprocessed.ownship_state` | 当前本机状态 |

当前实现是分流和透传；正式实现应在这里接入 `time_sync`、`coordinate_transform`、`data_format_unify`、`error_correction`。

### 7.4 `run_fusion`

```matlab
[tracks, identity, threat] = run_fusion(preprocessed, sim_config)
```

内部顺序：

```mermaid
flowchart TD
    A["preprocessed"] --> B["提取 onboard_meas"]
    A --> C["提取 ground_radar_meas"]
    A --> D["提取 ownship_state"]
    B --> E["run_platform_fusion()"]
    D --> E
    E --> F["platform_tracks"]
    F --> G["run_system_fusion()"]
    C --> G
    G --> H["system_tracks"]
    H --> I["run_identification()"]
    I --> J["identity"]
    H --> K["run_threat_assessment()"]
    J --> K
    K --> L["threat"]
    H --> M["tracks = system_tracks"]
```

### 7.5 `run_platform_fusion`

```matlab
platform_tracks = run_platform_fusion(onboard_meas, ownship_state, sim_config)
```

| 输入 | 类型 | 说明 |
|---|---|---|
| `onboard_meas` | struct数组 | 本机6类传感器量测；每个检测项必须含稳定的 `local_track_id` |
| `ownship_state` | struct | 本机当前状态 |
| `sim_config` | struct | 仿真配置 |

| 输出字段 | 说明 |
|---|---|
| `platform_tracks(i).id` | 航迹ID |
| `.target_id_true` | 仿真真值目标ID，仅由关联完成后的诊断映射回填，不参与融合决策；未知为0 |
| `.time` | 航迹更新时间 |
| `.pos_ecef/.vel_ecef` | ECEF状态 |
| `.cov` | 6x6协方差 |
| `.status` | `tentative/confirmed/coasting` |
| `.source` | 来源标记 |
| `.sensor_attrs` | ADS-B/ADI/ESM等属性汇总 |

当前实现已接入 `platform_fusion/` 在线原生量测融合链：跨帧维护独立会话，六类机载传感器保留各自 `z/R` 维度执行 MDA 关联、批量 EKF 更新、低维量测缓存及航迹起始/确认/滑行/删除。接口会主动排除 `ground_radar`，且不读取 `ground_truth_ref`。`local_track_id` 会被适配为原生量测 `trackId`，供同一传感器内的跨帧连续性约束使用；不同传感器的同值批号不表示同一目标。`sensor_attrs` 保存雷达、EOIR、ESM、ADI、TCAS、ADS-B 的已关联报告属性。`target_id_true` 在融合完成后由 `rawTruthId → assignedTrackId` 累计投票得到，只用于仿真评估和显示。

### 7.6 `run_system_fusion`

```matlab
[system_tracks, raw_gr_tracks, fusion_diagnostics] = ...
    run_system_fusion(platform_tracks, ground_radar_meas, sim_config)
```

第三输出为可选只读诊断；现有`run_fusion.m`继续只接收前两个输出即可，不需要
为本次体系级融合迁移修改总融合调度接口。

| 输入 | 类型 | 说明 |
|---|---|---|
| `platform_tracks` | struct数组 | 本机平台内融合航迹 |
| `ground_radar_meas` | struct数组 | 地面雷达站量测，来自 `preprocessed.ground_radar_meas` |
| `sim_config` | struct | 仿真配置，含地面雷达站位置和参数 |

| 输出 | 说明 |
|---|---|
| `system_tracks(i).id` | 体系航迹ID (≥20000为盲区地面航迹) |
| `.time` | 更新时间 (盲区航迹经盲推外推对齐当前时刻) |
| `.pos_ecef/.vel_ecef` | ECEF状态 (盲区航迹经盲推外推补偿) |
| `.cov` | 协方差 (盲区航迹透传报文重构协方差) |
| `.status` | 航迹状态 |
| `.source` | 平台目标保持平台级主来源；盲区唯一航迹使用`ground_datalink_fusion` |
| `.contributing_sources` | 平台来源与当前有效的逐站数据链来源列表 |
| `.sensor_attrs` | 平台目标保持平台级原值；盲区目标保持类型稳定空模板 |
| `.sensor_batch_bindings` | 六字段绑定：机载1～6号透传平台输入；地面7号起保存对应站的数据链航迹批号；平台输出的`platform_fusion_batch_id`等于所属平台ID，独立盲区输出为0 |
| `.datalink_attribute_reports` | 各雷达站数据链原始属性逐项列举，不投票、不平均、不相互补值 |
| `raw_gr_tracks` | 各站确认航迹的只读展平诊断视图；`.id`必须与`.station_id`共同解释，严禁参与实时态势拼接 |
| `fusion_diagnostics` | 可选轻量诊断，包含逐站链路、平台/盲区账本、盲区航迹、接管和投影摘要 |

体系级关联融合当前采用以下正式流水线：

1. 各雷达站固定按原始量测`target_id_true`确定本站归属，沿用CV预测与KF更新，并分别从`station_track_id=1`起批；真值用途在站级生成边界终止；
2. 各站默认每1 s独立打包、独立序号、独立配置时延和独立可扩容队列；
3. 数据链成员用`(station_id, station_track_id)`复合键与平台历史进行6维关联，
   同站保持一对一，不同站允许多对一确认同一平台目标；
4. 未与平台确认的成员进入盲区冻结预测、分站关联和跨站完整一致性聚类，
   形成唯一`blind_track_id>=20000`；
5. 盲区状态暂不执行CI或跨站平均，只发布带滞回的最佳数据链来源状态；
6. 相同复合成员在平台账本和盲区账本中同时确认后，执行平台—盲区接管；
   盲区内部影子航迹不删除，支持消失后恢复原盲区ID；
7. 全部到期报文结算后统一重建平台地面贡献和唯一盲区输出。

`run_system_fusion.m`仍位于`fusion`根目录。为保持目录清晰，本次新增的生产
功能函数统一放在`fusion/system_fusion/`。项目入口使用`genpath`自动加入该
子目录。体系融合内部30 s平台历史只保存
`id/time/pos_ecef/vel_ecef/cov/target_id_true`六个关联必需字段；实时输入和
实时输出中的`sensor_batch_bindings`不受该历史压缩影响。

当前架构仍为T2TA纯关联模式：地面数据链不改写平台目标的
`pos_ecef/vel_ecef/cov/source/sensor_attrs`。`run_fusion.m`只额外保存体系输出
所需的轻量1 Hz空间诊断快照；GUI紧凑历史、回放、平台级融合、综合识别、
威胁评估及既有内存诊断机制均保持远程最新版行为。

### 7.7 `run_identification`

```matlab
identity = run_identification(system_tracks, preprocessed, sim_config)
```

| 输入 | 类型 | 说明 |
|---|---|---|
| `system_tracks` | struct数组 | 体系级融合航迹 |
| `preprocessed` | struct | 可访问本机/地面雷达量测属性 |
| `sim_config` | struct | 仿真配置 |

输出：

```matlab
identity(i).id
identity(i).affil
identity(i).type_code
identity(i).label
identity(i).model_name
identity(i).conf
identity(i).source
```

### 7.8 `run_threat_assessment`

```matlab
threat = run_threat_assessment(system_tracks, identity, ownship_state, sim_config)
```

`identity` 是威胁评估的前置输入，威胁评估不能和识别并行。

输出：

```matlab
threat(i).id
threat(i).level
threat(i).score
threat(i).tau_s
threat(i).alert
threat(i).factors
threat(i).range_m
threat(i).speed_ms
threat(i).closing_rate
```

---

## 8. 模块链接关系表

### 8.1 主链路模块表

| 序号 | 模块 | 文件/函数 | 输入 | 输出 | 下游 |
|---:|---|---|---|---|---|
| 1 | GUI入口 | `simulation_gui.m` | 用户配置 | `sim_config/ownship/targets` | 全流程 |
| 2 | 真值层 | `run_ground_truth.m` | `ownship, targets, sim_config` | `ground_truth` | 传感器层 |
| 3 | 本机传感器层 | `run_sensor_models.m` | `ground_truth, ownship_state, sensor_config, t, k` | `onboard_meas` | 预处理 |
| 4 | 地面雷达层 | `run_ground_radar_models.m` | `ground_truth, sim_config, t, k` | `ground_radar_meas` | 预处理/体系级融合 |
| 5 | 单步量测集合 | `simulation_gui.m` | `onboard_meas, ground_radar_meas` | `all_sensor_meas` | 预处理/结果记录 |
| 6 | 预处理层 | `run_preprocessing.m` | `all_sensor_meas, ownship_state, sim_config` | `preprocessed` | 融合层 |
| 7 | 平台内融合 | `run_platform_fusion.m` | `onboard_meas, ownship_state, sim_config` | `platform_tracks` | 体系级融合 |
| 8 | 体系级融合 | `run_system_fusion.m` | `platform_tracks, ground_radar_meas, sim_config` | `system_tracks` | 识别 |
| 9 | 目标识别 | `run_identification.m` | `system_tracks, preprocessed, sim_config` | `identity` | 威胁评估 |
| 10 | 威胁评估 | `run_threat_assessment.m` | `system_tracks, identity, ownship_state, sim_config` | `threat` | 结果记录 |
| 11 | 评估 | `compute_fusion_metrics.m` | `results, ground_truth` | RMSE等指标 | GUI显示 |

### 8.2 传感器到融合职责表

| 来源 | 参与平台内融合 | 参与体系级融合 | 参与识别 | 说明 |
|---|---:|---:|---:|---|
| 雷达 `radar` | 是 | 间接 | 间接 | 先进入平台内融合，生成 `platform_tracks` |
| 光电 `eoir` | 是 | 间接 | 辅助 | 被动角度信息 |
| 雷达告警 `esm` | 是 | 间接 | 是 | 辐射源识别属性 |
| ADI/IFF字段 `iff` | 是 | 间接 | 辅助 | 当前按 ADI 语义，不直接判敌我 |
| ADS-B `adsb` | 是 | 间接 | 是 | 协同目标位置和身份属性 |
| TCAS `tcas` | 是 | 间接 | 辅助 | 防撞相对量测 |
| 地面雷达 `ground_radar` | 否 | 是 | 可辅助 | 体系级外部数据链信息源 |

---

## 9. 当前实现状态与后续建议

### 9.0 随机场景参数是否按最新配置

当前随机场景默认参数来自 `config/scenario_target_profiles.m`，并已按《仿真场景设置 v2》填入。GUI 的“场景配置”按钮读写同一组 `app.scenario_profiles`，因此表格里的高度、速度、RCS 默认值与代码生成随机目标时使用的是同一份数据。

| 对外目标类型 | 物理档案键 | 代表型号 | 高度范围 m | 速度范围 m/s | 文档速度 km/h | RCS m² | 生成比例 |
|---|---|---|---:|---:|---:|---:|---:|
| 非战斗机 | `civil` | B737 | 9000-12000 | 194-250 | 700-900 | 10-100 | 6 |
| 战斗机 | `fighter` | F-16 | 3000-15000 | 194-444 | 700-1600 | 0.01 | 1 |
| 非战斗机 | `helicopter` | AH-64 | 15-5000 | 28-78 | 100-280 | 5 | 1 |
| 导弹 | `missile` | BrahMos | 50-1000 | 194-833 | 700-3000 | 0.05 | 1 |
| 非战斗机 | `transport` | Y-20 | 3000-13000 | 167-231 | 600-830 | 60 | 0.5 |
| 非战斗机 | `awacs` | KJ-2000 | 1000-10500 | 83-153 | 300-550 | 20 | 0.5 |

说明：速度在 v2 文档中按 km/h 给出，代码中统一换算成 m/s 保存和计算。RCS 为单值的类型在代码中用 `[value, value]` 表示范围。表中的物理档案仅用于生成参数，不会向模块接口输出为独立目标类型；默认档案暂未生成舰船或其它类别，但手动配置与接口均支持五类类型码。

### 9.1 当前实现状态

| 项 | 状态 | 说明 |
|---|---|---|
| 真值轨迹 | 已实现 | `run_ground_truth` + `generate_trajectory` |
| 随机场景 | 已实现 | 默认 50~100 批目标，支持交叉/平行贴近航迹 |
| 本机传感器量测 | 已实现 | 6类机载传感器均输出统一 `sensor_meas` |
| 地面雷达量测 | 已实现 | 多地面站 `ground_radar` 量测 |
| 采样调度 | 已实现 | `sensor_update_due` + `sensor_meas.updated` |
| 预处理 | 占位 | 当前分流，未真正插值/外推/坐标统一；实际坐标转换在各模块内分散实现 |
| 平台内融合 | 已实现 | `run_platform_fusion` 调用 `platform_fusion/` 在线原生量测关联(MDA分簇)、批量EKF和航迹管理，不依赖真值 |
| 体系级融合 | 已实现（多链阶段A～G） | `run_system_fusion`：多站独立跟踪与1 Hz链路、多站对一平台关联、盲区跨链唯一航迹、最佳来源、平台—盲区接管及多站离线接口；仍为T2TA纯关联模式 |
| 目标识别 | 部分实现 | `run_identification` (135行): 4级识别优先级框架完整, 核心判决逻辑占位(按速度粗略分类) |
| 威胁评估 | 部分实现 | `run_threat_assessment` (160行): 三阶段评估框架+几何量计算完整, 评分逻辑占位(全返回level=0) |

### 9.2 当前误差分析表从哪里来

仿真结束后 GUI 调用：

```matlab
results.fusion_metrics = compute_fusion_metrics(ground_truth, results.fusion_tracks_history, sim_config);
```

`compute_fusion_metrics.m` 的计算方式是：

1. 取每个真值目标 `ground_truth.target_info(ti).id`。
2. 在每个仿真步的 `fusion_tracks_history{k}` 中按同一 `track.id` 查找输出航迹。
3. 计算 `norm(track.pos_ecef - ground_truth.target_traj(ti).pos_ecef(:, k)')`。
4. 对每个目标累积误差求 RMSE，再对有效目标求平均得到全局 RMSE。

`run_platform_fusion.m` 已不再读取真值，而是使用六类机载原生量测完成关联、滤波和航迹管理，因此平台航迹误差现在来自实际在线算法。`run_system_fusion.m` 仍基本透传平台航迹并追加地面雷达来源标记，所以当前误差表可用于评价**平台级融合链**，不能解释为完整的“平台航迹 + 地面雷达体系级融合”性能。

除位置 RMSE 外，仍建议补充关联准确率、漏检/误关联统计、航迹起始时延、断续航迹率等指标；体系级算法实现后还需单独报告跨来源关联与融合收益。

### 9.3 当前实现状态与剩余工作

```mermaid
flowchart TD
    A["阶段1：预处理补全<br/>时间同步、历史缓存、坐标转换、格式统一<br/>🔲 待实现"]
    B["阶段2：平台内融合<br/>量测-航迹关联、EKF、航迹管理<br/>✅ 已完成 (platform_fusion/)"]
    C["阶段3：地面雷达处理<br/>量测转航迹、数据链模拟<br/>✅ 已完成 (Phase A+B)"]
    D["阶段4：体系级融合<br/>多站平台关联 + 盲区唯一航迹 + 接管恢复<br/>✅ 已完成至多链阶段G"]
    E["阶段5：目标识别<br/>ADS-B/ADI/ESM/航迹特征<br/>🔶 接口完整, 核心逻辑待实现"]
    F["阶段6：威胁评估<br/>属性、类型、距离、速度、航向、时间裕度<br/>🔶 接口完整, 评分逻辑待实现"]
    G["阶段7：运动学融合(可选)<br/>OOSM/T2TF运动学融合<br/>❌ 已评估并回退 (Phase C.2)"]

    B --> C --> D --> E --> F
    A -.-> B
    G -.-> D
```

**当前剩余主要工作**:
1. **预处理层补全** (Phase 5): 统一时间同步/坐标转换/格式统一流水线 (当前各模块内分散实现)
2. **综合识别核心逻辑**: 在 `run_identification.m` 框架内实现ADS-B→IFF→ESM→航迹4级判决
3. **威胁评估评分模型**: 在 `run_threat_assessment.m` 框架内实现三阶段评分+等级映射

### 9.4 文档精简建议

| 文件 | 建议 | 原因 |
|---|---|---|
| `PROJECT_WORD_PLAN.md` | 保留，作为主方案文档 | 后续转 PDF/Word 的单一来源 |
| `README.MD` | 保留，做项目入口和快速运行说明 | 新人第一入口 |
| `claude.md` | 可保留为开发日志/详细备忘 | 不建议作为正式接口文档 |
| `AGENTS.md` | 建议保留 | Codex/Claude 等代理会读取它作为项目约束入口 |

---

## 10. 样例数据与 PDF 转换

### 10.1 样例数据

已提供两组 10 批目标交叉样例和两组 20 目标棋盘式正交交叉样例，便于其他模块早期调试：

| 文件 | 说明 |
|---|---|
| `docs/sample_data/sample_01_cross10.mat` / `.json` | 种子101，10批目标，15s，`dt=0.02s` |
| `docs/sample_data/sample_02_cross10.mat` / `.json` | 种子202，10批目标，15s，`dt=0.02s` |
| `docs/sample_data/sample_03_groups20_perpendicular.mat` / `.json` | 种子301，20批目标，四横四竖棋盘式主航迹，90度有界交叉 |
| `docs/sample_data/sample_04_groups20_perpendicular.mat` / `.json` | 种子302，同上；RCS按档案随机，敌我固定为10敌/10我 |

20目标双组网格交叉样例由 `scenarios/scenario_crossing_groups20.m` 生成。每组10批目标，A组相对本机向东、B组相对本机向南，交叉角为90度；平面上为四条横向、四条纵向主航迹，相邻主线间距约1km。各主线含2~3个同向目标，其中第2、第4条横向主线各有一对同平面位置、垂直相差约1km的副航迹。三个结构化20目标场景均按随机种子把编队中心部署在本机周边 1~80km 的任意方位，不再固定于本机正前方；其相对交叉/平行几何保持不变。对外类型合计为16非战斗机、2战斗机、2导弹，敌我固定为10敌/10我；非战斗机采用多个内部物理参数档案生成。目标高度位于8~10km带内，默认最小三维间距不低于1km。机载雷达保持前方扇区、RCS基准/硬上限均为20km；全向光电作用距离为80km，因此后向目标主要由全向信源提供量测。

为保留旧版近距联调需求，GUI场景下拉框另提供 `scenarios/scenario_crossing_close_groups20.m` 的“20目标近距交叉”选项；它不会替代上述棋盘式交叉场景。该场景由A/B两组各10个目标组成：A组初始位于交叉区域西侧并由西向东飞行，B组初始位于南侧并由南向北飞行，两组在仿真中段以90度经过同一交叉空域。组内横向和纵向航路间隔默认300m，可配置为300~1000m；B组额外采用150m半格横向错位，避免与300m组内格距同相重合，实际交叉距离不低于 `min_approach_distance`（默认20m）。交叉编队中心按种子随机部署在本机周边 1~80km 的任意方位，目标真实高度、速度和RCS从GUI可配置的物理档案读取。对外类型统计为16非战斗机、2战斗机、2导弹；按平台联调要求，全体20个目标的敌我属性固定为10敌/10我。

GUI场景下拉框还提供 `scenarios/scenario_parallel_separated_groups20.m` 的“20目标纯平行”选项。20个目标全部沿东向飞行，不存在交叉航迹；每个目标位于独立平行航路，标称横向间隔20m，实际间隔增加2%几何余量以保证ECEF实际距离约20.4m、不低于配置的 `min_track_separation_m`（默认20m）和 `min_approach_distance`。不同批次可以因物理档案速度不同在本航路上前后错位，但横向航路不相交。对外类型统计为16非战斗机、2战斗机、2导弹；全体敌我固定为10敌/10我，真实高度、速度和RCS从物理档案读取。

样例字段：

```matlab
sample.meta
sample.ownship
sample.targets
sample.ground_truth
sample.sensor_meas_history
sample.ground_radar_meas_history
```

其中棋盘场景的 `sample.targets(i)` 额外给出 `group_id`（`eastbound` 或
`southbound`）、`grid_row`（第几条主航迹）、`grid_column`（主航迹内序号）、
`grid_altitude_layer`（0=竖向8km层、1=横向9km主层、2=横向10km副层）和
`relative_path`（相对本机有界轨迹参数）。

可视化约定：红、绿实线分别为敌方、我方真值航迹；橙色点划线为平台级融合航迹，
紫色虚线为体系级融合航迹，二者均不是传感器探测范围。20目标交叉场景的下方
俯视图采用相对本机局部坐标，两级融合航迹也按同一坐标转换后绘制；左侧
“图层与传感器显示”可分别开关本机、敌方目标、我方目标、平台融合和体系融合航迹。

其中 `sample.ground_truth` 是给误差分析使用的真值块，包含：

```matlab
sample.ground_truth.time
sample.ground_truth.ownship_pos_ecef
sample.ground_truth.ownship_vel_ecef
sample.ground_truth.target_pos_ecef
sample.ground_truth.target_vel_ecef
sample.ground_truth.target_id_true
sample.ground_truth.target_info(i).id
sample.ground_truth.target_info(i).type_code
sample.ground_truth.target_info(i).type_name_en
sample.ground_truth.target_info(i).model_name
sample.ground_truth.target_info(i).affiliation
sample.ground_truth.target_info(i).rcs
```

重新生成：

```matlab
addpath(genpath('D:\track'));
generate_sample_data();
```

### 10.2 Markdown 转 PDF

推荐优先级：

| 方式 | 适用场景 | 命令/操作 |
|---|---|---|
| Typora | 最省事，Mermaid渲染稳定 | 打开 `PROJECT_WORD_PLAN.md`，选择导出 PDF |
| VS Code 插件 | 临时预览和导出 | 安装 Markdown PDF / Markdown Preview Enhanced |
| Pandoc | 自动化构建 | `pandoc PROJECT_WORD_PLAN.md -o PROJECT_WORD_PLAN.pdf --pdf-engine=xelatex` |

如果 Mermaid 图需要在 Pandoc 中渲染，建议先用 Typora 导出，或配置 `mermaid-filter` / `mermaid-cli`。

### 10.3 真值分组数据链基准版

当前体系融合模块在仿真环境中构造“量测误差真实、站内归属正确”的
地面数据链航迹，以便把体系级T2TA关联与盲区聚类从地面雷达站自身的错误
关联问题中隔离出来。该版本不增加运行模式配置，也不保留原站内GNN、六维
马氏距离门限或Hungarian量测分配分支。

固定数据流如下：

```text
ground_radar_sensor原始带噪量测
  → ground_radar_to_ecef坐标与协方差转换
  → 每站按target_id_true确定活动航迹归属
  → 原CV预测与六维KF更新
  → 本站station_track_id批号与生命周期
  → 10 s一次性预热
  → 既有1 Hz独立数据链、时延、T2TA关联、盲区聚类与体系输出
```

一个活动站级航迹的`target_id_true`在其生命周期内必须是唯一且不可变的。
同站同帧重复真值、无效真值或同站同真值存在多个活动批号均作为上游/状态
契约错误立即抛出，不回退到空间关联。短时漏检继续沿用预测状态；连续真实
扫描漏检达到既有删除条件后删除，后续重新出现时分配新的本站批号并重新
预热。不同雷达站仍各自从1开始分配批号，对外身份始终是
`(station_id, station_track_id)`，不能直接把真值ID当作数据链批号。

真值使用边界必须严格区分：`target_id_true`只允许在站级原始量测归属和离线
评估中使用；报文接收后的平台关联代价、M/N窗口、确认直分配、盲区成员关联、
新生聚类、最佳来源选择和体系融合均不得读取真值作在线判决。本版本保留原始
地面雷达量测噪声、现有CV/KF参数、1 Hz报文周期、链路时延和10 s预热，因此
与原项目对比时，主要变量是“站内量测归属是否正确”。

---

## 附录：目标类型与属性编码

| 目标类型码 | 中文类型 | 英文字段 |
|---:|---|---|
| 1 | 战斗机 | `fighter` |
| 2 | 非战斗机 | `non_fighter` |
| 3 | 导弹 | `missile` |
| 4 | 舰船 | `ship` |
| 5 | 其它 | `other` |
| 0 | 未知 | `unknown` |

| 敌我属性码 | 中文含义 | 英文字段 |
|---:|---|---|
| 0 | 未知 | `unknown` |
| 1 | 敌方 | `hostile` |
| 2 | 我方 | `friendly` |
| 3 | 民航 | `civil` |
