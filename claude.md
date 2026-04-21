# claude.md — 空域仿真与多传感器融合追踪 (AI Agent 参考文档)

> **本文档供 AI Agent (Claude) 使用，包含项目的完整架构、编码规范、接口定义与开发进度。**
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
Trajectories/
│
├── claude.md                        # 本文档 (AI Agent 参考)
├── CODE.MD                          # 旧版文档 (已迁移至claude.md)
├── README.MD                        # 开发人员文档
├── main_simulation.m                # 仿真主入口 (命令行版)
├── simulation_gui.m                 # 仿真主控GUI (图形界面版)
│
├── config/                          # 配置文件目录
│   ├── default_sim_config.m         # 默认仿真参数配置
│   ├── sensor_params.m              # 传感器参数集中配置
│   └── target_database.m            # 目标型号数据库 (物理参数/RCS/极限飞行信息)
│
├── scenarios/                       # 预定义仿真场景
│   └── scenario_dense_airspace.m    # 多目标密集空域场景 ✅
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
│   │   └── spherical_to_cartesian.m # 极坐标 → 直角坐标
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
│   └── run_sensor_models.m          # 传感器层主调用函数 ✅
│
├── preprocessing/                   # 第3层：数据处理与对齐层
│   ├── coordinate_transform.m       # 测量数据坐标系统一转换 🔲
│   ├── time_sync.m                  # 时间同步 (内插/外推法) 🔲
│   ├── data_format_unify.m          # 异构数据格式统一封装 🔲
│   ├── error_correction.m           # 系统误差校正 (安装误差/姿态角偏差) 🔲
│   └── run_preprocessing.m          # 预处理层主调用函数 (占位透传) 🔲
│
├── fusion/                          # 第4层：融合与评估算法层
│   ├── track_initiation.m           # 航迹起始 🔲
│   ├── data_association.m           # 数据关联 (GNN/JPDA/MHT) 🔲
│   ├── state_estimation.m           # 状态估计与滤波 (EKF/UKF/PF) 🔲
│   ├── track_fusion.m               # 航迹融合 (ML/CI/IDF) 🔲
│   ├── track_management.m           # 航迹管理 (创建/删除/合并/分裂) 🔲
│   ├── identification.m             # 综合识别 (多层级判决) 🔲
│   ├── threat_assessment.m          # 威胁评估 🔲
│   └── run_fusion.m                 # 融合层主调用函数 (占位透传) 🔲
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
├── tests/                           # 单元测试 (空目录)
│
└── results/                         # 仿真结果输出
    └── (自动生成的结果文件)
