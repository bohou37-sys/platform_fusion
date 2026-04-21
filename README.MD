# 空域仿真与多传感器融合追踪系统

> 本文档为面向用户的快速上手与使用手，

## 概述

本项目是一个基于 MATLAB 的多源异构传感器数据融合仿真平台。系统模拟机载平台在空域中通过多种传感器（雷达、光电/红外、ESM、IFF、ADS-B、TCAS）获取飞行目标信息，经过数据预处理、航迹关联与融合，生成统一的目标航迹，并进行综合识别与威胁评估。

### 应用场景

一个典型场景：一架载机（本机）在空域中飞行，需要获取周围所有飞行目标的信息。本机搭载的机载雷达、光电传感器、ESM、IFF等传感器以及地面雷达、ADS-B、TCAS等系统分别产生观测数据，系统将这些异构数据融合为统一航迹，最终输出空情态势图和威胁评估结果。

## 功能特性

- **多传感器仿真**：支持雷达、光电/红外、ESM、IFF、ADS-B、TCAS 六类传感器的高保真仿真
- **多目标运动模型**：支持匀速(CV)、匀加速(CA)、协调转弯(CT)及组合机动模型
- **数据预处理**：坐标系统一转换、时间同步、数据格式标准化、系统误差校正
- **航迹融合**：支持 EKF/UKF/PF 滤波、多种数据关联和航迹融合算法
- **综合识别**：基于 ADS-B → IFF → ESM → 航迹序列的多层级目标识别·
- **威胁评估**：基于目标属性、类型和运动特征的多层级威胁评估
- **可视化**：3D 场景展示、航迹对比、传感器覆盖范围可视化
- **性能评估**：RMSE、关联准确率、航迹管理指标、识别率等量化评估

## 系统架构

系统采用 **分层解耦的模块化架构**，共五层：

```
┌───────────────────────────────────────────────┐
│         main_simulation.m (仿真主控)            │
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
Trajectories/
├── main_simulation.m           # 仿真主入口
├── init_simulation.m           # 初始化
├── config/                     # 配置文件
│   ├── default_sim_config.m    # 仿真参数
│   ├── sensor_params.m         # 传感器参数
│   └── target_database.m       # 目标型号数据库
├── scenarios/                  # 预定义场景
├── ground_truth/               # 第1层：真相层
│   ├── entity_models/          # 实体建模
│   ├── motion_models/          # 运动模型 (CV/CA/CT)
│   └── coordinate/             # 坐标系管理与转换
├── sensor_models/              # 第2层：传感器层
├── preprocessing/              # 第3层：预处理层
├── fusion/                     # 第4层：融合层
├── visualization/              # 可视化工具
├── evaluation/                 # 性能评估
├── utils/                      # 通用工具函数
├── tests/                      # 单元测试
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
cd Trajectories
```

### 2. 在 MATLAB 中打开项目

```matlab
cd('d:/Trajectories');
addpath(genpath(pwd));
```

### 3. 运行仿真

```matlab
main_simulation
```

### 4. 使用预定义场景

```matlab
% 多目标密集空域场景
main_simulation('scenario', 'dense_airspace')

% 高机动目标场景
main_simulation('scenario', 'high_maneuver')
```

## 传感器说明

| 传感器 | 类型 | 输出信息 | 特点 |
| --- | --- | --- | --- |
| 雷达 | 主动 | 距离、方位角、俯仰角、径向速度 | 全天候，主动辐射易暴露 |
| 光电/红外 | 被动 | 方位角、俯仰角 | 高角度精度，无测距能力 |
| ESM | 被动 | 方位角、辐射源特征 | 远距离截获，仅探测辐射源 |
| IFF | 主动 | 敌我属性、距离、方位角 | 快速识别，依赖应答 |
| ADS-B | 被动接收 | 位置、速度、高度、航班号 | 高精度，民航为主 |
| TCAS | 主动 | 相对距离、高度、方位 | 防撞专用，近距离 |

## 目标类型

| 类型 | 示例型号 | 典型速度 | 典型高度 |
| --- | --- | --- | --- |
| 喷气式战斗机 | F-16 | 1224 km/h | 15240 m |
| 螺旋桨飞机 | P-3C | 380 km/h | 8500 m |
| 直升机 | AH-64 | 265 km/h | 6400 m |
| 巡航导弹 | BrahMos | 3060 km/h | 15000 m |
| 民航客机 | B737 | 828 km/h | 12500 m |
| 无人机 | MQ-9 | 313 km/h | 15000 m |

## 参数配置

### 传感器参数

在 `config/sensor_params.m` 中配置各传感器参数：

```matlab
% 示例：调整雷达最大探测距离
radar_params.max_range = 200e3;  % 200km

% 示例：调整ESM灵敏度
esm_params.sensitivity = -60;    % dBm
```

### 目标配置

在场景文件 `scenarios/*.m` 中配置目标：

```matlab
% 示例：创建一个敌方F-16目标
target = create_target(1, 1, 1, [39.0, 116.0, 10000], [200, 0, 0], 5, 'CV', waypoints);
```

### 仿真参数

在 `config/default_sim_config.m` 中调整：

```matlab
sim_config.dt      = 0.1;    % 仿真步长 (秒)
sim_config.t_total = 300;    % 总仿真时间 (秒)
```

## 编码规范

- **语言**：MATLAB，纯函数式编程，**不使用面向对象 (class/classdef)**
- **数据传递**：所有模块间通过 struct 结构体传递
- **命名规范**：函数名/变量名使用英文小写+下划线，注释使用中文
- **文件规范**：每个 `.m` 文件包含一个主函数，文件名与函数名一致

## 开发计划

- [x] 项目架构设计与文档编写
- [ ] **Phase 1: 场景生成仿真** ← 当前阶段
  - [ ] 配置模块 (config/)
  - [ ] 真相层 - 实体建模 (ground_truth/entity_models/)
  - [ ] 真相层 - 运动模型 (ground_truth/motion_models/)
  - [ ] 真相层 - 坐标转换 (ground_truth/coordinate/)
  - [ ] 传感器模型层 (sensor_models/)
- [ ] Phase 2: 数据预处理与融合
- [ ] Phase 3: 综合识别与威胁评估
- [ ] Phase 4: 可视化与性能评估

## 技术参考

- 目标运动模型：CV/CA/CT 状态空间模型
- 雷达方程与 Swerling RCS 起伏模型
- 坐标系：WGS-84 / ECEF / NED / 载体坐标系
- 时间同步：内插/外推法、拉格朗日插值法
- 数据融合：EKF / UKF / 粒子滤波
- 数据关联：最近邻法 / JPDA / MTT
- 航迹融合：最大似然 / 信息去相关 / 协方差交叉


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
   ├─ run_sensor_models()      ← 每个传感器内部判断 data_rate 是否刷新
   ├─ run_ground_radar_models() ← 同上
   │         ↓ 合并
   │   all_sensor_meas(k)
   │
   ├─ run_preprocessing()  → preprocessed   (目前透传占位)
   ├─ run_fusion()         → tracks/identity/threat  (目前加噪ground_truth占位)
   │
   └─ 存入 history{k}

仿真结束
   │
   ▼
compute_fusion_metrics()  ← 批量评估全部history
   │
   ▼
show_fusion_evaluation() + animate_trajectories()
