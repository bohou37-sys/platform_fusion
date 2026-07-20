# SIMULATION_GUI 到平台级融合的数据与模块关系

## 1. 文档范围

本文依据当前 `platform-fusion` 工程中的实际 MATLAB 代码，说明从根目录 `simulation_gui.m` 启动仿真后，数据如何逐层进入 `platform_fusion/`，又如何形成融合航迹、识别结果、威胁结果和 GUI 回放数据。

本文只描述当前代码真实执行的关系，并明确区分：

- 当前 GUI 实际调用的 `platform_fusion/run_platform_fusion_adapter.m` 在线原生量测融合链；
- `fusion/run_fusion.m` 中保留的旧“平台内融合→体系级融合”链；
- 仿真真值、地面雷达和协作平台量测当前是否真正参与融合计算。

工程根目录记为：

```text
platform-fusion/
```

## 2. 当前实际入口与函数优先级

GUI 的唯一用户入口是根目录：

```text
simulation_gui.m
```

启动时，GUI 根据自身位置构造路径：

```matlab
trackMasterRoot = fileparts(mfilename('fullpath'));
integrationRoot = fileparts(trackMasterRoot);
platformFusionRoot = fullfile(trackMasterRoot, 'platform_fusion');
addpath(genpath(integrationRoot));
addpath(platformFusionRoot);
```

GUI使用独立命名的适配入口，因此主循环里的：

```matlab
[tracks, identity, threat] = run_platform_fusion_adapter(preprocessed, sim_config);
```

实际调用：

```text
platform_fusion/run_platform_fusion_adapter.m
```

不会与下列四模块调度入口发生同名路径抢占：

```text
fusion/run_fusion.m
```

这是理解当前数据链的关键边界。

## 3. 从 GUI 到输出的总数据流

```mermaid
flowchart TD
    GUI["simulation_gui.m<br/>读取界面配置并控制逐帧仿真"]
    GT["run_ground_truth.m<br/>生成本机和目标真值轨迹"]
    AIR["run_sensor_models.m<br/>六类机载传感器量测"]
    GR["run_ground_radar_models.m<br/>地面雷达量测"]
    OP["run_sensor_models.m<br/>协作平台机载量测"]
    PRE["run_preprocessing.m<br/>当前为结构透传和来源分类"]
    ADAPTER["platform_fusion/run_platform_fusion_adapter.m<br/>GUI接口适配"]
    STEP["step_track_master_online.m<br/>单帧在线融合调度"]
    CONVERT["量测适配<br/>传感器原始报告转统一原生量测"]
    BANK["update_measurement_fusion_track_bank.m<br/>预测、关联、更新、起始、合并、删除"]
    OUT["fusion_tracks_to_track_master.m<br/>内部相对ENU状态转ECEF公开输出"]
    PUB["publish_confirmed_tracks<br/>只向GUI发布confirmed航迹"]
    THREAT["run_threat_assessment.m<br/>威胁结果"]
    HIST["results.*_history<br/>逐帧历史数据"]
    EVAL["compute_fusion_metrics.m<br/>仿真真值评估"]
    VIEW["GUI回放、3D/2D融合航迹和评估窗口"]

    GUI --> GT
    GT --> AIR
    GT --> GR
    GT --> OP
    AIR --> PRE
    GR --> PRE
    OP -. "附加到 other_platform_meas" .-> PRE
    PRE --> ADAPTER
    ADAPTER --> STEP
    STEP --> CONVERT
    CONVERT --> BANK
    BANK --> OUT
    OUT --> PUB
    PUB --> THREAT
    PUB --> HIST
    THREAT --> HIST
    GT --> EVAL
    HIST --> EVAL
    HIST --> VIEW
    EVAL --> VIEW
```

## 4. GUI 上层仿真数据

### 4.1 真值层

`simulation_gui.m` 首先调用：

