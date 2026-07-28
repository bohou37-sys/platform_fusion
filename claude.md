# claude.md — 空域仿真与多传感器融合追踪 (项目参考文档)

> **本文档包含项目的完整架构、编码规范、接口定义与开发进度。**
> **每次代码修改后必须同步更新本文档。**

---

## 1. 项目概述

本项目在 MATLAB 环境下开发，模拟机载平台在空域中通过多种异构传感器（雷达、光电/红外、ESM、IFF、ADS-B、TCAS）获取飞行目标信息，经数据预处理、关联融合生成统一航迹，并进行综合识别与威胁评估。

### 1.1 核心原则
- **语言**：MATLAB (`.m` 文件)
- **编程范式**：**纯过程式/函数式**，不使用面向对象 (class/classdef)
- **数据传递**：所有模块间通过 **struct** 结构体传递数据
- **架构**：分层解耦的模块化架构（5层）
- **坐标系基准**：内部统一使用 WGS-84 大地坐标系 / ECEF 地心地固坐标系

---

## 2. 目录结构

```
track/
│
├── claude.md                        # 本文档 (项目参考)
├── PROJECT_WORD_PLAN.md              # 面向其他模块开发者的数据流/接口文档
├── README.MD                        # 开发人员文档
├── simulation_gui.m                 # 仿真主控GUI入口
│
├── config/                          # 配置文件目录
│   ├── default_sim_config.m         # 默认仿真参数配置 (含随机场景默认值)
│   ├── sensor_params.m              # 传感器参数集中配置 (按信源性能参数0611对齐)
│   ├── scenario_target_profiles.m   # 随机场景各类型高度/速度/RCS档案 (GUI可配) ✅
│   └── target_database.m            # 目标型号数据库 (物理参数/RCS/极限飞行信息)
│
├── scenarios/                       # 预定义仿真场景
│   ├── scenario_random_airspace.m   # 随机密集空域场景 (默认, 50~100批+交叉/平行航迹) ✅
│   ├── scenario_crossing_groups20.m # 20目标四横四竖棋盘交叉调试场景 ✅
│   ├── scenario_crossing_close_groups20.m # 20目标双组近距交叉调试场景（独立下拉选项） ✅
│   └── scenario_parallel_separated_groups20.m # 20目标纯平行调试场景（独立下拉选项） ✅
│
├── ground_truth/                    # 第1层：地理与态势真相层
│   ├── entity_models/               # 实体定义与建模
│   │   ├── create_ownship.m         # 创建本机实体 (位置/速度/姿态/传感器清单)
│   │   ├── create_target.m          # 创建目标实体 (位置/速度/RCS/属性/类型)
│   │   └── create_environment.m     # 创建环境实体 (地面雷达/地形)
│   ├── motion_models/               # 运动模型
│   │   ├── motion_cv.m              # 匀速运动模型 (Constant Velocity)
│   │   ├── motion_ca.m              # 匀加速运动模型 (Constant Acceleration)
│   │   ├── motion_ct.m              # 协调转弯模型 (Constant Turn)
│   │   ├── motion_composite.m       # 组合机动模型 (S形/螺旋/跃升/俯冲)
│   │   └── generate_trajectory.m    # 轨迹生成器 (根据航路点序列+运动模型)
│   ├── coordinate/                  # 坐标系管理
│   │   ├── wgs84_to_ecef.m          # WGS-84 → ECEF
│   │   ├── ecef_to_wgs84.m          # ECEF → WGS-84
│   │   ├── ecef_to_ned.m            # ECEF → NED (北东地)
│   │   ├── ned_to_ecef.m            # NED → ECEF
│   │   ├── ecef_to_body.m           # ECEF → 载体坐标系
│   │   ├── body_to_ecef.m           # 载体坐标系 → ECEF
│   │   ├── radar_to_body.m          # 雷达天线坐标系 → 载体坐标系
│   │   ├── cartesian_to_spherical.m # 直角坐标 → 极坐标 (NED→距离/方位/俯仰)
│   │   ├── spherical_to_cartesian.m # 极坐标 → 直角坐标
│   │   └── ned_vector_to_ecef.m     # NED速度向量→ECEF速度向量 (2026-07-16新增)
│   └── run_ground_truth.m           # 真相层主调用函数 (生成所有实体的真实轨迹)
│
├── sensor_models/                   # 第2层：传感器观测模型层
│   ├── radar_sensor.m               # 机载雷达传感器模型 (主动探测) ✅
│   ├── ground_radar_sensor.m        # 地面固定雷达传感器模型 ✅
│   ├── run_ground_radar_models.m    # 地面雷达调用函数 ✅
│   ├── eoir_sensor.m                # 光电/红外传感器模型 (被动探测) ✅
│   ├── esm_sensor.m                 # ESM传感器模型 (被动截获/测向) ✅
│   ├── iff_sensor.m                 # IFF敌我识别传感器模型 ✅
│   ├── adsb_sensor.m                # ADS-B传感器模型 ✅
│   ├── tcas_sensor.m                # TCAS防撞系统传感器模型 ✅
│   ├── check_visibility.m           # 可见性判断 (距离/视场角/遮挡) ✅
│   ├── in_sensor_coverage.m         # 角度覆盖判断 (前方扇区/全向 + 俯仰门限) ✅
│   ├── sensor_update_due.m          # 传感器采样时刻调度判断 ✅
│   └── run_sensor_models.m          # 传感器层主调用函数 ✅
│
├── preprocessing/                   # 第3层：数据处理与对齐层
│   ├── coordinate_transform.m       # 测量数据坐标系统一转换 🔲
│   ├── time_sync.m                  # 时间同步 (内插/外推法) 🔲
│   ├── data_format_unify.m          # 异构数据格式统一封装 🔲
│   ├── error_correction.m           # 系统误差校正 (安装误差/姿态角偏差) 🔲
│   └── run_preprocessing.m          # 预处理层主调用函数 (占位透传) 🔲
│
├── fusion/                          # 第4层：融合与评估算法层 (调度器+接口)
│   ├── run_fusion.m                 # 融合层总调度器 ✅ (4模块串行: 平台→体系→识别→威胁)
│   ├── run_platform_fusion.m        # 平台内融合接口 ✅ (调用platform_fusion/在线链)
│   ├── run_system_fusion.m          # 体系级融合 ✅ Phase D (1490行, 11 persistent)
│   ├── run_identification.m         # 综合识别主控 🔶 (135行, 接口完整+占位逻辑)
│   ├── run_threat_assessment.m      # 威胁评估主控 🔶 (160行, 接口完整+占位逻辑)
│   ├── ground_radar_to_ecef.m       # 地面雷达球坐标→ECEF转换 ✅ (336行)
│   ├── track_initiation.m           # 航迹起始 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── data_association.m           # 数据关联 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── state_estimation.m           # 状态估计 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── track_fusion.m               # 航迹融合 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── track_management.m           # 航迹管理 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── identification.m             # 综合识别 🔲 (占位, 实际逻辑在platform_fusion/)
│   └── threat_assessment.m          # 威胁评估 🔲 (占位, 实际逻辑在platform_fusion/)
│
├── platform_fusion/                 # 第4层扩展：在线原生量测融合核心引擎 ✅
│   ├── run_platform_fusion_adapter.m # GUI适配层 (调用正式平台接口, 发布confirmed/coasting)
│   ├── run_joint_online.m           # 联合在线运行入口 (独立仿真+评估+绘图)
│   ├── step_track_master_online.m   # 单帧在线融合调度器
│   ├── init_track_master_online.m   # 融合会话初始化 (航迹库/选项/缓存)
│   ├── update_measurement_fusion_track_bank.m # 预测→关联→更新→起始→合并→删除 (53k)
│   ├── track_master_measurements_to_fusion.m  # 传感器原始量测→统一原生量测适配
│   ├── update_local_tracks_from_measurements.m # 局部航迹量测更新
│   ├── initialize_local_track_from_measurement.m # 从量测初始化新航迹
│   ├── native_measurement_model.m   # 原生量测模型 (预测+线性化+新息)
│   ├── associate_mda_simple.m       # 分簇MDA关联 (冲突图分解+联合元组)
│   ├── associate_gnn_simple.m       # GNN关联 (马氏距离+Hungarian)
│   ├── associate_jpda_simple.m      # JPDA关联
│   ├── associate_mht_window_simple.m # MHT滑窗关联
│   ├── build_association_cost_simple.m # 关联代价矩阵构建
│   ├── global_assignment_simple.m   # Hungarian全局分配
│   ├── fuse_tracks_simple.m         # 航迹融合 (CI/加权)
│   ├── update_fusion_track_bank.m   # 融合航迹库更新
│   ├── evaluate_fusion_track_bank.m # 融合航迹库评估
│   ├── finalize_track_master_online.m # 航迹确认/滑行/删除+真值投票
│   ├── fusion_tracks_to_track_master.m # 内部状态→公开ECEF输出
│   ├── track_master_ownship_to_fusion.m # 本机状态适配
│   ├── ecef_to_enu_rotation.m       # ECEF→ENU旋转矩阵
│   ├── lla_to_ecef.m                # LLA→ECEF转换
│   ├── spherical_to_cartesian_cov_simple.m # 球坐标→直角坐标+协方差变换
│   ├── native_measurement_template.m # 原生量测模板
│   ├── local_track_template.m       # 局部航迹模板
│   ├── fusion_track_template.m      # 融合航迹模板
│   ├── joint_fusion_options.m       # 融合参数默认配置
│   ├── option_value.m               # 参数读取辅助
│   ├── sensor_is_due.m              # 传感器采样时刻判断
│   ├── build_online_plot_result.m   # 在线绘图结果构建
│   ├── plot_joint_online_results.m  # 联合在线结果绘图
│   ├── plot_main_style_results.m    # 主样式结果绘图
│   ├── plot_multifunction_radar_measurements.m # 雷达量测绘图
│   ├── prepare_fixed_plot_positions.m # 固定绘图位置准备
│   ├── write_joint_track_gif.m      # GIF动画导出 (当前暂停)
│   ├── platform_fusion_demo.m       # 平台融合演示脚本
│   ├── run_track_master_data.m      # 离线航迹数据处理
│   ├── run_track_master_data_0708.m # 离线数据处理 (0708版)
│   └── SIMULATION_GUI到平台融合数据模块关系.md # GUI→融合数据流文档
│
├── visualization/                   # 第5层：仿真结果评估与呈现
│   ├── plot_3d_scene.m              # 3D场景绘制 (ENU坐标系, 敌我颜色区分) ✅
│   ├── plot_2d_overhead.m           # 2D上帝视角俯视图 (距离标尺圈+方位线) ✅
│   ├── animate_trajectories.m       # 动画初始化 (预计算ENU+设置坐标轴+返回动画数据) ✅
│   └── draw_anim_frame.m            # 动画帧绘制 (更新线条/marker到指定帧) ✅
│
├── evaluation/                      # 性能评估
│   └── compute_fusion_metrics.m     # 融合结果RMSE评估 ✅
│
├── utils/                           # 通用工具函数
│   ├── add_gaussian_noise.m         # 添加高斯噪声 ✅
│   └── log_message.m                # 日志输出 ✅
│
├── tests/                           # 单元测试
│   └── test_phaseD_smoke.m          # Phase D物理隔离冒烟测试 ✅
│
├── docs/                            # 设计报告与参考资料
│   ├── client_confirmations.md      # 甲方确认清单
│   ├── generate_sample_data.m       # 样例数据生成脚本
│   ├── phaseA_implementation_report.md    # Phase A 地面雷达跟踪实施报告
│   ├── phaseB_implementation_plan.md      # Phase B T2TF 详尽设计报告 (14章+附录)
│   ├── phaseB_implementation_report.md    # Phase B T2TF 实施报告
│   ├── phaseB_t2tf_design_report.md       # Phase B T2TF 设计报告
│   ├── phaseC_implementation_report.md    # Phase C 微观埋点实施报告
│   ├── phaseC_ghost_suppression_report.md # Phase C 重影抑制报告
│   ├── phaseC_ghost_3d_fix_report.md      # Phase C 3D快照修复报告
│   ├── phaseC_micro_expansion_report.md   # Phase C 微观扩展报告
│   ├── phaseC_micro_instrumentation_report.md # Phase C 微观埋点仪器化报告
│   ├── phaseC_fusion_algorithm_review.md  # Phase C 融合算法评审
│   ├── phaseC2_kinematic_fusion_report.md # Phase C.2 OOSM运动学融合报告 (已回退)
│   ├── phaseD_physical_isolation_report.md # Phase D 物理隔离重构报告
│   ├── phaseD_safety_lock_3_report.md     # Phase D 安全锁3报告
│   ├── phase_algo_timing_instrumentation_report.md # 算法计时仪器化报告
│   ├── run_system_fusion_phaseA_implementation_plan.md # 体系级融合Phase A计划
│   ├── run_system_fusion_status_report.md  # 体系级融合状态报告
│   ├── 体系级关联融合算法模块_技术总结报告_草稿.md # 体系级融合技术总结
│   ├── sample_data/                 # 样例数据 (10批/20批交叉场景)
│   ├── 仿真场景设置.docx            # 甲方场景规格v1
│   ├── 仿真场景设置v2.docx          # 甲方场景规格v2
│   └── 信源性能参数0611（外发版）.xlsx # 传感器参数规格依据
│
├── results/                         # 仿真结果输出
│   └── (自动生成的 .mat 结果文件)
│
├── analyze_algorithm_time.m         # 算法耗时离线分析脚本
├── Ground_station_tracks_analyze.m  # 地面站航迹离线分析脚本
├── T2TA_tracks_analyze.m            # T2TA关联航迹离线分析脚本
├── T2TA_Correct_associationate_rate.m # T2TA正确关联率离线分析脚本
```

