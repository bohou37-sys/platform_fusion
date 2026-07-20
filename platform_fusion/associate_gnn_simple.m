function [associationWeightMatrix, hardTarget] = ...
    associate_gnn_simple(costMatrix, localSensorId, sensorNumber, missPenalty)
% 每个传感器分别进行一次全局最近邻分配。

targetNumber = size(costMatrix, 1);
localNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, localNumber);
hardTarget = zeros(1, localNumber);

for s = 1:sensorNumber
    sensorLocalIndex = find(localSensorId == s);
    if isempty(sensorLocalIndex)
        continue;
    end

    sensorCostMatrix = costMatrix(:, sensorLocalIndex);
    assignment = global_assignment_simple(sensorCostMatrix, missPenalty);

    for j = 1:targetNumber
        if assignment(j) > 0
            localIndex = sensorLocalIndex(assignment(j));
            associationWeightMatrix(j, localIndex) = 1;
            hardTarget(localIndex) = j;
        end
    end
end
end