```

---

## 3. 系统架构 (分层设计)

```
┌─────────────────────────────────────────────────────────────────┐
│                   main_simulation.m (仿真主控)                    │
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
| `sensor_meas(j)` | 第j个传感器的量测 | `sensor_id, sensor_type, time, meas_type, meas_value, meas_cov, target_id_true` |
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
sim_config.dt          = 0.1;        % 仿真步长 (秒)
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
sensor_meas.n_detections   = N;               % 检测到的目标数
sensor_meas.detections(d).target_id_true = id; % 真实目标ID (仿真用)
sensor_meas.detections(d).meas_value = [...];  % 量测值
sensor_meas.detections(d).meas_cov   = [...];  % 量测协方差
sensor_meas.detections(d).meas_type  = 'range_az_el_rdot'; % 量测类型
sensor_meas.detections(d).attributes = struct(); % 附加属性信息
```

### 5.5 传感器量测类型说明
| 传感器 | `meas_type` | `meas_value` 格式 | 附加属性 |
|---|---|---|---|
| 雷达 | `range_az_el_rdot` | `[range, az, el, range_rate]` | RCS值 |
| 光电/红外 | `az_el` | `[az, el]` | 目标图像特征 |
| ESM | `az_el_emitter` | `[az, el]` | 频率/PRI/PW/辐射源类型 |
| IFF | `range_az_identity` | `[range, az]` | 敌我编码/高度 |
| ADS-B | `pos_vel_alt` | `[lat, lon, alt, vx, vy, vz]` | ICAO地址/航班号/类型码 |
| TCAS | `range_alt_bearing` | `[rel_range, rel_alt, bearing]` | TA/RA告警级别 |

---

## 6. 传感器参数规格

### 6.1 雷达参数
```matlab
radar_params.beam_width_az   = 3.0;    % 方位波束宽度 (deg)
radar_params.beam_width_el   = 5.0;    % 俯仰波束宽度 (deg)
radar_params.antenna_gain    = 35;     % 天线增益 (dB)
radar_params.freq            = 9.5e9;  % 载波频率 (Hz), X波段
radar_params.peak_power      = 10e3;   % 峰值功率 (W)
radar_params.pulse_width     = 1e-6;   % 脉冲宽度 (s)
radar_params.prf             = 2000;   % 脉冲重复频率 (Hz)
radar_params.noise_figure    = 4;      % 接收机噪声系数 (dB)
radar_params.max_range       = 200e3;  % 最大探测距离 (m)
radar_params.scan_rate       = 6;      % 扫描速率 (rpm)
radar_params.scan_mode       = 'circular'; % 扫描模式
radar_params.pd              = 0.9;    % 检测概率
radar_params.pfa             = 1e-6;   % 虚警概率
radar_params.sigma_range     = 50;     % 距离测量标准差 (m)
radar_params.sigma_az        = 0.5;    % 方位角测量标准差 (deg)
radar_params.sigma_el        = 0.8;    % 俯仰角测量标准差 (deg)
radar_params.sigma_rdot      = 2.0;    % 径向速度测量标准差 (m/s)
radar_params.data_rate       = 1;      % 数据更新率 (Hz)
```

### 6.2 光电/红外参数
```matlab
eoir_params.fov_wide         = 30;     % 广角视场角 (deg)
eoir_params.fov_narrow       = 3;      % 窄角视场角 (deg)
eoir_params.ifov             = 0.1;    % 瞬时视场角 (mrad)
eoir_params.band             = 'MWIR'; % 工作波段
eoir_params.max_range_clear  = 30e3;   % 晴天最大距离 (m)
eoir_params.max_range_haze   = 15e3;   % 薄雾最大距离 (m)
eoir_params.sigma_az         = 0.05;   % 方位角标准差 (deg)
eoir_params.sigma_el         = 0.05;   % 俯仰角标准差 (deg)
eoir_params.data_rate        = 10;     % 帧率 (Hz)
```

### 6.3 ESM参数
```matlab
esm_params.freq_range        = [2e9, 18e9]; % 频率覆盖 (Hz)
esm_params.sensitivity       = -60;         % 灵敏度 (dBm)
esm_params.sigma_az          = 2.0;         % 方位角标准差 (deg)
esm_params.sigma_el          = 5.0;         % 俯仰角标准差 (deg)
esm_params.poi               = 0.95;        % 截获概率
esm_params.max_range         = 300e3;       % 最大截获距离 (m)
esm_params.data_rate         = 1;           % 数据率 (Hz)
```

### 6.4 IFF参数
```matlab
iff_params.modes             = {'Mode3A', 'ModeC', 'ModeS'}; % 支持模式
iff_params.max_range         = 200e3;   % 有效距离 (m)
iff_params.interrogation_rate = 4;      % 询问速率 (Hz)
iff_params.response_prob     = 0.95;    % 应答概率
iff_params.error_prob        = 0.01;    % 错误概率
iff_params.sigma_range       = 100;     % 距离标准差 (m)
iff_params.sigma_az          = 3.0;     % 方位角标准差 (deg)
```

### 6.5 ADS-B参数
```matlab
adsb_params.max_range        = 370e3;   % 最大接收距离 (m), ~200NM
adsb_params.data_rate        = 1;       % 更新率 (Hz)
adsb_params.nac_p            = 8;       % 导航精度类别
adsb_params.sil              = 3;       % 监视完整性等级
adsb_params.sigma_pos        = 10;      % 位置标准差 (m)
adsb_params.sigma_vel        = 1;       % 速度标准差 (m/s)
adsb_params.sigma_alt        = 15;      % 高度标准差 (m)
```

### 6.6 TCAS参数
```matlab
tcas_params.version          = 'TCAS_II_7.1';
tcas_params.max_range        = 26e3;    % 最大监视距离 (m), ~14NM
tcas_params.sigma_range      = 75;      % 距离精度 (m)
tcas_params.sigma_alt        = 30;      % 高度精度 (m)
tcas_params.sigma_bearing    = 5;       % 方位精度 (deg)
tcas_params.ta_threshold     = 35;      % TA门限 (秒) — 碰撞时间
tcas_params.ra_threshold     = 25;      % RA门限 (秒) — 碰撞时间
tcas_params.data_rate        = 1;       % 更新率 (Hz)
```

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
% main_simulation.m 主流程伪代码

% 1. 加载配置
sim_config = default_sim_config();
[ownship, targets, sensor_config] = scenario_dense_airspace(sim_config);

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
| 传感器参数 | `config/sensor_params.m` | ✅ 已完成 | 7种传感器参数 (含地面雷达) |
| 目标数据库 | `config/target_database.m` | ✅ 已完成 | 6个型号 (AH-64/P-3C/F-16/BrahMos/B737/MQ-9) |
| 本机创建 | `ground_truth/entity_models/create_ownship.m` | ✅ 已完成 | |
| 目标创建 | `ground_truth/entity_models/create_target.m` | ✅ 已完成 | 含options可选参数 |
| 环境创建 | `ground_truth/entity_models/create_environment.m` | ✅ 已完成 | 地面雷达站+地形+WGS-84参数 |
| CV模型 | `ground_truth/motion_models/motion_cv.m` | ✅ 已完成 | 6维状态 [x,y,z,vx,vy,vz] |
| CA模型 | `ground_truth/motion_models/motion_ca.m` | ✅ 已完成 | 9维状态 [x,y,z,vx,vy,vz,ax,ay,az] |
| CT模型 | `ground_truth/motion_models/motion_ct.m` | ✅ 已完成 | 6维状态+omega参数 |
| 组合机动 | `ground_truth/motion_models/motion_composite.m` | ✅ 已完成 | 切换CV/CA/CT |
| 轨迹生成 | `ground_truth/motion_models/generate_trajectory.m` | ✅ 已完成 | 航路点+航段管理 |
| 坐标转换 | `ground_truth/coordinate/*.m` | ✅ 已完成 | 9个函数全部完成 (含cartesian_to_spherical) |
| 真相层主函数 | `ground_truth/run_ground_truth.m` | ✅ 已完成 | |
| 机载雷达 | `sensor_models/radar_sensor.m` | ✅ 已完成 | 距离/方位/俯仰/径向速度 |
| 地面雷达 | `sensor_models/ground_radar_sensor.m` | ✅ 已完成 | 固定站雷达仿真 |
| 地面雷达调用 | `sensor_models/run_ground_radar_models.m` | ✅ 已完成 | 多站调用 |
| 光电/红外 | `sensor_models/eoir_sensor.m` | ✅ 已完成 | 方位/俯仰, 天气影响 |
| ESM传感器 | `sensor_models/esm_sensor.m` | ✅ 已完成 | 方位/俯仰+辐射源特征 |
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
| 航迹起始 | `fusion/track_initiation.m` | 🔲 占位 | 单点/两点/交叉定位起始 |
| 数据关联 | `fusion/data_association.m` | 🔲 占位 | GNN/JPDA/MHT, 马氏距离+Hungarian |
| 状态估计 | `fusion/state_estimation.m` | 🔲 占位 | EKF/UKF/PF, CV预测占位 |
| 航迹融合 | `fusion/track_fusion.m` | 🔲 占位 | ML/CI/IDF融合算法 |
| 航迹管理 | `fusion/track_management.m` | 🔲 占位 | M/N确认+删除+合并逻辑 |
| 综合识别 | `fusion/identification.m` | 🔲 占位 | ADS-B→IFF→ESM→航迹4级识别 |
| 威胁评估 | `fusion/threat_assessment.m` | 🔲 占位 | 属性→类型→航迹3阶段评估 |
| **平台内融合** | `fusion/run_platform_fusion.m` | ✅ 接口定义 | 6种机载传感器→platform_tracks |
| **体系级融合** | `fusion/run_system_fusion.m` | ✅ 接口定义 | platform_tracks+地面雷达+**协作平台航迹**→system_tracks |
| **综合识别主控** | `fusion/run_identification.m` | ✅ 接口定义 | 4级识别: ADS-B>IFF>ESM>航迹推断 |
| **威胁评估主控** | `fusion/run_threat_assessment.m` | ✅ 接口定义 | 三阶段评估→0-4级+告警 |
| 融合主函数 | `fusion/run_fusion.m` | ✅ 更新 | 4模块串行调度器+**协作平台分平台融合** |
| 融合RMSE | `evaluation/compute_fusion_metrics.m` | ✅ 已完成 | 按航迹+全局RMSE |
| 动画初始化 | `visualization/animate_trajectories.m` | ✅ 已完成 | 预计算ENU+动态句柄+地面雷达站可视化(修复高度偏移BUG)+协作平台轨迹显示 |
| 动画帧绘制 | `visualization/draw_anim_frame.m` | ✅ 已完成 | 高效更新XData/YData/ZData+协作平台动画 |
| 仿真GUI | `simulation_gui.m` | ✅ 已完成 | uifigure版, CA加速度+动画回放+传感器覆盖+**协作平台配置界面** |
| 典型场景 | `scenarios/scenario_dense_airspace.m` | ✅ 已完成 | 5目标场景 (B737/F-16/P-3C/BrahMos/MQ-9) |

### 当前开发阶段
**Phase 1: 场景生成仿真** ✅ 已完成
- 真相层（第1层）全部完成：运动模型(CV/CA/CT)、坐标转换(8个函数)、轨迹生成
- 传感器模型层（第2层）全部完成：6种传感器仿真
- GUI主控 `simulation_gui.m` 已完成 (含CA加速度配置+回放控制)
- 3D/2D可视化完成: 静态绘制 + 动画回放 (animate_trajectories + draw_anim_frame)

**Phase 2: 数据预处理与融合** ← 当前阶段 (接口已全部定义)
- 4模块融合架构已确立: 平台内融合→体系级融合→综合识别→威胁评估
- run_fusion.m 已重构为4模块串行调度器, 协作平台分别调用run_platform_fusion后汇入run_system_fusion
- run_system_fusion.m 第4参数改为正式命名参数 `other_platform_tracks`
- animate_trajectories.m 修复了地面雷达站3D标记在高空本机场景下不可见的BUG (gz=-7950m→固定pole_h)
- animate_trajectories.m + draw_anim_frame.m 已支持协作平台轨迹可视化与动画回放
- simulation_gui.m 新增"🛩 协作平台配置..."按钮+配置对话框, 协作平台传感器仿真数据接入体系级融合
- run_preprocessing.m 已增加 .onboard_meas / .ground_radar_meas 量测分离
- animate_trajectories.m 2D地面雷达图例: 修复 `ishandle(gobjects(0))` 返回空数组导致 `&&` 报"输入必须为标量"的隐患: `h_gr_first` 改为在 `if ~isempty(gr_enu)` 块外初始化为 `[]`, 图例检查改为 `~isempty(h_gr_first) && ishandle(h_gr_first)`
- **`pi` 变量遮蔽修复**: `animate_trajectories.m`/`draw_anim_frame.m`/`simulation_gui.m`/`run_fusion.m` 中所有 `for pi = 1:n_oplt` 等循环变量统一重命名为 `opi`/`pdi`，避免遮蔽 MATLAB 内置常量 `pi`（当 `n_oplt>0` 时会导致 `linspace(0, 2*pi, 180)` 使用错误的圆周率值）
- **错误诊断增强**: `simulation_gui.m` catch块现在显示完整调用栈（最多8帧）并通过 `me.getReport` 将完整错误栈输出到 MATLAB 命令行，便于定位深层错误源
- **坐标轴范围防护**: `animate_trajectories.m` 中 `xlims`/`ylims`/`zlims` 设置后增加有限性检查，若包含 NaN/Inf 或下界≥上界则使用安全默认值
- simulation_gui.m catch块强化: 错误弹窗现输出 `函数名 第N行` 定位信息, 便于定位异常来源
- **负高度航迹修复**: `simulation_gui.m` 中 `sim_config.ref_lla` 高度由本机飞行高度改为固定 0m（海平面），确保所有航迹ENU Z坐标 = 绝对海拔高度，低于本机高度的目标不再显示为负值
- 待实现: 坐标统一、时间同步、航迹起始、数据关联(GNN/JPDA)、EKF/UKF滤波

---

## 13. GUI 模块 (`simulation_gui.m`)

### 13.1 功能概述
基于 MATLAB uifigure + uigridlayout 的过程式 GUI (无 classdef，使用 App Designer 风格组件)。

### 13.2 界面布局
| 区域 | 位置 | 内容 |
| ------ | ------ | ------ |
| 仿真参数 | 左上 | 总时间、步长、随机种子 |
| 本机配置 | 左中上 | 经纬度、高度、速度(NED)、运动模型、ω参数、**加速度(An/Ae/Ad)**、传感器勾选(6种) |
| 目标配置 | 左中下 | 目标列表(listbox)、添加/删除/更新/加载场景按钮、型号/类型/敌我/位置/速度/RCS/运动模型/ω/**加速度(An/Ae/Ad)**/IFF/ADS-B/辐射源 |
| 运行控制 | 左中下 | 运行/停止/清除图形/导出结果/保存配置/加载配置 |
| 回放控制 | 左底 | ▶播放/⏸暂停/⏮重置/速度(1x~50x)/步间隔(1~100步)/进度滑块 |
| 3D可视化 | 右上 | axes3d, ENU坐标系, 自由旋转, 动画回放 |
| 2D俯视图 | 右下 | axes2d, 上帝视角鸟瞰, 距离标尺圈+方位十字线, 动画回放 |