---

## 3. 系统架构 (分层设计)

```
┌─────────────────────────────────────────────────────────────────┐
│                   simulation_gui.m (仿真主控GUI)                   │
├─────────────────────────────────────────────────────────────────┤
│  第1层: 地理与态势真相层 (ground_truth/)                          │
│  ├─ 实体建模 (本机/目标/环境)                                     │
│  ├─ 运动轨迹生成 (CV/CA/CT/组合机动)                              │
│  └─ 坐标系管理 (WGS-84/ECEF/NED/载体)                           │
├─────────────────────────────────────────────────────────────────┤
│  第2层: 传感器观测模型层 (sensor_models/)                         │
│  ├─ 雷达 (主动探测, 距离/角度/速度)                               │
│  ├─ 光电/红外 (被动, 角度)                                       │
│  ├─ ESM (被动截获, 方位/频率特征)                                 │
│  ├─ IFF (询问应答, 敌我属性)                                     │
│  ├─ ADS-B (广播接收, 位置/速度/高度/航班号)                       │
│  ├─ TCAS (防撞, 相对距离/高度)                                   │
│  └─ 可见性判断 (距离/视场角/遮挡)                                 │
├─────────────────────────────────────────────────────────────────┤
│  第3层: 数据处理与对齐层 (preprocessing/)                         │
│  ├─ 坐标系转换 (传感器坐标→本机坐标)                              │
│  ├─ 时间同步 (内插/外推)                                         │
│  ├─ 数据格式统一 (标准量测结构体)                                 │
│  └─ 误差校正 (系统误差/姿态角偏差)                                │
├─────────────────────────────────────────────────────────────────┤
│  第4层: 融合与评估算法层 (fusion/)                                │
│  ├─ 航迹起始 / 数据关联 (NN/JPDA/MTT)                           │
│  ├─ 状态估计与滤波 (EKF/UKF/PF)                                 │
│  ├─ 航迹融合 (最大似然/信息去相关/协方差交叉)                      │
│  ├─ 航迹管理 (创建/删除/合并/分裂)                                │
│  ├─ 综合识别 (ADS-B→IFF→ESM→航迹序列判决)                       │
│  └─ 威胁评估 (属性→类型→航迹→威胁度)                              │
├─────────────────────────────────────────────────────────────────┤
│  第5层: 仿真结果评估与呈现 (visualization/ + evaluation/)         │
│  ├─ 动态3D可视化 (真相/点迹/融合航迹叠加)                         │
│  └─ 量化评估 (RMSE/关联准确率/识别率/航迹管理指标)                 │
└─────────────────────────────────────────────────────────────────┘
```

---

## 4. 编码规范

### 4.1 通用规范
- **不使用 class/classdef**，所有功能以函数形式实现
- 每个 `.m` 文件包含一个主函数，文件名与函数名一致
- 函数签名采用 `输出 = 函数名(输入1, 输入2, ...)` 格式
- 所有数据通过 **struct** 传递，不使用全局变量
- 注释使用**中文**，变量名/函数名使用**英文小写+下划线**命名

### 4.2 struct 命名约定
| struct 名称 | 说明 | 关键字段 |
|---|---|---|
| `sim_config` | 仿真配置 | `dt, t_total, n_steps, coord_sys` |
| `ownship` | 本机状态 | `pos_ecef, vel_ecef, attitude, sensors` |
| `target(i)` | 第i个目标 | `id, type, affiliation, pos_ecef, vel_ecef, acc_ecef, rcs, has_iff, has_adsb, is_emitter, motion_model, waypoints` |
| `ground_truth` | 真相数据 | `ownship_traj, target_traj(i).pos(:,k), timestamps` |
| `sensor_meas(j)` | 第j个传感器的量测 | `sensor_id, sensor_type, time, updated, detections(d).local_track_id, meas_type, meas_value, meas_cov, target_id_true` |
| `preprocessed_meas` | 预处理后量测 | `time_aligned, pos_unified, cov_unified, sensor_id` |
| `track(k)` | 第k条航迹 | `track_id, state, cov, sensor_list, status, identity, threat_level` |

### 4.3 目标类型定义
| 类型编码 | 目标类型 | 英文名 |
|---|---|---|
| 1 | 喷气式战斗机 | fighter_jet |
| 2 | 螺旋桨飞机 | propeller_aircraft |
| 3 | 直升机 | helicopter |
| 4 | 巡航导弹 | cruise_missile |
| 5 | 无人机 | uav |
| 6 | 民航客机 | civil_airliner |
| 7 | 运输机 | transport_aircraft |
| 8 | 预警机 | awacs |

> 随机场景(`scenario_random_airspace`)使用其中 6 类: 民航(6)/战斗机(1)/直升机(3)/导弹(4)/运输机(7)/预警机(8)，
> 比例 6:1:1:1:0.5:0.5; 螺旋桨(2)/无人机(5)保留供手动配置。

### 4.4 目标属性定义
| 属性编码 | 属性 | 英文名 |
|---|---|---|
| 1 | 敌方 | hostile |
| 2 | 我方 | friendly |
| 3 | 民航 | civil |
| 0 | 未知 | unknown |

### 4.5 运动模型编码
| 编码 | 模型 |
|---|---|
| 'CV' | 匀速直线 |
| 'CA' | 匀加速 |
| 'CT' | 协调转弯 |
| 'COMPOSITE' | 组合机动 |

---

## 5. 核心数据结构定义

### 5.1 仿真配置 `sim_config`
```matlab
sim_config.dt          = 0.02;       % 仿真步长 (秒), 默认50Hz以表达48Hz光电告警节奏
sim_config.t_total     = 300;        % 总仿真时间 (秒)
sim_config.n_steps     = t_total/dt; % 总步数
sim_config.coord_sys   = 'ECEF';     % 基准坐标系
sim_config.ref_point   = [lat0, lon0, alt0]; % 参考原点 (WGS-84)
```

### 5.2 本机 `ownship`
```matlab
ownship.id             = 0;
ownship.pos_lla        = [lat, lon, alt];     % WGS-84 经纬高
ownship.pos_ecef       = [x, y, z];           % ECEF位置 (m)
ownship.vel_ecef       = [vx, vy, vz];        % ECEF速度 (m/s)
ownship.attitude       = [roll, pitch, yaw];   % 姿态角 (rad)
ownship.sensors        = {'radar','eoir','esm','iff','adsb','tcas'}; % 搭载传感器列表
ownship.motion_model   = 'CV';                 % 本机运动模型
ownship.waypoints      = [];                   % 航路点序列
```

### 5.3 目标 `target(i)`
```matlab
target(i).id           = i;
target(i).type         = 1;           % 目标类型 (见4.3)
target(i).type_name    = 'F16';       % 目标型号名
target(i).affiliation  = 1;           % 敌我属性 (见4.4)
target(i).pos_lla      = [lat, lon, alt];
target(i).pos_ecef     = [x, y, z];
target(i).vel_ecef     = [vx, vy, vz];
target(i).acc_ecef     = [ax, ay, az];
target(i).rcs          = 5.0;         % 雷达散射截面 (m^2)
target(i).has_iff      = false;       % 是否携带IFF应答机
target(i).has_adsb     = false;       % 是否开启ADS-B
target(i).is_emitter   = true;        % 是否为辐射源 (ESM可探测)
target(i).emitter_params = struct();  % 辐射源参数 (频率/PRI/PW)
target(i).motion_model = 'CT';        % 运动模型
target(i).waypoints    = [];          % 航路点序列
target(i).physical     = struct('length', 15.09, 'wingspan', 9.45, ...
                                'height', 5.09, 'max_speed', 2448, ...
                                'cruise_speed', 1224, 'ceiling', 15240);
```

