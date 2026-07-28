function [center_n_m, center_e_m, center_info] = sample_omni_scene_center(scfg, margin_m)
% SAMPLE_OMNI_SCENE_CENTER 在本机周边全方位采样结构化场景的编队中心。
% 目标的交叉/平行相对几何由调用场景保持；本函数只确定整体部署方位。

    if nargin < 2 || isempty(margin_m)
        margin_m = 0;
    end
    min_range_m = get_field_or_default(scfg, 'min_range_m', 1e3);
    max_range_m = get_field_or_default(scfg, 'max_range_m', 80e3);
    if ~isscalar(min_range_m) || ~isscalar(max_range_m) || ...
            ~isfinite(min_range_m) || ~isfinite(max_range_m) || ...
            min_range_m < 0 || max_range_m <= min_range_m
        error('场景中心的最小/最大距离必须为有效递增标量。');
    end

    % 允许定向调试时显式给定 N/E 中心；常规场景由随机种子决定方位。
    if isfield(scfg, 'scene_center_n_m') && isfield(scfg, 'scene_center_e_m')
        center_n_m = scfg.scene_center_n_m;
        center_e_m = scfg.scene_center_e_m;
        center_range_m = hypot(center_n_m, center_e_m);
        bearing_deg = mod(atan2d(center_e_m, center_n_m), 360);
    else
        lower_m = min_range_m + margin_m;
        upper_m = max_range_m - margin_m;
        if upper_m < lower_m
            error('目标分布范围不足以容纳结构化场景的空间余量。');
        end
        center_range_m = get_field_or_default(scfg, 'scene_center_range_m', NaN);
        if ~isscalar(center_range_m) || ~isfinite(center_range_m)
            center_range_m = lower_m + rand() * (upper_m - lower_m);
        else
            center_range_m = min(max(center_range_m, lower_m), upper_m);
        end
        bearing_deg = get_field_or_default(scfg, 'scene_center_bearing_deg', NaN);
        if ~isscalar(bearing_deg) || ~isfinite(bearing_deg)
            bearing_deg = rand() * 360;
        end
        bearing_deg = mod(bearing_deg, 360);
        center_n_m = center_range_m * cosd(bearing_deg);
        center_e_m = center_range_m * sind(bearing_deg);
    end

    center_info = struct('range_m', center_range_m, ...
        'bearing_deg', bearing_deg, 'margin_m', margin_m);
end

function value = get_field_or_default(s, field_name, default_value)
    if isstruct(s) && isfield(s, field_name)
        value = s.(field_name);
    else
        value = default_value;
    end
end