```matlab
ground_truth = run_ground_truth(ownship, app.targets, sim_config);
```

主要输出包括：

| 数据 | 主要字段 | 用途 |
|---|---|---|
| 本机轨迹 | `ground_truth.ownship_traj.pos_ecef`、`pos_lla`、`vel_ecef` | 构造每帧 `ownship_state` |
| 目标轨迹 | `ground_truth.target_traj(i).pos_ecef`、`vel_ecef` | 驱动传感器模型；仿真结束后用于评估 |
| 目标信息 | `ground_truth.target_info(i).id` 等 | 传感器仿真标签和评估 |
| 目标数 | `ground_truth.n_targets` | 场景及评估维度 |

真值还被写入：

```matlab
sim_config.ground_truth_ref = ground_truth;
```

但当前 `platform_fusion/` 在线关联与状态更新不读取 `ground_truth_ref` 决策。检测中的 `target_id_true` 只进入诊断统计，不作为关联条件。

### 4.2 每帧本机状态

GUI 在第 `k` 帧构造：

```matlab
ownship_state.pos_ecef
ownship_state.pos_lla
ownship_state.vel_ecef
ownship_state.attitude
ownship_state.sensors
ownship_state.time
ownship_state.step
```

其中 `pos_ecef`、`vel_ecef` 会在平台融合内部转换为固定参考 ENU 状态；`time`、`step` 用于在线会话时序和重置判断。

### 4.3 传感器原始报告

所有传感器统一输出外层结构：

```matlab
sensor_meas.sensor_id
sensor_meas.sensor_type
sensor_meas.time
sensor_meas.n_detections
sensor_meas.detections(d)
```

每个检测的公共字段为：

```matlab
detection.target_id_true   % 仅仿真诊断/评估
detection.meas_type
detection.meas_value
detection.meas_cov
detection.attributes
```

六类机载传感器到原生融合量测的映射如下。

| 传感器 | `sensor_type` | 输入 `meas_type` | `meas_value` | 转换后的 `kind` | 能否独立起始六维航迹 |
|---|---|---|---|---|---|
| 机载雷达 | `radar` | `range_az_el_rdot` | 距离、方位、俯仰、径向速度 | `radar4d` | 能 |
| 光电/红外 | `eoir` | `az_el` | 方位、俯仰 | `bearing2d` | 不能，进入低维缓存 |
| ESM | `esm` | `az_el_emitter` | 方位、俯仰 | `bearing2d` | 不能，进入低维缓存 |
| IFF | `iff` | `range_az_identity` | 距离、方位 | `range_azimuth2d` | 不能，进入低维缓存 |
| TCAS | `tcas` | `range_alt_bearing` | 距离、高度差、方位 | `range_az_el3d` | 能，速度以大协方差初始化 |
| ADS-B | `adsb` | `pos_vel_alt` | 纬度、经度、高度、三维速度 | `state6d` | 能 |

## 5. 预处理层

调用关系：

```matlab
preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config);
```

当前 `preprocessing/run_preprocessing.m` 是透传实现，没有真正执行时间同步、坐标转换或系统误差校正。输出字段为：

| 字段 | 数据来源 | 当前作用 |
|---|---|---|
| `preprocessed.meas` | `all_sensor_meas` | 当前活动融合入口首先读取此字段 |
| `preprocessed.ownship_state` | GUI 当前本机状态 | 构造融合参考状态 |
| `preprocessed.sim_config` | GUI 仿真配置 | 会话初始化及参考点配置 |
| `preprocessed.time` | `ownship_state.time` | 当前帧时间 |
| `preprocessed.step` | `ownship_state.step` | 当前帧编号 |
| `preprocessed.ground_truth_ref` | `sim_config.ground_truth_ref` | 当前活动融合算法不读取 |
| `preprocessed.onboard_meas` | 六类机载报告 | 备用分类字段 |
| `preprocessed.ground_radar_meas` | 地面雷达报告 | 备用分类字段 |
| `preprocessed.other_platform_meas` | 协作平台量测 cell | GUI 后续附加；当前活动入口未消费 |
| `preprocessed.other_platform_states` | 协作平台状态 cell | GUI 后续附加；当前活动入口未消费 |