### 5.4 传感器量测 `sensor_meas`
```matlab
sensor_meas.sensor_id      = 1;              % 传感器编号
sensor_meas.sensor_type    = 'radar';         % 传感器类型
sensor_meas.time           = t;               % 量测时间 (秒)
sensor_meas.updated        = true;            % 本步是否到达该传感器采样时刻 (见 sensor_update_due.m)
                                               % false时n_detections恒为0, 表示"未采样"而非"采样到0个目标"
sensor_meas.n_detections   = N;               % 检测到的目标数 (仅updated=true时有意义)
sensor_meas.detections(d).target_id_true = id; % 真实目标ID (仿真用)
sensor_meas.detections(d).local_track_id = N;  % 传感器内部批号，平台融合输入
sensor_meas.detections(d).meas_value = [...];  % 量测值
sensor_meas.detections(d).meas_cov   = [...];  % 量测协方差
sensor_meas.detections(d).meas_type  = 'range_az_el_rdot'; % 量测类型
sensor_meas.detections(d).attributes = struct(); % 附加属性信息
```

### 5.5 传感器量测类型说明
| 传感器 | `meas_type` | `meas_value` 格式 | 附加属性 |
|---|---|---|---|
| 雷达 | `range_az_el_rdot` | `[range, az, el, range_rate]` | RCS值 + 目标类型分组 |
| 光电告警 | `az_el` | `[az, el]` | 目标类型(0不明/1导弹/2飞机) |
| 雷达告警(ESM) | `az_emitter` | `az` (标量, **仅方位**) | 频率/PRI/PW + 敌我码/类型码/型号/先验可信度 |
| ADI(IFF) | `adi_pos` | `[lat, lon, alt]` (**仅位置**) | 目标状态/上报高度 (无敌我/类型/型号) |
| ADS-B | `pos_vel_alt` | `[lat, lon, alt, vn, ve, vd]` | ICAO地址/航班号/类型码 + NIC/NACv |
| TCAS | `range_alt_bearing` | `[rel_range, rel_alt, bearing]` | TA/RA告警 + 告警类型码/SL等级 |

---

## 6. 传感器参数规格

> **参数依据《信源性能参数0611(外发版)》对齐**。下列为 `config/sensor_params.m`
> 中的"可配置默认值"(取值与规范表接近但不完全相同, 便于区分; 均可在 GUI 中修改)。
> 信源→传感器映射: 多功能雷达→radar, 光电告警→eoir, 雷达告警→esm, ADI→iff,
> ADS-B(in)→adsb, TCAS→tcas, 地面雷达/数据链(JIDS/HF/VU/卫通)→ground_radar。

### 6.0 各信源"可测量要素"与覆盖 (规范裁剪后)
| 传感器(信源) | 可测量要素 | 方位覆盖 | 俯仰覆盖 | 距离/精度 | 更新率 | 类型/敌我上报 |
|---|---|---|---|---|---|---|
| radar(多功能雷达) | 距离/方位/俯仰/速度 | 前方±90° | ±30° | ≥20km@5m²(RCS自适应) / 距离<30m,方位4°,速度5m/s | 50/100ms | 类型分组(1运输民预/2战斗/3导弹/4其他) |
| eoir(光电告警) | **仅方位/俯仰** | 360° | -90~+60° | 无测距 / 角精度>4mrad | 48Hz(规范约50Hz) | 类型(0不明/1导弹/2飞机) |
| esm(雷达告警) | **仅方位** | 360° | ±30° | 无测距 / 方位12° | 触发式/1s | 敌我(0/1敌/2我/3友/4中立)+类型+型号+先验可信度 |
| iff(ADI) | **仅位置(经纬高)** | 全向 | — | ≥80km / 惯导精度 | 1s | **无法上报敌我/类型/型号** |
| adsb(ADS-B in) | 位置/速度/高度/识别号 | 全向 | — | ≥80km / NIC,NACv | 1s | 仅协同(out)目标 |
| tcas(TCAS) | 距离/相对高度/方位 | 360° | -15~+20° | ≥80km / 距离~76m,方位5° | ~1s | SL等级 + 告警(0/1TA/2RA/3接近) |
| ground_radar(数据链) | 距离/方位/俯仰/速度→航迹 | 全向 | 0~60° | 600km威力 / 发送时延<10s | 1s | 全要素 |

### 6.1 关键默认值速查 (完整定义见 `config/sensor_params.m`)
> 下表仅列各传感器最常调的"作用参数"默认值; 字段全集、注释与覆盖角以 `config/sensor_params.m` 为准
> (该文件为单一可信源, 数值均"接近规范但不完全相同"且 GUI 可配)。

| 传感器 | 探测距离 | 角度噪声σ | 其它精度σ | 更新率 | 特有字段 |
|---|---|---|---|---|---|
| radar | `ref_range`20e3@5m²(R∝RCS^0.25), `max_range`20e3 | az 4.2°, el 3.0°(v2) | range 28m, rdot 4.8m/s, pd 0.88, `range_resolution`50m(v2) | 12Hz | `az_mode='front'`/`az_halfwidth_deg`92, `report_type_code` |
| eoir | clear/haze/rain 均为80e3 | az 0.24°, el 0.24° | pd 0.9 | 48Hz | `scan_el_range`[-90,60], `report_type_code` |
| esm | `max_range`120e3, `range_factor`1.25 | az 11° | poi 0.9 | 1Hz | `report_affiliation`/`report_type_code`, `conf_known`0.95/`conf_unknown`0.70 |
| iff(ADI) | `max_range`85e3 | — | pos 30m, alt 20m, `response_prob`0.95 | 1Hz | `report_identity=false` (无敌我/类型/型号) |
| adsb | `max_range`85e3 | — | pos 8m, vel 1.2m/s, alt 18m | 1Hz | `nic`8/`nacv`2 |
| tcas | `max_range`82e3 | bearing 5.2° | range 72m, alt 28m, TA35s/RA25s | 1Hz | `scan_el_range`[-15,20] |
| ground_radar | `max_range`600e3 | az 0.6° | range 90m, pd 0.92 | 1Hz | `datalink_latency`8s(<10s), `scan_el_range`[0,60] |

---

## 7. 函数接口定义 (核心函数签名)

### 7.1 第1层：真相层
```matlab
% 初始化仿真配置
sim_config = default_sim_config()

% 创建本机
ownship = create_ownship(pos_lla, vel_ned, attitude, sensor_list, motion_model, waypoints)

% 创建目标
target = create_target(id, type, affiliation, pos_lla, vel_ned, rcs, motion_model, waypoints, options)

% 运动模型 — 所有模型接口统一
state_next = motion_cv(state_current, dt)
state_next = motion_ca(state_current, dt)
state_next = motion_ct(state_current, omega, dt)    % omega: 转弯角速率 (rad/s)
state_next = motion_composite(state_current, dt, segment_list)

% 轨迹生成 (根据航路点和运动模型生成完整轨迹)
trajectory = generate_trajectory(entity, sim_config)
% trajectory.pos(3, n_steps)  — 每个时间步的ECEF位置
% trajectory.vel(3, n_steps)  — 每个时间步的ECEF速度
% trajectory.time(1, n_steps) — 时间戳

% 真相层主函数
ground_truth = run_ground_truth(ownship, targets, sim_config)

% 坐标转换
pos_ecef = wgs84_to_ecef(lat, lon, alt)
[lat, lon, alt] = ecef_to_wgs84(x, y, z)
pos_ned = ecef_to_ned(pos_ecef, ref_ecef)
pos_body = ecef_to_body(pos_ecef, ownship_pos_ecef, attitude)
```

### 7.2 第2层：传感器层
```matlab
% 各传感器统一接口：
% 输入: ground_truth, ownship_state, sensor_params, current_time
% 输出: sensor_meas (struct)

sensor_meas = radar_sensor(ground_truth, ownship_state, radar_params, t)
sensor_meas = eoir_sensor(ground_truth, ownship_state, eoir_params, t)
sensor_meas = esm_sensor(ground_truth, ownship_state, esm_params, t)
sensor_meas = iff_sensor(ground_truth, ownship_state, iff_params, t)
sensor_meas = adsb_sensor(ground_truth, ownship_state, adsb_params, t)
sensor_meas = tcas_sensor(ground_truth, ownship_state, tcas_params, t)

% 可见性判断
is_visible = check_visibility(target_state, sensor_state, sensor_params)

% 传感器层主函数
all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t)
```

### 7.3 第3层：预处理层
```matlab
meas_aligned = coordinate_transform(raw_meas, ownship_state, target_coord_sys)
meas_synced  = time_sync(meas_list, ref_time, method)  % method: 'interpolation'/'extrapolation'
meas_unified = data_format_unify(meas_synced)
meas_corrected = error_correction(meas_unified, calibration_params)

preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config)
```

### 7.4 第4层：融合层
```matlab
new_tracks   = track_initiation(preprocessed_meas, existing_tracks)
associations = data_association(preprocessed_meas, existing_tracks, method)
track_updated = state_estimation(track, associated_meas, filter_type)
fused_tracks = track_fusion(tracks_list, fusion_method)
tracks       = track_management(tracks, associations, sim_config)
identity     = identification(tracks, sensor_attributes, databases)
threat       = threat_assessment(tracks, identity, rules)

[tracks, identity, threat] = run_fusion(preprocessed, sim_config)
```

### 7.5 第5层：可视化与评估
```matlab
plot_3d_scene(ground_truth, all_sensor_meas, fused_tracks, sim_config)
plot_tracks_2d(ground_truth, fused_tracks)
rmse_result = compute_rmse(ground_truth, fused_tracks)
assoc_acc   = compute_association_accuracy(associations, ground_truth)
generate_report(rmse_result, assoc_acc, track_metrics, ident_rate)
```

---

## 8. 仿真主流程

```matlab
% simulation_gui.m 主流程伪代码

% 1. 加载配置
sim_config = default_sim_config();
[ownship, targets, sensor_config] = scenario_random_airspace(sim_config);

% 2. 生成真相轨迹
ground_truth = run_ground_truth(ownship, targets, sim_config);

% 3. 仿真主循环
for k = 1:sim_config.n_steps
    t = sim_config.dt * k;

    % 3.1 获取当前真相状态
    ownship_state = get_state_at_time(ground_truth.ownship_traj, k);

    % 3.2 传感器仿真
    all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t);

    % 3.3 数据预处理
    preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config);

    % 3.4 融合处理
    [tracks, identity, threat] = run_fusion(preprocessed, sim_config);

    % 3.5 存储结果
    results(k) = store_step_result(t, all_sensor_meas, preprocessed, tracks, identity, threat);
end

% 4. 评估与可视化
plot_3d_scene(ground_truth, results, sim_config);
rmse_result = compute_rmse(ground_truth, results);
generate_report(rmse_result);
```

---

## 9. 目标型号数据库

