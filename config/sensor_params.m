function params = sensor_params()
% SENSOR_PARAMS 返回所有传感器的默认参数配置
%
% 参数依据《信源性能参数0611(外发版)》对齐(信源→本项目传感器映射):
%   多功能雷达   -> radar      (主动, 距离/方位/俯仰/速度, 前方±90°/俯仰±30°)
%   光电告警     -> eoir       (被动, 仅方位/俯仰, 方位360°/俯仰-90~+60°)
%   雷达告警     -> esm        (被动, 仅方位, 方位360°/俯仰±30°, 报敌我/型号)
%   ADI          -> iff        (协同, 仅上报飞机位置, 不报敌我/型号)
%   ADS-B(in)    -> adsb       (协同, 经纬高/航向/速度/识别号)
%   TCAS         -> tcas       (协同, 距离/相对高度/方位 + TA/RA)
%   地面雷达/数据链 -> ground_radar (600km, 航迹→数据链, 发送时延<10s)
%
% 重要约定:
%   - 所有数值均为"可配置默认值", 取值与规范表接近但不完全相同(便于区分), 可在 GUI 中修改。
%   - 各传感器实际"可测量要素"已按规范裁剪(见各 sensor_models/*.m), 例如光电无测距/测速、
%     雷达告警仅方位、ADI 仅上报位置等。
%   - 角度覆盖字段:
%       .az_mode          'omni'(全向360°) 或 'front'(前方扇区, 以本机航向为中心)
%       .az_halfwidth_deg front 模式下的半张角 (deg)
%       .scan_az_range    [min,max] (deg) 主要供覆盖范围绘制/地面雷达使用
%       .scan_el_range    [min,max] (deg) 俯仰覆盖

    %% ===== 多功能雷达 (radar) =====
    % 规范: 空空最大探测距离≥20km(目标RCS/5m^2); 前方±90°, 俯仰±30°;
    %       更新率50/100ms; 方位精度4°, 距离精度<30m, 速度精度5m/s; 上报目标类型分组。
    params.radar.beam_width_az   = 3.0;        % 方位波束宽度 (deg)
    params.radar.beam_width_el   = 5.0;        % 俯仰波束宽度 (deg)
    params.radar.antenna_gain    = 35;         % 天线增益 (dB)
    params.radar.freq            = 9.5e9;      % 载波频率 (Hz), X波段
    params.radar.peak_power      = 10e3;       % 峰值功率 (W)
    params.radar.pulse_width     = 1e-6;       % 脉冲宽度 (s)
    params.radar.prf             = 2000;       % 脉冲重复频率 (Hz)
    params.radar.noise_figure    = 4;          % 接收机噪声系数 (dB)
    % --- 作用参数 (甲方联调口径：5m^2 基准目标探测150km；仍保留RCS四次方根缩放) ---
    params.radar.ref_range       = 150e3;      % 基准探测距离 (m) @ ref_rcs        作用参数
    params.radar.ref_rcs         = 5;          % 基准RCS (m^2)                     作用参数
    params.radar.range_rcs_exp   = 0.25;       % RCS-距离指数 (雷达方程四次方根)   作用参数
    params.radar.max_range       = 150e3;      % 探测距离硬上限 (m)                作用参数
    params.radar.range_resolution= 50;         % 距离分辨率 (m, v2文档50m)         作用参数
    params.radar.az_mode         = 'front';    % 方位覆盖模式: 前方扇区            作用参数
    params.radar.az_halfwidth_deg= 92;         % 前方半张角 (deg, 规范±90°)        作用参数
    params.radar.scan_az_range   = [-92, 92];  % 方位覆盖 (deg, 相对本机航向)      作用参数
    params.radar.scan_el_range   = [-30, 30];  % 俯仰覆盖 (deg)                    作用参数
    params.radar.scan_rate       = 6;          % 扫描速率 (rpm)
    params.radar.scan_mode       = 'sector';   % 扫描模式
    params.radar.pd              = 0.88;       % 检测概率                          作用参数
    params.radar.pfa             = 1e-6;       % 虚警概率
    params.radar.sigma_range     = 28;         % 距离测量标准差 (m, 规范<30m)      作用参数
    params.radar.sigma_az        = 4.2;        % 方位角测量标准差 (deg, 规范4°)    作用参数
    params.radar.sigma_el        = 3.0;        % 俯仰角测量标准差 (deg, v2文档3°)  作用参数
    params.radar.sigma_rdot      = 4.8;        % 径向速度测量标准差 (m/s, 规范5)   作用参数
    params.radar.data_rate       = 12;         % 数据更新率 (Hz, 规范50/100ms)     作用参数
    params.radar.report_type_code= true;       % 是否上报目标类型分组 (1/2/3/4)
    params.radar.install_pos     = [0, 0, 0];  % 安装位置偏移 (载体坐标系, m)
    params.radar.install_att     = [0, 0, 0];  % 安装姿态偏移 (roll, pitch, yaw, rad)

    %% ===== 地面固定雷达 / 数据链信源 (ground_radar) =====
    % 规范/文档: 600km探测威力; 威力范围内目标生成航迹作为数据链信息, 发送时延<10s。
    params.ground_radar = params.radar;            % 继承机载雷达全部字段
    params.ground_radar.max_range     = 600e3;     % 最大探测距离 (m)              作用参数
    params.ground_radar.az_mode       = 'omni';    % 全向覆盖                      作用参数
    params.ground_radar.az_halfwidth_deg = 180;
    params.ground_radar.scan_az_range = [0, 360];  % 方位扫描范围 (deg)            作用参数
    params.ground_radar.scan_el_range = [0, 60];   % 俯仰扫描范围 (deg)            作用参数
    params.ground_radar.pd            = 0.92;       % 检测概率                      作用参数
    params.ground_radar.sigma_range   = 90;        % 距离测量标准差 (m)            作用参数
    params.ground_radar.sigma_az      = 0.6;       % 方位角测量标准差 (deg)        作用参数
    params.ground_radar.sigma_el      = 0.9;       % 俯仰角测量标准差 (deg)        作用参数
    params.ground_radar.sigma_rdot    = 4.0;       % 径向速度测量标准差 (m/s)      作用参数
    params.ground_radar.data_rate     = 1;         % 数据更新率 (Hz)               作用参数
    params.ground_radar.datalink_latency = 8;      % 数据链发送时延 (s, 规范<10s)  作用参数
    params.ground_radar.scan_mode     = 'ground_fixed';

    %% ===== 光电告警 (eoir) =====
    % 规范: 方位360°, 俯仰-90~+60°; 对空空导弹≥30km; 刷新率50Hz/反应0.5s;
    %       角精度>4毫弧度(≈0.229°); 仅方位/俯仰, 无测距/测速; 上报类型(0不明/1导弹/2飞机)。
    params.eoir.fov_wide         = 30;         % 广角视场角 (deg)
    params.eoir.fov_narrow       = 3;          % 窄角视场角 (deg)
    params.eoir.ifov             = 0.1;        % 瞬时视场角 (mrad)
    params.eoir.band             = 'MWIR';     % 工作波段
    % 甲方联调口径：三种天气均按150km覆盖，以隔离融合链路调试与气象衰减影响。
    params.eoir.max_range_clear  = 150e3;      % 晴天最大距离 (m)                  作用参数
    params.eoir.max_range_haze   = 150e3;      % 薄雾最大距离 (m)                  作用参数
    params.eoir.max_range_rain   = 150e3;      % 小雨最大距离 (m)                  作用参数
    params.eoir.az_mode          = 'omni';     % 方位全向                          作用参数
    params.eoir.scan_az_range    = [0, 360];   % 方位覆盖 (deg)                    作用参数
    params.eoir.scan_el_range    = [-90, 60];  % 俯仰覆盖 (deg, 规范-90~+60)       作用参数
    params.eoir.pd               = 0.9;        % 检测概率                          作用参数
    params.eoir.sigma_az         = 0.24;       % 方位角标准差 (deg, 规范>4mrad)    作用参数
    params.eoir.sigma_el         = 0.24;       % 俯仰角标准差 (deg, 规范>4mrad)    作用参数
    params.eoir.max_gimbal_rate  = 60;         % 云台最大角速度 (deg/s)
    params.eoir.data_rate        = 48;         % 帧率 (Hz, 规范50Hz)               作用参数
    params.eoir.report_type_code = true;       % 是否上报类型 (0不明/1导弹/2飞机)
    params.eoir.weather          = 'clear';    % 天气条件
    params.eoir.install_pos      = [0, 0, 0];
    params.eoir.install_att      = [0, 0, 0];

    %% ===== 雷达告警 / RWR (esm) =====
    % 规范: 方位360°, 俯仰±30°; 告警距离≥1.2倍雷达发现距离; 触发式/反应1s;
    %       仅方位(精度12°), 无测距/测速; 上报敌我(0不明/1敌/2我/3友/4中立)、
    %       目标类型(1飞机/2舰船/3巡航导弹/4其他)、库内型号; 先验可信度。
    params.esm.freq_range        = [2e9, 18e9]; % 频率覆盖 (Hz)
    params.esm.sensitivity       = -60;         % 灵敏度 (dBm)
    params.esm.max_range         = 120e3;       % 最大截获距离 (m)                 作用参数
    params.esm.range_factor      = 1.25;        % 相对雷达发现距离倍数 (规范≥1.2)  作用参数
    params.esm.az_mode           = 'omni';      % 方位全向                         作用参数
    params.esm.scan_az_range     = [0, 360];    % 方位覆盖 (deg)                   作用参数
    params.esm.scan_el_range     = [-30, 30];   % 俯仰覆盖 (deg, 规范±30°)         作用参数
    params.esm.sigma_az          = 11;          % 方位角标准差 (deg, 规范12°)      作用参数
    params.esm.poi               = 0.9;         % 截获概率                         作用参数
    params.esm.data_rate         = 1;           % 数据率 (Hz, 触发式/反应1s)       作用参数
    params.esm.report_affiliation= true;        % 是否上报敌我属性
    params.esm.report_type_code  = true;        % 是否上报目标类型
    params.esm.conf_known        = 0.95;        % 库内已知雷达可信度 (先验)
    params.esm.conf_unknown      = 0.70;        % 库外未知雷达可信度 (先验)
    params.esm.install_pos       = [0, 0, 0];
    params.esm.install_att       = [0, 0, 0];

    %% ===== ADI (iff) =====
    % 规范: 装备ADI-out的军机; 作用距离≥80km; 空中目标1s刷新;
    %       仅上报飞机位置(经纬高/状态/特殊码, 精度由惯导决定), 无法上报敌我/类型/型号。
    params.iff.max_range         = 85e3;       % 有效距离 (m, 规范≥80km)          作用参数
    params.iff.az_mode           = 'omni';     % 位置上报, 无角度门限             作用参数
    params.iff.response_prob     = 0.95;       % 上报成功概率                     作用参数
    params.iff.sigma_pos         = 30;         % 位置标准差 (m, 惯导)             作用参数
    params.iff.sigma_alt         = 20;         % 高度标准差 (m)                   作用参数
    params.iff.data_rate         = 1;          % 更新率 (Hz, 空中1s)              作用参数
    params.iff.report_identity   = false;      % 规范: 无法上报敌我/类型/型号
    params.iff.install_pos       = [0, 0, 0];
    params.iff.install_att       = [0, 0, 0];

    %% ===== ADS-B(in) (adsb) =====
    % 规范: 装备ADS-B(out)的飞机; 作用距离≥80km; 1s; 上报经纬高/航向/速度/识别号;
    %       位置精度经NIC上报, 速度精度经NACv上报; S模式地址0x000001~0xFFFFFE。
    params.adsb.max_range        = 85e3;       % 最大接收距离 (m, 规范≥80km)      作用参数
    params.adsb.data_rate        = 1;          % 更新率 (Hz)                      作用参数
    params.adsb.nac_p            = 8;          % 导航精度类别 (NACp)
    params.adsb.nic              = 8;          % 导航完整性类别 (NIC)
    params.adsb.nacv             = 2;          % 速度精度类别 (NACv)
    params.adsb.sil              = 3;          % 监视完整性等级 (SIL)
    params.adsb.sigma_pos        = 8;          % 位置标准差 (m)                   作用参数
    params.adsb.sigma_vel        = 1.2;        % 速度标准差 (m/s)                 作用参数
    params.adsb.sigma_alt        = 18;         % 高度标准差 (m)                   作用参数

    %% ===== TCAS (tcas) =====
    % 规范: 装备ATC/TCAS的飞机; 作用距离≥80km; 方位360°, 俯仰-15~+20°;
    %       方位精度5°(RMS), 距离精度C模式≤250ft(≈76m); 上报经纬高/航向/速度/识别号;
    %       灵敏度等级SL0-7; 入侵告警类型(0无/1交通TA/2决断RA/3接近)。
    params.tcas.version          = 'TCAS_II_7.1';
    params.tcas.max_range        = 82e3;       % 最大监视距离 (m, 规范≥80km)      作用参数
    params.tcas.az_mode          = 'omni';     % 方位全向                         作用参数
    params.tcas.scan_az_range    = [0, 360];   % 方位覆盖 (deg)                   作用参数
    params.tcas.scan_el_range    = [-15, 20];  % 俯仰覆盖 (deg, 规范-15~+20)      作用参数
    params.tcas.sigma_range      = 72;         % 距离精度 (m, 规范C模式≈76m)      作用参数
    params.tcas.sigma_alt        = 28;         % 高度精度 (m)                     作用参数
    params.tcas.sigma_bearing    = 5.2;        % 方位精度 (deg, 规范5° RMS)       作用参数
    params.tcas.ta_threshold     = 35;         % TA门限 (秒) — 碰撞时间           作用参数
    params.tcas.ra_threshold     = 25;         % RA门限 (秒) — 碰撞时间           作用参数
    params.tcas.data_rate        = 1;          % 更新率 (Hz)                      作用参数

end
