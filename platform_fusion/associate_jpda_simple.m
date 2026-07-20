function [associationWeightMatrix, hardTarget] = ...
    associate_jpda_simple(costMatrix, localSensorId, sensorNumber)
% 简化JPDA。
% 先计算指数似然，再考虑目标竞争、虚警和漏检进行归一化。

targetNumber = size(costMatrix, 1);
localNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, localNumber);
hardTarget = zeros(1, localNumber);

clutterLikelihood = 0.08;
missLikelihood = 0.20;

for s = 1:sensorNumber
    sensorLocalIndex = find(localSensorId == s);
    if isempty(sensorLocalIndex)
        continue;
    end

    sensorCostMatrix = costMatrix(:, sensorLocalIndex);
    likelihood = zeros(size(sensorCostMatrix));

    for j = 1:targetNumber
        for m = 1:length(sensorLocalIndex)
            if ~isinf(sensorCostMatrix(j, m))
                likelihood(j, m) = exp(-0.5 * sensorCostMatrix(j, m));
            end
        end
    end

    % 每条局部航迹先在多个融合目标之间进行竞争。
    for m = 1:length(sensorLocalIndex)
        denominator = clutterLikelihood + sum(likelihood(:, m));
        if denominator > 0
            likelihood(:, m) = likelihood(:, m) / denominator;
        end
    end

    % 每个融合目标再考虑漏检概率。
    for j = 1:targetNumber
        denominator = missLikelihood + sum(likelihood(j, :));
        if denominator > 0
            likelihood(j, :) = likelihood(j, :) / denominator;
        end
    end

    associationWeightMatrix(:, sensorLocalIndex) = likelihood;

    for m = 1:length(sensorLocalIndex)
        [bestProbability, bestTarget] = max(likelihood(:, m));
        if bestProbability >= 0.35
            hardTarget(sensorLocalIndex(m)) = bestTarget;
        end
    end
end
end