| 型号 | 类型 | 长度(m) | 翼展(m) | 高度(m) | 升限(m) | 巡航速度(km/h) | 最大速度(km/h) | 最大航程(km) | 典型RCS(m²) |
|---|---|---|---|---|---|---|---|---|---|
| AH-64 | 直升机 | 17.7 | 14.6 | 4.0 | 6400 | 265 | 365 | 480 | 5 |
| P-3C | 螺旋桨飞机 | 35.61 | 30.37 | 4.9 | 8500 | 380 | 760 | 6500 | 30 |
| F-16 | 喷气式战斗机 | 15.09 | 9.45 | 5.09 | 15240 | 1224 | 2448 | 1825 | 5 |
| BrahMos | 巡航导弹 | 8.1 | — | 1.6 | 15000 | 3060 | 3670 | 290 | 0.1 |
| B737 | 民航客机 | 33.6 | 28.9 | 12.5 | 12500 | 828 | 876 | 5648 | 100 |
| MQ-9 | 无人机 | 11.0 | 20.0 | 3.8 | 15000 | 313 | 482 | 1850 | 1 |
| Y-20 | 运输机 | 47.0 | 50.0 | 15.0 | 13000 | 700 | 830 | 7800 | 80 |
| KJ-2000 | 预警机 | 46.6 | 50.5 | 14.8 | 10000 | 700 | 850 | 5000 | 100 |

---

## 10. 综合识别流程

```
接收ADS-B信号?
  ├─ 是 → 包含民航型号? → 是 → 输出: 民航目标 + 型号
  │                       └─ 否 → 进入IFF识别
  └─ 否 → 进入IFF识别

IFF询问应答:
  ├─ 正确应答 → 我方验证通道
  │              ├─ ESM我方数据库匹配 → 输出型号
  │              └─ 不匹配 → 航迹序列判决 → 输出型号
  └─ 错误/无应答 → 敌方验证通道
                    ├─ ESM敌方数据库匹配 → 输出型号
                    └─ 不匹配 → 航迹序列判决 → 输出型号
```

---

## 11. 威胁评估流程

```
第一阶段: 目标属性评估
  ├─ 民航 → 低威胁
  ├─ 我方 → 低威胁
  └─ 敌方 → 进入第二阶段

第二阶段: 目标类型评估
  ├─ 螺旋桨/直升机 → 中低威胁航迹评估
  └─ 喷气式/导弹   → 中高威胁航迹评估

第三阶段: 目标航迹评估
  └─ 结合距离/速度/高度/航向 → 威胁度模型 → 输出威胁等级

威胁度量化公式:
  速度威胁: T_v = gain * (v / v_max)^2,  gain ∈ [0.5, 0.8]
  高度威胁: T_h = exp(-decay * (h - h_low_ref)),  decay ≈ 1 km⁻¹
```

---

## 12. 开发进度追踪

| 模块 | 文件 | 状态 | 说明 |
|---|---|---|---|
| 仿真配置 | `config/default_sim_config.m` | ✅ 已完成 | 步长/时间/坐标系/地面雷达 |
| 传感器参数 | `config/sensor_params.m` | ✅ 已完成 | **按《信源性能参数0611》对齐**: 探测距离~80km/RCS自适应、精度、覆盖角、可测量要素裁剪, 全部GUI可配 |
| 场景类型档案 | `config/scenario_target_profiles.m` | ✅ 已完成 | 6类目标高度/速度/RCS范围+比例 (GUI可配默认值) |
| 角度覆盖判断 | `sensor_models/in_sensor_coverage.m` | ✅ 已完成 | 前方扇区/全向 + 俯仰门限 |
| 目标数据库 | `config/target_database.m` | ✅ 已完成 | 8个型号 (含 Y-20 运输机 / KJ-2000 预警机) |
| 本机创建 | `ground_truth/entity_models/create_ownship.m` | ✅ 已完成 | |
| 目标创建 | `ground_truth/entity_models/create_target.m` | ✅ 已完成 | 含options可选参数 |
| 环境创建 | `ground_truth/entity_models/create_environment.m` | ✅ 已完成 | 地面雷达站+地形+WGS-84参数 |
| CV模型 | `ground_truth/motion_models/motion_cv.m` | ✅ 已完成 | 6维状态 [x,y,z,vx,vy,vz] |
| CA模型 | `ground_truth/motion_models/motion_ca.m` | ✅ 已完成 | 9维状态 [x,y,z,vx,vy,vz,ax,ay,az] |
| CT模型 | `ground_truth/motion_models/motion_ct.m` | ✅ 已完成 | 6维状态+omega参数 |
| 组合机动 | `ground_truth/motion_models/motion_composite.m` | ✅ 已完成 | 切换CV/CA/CT |
| 轨迹生成 | `ground_truth/motion_models/generate_trajectory.m` | ✅ 已完成 | 航路点+航段管理 |
| 坐标转换 | `ground_truth/coordinate/*.m` | ✅ 已完成 | 9个函数全部完成 (含cartesian_to_spherical) |
| 真相层主函数 | `ground_truth/run_ground_truth.m` | ✅ 已完成 | 支持标准轨迹及 `relative_path` 相对本机有界轨迹 |
| 机载雷达 | `sensor_models/radar_sensor.m` | ✅ 已完成 | 距离/方位/俯仰/径向速度 |
| 地面雷达 | `sensor_models/ground_radar_sensor.m` | ✅ 已完成 | 固定站雷达仿真 |
| 地面雷达调用 | `sensor_models/run_ground_radar_models.m` | ✅ 已完成 | 多站调用 |
| 光电/红外 | `sensor_models/eoir_sensor.m` | ✅ 已完成 | 方位/俯仰, 天气影响 |
| ESM传感器 | `sensor_models/esm_sensor.m` | ✅ 已完成 | 仅方位+辐射源特征；俯仰仅用于内部覆盖判定 |
| IFF传感器 | `sensor_models/iff_sensor.m` | ✅ 已完成 | 距离/方位+身份编码 |
| ADS-B传感器 | `sensor_models/adsb_sensor.m` | ✅ 已完成 | 位置/速度/高度/ICAO/航班号 |
| TCAS传感器 | `sensor_models/tcas_sensor.m` | ✅ 已完成 | 相对距离/高度/方位+TA/RA告警 |
| 可见性判断 | `sensor_models/check_visibility.m` | ✅ 已完成 | 距离+地球曲率遮挡 |
| 传感器主函数 | `sensor_models/run_sensor_models.m` | ✅ 已完成 | 6种传感器统一调度 |
| 坐标转换预处理 | `preprocessing/coordinate_transform.m` | 🔲 占位 | 各传感器量测→ECEF统一坐标 |
| 时间同步 | `preprocessing/time_sync.m` | 🔲 占位 | 内插/外推/最近邻 |
| 数据格式统一 | `preprocessing/data_format_unify.m` | 🔲 占位 | 异构量测→标准结构体 |
| 误差校正 | `preprocessing/error_correction.m` | 🔲 占位 | 安装偏差/姿态漂移/大气折射 |
| 预处理主函数 | `preprocessing/run_preprocessing.m` | 🔲 占位 | 透传+量测分离(onboard/ground_radar) |
| 航迹起始(接口) | `fusion/track_initiation.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/update_measurement_fusion_track_bank.m` |
| 数据关联(接口) | `fusion/data_association.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/associate_*.m` |
| 状态估计(接口) | `fusion/state_estimation.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/update_measurement_fusion_track_bank.m` (批量EKF) |
| 航迹融合(接口) | `fusion/track_fusion.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/fuse_tracks_simple.m` |
| 航迹管理(接口) | `fusion/track_management.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/finalize_track_master_online.m` |
| 综合识别(接口) | `fusion/identification.m` | 🔲 占位接口 | 实际逻辑待实现 |
| 威胁评估(接口) | `fusion/threat_assessment.m` | 🔲 占位接口 | 实际逻辑待实现 |
| **平台内融合** | `fusion/run_platform_fusion.m` | ✅ 已完成 | 调用 `platform_fusion/` 在线原生量测融合链 (MDA+批量EKF+航迹管理), 不读取真值 |
| **平台融合核心引擎** | `platform_fusion/step_track_master_online.m` | ✅ 已完成 | 单帧在线融合调度 (预测→关联→更新→起始→管理) |
| **平台融合初始化** | `platform_fusion/init_track_master_online.m` | ✅ 已完成 | 跨帧航迹库+低维量测缓存+传感器属性汇总 |
| **量测→航迹更新** | `platform_fusion/update_measurement_fusion_track_bank.m` | ✅ 已完成 | 预测→关联→更新→起始→合并→删除 (53k行) |
| **量测适配** | `platform_fusion/track_master_measurements_to_fusion.m` | ✅ 已完成 | 传感器原始报告→统一原生量测 (position3d/azimuth1d等) |
| **MDA分簇关联** | `platform_fusion/associate_mda_simple.m` | ✅ 已完成 | 冲突图分解+联合量测元组+收益优先近似 |
| **GNN关联** | `platform_fusion/associate_gnn_simple.m` | ✅ 已完成 | 马氏距离+Hungarian全局最优分配 |
| **航迹确认/管理** | `platform_fusion/finalize_track_master_online.m` | ✅ 已完成 | 位置命中累计+最小二乘初速+M/N确认+滑行+删除+真值投票 |
| **联合在线入口** | `platform_fusion/run_joint_online.m` | ✅ 已完成 | 独立仿真+融合+评估+绘图; 支持预览模式+分簇MDA |
| **GUI适配** | `platform_fusion/run_platform_fusion_adapter.m` | ✅ 已完成 | GUI调用适配, 发布confirmed/coasting航迹+识别+威胁 |
| **体系级融合** | `fusion/run_system_fusion.m` | ✅ Phase D 完成 | 1490行, 11 persistent: Phase A(地面雷达跟踪)+B(五模块T2TF)+C(微观埋点)+D(物理隔离+盲推外推), T2TA纯关联模式 |
| 地面雷达ECEF转换 | `fusion/ground_radar_to_ecef.m` | ✅ 已完成 | 球坐标→ECEF + 雅可比协方差变换 + rdot速度投影 (336行) |
| **综合识别主控** | `fusion/run_identification.m` | ✅ 已接入 v3.1 | 从体系级航迹 `sensor_attrs` 提取雷达/ESM/ADS-B证据，D-S融合输出类型、敌我、军民属性；不读取仿真真值 |
| **威胁评估主控** | `fusion/run_threat_assessment.m` | ✅ 已接入 v3.1 | AHP+熵权综合权重，结合航迹距离/速度/接近率/高度和识别属性输出评分与等级 |
| **融合主函数** | `fusion/run_fusion.m` | ✅ 已完成 | 4模块串行调度器；第四诊断输出记录平台/体系航迹快照及四模块逐帧耗时 |
| 离线分析: 地面站航迹 | `Ground_station_tracks_analyze.m` | ✅ 已完成 | 地面雷达站航迹离线分析 |
| 离线分析: T2TA航迹 | `T2TA_tracks_analyze.m` | ✅ 已完成 | T2TA关联航迹离线分析 |
| 离线分析: T2TA正确率 | `T2TA_Correct_associationate_rate.m` | ✅ 已完成 | T2TA正确关联率离线分析 |
| 离线分析: 算法耗时 | `analyze_algorithm_time.m` | ✅ 已完成 | 算法耗时离线分析 |
| 融合RMSE | `evaluation/compute_fusion_metrics.m` | ✅ 已完成 | 按航迹+全局RMSE |
| 管线评估 | `evaluation/compute_pipeline_metrics.m` | ✅ 已完成 | 平台/体系融合精度与覆盖率、识别准确率、威胁输出分布及逐模块耗时 |
| 动画初始化 | `visualization/animate_trajectories.m` | ✅ 已完成 | 预计算ENU+动态句柄+地面雷达站可视化；R2022a UIAxes使用DisplayName图例，最多显示前48个目标，避免空图例对象报错和50项警告 |
| 动画帧绘制 | `visualization/draw_anim_frame.m` | ✅ 已完成 | 高效更新XData/YData/ZData |
| 仿真GUI | `simulation_gui.m` | ✅ 已完成 | 完整融合链或“仅生成场景”二选一；后者保留真值/量测/回放并跳过融合、识别、威胁评估及精度统计 |
| 默认随机场景 | `scenarios/scenario_random_airspace.m` | ✅ 已完成 | 50~100批随机目标, 6:1:1:1:0.5:0.5比例, 敌我5:5, 保证交叉+平行贴近航迹 (旧 scenario_dense_airspace 已删除) |

