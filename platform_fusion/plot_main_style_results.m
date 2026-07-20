function figureHandles = plot_main_style_results(jointResult, options)
%PLOT_MAIN_STYLE_RESULTS 按原有风格绘制联合运行结果。

if nargin < 2 || isempty(options)
    options = struct();
end

drawStaticTrackFigure = option_value_local(options, ...
    'drawStaticTrackFigure', true);
drawErrorFigure = option_value_local(options, 'drawErrorFigure', true);
drawAssociationFigure = option_value_local(options, ...
    'drawAssociationFigure', true);
maximumFusedPlotStepDistance = option_value_local(options, ...
    'maximumFusedPlotStepDistance', 2e3);

if isfield(jointResult, 'truthState') && isfield(jointResult, 'fusedState')
    plotResult = jointResult;
else
    plotResult = build_online_plot_result(jointResult, options);
end

frameNumber = plotResult.frameCount;
if isfield(plotResult, 'timeAxisSecond') && ...
        numel(plotResult.timeAxisSecond) == frameNumber
    timeAxis = plotResult.timeAxisSecond;
else
    dt = option_value_local(plotResult.trackMasterConfig, 'dt', 0.1);
    timeAxis = (0:frameNumber - 1) * dt;
end

colorMap = lines(max(plotResult.targetNumber, 1));
[truthPosition, fusedPosition, ownshipPosition] = ...
    prepare_fixed_plot_positions(plotResult);

figureHandles = gobjects(1, 0);
if drawStaticTrackFigure
    figureHandles(end + 1) = plot_fixed_enu_tracks(plotResult, ...
        truthPosition, fusedPosition, ownshipPosition, colorMap, ...
        maximumFusedPlotStepDistance); %#ok<AGROW>
end
if drawErrorFigure
    figureHandles(end + 1) = plot_3d_position_error(plotResult, ...
        timeAxis, colorMap); %#ok<AGROW>
end
if drawAssociationFigure
    figureHandles(end + 1) = plot_total_association_bar(plotResult); %#ok<AGROW>
    associationFigure = plot_frame_association_summary(plotResult, timeAxis);
    if isgraphics(associationFigure)
        figureHandles(end + 1) = associationFigure; %#ok<AGROW>
    end
    falseTrackFigure = plot_false_track_summary(plotResult, timeAxis);
    if isgraphics(falseTrackFigure)
        figureHandles(end + 1) = falseTrackFigure; %#ok<AGROW>
    end
end
end

function fig = plot_fixed_enu_tracks(plotResult, truthPosition, ...
    fusedPosition, ownshipPosition, colorMap, maximumFusedPlotStepDistance)
fig = figure('Name', 'fusion fixed ENU truth and fused tracks', ...
    'Color', 'w');
ax = axes('Parent', fig);
hold(ax, 'on');
grid(ax, 'on');
axis(ax, 'normal');
view(ax, 30, 25);
rotate3d(fig, 'on');
xlabel(ax, 'East E / m');
ylabel(ax, 'North N / m');
zlabel(ax, 'Height U / m');
[xLimit, yLimit, zLimit] = fixed_enu_axis_limits( ...
    truthPosition, fusedPosition, ownshipPosition);
xlim(ax, xLimit);
ylim(ax, yLimit);
zlim(ax, zLimit);

legendHandles = gobjects(1, 0);
legendText = {};
if ~isempty(ownshipPosition)
    ownshipLine = plot3(ax, ownshipPosition(1, :), ...
        ownshipPosition(2, :), ownshipPosition(3, :), ...
        'k:', 'LineWidth', 1.0);
    plot3(ax, ownshipPosition(1, end), ...
        ownshipPosition(2, end), ownshipPosition(3, end), ...
        'kp', 'MarkerFaceColor', 'k', 'MarkerSize', 8, ...
        'HandleVisibility', 'off');
    legendHandles(end + 1) = ownshipLine; %#ok<AGROW>
    legendText{end + 1} = 'Ownship'; %#ok<AGROW>
