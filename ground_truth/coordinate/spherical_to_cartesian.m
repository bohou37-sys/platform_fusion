function [dx, dy, dz] = spherical_to_cartesian(range, az, el)
% SPHERICAL_TO_CARTESIAN 极坐标转直角坐标偏移量
%
% 输入:
%   range - 斜距 (m)
%   az    - 方位角 (rad), 从北向顺时针
%   el    - 俯仰角 (rad), 仰角为正
%
% 输出:
%   dx, dy, dz - NED偏移 (m)

    r_horiz = range * cos(el);
    dx = r_horiz * cos(az);
    dy = r_horiz * sin(az);
    dz = -range * sin(el);

end