### 当前开发阶段

**Phase 1: 场景生成与传感器仿真** ✅ 已完成
- 真相层（第1层）全部完成：运动模型(CV/CA/CT/COMPOSITE)、坐标转换(10个函数含ned_vector_to_ecef)、轨迹生成
- 传感器模型层（第2层）全部完成：6种机载传感器 + 地面雷达 + 可见性判断 + 角度覆盖 + sensor_update_due采样调度
- GUI主控 `simulation_gui.m` 已完成 (含CA加速度配置+回放控制+传感器覆盖范围可视化)
- 3D/2D可视化完成: 静态绘制 + 动画回放 (animate_trajectories + draw_anim_frame)

**Phase 2: 平台内在线原生量测融合** ✅ 已完成 (2026-07-17)
- `platform_fusion/` 目录实现完整的在线原生量测融合引擎:
  - 跨帧持久会话管理 (step_track_master_online + init_track_master_online)
  - 6类机载传感器量测适配为统一原生量测 (position3d/azimuth1d/range_az_el_rdot等)
  - 分簇MDA关联 (冲突图分解+联合量测元组) + GNN/JPDA/MHT备选
  - 批量EKF状态更新 + 低维量测缓存
  - 航迹起始 (位置命中累计+最小二乘初速) → M/N确认 → 滑行(coasting) → 删除
  - 传感器属性汇总 (sensor_attrs: radar/eoir/esm/adi/tcas/adsb)
  - 正式接口 `run_platform_fusion(onboard_meas, ownship_state, sim_config)` 不读取真值
  - GUI适配 `run_platform_fusion_adapter.m` 发布 confirmed/coasting 航迹
- `fusion/run_fusion.m` 已重构为4模块串行调度器 (272行)

**Phase 3: 体系级融合 (T2TA)** ✅ Phase D 完成 (2026-07-17)
- `fusion/run_system_fusion.m` (1490行, 11 persistent):
  - Phase A: 地面雷达站级航迹跟踪 (CV预测→GNN关联→EKF更新→M/N管理, 按站物理隔离)
  - Phase B: 五模块T2TF数据链融合 (打包→8s延迟队列→协方差重构→1500帧历史对齐→M/N=2/3序贯关联→属性旁路缝合)
  - Phase C: 微观埋点与离线评估 (9字段微观日志+1Hz 3D空间快照+4维统计量)
  - Phase C.2 OOSM运动学融合: ❌ 已回退 (12字段协议信息降维→协方差失真→公里级位置爆炸)
  - Phase D: 物理隔离重构 (修复"上帝视角"漏洞: 接收端独立缓存rx_gr_tracks+盲推外推, 消除8~16s链路延迟)
  - 当前架构: T2TA纯关联模式 — 6D Hungarian + M/N滑窗 + 属性旁路缝合, 不做运动学融合
- 4个离线分析脚本: Ground_station_tracks_analyze / T2TA_tracks_analyze / T2TA_Correct_associationate_rate / analyze_algorithm_time
- Phase D 冒烟测试 `tests/test_phaseD_smoke.m` 通过

**Phase 4: 综合识别与威胁评估** ✅ v3.1 已接入 (2026-07-20)
- `fusion/recognition_v31/`：D-S证据融合识别、AHP+熵权综合威胁评估及其默认配置。
- `run_identification.m`：只消费体系级航迹已经关联的 `sensor_attrs` 与航迹状态；雷达/ESM/ADS-B作为证据源，ADI当前只上报位置，不作为敌我识别证据。属性传感器缺少某一识别维度时，只为该维度补充低置信度航迹证据。`target_id_true` 和其他真值字段仅供评估，禁止进入识别关联。
- `run_threat_assessment.m`：以航迹几何量构造距离、速度、接近率、高度效用，以识别的类型、敌我、军民属性进行修正，输出 `score`、`level`、`alert`、`F_vector` 及中间量。
- 评估显示：`run_fusion` 不修改算法输入输出契约的前三个返回值，额外提供诊断输出；GUI 在仿真结束时通过 `compute_pipeline_metrics.m` 汇总平台/体系融合位置与速度RMSE、覆盖率、识别类型/敌我准确率、威胁输出分布和各模块耗时。真值仅用于评估。
- 运行进度：GUI 每个仿真步刷新步骤号、完成百分比、量测数、四模块输出数，以及平台融合/体系融合/识别/威胁评估/总计的单步耗时和累计耗时；运行进度对话框支持取消。需要逐步写入命令行时勾选“逐步输出到命令行”，默认关闭以避免 15000 步默认仿真被控制台 I/O 拖慢。关闭窗口会先停止仿真，运行回调检测到窗口失效后直接返回，不再访问已删除控件。
- 左侧布局：为兼容 MATLAB R2022，取消固定高度内部画布和整列滚动定位。左侧改为“场景配置”和“运行与回放”两个页签：前者承载仿真参数、本机配置、目标配置，后者承载运行、回放、传感器覆盖、统计和状态；目标配置使用场景页剩余高度，不再挤压下方运行控件。

**Phase 5: 预处理层补全** 🔲 待实现
- `preprocessing/coordinate_transform.m` / `time_sync.m` / `data_format_unify.m` / `error_correction.m` 均为占位
- `run_preprocessing.m` 当前仅做来源分流 (onboard_meas / ground_radar_meas)
- 预处理层实际坐标转换已在各模块内分散实现, 此处指统一预处理流水线

---

### 开发历史与关键里程碑

**2026-06-17 — 信源性能参数对齐**
- 依据《信源性能参数0611(外发版)》重写 `config/sensor_params.m`
- 新增 `sensor_models/in_sensor_coverage.m` 统一处理角度覆盖
- 新增 `scenarios/scenario_random_airspace.m` 作为默认场景

**2026-06-29 — 场景v2需求确认**
- 各类型高度/速度/RCS范围按v2表填入; 雷达距离分辨率50m, 俯仰精度3°

**2026-07-01 — 架构澄清与联调基础设施**
- 新增 `sensor_models/sensor_update_due.m`; 仿真步长下调至 0.02s
- 场景种子复现修复; 新增样例数据+20目标交叉场景

**2026-07-03~06 — 体系级融合 Phase A + Phase B**
- Phase A: `ground_radar_to_ecef.m` + 地面雷达站级跟踪
- Phase B: `run_system_fusion.m` 五模块T2TF (1006行), 严格遵守12字段降维+8s延迟约束

**2026-07-07~08 — 体系级融合 Phase C**
- 微观事件埋点+1Hz 3D空间快照+4维统计量; 3份评估数据文件

**2026-07-14 — OOSM运动学融合回退 (Phase C.2)**
- 12字段协议截断协方差→静态对角协方差盲目乐观→公里级位置爆炸
- 当前架构锁定为纯T2TA模式 (不做运动学融合)

**2026-07-16 — 雷达量测坐标与径向速度修正**
- 新增 `ned_vector_to_ecef.m`; 雷达/地面雷达/TCAS径向速度统一在ECEF系投影
- 验证: NED/ECEF位置闭环误差 1.93e-10 m; 径向速度误差 1.14e-13 m/s

**2026-07-16 — 20目标冲突分簇MDA + 关联门限收紧**
- 错误关联数 794→119, 错配率 20.92%→3.17%, 位置RMSE 251.35→191.02 m

**2026-07-17 — ESM/ADI量测适配与航迹生命周期重构**
- ESM: az_emitter仅方位1D进入融合; ADI: adi_pos经纬高→ENU相对位置
- 航迹确认: 位置命中跨时刻累计+最小二乘初速, 确认最短时长2.0s
- EOIR/ESM方位量测只能辅助更新, 不能单独维持航迹

**2026-07-17 — 正式平台级融合接口 + GUI入口去重**
- `fusion/run_platform_fusion.m`: 正式三输入单输出; 删除同名 `platform_fusion/run_fusion.m`
- GUI恢复调用 `run_fusion(preprocessed, sim_config)` 正式总入口
- 删除真值fallback航迹分支; GUI仅绘制confirmed/coasting航迹

**2026-07-17 — 体系级融合 Phase D: 物理隔离重构**
- 修复"上帝视角"漏洞: 新增rx_gr_tracks接收端缓存(第11 persistent)
- 盲推外推: pos_ecef += vel_ecef * (current_time - 采样时间)
- 冒烟测试通过: 物理隔离✅ / 盲推连续性(1197次校验, 最大残差1.14e-9m)✅

**2026-07-19 — run_joint_online 快速预览模式 + 虚假航迹率独立绘图**

---

### 累积修复清单

- **GUI与可视化修复**: 地面雷达站3D标记高度偏移 / 2D图例ishandle报错 / R2022a ItemHitFcn空对象 / 负高度航迹 / 坐标轴NaN防护 / 融合虚线大跨度断点
- **仿真引擎修复**: pi变量遮蔽 / 错误诊断增强(catch+getReport) / 场景种子复现 / 低维量测缓存去重 / 航迹库状态契约保护
- **融合算法修复**: coasting航迹纳入评估 / 虚假航迹10km一对一匹配 / 进度输出每5% / 暂停GIF导出
## 13. GUI 模块 (`simulation_gui.m`)

### 13.1 功能概述
基于 MATLAB uifigure + uigridlayout 的过程式 GUI (无 classdef，使用 App Designer 风格组件)。