end

for targetIndex = 1:plotResult.targetNumber
    color = colorMap(targetIndex, :);
    truthTarget = squeeze(truthPosition(:, targetIndex, :));
    fusedTarget = squeeze(fusedPosition(:, targetIndex, :));
    if isvector(truthTarget)
        truthTarget = truthTarget(:);
    end
    if isvector(fusedTarget)
        fusedTarget = fusedTarget(:);
    end
    fusedTrackId = zeros(1, size(fusedTarget, 2));
    if isfield(plotResult, 'fusedTrackId') && ...
            size(plotResult.fusedTrackId, 1) >= targetIndex
        candidateTrackId = plotResult.fusedTrackId(targetIndex, :);
        copyCount = min(numel(candidateTrackId), numel(fusedTrackId));
        fusedTrackId(1:copyCount) = candidateTrackId(1:copyCount);
    end
    fusedTargetForPlot = segment_fused_track_for_plot(fusedTarget, ...
        fusedTrackId, maximumFusedPlotStepDistance);

    truthLine = plot3(ax, truthTarget(1, :), ...
        truthTarget(2, :), truthTarget(3, :), '-', ...
        'Color', color, 'LineWidth', 1.2);
    fusedLine = plot3(ax, fusedTargetForPlot(1, :), ...
        fusedTargetForPlot(2, :), fusedTargetForPlot(3, :), '--', ...
        'Color', color, 'LineWidth', 1.0);
    lastTruth = find(all(isfinite(truthTarget), 1), 1, 'last');
    lastFused = find(all(isfinite(fusedTarget), 1), 1, 'last');
    if ~isempty(lastTruth)
        plot3(ax, truthTarget(1, lastTruth), ...
            truthTarget(2, lastTruth), truthTarget(3, lastTruth), ...
            'o', 'Color', color, 'MarkerFaceColor', color, ...
            'MarkerSize', 5, 'HandleVisibility', 'off');
    end
    if ~isempty(lastFused)
        plot3(ax, fusedTarget(1, lastFused), ...
            fusedTarget(2, lastFused), fusedTarget(3, lastFused), ...
            's', 'Color', color, 'MarkerFaceColor', 'none', ...
            'MarkerSize', 5, 'HandleVisibility', 'off');
    end
    legendHandles(end + 1:end + 2) = [truthLine, fusedLine]; %#ok<AGROW>
    legendText{end + 1} = sprintf('Target %d truth', targetIndex); %#ok<AGROW>
    legendText{end + 1} = sprintf('Target %d fused', targetIndex); %#ok<AGROW>
end

title(ax, 'fusion fixed ENU 3D tracks: truth solid, fused dashed');
if ~isempty(legendHandles)
    legend(ax, legendHandles, legendText, 'Location', 'bestoutside');
end
end

function segmentedTarget = segment_fused_track_for_plot(fusedTarget, ...
    fusedTrackId, maximumStepDistance)
%SEGMENT_FUSED_TRACK_FOR_PLOT 在显示层断开航迹换号和异常一步跳变。
% 不修改fusedState，因此不会改变覆盖率、RMSE或关联统计。
frameNumber = size(fusedTarget, 2);
if frameNumber <= 1
    segmentedTarget = fusedTarget;
    return;
end

fusedTrackId = reshape(fusedTrackId, 1, []);
if numel(fusedTrackId) < frameNumber
    fusedTrackId(end + 1:frameNumber) = 0;
end
maximumStepDistance = double(maximumStepDistance(1));
useStepGate = isfinite(maximumStepDistance) && maximumStepDistance > 0;

