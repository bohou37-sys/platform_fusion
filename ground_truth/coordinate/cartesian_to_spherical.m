function [range, az, el] = cartesian_to_spherical(dx, dy, dz)
% CARTESIAN_TO_SPHERICAL 直角坐标偏移量转极坐标 (距离/方位角/俯仰角)
%
% 输入:
%   dx, dy, dz - 目标相对本机的直角坐标偏移 (m)
%                在NED坐标系中: dx=North, dy=East, dz=Down
%
% 输出:
%   range - 斜距 (m)
%   az    - 方位角 (rad), 从北向顺时针 [0, 2*pi)
%   el    - 俯仰角 (rad), 仰角为正 [-pi/2, pi/2]

    range = sqrt(dx^2 + dy^2 + dz^2);

    if range < 1e-10
        az = 0;
        el = 0;
        return;
    end

    % 方位角: 从北向(dx)顺时针到东向(dy)
    az = atan2(dy, dx);
    if az < 0
        az = az + 2*pi;
    end

    % 俯仰角: 注意NED坐标系中z轴向下, 目标在上方时dz<0
    el = atan2(-dz, sqrt(dx^2 + dy^2));

end
