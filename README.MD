# 空域仿真与多传感器融合追踪系统

> 本文档为面向用户的快速上手与使用手册。
> 完整架构/接口/开发进度见 [`claude.md`](claude.md)；面向其他模块开发者的数据流与结构体详细文档见 [`PROJECT_WORD_PLAN.md`](PROJECT_WORD_PLAN.md)。

## 概述

本项目是一个基于 MATLAB 的多源异构传感器数据融合仿真平台。系统模拟机载平台在空域中通过多种传感器（雷达、光电告警、雷达告警/ESM、ADI、ADS-B、TCAS）获取飞行目标信息，经过数据预处理、航迹关联与融合，生成统一的目标航迹，并进行综合识别与威胁评估。

### 应用场景

一个典型场景：一架载机（本机）在空域中飞行，需要获取周围所有飞行目标的信息。本机搭载的机载雷达、光电告警、雷达告警(ESM)、ADI等传感器以及地面雷达/数据链、ADS-B、TCAS等系统分别产生观测数据，系统将这些异构数据融合为统一航迹，最终输出空情态势图和威胁评估结果。

## 功能特性

- **多传感器仿真**：支持雷达、光电告警、雷达告警(ESM)、ADI、ADS-B、TCAS 六类传感器的高保真仿真，参数按《信源性能参数0611》对齐
- **多目标运动模型**：支持匀速(CV)、匀加速(CA)、协调转弯(CT)及组合机动模型
- **数据预处理**：坐标系统一转换、时间同步、数据格式标准化、系统误差校正
- **航迹融合**：支持 EKF/UKF/PF 滤波、多种数据关联和航迹融合算法
- **综合识别**：基于 ADS-B → ADI → 雷达告警(ESM) → 航迹序列的多层级目标识别
- **威胁评估**：基于目标属性、类型和运动特征的多层级威胁评估
- **可视化**：3D 场景展示、航迹对比、传感器覆盖范围可视化
- **性能评估**：RMSE、关联准确率、航迹管理指标、识别率等量化评估

## 系统架构

系统采用 **分层解耦的模块化架构**，共五层：

```
┌───────────────────────────────────────────────┐
│          simulation_gui.m (仿真主控GUI)          │
├───────────────────────────────────────────────┤
│  第1层: 地理与态势真相层 (Ground Truth Layer)    │
│    实体建模 → 运动轨迹生成 → 坐标系管理          │
├───────────────────────────────────────────────┤
│  第2层: 传感器观测模型层 (Sensor Model Layer)    │
│    雷达/光电/ESM/IFF/ADS-B/TCAS 仿真模型       │
├───────────────────────────────────────────────┤
│  第3层: 数据处理与对齐层 (Pre-processing Layer)  │
│    坐标转换 → 时间同步 → 格式统一 → 误差校正     │
├───────────────────────────────────────────────┤
│  第4层: 融合与评估算法层 (Fusion Layer)          │
│    航迹关联 → 状态估计 → 航迹融合 → 识别/威胁    │
├───────────────────────────────────────────────┤
│  第5层: 结果评估与呈现 (Evaluation Layer)        │
│    动态可视化 → 量化性能评估 → 报告生成           │
└───────────────────────────────────────────────┘
```

## 目录结构

```
track/
├── simulation_gui.m            # 仿真主控GUI入口
├── PROJECT_WORD_PLAN.md        # 面向其他模块开发者的数据流/接口文档
├── claude.md                   # 项目完整架构、规范、进度
├── config/                     # 配置文件
│   ├── default_sim_config.m    # 仿真参数
│   ├── sensor_params.m         # 传感器参数
│   └── target_database.m       # 目标型号数据库
├── scenarios/                  # 预定义/随机场景
│   └── scenario_random_airspace.m
├── ground_truth/               # 第1层：真相层
│   ├── entity_models/          # 实体建模
│   ├── motion_models/          # 运动模型 (CV/CA/CT)
│   └── coordinate/             # 坐标系管理与转换
├── sensor_models/              # 第2层：传感器层
├── preprocessing/              # 第3层：预处理层
├── fusion/                     # 第4层：融合层；run_system_fusion保留为体系入口
│   └── system_fusion/          # 多站体系级融合专用生产功能函数
├── platform_fusion/            # 第4层扩展：在线原生量测融合核心引擎 (30+文件)
├── visualization/              # 可视化工具
├── evaluation/                 # 性能评估
├── utils/                      # 通用工具函数
├── tests/                      # 单元测试 (Phase D 冒烟测试)
├── docs/                       # 设计报告 (Phase A/B/C/D) + 样例数据 + 参考文档
└── results/                    # 仿真结果输出
```

