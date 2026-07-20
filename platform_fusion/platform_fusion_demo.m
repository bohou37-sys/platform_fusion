clearvars -except drawFigure simResultsPath maxFrame animateTracks ...
    drawStaticTrackFigure drawErrorFigure animationStep animationPause ...
    verticalExaggeration processingPeriodSecond drawAssociationFigure ...
    drawLocalSensorTrackFigure saveAnimationGif animationGifPath ...
    animationGifDelay associationMethod updateMethod;
clc;
close all;

% fusion 融合流程：
% 读取 track-master 导出的 sim_results.mat；
% 六类传感器原始量测直接进入融合中心；
% 融合中心使用 MDA 航迹关联；
% 融合中心使用信息加权融合。

if exist('drawFigure', 'var') == 0
    drawFigure = 1;
end
if exist('animateTracks', 'var') == 0
    animateTracks = 0;
end
if exist('drawStaticTrackFigure', 'var') == 0
    drawStaticTrackFigure = 1;
end
if exist('drawErrorFigure', 'var') == 0
    drawErrorFigure = 1;
end
if exist('drawAssociationFigure', 'var') == 0
    drawAssociationFigure = 1;
end
if exist('drawLocalSensorTrackFigure', 'var') == 0
    drawLocalSensorTrackFigure = 0;
end
if exist('animationStep', 'var') == 0
    animationStep = [];
end
if exist('animationPause', 'var') == 0
    animationPause = 0.01;
end
if exist('saveAnimationGif', 'var') == 0
    saveAnimationGif = 0;
end
if exist('animationGifPath', 'var') == 0 || isempty(animationGifPath)
    animationGifPath = fullfile(fileparts(mfilename('fullpath')), ...
        'figure1_track_animation.gif');
end
if exist('animationGifDelay', 'var') == 0 || isempty(animationGifDelay)
    animationGifDelay = 0.04;
end
if exist('verticalExaggeration', 'var') == 0
    verticalExaggeration = 6;
end
if exist('simResultsPath', 'var') == 0 || isempty(simResultsPath)
    simResultsPath = fullfile(fileparts(mfilename('fullpath')), ...
        'sim_results.mat');
end
if exist('processingPeriodSecond', 'var') == 0 || ...
        isempty(processingPeriodSecond)
    processingPeriodSecond = 0;
end
if exist('associationMethod', 'var') == 0 || isempty(associationMethod)
    associationMethod = 4;
end
if exist('updateMethod', 'var') == 0 || isempty(updateMethod)
    updateMethod = 2;
end

opts = struct();
opts.processingMode = 'measurement_to_track';
opts.associationMethod = associationMethod;
opts.updateMethod = updateMethod;
opts.includeGroundRadar = false;
opts.storeHistory = drawFigure == 1;
opts.processingPeriodSecond = processingPeriodSecond;
if exist('maxFrame', 'var') ~= 0 && ~isempty(maxFrame)
    opts.maxFrame = maxFrame;
end

result = run_track_master_data(simResultsPath, opts);

correctRate = result.correctAssociationCount / max(result.trueDetectionCount, 1);
falseRate = result.wrongAssociationCount / max(result.estimatedAssociationCount, 1);
missRate = result.missAssociationCount / max(result.trueDetectionCount, 1);

fprintf('\n========================================================\n');
fprintf('fusion input file: %s\n', simResultsPath);
fprintf('input level: track-master native measurements -> system tracks\n');
fprintf('processing period=%.3f s, processed frames=%d/%d\n', ...
    processingPeriodSecond, result.frameCount, result.rawFrameCount);
fprintf('association: MDA in native measurement space; update: batch EKF\n');
fprintf('targets=%d, frames=%d, sensors=%d\n', ...
    result.targetNumber, result.frameCount, numel(result.sensorConfig.name));
fprintf('converted measurements=%d, skipped=%d, associated measurements=%d\n', ...
    result.convertedMeasurementCount, result.skippedMeasurementCount, ...
    sum(result.measurementAssociationCount));
fprintf('final tracks=%d, confirmed=%d\n', ...
    numel(result.fusionTrackBank), result.confirmedTrackCount(end));
fprintf('association correct=%.2f %%, false=%.2f %%, miss=%.2f %%\n', ...
    100 * correctRate, 100 * falseRate, 100 * missRate);
