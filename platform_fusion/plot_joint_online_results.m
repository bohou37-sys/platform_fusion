function figureHandles = plot_joint_online_results(result)
%PLOT_JOINT_ONLINE_RESULTS 绘制航迹、误差、关联统计和处理时延。
simConfig = result.sim_config;
groundTruth = result.ground_truth;
frameNumber = numel(result.fusion_tracks_history);
timeSecond = (1:frameNumber) * simConfig.dt;
[truthEnu, targetIds] = build_truth_enu(groundTruth, simConfig.ref_lla, ...
    frameNumber);
[trackIds, fusedEnu] = build_confirmed_tracks_enu( ...
    result.fusion_tracks_history, simConfig.ref_lla);

figureHandles = gobjects(1, 2);
figureHandles(1) = figure('Name', 'fusion在线关联航迹结果', ...
    'Color', 'w', 'Position', [80, 80, 1380, 820]);
layout1 = tiledlayout(figureHandles(1), 2, 2, ...
    'TileSpacing', 'compact', 'Padding', 'compact');
title(layout1, '六传感器在线关联与融合结果', ...
    'FontSize', 15, 'FontWeight', 'bold');

ax3d = nexttile(layout1, 1);
plot_tracks_3d(ax3d, truthEnu, targetIds, fusedEnu, trackIds);
axTop = nexttile(layout1, 2);
plot_tracks_top(axTop, truthEnu, targetIds, fusedEnu, trackIds);
axError = nexttile(layout1, 3);
plot_error_history(axError, result.fusion_metrics, timeSecond);
axCount = nexttile(layout1, 4);
plot_track_count(axCount, result.fusion_online, timeSecond);

figureHandles(2) = figure('Name', 'fusion关联统计与处理时效', ...
    'Color', 'w', 'Position', [120, 120, 1320, 760]);
layout2 = tiledlayout(figureHandles(2), 2, 2, ...
    'TileSpacing', 'compact', 'Padding', 'compact');
title(layout2, '六传感器关联贡献与在线处理时效', ...
    'FontSize', 15, 'FontWeight', 'bold');

sensorNames = {'雷达', '光电/红外', 'ESM', 'IFF', 'TCAS', 'ADS-B'};
axSensor = nexttile(layout2, 1);
plot_sensor_counts(axSensor, result.fusion_online, sensorNames);
axRate = nexttile(layout2, 2);
plot_sensor_rates(axRate, result.fusion_online, sensorNames);
axRuntime = nexttile(layout2, 3);
plot_runtime(axRuntime, result.fusion_online, timeSecond, simConfig.dt);
axCumulative = nexttile(layout2, 4);
plot_cumulative_association(axCumulative, ...
    result.fusion_frame_info_history, timeSecond, sensorNames);
end

function plot_tracks_3d(ax, truthEnu, targetIds, fusedEnu, trackIds)
hold(ax, 'on');
grid(ax, 'on');
truthColors = lines(max(numel(targetIds), 1));
for index = 1:numel(targetIds)
    enu = truthEnu{index};
    plot3(ax, enu(1, :), enu(2, :), enu(3, :), '--', ...
        'Color', blend_with_white(truthColors(index, :), 0.40), ...
        'LineWidth', 1.2, 'DisplayName', sprintf('真值 T%d', targetIds(index)));
end
trackColors = track_colors(numel(trackIds));
for index = 1:numel(trackIds)
    enu = fusedEnu{index};
    valid = all(isfinite(enu), 1);
    plot3(ax, enu(1, :), enu(2, :), enu(3, :), '-', ...
        'Color', trackColors(index, :), 'LineWidth', 2.8, ...
        'DisplayName', sprintf('关联航迹 T%d', trackIds(index)));
    last = find(valid, 1, 'last');
    if ~isempty(last)
        plot3(ax, enu(1, last), enu(2, last), enu(3, last), 'd', ...
            'MarkerSize', 8, 'MarkerFaceColor', [1.0, 0.72, 0.05], ...
            'MarkerEdgeColor', trackColors(index, :), ...
            'HandleVisibility', 'off');
    end
end
xlabel(ax, '东向 E / m');
ylabel(ax, '北向 N / m');
zlabel(ax, '高度 U / m');
title(ax, '三维真值与确认关联航迹');
view(ax, 35, 25);
axis(ax, 'tight');
legend(ax, 'Location', 'bestoutside', 'FontSize', 8);
end

