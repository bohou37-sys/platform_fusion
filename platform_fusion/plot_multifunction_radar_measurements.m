function fig = plot_multifunction_radar_measurements(result)
%PLOT_MULTIFUNCTION_RADAR_MEASUREMENTS 绘制多功能雷达量测点与目标真值。
% 本函数仅用于结果显示。量测点由雷达原始距离、方位角和俯仰角反算，
% 仿真真值编号只用于给量测点着色，不参与航迹关联或滤波更新。

fig = gobjects(1, 1);
if ~isfield(result, 'sensor_meas_history') || ...
        isempty(result.sensor_meas_history) || ...
        ~isfield(result, 'ground_truth') || ...
        ~isfield(result, 'sim_config')
    return;
end

frameNumber = min(numel(result.sensor_meas_history), ...
    size(result.ground_truth.ownship_traj.pos_ecef, 2));
referenceLla = result.sim_config.ref_lla;
referenceEcef = lla_to_ecef(referenceLla);
rotation = ecef_to_enu_rotation(referenceLla);

ownshipPosition = rotation * ...
    (result.ground_truth.ownship_traj.pos_ecef(:, 1:frameNumber) - ...
    referenceEcef(:));
targetNumber = result.ground_truth.n_targets;
truthPosition = nan(3, targetNumber, frameNumber);
targetId = zeros(1, targetNumber);
for targetIndex = 1:targetNumber
    truthPosition(:, targetIndex, :) = reshape(rotation * ...
        (result.ground_truth.target_traj(targetIndex).pos_ecef(:, ...
        1:frameNumber) - referenceEcef(:)), 3, 1, frameNumber);
    targetId(targetIndex) = result.ground_truth.target_info(targetIndex).id;
end

[radarPoint, radarTruthId] = collect_radar_points( ...
    result.sensor_meas_history, ...
    result.ground_truth.ownship_traj.pos_ecef(:, 1:frameNumber), ...
    result.ground_truth.ownship_traj.pos_lla(:, 1:frameNumber), ...
    referenceEcef, rotation, frameNumber);
if isempty(radarPoint)
    return;
end

fig = figure('Name', '多功能雷达量测与真值', 'Color', 'w', ...
    'Tag', 'multifunction_radar_measurement_fusion');
ax = axes('Parent', fig);
hold(ax, 'on');
grid(ax, 'on');
axis(ax, 'equal');
view(ax, 30, 25);
rotate3d(fig, 'on');
xlabel(ax, '东向 E / m');
ylabel(ax, '北向 N / m');
zlabel(ax, '高度 U / m');
title(ax, '多功能雷达量测与目标真值');

colorMap = lines(max(targetNumber, 1));
legendHandle = gobjects(1, 0);
legendText = {};
for targetIndex = 1:targetNumber
    color = colorMap(targetIndex, :);
    truthTarget = squeeze(truthPosition(:, targetIndex, :));
    truthHandle = plot3(ax, truthTarget(1, :), truthTarget(2, :), ...
        truthTarget(3, :), '-', 'Color', color, 'LineWidth', 1.2);
    pointMask = radarTruthId == targetId(targetIndex);
    pointHandle = plot3(ax, radarPoint(1, pointMask), ...
        radarPoint(2, pointMask), radarPoint(3, pointMask), '.', ...
        'Color', color, 'MarkerSize', 8);
    legendHandle(end + 1:end + 2) = ...
        [truthHandle, pointHandle];
    legendText{end + 1} = sprintf('目标%d真值', targetId(targetIndex));
    legendText{end + 1} = sprintf('目标%d雷达量测', targetId(targetIndex));
end

unknownMask = ~ismember(radarTruthId, targetId);
if any(unknownMask)
    legendHandle(end + 1) = plot3(ax, radarPoint(1, unknownMask), ...
        radarPoint(2, unknownMask), radarPoint(3, unknownMask), ...
        'k.', 'MarkerSize', 6);
    legendText{end + 1} = '未知真值编号量测';
end