fprintf('position RMSE=%.2f m, velocity RMSE=%.2f m/s, coverage=%.2f %%\n', ...
    result.positionRMSE, result.velocityRMSE, ...
    100 * result.trackCoverageRate);
fprintf('ID switches=%d, mean frame runtime=%.5f s\n', ...
    result.idSwitchCount, result.meanFrameRuntimeSecond);
print_target_error_summary(result);
fprintf('========================================================\n\n');

if drawFigure == 1
    frameNumber = result.frameCount;
    if isfield(result, 'trackMasterConfig') && ...
            isfield(result.trackMasterConfig, 'dt')
        dt = result.trackMasterConfig.dt;
    else
        dt = 0.1;
    end
    if isfield(result, 'timeAxisSecond') && ...
            numel(result.timeAxisSecond) == frameNumber
        timeAxis = result.timeAxisSecond;
    else
        timeAxis = (0:frameNumber - 1) * dt;
    end
    colorMap = lines(result.targetNumber);
    [truthPlotPosition, fusedPlotPosition, ownshipPlotPosition] = ...
        build_fixed_enu_plot_positions(result);
    [truthPlotPosition, fusedPlotPosition, ownshipPlotPosition] = ...
        scale_plot_z_coordinate(truthPlotPosition, fusedPlotPosition, ...
        ownshipPlotPosition, verticalExaggeration);

    if animateTracks == 1
        animate_fixed_enu_tracks(result, truthPlotPosition, ...
            fusedPlotPosition, ownshipPlotPosition, timeAxis, colorMap, ...
            animationStep, animationPause, verticalExaggeration, ...
            saveAnimationGif, animationGifPath, animationGifDelay);
    end
    if drawStaticTrackFigure == 1
        plot_fixed_enu_tracks(result, truthPlotPosition, ...
            fusedPlotPosition, ownshipPlotPosition, colorMap, ...
            verticalExaggeration);
    end
    if drawLocalSensorTrackFigure == 1
        plot_local_sensor_tracks(result, truthPlotPosition, ...
            fusedPlotPosition, ownshipPlotPosition, colorMap, ...
            verticalExaggeration);
    end
    if drawErrorFigure == 1
        plot_3d_position_error(result, timeAxis, colorMap);
    end
    if drawAssociationFigure == 1
        plot_total_association_bar(result);
        plot_frame_association_summary(result, timeAxis);
    end
end

function print_target_error_summary(result)
fprintf('per-target filtered-track position error:\n');
fprintf('target   validFrames   posRMSE(m)   posMean(m)   posMax(m)\n');
for targetIndex = 1:result.targetNumber
    errorState = squeeze(result.fusedState(:, targetIndex, :) - ...
        result.truthState(:, targetIndex, :));
    positionError = sqrt(sum(errorState(1:3, :).^2, 1));
    validMask = ~isnan(positionError);
    if ~any(validMask)
        fprintf('%6d %12d %11s %11s %10s\n', ...
            targetIndex, 0, 'NaN', 'NaN', 'NaN');
        continue;
    end
    validError = positionError(validMask);
    fprintf('%6d %12d %11.2f %11.2f %10.2f\n', ...
        targetIndex, sum(validMask), sqrt(mean(validError.^2)), ...
        mean(validError), max(validError));
end
end

function plot_3d_position_error(result, timeAxis, colorMap)
positionError = result.fusedState(1:3, :, :) - result.truthState(1:3, :, :);
positionNormError = squeeze(sqrt(sum(positionError.^2, 1)));
if result.targetNumber == 1
    positionNormError = positionNormError(:)';
end

figure('Name', 'fusion 3D filtered-track position error');
hold on;
grid on;
for targetIndex = 1:result.targetNumber
    color = colorMap(targetIndex, :);
    errorSeries = squeeze(positionNormError(targetIndex, :));
    plot(timeAxis, errorSeries, 'Color', color, 'LineWidth', 1.2);
end
xlabel('Time / s');
ylabel('3D position error / m');
title('fusion 3D filtered-track position error');
legendText = arrayfun(@(index) sprintf('Target %d', index), ...
    1:result.targetNumber, 'UniformOutput', false);
