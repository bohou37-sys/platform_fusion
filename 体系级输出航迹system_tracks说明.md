# `system_tracks` 体系级航迹输出接口说明

> 面向综合识别、威胁评估和态势显示模块的快速接入说明
>
> 适用版本：2026-09-08 体系级关联融合迁移版本
>
> 权威实现：`fusion/run_system_fusion.m`

## 1. 先看结论

`system_tracks` 是体系级关联融合模块在当前仿真时刻发布的**统一活动航迹快照**。
它把下面两类输出放在同一个结构体数组中：

1. **平台航迹**：本机六类传感器形成的平台级航迹；体系模块可以为其追加已经
   确认关联的地面数据链来源和属性报告，但不改变其位置、速度和协方差。
2. **盲区航迹**：本机平台没有形成对应航迹、但由一个或多个地面雷达数据链成员
   聚类形成的体系航迹；只有确认或短时滑行状态才对外发布。

综合识别模块应把 `system_tracks(i).id` 作为跨帧历史的体系航迹主键，运动学输入
读取 `pos_ecef`、`vel_ecef` 和 `cov`，机载属性读取 `sensor_attrs`，地面数据链
属性逐项读取 `datalink_attribute_reports`。

**禁止使用 `target_id_true` 作为正式批号、识别历史主键或在线判决依据。**该字段
只是仿真离线评估探针，实装数据中可以不存在或为无效值。

## 2. 数据流位置

```text
本机六类传感器量测
        │
        ▼
run_platform_fusion ──────► platform_tracks
                                  │
地面雷达原始量测                  │
        │                         │
        ▼                         ▼
站级航迹 → 数据链时延 → 平台关联 / 盲区聚类 / 平台接管
                                  │
                                  ▼
                    run_system_fusion
                                  │
                                  ▼
                         system_tracks
                           │            │
                           ▼            ▼
                  run_identification  run_threat_assessment
```

主调用关系位于 `fusion/run_fusion.m`：

```matlab
[system_tracks, raw_gr_tracks] = run_system_fusion( ...
    platform_tracks, ground_radar_meas, sim_config);

identity = run_identification(system_tracks, preprocessed, sim_config);
threat = run_threat_assessment( ...
    system_tracks, identity, ownship_state, sim_config);
```

`run_fusion` 最终把 `system_tracks` 原样作为其第一个输出 `tracks` 返回。因此，
GUI或外部调用者看到的 `tracks` 与该时刻的 `system_tracks` 是同一份体系航迹。

## 3. 顶层结构：固定12字段

正常输出为 `N×1 struct`；没有活动航迹时是具有相同字段定义的空结构体数组。
请使用 `numel(system_tracks)` 遍历，不依赖行向量或列向量形状。

| 字段 | 典型类型/形状 | 单位 | 正式语义 |
|---|---:|---:|---|
| `id` | 正整数标量 | — | 体系航迹主键。平台航迹沿用平台批号；盲区航迹使用独立的20000以上编号空间 |
| `time` | 有限标量 | s | 当前航迹状态对应的体系输出时刻 |
| `pos_ecef` | `1×3 double` | m | ECEF位置 `[x,y,z]` |
| `vel_ecef` | `1×3 double` | m/s | ECEF速度 `[vx,vy,vz]` |
| `cov` | `6×6 double` | 混合 | 状态 `[x,y,z,vx,vy,vz]` 的协方差矩阵 |
| `status` | char/string | — | `tentative`、`confirmed`或`coasting` |
| `source` | char/string | — | 平台航迹为机载来源组合；盲区航迹固定为 `ground_datalink_fusion` |
| `contributing_sources` | cell字符列向量 | — | 当前参与该输出的来源名称，主要用于显示和审计 |
| `sensor_attrs` | 标量struct | — | 平台级机载属性聚合接口；地面数据链属性不写入这里 |
| `sensor_batch_bindings` | `M×1 struct` | — | 传感器批号到当前体系/平台航迹的正式绑定表 |
| `datalink_attribute_reports` | `K×1 struct` | — | 按地面站独立列举的原始数据链属性报告，不投票、不平均 |
| `target_id_true` | 数值标量 | — | **仅仿真离线评估**；`<=0`表示未知/无效，生产逻辑不得依赖 |