function plot_tracks_top(ax, truthEnu, targetIds, fusedEnu, trackIds)
hold(ax, 'on');
grid(ax, 'on');
truthColors = lines(max(numel(targetIds), 1));
for index = 1:numel(targetIds)
    enu = truthEnu{index};
    plot(ax, enu(1, :), enu(2, :), '--', ...
        'Color', blend_with_white(truthColors(index, :), 0.40), ...
        'LineWidth', 1.2, 'HandleVisibility', 'off');
end
trackColors = track_colors(numel(trackIds));
for index = 1:numel(trackIds)
    enu = fusedEnu{index};
    valid = all(isfinite(enu), 1);
    plot(ax, enu(1, :), enu(2, :), '-', ...
        'Color', trackColors(index, :), 'LineWidth', 2.8, ...
        'DisplayName', sprintf('关联航迹 T%d', trackIds(index)));
    last = find(valid, 1, 'last');
    if ~isempty(last)
        plot(ax, enu(1, last), enu(2, last), 'd', ...
            'MarkerSize', 8, 'MarkerFaceColor', [1.0, 0.72, 0.05], ...
            'MarkerEdgeColor', trackColors(index, :), ...
            'HandleVisibility', 'off');
        text(ax, enu(1, last), enu(2, last), ...
            sprintf('  T%d', trackIds(index)), 'Color', trackColors(index, :), ...
            'FontWeight', 'bold', 'FontSize', 8);
    end
end
xlabel(ax, '东向 E / m');
ylabel(ax, '北向 N / m');
title(ax, '俯视确认关联航迹');
axis(ax, 'equal');
axis(ax, 'tight');
legend(ax, 'Location', 'best', 'FontSize', 8);
end

function plot_error_history(ax, metrics, timeSecond)
positionRms = frame_rms(metrics.positionError);
velocityRms = frame_rms(metrics.velocityError);
yyaxis(ax, 'left');
plot(ax, timeSecond(1:numel(positionRms)), positionRms, ...
    'LineWidth', 1.8, 'Color', [0.80, 0.20, 0.15]);
ylabel(ax, '位置RMSE / m');
yyaxis(ax, 'right');
plot(ax, timeSecond(1:numel(velocityRms)), velocityRms, ...
    'LineWidth', 1.6, 'Color', [0.10, 0.40, 0.75]);
ylabel(ax, '速度RMSE / (m/s)');
xlabel(ax, '时间 / s');
title(ax, '逐帧融合误差');
grid(ax, 'on');
end

function plot_track_count(ax, onlineResult, timeSecond)
hold(ax, 'on');
n = min(numel(timeSecond), numel(onlineResult.trackCount));
plot(ax, timeSecond(1:n), onlineResult.trackCount(1:n), ...
    'Color', [0.55, 0.55, 0.55], 'LineWidth', 1.2, ...
    'DisplayName', '全部航迹');
plot(ax, timeSecond(1:n), onlineResult.confirmedTrackCount(1:n), ...
    'Color', [0.20, 0.55, 0.25], 'LineWidth', 2.0, ...
    'DisplayName', '确认航迹');
xlabel(ax, '时间 / s');
ylabel(ax, '航迹数');
title(ax, '航迹建立与确认过程');
grid(ax, 'on');
legend(ax, 'Location', 'best');
end

function plot_sensor_counts(ax, onlineResult, sensorNames)
data = [onlineResult.convertedCountBySensor(:), ...
    onlineResult.associationCountBySensor(:), ...
    onlineResult.missCountBySensor(:)];
bar(ax, data, 'grouped');
set(ax, 'XTick', 1:numel(sensorNames), 'XTickLabel', sensorNames);
ylabel(ax, '量测数');
title(ax, '六传感器量测转换与关联结果');
legend(ax, {'转换', '已关联', '未关联'}, 'Location', 'best');
grid(ax, 'on');
end

function plot_sensor_rates(ax, onlineResult, sensorNames)
converted = onlineResult.convertedCountBySensor;
rate = 100 * onlineResult.associationCountBySensor ./ max(converted, 1);
bar(ax, rate, 0.65, 'FaceColor', [0.18, 0.55, 0.68]);
set(ax, 'XTick', 1:numel(sensorNames), 'XTickLabel', sensorNames);
ylim(ax, [0, 105]);
ylabel(ax, '关联率 / %');
title(ax, '各传感器关联贡献率');
grid(ax, 'on');
for index = 1:numel(rate)
    text(ax, index, rate(index) + 2, sprintf('%.1f%%', rate(index)), ...
        'HorizontalAlignment', 'center', 'FontSize', 8);
