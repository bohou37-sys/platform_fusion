function params = sensor_params()
% SENSOR_PARAMS 返回所有传感器的默认参数配置
%
% 输出:
%   params - struct, 包含各传感器参数的结构体
%     .radar   - 雷达参数
%     .eoir    - 光电/红外参数
%     .esm     - ESM参数
%     .iff     - IFF参数
%     .adsb    - ADS-B参数
%     .tcas    - TCAS参数
%     .ground_radar - 地面雷达参数

    %% 雷达参数
    params.radar.beam_width_az   = 3.0;        % 方位波束宽度 (deg)
    params.radar.beam_width_el   = 5.0;        % 俯仰波束宽度 (deg)
    params.radar.antenna_gain    = 35;         % 天线增益 (dB)
    params.radar.freq            = 9.5e9;      % 载波频率 (Hz), X波段
    params.radar.peak_power      = 10e3;       % 峰值功率 (W)
    params.radar.pulse_width     = 1e-6;       % 脉冲宽度 (s)
    params.radar.prf             = 2000;       % 脉冲重复频率 (Hz)
    params.radar.noise_figure    = 4;          % 接收机噪声系数 (dB)
    params.radar.max_range       = 200e3;      % 最大探测距离 (m)  作用参数
    params.radar.scan_rate       = 6;          % 扫描速率 (rpm)  作用参数
    params.radar.scan_mode       = 'circular'; % 扫描模式
    params.radar.scan_az_range   = [0, 360];   % 方位扫描范围 (deg)  作用参数
    params.radar.scan_el_range   = [-5, 60];   % 俯仰扫描范围 (deg)  作用参数
    params.radar.pd              = 0.9;        % 检测概率
    params.radar.pfa             = 1e-6;       % 虚警概率
    params.radar.sigma_range     = 50;         % 距离测量标准差 (m)  作用参数
    params.radar.sigma_az        = 0.5;        % 方位角测量标准差 (deg)  作用参数
    params.radar.sigma_el        = 0.8;        % 俯仰角测量标准差 (deg)  作用参数
    params.radar.sigma_rdot      = 2.0;        % 径向速度测量标准差 (m/s)  作用参数
    params.radar.data_rate       = 1;          % 数据更新率 (Hz)  作用参数
    params.radar.install_pos     = [0, 0, 0];  % 安装位置偏移 (载体坐标系, m)
    params.radar.install_att     = [0, 0, 0];  % 安装姿态偏移 (roll, pitch, yaw, rad)

    %% 地面固定雷达参数 (与机载雷达类似, 但覆盖更大)
    params.ground_radar = params.radar;           % 继承机载雷达全部字段
    % --- 作用参数 (显式覆盖, 可在GUI地面雷达⚙对话框中配置) ---
    params.ground_radar.max_range     = 350e3;    % 最大探测距离 (m)          作用参数
    params.ground_radar.scan_az_range = [0, 360]; % 方位扫描范围 (deg)        作用参数
    params.ground_radar.scan_el_range = [0, 60];  % 俯仰扫描范围 (deg)        作用参数
    params.ground_radar.pd            = 0.9;      % 检测概率                  作用参数
    params.ground_radar.sigma_range   = 80;       % 距离测量标准差 (m)        作用参数
    params.ground_radar.sigma_az      = 0.8;      % 方位角测量标准差 (deg)    作用参数
    params.ground_radar.sigma_el      = 1.0;      % 俯仰角测量标准差 (deg)    作用参数
    params.ground_radar.sigma_rdot    = 3.0;      % 径向速度测量标准差 (m/s)  作用参数
    params.ground_radar.data_rate     = 1;        % 数据更新率 (Hz)           作用参数
    % --- 非作用参数继承机载雷达默认值 ---
    params.ground_radar.scan_mode     = 'sector'; % 扫描模式 (仅标注用)

    %% 光电/红外参数
    params.eoir.fov_wide         = 30;         % 广角视场角 (deg)
    params.eoir.fov_narrow       = 3;          % 窄角视场角 (deg)
    params.eoir.ifov             = 0.1;        % 瞬时视场角 (mrad)
    params.eoir.band             = 'MWIR';     % 工作波段
    params.eoir.max_range_clear  = 30e3;       % 晴天最大距离 (m)
    params.eoir.max_range_haze   = 15e3;       % 薄雾最大距离 (m)
    params.eoir.max_range_rain   = 8e3;        % 小雨最大距离 (m)
    params.eoir.pd               = 0.85;       % 检测概率
    params.eoir.sigma_az         = 0.05;       % 方位角标准差 (deg)
    params.eoir.sigma_el         = 0.05;       % 俯仰角标准差 (deg)
    params.eoir.max_gimbal_rate  = 60;         % 云台最大角速度 (deg/s)
    params.eoir.data_rate        = 10;         % 帧率 (Hz)
    params.eoir.weather          = 'clear';    % 天气条件
    params.eoir.install_pos      = [0, 0, 0];
    params.eoir.install_att      = [0, 0, 0];

    %% ESM参数
    params.esm.freq_range        = [2e9, 18e9]; % 频率覆盖 (Hz)
    params.esm.sensitivity       = -60;         % 灵敏度 (dBm)
    params.esm.sigma_az          = 2.0;         % 方位角标准差 (deg)
    params.esm.sigma_el          = 5.0;         % 俯仰角标准差 (deg)
    params.esm.poi               = 0.95;        % 截获概率
    params.esm.max_range         = 300e3;       % 最大截获距离 (m)
    params.esm.data_rate         = 1;           % 数据率 (Hz)
    params.esm.az_coverage       = [0, 360];    % 方位覆盖 (deg)
    params.esm.install_pos       = [0, 0, 0];
    params.esm.install_att       = [0, 0, 0];

    %% IFF参数
    params.iff.modes             = {'Mode3A', 'ModeC', 'ModeS'};
    params.iff.max_range         = 200e3;      % 有效距离 (m)
    params.iff.interrogation_rate = 4;         % 询问速率 (Hz)
    params.iff.response_prob     = 0.95;       % 应答概率
    params.iff.error_prob        = 0.01;       % 错误概率
    params.iff.sigma_range       = 100;        % 距离标准差 (m)
    params.iff.sigma_az          = 3.0;        % 方位角标准差 (deg)
    params.iff.data_rate         = 4;          % 更新率 (Hz)
    params.iff.install_pos       = [0, 0, 0];
    params.iff.install_att       = [0, 0, 0];

    %% ADS-B参数
    params.adsb.max_range        = 370e3;      % 最大接收距离 (m), ~200NM
    params.adsb.data_rate        = 1;          % 更新率 (Hz)
    params.adsb.nac_p            = 8;          % 导航精度类别
    params.adsb.sil              = 3;          % 监视完整性等级
    params.adsb.sigma_pos        = 10;         % 位置标准差 (m)
    params.adsb.sigma_vel        = 1;          % 速度标准差 (m/s)
    params.adsb.sigma_alt        = 15;         % 高度标准差 (m)

    %% TCAS参数
    params.tcas.version          = 'TCAS_II_7.1';
    params.tcas.max_range        = 26e3;       % 最大监视距离 (m), ~14NM
    params.tcas.sigma_range      = 75;         % 距离精度 (m)
    params.tcas.sigma_alt        = 30;         % 高度精度 (m)
    params.tcas.sigma_bearing    = 5;          % 方位精度 (deg)
    params.tcas.ta_threshold     = 35;         % TA门限 (秒)
    params.tcas.ra_threshold     = 25;         % RA门限 (秒)
    params.tcas.data_rate        = 1;          % 更新率 (Hz)

end