## 6. GUI 融合入口：platform_fusion/run_platform_fusion_adapter.m

该函数是 GUI 和正式平台融合接口之间的适配层，承担四项工作：

1. 从 `preprocessed` 提取当前帧量测、本机状态、时间和帧号；
2. 调用 `fusion/run_platform_fusion.m`；
3. 只发布 `confirmed/coasting` 已建立航迹；
4. 根据平台航迹构造识别结果并调用威胁评估。

### 6.1 会话重置条件

在线会话由 `fusion/run_platform_fusion.m` 维护，满足任一条件时重建：

- 首次调用，`session` 为空；
- `frameIndex <= 1`；
- `dt`、`n_steps`、`rng_seed` 或 `ref_lla` 形成的会话键发生变化；
- 当前时间小于上一帧时间。

### 6.2 当前默认融合配置

`run_platform_fusion.m` 通过 `joint_fusion_options` 初始化配置，当前主要参数为：

| 参数 | 当前值 | 含义 |
|---|---:|---|
| `associationMethod` | 4 | 原生量测 MDA；1/2/3 分别为 GNN/JPDA/MHT |
| `updateMethod` | 2 | 批量 EKF；1 为顺序 EKF，其他值为信息形式更新 |
| `gateThreshold` | 20 | 原生量测空间关联门限 |
| `mdaTupleGateThreshold` | 50 | 多传感器联合元组门限 |
| `missPenalty` | 120 | 航迹选择缺测而不是量测关联的代价 |
| `mdaMissingSensorPenalty` | 10 | 联合元组缺少一个传感器的代价 |
| `maximumMiss` | 100 | 连续失配删除门限 |
| `confirmationHitCount` | 3 | 来自初始化默认值，累计命中达到3次确认 |
| `initiationGateThreshold` | 16 | 同帧新航迹聚合门限配置 |
| `secondaryGateThreshold` | 64 | 避免邻近已有航迹重复起始的宽门限 |
| `mdaExactClusterMaximumTarget` | 8 | 冲突簇执行完整MDA的最大航迹数 |
| `mdaMaxCandidatePerSensor` | 2 | 每航迹、每传感器保留的候选量测数 |
| `mdaMaxTuplePerTarget` | 40 | 每条航迹保留的联合量测元组数 |
| `associationRadarRangeRateSigmaFloor` | 10 m/s | 关联阶段雷达径向速度标准差下限 |
| `radarRangeRateSigmaFloor` | 10 m/s | 更新阶段雷达径向速度标准差下限 |
| `identifierAssociationMaximumDistance` | 3 km | 无标识航迹接纳带标识量测的最大距离 |
| `lowDimCacheMaximumAgeSecond` | 1 s | 方位类低维量测缓存的最大年龄 |
| `lowDimCacheEnabled` | `true` | 启用低维量测缓存 |
| `storeHistory` | `true` | 会话内部保存逐帧航迹和诊断 |
| `showProgress` | `true` | `run_joint_online` 输出分阶段运行状态和融合循环百分比 |
| `progressIntervalPercent` | 5 | 进度输出间隔（百分比），避免逐帧打印影响性能 |

### 6.3 发布边界

`step_track_master_online` 返回内部航迹库对应的全部公开航迹；随后 `run_fusion.m` 的 `publish_confirmed_tracks` 只保留：

```matlab
strcmp({tracks.status}, 'confirmed')
```

因此 GUI 的 `fusion_tracks_history` 只保存已确认航迹，不包含 tentative 航迹。

## 7. 在线会话结构 init_track_master_online.m

