function pos_ecef = wgs84_to_ecef(lat, lon, alt)
% WGS84_TO_ECEF 将WGS-84大地坐标转换为ECEF地心地固坐标
%
% 输入:
%   lat - 纬度 (deg)
%   lon - 经度 (deg)
%   alt - 海拔高度 (m)
%
% 输出:
%   pos_ecef - [1x3], ECEF坐标 [x, y, z] (m)

    % WGS-84椭球参数
    a  = 6378137.0;             % 长半轴 (m)
    f  = 1 / 298.257223563;     % 扁率
    e2 = 2*f - f^2;             % 第一偏心率平方

    % 转换为弧度
    lat_rad = lat * pi / 180;
    lon_rad = lon * pi / 180;

    % 卯酉圈曲率半径
    N = a / sqrt(1 - e2 * sin(lat_rad)^2);

    % ECEF坐标
    x = (N + alt) * cos(lat_rad) * cos(lon_rad);
    y = (N + alt) * cos(lat_rad) * sin(lon_rad);
    z = (N * (1 - e2) + alt) * sin(lat_rad);

    pos_ecef = [x, y, z];

end
