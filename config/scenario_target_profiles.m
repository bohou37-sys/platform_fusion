function profiles = scenario_target_profiles()
% SCENARIO_TARGET_PROFILES 随机场景各目标类型的默认属性档案
%
% 依据《仿真场景设置v2》, 随机场景包含 6 类目标:
%   民航机 / 战斗机 / 直升飞机 / 导弹 / 运输机 / 预警机
% 高度/速度/RCS 范围取自 v2 文档表 (速度由 km/h 换算为 m/s; 单值RCS取定值)。
% 所有数值仍为可在 GUI "场景配置" 中修改的默认值。
%
% 输出:
%   profiles - struct数组, 每个元素描述一个场景目标类型:
%     .key          - 英文标识 (civil/fighter/helicopter/missile/transport/awacs)
%     .name_cn      - 中文名
%     .type_code    - 目标类型编码 (见 create_target / target_database)
%     .model_name   - 代表型号 (用于 RCS/物理参数引用)
%     .ratio        - 生成比例 (文档: 民航:战斗:直升:导弹:运输:预警 = 6:1:1:1:0.5:0.5)
%     .alt_range    - [最低, 最高] 飞行高度 (m)
%     .speed_range  - [最低, 最高] 速度 (m/s)
%     .rcs_range    - [最小, 最大] RCS (m^2)
%     .force_civil  - 是否强制为民航属性 (true 时不参与 5:5 敌我随机)
%     .has_adsb     - 默认是否开启 ADS-B
%     .has_adi      - 默认是否装备 ADI-out (友军军机, 复用 has_iff 字段)
%     .is_emitter   - 默认是否为雷达辐射源 (ESM/雷达告警可截获)
%
% 注: 所有数值均为可配置默认值, GUI "场景范围配置" 对话框可逐类修改。

    idx = 0;

    % ----- 民航机 -----
    idx = idx + 1;
    profiles(idx).key         = 'civil';
    profiles(idx).name_cn     = '民航机';
    profiles(idx).type_code   = 2;
    profiles(idx).military    = 2;
    profiles(idx).interClass  = 1;
    profiles(idx).model_name  = 'B737';
    profiles(idx).ratio       = 6.0;
    profiles(idx).alt_range   = [9000, 12000];   % v2: 9000-12000 m
    profiles(idx).speed_range = [194, 250];      % v2: 700-900 km/h
    profiles(idx).rcs_range   = [10, 100];       % v2: 10-100 m^2
    profiles(idx).force_civil = true;
    profiles(idx).has_adsb    = true;
    profiles(idx).has_adi     = false;
    profiles(idx).is_emitter  = false;

    % ----- 战斗机 -----
    idx = idx + 1;
    profiles(idx).key         = 'fighter';
    profiles(idx).name_cn     = '战斗机';
    profiles(idx).type_code   = 1;
    profiles(idx).military    = 1;
    profiles(idx).interClass  = 1;
    profiles(idx).model_name  = 'F-16';
    profiles(idx).ratio       = 1.0;
    profiles(idx).alt_range   = [3000, 15000];   % v2: 3000-15000 m
    profiles(idx).speed_range = [194, 444];      % v2: 700-1600 km/h
    profiles(idx).rcs_range   = [0.01, 0.01];    % v2: 0.01 m^2 (低RCS隐身)
    profiles(idx).force_civil = false;
    profiles(idx).has_adsb    = false;
    profiles(idx).has_adi     = true;           % 友军时机载 ADI-out
    profiles(idx).is_emitter  = true;           % 机载火控雷达

    % ----- 直升飞机 -----
    idx = idx + 1;
    profiles(idx).key         = 'helicopter';
    profiles(idx).name_cn     = '直升飞机';
    profiles(idx).type_code   = 2;
    profiles(idx).military    = 1;
    profiles(idx).interClass  = 1;
    profiles(idx).model_name  = 'AH-64';
    profiles(idx).ratio       = 1.0;
    profiles(idx).alt_range   = [15, 5000];      % v2: 15-5000 m
    profiles(idx).speed_range = [28, 78];        % v2: 100-280 km/h
    profiles(idx).rcs_range   = [5, 5];          % v2: 5 m^2
    profiles(idx).force_civil = false;
    profiles(idx).has_adsb    = false;
    profiles(idx).has_adi     = true;
    profiles(idx).is_emitter  = false;

    % ----- 导弹 -----
    idx = idx + 1;
    profiles(idx).key         = 'missile';
    profiles(idx).name_cn     = '导弹';
    profiles(idx).type_code   = 3;
    profiles(idx).military    = 1;
    profiles(idx).interClass  = 1;
    profiles(idx).model_name  = 'BrahMos';
    profiles(idx).ratio       = 1.0;
    profiles(idx).alt_range   = [50, 1000];      % v2: 50-1000 m
    profiles(idx).speed_range = [194, 833];      % v2: 700-3000 km/h
    profiles(idx).rcs_range   = [0.05, 0.05];    % v2: 0.05 m^2
    profiles(idx).force_civil = false;
    profiles(idx).has_adsb    = false;
    profiles(idx).has_adi     = false;
    profiles(idx).is_emitter  = false;

    % ----- 运输机 -----
    idx = idx + 1;
    profiles(idx).key         = 'transport';
    profiles(idx).name_cn     = '运输机';
    profiles(idx).type_code   = 2;
    profiles(idx).military    = 1;
    profiles(idx).interClass  = 1;
    profiles(idx).model_name  = 'Y-20';
    profiles(idx).ratio       = 0.5;
    profiles(idx).alt_range   = [3000, 13000];   % v2: 3000-13000 m
    profiles(idx).speed_range = [167, 231];      % v2: 600-830 km/h
    profiles(idx).rcs_range   = [60, 60];        % v2: 60 m^2
    profiles(idx).force_civil = false;
    profiles(idx).has_adsb    = false;
    profiles(idx).has_adi     = true;
    profiles(idx).is_emitter  = false;

    % ----- 预警机 -----
    idx = idx + 1;
    profiles(idx).key         = 'awacs';
    profiles(idx).name_cn     = '预警机';
    profiles(idx).type_code   = 2;
    profiles(idx).military    = 1;
    profiles(idx).interClass  = 1;
    profiles(idx).model_name  = 'KJ-2000';
    profiles(idx).ratio       = 0.5;
    profiles(idx).alt_range   = [1000, 10500];   % v2: 1000-10500 m
    profiles(idx).speed_range = [83, 153];       % v2: 300-550 km/h (螺旋桨)
    profiles(idx).rcs_range   = [20, 20];        % v2: 20 m^2
    profiles(idx).force_civil = false;
    profiles(idx).has_adsb    = false;
    profiles(idx).has_adi     = true;
    profiles(idx).is_emitter  = true;           % 预警雷达辐射源

end