breakBefore = false(1, frameNumber);
for frameIndex = 2:frameNumber
    previousFinite = all(isfinite(fusedTarget(:, frameIndex - 1)));
    currentFinite = all(isfinite(fusedTarget(:, frameIndex)));
    if ~previousFinite || ~currentFinite
        continue;
    end
    previousTrackId = fusedTrackId(frameIndex - 1);
    currentTrackId = fusedTrackId(frameIndex);
    trackChanged = previousTrackId > 0 && currentTrackId > 0 && ...
        previousTrackId ~= currentTrackId;
    stepDistance = norm(fusedTarget(:, frameIndex) - ...
        fusedTarget(:, frameIndex - 1));
    if trackChanged || (useStepGate && stepDistance > maximumStepDistance)
        breakBefore(frameIndex) = true;
    end
end

extraBreakCount = sum(breakBefore);
segmentedTarget = nan(size(fusedTarget, 1), ...
    frameNumber + extraBreakCount);
outputIndex = 1;
for frameIndex = 1:frameNumber
    if breakBefore(frameIndex)
        outputIndex = outputIndex + 1;
    end
    segmentedTarget(:, outputIndex) = fusedTarget(:, frameIndex);
    outputIndex = outputIndex + 1;
end
end

function fig = plot_3d_position_error(plotResult, timeAxis, colorMap)
positionError = plotResult.fusedState(1:3, :, :) - ...
    plotResult.truthState(1:3, :, :);
positionNormError = squeeze(sqrt(sum(positionError.^2, 1)));
if plotResult.targetNumber == 1
    positionNormError = positionNormError(:)';
end

fig = figure('Name', 'fusion 3D filtered-track position error', ...
    'Color', 'w');
hold on;
grid on;
for targetIndex = 1:plotResult.targetNumber
    color = colorMap(targetIndex, :);
    errorSeries = squeeze(positionNormError(targetIndex, :));
    plot(timeAxis, errorSeries, 'Color', color, 'LineWidth', 1.2);
end
xlabel('Time / s');
ylabel('3D position error / m');
title('fusion 3D filtered-track position error');
legendText = arrayfun(@(index) sprintf('Target %d', index), ...
    1:plotResult.targetNumber, 'UniformOutput', false);
legend(legendText, 'Location', 'bestoutside');
end

function fig = plot_total_association_bar(plotResult)
correctPercent = 100 * plotResult.correctAssociationCount / ...
    max(plotResult.trueDetectionCount, 1);
wrongPercent = 100 * plotResult.wrongAssociationCount / ...
    max(plotResult.estimatedAssociationCount, 1);
missPercent = 100 * plotResult.missAssociationCount / ...
    max(plotResult.trueDetectionCount, 1);

fig = figure('Name', 'fusion total association summary', 'Color', 'w');
barValue = [correctPercent, wrongPercent, missPercent];
barHandle = bar(barValue, 0.55);
barHandle.FaceColor = 'flat';
barHandle.CData = [0.20, 0.65, 0.25; ...
                   0.85, 0.20, 0.20; ...
                   0.20, 0.20, 0.20];
grid on;
ylim([0, 105]);
ylabel('Percent / %');
set(gca, 'XTickLabel', {'Correct association', ...
    'Wrong association', 'Missed association'});
title(['fusion native-measurement association to system tracks: ', ...
    'total result']);

for index = 1:numel(barValue)
    text(index, barValue(index) + 2, sprintf('%.2f%%', barValue(index)), ...
        'HorizontalAlignment', 'center', 'FontWeight', 'bold');
end

xlabel(sprintf('correct = %d / %d truth-tagged reports; estimated = %d', ...
    plotResult.correctAssociationCount, plotResult.trueDetectionCount, ...
    plotResult.estimatedAssociationCount));
end

function fig = plot_frame_association_summary(plotResult, timeAxis)
fig = gobjects(1, 1);
if ~isfield(plotResult, 'associationFrameSummary') || ...
        isempty(plotResult.associationFrameSummary)
    return;
end
summary = plotResult.associationFrameSummary;