`session` 是平台融合的跨帧状态容器，主要字段如下。

| 字段 | 含义 |
|---|---|
| `refLlaDeg` | 固定 ENU 参考原点 |
| `simConfig` | 当前仿真配置 |
| `sensorConfig` | 六类传感器名称、参考点、初始化不确定度等 |
| `fusionConfig` | 门限、权重、确认/删除和缓存参数 |
| `associationMethod` | 当前关联方法编号 |
| `updateMethod` | 当前状态更新方法编号 |
| `trackBank` | 内部全局融合航迹库 |
| `nextTrackId` | 下一条内部航迹编号 |
| `lowDimMeasurementCache` | 未关联低维量测缓存 |
| `lastTime`、`frameCount` | 在线时序状态 |
| `convertedCountBySensor` | 各传感器累计转换量 |
| `associationCountBySensor` | 各传感器累计关联量 |
| `missCountBySensor` | 各传感器累计未关联量 |
| `trackHistory` | 全部内部公开航迹的逐帧历史 |
| `frameDiagnostics` | 每帧转换、关联、失配和耗时诊断 |

## 8. 单帧核心调度 step_track_master_online.m

```mermaid
flowchart TD
    IN["allSensorMeas + ownshipState + time + frameIndex"]
    OWN["track_master_ownship_to_fusion<br/>本机 ECEF 转固定参考 ENU"]
    MEAS["track_master_measurements_to_fusion<br/>各传感器检测转 native_measurement"]
    FLOOR["apply_measurement_uncertainty_floors<br/>雷达径向速度不确定度下限"]
    UPDATE["update_measurement_fusion_track_bank<br/>全局航迹库更新"]
    PUBLIC["fusion_tracks_to_track_master<br/>相对ENU转ECEF输出"]
    INFO["frameInfo<br/>转换、关联、失配、航迹数、耗时"]
    SESSION["更新 session 累计统计和历史"]

    IN --> OWN
    IN --> MEAS
    OWN --> MEAS
    MEAS --> FLOOR
    FLOOR --> UPDATE
    OWN --> PUBLIC
    UPDATE --> PUBLIC
    MEAS --> INFO
    UPDATE --> INFO
    PUBLIC --> SESSION
    INFO --> SESSION
```

### 8.1 native_measurement 统一结构

`native_measurement_template.m` 定义统一外壳，但保留各传感器自己的 `z/R` 维度：

| 字段 | 含义 |
|---|---|
| `sensorId` | 1~6，依次为 radar/eoir/esm/iff/tcas/adsb |
| `kind` | `radar4d`、`bearing2d`、`range_azimuth2d`、`range_az_el3d`、`state6d` 等 |
| `time` | 量测时间 |
| `z` | 原生量测向量，维度随 `kind` 变化 |
| `R` | 原生量测协方差 |
| `angleIndex` | 需要角度回绕的 `z` 分量索引 |
| `targetIdentifier` | ADS-B ICAO/呼号等稳定设备标识的哈希值 |
| `typeValue` | ADS-B 等上报的目标类型 |
| `sideValue` | IFF 等上报的敌我属性 |
| `rcsValue` | 雷达 RCS 属性 |
| `quality` | 传感器默认质量权重 |
| `truthId` | 固定为0，不用于融合决策 |

`target_id_true` 在量测转换时只记录到 `adapterStats.rawTruthId`，不参与融合；正式平台接口在融合完成后结合 `assignedTrackId` 做累计投票，并回填到公开平台航迹的同名字段，供诊断、显示或离线评估使用。

## 9. 航迹库核心 update_measurement_fusion_track_bank.m

内部处理顺序为：