legend(legendText, 'Location', 'bestoutside');
end

function plot_total_association_bar(result)
correctPercent = 100 * result.correctAssociationCount / ...
    max(result.trueDetectionCount, 1);
wrongPercent = 100 * result.wrongAssociationCount / ...
    max(result.estimatedAssociationCount, 1);
missPercent = 100 * result.missAssociationCount / ...
    max(result.trueDetectionCount, 1);

figure('Name', '总关联正确率柱形图', 'Color', 'w');
barValue = [correctPercent, wrongPercent, missPercent];
barHandle = bar(barValue, 0.55);
barHandle.FaceColor = 'flat';
barHandle.CData = [0.20, 0.65, 0.25; ...
                   0.85, 0.20, 0.20; ...
                   0.20, 0.20, 0.20];
grid on;
ylim([0, 105]);
ylabel('百分比 / %');
set(gca, 'XTickLabel', {'正确关联率', '错误关联率', '漏关联率'});
title('关联方案1：原始量测关联到系统航迹的总关联情况');

for index = 1:numel(barValue)
    text(index, barValue(index) + 2, sprintf('%.2f%%', barValue(index)), ...
        'HorizontalAlignment', 'center', 'FontWeight', 'bold');
end

formulaText = sprintf(['正确关联率 = 正确关联次数 / ', ...
    '有真值编号的原始量测报告总数 = %d / %d'], ...
    result.correctAssociationCount, result.trueDetectionCount);
xlabel(formulaText);
end

function plot_frame_association_summary(result, timeAxis)
if ~isfield(result, 'associationFrameSummary') || ...
        isempty(result.associationFrameSummary)
    return;
end
summary = result.associationFrameSummary;

figure('Name', '逐帧关联情况', 'Color', 'w');
subplot(2, 1, 1);
plot(timeAxis, summary.correctCount, 'g-', 'LineWidth', 1.2);
hold on;
plot(timeAxis, summary.wrongCount, 'r-', 'LineWidth', 1.2);
plot(timeAxis, summary.missCount, 'k-', 'LineWidth', 1.2);
plot(timeAxis, summary.assignedCount, 'b--', 'LineWidth', 1.0);
grid on;
xlabel('时间 / s');
ylabel('数量');
title('关联方案2：每帧原始量测关联情况');
legend({'正确关联', '错误关联', '漏关联', '已分配'}, ...
    'Location', 'best');

subplot(2, 1, 2);
plot(timeAxis, summary.correctPercent, 'g-', 'LineWidth', 1.2);
hold on;
plot(timeAxis, summary.wrongPercent, 'r-', 'LineWidth', 1.2);
plot(timeAxis, summary.missPercent, 'k-', 'LineWidth', 1.2);
plot(timeAxis, summary.cumulativeCorrectPercent, ...
    'b--', 'LineWidth', 1.2);
grid on;
xlabel('时间 / s');
ylabel('百分比 / %');
title('每帧百分比与累计正确率');
ylim([0, 105]);
legend({'每帧正确率', '每帧错误率', '每帧漏关联率', ...
    '累计正确率'}, 'Location', 'best');
end

function animate_fixed_enu_tracks(result, truthPosition, fusedPosition, ...
    ownshipPosition, timeAxis, colorMap, animationStep, animationPause, ...
    verticalExaggeration, saveAnimationGif, animationGifPath, ...
    animationGifDelay)
frameNumber = result.frameCount;
if isempty(animationStep)
    animationStep = max(1, ceil(frameNumber / 300));
end
animationStep = max(1, round(animationStep));
frameList = unique([1:animationStep:frameNumber, frameNumber]);

[fig, ax, truthLine, fusedLine, truthHead, fusedHead, ownshipLine, ...
    ownshipHead] = initialize_track_figure(result, truthPosition, ...
    fusedPosition, ownshipPosition, colorMap, true);
if saveAnimationGif == 1 && exist(animationGifPath, 'file') == 2
    delete(animationGifPath);
end

