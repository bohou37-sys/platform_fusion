function pos_ned = ecef_to_ned(pos_ecef, ref_ecef, ref_lla)
% ECEF_TO_NED 将ECEF坐标转换为以参考点为原点的NED(北东地)坐标
%
% 输入:
%   pos_ecef - [1x3], 目标点ECEF坐标 [x, y, z] (m)
%   ref_ecef - [1x3], 参考点ECEF坐标 [x, y, z] (m)
%   ref_lla  - [1x3], 参考点WGS-84坐标 [lat(deg), lon(deg), alt(m)]
%
% 输出:
%   pos_ned  - [1x3], NED坐标 [north, east, down] (m)

    % 参考点经纬度 (弧度)
    lat_rad = ref_lla(1) * pi / 180;
    lon_rad = ref_lla(2) * pi / 180;

    % ECEF到NED的旋转矩阵
    R = [-sin(lat_rad)*cos(lon_rad), -sin(lat_rad)*sin(lon_rad),  cos(lat_rad);
         -sin(lon_rad),               cos(lon_rad),                0;
          -cos(lat_rad)*cos(lon_rad), -cos(lat_rad)*sin(lon_rad), -sin(lat_rad)];

    % 计算ECEF差值并旋转到NED
    d_ecef = pos_ecef(:) - ref_ecef(:);
    pos_ned = (R * d_ecef)';

end
