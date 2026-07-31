function figureHandle = show_platform_fusion_radar_tcas_figure(result)
%SHOW_PLATFORM_FUSION_RADAR_TCAS_FIGURE 独立显示雷达/TCAS的ENU与ENT图。
if nargin < 1 || isempty(result) || ~isstruct(result)
    error('show_platform_fusion_radar_tcas_figure:MissingResult', ...
        'Platform-fusion analysis result is required.');
end

figureHandle = figure('Name', '平台融合雷达/TCAS ENU-ENT', ...
    'NumberTitle', 'off', 'Color', 'w', ...
    'Position', [100, 70, 1200, 780]);
layout = tiledlayout(figureHandle, 2, 2, ...
    'TileSpacing', 'compact', 'Padding', 'compact');
title(layout, '平台级融合关联分析：雷达/TCAS ENU-ENT');

radar = normalize_reference_measurements(field_or( ...
    result, 'rawRadar', struct()));
tcas = normalize_reference_measurements(field_or( ...
    result, 'rawTcas', struct()));
platformSamples = field_or(result, 'platformTrackSamples', struct());
simConfig = field_or(result, 'simConfig', struct());
refLlaDeg = field_or(simConfig, 'ref_lla', [39, 116, 0]);

radarEnuAxis = nexttile(layout, 1);
plot_measurement_platform_coordinates(radarEnuAxis, radar, ...
    platformSamples, refLlaDeg, 'enu', '雷达量测', ...
    [0.10, 0.45, 0.90], 'o');
title(radarEnuAxis, '雷达：参考点ENU点迹与平台航迹');

radarEntAxis = nexttile(layout, 2);
plot_measurement_platform_coordinates(radarEntAxis, radar, ...
    platformSamples, refLlaDeg, 'ent', '雷达量测', ...
    [0.10, 0.45, 0.90], 'o');
title(radarEntAxis, '雷达：参考点ENT点迹（T=时间）');

tcasEnuAxis = nexttile(layout, 3);
plot_measurement_platform_coordinates(tcasEnuAxis, tcas, ...
    platformSamples, refLlaDeg, 'enu', 'TCAS量测', ...
    [0.65, 0.20, 0.75], '^');
title(tcasEnuAxis, 'TCAS：参考点ENU点迹与平台航迹');

tcasEntAxis = nexttile(layout, 4);
plot_measurement_platform_coordinates(tcasEntAxis, tcas, ...
    platformSamples, refLlaDeg, 'ent', 'TCAS量测', ...
    [0.65, 0.20, 0.75], '^');
title(tcasEntAxis, 'TCAS：参考点ENT点迹（T=时间）');

figureHandle.UserData = struct( ...
    'radarEnuAxis', radarEnuAxis, ...
    'radarEntAxis', radarEntAxis, ...
    'tcasEnuAxis', tcasEnuAxis, ...
    'tcasEntAxis', tcasEntAxis);
end

function plot_measurement_platform_coordinates(axisHandle, raw, ...
        platformSamples, refLlaDeg, coordinateMode, measurementName, ...
        measurementColor, measurementMarker)
hold(axisHandle, 'on');
[measurementEcef, measurementTime] = timed_raw_ecef_points(raw);
measurementEnu = ecef_points_to_enu(measurementEcef, refLlaDeg);
if ~isempty(measurementTime)
    [measurementTime, order] = sort(measurementTime);
    measurementEnu = measurementEnu(:, order);
end
if isempty(measurementEnu)
    show_empty_axis(axisHandle, ...
        ['无有效' measurementName '参考点坐标']);
else
    if strcmp(coordinateMode, 'ent')
        plot3(axisHandle, measurementEnu(1, :), measurementEnu(2, :), ...
            measurementTime, ['-' measurementMarker], ...
            'Color', measurementColor, 'LineWidth', 1.0, ...
            'MarkerSize', 3.5, 'MarkerFaceColor', measurementColor, ...
            'DisplayName', measurementName);
    else
        plot3(axisHandle, measurementEnu(1, :), measurementEnu(2, :), ...
            measurementEnu(3, :), ['-' measurementMarker], ...
            'Color', measurementColor, 'LineWidth', 1.0, ...
            'MarkerSize', 3.5, 'MarkerFaceColor', measurementColor, ...
            'DisplayName', measurementName);
    end
end
plot_platform_coordinate_tracks(axisHandle, platformSamples, ...
    refLlaDeg, coordinateMode);
xlabel(axisHandle, '东向 E (m)');
ylabel(axisHandle, '北向 N (m)');
if strcmp(coordinateMode, 'ent')
    zlabel(axisHandle, '时间 T (s)');
else
    zlabel(axisHandle, '天向 U (m)');
    axis(axisHandle, 'equal');
