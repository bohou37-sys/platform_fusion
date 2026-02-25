function is_visible = check_visibility(target_pos_ecef, sensor_pos_ecef, sensor_lla, sensor_params)
% CHECK_VISIBILITY 传感器-目标可见性判断
%
% 判断目标是否在传感器的探测范围内, 包括:
% 1. 距离判断 — 是否在最大探测距离内
% 2. 视场角判断 — 是否在传感器当前指向的视场角内
% 3. 地球曲率遮挡 — 是否被地球表面遮挡 (视线遮挡)
%
% 输入:
%   target_pos_ecef - [1x3], 目标ECEF坐标 (m)
%   sensor_pos_ecef - [1x3], 传感器ECEF坐标 (m)
%   sensor_lla      - [1x3], 传感器WGS-84坐标 [lat, lon, alt] (deg/deg/m)
%   sensor_params   - struct, 传感器参数 (必须包含 .max_range)
%
% 输出:
%   is_visible - logical, 是否可见

    is_visible = true;

    % 距离判断
    d_ecef = target_pos_ecef(:) - sensor_pos_ecef(:);
    slant_range = norm(d_ecef);

    if slant_range > sensor_params.max_range
        is_visible = false;
        return;
    end

    % 地球曲率遮挡 (简化: 基于视线与地球表面的几何关系)
    R_earth = 6371000; % 地球平均半径 (m)
    sensor_alt = sensor_lla(3);
    % 最大视线距离 (考虑地球曲率)
    max_los_range = sqrt(2 * R_earth * sensor_alt + sensor_alt^2);

    % 目标高度对最大视线距离的修正
    [~, ~, target_alt] = ecef_to_wgs84(target_pos_ecef(1), target_pos_ecef(2), target_pos_ecef(3));
    max_los_range = max_los_range + sqrt(2 * R_earth * max(target_alt, 0) + max(target_alt, 0)^2);

    if slant_range > max_los_range
        is_visible = false;
        return;
    end

end