### 13.2 界面布局
| 区域 | 位置 | 内容 |
| ------ | ------ | ------ |
| 场景配置页 | 左侧页签一 | 仿真参数、本机配置、目标配置：目标列表(listbox)、添加/删除/更新、场景类型下拉框、生成场景/场景配置按钮、型号/类型/敌我/位置/速度/RCS/运动模型/ω/**加速度(An/Ae/Ad)**/IFF/ADS-B/辐射源 |
| 运行与回放页 | 左侧页签二 | 运行仿真、仅生成场景、停止、清除图形、导出结果、保存配置/加载配置；回放、传感器覆盖显示、传感器统计和运行状态 |
| 3D可视化 | 右上 | axes3d, ENU坐标系, 自由旋转, 动画回放 |
| 2D俯视图 | 右下 | axes2d, 上帝视角鸟瞰, 距离标尺圈+方位十字线, 动画回放 |

### 13.2.1 响应式布局
GUI 使用 `uigridlayout` 管理主窗口缩放。
- **左侧面板**: 主网格列宽为 520px；采用 `uitabgroup` 将互斥操作分为两个页签，避免 MATLAB R2022 `uipanel.Scrollable` 对固定内部画布的初始位置和滚动范围处理不一致。
  - **场景配置**: 仿真参数和本机配置为固定行，目标配置占用其余高度；目标编辑区自身保留滚动能力。
  - **运行与回放**: 运行控制、回放控制、传感器覆盖显示、传感器统计和状态均位于独立页签内，始终不会被目标编辑区裁剪。
- **右侧3D/2D面板**: 由右侧网格上下各占一半并随窗口大小自适应。

### 13.3 核心功能
- **目标场景生成**: 目标配置区提供场景类型下拉框，支持 `scenario_random_airspace` 默认密集空域场景(50~100批目标, 含交叉/平行贴近航迹)、`scenario_crossing_groups20` 20目标四横四竖棋盘交叉调试场景，以及独立的 `scenario_crossing_close_groups20` 20目标双组近距交叉调试场景。近距交叉场景中A/B两组各10个目标分别按西向东、南向北飞行，在中段90度交叉；组内航路间隔默认300m，B组采用150m半格横向错位，实际交叉距离不低于 `min_approach_distance`（默认20m），不会重合。交叉中心位于本机前方约120km，目标真实高度、速度和RCS均从v2类型档案取值。类型比例为12民航、2战斗机、2直升机、2导弹、1运输机、1预警机，全体目标敌我固定10敌/10我。该选项不替代棋盘式交叉场景。
- **纯平行场景**: `scenario_parallel_separated_groups20` 单独生成20条东向平行航路，标称横向间隔20m，实际间隔加入2%余量约为20.4m，以满足 `min_track_separation_m`（默认20m）和 `min_approach_distance`。不同类型的真实速度只造成同航向的前后错位，不会形成航迹交叉；类型比例和敌我比例同近距交叉场景。
- **运行中关闭**: 点击窗口关闭按钮时不再弹出阻塞确认框；GUI立即写入停止/退出请求，仿真循环在当前步完成后跳过不完整结果的统计、动画和评估并安全销毁窗口。进度更新使用 `drawnow` 处理关闭、停止和进度框取消事件，避免关闭请求长期排队。
- **仅生成场景**: 运行控制区的同名按钮生成真值轨迹、全部传感器量测和回放画面，但不调用预处理、平台/体系融合、识别、威胁评估及精度统计。
- **运动模型选择**: CV / CA / CT 下拉选择 (本机和各目标独立配置)
- **CA加速度配置**: 选择CA运动模型时可设置 An(m/s²)、Ae(m/s²)、Ad(m/s²) 三轴加速度
- **传感器勾选**: 6种传感器可独立启用/禁用
- **实时进度**: 仿真过程中实时更新进度百分比和当前检测数
- **动画可视化**: 仿真完成后自动初始化3D+2D动画, 先显示完整轨迹
- **结果导出**: 将仿真结果保存为 `.mat` 文件
- **配置保存**: 将当前所有GUI参数(本机/目标/仿真参数/传感器/加速度)保存为 `.mat` 文件
- **配置加载**: 从 `.mat` 文件恢复所有GUI配置, 便于调试和记录
- **轨迹回放**: 仿真完成后支持逐步回放, 可调速度(1x~50x)和步间隔(1~100步), 支持拖拽滑块跳帧

### 13.4 数据存储
所有 GUI 状态数据存储在 `figure.UserData` (app struct) 中，嵌套回调函数通过 `get(fig, 'UserData')` / `set(fig, 'UserData', app)` 读写。

新增回放相关字段:
- `app.anim_data`: animate_trajectories返回的动画数据struct
- `app.playback_timer`: MATLAB timer对象句柄
- `app.playback_playing`: bool, 是否正在播放
- `app.playback_frame`: 当前帧索引
- `app.playback_speed_vals`: [1,2,5,10,20,50] 速度倍率
- `app.playback_skip_vals`: [1,5,10,50,100] 步间隔

### 13.5 plot_3d_scene 接口 (静态绘图, 保留用于命令行模式)
```matlab
plot_3d_scene(ax, ground_truth, sim_config)
```
- `ax`: axes句柄 (由GUI提供或独立figure)
- 坐标系: NED → ENU (X=东, Y=北, Z=上)
- 颜色编码: 本机=蓝, 敌方=红, 我方=绿, 民航=青, 未知=金黄
- 线型编码: CV=实线, CA=虚线, CT=点划线
- 标注: 起点(型号名)、终点(三角箭头)、沿途时间标记
- 需要 `ref_ecef` 参数: 从 `sim_config.ref_lla` 计算

### 13.6 plot_2d_overhead 接口 (静态绘图, 保留用于命令行模式)
```matlab
plot_2d_overhead(ax, ground_truth, sim_config)
```
- 2D俯视: X=东向(E), Y=北向(N), 等比例坐标轴
- 以本机起点为圆心的距离标尺圈 (自动计算合理间距)
- 方位角N/E十字线
- 各目标起点标注高度信息
- 颜色/线型编码与3D视图一致

### 13.7 动画系统 (GUI模式使用)
```matlab
anim_data = animate_trajectories(ax3d, ax2d, ground_truth, sim_config)
draw_anim_frame(anim_data, frame_idx)
```
- `animate_trajectories`: 预计算所有ENU坐标, 设置坐标轴静态元素(起点/参考圈/图例/地面), 创建动态线条和marker句柄, 返回anim_data
- `draw_anim_frame`: 通过 `set(handle, 'XData', ...)` 高效更新显示, 帧号1~n_steps
- 回放由 MATLAB timer 驱动 (固定30fps), 通过 speed_val × skip_val 控制每tick推进的帧数
- 播放/暂停/重置/滑块拖拽均在GUI回调中实现

#### 传感器覆盖范围可视化
- GUI中提供传感器覆盖显示控制面板(复选框: 雷达/光电/ESM/IFF/ADS-B/TCAS)
- 勾选复选框后, 在3D和2D视图中以半透明扇形/球形显示传感器覆盖范围
- 传感器范围跟随本机位置动态更新(播放/拖拽滑块时自动刷新)
- 颜色编码: 雷达(红), 光电(绿), ESM(蓝), IFF(黄), ADS-B(青), TCAS(品红)
- 覆盖范围参数:
  - 雷达: 200km (从sensor_params读取max_range), 方位0-360°, 俯仰-5~60°
  - 光电/红外: 30km (晴天), 窄视场角锥体
  - ESM: 400km 全向球形 (被动接收电磁信号)
  - IFF: 350km 全向球形 (机载应答机接收)
  - ADS-B: 370km 全向球形 (200海里空对空接收)
  - TCAS: 70km 全向球形 (防撞系统有效范围)
- 实现函数: `update_sensor_ranges()`, `draw_sensor_coverage()`, `draw_sensor_cone()`, `draw_sensor_sphere()`

### 13.8 配置保存/加载格式
保存文件变量名: `gui_config` (struct), 包含:
- `save_time`: 保存时间戳
- `sim_time`, `sim_dt`, `rng_seed`: 仿真参数 (字符串)
- `own_lat/lon/alt`, `own_vn/ve/vd`, `own_motion_idx`, `own_omega`: 本机参数
- `own_an/ae/ad`: 本机加速度 (CA模型, 字符串)
- `sensor_enabled`: [1x6] 传感器启用状态
- `n_targets`: 目标数量
- `targets(i)`: 各目标参数 (.id, .type_code, .affiliation, .model_name, .pos_lla, .vel_ned, .rcs, .motion_model, .omega, .acc_ned, .has_iff, .has_adsb, .is_emitter)

---

## 14. 注意事项

1. **不使用面向对象**：所有功能用函数+struct实现，避免 classdef
2. **struct 字段命名一致**：严格遵循第4-5节定义的字段名
3. **坐标系**：内部统一ECEF，传感器输出可为极坐标，在预处理层转换
4. **单位**：距离(m)，速度(m/s)，角度(rad/deg需标明)，时间(s)，频率(Hz)
5. **随机数可复现**：使用 `rng(seed)` 设置随机种子
6. **每次修改后同步更新本文档的开发进度表**
7. **GUI 使用 uifigure/uigridlayout**，配合 App Designer 风格组件 (uidropdown/uieditfield/uicheckbox 等)
8. **除非指定 否则不执行 git操作

## 15. 客户确认项（Initial Client Confirmations）

> 完整甲方确认清单(项目优先级/输出接口/真相标注/性能目标/威胁规则/验收基线/安全级别/联络审批等)
> 已移至 [`docs/client_confirmations.md`](docs/client_confirmations.md)，供项目启动与验收对接使用。

## 16. 2026-07-16 雷达量测坐标与径向速度修正

- 多功能雷达量测绘图不再把本机局部ENU偏移直接叠加到固定参考ENU；现按“本机局部NED → ECEF → 固定参考ENU”完整转换。
- 雷达量测图改为等比例坐标轴，避免三维显示比例对量测散布方向造成额外视觉拉伸。
- 新增 `ground_truth/coordinate/ned_vector_to_ecef.m`，轨迹生成的 `.vel_ecef` 现为真实ECEF速度，不再直接保存NED分量。
- 机载雷达、地面雷达和TCAS的视线速度投影统一在ECEF坐标系计算，消除ECEF相对速度与NED视线向量混用。
- 验证结果：NED/ECEF位置闭环误差 `1.93e-10 m`；无噪声雷达量测绘图回到真值点误差 `0 m`；径向速度误差 `1.14e-13 m/s`；20目标联合在线流程100帧冒烟测试通过。

## 17. 2026-07-16 暂停联合在线动图导出

- `run_joint_online` 暂停调用 `write_joint_track_gif`，默认运行及传入 `saveAnimationGif=true` 时均不再生成GIF，以缩短算法调试阶段的总运行时间。
- 保留 `result.animationGifPath=''` 字段和 `write_joint_track_gif.m` 实现，后续算法稳定后可直接恢复调用。
- 静态融合结果图、雷达量测图以及可选联合诊断图保持不变。

