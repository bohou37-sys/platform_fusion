function pos_radar = radar_to_body(range, az_rad, el_rad, install_pos, install_att)
% RADAR_TO_BODY 将雷达天线坐标系下的量测转换为载体坐标系
%
% 输入:
%   range       - 斜距 (m)
%   az_rad      - 方位角 (rad), 天线坐标系
%   el_rad      - 俯仰角 (rad), 天线坐标系
%   install_pos - [1x3], 雷达安装位置偏移 [x, y, z] (载体坐标系, m)
%   install_att - [1x3], 雷达安装姿态偏移 [roll, pitch, yaw] (rad)
%
% 输出:
%   pos_radar - [1x3], 目标在载体坐标系中的位置 (m)

    % 雷达天线坐标系下的目标位置
    x_ant = range * cos(el_rad) * cos(az_rad);
    y_ant = range * cos(el_rad) * sin(az_rad);
    z_ant = -range * sin(el_rad);

    pos_ant = [x_ant; y_ant; z_ant];

    % 安装姿态旋转矩阵 (天线 → 载体)
    roll  = install_att(1);
    pitch = install_att(2);
    yaw   = install_att(3);

    cr = cos(roll);  sr = sin(roll);
    cp = cos(pitch); sp = sin(pitch);
    cy = cos(yaw);   sy = sin(yaw);

    R = [cp*cy,   sr*sp*cy - cr*sy,   cr*sp*cy + sr*sy;
         cp*sy,   sr*sp*sy + cr*cy,   cr*sp*sy - sr*cy;
         -sp,     sr*cp,              cr*cp];

    % 旋转 + 平移
    pos_radar = (R * pos_ant)' + install_pos(:)';

end
