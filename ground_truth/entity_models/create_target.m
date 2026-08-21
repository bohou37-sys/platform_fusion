function target = create_target(id, type_code, affiliation, pos_lla, vel_ned, rcs, motion_model, waypoints, options)
% CREATE_TARGET 创建目标实体结构体
%
% 输入:
%   id           - 整数, 目标唯一ID (>0)
%   type_code    - 整数, 目标类型编码 (1=战斗机,2=螺旋桨,3=直升机,4=导弹,5=无人机,6=民航,7=运输机,8=预警机)
%   affiliation  - 整数, 敌我属性 (0=未知,1=敌方,2=我方,3=民航)
%   pos_lla      - [1x3] 初始位置 [lat(deg), lon(deg), alt(m)]
%   vel_ned      - [1x3] 初始速度 [vn, ve, vd] NED (m/s)
%   rcs          - 标量, 雷达散射截面 (m^2)
%   motion_model - 字符串, 运动模型 ('CV','CA','CT','COMPOSITE')
%   waypoints    - [Nx7] 航路点矩阵 [time, lat, lon, alt, vn, ve, vd] 或空矩阵
%   options      - struct (可选), 附加配置:
%                  .type_name     - 目标型号名 (如 'F-16')
%                  .has_iff       - 是否携带IFF应答机 (bool)
%                  .has_adsb      - 是否开启ADS-B (bool)
%                  .is_emitter    - 是否为辐射源 (bool)
%                  .emitter_params- struct, 辐射源参数 {.freq, .pri, .pw}
%                  .acc_ned       - [1x3] 初始加速度 (m/s^2)
%                  .omega         - 标量, 转弯角速率 (rad/s)
%                  .physical      - struct, 物理参数 {.length, .wingspan, .height, ...}
%                  .icao_code     - 字符串, ICAO地址 (ADS-B使用)
%                  .callsign      - 字符串, 航班号/呼号
%                  .military      - 军民编码 (1=军用,2=民用,0=未知)
%                  .interClass    - 类间编码 (1=空中目标,2=海上目标,3=陆地目标,0=未知)
%
% 输出:
%   target - struct, 目标实体结构体

    % 默认options
    if nargin < 9
        options = struct();
    end

    % 基本属性
    target.id              = id;
    target.entity_type     = 'target';
    target.type_code       = type_code;
    target.affiliation     = affiliation;

    % 类型名称映射
    type_names = {'fighter_jet', 'propeller_aircraft', 'helicopter', ...
                  'cruise_missile', 'uav', 'civil_airliner', ...
                  'transport_aircraft', 'awacs'};
    if type_code >= 1 && type_code <= numel(type_names)
        target.type_name_en = type_names{type_code};
    else
        target.type_name_en = 'unknown';
    end

    % 型号名
    target.model_name = get_field_or_default(options, 'type_name', 'unknown');
    target.military   = get_field_or_default(options, 'military', derive_military(type_code));
    target.interClass = get_field_or_default(options, 'interClass', derive_inter_class(type_code));

    % 位置与速度
    target.pos_lla         = pos_lla(:)';
    target.vel_ned         = vel_ned(:)';
    target.pos_ecef        = wgs84_to_ecef(pos_lla(1), pos_lla(2), pos_lla(3));
    target.vel_ecef        = [0, 0, 0];   % 待坐标转换填充

    % 加速度
    target.acc_ned         = get_field_or_default(options, 'acc_ned', [0,0,0]);

    % RCS
    target.rcs             = rcs;

    % 运动模型
    target.motion_model    = motion_model;
    target.waypoints       = waypoints;
    target.omega           = get_field_or_default(options, 'omega', 0); % 转弯角速率

    % 传感器相关属性
    target.has_iff         = get_field_or_default(options, 'has_iff', false);
    target.has_adsb        = get_field_or_default(options, 'has_adsb', false);
    target.is_emitter      = get_field_or_default(options, 'is_emitter', false);
    target.emitter_params  = get_field_or_default(options, 'emitter_params', struct());

    % ADS-B相关
    target.icao_code       = get_field_or_default(options, 'icao_code', '');
    target.callsign        = get_field_or_default(options, 'callsign', '');

    % 物理参数
    target.physical        = get_field_or_default(options, 'physical', struct());

end

function military = derive_military(type_code)
    if any(type_code == [1, 3, 4])
        military = 1;
    else
        military = 0;
    end
end

function interClass = derive_inter_class(type_code)
    switch type_code
        case {1, 2, 3}
            interClass = 1;
        case 4
            interClass = 2;
        otherwise
            interClass = 0;
    end
end

function val = get_field_or_default(s, field, default_val)
% 从struct中获取字段值，如果不存在则返回默认值
    if isfield(s, field)
        val = s.(field);
    else
        val = default_val;
    end
end