## 18. 2026-07-16 20目标冲突分簇MDA

- `run_joint_online` 的原生量测MDA不再按“全场航迹数大于8”直接退化为逐传感器Hungarian分配。
- 门控后按共享候选量测建立航迹—量测冲突图，将全场问题拆成互不共享量测的独立簇；默认8条及以下的小簇执行完整联合MDA。
- 大冲突簇使用联合量测元组的收益优先近似分配，保持同一量测只能分配一次，并继续使用跨传感器联合新息、属性和质量代价。
- `run_joint_online` 默认每传感器保留2个候选、每航迹最多40个联合元组；可通过 `mdaExactClusterMaximumTarget`、`mdaMaxCandidatePerSensor`、`mdaMaxTuplePerTarget` 覆盖。
- `init_track_master_online` 已显式传递上述三个分簇MDA参数及可选 `mdaTupleGateThreshold`，确保入口覆盖值实际进入关联核心。
- 固定随机种子、12秒/600帧对比：错误关联数 `794 → 154`，已关联量测错配率 `20.92% → 4.04%`，位置RMSE `251.35 m → 171.14 m`；确认参数传递生效后的复测平均单帧 `0.1030 s`、P95 `0.1474 s`，整次运行 `66.2 s`（计时会随机器负载波动）。

## 19. 2026-07-16 联合在线运行进度

- `run_joint_online` 默认输出准备、真值生成、融合循环、后处理四个阶段状态；融合循环默认每5%输出帧数、仿真时间、实际耗时、预计剩余时间、航迹数、确认数及累计转换/关联量测数。
- 新增运行参数 `showProgress`（默认 `true`）和 `progressIntervalPercent`（默认5，可设0.1~100）；低频输出避免逐帧打印拖慢运行。
- 结果新增 `result.runElapsedSecond`，`JOINT_RUN_DONE` 同步输出整次运行耗时。

## 20. 2026-07-16 关联门限收紧

- `joint_fusion_options` 收紧原生量测关联：`gateThreshold 64→20`、联合元组门限显式设为50、`missPenalty 250→120`、缺失传感器代价设为10。
- 新航迹/二次门限调整为 `16/64`，无标识航迹接纳带标识量测的最大距离由20km缩小至3km。
- 雷达关联和更新的径向速度标准差下限均由300m/s恢复至10m/s；低维量测缓存年龄由2s缩短至1s。
- 类型/敌我/RCS代价权重调整为 `2.0/2.0/0.5`，过程噪声位置/速度调整为 `[20,20,10] m`、`[6,6,4] m/s`，雷达/TCAS初始速度标准差调整为300m/s。
- 固定随机种子、12秒/600帧复测：错误关联 `154→119`，已关联量测错配率 `4.04%→3.17%`，关联数 `3810→3749`，位置RMSE `171.14→191.02 m`；P95单帧 `0.1104 s`，整次运行 `49.5 s`。该配置优先减少可疑关联，接受少量漏关联增加。

## 21. 2026-07-16 融合虚线大跨度显示修正

- `build_online_plot_result` 新增 `fusedTrackId(target, frame)`，记录每个真值显示槽位逐帧实际对应的系统航迹号；该字段仅用于显示连续性判断，不反馈给关联算法。
- `plot_main_style_results` 在系统航迹ID切换时插入断点，不再把逐帧真值重映射后的两条不同系统航迹强行连接成大跨度虚线。
- 增加显示层相邻点跳变保护，默认 `maximumFusedPlotStepDistance = 2000 m`；超过该距离的相邻融合点断线，可由调用参数覆盖，设置为 `Inf` 可关闭。
- 修正只作用于静态航迹图，原始 `fusedState`、位置误差、覆盖率、RMSE及关联统计保持不变。

## 22. 2026-07-17 ESM/ADI量测适配与航迹生命周期重构

- 量测适配器新增当前ESM实际输出 `az_emitter`，按一维方位角 `azimuth1d` 进入融合，不再要求不存在的俯仰角；ESM敌我编码统一映射到融合侧编码。
- 量测适配器新增当前ADI/IFF实际输出 `adi_pos`，将绝对经纬高转换到固定参考ENU，再减去本机ENU位置，形成目标相对本机的 `position3d` 量测；经纬高协方差同步换算为ENU米制协方差。
- `native_measurement_model` 与 `initialize_local_track_from_measurement` 新增 `position3d` 支持；IFF传感器协方差修正为配置标准差平方，不再误用本次随机噪声样本平方。
- 航迹确认改为“跨时刻有位置能力量测命中”：雷达、TCAS、ADI/IFF、ADS-B可累计；EOIR/ESM方位量测只能辅助更新，不能累计命中、清零丢失计数或单独维持航迹。
- 新航迹保存最近5个位置/时间历史点。雷达、TCAS等无完整速度量测的航迹在至少2个跨时刻位置点后用最小二乘估计初速，默认连续3次有效命中且速度已初始化后才确认；同一帧多传感器上报只计一次时间命中。
- 新增可调参数 `confirmationKinematicHitCount=3`、`kinematicConfirmationMaximumGapSecond=1.5`、`maximumInitialSpeedMeterPerSecond=1500`、`initialVelocityBlend=0.7` 与 `positionInitialVelocitySigma=300`。
- 定向验证：ESM/ADI/雷达合成量测转换结果为 `3/3`，无跳过；雷达第1次命中未确认、方位辅助量测后命中数仍为1、第3次位置命中后确认且估计速度为 `100 m/s`；TCAS在第2次命中估计速度 `92.89 m/s`、第3次命中以 `98.89 m/s` 确认。3.2秒20目标短场景中ADI/IFF转换/关联均为12条、ADS-B转换/关联均为36条，跳过0条，最终17条航迹中14条确认，位置RMSE为 `19.30 m`。

## 23. 2026-07-17 正式平台级融合接口

- `fusion/run_platform_fusion.m` 已按正式方案实现 `platform_tracks = run_platform_fusion(onboard_meas, ownship_state, sim_config)`，用持久在线会话调用 `platform_fusion/` 原生量测融合核心，彻底移除真值加80m噪声的占位航迹。
- 所有传感器检测项新增 `local_track_id`：它模拟传感器内部已正确完成起批的本地航迹号。每个传感器首次检测到目标时独立分配下一个批号，后续即使漏测或重新出现仍保持不变；不同传感器因数据率、覆盖范围和首次发现顺序不同可得到不同数值，例如同一目标可为 `[radar=1,eoir=9,esm=22,iff=3,adsb=1,tcas=11]`。预处理原样透传，`track_master_measurements_to_fusion` 写入原生量测 `trackId`；滑窗关联只在同一传感器内使用该本地批号，绝不以它跨传感器直接等同目标，也不使用 `target_id_true` 做融合决策。
- 接口边界只接收本机 `radar/eoir/esm/iff/adsb/tcas` 六类量测，主动排除 `ground_radar`；空量测帧仍执行预测和航迹滑行，不会提前清空已有航迹。
- 平台航迹统一输出 `id/time/pos_ecef/vel_ecef/cov/status/source/sensor_attrs/target_id_true`；`sensor_attrs` 按航迹保存雷达、EOIR、ESM、ADI、TCAS、ADS-B已关联报告属性，状态支持 `tentative/confirmed/coasting`。
- `platform_fusion/run_platform_fusion_adapter.m` 为GUI适配层：调用正式平台接口，只向GUI发布 `confirmed/coasting` 航迹，并由平台航迹属性生成识别输入后继续威胁评估。
- MATLAB定向验证通过：存在 `ground_truth_ref` 且无量测时输出为空；误传地面雷达时输出为空；三帧雷达量测由航迹ID 1完成确认且不使用仿真真值ID 999，下一空量测帧输出 `coasting`；雷达RCS与ADS-B呼号均进入 `sensor_attrs`；GUI适配层同步输出1条航迹、识别和威胁结果。

## 24. 2026-07-17 run_joint_online滑行航迹评估修复

- 修复平台航迹新增 `coasting` 状态后，`build_online_plot_result` 仍只保留 `confirmed`，导致已关联到滑行航迹的量测因评估侧找不到航迹而被错误计为 `wrong association` 的问题。
- 关联正确率现在使用全部活动航迹映射 `assignedTrackId`；状态误差和3D轨迹绘图使用 `confirmed + coasting` 已建立航迹，`tentative` 只参加关联诊断。
- `finalize_track_master_online` 的位置/速度误差及覆盖率同步纳入 `coasting`，与GUI发布边界和平台航迹生命周期语义保持一致。
- 20目标3.2秒/160帧定向验证：`fusion_metrics` 与 `fusion_plot` 的关联计数完全一致，均为正确249、错误1、漏关联917；历史中包含140个 `coasting` 样本，位置RMSE为 `19.30 m`，不再出现评估侧将滑行航迹批量误判为错误关联。

## 26. 2026-07-17 run_joint_online虚假航迹指标

- 虚假航迹定义为：当前帧中状态为 `confirmed/coasting` 的已建立航迹，无法在10 km评估门限内与任一真值目标完成一对一匹配。
- `fusion_metrics` 与 `fusion_plot` 新增逐帧虚假航迹数、已建立航迹数、累计虚假航迹样本数、虚假航迹率、最终帧虚假航迹数及最大虚假航迹数。
- 总关联柱状图新增 `False track`，逐帧关联图新增虚假航迹数量和比例曲线；`JOINT_RUN_DONE` 新增 `falseTracks` 与 `falseRate` 终端摘要。
- MATLAB 定向验证通过：人为构造1条真航迹和1条距离真值25 km的滑行航迹，指标为虚假 `1/2`、虚假率 `50%`、最终/最大虚假数均为1；20目标3.2秒/160帧真实短场景中，已建立航迹样本154个、虚假航迹样本0个、最终/最大虚假数均为0，`fusion_metrics` 与 `fusion_plot` 完全一致。

## 25. 2026-07-17 GUI融合入口去重与平台航迹真值标注

- 删除同名的 `platform_fusion/run_fusion.m`，新增 `platform_fusion/run_platform_fusion_adapter.m`；`simulation_gui` 的入口校验和逐帧调用同步改名，工程中只保留 `fusion/run_fusion.m` 一个 `run_fusion`。
- `fusion/run_platform_fusion.m` 输出新增 `target_id_true`。该字段在MDA/EKF及航迹管理全部完成后，使用诊断字段 `rawTruthId` 与 `assignedTrackId` 建立“系统航迹ID—真值目标ID”累计投票映射；未知值为0。
- 真值投票状态与融合 `platform_session` 分离，不回写航迹库，也不参与下一帧代价矩阵、状态更新或航迹管理；空量测和`coasting`帧沿用已有评估映射。