fig = figure('Name', 'fusion frame association summary', 'Color', 'w');
subplot(2, 1, 1);
plot(timeAxis, summary.correctCount, 'g-', 'LineWidth', 1.2);
hold on;
plot(timeAxis, summary.wrongCount, 'r-', 'LineWidth', 1.2);
plot(timeAxis, summary.missCount, 'k-', 'LineWidth', 1.2);
plot(timeAxis, summary.assignedCount, 'b--', 'LineWidth', 1.0);
grid on;
xlabel('Time / s');
ylabel('Count');
title('fusion per-frame native-measurement association counts');
legend({'Correct', 'Wrong', 'Missed', 'Assigned'}, ...
    'Location', 'best');

subplot(2, 1, 2);
plot(timeAxis, summary.correctPercent, 'g-', 'LineWidth', 1.2);
hold on;
plot(timeAxis, summary.wrongPercent, 'r-', 'LineWidth', 1.2);
plot(timeAxis, summary.missPercent, 'k-', 'LineWidth', 1.2);
plot(timeAxis, summary.cumulativeCorrectPercent, ...
    'b--', 'LineWidth', 1.2);
grid on;
xlabel('Time / s');
ylabel('Percent / %');
title('fusion per-frame percentages and cumulative correct rate');
ylim([0, 105]);
legend({'Frame correct', 'Frame wrong', 'Frame missed', ...
    'Cumulative correct'}, 'Location', 'best');
end

function fig = plot_false_track_summary(plotResult, timeAxis)
fig = gobjects(1, 1);
requiredFields = {'falseTrackCountByFrame', 'establishedTrackCountByFrame', ...
    'falseTrackPercentByFrame', 'falseTrackSampleCount', ...
    'establishedTrackSampleCount', 'falseTrackRate'};
if ~all(isfield(plotResult, requiredFields))
    return;
end

fig = figure('Name', 'fusion false track rate', 'Color', 'w');
subplot(2, 1, 1);
plot(timeAxis, plotResult.falseTrackCountByFrame, '-', ...
    'Color', [0.95, 0.55, 0.10], 'LineWidth', 1.4);
hold on;
plot(timeAxis, plotResult.establishedTrackCountByFrame, 'k--', ...
    'LineWidth', 1.1);
grid on;
xlabel('Time / s');
ylabel('Track count');
title('fusion per-frame false and established track counts');
legend({'False track', 'Established track'}, 'Location', 'best');

subplot(2, 1, 2);
plot(timeAxis, plotResult.falseTrackPercentByFrame, '-', ...
    'Color', [0.95, 0.55, 0.10], 'LineWidth', 1.4);
grid on;
xlabel('Time / s');
ylabel('False track rate / %');
ylim([0, 105]);
totalPercent = 100 * plotResult.falseTrackRate;
title(sprintf(['fusion false track rate: %.2f%% ', ...
    '(%d / %d established track samples)'], ...
    totalPercent, plotResult.falseTrackSampleCount, ...
    plotResult.establishedTrackSampleCount));
end

function [xLimit, yLimit, zLimit] = fixed_enu_axis_limits( ...
    truthPosition, fusedPosition, ownshipPosition)
east = [reshape(truthPosition(1, :, :), 1, []), ...
    reshape(fusedPosition(1, :, :), 1, [])];
north = [reshape(truthPosition(2, :, :), 1, []), ...
    reshape(fusedPosition(2, :, :), 1, [])];
up = [reshape(truthPosition(3, :, :), 1, []), ...
    reshape(fusedPosition(3, :, :), 1, [])];
if ~isempty(ownshipPosition)
    east = [east, ownshipPosition(1, :)];
    north = [north, ownshipPosition(2, :)];
    up = [up, ownshipPosition(3, :)];
end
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

function value = option_value_local(options, fieldName, defaultValue)
if isstruct(options) && isfield(options, fieldName) && ...
        ~isempty(options.(fieldName))
    value = options.(fieldName);
else
    value = defaultValue;
end
end