```mermaid
flowchart TD
    A["当前帧原生量测"]
    C0["读取未过期低维缓存<br/>R随缓存年龄膨胀，quality衰减"]
    P["1. 常速度模型预测<br/>x=F*x, P=F*P*F'+Q"]
    COST["2. 在每种传感器原生量测空间构造代价"]
    ASSOC["选择关联器<br/>GNN / JPDA / MHT / MDA"]
    U["3. 用关联量测更新已有航迹"]
    I["4. 用未关联可观测量测起始航迹"]
    M["5. 按设备标识合并重复航迹"]
    C1["更新低维量测缓存"]
    D["6. 删除 missCount 超限航迹"]
    B["更新后的 trackBank"]

    A --> C0
    C0 --> P
    P --> COST
    COST --> ASSOC
    ASSOC --> U
    U --> I
    I --> M
    M --> C1
    C1 --> D
    D --> B
```

### 9.1 预测

每条航迹使用六维常速度状态：

```text
state = [east, north, up, ve, vn, vu]'
```

状态是目标相对本机的固定参考 ENU 状态。预测时使用 CV 状态转移矩阵，并加入位置/速度过程噪声。

### 9.2 原生量测空间关联

`native_measurement_model.m` 按 `kind` 将预测六维状态映射回对应传感器量测空间，计算：

```text
innovation = z - h(x)
S = HPH' + R
distance = innovation' S^-1 innovation
```

随后叠加类型、敌我属性、RCS和质量代价。算法不会先把所有传感器强制转换成同一种伪三维点。

关联方法映射：

| `associationMethod` | 模块 | 关系 |
|---:|---|---|
| 1 | `associate_gnn_simple.m` | 各传感器分别做全局一对一分配 |
| 2 | `associate_jpda_simple.m` | 由似然形成软关联权重，并给出硬关联结果 |
| 3 | `associate_mht_window_simple.m` | 使用设备标识历史增加切换惩罚；不使用真值ID |
| 4或其他 | `associate_native_measurement_mda` | 当前默认；按目标构造多传感器量测组合并联合选择 |

原生 MDA 先按门控后的“航迹—量测”共享关系构造冲突图，并拆分为互不共享量测的独立冲突簇。航迹数不大于 `mdaExactClusterMaximumTarget`（默认8）的簇执行完整联合MDA；更大的单个冲突簇使用联合量测元组的收益优先近似分配，同时保持量测互斥和跨传感器联合新息，不再按全场航迹数直接退化成逐传感器分配。`run_joint_online` 默认每传感器保留2个候选、每航迹最多40个联合元组，以控制运行时间。

### 9.3 状态更新

| `updateMethod` | 实现 | 说明 |
|---:|---|---|
| 1 | `ekf_single_update` | 按有效权重从高到低顺序更新 |
| 2 | `ekf_batch_update` | 当前默认；同一航迹的多源量测堆叠后一次更新 |
| 其他 | `information_measurement_update` | 信息矩阵/信息向量形式更新 |

状态更新完成后同步更新 `targetIdentifier`、`typeValue`、`sideValue`、`rcsValue`、`quality` 和来源传感器标记。

### 9.4 航迹起始与低维缓存

可独立起始航迹的量测：

- `radar4d`；
- `range_az_el3d`；
- `geodetic3d`；
- `state6d`。

不能独立起始六维航迹的量测：

- `bearing2d`；
- `azimuth1d`；
- `range_azimuth2d`。

这些低维量测会进入缓存，默认最多保留2秒。再次参与关联时，协方差随年龄膨胀、质量随年龄下降；一旦成功关联便从缓存移除。

### 9.5 航迹管理

- 新航迹 `hitCount = 1`；
- 每帧成功关联后 `hitCount + 1`、`missCount = 0`；
- 无关联时 `missCount + 1`；
- `hitCount >= confirmationHitCount` 后置为 `confirmed`；
- 相同非零 `targetIdentifier` 的重复航迹会合并；
- `missCount > maximumMiss` 时删除。

## 10. 内部融合航迹结构

`fusion_track_template.m` 定义内部 `trackBank` 元素：

