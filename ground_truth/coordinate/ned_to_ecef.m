function pos_ecef = ned_to_ecef(pos_ned, ref_ecef, ref_lla)
% NED_TO_ECEF 将NED坐标转换为ECEF坐标
%
% 输入:
%   pos_ned  - [1x3], NED坐标 [north, east, down] (m)
%   ref_ecef - [1x3], 参考点ECEF坐标 (m)
%   ref_lla  - [1x3], 参考点WGS-84坐标 [lat(deg), lon(deg), alt(m)]
%
% 输出:
%   pos_ecef - [1x3], ECEF坐标 (m)

    % 参考点经纬度 (弧度)
    lat_rad = ref_lla(1) * pi / 180;
    lon_rad = ref_lla(2) * pi / 180;

    % NED到ECEF的旋转矩阵 (ECEF_TO_NED的转置)
    R = [-sin(lat_rad)*cos(lon_rad), -sin(lon_rad), -cos(lat_rad)*cos(lon_rad);
         -sin(lat_rad)*sin(lon_rad),  cos(lon_rad), -cos(lat_rad)*sin(lon_rad);
          cos(lat_rad),               0,            -sin(lat_rad)];

    % NED → ECEF
    pos_ecef = (R * pos_ned(:))' + ref_ecef(:)';

end
