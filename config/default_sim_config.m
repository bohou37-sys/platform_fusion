function sim_config = default_sim_config()
% DEFAULT_SIM_CONFIG 返回默认仿真配置参数
%
% 输出:
%   sim_config - struct, 仿真配置结构体
%
% 包含仿真步长、总时间、坐标系、参考原点等基本配置

    % 时间参数
    % dt 取值须 <= 1/(平台所有传感器中最高数据率), 否则该传感器的真实节奏无法被
    % 仿真步进完整表达。sensor_update_due.m 使用"采样计数跨越"判据, 当 data_rate
    % 不是 1/dt 的整数约数时, 会用非均匀步间隔保持平均数据率等于标称值。
    % 当前最快传感器为光电告警(eoir, 48Hz, 见 sensor_params.m), 故取 dt=0.02s(50Hz)
    % 作为仿真基础时钟; 若后续传感器参数改动, 请同步复核本值 (详见 claude.md §7)。
    sim_config.dt          = 0.02;               % 仿真步长 (秒), 对齐最快传感器(eoir 48Hz)
    sim_config.t_total     = 300;                % 总仿真时间 (秒)
    sim_config.n_steps     = sim_config.t_total / sim_config.dt; % 总步数

    % 坐标系配置
   % 真实轨迹生成: WGS-84(经纬高) → ECEF 存储
   % 绘图时:        ECEF → NED → ENU(交换N/E分量, 翻转D)

   % own_n = ned;
   % own_n(1,:) = ned(2,:);   % E = ned(2)
   % own_n(2,:) = ned(1,:);   % N = ned(1)
   % own_n(3,:) = -ned(3,:);  % U = -ned(3)
    sim_config.coord_sys   = 'ECEF';             % 基准坐标系
    sim_config.ref_lla     = [39.0, 116.0, 0];   % 参考原点 WGS-84 [lat(deg), lon(deg), alt(m)]

    % 随机数种子 (可复现)
    sim_config.rng_seed    = 42;

    % 仿真场景名称
    sim_config.scenario_name = 'random_airspace';

    % 随机场景默认参数 (《仿真场景设置》: 随机生成50~100批目标, 探测范围内, 含交叉/平行贴近航迹)
    % 所有字段均为可配置默认值, GUI "随机场景" 区域可修改。
    sim_config.scenario.n_targets        = 100;    % 目标批数 (v2文档100, GUI可配50~100)
    sim_config.scenario.max_range_m      = 80e3;   % 目标初始分布最大水平距离 (m)
    sim_config.scenario.min_range_m      = 1e3;    % 目标初始分布最小水平距离 (m)
    sim_config.scenario.range_resolution = 50;     % 雷达距离分辨率 (m, v2文档)
    sim_config.scenario.min_approach_distance = 20;% 飞机最小接近距离 (m, v2文档)=平行贴近航迹间距
    sim_config.scenario.parallel_gap_factor = 1.0; % 平行贴近间距 = 最小接近距离 × 此系数

    % 地面雷达站配置 (默认开启1个, 600km探测威力→数据链)
    sensor_cfg = sensor_params();
    sim_config.ground_radars = struct('id', 1, ...
        'pos_lla', [39.0, 116.0, 50], ...
        'params', sensor_cfg.ground_radar);

    % 输出配置
    sim_config.save_results = true;
    sim_config.results_dir  = 'results';
    sim_config.verbose      = true;               % 是否输出详细日志

    % 内存诊断配置。进程级采样默认开启且每100帧一次，开销很小；函数级
    % profile 会显著增加运行开销，只在 GUI 显式勾选时启用。函数级热点
    % 仅采样前1000步，避免长时仿真在收尾阶段因 profiler 汇总而长时间无响应。
    sim_config.memory_monitor = struct( ...
        'enabled', true, ...
        'sample_stride', 100, ...
        'function_profile', false, ...
        'function_profile_max_steps', 1000);

    % 综合识别/威胁评估 v2 算法配置
    sim_config.recognition_v2 = recognition_v2_config();

end
