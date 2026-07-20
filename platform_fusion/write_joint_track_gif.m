function gifPath = write_joint_track_gif(jointResult, options)
%WRITE_JOINT_TRACK_GIF 导出未缩放的 ENU 真值与融合航迹动画。
if nargin < 2 || isempty(options)
    options = struct();
end
if isfield(jointResult, 'truthState') && isfield(jointResult, 'fusedState')
    plotResult = jointResult;
else
    plotResult = build_online_plot_result(jointResult, options);
end

frameNumber = plotResult.frameCount;
if frameNumber < 1
    error('write_joint_track_gif:EmptyResult', ...
        'At least one frame is required to create the GIF.');
end

[truthPosition, fusedPosition, ownshipPosition] = ...
    prepare_fixed_plot_positions(plotResult);
timeAxis = result_time_axis(plotResult, frameNumber);
defaultStep = max(1, ceil(frameNumber / 150));
frameStep = max(1, round(option_value_local(options, ...
    'gifFrameStep', defaultStep)));
delayTime = max(0.01, option_value_local(options, ...
    'animationGifDelay', 0.08));
platformFusionRoot = fileparts(mfilename('fullpath'));
integrationRoot = fileparts(fileparts(platformFusionRoot));
gifPath = option_value_local(options, 'animationGifPath', ...
    fullfile(integrationRoot, 'joint_fusion_track_animation.gif'));
gifPath = char(string(gifPath));
gifFolder = fileparts(gifPath);
if ~isempty(gifFolder) && ~isfolder(gifFolder)
    mkdir(gifFolder);
end
if isfile(gifPath)
    delete(gifPath);
end

visible = option_value_local(options, 'gifFigureVisible', false);
if visible
    visibleText = 'on';
else
    visibleText = 'off';
end
fig = figure('Name', 'fusion joint track animation', 'Color', 'w', ...
    'Position', [80, 80, 1280, 720], 'Visible', visibleText);
figureCleanup = onCleanup(@() close_if_valid(fig));
ax = axes('Parent', fig);
hold(ax, 'on');
grid(ax, 'on');
axis(ax, 'normal');
view(ax, 30, 25);
xlabel(ax, 'East E / m');
ylabel(ax, 'North N / m');
zlabel(ax, 'Height U / m');

[xLimit, yLimit, zLimit] = animation_axis_limits( ...
    truthPosition, fusedPosition, ownshipPosition);
xlim(ax, xLimit);
ylim(ax, yLimit);
zlim(ax, zLimit);

targetNumber = plotResult.targetNumber;
colorMap = lines(max(targetNumber, 1));
truthLine = gobjects(1, targetNumber);
truthHead = gobjects(1, targetNumber);
fusedLine = gobjects(1, targetNumber);
fusedHead = gobjects(1, targetNumber);
for targetIndex = 1:targetNumber
    color = colorMap(targetIndex, :);
    truthLine(targetIndex) = plot3(ax, NaN, NaN, NaN, '-', ...
        'Color', color, 'LineWidth', 1.4, ...
        'DisplayName', sprintf('Target %d truth', targetIndex));
    truthHead(targetIndex) = plot3(ax, NaN, NaN, NaN, 'o', ...
        'Color', color, 'MarkerFaceColor', color, 'MarkerSize', 5, ...
        'HandleVisibility', 'off');
    fusedLine(targetIndex) = plot3(ax, NaN, NaN, NaN, '--', ...
        'Color', color, 'LineWidth', 1.2, ...
        'DisplayName', sprintf('Target %d fused', targetIndex));
    fusedHead(targetIndex) = plot3(ax, NaN, NaN, NaN, 's', ...
        'Color', color, 'MarkerFaceColor', 'none', 'MarkerSize', 6, ...
        'HandleVisibility', 'off');
end