### 3.1 时间和快照语义

- `system_tracks` 只表示**当前帧仍在发布的航迹**，不是历史轨迹数组。
- 跨帧历史必须由下游按 `id` 自行维护，不能按数组下标连接。
- 当前实现先放平台航迹、后放盲区航迹，但这个顺序不是下游接口契约。
- 某个 `id` 本帧缺失，可能是航迹删除、未达到发布条件或盲区航迹已被平台正式
  接管。不能用上一帧数组位置补齐。

## 4. 平台航迹和盲区航迹的区别

| 项目 | 平台航迹 | 盲区航迹 |
|---|---|---|
| `id` | 平台融合批号，通常小于20000 | 独立盲区体系批号，默认从20000开始 |
| `source` | 如 `radar`、`radar+eoir` | 固定 `ground_datalink_fusion` |
| 运动状态来源 | 完整透传平台融合结果 | 采用当前最佳数据链成员，并预测到体系当前时刻 |
| 地面数据链是否改运动状态 | 否 | 盲区运动状态本来就来自地面数据链 |
| `status` | 可为 tentative/confirmed/coasting | 只发布 confirmed/coasting；tentative留在内部 |
| `sensor_attrs` | 保留平台级机载属性 | 字段完整的空模板，不承载地面属性结论 |
| 地面属性位置 | `datalink_attribute_reports` | `datalink_attribute_reports` |
| `platform_fusion_batch_id` | 当前平台 `id` | `0` |

实时12字段结构中没有 `is_blind_output`。当前版本的推荐判断方式是：

```matlab
isBlind = strcmp(char(string(track.source)), 'ground_datalink_fusion');

% 可用作一致性检查，但不应单独作为类型判断的唯一依据。
assert(~isBlind || track.id >= 20000);
```

离线保存的 `t2tf_3d_spatial_log.snapshots(n).system_tracks` 是精简诊断副本，
其中额外增加了 `is_blind_output`；不要把离线快照字段反向当成实时接口字段。

## 5. `sensor_batch_bindings`：批号绑定表

每个绑定项固定包含6个字段：

| 字段 | 类型 | 含义 |
|---|---:|---|
| `sensor_id` | 正整数 | 统一传感器编号 |
| `sensor_name` | char/string | 统一传感器名称 |
| `sensor_batch_id` | 正整数 | 该传感器内部的当前航迹批号 |
| `platform_fusion_batch_id` | 非负整数 | 所属平台融合批号；独立盲区输出固定为0 |
| `last_association_time` | 标量或NaN | 最近成功关联证据的物理采样时刻，单位s |
| `association_count` | 非负整数 | 该绑定累计获得的关联/归属支持次数，不是概率 |

统一编号约定：

| `sensor_id` | `sensor_name` | 来源 |
|---:|---|---|
| 1 | `radar` | 本机雷达 |
| 2 | `eoir` | 本机光电红外 |
| 3 | `esm` | 本机电子支援 |
| 4 | `iff` | 本机敌我识别/ADI来源 |
| 5 | `tcas` | 本机空中防撞 |
| 6 | `adsb` | 本机ADS-B |
| `6+k` | `groundk` | 第 `k` 个地面雷达数据链 |

必须特别注意：

- 地面航迹的正式身份是 `(station_id, station_track_id)`，对应绑定表中的
  `(sensor_id-6, sensor_batch_id)`。
- 不同地面站都可能存在“批号1”；禁止只用 `sensor_batch_id` 跨站匹配。
- `sensor_batch_id` 不是 `system_tracks.id`，也不是物理目标真值ID。
- 平台直接关联或平台接管后的地面绑定，`platform_fusion_batch_id` 等于该平台
  航迹的 `id`。