ownshipHandle = plot3(ax, ownshipPosition(1, :), ...
    ownshipPosition(2, :), ownshipPosition(3, :), 'k:', ...
    'LineWidth', 1.0);
plot3(ax, ownshipPosition(1, end), ownshipPosition(2, end), ...
    ownshipPosition(3, end), 'kp', 'MarkerFaceColor', 'k', ...
    'MarkerSize', 8, 'HandleVisibility', 'off');
legendHandle(end + 1) = ownshipHandle;
legendText{end + 1} = '本机';

[xLimit, yLimit, zLimit] = plot_limits( ...
    truthPosition, radarPoint, ownshipPosition);
xlim(ax, xLimit);
ylim(ax, yLimit);
zlim(ax, zLimit);
legend(ax, legendHandle, legendText, 'Location', 'bestoutside');
end

function [radarPoint, radarTruthId] = collect_radar_points( ...
    measurementHistory, ownshipEcef, ownshipLla, ...
    referenceEcef, ecefToEnuRotation, frameNumber)
radarPointCell = cell(1, frameNumber);
radarTruthIdCell = cell(1, frameNumber);
for frameIndex = 1:frameNumber
    reports = measurementHistory{frameIndex};
    framePoint = zeros(3, 0);
    frameTruthId = zeros(1, 0);
    for reportIndex = 1:numel(reports)
        report = reports(reportIndex);
        sensorType = lower(string(field_or(report, 'sensor_type', '')));
        sensorId = field_or(report, 'sensor_id', 0);
        if sensorType ~= "radar" || sensorId ~= 1
            continue;
        end
        detections = field_or(report, 'detections', []);
        for detectionIndex = 1:numel(detections)
            detection = detections(detectionIndex);
            measurementType = lower(string(field_or( ...
                detection, 'meas_type', '')));
            value = field_or(detection, 'meas_value', []);
            if measurementType ~= "range_az_el_rdot" || numel(value) < 3
                continue;
            end
            value = value(:);
            rangeValue = value(1);
            azimuth = value(2);
            elevation = value(3);
            if ~all(isfinite([rangeValue, azimuth, elevation])) || rangeValue < 0
                continue;
            end
            horizontalRange = rangeValue * cos(elevation);
            relativeNed = [horizontalRange * cos(azimuth), ...
                           horizontalRange * sin(azimuth), ...
                          -rangeValue * sin(elevation)];
            pointEcef = ned_to_ecef(relativeNed, ...
                ownshipEcef(:, frameIndex)', ownshipLla(:, frameIndex)');
            framePoint(:, end + 1) = ecefToEnuRotation * ...
                (pointEcef(:) - referenceEcef(:));
            frameTruthId(end + 1) = field_or( ...
                detection, 'target_id_true', 0);
        end
    end
    radarPointCell{frameIndex} = framePoint;
    radarTruthIdCell{frameIndex} = frameTruthId;
end
radarPoint = [radarPointCell{:}];
radarTruthId = [radarTruthIdCell{:}];
end

function [xLimit, yLimit, zLimit] = plot_limits( ...
    truthPosition, radarPoint, ownshipPosition)
east = [reshape(truthPosition(1, :, :), 1, []), ...
    radarPoint(1, :), ownshipPosition(1, :)];
north = [reshape(truthPosition(2, :, :), 1, []), ...
    radarPoint(2, :), ownshipPosition(2, :)];
up = [reshape(truthPosition(3, :, :), 1, []), ...
    radarPoint(3, :), ownshipPosition(3, :)];
xLimit = padded_limit(east);
yLimit = padded_limit(north);
zLimit = padded_limit(up);
end

function valueLimit = padded_limit(value)
value = value(isfinite(value));
if isempty(value)
    valueLimit = [-1, 1];
    return;
end
low = min(value);
high = max(value);
padding = max((high - low) * 0.08, 1);
valueLimit = [low - padding, high + padding];
end

function value = field_or(s, fieldName, defaultValue)
if isstruct(s) && isfield(s, fieldName) && ~isempty(s.(fieldName))
    value = s.(fieldName);
else
    value = defaultValue;
end
end