for framePosition = 1:numel(frameList)
    frameIndex = frameList(framePosition);
    if ~ishandle(fig)
        break;
    end
    frameRange = 1:frameIndex;
    update_ownship_plot(ownshipLine, ownshipHead, ownshipPosition, ...
        frameRange, frameIndex);
    for targetIndex = 1:result.targetNumber
        update_target_plot(truthLine(targetIndex), truthHead(targetIndex), ...
            truthPosition, targetIndex, frameRange, frameIndex);
        update_target_plot(fusedLine(targetIndex), fusedHead(targetIndex), ...
            fusedPosition, targetIndex, frameRange, frameIndex);
    end
    title(ax, sprintf(['fusion fixed ENU animation, Z x%.1f, ', ...
        'truth solid, fused dashed, t=%.1f/%.1f s [%d/%d]'], ...
        verticalExaggeration, timeAxis(frameIndex), ...
        timeAxis(end), frameIndex, frameNumber));
    drawnow;
    if saveAnimationGif == 1
        capturedFrame = getframe(fig);
        [indexedImage, colorMapGif] = rgb2ind(frame2im(capturedFrame), 256);
        if framePosition == 1
            imwrite(indexedImage, colorMapGif, animationGifPath, 'gif', ...
                'LoopCount', inf, 'DelayTime', animationGifDelay);
        else
            imwrite(indexedImage, colorMapGif, animationGifPath, 'gif', ...
                'WriteMode', 'append', 'DelayTime', animationGifDelay);
        end
    end
    if animationPause > 0
        pause(animationPause);
    end
end
if saveAnimationGif == 1
    fprintf('saved animation GIF: %s\n', animationGifPath);
end
end

function plot_fixed_enu_tracks(result, truthPosition, fusedPosition, ...
    ownshipPosition, colorMap, verticalExaggeration)
[~, ax, truthLine, fusedLine, truthHead, fusedHead, ownshipLine, ...
    ownshipHead] = initialize_track_figure(result, truthPosition, ...
    fusedPosition, ownshipPosition, colorMap, false);
frameRange = 1:result.frameCount;
update_ownship_plot(ownshipLine, ownshipHead, ownshipPosition, ...
    frameRange, result.frameCount);
for targetIndex = 1:result.targetNumber
    update_target_plot(truthLine(targetIndex), truthHead(targetIndex), ...
        truthPosition, targetIndex, frameRange, result.frameCount);
    update_target_plot(fusedLine(targetIndex), fusedHead(targetIndex), ...
        fusedPosition, targetIndex, frameRange, result.frameCount);
end
title(ax, sprintf(['fusion fixed ENU 3D tracks, Z x%.1f: ', ...
    'truth solid, fused dashed'], verticalExaggeration));
end

function plot_local_sensor_tracks(result, truthPosition, fusedPosition, ...
    ownshipPosition, colorMap, verticalExaggeration)
% 只画能独立形成完整局部航迹的三个传感器：雷达、TCAS、ADS-B。
% 真值编号只用于画图分颜色和统计误差，不参与融合中心关联。
sensorIdList = [1, 5, 6];
sensorIdList = sensorIdList(sensorIdList <= numel(result.sensorConfig.name));
sensorCount = numel(sensorIdList);
if sensorCount == 0
    return;
end

[truthForError, ~, ~] = build_fixed_enu_plot_positions(result);
localPosition = build_local_sensor_plot_positions(result, sensorIdList);
localPositionForPlot = scale_local_plot_z_coordinate(localPosition, ...
    verticalExaggeration);