- 独立盲区航迹没有平台批号，故该字段严格为0；不能写入20000以上盲区ID。

查找某一地面站绑定的示例：

```matlab
stationId = 2;
bindings = track.sensor_batch_bindings;
index = find([bindings.sensor_id] == 6 + stationId, 1);
if ~isempty(index)
    stationTrackId = bindings(index).sensor_batch_id;
    lastSampleTime = bindings(index).last_association_time;
end
```

## 6. `datalink_attribute_reports`：地面属性的权威入口

地面数据链属性没有缝入 `sensor_attrs`。每个有效地面来源单独发布一项报告：

| 字段 | 类型/单位 | 含义 |
|---|---|---|
| `station_id` | 正整数 | 雷达站真实编号 |
| `station_name` | char/string | 如 `ground2` |
| `station_track_id` | 正整数 | 该站内部航迹批号；必须与 `station_id` 组合解释 |
| `source` | char/string | 如 `GR2_datalink_8` |
| `sample_time` | s | 雷达站形成并发送该航迹样本的物理时刻 |
| `last_rx_time` | s或NaN | 该报文在体系模块被接收/消费的时刻 |
| `association_count` | 非负整数 | 当前关系累计获得的支持次数 |
| `rcs` | m²或-1 | 该站原始RCS属性；-1表示未知 |
| `type_code` | 编码或-1 | 该站原始目标类型编码；-1表示未知 |
| `friendfoe` | 编码或-1 | 该站原始敌我属性；-1表示未知 |
| `military` | 编码或-1 | 该站原始军民属性；-1表示未知 |

编码配置以 `fusion/recognition_v2/recognition_v2_config.m` 为准：

- `type_code`：1战斗机、2非战斗机、3导弹、4舰船、5其它、0未知；
- `friendfoe`：1敌方、2我方、3友方、0未知；
- `military`：1军用、2民用、0未知；
- 数据链报告中的 `-1` 表示该来源没有提供有效值，不等同于编码0“来源明确报告
  为未知”。下游在融合证据时应区分这两种情况。

### 6.1 属性处理原则

- 列表中的每项都是一个地面站的原始报告副本。
- 体系融合模块不对 `rcs` 求平均，不对类别、敌我或军民属性投票。
- 不使用另一个站的值填补当前站的缺失属性。
- 综合识别应将 `ground1`～`ground10` 当作相互独立的信源，再在识别模块内部
  按各自置信度完成证据融合。
- `association_count` 反映关联关系累积，不是识别属性的置信度，不能直接当作
  D-S质量值。

## 7. `sensor_attrs`：只承载平台级机载属性

顶层字段稳定为：

```matlab
sensor_attrs.radar_info
sensor_attrs.eoir_info
sensor_attrs.esm_info
sensor_attrs.adi_info
sensor_attrs.tcas_info
sensor_attrs.adsb_info
sensor_attrs.iff_code
```

平台航迹中的这些子字段来自平台融合模块，可能为 `[]` 或对应属性struct。
盲区航迹也保留同名模板以维持结构兼容，但其中使用空值、`-1`、空字符串或
`valid=false`，不代表地面站没有上报属性；地面属性仍应到
`datalink_attribute_reports` 中读取。

禁止为了“方便识别”直接把某个地面站属性覆盖到平台 `sensor_attrs`，否则会：

- 丢失属性来自哪个地面站；
- 把多个站的冲突意见压成一个不可追溯结论；
- 破坏平台属性与数据链属性的信源独立性；
- 让属性解除关联后仍可能残留旧值。

## 8. 属性缝合与解除缝合的时间逻辑

### 8.1 平台航迹的直接数据链缝合

只有 `(station_id, station_track_id, platform_id)` 关联假设达到确认条件，且未
超时、未被持续复核判为失效时，该地面成员才会写入平台航迹的：

- `sensor_batch_bindings`；
- `datalink_attribute_reports`；
- `contributing_sources`。