| 字段 | 含义 |
|---|---|
| `trackId` | 内部全局航迹编号 |
| `state` | 6×1 相对 ENU 位置速度状态 |
| `covariance` | 6×6 状态协方差 |
| `confirmed` | 是否确认 |
| `hitCount`、`missCount` | 命中和连续失配计数 |
| `lastTime` | 最近预测/更新时间 |
| `updatedThisFrame` | 本帧是否由量测更新 |
| `typeValue`、`sideValue`、`rcsValue` | 融合属性 |
| `targetIdentifier` | ADS-B等设备标识 |
| `quality` | 当前最大来源质量 |
| `sourceTrackId(1:6)` | 六类传感器是否贡献及其设备标识 |
| `associationHistory` | MHT窗口关联历史 |
| `lastEvaluationTruthId` | 评估预留字段，不参与在线关联 |

## 11. 对外输出结构

`fusion_tracks_to_track_master.m` 将内部相对 ENU 状态转换为目标绝对 ECEF 状态。

### 11.1 tracks

| 字段 | 含义 |
|---|---|
| `id` | 内部 `trackId` |
| `time` | 当前帧时间 |
| `pos_ecef` | 目标绝对 ECEF 位置 |
| `vel_ecef` | 目标绝对 ECEF 速度 |
| `cov` | 转到 ECEF 的6×6协方差 |
| `status` | `tentative`、`coasting` 或 `confirmed` |
| `source` | `radar+eoir+...` 来源字符串 |
| `identifier` | 设备标识 |
| `type_code` | 目标类型编码 |
| `affiliation` | 敌我属性编码 |
| `quality` | 航迹质量 |

### 11.2 identity

当前活动链的识别结果由 `fusion_tracks_to_track_master.m` 直接根据航迹属性生成，不调用旧的 `fusion/run_identification.m`。

| 字段 | 含义 |
|---|---|
| `id` | 对应航迹ID |
| `affil` | 敌我属性；未知负值被映射为0 |
| `type_code` | 类型编码 |
| `label` | `type-x/side-y` 等文本标签 |
| `model_name` | 当前固定为 `unknown` |
| `conf` | 由 `quality` 截断到 `[0,1]` |
| `iff_code` | IFF参与时记录敌我编码，否则为-1 |

### 11.3 threat

已建立航迹发布后，`platform_fusion/run_platform_fusion_adapter.m` 调用：

```matlab
run_threat_assessment(tracks, identity, ownshipState, simConfig)
```

当前 `fusion/run_threat_assessment.m` 已计算距离、速度、接近率和预计到达时间，但综合威胁评分仍是占位实现，最终统一输出：

```text
level = 0
score = 0
alert = 'none'
```

## 12. GUI 历史、评估与显示

GUI 每帧保存：

```matlab
results.sensor_meas_history{k}
results.ground_radar_meas_history{k}
results.fusion_tracks_history{k}
results.fusion_identity_history{k}
results.fusion_threat_history{k}
```

仿真结束后再附加：

```matlab
results.ground_truth
results.sim_config
results.ownship
results.fusion_metrics
```

### 12.1 评估链

```text
ground_truth
    + fusion_tracks_history
    + sim_config
        ↓
compute_fusion_metrics.m
        ↓
results.fusion_metrics
        ↓
show_fusion_evaluation
```

这里使用真值属于仿真结果评估，不是在线关联或滤波输入。

### 12.2 回放显示链

```text
ground_truth ──> animate_trajectories / draw_anim_frame
fusion_tracks_history ──> build_fused_tracks_enu
                         ──> init_fused_tracks_visuals
                         ──> update_fused_tracks_visuals
```

GUI 按每个融合航迹 `id` 建立独立历史数组，并将 `pos_ecef` 转成 ENU 后绘制紫色虚线和方形当前点。

## 13. 当前各类平台数据是否真正进入活动融合链

这是当前代码最需要明确的实际边界。