## 环境要求

- **MATLAB** R2020b 或更高版本
- 推荐工具箱：
  - Aerospace Toolbox（坐标系转换）
  - Signal Processing Toolbox（信号处理）
  - Statistics and Machine Learning Toolbox（统计分析）

## 快速开始

### 1. 克隆项目

```bash
git clone <repository-url>
cd track
```

### 2. 在 MATLAB 中打开项目

```matlab
cd('D:/track');
addpath(genpath(pwd));
```

### 3. 运行仿真 (推荐: 图形界面)

```matlab
simulation_gui
```

在 GUI 的 **目标配置** 区选择场景类型后点击 **"生成场景"**：
默认 **"随机场景"** 按《仿真场景设置》生成密集空域目标，**"批数"** 字段控制目标批数(50~100)；
**"20目标交叉"** 固定生成两组各10批、四横四竖棋盘式主航迹、90度有界交叉的调试场景；相邻主线间距约1km，第2、第4条横向主线各含一对高度相差约1km的副航迹。结构化场景的编队中心按种子随机部署在本机周边 1~80km 的任意方位，高度范围8~10km、敌我固定10:10。
**"场景配置"** 按钮可调整随机场景各类型高度/速度/RCS 范围。

### 4. 命令行生成场景

```matlab
sim_config = default_sim_config();
[ownship, targets, sensor_config] = scenario_random_airspace(sim_config);      % 默认随机场景
[ownship, targets, sensor_config] = scenario_crossing_groups20(sim_config);    % 20目标四横四竖棋盘式交叉场景
[ownship, targets, sensor_config] = scenario_crossing_close_groups20(sim_config); % 20目标双组近距交叉场景
[ownship, targets, sensor_config] = scenario_parallel_separated_groups20(sim_config); % 20目标纯平行场景
ground_truth = run_ground_truth(ownship, targets, sim_config);
```

## 传感器说明

> 参数与可测量要素依据《信源性能参数0611(外发版)》对齐, 见 `config/sensor_params.m` (均为GUI可配默认值)。

| 传感器(信源) | 类型 | 输出信息 | 探测距离/覆盖 | 特点 |
| --- | --- | --- | --- | --- |
| 雷达 (多功能雷达) | 主动 | 距离、方位、俯仰、径向速度、目标类型分组 | ≥20km@5m²(RCS自适应), 前方±90°/俯仰±30° | 主动辐射易暴露 |
| 光电告警 | 被动 | **仅方位、俯仰** | 80km, 方位360°/俯仰-90~+60° | 高角度精度，无测距 |
| 雷达告警 (ESM) | 被动 | **仅方位** + 辐射源特征/敌我/型号 | 视距, 方位360°/俯仰±30° | 远距离截获，仅探测辐射源 |
| ADI | 协同 | **仅飞机位置(经纬高)** | ≥80km | 友军军机位置上报，不报敌我/型号 |
| ADS-B | 被动接收 | 位置、速度、高度、航班号 | ≥80km | 高精度，民航为主 |
| TCAS | 协同 | 相对距离、高度、方位 + TA/RA | ≥80km, 俯仰-15~+20° | 防撞专用 |
| 地面雷达/数据链 | 数据链 | 目标航迹全要素 | 600km, 发送时延<10s | JIDS/HF/VU/卫通 |

## 目标类型

| 对外类型 | 代表物理型号 | 典型速度 | 典型高度 |
| --- | --- | --- | --- |
| 战斗机(1) | F-16 | 1224 km/h | 15240 m |
| 非战斗机(2) | AH-64 / P-3C / B737 / MQ-9 / Y-20 / KJ-2000 | 按物理档案 | 按物理档案 |
| 导弹(3) | BrahMos | 3060 km/h | 15000 m |
| 舰船(4) | 手动配置 | 按配置 | 按配置 |
| 其它(5) | 手动配置 | 按配置 | 按配置 |

> 默认随机场景 `scenario_random_airspace` 在探测范围内(默认水平≤80km)随机生成 50~100 批目标，
> 对外类型仅为战斗机、非战斗机、导弹、舰船、其它；默认物理档案生成的目标分别映射为非战斗机、战斗机与导弹，敌我属性独立于目标类型，
> 并保证至少一组交叉航迹与一组平行贴近航迹；各类型高度/速度/RCS 范围在 GUI "场景配置" 中可调。

## 参数配置

### 传感器参数

在 `config/sensor_params.m` 中配置各传感器参数：