## 27. 2026-07-17 GUI恢复正式融合总入口

- `simulation_gui.m` 的逐帧融合调用由 `run_platform_fusion_adapter(preprocessed, sim_config)` 恢复为正式总入口 `run_fusion(preprocessed, sim_config)`。
- GUI启动时的入口路径校验同步指向 `fusion/run_fusion.m`；平台级、体系级、识别和威胁评估内部实现均未修改。

## 28. 2026-07-19 移除真值后备融合航迹

- 删除 `fusion/run_fusion.m` 在 `system_tracks` 为空时读取 `preprocessed.ground_truth_ref`、以真值位置加噪声和真值速度构造 `source='fallback'` 航迹的分支。
- GUI 保持从 `results.fusion_tracks_history` 绘制紫色虚线；现在其中仅包含正常融合链输出。无可发布融合航迹时，`tracks`、`identity` 和 `threat` 均保持为空，不再将真值衍生结果显示为融合航迹。

## 29. 2026-07-19 GUI仅绘制已确认融合航迹

- `simulation_gui.m` 的 `build_fused_tracks_enu` 新增发布边界：仅将状态为 `confirmed` 或 `coasting` 的融合航迹加入紫色虚线绘图数据；`tentative` 航迹继续在融合器内部进行确认判定，但不再显示。

## 30. 2026-07-19 run_joint_online 快速预览模式

- `run_joint_online(struct('preview', true))` 新增快速预览模式，默认每10个源仿真帧保留1帧进入原有量测转换、MDA、EKF、航迹管理与威胁评估链；可通过 `previewFrameStride` 调整抽帧间隔。
- 预览保留源帧的真实时刻、真值状态和量测生成帧号，并在结果中记录 `result.preview.sourceFrameIndices`；输出真值/历史同步抽帧，便于绘图和指标索引。该模式用于快速观察和调试，因时间分辨率降低，不能替代正式全帧结果作性能对比。
- 入口新增数值运行方式：`run_joint_online(1)` 为正常全帧模式，`run_joint_online(0)` 为默认十倍抽帧预览模式；结构体调用可使用 `runMode=1/0`，且其优先级高于旧的 `preview` 开关。
- 修复预览抽帧期间低维量测缓存去重：对缓存条目的 `sensorId/time` 先验证标量性，异常元数据条目不参与重复判定，避免 `&&/||` 接收向量操作数而中断仿真。
- 修复在线量测融合航迹库的状态契约保护：每帧预测/关联前校验 `state` 为有限6维、`covariance` 为有限6×6；发现空状态或坏协方差航迹时输出带航迹ID的警告并移除，避免 `native_measurement_model` 因索引空状态而中断。
- 修正空 `position` 的真实入口：量测模型中的 `position = state(1:3) - sensorPosition` 在 `sensorId` 为0/空/越界时同样会变空。现在线性化前校验每条原生量测的标量传感器ID、时刻、支持的量测类型及一致的有限 `z/R` 维度；非法量测不进入关联/缓存，且按源索引回填分配结果。
- 航迹确认新增真实时间约束 `confirmationMinimumDurationSecond=2.0`：除连续3次位置命中和速度初始化外，从当前连续命中段首次命中起还必须经过至少2秒才可转为 `confirmed`；正常/预览模式使用相同物理时间标准，命中中断后重新计时。该参数仅推迟航迹发布，不改变量测关联门限。

## 31. 2026-07-19 run_joint_online 虚假航迹率独立绘图

- `plot_main_style_results` 的总关联柱状图仅保留正确关联、错误关联和漏关联，不再混入分母口径不同的虚假航迹率。
- 逐帧关联统计图仅保留正确、错误、漏关联、已分配数量及累计正确率，不再叠加虚假航迹曲线。
- 新增独立的 `fusion false track rate` 图：上半图显示逐帧虚假航迹数与已建立航迹数，下半图显示逐帧虚假航迹率，并在标题中标明累计“虚假航迹样本数 / 已建立航迹样本数”。

## 33. 2026-07-23 运行时内存诊断

- 新增 `evaluation/memory_snapshot.m`：安全读取 MATLAB 进程占用、可分配数组空间和物理内存信息；平台不支持 `memory` 时返回不可用状态，不中断仿真。
- 新增 `memory_monitor_init/sample/should_sample/finalize`：默认每 100 帧记录一次真相生成、传感器、地面雷达、预处理、融合链与历史写入边界的进程内存，结果保存到 `results.memory_profile`。最终汇总 `ground_truth`、各类量测/航迹/识别/威胁/诊断历史的 `whos` 大小，用于定位持续驻留的数据结构。
- 每次初始采样及每个采样帧均覆盖写入 `results/memory_diagnostics_latest.mat`。该文件仅含小型诊断记录；即使 MATLAB 因内存耗尽未生成完整结果，也可读取最后一次采样以查看故障前的进程内存和模块阶段。
- `fusion/run_fusion.m` 在同一采样帧内额外记录平台内融合、体系级融合、综合识别和威胁评估四段的进程内存增量，并随 `diagnostics.memory` 写入历史；该数据用于归因模块边界，不表示 MATLAB 分配器可立即归还内存。
- GUI“运行与回放”页新增“内存剖析”复选框，默认关闭。勾选后用 MATLAB `profile -memory on` 记录函数级 `PeakMem`、累计分配/释放与调用次数；仿真完成后“融合与评估结果”窗口新增“内存诊断”页，同时命令行输出进程基线/峰值、前三个常驻对象和前三个函数热点。函数级剖析会增加时间和内存，仅用于复现问题时启用。

## 34. 2026-07-28 四场景全向部署与机载量程

- 默认目标初始分布范围调整为 1~80km。`scenario_random_airspace` 本来就逐目标按 0~360 度方位采样；三个结构化20目标场景新增 `sample_omni_scene_center`，按随机种子将编队/交叉中心部署到本机周边任意方位，且通过 `relative_path.center_e_m` 与 `generate_relative_trajectory` 保持真值轨迹、GUI初始目标和相对运动一致。
- 棋盘交叉、近距交叉和纯平行场景的目标组成、敌我比例、最小间距及交叉/平行几何不变。近距交叉仍要求高速目标在仿真中段到达交叉区，因其初始进场距离由“速度 × 交叉时间”决定，个别高速目标可超过80km；本次不为满足量程而改变既有交叉时序或目标速度档案。1~80km 对该场景指编队交叉中心，不应误读为所有高速进场点的全程硬边界。
- `config/sensor_params.m` 的机载雷达 `ref_range/max_range` 均设为20km，仍为前方扇区且保留RCS四次方根缩放；EOIR在晴天、薄雾和小雨下的作用距离统一设为80km、方位保持全向。后向目标会由EOIR及其它全向信源提供量测，雷达不会因场景全向部署自动改为全向扫描。

## 32. 2026-07-21 ESM单方位与20目标网格场景

- `esm_sensor.m` 的接口明确为 `az_emitter`：`meas_value` 与 `meas_cov` 均为一维方位角；真实俯仰角只参与ESM内部覆盖判定，不进入传输、关联或识别输入。平台量测适配文档同步改为 `azimuth1d`。
- 恢复 `relative_path` 真值轨迹：`run_ground_truth` 在目标声明相对路径时调用 `generate_relative_trajectory`，目标随本机平移且速度在ECEF坐标系正确叠加，避免本机前飞后目标落入后向盲区。
- `scenario_crossing_groups20` 更新为两组各10目标的四横四竖棋盘航迹：东向/南向严格90度、相邻主航迹间距约1km、每条主线含2~3个同向目标；第2、第4条横向主线各有一对同平面位置但垂直相差约1km的副航迹。目标高度限制为8~10km、总敌我固定为10敌/10我；类型档案（含RCS范围）继承GUI“场景配置”。目标随本机保持在前方约73~87km；真值验证最小三维间距为1000.0m。GUI下方2D视图在该相对有界场景自动使用本机相对局部坐标，以展示棋盘交叉；体系融合航迹绘制前同样减去逐帧本机位移，避免全局ENU轨迹错叠到局部图。上方3D视图保留固定ENU全局态势并明确标注“含本机前飞”，因此其屏幕航迹不应按相对90度交叉解读。紫色虚线表示体系级融合航迹，不是传感器范围；图例只显示本机、敌方、我方和体系融合四类，使用显式固定句柄构造以兼容 R2022 的 `AutoUpdate='off'` 行为；左侧“图层与传感器显示”可稳定切换真值/融合航迹显隐。该距离超过光电典型有效距离，是否检测由各传感器量程决定。
- 平台级融合的逐帧输出一直保存在 `results.platform_tracks_history` 并已用于精度统计，但旧GUI只读取 `fusion_tracks_history`，所以仅能看到紫色体系级航迹。现新增橙色点划线“平台融合航迹”、独立图层复选框和图例项；平台/体系两层都在20目标局部俯视图中减去逐帧本机ENU位置，保证可与棋盘真值轨迹直接比较。
- 图层开关细化为本机、敌方目标、我方目标、平台融合、体系融合五项；20目标场景仅有敌/我两类，其他场景中的未知/民航目标随“我方目标”组统一显隐。当前机载雷达的5m^2基准探测距离和硬上限均为20km，仍按RCS四次方根缩放且保持前方扇区；光电晴天、薄雾、小雨的仿真作用距离均统一为80km、方位全向。四种场景的目标初始分布范围统一为1~80km；随机场景逐目标按360度抽样，三个结构化20目标场景按种子将编队中心部署到任意方位，保持既有内部交叉/平行几何。
- 修复图层开关状态回写：动画初始化完成后必须将含 `anim_data` 的 `app` 写回 `figure.UserData`。此前仿真结束尾部重新读取了动画初始化前的 `UserData` 并覆盖局部 `app`，使复选框回调总是读到空动画数据而直接返回；现已在启用回放控件时回写。为彻底隔离回放等回调对 `UserData` 的覆盖，动画句柄同时存入 `figure` 专用 `appdata('track_anim_data')`，显隐逻辑收敛到可独立测试的 `visualization/set_track_layer_visibility.m`。该修复不改动任何融合算法。
- 150km联调结果（`sim_results.json`，2026-07-21）表明高频光电量测进入后需要算法侧专项调参：总量测325,514，其中雷达50,590、光电259,271；平台融合位置RMSE 2,247m、平均活跃航迹12.42，体系级RMSE 1,743m、平均活跃航迹27.64，识别联合准确率0.9%。与原22/31km量程运行相比，量测增加但航迹/识别恶化；场景和接口链路已通，根因应优先检查平台融合对 `bearing2d` 光电量测的关联门限、低维量测缓存和权重，而不是将纯方位量测伪造成带距离量测。
- GUI运行控制新增“仅生成场景”按钮：生成真值、传感器量测、统计和回放，跳过预处理、平台/体系融合、识别、威胁评估及精度统计；结果保留在 `app.results`，可正常导出。