ownshipLine = gobjects(1, 1);
ownshipHead = gobjects(1, 1);
if ~isempty(ownshipPosition)
    ownshipLine = plot3(ax, NaN, NaN, NaN, 'k:', 'LineWidth', 1.0, ...
        'DisplayName', 'Ownship');
    ownshipHead = plot3(ax, NaN, NaN, NaN, 'kp', ...
        'MarkerFaceColor', 'k', 'MarkerSize', 8, ...
        'HandleVisibility', 'off');
end
legend(ax, 'Location', 'bestoutside');

frameIndices = unique([1:frameStep:frameNumber, frameNumber]);
for outputIndex = 1:numel(frameIndices)
    frameIndex = frameIndices(outputIndex);
    historyIndex = 1:frameIndex;
    for targetIndex = 1:targetNumber
        truthTarget = squeeze(truthPosition(:, targetIndex, historyIndex));
        fusedTarget = squeeze(fusedPosition(:, targetIndex, historyIndex));
        if isvector(truthTarget), truthTarget = truthTarget(:); end
        if isvector(fusedTarget), fusedTarget = fusedTarget(:); end
        set_line_history(truthLine(targetIndex), truthTarget);
        set_line_history(fusedLine(targetIndex), fusedTarget);
        set_line_head(truthHead(targetIndex), truthTarget);
        set_line_head(fusedHead(targetIndex), fusedTarget);
    end
    if ~isempty(ownshipPosition)
        ownshipHistory = ownshipPosition(:, historyIndex);
        set_line_history(ownshipLine, ownshipHistory);
        set_line_head(ownshipHead, ownshipHistory);
    end
    title(ax, sprintf('3D tracks  t = %.1f s  [frame %d/%d]', ...
        timeAxis(frameIndex), frameIndex, frameNumber));
    drawnow;
    rgb = capture_figure_rgb(fig);
    [indexedImage, colorMapGif] = rgb2ind(rgb, 256);
    if outputIndex == 1
        imwrite(indexedImage, colorMapGif, gifPath, 'gif', ...
            'LoopCount', inf, 'DelayTime', delayTime);
    else
        imwrite(indexedImage, colorMapGif, gifPath, 'gif', ...
            'WriteMode', 'append', 'DelayTime', delayTime);
    end
end
end

function timeAxis = result_time_axis(plotResult, frameNumber)
if isfield(plotResult, 'timeAxisSecond') && ...
        numel(plotResult.timeAxisSecond) == frameNumber
    timeAxis = plotResult.timeAxisSecond;
else
    dt = option_value_local(plotResult.trackMasterConfig, 'dt', 0.1);
    timeAxis = (1:frameNumber) * dt;
end
end

function set_line_history(lineHandle, position)
set(lineHandle, 'XData', position(1, :), ...
    'YData', position(2, :), 'ZData', position(3, :));
end

function set_line_head(headHandle, position)
valid = all(isfinite(position), 1);
last = find(valid, 1, 'last');
if isempty(last)
    set(headHandle, 'XData', NaN, 'YData', NaN, 'ZData', NaN);
else
    set(headHandle, 'XData', position(1, last), ...
        'YData', position(2, last), 'ZData', position(3, last));
end
end

function [xLimit, yLimit, zLimit] = animation_axis_limits( ...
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

function rgb = capture_figure_rgb(fig)
try
    frame = getframe(fig);
    rgb = frame2im(frame);
catch
    temporaryPath = [tempname, '.png'];
    temporaryCleanup = onCleanup(@() delete_if_present(temporaryPath));
    exportgraphics(fig, temporaryPath, 'Resolution', 100);
    rgb = imread(temporaryPath);
end
end

function delete_if_present(pathText)
if isfile(pathText)
    delete(pathText);
end
end

function close_if_valid(fig)
if isgraphics(fig)
    close(fig);
end
end

function value = option_value_local(options, fieldName, defaultValue)
if isstruct(options) && isfield(options, fieldName) && ...
        ~isempty(options.(fieldName))
    value = options.(fieldName);
else
    value = defaultValue;
end
end
