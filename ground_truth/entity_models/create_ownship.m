function ownship = create_ownship(pos_lla, vel_ned, attitude, sensor_list, motion_model, waypoints)
% CREATE_OWNSHIP 创建本机实体结构体
%
% 输入:
%   pos_lla      - [1x3] 初始位置 [lat(deg), lon(deg), alt(m)] WGS-84
%   vel_ned      - [1x3] 初始速度 [vn, ve, vd] NED坐标系 (m/s)
%   attitude     - [1x3] 初始姿态 [roll, pitch, yaw] (rad)
%   sensor_list  - cell数组, 搭载的传感器列表, 如 {'radar','eoir','esm','iff','adsb','tcas'}
%   motion_model - 字符串, 运动模型 ('CV','CA','CT','COMPOSITE')
%   waypoints    - [Nx7] 航路点矩阵 [time, lat, lon, alt, vn, ve, vd] 或空矩阵
%
% 输出:
%   ownship - struct, 本机实体结构体

    ownship.id            = 0;                   % 本机ID固定为0
    ownship.entity_type   = 'ownship';

    % 位置与速度 (WGS-84/NED)
    ownship.pos_lla       = pos_lla(:)';         % [lat, lon, alt] deg/deg/m
    ownship.vel_ned       = vel_ned(:)';         % [vn, ve, vd] m/s
    ownship.attitude      = attitude(:)';        % [roll, pitch, yaw] rad

    % ECEF坐标 (由坐标转换函数填充)
    ownship.pos_ecef      = wgs84_to_ecef(pos_lla(1), pos_lla(2), pos_lla(3));
    ownship.vel_ecef      = [0, 0, 0];           % 待由NED转换填充

    % 传感器配置
    ownship.sensors       = sensor_list;

    % 运动模型
    ownship.motion_model  = motion_model;
    ownship.waypoints     = waypoints;

    % 加速度 (CA/CT模型使用)
    ownship.acc_ned       = [0, 0, 0];           % NED加速度 (m/s^2)
    ownship.omega         = 0;                   % 转弯角速率 (rad/s), CT模型

end
