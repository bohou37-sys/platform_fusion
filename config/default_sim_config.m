function sim_config = default_sim_config()
% DEFAULT_SIM_CONFIG 返回默认仿真配置参数
%
% 输出:
%   sim_config - struct, 仿真配置结构体
%
% 包含仿真步长、总时间、坐标系、参考原点等基本配置

    % 时间参数
    sim_config.dt          = 0.1;                % 仿真步长 (秒)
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
    sim_config.scenario_name = 'default';

    % 地面雷达站配置 (默认开启1个)
    sensor_cfg = sensor_params();
    sim_config.ground_radars = struct('id', 1, ...
        'pos_lla', [39.0, 116.0, 50], ...
        'params', sensor_cfg.ground_radar);

    % 输出配置
    sim_config.save_results = true;
    sim_config.results_dir  = 'results';
    sim_config.verbose      = true;               % 是否输出详细日志

end
