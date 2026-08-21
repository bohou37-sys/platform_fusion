function db = target_database()
% TARGET_DATABASE 返回目标型号数据库
%
% 输出:
%   db - struct数组, 每个元素包含一个目标型号的物理参数
%
% 字段说明:
%   .name           - 型号名称
%   .type_code      - 类型编码 (1=战斗机,2=非战斗机,3=导弹,4=舰船,5=其它,0=未知)
%   .type_name      - 类型名称
%   .military       - 军民编码 (1=军用,2=民用,0=未知)
%   .interClass     - 类间编码 (1=空中目标,2=海上目标,3=陆地目标,0=未知)
%   .length         - 机身长度 (m)
%   .wingspan       - 翼展 (m)
%   .height         - 机身高度 (m)
%   .ceiling        - 升限 (m)
%   .cruise_speed   - 巡航速度 (km/h)
%   .max_speed      - 最大速度 (km/h)
%   .max_range_km   - 最大航程 (km)
%   .rcs_typical    - 典型RCS (m^2)
%   .is_military    - 是否军用
%   暂定目标的参数仅供仿真使用, 不代表实际数据
    idx = 0;

    % AH-64 阿帕奇直升机
    idx = idx + 1;
    db(idx).name          = 'AH-64';
    db(idx).type_code     = 2;           % 非战斗机
    db(idx).type_name     = 'non_fighter';
    db(idx).military      = 1;
    db(idx).interClass    = 1;
    db(idx).length        = 17.7;
    db(idx).wingspan      = 14.6;
    db(idx).height        = 4.0;
    db(idx).ceiling       = 6400;
    db(idx).cruise_speed  = 265;
    db(idx).max_speed     = 365;
    db(idx).max_range_km  = 480;
    db(idx).rcs_typical   = 5;
    db(idx).is_military   = true;

    % P-3C 猎户座反潜巡逻机
    idx = idx + 1;
    db(idx).name          = 'P-3C';
    db(idx).type_code     = 2;           % 非战斗机
    db(idx).type_name     = 'non_fighter';
    db(idx).military      = 1;
    db(idx).interClass    = 1;
    db(idx).length        = 35.61;
    db(idx).wingspan      = 30.37;
    db(idx).height        = 4.9;
    db(idx).ceiling       = 8500;
    db(idx).cruise_speed  = 380;
    db(idx).max_speed     = 760;
    db(idx).max_range_km  = 6500;
    db(idx).rcs_typical   = 30;
    db(idx).is_military   = true;

    % F-16 战斗机
    idx = idx + 1;
    db(idx).name          = 'F-16';
    db(idx).type_code     = 1;           % 喷气式战斗机
    db(idx).type_name     = 'fighter';
    db(idx).military      = 1;
    db(idx).interClass    = 1;
    db(idx).length        = 15.09;
    db(idx).wingspan      = 9.45;
    db(idx).height        = 5.09;
    db(idx).ceiling       = 15240;
    db(idx).cruise_speed  = 1224;
    db(idx).max_speed     = 2448;
    db(idx).max_range_km  = 1825;
    db(idx).rcs_typical   = 5;
    db(idx).is_military   = true;

    % BrahMos 巡航导弹
    idx = idx + 1;
    db(idx).name          = 'BrahMos';
    db(idx).type_code     = 3;           % 导弹
    db(idx).type_name     = 'missile';
    db(idx).military      = 1;
    db(idx).interClass    = 1;
    db(idx).length        = 8.1;
    db(idx).wingspan      = 0;           % 无翼展数据
    db(idx).height        = 1.6;
    db(idx).ceiling       = 15000;
    db(idx).cruise_speed  = 3060;
    db(idx).max_speed     = 3670;
    db(idx).max_range_km  = 290;
    db(idx).rcs_typical   = 0.1;
    db(idx).is_military   = true;

    % B737 民航客机
    idx = idx + 1;
    db(idx).name          = 'B737';
    db(idx).type_code     = 2;           % 非战斗机
    db(idx).type_name     = 'non_fighter';
    db(idx).military      = 2;
    db(idx).interClass    = 1;
    db(idx).length        = 33.6;
    db(idx).wingspan      = 28.9;
    db(idx).height        = 12.5;
    db(idx).ceiling       = 12500;
    db(idx).cruise_speed  = 828;
    db(idx).max_speed     = 876;
    db(idx).max_range_km  = 5648;
    db(idx).rcs_typical   = 100;
    db(idx).is_military   = false;

    % MQ-9 收割者无人机
    idx = idx + 1;
    db(idx).name          = 'MQ-9';
    db(idx).type_code     = 2;           % 非战斗机
    db(idx).type_name     = 'non_fighter';
    db(idx).military      = 1;
    db(idx).interClass    = 1;
    db(idx).length        = 11.0;
    db(idx).wingspan      = 20.0;
    db(idx).height        = 3.8;
    db(idx).ceiling       = 15000;
    db(idx).cruise_speed  = 313;
    db(idx).max_speed     = 482;
    db(idx).max_range_km  = 1850;
    db(idx).rcs_typical   = 1;
    db(idx).is_military   = true;

    % Y-20 运输机 (大型军用运输机)
    idx = idx + 1;
    db(idx).name          = 'Y-20';
    db(idx).type_code     = 2;           % 非战斗机
    db(idx).type_name     = 'non_fighter';
    db(idx).military      = 1;
    db(idx).interClass    = 1;
    db(idx).length        = 47.0;
    db(idx).wingspan      = 50.0;
    db(idx).height        = 15.0;
    db(idx).ceiling       = 13000;
    db(idx).cruise_speed  = 700;
    db(idx).max_speed     = 830;
    db(idx).max_range_km  = 7800;
    db(idx).rcs_typical   = 80;
    db(idx).is_military   = true;

    % KJ-2000 预警机 (大型空中预警指挥机, 基于IL-76平台)
    idx = idx + 1;
    db(idx).name          = 'KJ-2000';
    db(idx).type_code     = 2;           % 非战斗机
    db(idx).type_name     = 'non_fighter';
    db(idx).military      = 1;
    db(idx).interClass    = 1;
    db(idx).length        = 46.6;
    db(idx).wingspan      = 50.5;
    db(idx).height        = 14.8;
    db(idx).ceiling       = 10000;
    db(idx).cruise_speed  = 700;
    db(idx).max_speed     = 850;
    db(idx).max_range_km  = 5000;
    db(idx).rcs_typical   = 100;
    db(idx).is_military   = true;

end