| 数据来源 | GUI是否生成 | 是否进入 `preprocessed` | 当前 `platform_fusion` 是否用于状态融合 | 原因 |
|---|---:|---:|---:|---|
| 本机雷达 | 是 | 是 | 是 | 转为 `radar4d` |
| 本机EOIR | 是 | 是 | 是 | 转为 `bearing2d`，可关联/缓存 |
| 本机ESM | 是 | 是 | 是 | 转为 `bearing2d`，可关联/缓存 |
| 本机IFF | 是 | 是 | 是 | 转为 `range_azimuth2d`，可关联/缓存并更新属性 |
| 本机TCAS | 是 | 是 | 是 | 转为 `range_az_el3d` |
| 本机ADS-B | 是 | 是 | 是 | 转为相对 ENU `state6d` |
| 地面雷达 | 是 | 是，位于 `meas` 和 `ground_radar_meas` | **否** | `track_master_measurements_to_fusion` 明确跳过 `sensor_type='ground_radar'` |
| 协作平台机载量测 | 配置后生成 | 是，位于 `other_platform_meas` | **否** | 活动 `platform_fusion/run_platform_fusion_adapter.m` 的量测收集不读取该字段 |
| 协作平台状态 | 配置后生成 | 是，位于 `other_platform_states` | **否** | 活动入口未读取 |
| 仿真真值 | 是 | 调试字段中存在 | **否** | 在线量测转换将 `truthId` 置0；只保留诊断标签 |

因此，当前 GUI 实际运行的是：

```text
本机六类机载传感器原生量测
        ↓
单个在线全局航迹库
        ↓
平台级确认航迹
```

当前并不是已经实现的：

```text
本机平台航迹 + 多协作平台航迹 + 地面雷达
        ↓
体系级航迹到航迹融合
```

## 14. 与旧 fusion/ 目录的关系

`fusion/run_fusion.m` 中保留了另一套概念链：

```mermaid
flowchart LR
    A["本机机载量测"] --> B["run_platform_fusion"]
    C["协作平台量测"] --> D["各平台 run_platform_fusion"]
    B --> E["run_system_fusion"]
    D --> E
    F["地面雷达量测"] --> E
    E --> G["run_identification"]
    G --> H["run_threat_assessment"]
```

但这套链当前有两个限制：

1. GUI 因路径优先级不会调用 `fusion/run_fusion.m`；
2. `fusion/run_platform_fusion.m` 仍使用真值加噪声构造占位航迹，`fusion/run_system_fusion.m` 仍主要透传本机平台航迹并追加来源标签，不是完整的真实体系级融合算法。

所以旧 `fusion/` 链只能作为接口和分层设计参考，不能当作当前 GUI 已生效的算法链。

## 15. platform_fusion/ 模块分组

### 15.1 当前 GUI 活动主链

| 模块 | 职责 |
|---|---|
| `run_fusion.m` | GUI适配、持久会话、确认航迹发布、威胁调用 |
| `joint_fusion_options.m` | 当前在线融合参数集合 |
| `init_track_master_online.m` | 初始化在线会话、传感器配置和融合配置 |
| `step_track_master_online.m` | 单帧在线调度和诊断统计 |
| `track_master_ownship_to_fusion.m` | 本机 ECEF 到固定参考 ENU |
| `track_master_measurements_to_fusion.m` | 六类外部报告到统一原生量测 |
| `native_measurement_template.m` | 可变维 `z/R` 原生量测结构 |
| `native_measurement_model.m` | 六维状态到各原生量测空间的模型及雅可比 |
| `update_measurement_fusion_track_bank.m` | 预测、关联、更新、起始、缓存、合并、删除 |
| `fusion_track_template.m` | 内部全局航迹结构 |
| `initialize_local_track_from_measurement.m` | 可观测量测的六维航迹初始化 |
| `spherical_to_cartesian_cov_simple.m` | 球坐标状态及协方差传播 |
| `associate_gnn_simple.m` | GNN关联 |
| `associate_jpda_simple.m` | JPDA关联 |
| `associate_mht_window_simple.m` | 窗口MHT关联 |
| `associate_mda_simple.m` | MDA及大场景退化分配 |
| `global_assignment_simple.m` | 全局一对一分配求解 |
| `fusion_tracks_to_track_master.m` | 内部状态转GUI公开航迹与识别结构 |
| `ecef_to_enu_rotation.m`、`lla_to_ecef.m` | 坐标转换基础函数 |

