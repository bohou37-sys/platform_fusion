function [truthPosition, fusedPosition, ownshipPosition] = ...
    prepare_fixed_plot_positions(plotResult)
%PREPARE_FIXED_PLOT_POSITIONS 生成固定参考 ENU 绘图坐标。

truthPosition = plotResult.truthState(1:3, :, :);
fusedPosition = plotResult.fusedState(1:3, :, :);
ownshipPosition = [];

if isfield(plotResult, 'ownshipStateHistory') && ...
        numel(plotResult.ownshipStateHistory) >= plotResult.frameCount
    ownshipPosition = nan(3, plotResult.frameCount);
    for frameIndex = 1:plotResult.frameCount
        ownshipPosition(:, frameIndex) = ...
            plotResult.ownshipStateHistory(frameIndex).positionEnu(:);
        ownshipOffset = repmat(ownshipPosition(:, frameIndex), ...
            1, plotResult.targetNumber);
        truthPosition(:, :, frameIndex) = ...
            truthPosition(:, :, frameIndex) + ownshipOffset;
        fusedPosition(:, :, frameIndex) = ...
            fusedPosition(:, :, frameIndex) + ownshipOffset;
    end
end
end
