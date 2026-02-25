function pos_ecef = body_to_ecef(pos_body, ownship_ecef, ownship_lla, attitude)
% BODY_TO_ECEF 将载体坐标系坐标转换为ECEF坐标
%
% 输入:
%   pos_body     - [1x3], 载体坐标系坐标 (m)
%   ownship_ecef - [1x3], 本机ECEF坐标 (m)
%   ownship_lla  - [1x3], 本机WGS-84坐标 [lat, lon, alt] (deg/deg/m)
%   attitude     - [1x3], 本机姿态角 [roll, pitch, yaw] (rad)
%
% 输出:
%   pos_ecef - [1x3], ECEF坐标 (m)

    % 步骤1: Body → NED (旋转矩阵的转置)
    roll  = attitude(1);
    pitch = attitude(2);
    yaw   = attitude(3);

    cr = cos(roll);  sr = sin(roll);
    cp = cos(pitch); sp = sin(pitch);
    cy = cos(yaw);   sy = sin(yaw);

    R_ned_to_body = [cp*cy,              cp*sy,              -sp;
                     sr*sp*cy - cr*sy,    sr*sp*sy + cr*cy,    sr*cp;
                     cr*sp*cy + sr*sy,    cr*sp*sy - sr*cy,    cr*cp];

    R_body_to_ned = R_ned_to_body';  % 正交矩阵, 转置=逆

    pos_ned = (R_body_to_ned * pos_body(:))';

    % 步骤2: NED → ECEF
    pos_ecef = ned_to_ecef(pos_ned, ownship_ecef, ownship_lla);

end