### 15.2 独立联合运行与评估链

| 模块 | 职责 |
|---|---|
| `run_joint_online.m` | 不经过 GUI 的在线联合仿真/回放入口 |
| `finalize_track_master_online.m` | 汇总会话统计并用真值进行可选离线评估 |
| `evaluate_fusion_track_bank.m` | 融合航迹库评估辅助 |
| `build_online_plot_result.m` | 将在线历史整理成目标级绘图数据 |
| `plot_main_style_results.m` | 主风格结果图 |
| `plot_joint_online_results.m` | 联合在线诊断图 |
| `plot_multifunction_radar_measurements.m` | 多功能雷达量测图 |
| `prepare_fixed_plot_positions.m` | 固定绘图位置准备 |
| `write_joint_track_gif.m` | GIF输出 |

### 15.3 旧版或替代链模块

以下模块不在当前 GUI 的主调用路径内，主要属于旧量测转局部航迹再融合的实现或历史入口：

```text
update_local_tracks_from_measurements.m
update_fusion_track_bank.m
local_track_template.m
fuse_tracks_simple.m
build_association_cost_simple.m
run_track_master_data.m
run_track_master_data_0708.m
platform_fusion_demo.m
```

是否保留这些文件不影响本文所述 GUI 当前活动主链，但删除前应先确认是否仍用于对比试验或独立脚本。

## 16. 一帧数据的完整接口序列

```text
simulation_gui
  ├─ ownship_state
  ├─ all_sensor_meas
  ├─ ground_meas
  └─ other_platform_meas_k / other_platform_states_k
        ↓
run_preprocessing
  └─ preprocessed
        ├─ meas
        ├─ ownship_state
        ├─ sim_config
        ├─ time / step
        ├─ onboard_meas / ground_radar_meas
        └─ other_platform_meas / other_platform_states
        ↓
platform_fusion/run_platform_fusion_adapter
  ├─ collect_measurements: 当前读取 preprocessed.meas
  ├─ session reset/check
  └─ step_track_master_online
        ├─ ownshipFusion
        ├─ native measurements
        ├─ adapterStats
        ├─ trackBank
        ├─ assignedTrackId
        ├─ lowDimMeasurementCache
        ├─ tracks
        ├─ identity
        └─ frameInfo
        ↓
publish_confirmed_tracks
        ↓
run_threat_assessment
        ↓
tracks + identity + threat
        ↓
results.fusion_*_history{k}
        ↓
GUI评估与回放显示
```

## 17. 数据层级结论

当前活动算法的数据层级是“原始量测级融合”，不是先由各传感器形成局部航迹后再做航迹到航迹融合：

```text
六类传感器原始检测报告
    → 保留各自维度的 native_measurement(z,R)
    → 在各自原生量测空间与同一全局航迹库关联
    → 多源量测联合更新六维状态
    → 输出平台级全局航迹
```

其中：

- 数据层：原始量测级；
- 关联框架：GNN、JPDA、窗口MHT、MDA四选一，当前默认MDA；
- 状态估计：顺序EKF、批量EKF、信息形式三选一，当前默认批量EKF；
- 航迹管理：起始、确认、低维缓存、设备标识合并、连续失配删除；
- 输出层：确认后的平台级 ECEF 航迹、属性识别和当前占位威胁结果。
