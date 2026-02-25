function [lat, lon, alt] = ecef_to_wgs84(x, y, z)
% ECEF_TO_WGS84 将ECEF地心地固坐标转换为WGS-84大地坐标
%
% 使用Bowring迭代法
%
% 输入:
%   x, y, z - ECEF坐标 (m)
%
% 输出:
%   lat - 纬度 (deg)
%   lon - 经度 (deg)
%   alt - 海拔高度 (m)

    % WGS-84椭球参数
    a  = 6378137.0;
    f  = 1 / 298.257223563;
    b  = a * (1 - f);
    e2 = 2*f - f^2;
    ep2 = (a^2 - b^2) / b^2;   % 第二偏心率平方

    % 经度
    lon = atan2(y, x);

    % 距离投影
    p = sqrt(x^2 + y^2);

    % 初始纬度估计 (Bowring法)
    theta = atan2(z * a, p * b);
    lat = atan2(z + ep2 * b * sin(theta)^3, p - e2 * a * cos(theta)^3);

    % 迭代精化 (通常2-3次即收敛)
    for iter = 1:5
        N = a / sqrt(1 - e2 * sin(lat)^2);
        lat_new = atan2(z + e2 * N * sin(lat), p);
        if abs(lat_new - lat) < 1e-12
            lat = lat_new;
            break;
        end
        lat = lat_new;
    end

    % 高度
    N = a / sqrt(1 - e2 * sin(lat)^2);
    if abs(cos(lat)) > 1e-10
        alt = p / cos(lat) - N;
    else
        alt = abs(z) / sin(lat) - N * (1 - e2);
    end

    % 转换为度
    lat = lat * 180 / pi;
    lon = lon * 180 / pi;

end
