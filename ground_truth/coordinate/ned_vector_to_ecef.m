function vector_ecef = ned_vector_to_ecef(vector_ned, ref_lla)
% NED_VECTOR_TO_ECEF 将NED向量旋转到ECEF坐标系（不包含平移）
%
% 输入:
%   vector_ned - [1x3]或[3x1], NED向量 [north, east, down]
%   ref_lla    - [1x3], 参考点WGS-84坐标 [lat(deg), lon(deg), alt(m)]
%
% 输出:
%   vector_ecef - [1x3], ECEF向量

    lat_rad = ref_lla(1) * pi / 180;
    lon_rad = ref_lla(2) * pi / 180;

    rotation = [ ...
        -sin(lat_rad) * cos(lon_rad), -sin(lon_rad), -cos(lat_rad) * cos(lon_rad); ...
        -sin(lat_rad) * sin(lon_rad),  cos(lon_rad), -cos(lat_rad) * sin(lon_rad); ...
         cos(lat_rad),                 0,            -sin(lat_rad)];

    vector_ecef = (rotation * vector_ned(:))';
end
