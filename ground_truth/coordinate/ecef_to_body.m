function pos_body = ecef_to_body(pos_ecef, ownship_ecef, ownship_lla, attitude)
% ECEF_TO_BODY 将ECEF坐标转换为载体坐标系
%
% 载体坐标系: 原点在本机质心, x轴前向, y轴右向, z轴下向
%
% 输入:
%   pos_ecef     - [1x3], 目标点ECEF坐标 (m)
%   ownship_ecef - [1x3], 本机ECEF坐标 (m)
%   ownship_lla  - [1x3], 本机WGS-84坐标 [lat, lon, alt] (deg/deg/m)
%   attitude     - [1x3], 本机姿态角 [roll, pitch, yaw] (rad)
%
% 输出:
%   pos_body - [1x3], 载体坐标系坐标 [x_body, y_body, z_body] (m)

    % 步骤1: ECEF → NED
    pos_ned = ecef_to_ned(pos_ecef, ownship_ecef, ownship_lla);

    % 步骤2: NED → 载体坐标系 (通过欧拉角旋转)
    roll  = attitude(1);
    pitch = attitude(2);
    yaw   = attitude(3);

    % 旋转矩阵 (NED → Body)
    % R = Rx(roll) * Ry(pitch) * Rz(yaw)  (顺序: 先偏航, 再俯仰, 最后横滚)
    cr = cos(roll);  sr = sin(roll);
    cp = cos(pitch); sp = sin(pitch);
    cy = cos(yaw);   sy = sin(yaw);

    R_ned_to_body = [cp*cy,              cp*sy,              -sp;
                     sr*sp*cy - cr*sy,    sr*sp*sy + cr*cy,    sr*cp;
                     cr*sp*cy + sr*sy,    cr*sp*sy - sr*cy,    cr*cp];

    pos_body = (R_ned_to_body * pos_ned(:))';

end