平台运动状态、协方差和 `sensor_attrs` 在此过程中保持不变。每个仿真步都会先
移除旧地面投影，再根据当前仍有效的确认账本重建，因此确认被打破、来源超时或
批号切换后，旧属性会在下一次输出中自然解除，不会永久残留。

### 8.2 盲区航迹的多站属性集合

盲区聚类确认后，全部活动确认成员各自形成一项绑定和一项属性报告。多站属性
仍保持分列，不做投票或平均。运动状态只采用在线评分选出的最佳来源，并预测到
当前体系时刻；其他成员提供归属和属性支持，但不参与CI或位置平均。

成员归属失效或超时后，其绑定和属性报告从后续输出消失。若整条盲区航迹不再
满足发布条件，则该 `id` 暂停或终止对外输出。

### 8.3 平台—盲区接管

当同一地面复合成员同时获得“属于某盲区航迹”和“属于某平台航迹”的双账本
确认后，盲区航迹进入 `platform_owned`：

- 原20000以上盲区航迹停止单独出现在 `system_tracks` 中；
- 其仍有效的地面成员可以投影到所有者平台的绑定、属性报告和贡献来源；
- 盲区内部状态继续影子维护，不删除原盲区ID；
- 平台确认支持消失后，所有权解除；只要盲区航迹仍存活，它会以原ID重新发布。

因此，下游看到盲区 `id` 暂时消失、随后以同一ID恢复，可能是所有权切换，不应
自动判断为目标销毁和新生。

## 9. 综合识别模块的推荐接入方式

### 9.1 主循环

```matlab
for trackIndex = 1:numel(system_tracks)
    track = system_tracks(trackIndex);

    % 1. 跨帧正式主键
    batchId = track.id;

    % 2. 运动学输入
    positionEcef = reshape(track.pos_ecef, 1, 3);
    velocityEcef = reshape(track.vel_ecef, 1, 3);
    covariance = track.cov;

    % 3. 机载属性
    onboardAttrs = track.sensor_attrs;

    % 4. 各地面站独立属性
    groundReports = track.datalink_attribute_reports;
    for reportIndex = 1:numel(groundReports)
        report = groundReports(reportIndex);
        sourceName = sprintf('ground%d', report.station_id);
        % 将report的有效属性映射到该sourceName对应的识别信源。
    end
end
```

### 9.2 必须遵守的关联规则

1. 跨帧识别历史按 `track.id` 管理，不按数组下标管理。
2. 同一帧的 `identity(i)` 可以与 `system_tracks(i)`按调用顺序对应，但跨帧必须
   再用体系 `id` 校验。
3. 传感器局部历史若需要独立管理，使用：
   - 机载：`(sensor_id, sensor_batch_id)`；
   - 地面：`(station_id, station_track_id)`。
4. 不允许只按地面 `station_track_id` 合并，因为不同站的批号会重复。
5. 不使用 `source`字符串解析数值身份；正式身份来自绑定表和报告字段。
6. 不使用 `target_id_true` 建立批号、补齐属性或纠正识别结果。

### 9.3 有效值判断

```matlab
hasType = isfinite(report.type_code) && report.type_code >= 0;
hasFriendFoe = isfinite(report.friendfoe) && report.friendfoe >= 0;
hasMilitary = isfinite(report.military) && report.military >= 0;
hasRcs = isfinite(report.rcs) && report.rcs >= 0;
```

对于缺失属性，应让该信源在该维度保持“无证据”，不要把 `-1` 直接送入类别
BPA，也不要擅自用平台或其他地面站的值替换。

## 10. 当前综合识别代码中的已知兼容点

这一节描述**当前代码事实**，不是推荐的新接口语义。本次体系融合迁移按约定
没有修改综合识别模块。

### 10.1 识别批号仍优先读取了真值探针

当前下面两个函数的 `get_recognition_batch_id` 都优先读取
`track.target_id_true`，缺失时才回退到 `track.id`：

- `fusion/run_identification.m`；
- `fusion/recognition_v2/build_recognition_input_v2.m`。