fig = figure('Name', '三类可成航传感器局部航迹对比', 'Color', 'w');
for sensorPlotIndex = 1:sensorCount
    sensorId = sensorIdList(sensorPlotIndex);
    ax = subplot(1, sensorCount, sensorPlotIndex, 'Parent', fig);
    hold(ax, 'on');
    grid(ax, 'on');
    axis(ax, 'normal');
    pbaspect(ax, [1, 1, 0.65]);
    view(ax, 3);
    rotate3d(fig, 'on');
    xlabel(ax, 'East / km');
    ylabel(ax, 'North / km');
    zlabel(ax, sprintf('Up / m (Z x%.1f)', verticalExaggeration));

    sensorLocalPosition = localPositionForPlot(:, :, sensorPlotIndex, :);
    [xLimit, yLimit, zLimit] = fixed_enu_axis_limits_with_local( ...
        truthPosition, fusedPosition, ownshipPosition, sensorLocalPosition);
    xlim(ax, xLimit);
    ylim(ax, yLimit);
    zlim(ax, zLimit);

    legendHandle = gobjects(1, 4);
    for targetIndex = 1:result.targetNumber
        color = colorMap(targetIndex, :);
        truthTarget = squeeze(truthPosition(:, targetIndex, :));
        fusedTarget = squeeze(fusedPosition(:, targetIndex, :));
        localTarget = squeeze(sensorLocalPosition(:, targetIndex, :));
        if isvector(localTarget)
            localTarget = localTarget(:);
        end

        truthHandle = plot3(ax, truthTarget(1, :) / 1000, ...
            truthTarget(2, :) / 1000, truthTarget(3, :), '-', ...
            'Color', color, 'LineWidth', 1.0);
        fusedHandle = plot3(ax, fusedTarget(1, :) / 1000, ...
            fusedTarget(2, :) / 1000, fusedTarget(3, :), '--', ...
            'Color', color, 'LineWidth', 1.0);
        localHandle = plot3(ax, localTarget(1, :) / 1000, ...
            localTarget(2, :) / 1000, localTarget(3, :), ':', ...
            'Color', color, 'LineWidth', 1.4, 'Marker', '.', ...
            'MarkerSize', 6);

        if targetIndex == 1
            legendHandle(1) = truthHandle;
            legendHandle(2) = fusedHandle;
            legendHandle(3) = localHandle;
        end
    end

    if ~isempty(ownshipPosition)
        ownshipHandle = plot3(ax, ownshipPosition(1, :) / 1000, ...
            ownshipPosition(2, :) / 1000, ownshipPosition(3, :), ...
            'k:', 'LineWidth', 1.0);
        plot3(ax, ownshipPosition(1, end) / 1000, ...
            ownshipPosition(2, end) / 1000, ownshipPosition(3, end), ...
            'kp', 'MarkerFaceColor', 'k', 'MarkerSize', 8);
        legendHandle(4) = ownshipHandle;
    end

    [localRmse, validPointCount] = local_sensor_position_rmse( ...
        localPosition(:, :, sensorPlotIndex, :), truthForError);
    title(ax, sprintf('%s 局部航迹：RMSE %.1f m，有效点 %d', ...
        result.sensorConfig.name{sensorId}, localRmse, validPointCount));

    if sensorPlotIndex == 1
        validLegend = isgraphics(legendHandle);
        legendText = {'真值', '融合航迹', '本传感器局部航迹', '本机'};
        legend(ax, legendHandle(validLegend), legendText(validLegend), ...
            'Location', 'best');
    end
end
sgtitle(fig, sprintf(['雷达 / TCAS / ADS-B 局部航迹与融合航迹对比', ...
    '（Z 坐标绘图放大 %.1f 倍）'], verticalExaggeration));
end

function [fig, ax, truthLine, fusedLine, truthHead, fusedHead, ...
    ownshipLine, ownshipHead] = initialize_track_figure(result, ...
    truthPosition, fusedPosition, ownshipPosition, colorMap, isAnimation)
if isAnimation
    figureName = 'fusion fixed ENU animated tracks';
else
    figureName = 'fusion fixed ENU truth and fused tracks';
end
fig = figure('Name', figureName);
ax = axes('Parent', fig);
hold(ax, 'on');
grid(ax, 'on');
axis(ax, 'normal');
pbaspect(ax, [1, 1, 0.65]);
view(ax, 3);
rotate3d(fig, 'on');
xlabel(ax, 'East / km');
ylabel(ax, 'North / km');
zlabel(ax, 'Scaled Up / m');
[xLimit, yLimit, zLimit] = fixed_enu_axis_limits( ...
    truthPosition, fusedPosition, ownshipPosition);
xlim(ax, xLimit);
ylim(ax, yLimit);
zlim(ax, zLimit);

ownshipLine = gobjects(1, 1);
ownshipHead = gobjects(1, 1);
if ~isempty(ownshipPosition)
    ownshipLine = plot3(ax, nan, nan, nan, 'k:', 'LineWidth', 1.0);
    ownshipHead = plot3(ax, nan, nan, nan, 'kp', ...
        'MarkerFaceColor', 'k', 'MarkerSize', 8);
end