```matlab
% 示例：雷达基准探测距离 (RCS自适应, R∝RCS^0.25)
radar_params.ref_range = 20e3;   % @ 5 m^2, 上限 max_range=20e3

% 示例：雷达告警(ESM)方位精度
esm_params.sigma_az = 11;        % deg
```

> 所有传感器参数在 GUI 中通过各传感器 **⚙** 配置按钮即可修改 (无需改源码)。

### 目标配置

在场景文件 `scenarios/*.m` 中配置目标：

```matlab
% 示例：创建一个敌方F-16目标
target = create_target(1, 1, 1, [39.0, 116.0, 10000], [200, 0, 0], 5, 'CV', waypoints);
```

### 仿真参数

在 `config/default_sim_config.m` 中调整：

```matlab
sim_config.dt      = 0.02;   % 仿真步长 (秒), 默认50Hz基础时钟, 可表达48Hz光电告警节奏
sim_config.t_total = 300;    % 总仿真时间 (秒)
```

## 编码规范

- **语言**：MATLAB，纯函数式编程，**不使用面向对象 (class/classdef)**
- **数据传递**：所有模块间通过 struct 结构体传递
- **命名规范**：函数名/变量名使用英文小写+下划线，注释使用中文
- **文件规范**：每个 `.m` 文件包含一个主函数，文件名与函数名一致

## 当前开发状态

详细开发进度以 [`claude.md`](claude.md) 为准。当前简要状态：

- [x] 场景生成、真相轨迹、传感器模型、GUI 可视化主链路已打通
- [x] 默认随机场景 `scenario_random_airspace` 已接入，可生成 50~100 批目标
- [x] 20目标双组有界网格交叉样例 `scenario_crossing_groups20` 已接入
- [x] 20目标双组近距交叉样例 `scenario_crossing_close_groups20` 已接入，不替代棋盘式交叉场景
- [x] 20目标纯平行样例 `scenario_parallel_separated_groups20` 已接入，不替代交叉场景
- [x] **平台内在线原生量测融合** (`platform_fusion/`)：MDA分簇关联 + 批量EKF + 航迹管理
- [x] **体系级融合** (`fusion/run_system_fusion.m`)：多链阶段A～G完成 — 多站独立跟踪与1 Hz链路、多站平台关联、盲区跨链唯一航迹、最佳来源及平台—盲区接管；专用函数位于`fusion/system_fusion/`
- [x] 传感器量测新增 `sensor_meas.updated`，区分"未到采样时刻"和"采样但0检测"
- [x] 已提供 10批交叉样例和 20目标双组垂直交叉样例：`docs/sample_data/`
- [x] 4个多雷达站离线分析脚本 + 复合身份评估接口 + 阶段A～G回归测试
- [ ] 预处理层坐标转换、时间同步、格式统一仍为占位 (`run_preprocessing` 做来源分流)
- [ ] 综合识别 (`run_identification`) 和威胁评估 (`run_threat_assessment`) 接口完整，核心判决逻辑待实现

## 技术参考

- 目标运动模型：CV/CA/CT 状态空间模型
- 雷达方程与 Swerling RCS 起伏模型
- 坐标系：WGS-84 / ECEF / NED / 载体坐标系
- 数据融合：EKF / 批量EKF / 分簇MDA关联
- 数据关联：GNN (最近邻) / JPDA / MHT / 冲突图分解
- 航迹融合：T2TA (Track-to-Track Association) 模式
- 航迹管理：位置命中累计 + 最小二乘初速 + M/N确认 + 滑行(coasting)


仿真开始
   │
   ▼
run_ground_truth()  ← 预计算所有步轨迹 (离线, 一次性)
   │
   ▼
for k = 1 : n_steps
   │
   ├─ 查表取得 ownship_state(k)
   │
   ├─ run_sensor_models()      ← 机载传感器, 每个sensor_meas含updated标志
   ├─ run_ground_radar_models() ← 地面雷达/数据链, 同样含updated标志
   │
   ├─ run_preprocessing()  → preprocessed
   │       ├─ onboard_meas
   │       └─ ground_radar_meas
   │
   ├─ run_fusion()          → [tracks, identity, threat]
   │       ├─ run_platform_fusion()  → platform_fusion/ 在线原生量测融合引擎
   │       ├─ run_system_fusion()    → 体系级T2TA (地面雷达+数据链延迟模拟)
   │       ├─ run_identification()   → 综合识别
   │       └─ run_threat_assessment() → 威胁评估
   │
   └─ 存入 history{k}

仿真结束
   │
   ▼
compute_fusion_metrics()  ← 批量评估全部history
   │
   ▼
show_fusion_evaluation() + animate_trajectories()