end
end

function plot_runtime(ax, onlineResult, timeSecond, dt)
runtimeMs = 1e3 * onlineResult.frameRuntimeSecond;
n = min(numel(timeSecond), numel(runtimeMs));
plot(ax, timeSecond(1:n), runtimeMs(1:n), ...
    'Color', [0.45, 0.10, 0.60], 'LineWidth', 1.2);
hold(ax, 'on');
yline(ax, 1e3 * dt, '--', '仿真步长', ...
    'Color', [0.80, 0.20, 0.15], 'LineWidth', 1.4);
xlabel(ax, '时间 / s');
ylabel(ax, '单帧处理时间 / ms');
title(ax, sprintf('在线处理时延：平均 %.1f ms，P95 %.1f ms', ...
    1e3 * onlineResult.meanFrameRuntimeSecond, ...
    1e3 * onlineResult.p95FrameRuntimeSecond));
grid(ax, 'on');
end

function plot_cumulative_association(ax, frameInfoHistory, ...
    timeSecond, sensorNames)
frameNumber = numel(frameInfoHistory);
association = zeros(frameNumber, numel(sensorNames));
for frameIndex = 1:frameNumber
    info = frameInfoHistory{frameIndex};
    if ~isempty(info)
        association(frameIndex, :) = info.associationCountBySensor;
    end
end
plot(ax, timeSecond(1:frameNumber), cumsum(association, 1), ...
    'LineWidth', 1.6);
xlabel(ax, '时间 / s');
ylabel(ax, '累计已关联量测数');
title(ax, '六传感器累计关联贡献');
grid(ax, 'on');
legend(ax, sensorNames, 'Location', 'best', 'FontSize', 8);
end

function [truthEnu, targetIds] = build_truth_enu(groundTruth, ...
    refLlaDeg, frameNumber)
rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);
targetNumber = groundTruth.n_targets;
truthEnu = cell(targetNumber, 1);
targetIds = zeros(1, targetNumber);
for targetIndex = 1:targetNumber
    n = min(frameNumber, ...
        size(groundTruth.target_traj(targetIndex).pos_ecef, 2));
    truthEnu{targetIndex} = rotation * ...
        (groundTruth.target_traj(targetIndex).pos_ecef(:, 1:n) - refEcef(:));
    targetIds(targetIndex) = groundTruth.target_info(targetIndex).id;
end
end

function [trackIds, fusedEnu] = build_confirmed_tracks_enu( ...
    trackHistory, refLlaDeg)
trackIds = zeros(1, 0);
for frameIndex = 1:numel(trackHistory)
    tracks = trackHistory{frameIndex};
    if isempty(tracks), continue; end
    confirmed = strcmp({tracks.status}, 'confirmed');
    trackIds = [trackIds, [tracks(confirmed).id]]; %#ok<AGROW>
end
trackIds = unique(trackIds);
fusedEnu = cell(numel(trackIds), 1);
for index = 1:numel(trackIds)
    fusedEnu{index} = nan(3, numel(trackHistory));
end
rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);
for frameIndex = 1:numel(trackHistory)
    tracks = trackHistory{frameIndex};
    for trackIndex = 1:numel(tracks)
        outputIndex = find(trackIds == tracks(trackIndex).id, 1);
        if isempty(outputIndex), continue; end
        fusedEnu{outputIndex}(:, frameIndex) = rotation * ...
            (tracks(trackIndex).pos_ecef(:) - refEcef(:));
    end
end
end

function value = frame_rms(errorMatrix)
if isempty(errorMatrix)
    value = nan(1, 0);
    return;
end
value = nan(1, size(errorMatrix, 2));
for frameIndex = 1:size(errorMatrix, 2)
    frameError = errorMatrix(:, frameIndex);
    frameError = frameError(isfinite(frameError));
    if ~isempty(frameError)
        value(frameIndex) = sqrt(mean(frameError.^2));
    end
end
end

function colors = track_colors(number)
base = [0.45, 0.00, 0.62; 0.00, 0.45, 0.65; ...
    0.85, 0.33, 0.10; 0.25, 0.58, 0.20; ...
    0.64, 0.08, 0.18; 0.20, 0.20, 0.20];
if number == 0
    colors = zeros(0, 3);
    return;
end
colors = base(mod(0:number - 1, size(base, 1)) + 1, :);
end

function color = blend_with_white(color, amount)
color = color * (1 - amount) + amount;
end