end
grid(axisHandle, 'on');
view(axisHandle, 35, 25);
if ~isempty(findobj(axisHandle, 'Type', 'line', ...
        '-and', 'HandleVisibility', 'on'))
    legend(axisHandle, 'show', 'Location', 'best');
end
end

function plot_platform_coordinate_tracks(axisHandle, samples, ...
        refLlaDeg, coordinateMode)
if ~isstruct(samples) || ~isfield(samples, 'trackId') || ...
        isempty(samples.trackId)
    return;
end
[positionEcef, valid] = raw_ecef_points( ...
    samples, true(1, numel(samples.trackId)));
time = field_or(samples, 'time', zeros(1, numel(samples.trackId)));
trackId = double(samples.trackId(:)');
time = double(time(:)');
count = min([numel(valid), numel(time), numel(trackId)]);
time = time(1:count);
trackId = trackId(1:count);
selectedIndex = find(valid(1:count));
time = time(selectedIndex);
trackId = trackId(selectedIndex);
positionEnu = ecef_points_to_enu(positionEcef, refLlaDeg);
trackValues = unique(trackId(trackId > 0));
platformColor = [0.95, 0.45, 0.05];
for trackIndex = 1:numel(trackValues)
    selected = trackId == trackValues(trackIndex);
    [trackTime, order] = sort(time(selected));
    points = positionEnu(:, selected);
    points = points(:, order);
    visibility = 'off';
    displayName = '';
    if trackIndex == 1
        visibility = 'on';
        displayName = '平台融合航迹';
    end
    markerIndex = sparse_marker_indices(numel(trackTime), 300);
    if strcmp(coordinateMode, 'ent')
        plot3(axisHandle, points(1, :), points(2, :), trackTime, '-d', ...
            'Color', platformColor, 'LineWidth', 1.5, ...
            'MarkerSize', 4, 'MarkerIndices', markerIndex, ...
            'MarkerFaceColor', platformColor, ...
            'HandleVisibility', visibility, 'DisplayName', displayName);
    else
        plot3(axisHandle, points(1, :), points(2, :), points(3, :), ...
            '-d', 'Color', platformColor, 'LineWidth', 1.5, ...
            'MarkerSize', 4, 'MarkerIndices', markerIndex, ...
            'MarkerFaceColor', platformColor, ...
            'HandleVisibility', visibility, 'DisplayName', displayName);
    end
end
end

function [positionEcef, time] = timed_raw_ecef_points(raw)
time = field_or(raw, 'time', zeros(1, 0));
time = double(time(:)');
selected = true(1, numel(time));
[positionEcef, valid] = raw_ecef_points(raw, selected);
time = time(1:min(numel(time), numel(valid)));
time = time(valid(1:numel(time)));
end

function [positionEcef, valid] = raw_ecef_points(raw, selected)
x = field_or(raw, 'ecefX', zeros(1, 0));
y = field_or(raw, 'ecefY', zeros(1, 0));
z = field_or(raw, 'ecefZ', zeros(1, 0));
count = min([numel(selected), numel(x), numel(y), numel(z)]);
selected = logical(selected(1:count));
positionEcef = double([x(1:count); y(1:count); z(1:count)]);
positionEcef = positionEcef(:, selected);
valid = all(isfinite(positionEcef), 1);
positionEcef = positionEcef(:, valid);
end

function positionEnu = ecef_points_to_enu(positionEcef, refLlaDeg)
positionEnu = zeros(3, 0);
if isempty(positionEcef)
    return;
end
rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);
positionEnu = rotation * (positionEcef - refEcef(:));
end

function raw = normalize_reference_measurements(raw)
if ~isstruct(raw)
    raw = struct();
end
fieldNames = {'time', 'ecefX', 'ecefY', 'ecefZ'};
for index = 1:numel(fieldNames)
    if ~isfield(raw, fieldNames{index}) || ...
            ~isnumeric(raw.(fieldNames{index}))
        raw.(fieldNames{index}) = zeros(1, 0);
    end
end
measurementNumber = numel(raw.time);
for index = 2:numel(fieldNames)
    if numel(raw.(fieldNames{index})) ~= measurementNumber
        raw.(fieldNames{index}) = nan(1, measurementNumber);
    end
end
end

function index = sparse_marker_indices(pointNumber, maximumMarkerNumber)
if pointNumber <= 0
    index = [];
    return;
end
step = max(1, ceil(pointNumber / maximumMarkerNumber));
index = unique([1:step:pointNumber, pointNumber]);
end

function show_empty_axis(axisHandle, message)
cla(axisHandle);
text(axisHandle, 0.5, 0.5, message, 'Units', 'normalized', ...
    'HorizontalAlignment', 'center', 'Color', [0.35 0.35 0.35]);
axisHandle.XTick = [];
axisHandle.YTick = [];
end

function value = field_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        ~isempty(data.(fieldName))
    value = data.(fieldName);
end
end