truthLine = gobjects(1, result.targetNumber);
fusedLine = gobjects(1, result.targetNumber);
truthHead = gobjects(1, result.targetNumber);
fusedHead = gobjects(1, result.targetNumber);
for targetIndex = 1:result.targetNumber
    color = colorMap(targetIndex, :);
    truthLine(targetIndex) = plot3(ax, nan, nan, nan, '-', ...
        'Color', color, 'LineWidth', 1.2);
    fusedLine(targetIndex) = plot3(ax, nan, nan, nan, '--', ...
        'Color', color, 'LineWidth', 1.0);
    truthHead(targetIndex) = plot3(ax, nan, nan, nan, 'o', ...
        'Color', color, 'MarkerFaceColor', color, 'MarkerSize', 5);
    fusedHead(targetIndex) = plot3(ax, nan, nan, nan, 's', ...
        'Color', color, 'MarkerFaceColor', 'none', 'MarkerSize', 5);
end
end

function update_ownship_plot(ownshipLine, ownshipHead, ownshipPosition, ...
    frameRange, frameIndex)
if isempty(ownshipPosition) || ~isgraphics(ownshipLine)
    return;
end
set(ownshipLine, 'XData', ownshipPosition(1, frameRange) / 1000, ...
    'YData', ownshipPosition(2, frameRange) / 1000, ...
    'ZData', ownshipPosition(3, frameRange));
set(ownshipHead, 'XData', ownshipPosition(1, frameIndex) / 1000, ...
    'YData', ownshipPosition(2, frameIndex) / 1000, ...
    'ZData', ownshipPosition(3, frameIndex));
end

function update_target_plot(lineHandle, headHandle, position, targetIndex, ...
    frameRange, frameIndex)
targetPosition = squeeze(position(:, targetIndex, frameRange));
if isvector(targetPosition)
    targetPosition = targetPosition(:);
end
set(lineHandle, 'XData', targetPosition(1, :) / 1000, ...
    'YData', targetPosition(2, :) / 1000, ...
    'ZData', targetPosition(3, :));
currentPosition = squeeze(position(:, targetIndex, frameIndex));
if all(isfinite(currentPosition))
    set(headHandle, 'XData', currentPosition(1) / 1000, ...
        'YData', currentPosition(2) / 1000, ...
        'ZData', currentPosition(3));
else
    set(headHandle, 'XData', nan, 'YData', nan, 'ZData', nan);
end
end

function [xLimit, yLimit, zLimit] = fixed_enu_axis_limits( ...
    truthPosition, fusedPosition, ownshipPosition)
east = [reshape(truthPosition(1, :, :), 1, []), ...
    reshape(fusedPosition(1, :, :), 1, [])] / 1000;
north = [reshape(truthPosition(2, :, :), 1, []), ...
    reshape(fusedPosition(2, :, :), 1, [])] / 1000;
up = [reshape(truthPosition(3, :, :), 1, []), ...
    reshape(fusedPosition(3, :, :), 1, [])];
if ~isempty(ownshipPosition)
    east = [east, ownshipPosition(1, :) / 1000];
    north = [north, ownshipPosition(2, :) / 1000];
    up = [up, ownshipPosition(3, :)];
end
xLimit = padded_limit(east);
yLimit = padded_limit(north);
zLimit = padded_limit(up);
end

function [xLimit, yLimit, zLimit] = fixed_enu_axis_limits_with_local( ...
    truthPosition, fusedPosition, ownshipPosition, localPosition)
east = [reshape(truthPosition(1, :, :), 1, []), ...
    reshape(fusedPosition(1, :, :), 1, []), ...
    reshape(localPosition(1, :, :, :), 1, [])] / 1000;
north = [reshape(truthPosition(2, :, :), 1, []), ...
    reshape(fusedPosition(2, :, :), 1, []), ...
    reshape(localPosition(2, :, :, :), 1, [])] / 1000;
up = [reshape(truthPosition(3, :, :), 1, []), ...
    reshape(fusedPosition(3, :, :), 1, []), ...
    reshape(localPosition(3, :, :, :), 1, [])];
if ~isempty(ownshipPosition)
    east = [east, ownshipPosition(1, :) / 1000];
    north = [north, ownshipPosition(2, :) / 1000];
    up = [up, ownshipPosition(3, :)];
