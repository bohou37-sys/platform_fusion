function [ownship, targets, sensor_config] = scenario_dense_airspace(sim_config)
% SCENARIO_DENSE_AIRSPACE 多目标密集空域仿真场景
%
% 场景描述:
%   本机位于空域中心, 周围有多个不同类型的飞行目标:
%   - 1架民航客机 (B737, 开启ADS-B)
%   - 1架敌方战斗机 (F-16, 携带雷达辐射源)
%   - 1架我方螺旋桨飞机 (P-3C, 携带IFF)
%   - 1架敌方巡航导弹 (BrahMos)
%   - 1架无人机 (MQ-9)
%
% 输入:
%   sim_config - struct, 仿真配置
%
% 输出:
%   ownship       - struct, 本机实体
%   targets       - struct数组, 目标实体数组
%   sensor_config - struct, 传感器参数配置

    % ===== 本机 =====
    own_pos_lla  = [39.0, 116.0, 8000];    % 北京上空, 8000m
    own_vel_ned  = [200, 0, 0];            % 向北200m/s
    own_attitude = [0, 0, 0];              % 水平直飞
    own_sensors  = {'radar', 'eoir', 'esm', 'iff', 'adsb', 'tcas'};

    ownship = create_ownship(own_pos_lla, own_vel_ned, own_attitude, ...
                             own_sensors, 'CV', []);

    % ===== 目标 =====
    targets = [];

    % 目标1: 民航客机 B737 (西南方, 开启ADS-B)
    opts1 = struct();
    opts1.type_name = 'B737';
    opts1.has_iff   = false;
    opts1.has_adsb  = true;
    opts1.is_emitter = false;
    opts1.icao_code  = 'A1B2C3';
    opts1.callsign   = 'CCA1234';
    targets = [targets, create_target(1, 6, 3, ...
        [38.5, 115.5, 10000], [220, 50, 0], 100, 'CV', [], opts1)];

    % 目标2: 敌方战斗机 F-16 (东北方, 携带雷达)
    opts2 = struct();
    opts2.type_name = 'F-16';
    opts2.has_iff   = false;
    opts2.has_adsb  = false;
    opts2.is_emitter = true;
    opts2.emitter_params.freq = 9.4e9;    % X波段雷达
    opts2.emitter_params.pri  = 500e-6;   % PRI 500us
    opts2.emitter_params.pw   = 1e-6;     % 脉宽 1us
    opts2.emitter_params.emitter_type = 'airborne_radar';
    opts2.omega = 0.03;  % 微小转弯
    targets = [targets, create_target(2, 1, 1, ...
        [39.5, 116.8, 9000], [-300, -100, 0], 5, 'CT', [], opts2)];

    % 目标3: 我方螺旋桨飞机 P-3C (北方, 携带IFF)
    opts3 = struct();
    opts3.type_name = 'P-3C';
    opts3.has_iff   = true;
    opts3.has_adsb  = false;
    opts3.is_emitter = true;
    opts3.emitter_params.freq = 5.6e9;
    opts3.emitter_params.pri  = 1000e-6;
    opts3.emitter_params.pw   = 5e-6;
    opts3.emitter_params.emitter_type = 'search_radar';
    targets = [targets, create_target(3, 2, 2, ...
        [39.8, 116.0, 7000], [-100, 30, 0], 30, 'CV', [], opts3)];

    % 目标4: 敌方巡航导弹 BrahMos (东方, 高速接近)
    opts4 = struct();
    opts4.type_name = 'BrahMos';
    opts4.has_iff   = false;
    opts4.has_adsb  = false;
    opts4.is_emitter = false;
    targets = [targets, create_target(4, 4, 1, ...
        [39.0, 117.0, 5000], [0, -850, -10], 0.1, 'CV', [], opts4)];

    % 目标5: 无人机 MQ-9 (南方, 低速)
    opts5 = struct();
    opts5.type_name = 'MQ-9';
    opts5.has_iff   = false;
    opts5.has_adsb  = false;
    opts5.is_emitter = false;
    targets = [targets, create_target(5, 5, 1, ...
        [38.7, 116.2, 6000], [50, -20, 0], 1, 'CV', [], opts5)];

    % ===== 传感器参数 =====
    sensor_config = sensor_params();

end