这属于现有仿真评估逻辑，不属于 `system_tracks` 的生产接口契约。若要建立不依赖
真值的综合识别，应在识别模块的独立修改中统一改为以 `track.id` 为主键，同时
重新核对历史缓存迁移策略。本说明不对现有识别代码做该修改。

### 10.2 地面属性报告尚未完整接入17信源输入

当前 `build_recognition_input_v2` 已预留 `ground1`～`ground10` 十个信源，但其
`fill_ground_source` 仍尝试从 `sensor_attrs.ground_radar_info` 或
`sensor_attrs.ground_info` 读取单个聚合值。最新 `system_tracks` 不再生成这种
不可追溯的聚合地面属性，而是把每个站的属性放在
`datalink_attribute_reports` 中。

因此，负责综合识别的同事接下来应在识别输入适配层完成以下工作：

1. 遍历 `datalink_attribute_reports`；
2. 按 `station_id` 映射到对应的 `ground1`～`ground10`；
3. 只复制该报告中有效的 `rcs/type_code/friendfoe/military`；
4. 保留各站独立证据，不先做跨站投票或覆盖；
5. 用 `track.id` 作为该体系目标的识别批号；
6. 用复合站级身份维护可选的来源级历史，防止跨站同批号串线。

建议修改识别适配器，而不是反向修改体系融合模块把地面属性塞回
`sensor_attrs`。这样才能保留来源可追溯性和解除缝合语义。

### 10.3 原始量测历史仍使用真值分组

`run_identification.m` 当前还会从 `preprocessed` 原始量测中读取
`detection.target_id_true` 更新识别历史。这同样是已保留的仿真专用行为，不能
据此推断 `system_tracks` 的正式主键语义。其生产化处理应与上一项批号改造一起
单独设计和验证。

## 11. 接入前检查清单

- [ ] 用 `system_tracks(i).id` 建立目标识别历史。
- [ ] 用 `numel` 遍历，不依赖数组形状或数组顺序。
- [ ] 平台/盲区通过 `source` 判断，20000编号只作一致性校验。
- [ ] 将 `status` 纳入是否参与识别的策略；不要假设全部输出都是confirmed。
- [ ] 机载属性从 `sensor_attrs` 读取。
- [ ] 地面属性从 `datalink_attribute_reports` 逐站读取。
- [ ] 地面局部身份始终使用 `(station_id, station_track_id)`。
- [ ] 将 `-1` 当作无证据，不当作类别编码。
- [ ] 不把 `association_count` 直接当成属性置信度。
- [ ] 不用 `target_id_true` 建批号、做识别或修正结果。
- [ ] 允许盲区ID因平台接管暂时消失并以同一ID恢复。
- [ ] 对跨帧 `id` 消失、重现和 `status` 变化制定明确的历史老化规则。

## 12. 权威代码位置

- 体系级统一输出组装：[`fusion/run_system_fusion.m`](../fusion/run_system_fusion.m)
- 盲区输出组装：[`fusion/system_fusion/assemble_blind_system_tracks.m`](../fusion/system_fusion/assemble_blind_system_tracks.m)
- 平台接管后的地面贡献投影：[`fusion/system_fusion/apply_platform_owned_blind_contributions.m`](../fusion/system_fusion/apply_platform_owned_blind_contributions.m)
- 平台—盲区所有权状态机：[`fusion/system_fusion/update_platform_blind_handover.m`](../fusion/system_fusion/update_platform_blind_handover.m)
- 当前综合识别入口：[`fusion/run_identification.m`](../fusion/run_identification.m)
- 当前17信源输入适配：[`fusion/recognition_v2/build_recognition_input_v2.m`](../fusion/recognition_v2/build_recognition_input_v2.m)
- 当前识别编码配置：[`fusion/recognition_v2/recognition_v2_config.m`](../fusion/recognition_v2/recognition_v2_config.m)

若实现与本文发生不一致，以 `run_system_fusion.m` 的12字段白名单模板、平台输出
清洗段和 `assemble_blind_system_tracks.m` 的盲区模板为最终依据。
