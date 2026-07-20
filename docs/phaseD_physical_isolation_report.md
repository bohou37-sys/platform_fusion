# Phase D 实施报告：体系级融合物理隔离重构与盲推外推 (Dead Reckoning)

> **文档版本**: V1.0
> **完成日期**: 2026-07-17
> **修改文件**: `fusion/run_system_fusion.m` (1310 → 1443 行)
> **新增文件**: `tests/test_phaseD_smoke.m` (~170 行)
> **架构模式**: T2TA (纯关联 + 属性旁路缝合) — 本次重构不改变该模式
> **关联文档**: `docs/phaseB_implementation_plan.md`, `docs/phaseC_implementation_report.md`

---

## 目录

1. [任务背景与问题定义](#1-任务背景与问题定义)
2. [漏洞机理分析：为什么这是"上帝视角"](#2-漏洞机理分析)
3. [方案设计与三轮迭代决策记录](#3-方案设计与三轮迭代决策记录)
4. [详细实施内容（6 个编辑点）](#4-详细实施内容)
5. [关键数据结构与时间语义](#5-关键数据结构与时间语义)
6. [埋点兼容性推理（4 个分析文件）](#6-埋点兼容性推理)
7. [冒烟测试与验证结果](#7-冒烟测试与验证结果)
8. [遗留事项与后续建议](#8-遗留事项与后续建议)

---

## 1. 任务背景与问题定义

### 1.1 仿真设定的物理约束

体系级融合的战术设定是：地面雷达站通过数据链向载机传输航迹情报，链路存在
**8 秒强制传输延迟**（加密/排队/中继），且报文为 **12 字段降维协议**（不含协方差矩阵）。
载机对地面情报的一切认知，都必须经由这条受限链路获得。

### 1.2 被修复的架构 Bug

重构前的"模块六：输出组装"存在破坏物理隔离的严重缺陷：

```matlab
% 旧代码 (已删除): 直接跨模块读取无延迟的地面雷达实时数据库
confirmed_mask = [gr_tracks_db.hit_count] >= HIT_CONFIRM;
candidate_gr   = gr_tracks_db(confirmed_mask);
...
for k = 1:length(candidate_gr)
    if ~ismember(candidate_gr(k).id, t2tf_ground_ids)
        gr_confirmed(end+1) = candidate_gr(k);   % ← 零延迟直接输出!
    end
end
```

**后果**：地面雷达在 t≈3s 确认航迹（hit_count≥3 @ 1Hz）后，载机态势图**当步**就能
看到该盲区目标——而按物理设定，第一份数据链报文要到 **t=16s**（t=8s 打包 + 8s 延迟）
才可能到达。载机凭空提前了 13 秒获得情报，即"上帝视角"泄漏。

### 1.3 重构目标

1. **物理隔离**：彻底切断输出模块对 `gr_tracks_db` 的直接访问，盲区目标唯一情报源为数据链报文解包结果；
2. **接收端缓存**：建立独立的 `rx_gr_tracks` 持久化缓存，仅由解包报文喂入；
3. **盲推外推**：报文解包出的位置是采样时刻（8~16s 前）的旧位置，必须用报文速度做线性运动学补偿，对齐当前仿真时间步。

---

## 2. 漏洞机理分析

### 2.1 数据流对比

```
【旧架构 — 存在泄漏】
gr_tracks_db (地面站实时库, 无延迟)
    ├──→ pack_datalink_message → 8s延迟队列 → consume → 属性缝合   (合法通路)
    └──→ 模块六输出组装 → system_tracks                          (★ 非法通路: 零延迟直读)

【新架构 — 物理隔离】
gr_tracks_db (地面站实时库, 载机无权访问)
    └──→ pack_datalink_message → 8s延迟队列 → consume_datalink_packet
              ├──→ 属性旁路缝合 (已有, 不变)
              └──→ unpacked_array (第5返回值, 新增)
                        └──→ rx_gr_tracks (接收端缓存, 新增)
                                  └──→ 模块六: 超时清理 → 防重影抑制 → 盲推外推 → system_tracks
gr_tracks_db ──→ raw_gr_tracks (仅离线3D诊断, 严禁参与实时态势拼接)
```

### 2.2 时序泄漏量化

| 事件 | 旧架构时刻 | 新架构时刻 | 物理正确性 |
|---|---|---|---|
| 地面站确认航迹 (hit≥3) | t≈3s | t≈3s | 地面站本地事件 |
| 载机态势图出现该盲区目标 | **t≈3s** ❌ | **t=16s** ✅ | 首包 t=8s 发送 + 8s 延迟 |
| 目标位置的时间基准 | 实时 (0s 龄期) ❌ | 采样时刻 + 盲推补偿 ✅ | 位置对齐当前步, 龄期显式化 |

---

## 3. 方案设计与三轮迭代决策记录

方案经过三轮评审迭代，以下 6 项设计决策全部有明确的推理依据：

### 决策 1：解包逻辑上移（防盲区目标整包丢失）

**问题**：原 `consume_datalink_packet` 的 STEP 1 解包位于历史快照检查**之后**——
`hist_tracks` 为空（如仿真早期平台航迹为空）时整包丢弃，解包根本不执行。
在新架构下这意味着**恰恰在盲区目标最有价值的时刻**（本机什么都看不见时），报文被整包扔掉。

**决策**：STEP 1 及其依赖常量（`P_reconstructed`、`ref_lla`/`R_ned2ecef`）整体上移至
`hist_tracks` 检查之前。快照为空时仅跳过关联（STEP 2 起），`unpacked_array` 照常带出。

### 决策 2：早退分支防崩溃

**问题**：函数签名新增第 5 返回值后，报文为空的早期 return 分支若不赋值，
MATLAB 抛 `Output argument 'unpacked_array' not assigned` 运行时错误。

**决策**：空报文分支补 `unpacked_array = struct([]);`（空结构体数组锁定类型）。
快照为空的分支此时解包已完成，天然安全。

### 决策 3：双重时间语义（防 1 秒周期性闪断）

**问题**：若超时清理判据用报文采样时间 `.time`，会产生隐蔽的闪断：

```
采样 T=0  → T=8 到达, 缓存条目 time=0
采样 T=8  → T=16 到达, time 刷新为 8
但 T=15 时: current_time - time = 15 > T2TF_TIMEOUT(15s) → 条目被清除!
T=16 才重新入库 → 每个 8s 周期出现 ~1s 的航迹闪断
```

根因：数据天生自带 8s 滞后，按采样时间计算的实际存活窗口只剩 7s < 8s 刷新间隔。

**决策**：为缓存条目引入**双重时间**——

| 字段 | 语义 | 用途 |
|---|---|---|
| `.time` | 物理采样时间（来自报文） | 盲推外推的 dt 计算 |
| `.last_rx_time` | 网络接收时间（= 消费时的 current_time） | 15s 超时清理的**唯一**判据 |

物理含义也更正确："多久没收到报文"才是接收端可感知的量。

### 决策 4：缓存保留与输出抑制解耦（防评估期重影 + 防降级空窗）

**问题**：初版方案"ID 被 t2tf_db 接管缝合（confirmed==true）时从缓存剔除"存在两个缺陷：

1. **评估期重影**：M/N=2/3 滑窗需 2~3 个 8s 周期才 confirmed；期间条目既不被剔除、
   组装时也无过滤 → 同一目标出现"平台航迹 + 盲推航迹"双符号，持续可达 16~24s；
2. **降级空窗**：代码存在状态机降级闭环（滑窗不满足 M 时 `confirmed` 强制降回 false）；
   若已物理删除缓存条目，降级后要等下一个 8s 报文才能恢复独立输出。

**决策**（最终方案，甲方确认采纳）：

- **缓存清理只用一个判据**：`current_time - last_rx_time > T2TF_TIMEOUT`。**绝不做移交删除**——只要网络未超时，条目死死钉在缓存里充当数据锚点；
- **输出抑制放在组装环节**：遍历存活缓存组装时，跳过 ID 存在于 `t2tf_db` 中的条目（**不论 confirmed 与否**，与重构前 L286 防重影判据完全一致）。

三种情形全部优雅覆盖：评估期无重影（被抑制）、评估被拒后**当步立即**恢复独立输出、confirmed 降级后同样当步恢复。同时避免了"每包重新加入→每步移交删除"的无谓振荡。

### 决策 5：`raw_gr_tracks` 口径隔离（保护埋点契约）

**问题**：`run_fusion.m:228-229` 的 1Hz 3D 快照记录器硬依赖 `raw_gr_tracks` 为
gr_tracks_db 内部格式（`.state` 为 6×1 列向量）；Phase C.3 落盘日志同样依赖此格式，
且历史日志口径为"确认航迹子集"（hit_count ≥ 3）。

**决策**：`confirmed_mask` 过滤不删除，而是**降级隔离到诊断专用块**——仅用于产出
`raw_gr_tracks`（保持内部格式与确认口径），严禁参与 `system_tracks` 拼接。

### 决策 6：`tic` 计时器锚定（保护耗时统计口径）

**问题**：`algo_timer_start = tic` 原位于 STEP 1 之后，注释明言"跳过数据解包开销"。
若随解包一起上移，`algo_time_ms` 会悄悄计入解包开销，与历史数据失去可比性。

**决策**：`tic` 锚定在 STEP 2 之前（不随 STEP 1 走），耗时口径保持不变。

### 暂缓项：协方差盲推膨胀

盲推 8~16s 后静态协方差（σ_pos=150m）会偏乐观，理论上可做 `cov(1:3,1:3) += σ_v²·dt²·I`
膨胀。经讨论，鉴于 T2TA 架构下盲区航迹**不参与运动学融合、仅作态势补盲显示**，
遵循最小侵入原则暂缓，留待 Phase E。

---

## 4. 详细实施内容

### 4.1 编辑点一览

| # | 位置 | 变更 |
|---|---|---|
| 1 | persistent 声明区 | 新增第 11 个变量 `rx_gr_tracks`；修正陈旧的"共8个"注释为"共11个" |
| 2 | reset 区块 + 通用 isempty 初始化区块 | 双点位初始化 `rx_gr_tracks = struct([])`（空结构体数组锁类型，严禁 `[]`） |
| 3 | 模块三消费循环 | 接收第 5 返回值；每个解包目标构造临时 `entry` 补齐 `last_rx_time` 后写入缓存（新增/覆盖/类型锚定三路径） |
| 4 | `consume_datalink_packet` | 签名扩展至 5 返回值；STEP 1 + 依赖常量上移；早退分支补空赋值；`tic` 锚定 STEP 2 前 |
| 5 | 模块六 Step 6.1 | 真值抓取块重写注释为"物理隔离铁律"；删除旧 `gr_confirmed`/动态过滤循环；Phase C.3 落盘块**原样保留** |
| 6 | 模块六 Step 6.2/6.3 | 新增缓存超时清理 + 防重影抑制 + 盲推组装；字段对齐循环保留，`n_gr` 改基于新 `gr_system_tracks` |
| 7 | 文件头文档 | 新增 Phase D 章节；输出说明更新（盲区航迹 `.time = current_time`；`raw_gr_tracks` 契约显式化） |

### 4.2 核心代码：模块三缓存刷新

```matlab
% ---- [Phase D] 刷新接收端盲区目标缓存 rx_gr_tracks ----
for upi = 1:length(unpacked_array)
    entry = unpacked_array(upi);
    entry.last_rx_time = current_time;  % 先补齐字段再赋值, 防 dissimilar structures 崩溃

    rx_idx = [];
    if ~isempty(rx_gr_tracks)
        rx_idx = find([rx_gr_tracks.id] == entry.id, 1);
    end

    if ~isempty(rx_idx)
        rx_gr_tracks(rx_idx) = entry;       % 已存在: 覆盖更新
    elseif isempty(rx_gr_tracks)
        rx_gr_tracks = entry;               % 首元素: 类型锚定
    else
        rx_gr_tracks(end+1) = entry;        % 追加
    end
end
```

要点：`rx_gr_tracks` 条目比 `unpacked_array` 多一个 `last_rx_time` 字段，直接
`rx_gr_tracks(idx) = unpacked_array(i)` 会触发 MATLAB "dissimilar structures" 崩溃，
必须先构造字段完备的临时变量再赋值——覆盖与追加两条路径统一处理。

### 4.3 核心代码：模块六 Step 6.2/6.3

```matlab
% --- Step 6.2: 接收端缓存清理 (仅网络超时, 无移交删除) ---
if ~isempty(rx_gr_tracks)
    stale_mask = (current_time - [rx_gr_tracks.last_rx_time]) > T2TF_TIMEOUT;
    rx_gr_tracks(stale_mask) = [];
end

% --- Step 6.3: 盲区航迹组装 + 盲推外推 (Dead Reckoning) ---
for rxi = 1:n_rx
    rx = rx_gr_tracks(rxi);
    if ismember(rx.id, t2tf_ground_ids)   % 防重影抑制 (不论 confirmed 与否)
        continue;
    end
    n_out = n_out + 1;
    dt_dr = current_time - rx.time;       % 物理时差 (采样时间语义, 8~16s)

    tmp_tracks(n_out).id       = rx.id;
    tmp_tracks(n_out).time     = current_time;                          % 时间戳刷新
    tmp_tracks(n_out).pos_ecef = rx.pos_ecef(:)' + rx.vel_ecef(:)' * dt_dr;  % 盲推补偿
    tmp_tracks(n_out).vel_ecef = rx.vel_ecef(:)';                       % 速度保持
    tmp_tracks(n_out).cov      = rx.cov;                                % 协方差透传
    ...
    % sensor_attrs 从报文扁平字段重建 (sentinel -1/'' 原样透传, 不做推断)
end
```

要点：

- `(:)'` 强制 1×3 行向量，与 `platform_tracks` 字段格式对齐；
- `sensor_attrs` 以 base 结构（`adsb_info/iff_code/esm_info`）为底重建，合并报文扁平属性（`rcs/type_code/iff_code/model_name`），维持下游 `run_identification` 兼容；
- 原有 `gr_missing`/`sys_missing` 动态字段对齐补齐循环**完整保留**，防止水平拼接崩溃。

### 4.4 T2TA 战术约束合规确认

本次重构严格维持既有铁律：

- ✅ 平台航迹运动学状态（`pos_ecef`/`vel_ecef`/`cov`）不被地面数据链修改（盲推只作用于盲区航迹自身）；
- ✅ 12 字段协议不变，属性 sentinel 值 `-1`/`''` 不做推断；
- ✅ 8s 强制延迟不变，单帧快照语义不变；
- ✅ 地面航迹 `.id ≥ 20000` 编号规则不变。

---

## 5. 关键数据结构与时间语义

### 5.1 `rx_gr_tracks` 条目字段（12 字段）

| 字段 | 来源 | 说明 |
|---|---|---|
| `pos_ecef` | 报文 WGS84 → ECEF | 采样时刻位置（旧位置） |
| `vel_ecef` | 报文 speed/heading/pitch → NED → ECEF | 盲推速度向量 |
| `cov` | 静态重构 diag(150²,30²) | 6×6 |
| `id` | 报文 | 地面航迹号 (≥20000) |
| `time` | 报文 | **物理采样时间** → 盲推 dt |
| `last_rx_time` | 消费时 current_time | **网络接收时间** → 超时清理 |
| `rcs / type_code / iff_code / model_name` | 报文 | 属性 (sentinel 透传) |
| `source` | `GR_datalink_<id>` | 来源标签 |
| `target_id_true` | 报文 | 上帝探针（仅离线评估） |

### 5.2 生命周期时序（8s 间隔 / 8s 延迟 / 15s 超时）

```
t=0    地面站采样 → 打包
t=8    首包到达 → 入缓存 (time=0, last_rx=8) → [若非 t2tf_db 成员] 当步开始盲推输出
t=8~16 每步盲推: pos(t) = pos(0) + vel·t   (dt 从 8s 增长到 16s)
t=16   第二包到达 → 覆盖更新 (time=8, last_rx=16) → dt 回落至 8s
...    周期循环, 输出连续无闪断
t=X    地面站丢失目标 → 报文不再携带 → last_rx 停止刷新
t=X+15 网络超时 → 缓存剔除 → 态势图移除 (载机可感知的最快移除时刻)
```

---

## 6. 埋点兼容性推理

重构前对 track-master 根目录下 4 个结果分析文件做了完整数据链路推理，结论：**全部无影响**，前提是 4 条保护性契约（已全部在实施中固化）。

### 6.1 数据依赖图谱与影响结论

| 分析文件 | 消费数据 | 埋点产地 | 影响 |
|---|---|---|---|
| `analyze_algorithm_time.m` | `t2tf_metrics_log.mat` (.time/.algo_time_ms) | consume 内 `eval_stat` | 无 — `tic` 锚定 STEP 2 前，口径不变 |
| `T2TA_Correct_associationate_rate.m` | `t2tf_micro_log.mat` (9字段) | consume STEP 2~4 | 无 — 关联逻辑一行未改 |
| `T2TA_tracks_analyze.m` | micro_log + `t2tf_3d_spatial_log.mat` + lite | consume 埋点 + run_fusion 1Hz 快照 | 无 — `raw_gr_tracks` 内部格式契约保持 |
| `Ground_station_tracks_analyze.m` | `t2tf_raw_gr_log.mat` + lite | 模块六 Phase C.3 落盘块 | 无 — 落盘块原样保留 |

### 6.2 四条保护性契约

1. `raw_gr_tracks` 输出保持内部格式（`.state` 6×1 列向量）确认航迹子集，严禁参与 `system_tracks` 拼接；
2. Phase C.3 1Hz 落盘块（含 persistent `last_raw_log_time`）原样保留在模块六重写版中；
3. `tic` 保持在解包之后、STEP 2 之前；
4. 提前 return 分支的 `eval_stat`/`micro_events` 空返回语义不变（另补 `unpacked_array` 空赋值）。

### 6.3 决定性事实

**四个分析文件没有任何一个消费 `system_tracks` 或盲区 `gr_system_tracks`**——盲推外推只改变实时态势输出，不流入任何离线分析数据。防重影抑制策略的取舍（解耦方案）对埋点同样零影响。

---

## 7. 冒烟测试与验证结果

### 7.1 测试设计（`tests/test_phaseD_smoke.m`）

- **场景**: `scenario_crossing_groups20`（20 目标双组垂直交叉）+ 手工追加 1 个**纯盲区目标**（id=99）：距本机约 200km（超出全部机载传感器量程：雷达 RCS 自适应 ~41km@60m²、光电 31km、TCAS 82km），无 IFF/ADS-B、非辐射源，仅地面雷达（600km 威力）可见；
- **时长**: 40s @ 50Hz（2000 步），覆盖 3 个完整数据链周期（首包 t=16 到达，后续 t=24/32）；
- **驱动**: 无头复刻 `simulation_gui.m` 主循环调度（run_ground_truth → run_sensor_models → run_ground_radar_models → run_preprocessing → 融合子链）；
- **占位规避**: 因 `run_platform_fusion` 为占位实现（上帝视角为所有真相目标建航迹，不检查可见性），测试中手动剔除 99 号平台航迹，模拟"机载完全看不到"的真实盲区语义。

### 7.2 三项断言与结果

| 断言 | 内容 | 结果 |
|---|---|---|
| **断言1 物理隔离** | t < 16s（首包到达前）`system_tracks` 中不得出现任何 id≥20000 盲区航迹（旧代码会在 t≈3s 泄漏） | ✅ 全程零泄漏 |
| **断言2 盲推外推** | 相邻步同 id 盲区航迹位移 ≈ `vel_ecef × dt`（速度未被新报文刷新时），且 `.time == 当前时刻` | ✅ 1197 次校验，最大位移残差 **1.14×10⁻⁹ m**（纯浮点噪声） |
| **断言3 埋点完整** | 5 个数据文件生成 + `raw_gr_log` 内部格式校验 | ✅ 全部存在，38 帧，`state` 尺寸 [6×1] |

### 7.3 附加观测

- **无闪断验证**: 盲区航迹自 t=16s 起累计输出 **1201 次** ≈ (40−16)/0.02 + 1 步，即**每一步都连续输出**——直接证明 `last_rx_time` 双重时间方案消灭了按采样时间超时会产生的每周期 1s 闪断；
- **防重影验证**: 其余 20 个地面航迹（均有对应平台航迹、进入 t2tf_db）全程被正确抑制，仅盲区目标独立输出；
- **静态分析**: `checkcode` 无语法错误，全部警告为重构前既有模式（预分配提示等），无一来自新增代码。

---

## 8. 遗留事项与后续建议

| # | 事项 | 说明 |
|---|---|---|
| 1 | **平台内融合正式实现** | `run_platform_fusion` 仍为占位（上帝视角建所有目标航迹）→ 完整 GUI 仿真中所有地面航迹都会被防重影抑制，盲推航迹 0 输出。**这是占位模块的已知局限，不是 Phase D 缺陷**；平台内融合正式实现（尊重传感器可见性）后，盲推航迹将在完整链路中自然出现 |
| 2 | 协方差盲推膨胀 | `cov(1:3,1:3) += σ_v²·dt²·I` 可选增强，经讨论按最小侵入原则暂缓（盲区航迹仅态势显示，不参与下游融合），留待 Phase E |
| 3 | 盲区航迹机动目标误差 | 线性 CV 盲推对机动目标在 8~16s 窗口内误差会增长，这是 12 字段协议（无加速度/无协方差）下的物理诚实结果，符合战术设定 |
| 4 | Phase E 候选 | IMM 多模型前推 / 过程噪声补偿 / P_12 互协方差估计（延续 2026-07-14 规划） |

---

## 附录 A：修改前后行为对照速查

| 维度 | 重构前 | 重构后 |
|---|---|---|
| 盲区目标情报源 | `gr_tracks_db` 直读（零延迟）❌ | 数据链报文解包 → `rx_gr_tracks` ✅ |
| 盲区目标首次可见 | t≈3s ❌ | t=16s ✅ |
| 盲区航迹位置龄期 | 地面站实时值（隐含上帝视角）❌ | 采样值 + 盲推补偿至当前步 ✅ |
| 盲区航迹 `.time` | 地面站量测时间 | `current_time`（已对齐） |
| 缓存/输出生命周期 | 随 gr_tracks_db 即时增删 ❌ | 网络超时清理（15s）+ 组装时 t2tf_db 抑制 ✅ |
| 平台无历史快照时 | 报文整包丢弃（盲区丢失）❌ | 解包带出，盲区照常入缓存 ✅ |
| 防重影判据 | t2tf_db 成员资格（不论 confirmed） | 相同（语义保留，位置移至组装环节）✅ |
| `raw_gr_tracks` | 确认航迹子集，内部格式 | 相同（诊断专用，契约不变）✅ |
| 4 个离线分析文件 | — | 数据链路逐一验证，零影响 ✅ |

## 附录 B：persistent 变量清单（11 个）

| # | 变量 | 引入阶段 | 用途 |
|---|---|---|---|
| 1 | `gr_tracks_db` | Phase A | 地面雷达航迹数据库（地面站侧） |
| 2 | `gr_next_id` | Phase A | 地面航迹 ID 生成器（≥20000） |
| 3 | `datalink_queue` | Phase B | 8s 延迟环形队列（容量10） |
| 4 | `datalink_next_tx` | Phase B | 下次数据链发送时刻 |
| 5 | `history_buffer` | Phase B | 1500 帧平台航迹历史缓冲（30s@50Hz） |
| 6 | `t2tf_db` | Phase B | M/N 关联假设数据库 |
| 7 | `t2tf_eval_metrics` | Phase C | 宏观统计（expected/correct/rejected/false_alarm/algo_time_ms） |
| 8 | `t2tf_micro_logs` | Phase C | 9 字段微观事件日志 |
| 9 | `t2tf_raw_gr_logs` | Phase C.3 | 全量地面确认航迹落盘 |
| 10 | `last_raw_log_time` | Phase C.3.1 | 1Hz 落盘时间锁 |
| 11 | **`rx_gr_tracks`** | **Phase D** | **接收端盲区目标缓存（载机侧，物理隔离）** |