end
xLimit = padded_limit(east);
yLimit = padded_limit(north);
zLimit = padded_limit(up);
end

function localPosition = build_local_sensor_plot_positions( ...
    result, sensorIdList)
frameNumber = result.frameCount;
targetNumber = result.targetNumber;
sensorCount = numel(sensorIdList);
localPosition = nan(3, targetNumber, sensorCount, frameNumber);
bestTrace = inf(targetNumber, sensorCount, frameNumber);

if ~isfield(result, 'localTrackHistory') || isempty(result.localTrackHistory)
    return;
end

for frameIndex = 1:frameNumber
    if frameIndex > numel(result.localTrackHistory) || ...
            isempty(result.localTrackHistory{frameIndex})
        continue;
    end
    tracks = result.localTrackHistory{frameIndex};
    ownshipOffset = zeros(3, 1);
    if isfield(result, 'ownshipStateHistory') && ...
            numel(result.ownshipStateHistory) >= frameIndex
        ownshipOffset = ...
            result.ownshipStateHistory(frameIndex).positionEnu(:);
    end

    for trackIndex = 1:numel(tracks)
        track = tracks(trackIndex);
        if ~track.confirmed || ~track.kinematicCapable
            continue;
        end
        sensorPlotIndex = find(sensorIdList == track.sensorId, 1);
        if isempty(sensorPlotIndex)
            continue;
        end
        targetIndex = track.truthId;
        if targetIndex < 1 || targetIndex > targetNumber
            continue;
        end
        covarianceTrace = trace(track.covariance(1:3, 1:3));
        if covarianceTrace >= bestTrace(targetIndex, ...
                sensorPlotIndex, frameIndex)
            continue;
        end
        bestTrace(targetIndex, sensorPlotIndex, frameIndex) = ...
            covarianceTrace;
        localPosition(:, targetIndex, sensorPlotIndex, frameIndex) = ...
            track.state(1:3) + ownshipOffset;
    end
end
end

function [localRmse, validPointCount] = local_sensor_position_rmse( ...
    localPosition, truthPosition)
positionError = localPosition - reshape(truthPosition, ...
    size(truthPosition, 1), size(truthPosition, 2), 1, ...
    size(truthPosition, 3));
positionErrorNorm = squeeze(sqrt(sum(positionError.^2, 1)));
validMask = isfinite(positionErrorNorm);
validPointCount = sum(validMask(:));
if validPointCount == 0
    localRmse = NaN;
    return;
end
validError = positionErrorNorm(validMask);
localRmse = sqrt(mean(validError.^2));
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

function [truthPosition, fusedPosition, ownshipPosition] = ...
    scale_plot_z_coordinate(truthPosition, fusedPosition, ownshipPosition, ...
    zScale)
zScale = max(zScale, 1);
truthPosition(3, :, :) = truthPosition(3, :, :) * zScale;
fusedPosition(3, :, :) = fusedPosition(3, :, :) * zScale;
if ~isempty(ownshipPosition)
    ownshipPosition(3, :) = ownshipPosition(3, :) * zScale;
end
end

function localPosition = scale_local_plot_z_coordinate(localPosition, zScale)
zScale = max(zScale, 1);
localPosition(3, :, :, :) = localPosition(3, :, :, :) * zScale;
end

function [truthPosition, fusedPosition, ownshipPosition] = ...
    build_fixed_enu_plot_positions(result)
truthPosition = result.truthState(1:3, :, :);
fusedPosition = result.fusedState(1:3, :, :);
ownshipPosition = [];

if ~isfield(result, 'ownshipStateHistory') || ...
        numel(result.ownshipStateHistory) < result.frameCount
    return;
end

ownshipPosition = nan(3, result.frameCount);
for frameIndex = 1:result.frameCount
    ownshipPosition(:, frameIndex) = ...
        result.ownshipStateHistory(frameIndex).positionEnu(:);
    ownshipOffset = repmat(ownshipPosition(:, frameIndex), ...
        1, result.targetNumber);
    truthPosition(:, :, frameIndex) = ...
        truthPosition(:, :, frameIndex) + ownshipOffset;
    fusedPosition(:, :, frameIndex) = ...
        fusedPosition(:, :, frameIndex) + ownshipOffset;
end
end
