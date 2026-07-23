function [associationWeightMatrix, hardTarget, associationHistory] = ...
    associate_mht_window_simple(costMatrix, localSensorId, localTrackId, ...
    sensorNumber, associationHistory, missPenalty, switchPenalty)
% 简化滑窗MHT。
% 使用最近若干帧的局部航迹编号增加连续性代价，然后进行全局分配。

% localSensorId 将 localTrackId 限定在单个传感器命名空间内：radar#1 与
% eoir#1 不可视为相同标识。localTrackId=0 不提供连续性证据。
targetNumber = size(costMatrix, 1);
localNumber = size(costMatrix, 2);
windowLength = size(associationHistory, 3);

associationWeightMatrix = zeros(targetNumber, localNumber);
hardTarget = zeros(1, localNumber);

for s = 1:sensorNumber
    sensorLocalIndex = find(localSensorId == s);

    if isempty(sensorLocalIndex)
        for j = 1:targetNumber
            associationHistory(s, j, 1:windowLength - 1) = ...
                associationHistory(s, j, 2:windowLength);
            associationHistory(s, j, windowLength) = 0;
        end
        continue;
    end

    adjustedCostMatrix = costMatrix(:, sensorLocalIndex);

    for j = 1:targetNumber
        historyId = squeeze(associationHistory(s, j, :));
        validHistoryId = historyId(historyId > 0);

        for m = 1:length(sensorLocalIndex)
            if isinf(adjustedCostMatrix(j, m))
                continue;
            end

            if isempty(validHistoryId) == 0
                mismatchNumber = sum(validHistoryId ~= ...
                    localTrackId(sensorLocalIndex(m)));
                continuityCost = switchPenalty * mismatchNumber / ...
                    length(validHistoryId);
                adjustedCostMatrix(j, m) = ...
                    adjustedCostMatrix(j, m) + continuityCost;
            end
        end
    end

    assignment = global_assignment_simple(adjustedCostMatrix, missPenalty);

    for j = 1:targetNumber
        associationHistory(s, j, 1:windowLength - 1) = ...
            associationHistory(s, j, 2:windowLength);

        if assignment(j) > 0
            localIndex = sensorLocalIndex(assignment(j));
            associationWeightMatrix(j, localIndex) = 1;
            hardTarget(localIndex) = j;
            associationHistory(s, j, windowLength) = localTrackId(localIndex);
        else
            associationHistory(s, j, windowLength) = 0;
        end
    end
end
end