### 13.2.1 响应式布局 (ResizeFcn)
GUI 通过 `ResizeFcn` 回调实现窗口缩放时的自适应布局:
- **左侧面板**: 外层 `left_panel` (Tag=`left_panel`) 固定宽度 450px，高度随窗口变化
  - 内层 `left_inner` (Tag=`left_inner`) 固定高度 930px，锚定在外层面板**顶部**
  - 内部控件使用绝对像素定位 (基于930px设计高度)，不随窗口缩放
  - 窗口变高时，外层面板底部出现空白；窗口变矮时，底部控件被裁剪
- **右侧3D面板**: Tag=`panel_3d`，占右侧上半部分，宽高自适应
- **右侧2D面板**: Tag=`panel_2d`，占右侧下半部分，宽高自适应
- **最小窗口尺寸**: 无强制最小值，但右侧宽度不小于200px、高度不小于200px

### 13.3 核心功能
- **加载场景**: 一键加载 `scenario_dense_airspace` 预设场景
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

为确保项目在航迹融合与威胁评估两大目标上与甲方期望一致，请甲方优先确认以下事项，并尽量提供示例数据或文档：

- **项目优先级与成功指标**：确认主要目标（例如以航迹融合精度为主或以威胁评估为主）以及验收门槛（RMSE、关联准确率、识别率、最大允许延迟等）。
- **输出格式与接口**：确认结果交付格式（`.mat`、`.json`等）、字段规范、API/文件路径与更新频率、所用坐标系（ECEF/NED/WGS-84）。
- **传感器清单及参数**：提供将用于融合的全部传感器列表与参数（max_range、噪声/std、数据率、波束等），或确认由我方使用 `config/sensor_params.m` 中的默认值。
- **真相数据与标注**：是否提供地面真相/标签用于验证；若有，请给出格式样例、时间对齐方式与目标ID映射规则。
- **实时要求与性能目标**：确认是否需要在线实时处理（最大端到端延迟、吞吐目标、并发航迹数），以及拟运行的硬件环境（CPU/GPU/内存）。
- **场景与目标配置**：确认需要验证的场景类型、场景数量、目标数量与分布、仿真时长和是否固定随机种子以保证可复现。
- **威胁评估规则与策略**：提供现有威胁判定规则、门限、权重或授权我方按需求设计并给出示例判决用例。
- **验收测试集与基线**：是否有参考基线或历史结果作为对比；若无，请定义验收测试用例（关键场景与指标阈值）。
- **数据共享与安全级别**：数据分类（例如机密/受限/公开）、传输方式、脱敏/加密要求与访问权限控制。
- **坐标与单位约定**：明确使用的坐标系与单位（距离 m、速度 m/s、角度 deg 或 rad、时间 s），及时间基准（UTC/local）。
- **缺失/故障行为**：当部分传感器暂不可用或丢失时的期望系统行为（降级策略/回退规则）。
- **随机性与复现性**：是否需要固定 `rng` seed 并保存以便复现试验结果。
- **外部数据库与编号表**：提供型号数据库、ICAO/应答机编码、IFF 编码映射及其它识别库（或明确使用 `config/target_database.m`）。
- **可视化与报告需求**：期望的可视化类型（静态图/回放/交互式）、报告模板与导出格式（PDF/CSV/JSON）。
- **时间线与里程碑**：关键交付节点、演示/评审时间与最终验收时间表。
- **合规与授权**：是否存在合规/出口管制/国防安全或特定保密等级要求影响交付方式。
- **联络人与审批流程**：指定项目技术联系人、数据提供联系人与决策/审批流程（谁批准验收）。
- **许可与第三方依赖**：是否允许使用特定第三方库或有需避免的许可证限制。
- **验收标准与流程**：最终验收判定方式、需要的证明材料与验收文档格式。
- **样例数据提交指引**：请甲方提供1–3个样例数据集（含时间戳/坐标/字段说明），并说明文件命名与传输方式。

请甲方按优先级确认上述条目并尽量提供样例/文档；我方将在收到确认后据此完善 `preprocessing/` 与 `fusion/` 层实现、定义验收测试并更新开发计划。
