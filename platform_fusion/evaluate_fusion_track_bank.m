function [mappedState, mappedCovariance, trackTruthId] = ...
    evaluate_fusion_track_bank(trackBank, truthStateNow, maximumDistance)
%EVALUATE_FUSION_TRACK_BANK 仅用于仿真评价，不参与融合中心关联决策。
%
% 使用位置最优分配将动态全局航迹映射到真值编号，便于保持原绘图接口并
% 计算RMSE。未确认或未成功映射的目标在输出中保持NaN。

targetNumber = size(truthStateNow, 2);
trackNumber = numel(trackBank);
mappedState = nan(6, targetNumber);
mappedCovariance = nan(6, 6, targetNumber);
trackTruthId = zeros(1, trackNumber);
if trackNumber == 0 || targetNumber == 0
    return;
end

% 以真值目标为分配行、系统航迹为候选列。这样系统航迹多于真实目标时，
% 多余系统航迹可以自然不参与评价，不会被迫抢占某个真值目标。
costMatrix = zeros(targetNumber, trackNumber);
for truthIndex = 1:targetNumber
    for trackIndex = 1:trackNumber
        difference = trackBank(trackIndex).state(1:3) - ...
            truthStateNow(1:3, truthIndex);
        costMatrix(truthIndex, trackIndex) = difference' * difference;
    end
end
assignment = global_assignment_simple(costMatrix, maximumDistance^2);
for truthIndex = 1:targetNumber
    trackIndex = assignment(truthIndex);
    if trackIndex <= 0 || ...
            costMatrix(truthIndex, trackIndex) >= maximumDistance^2
        continue;
    end
    trackTruthId(trackIndex) = truthIndex;
    if trackBank(trackIndex).confirmed
        mappedState(:, truthIndex) = trackBank(trackIndex).state;
        mappedCovariance(:, :, truthIndex) = trackBank(trackIndex).covariance;
    end
end
end
