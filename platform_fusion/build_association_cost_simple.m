function costMatrix = build_association_cost_simple( ...
    predictedState, predictedCovariance, localState, localCovariance, ...
    gateThreshold, motionWeight)
%BUILD_ASSOCIATION_COST_SIMPLE 构造位置和速度代价矩阵。

targetNumber = size(predictedState, 2);
localNumber = size(localState, 2);
costMatrix = inf(targetNumber, localNumber);

for j = 1:targetNumber
    for i = 1:localNumber
        positionDifference = localState(1:3, i) - predictedState(1:3, j);
        positionInnovationCovariance = localCovariance(1:3, 1:3, i) + ...
            predictedCovariance(1:3, 1:3, j) + eye(3) * 50^2;
        positionDistance = positionDifference' * ...
            (positionInnovationCovariance \ positionDifference);
        if positionDistance > gateThreshold
            continue;
        end

        velocityDifference = localState(4:6, i) - predictedState(4:6, j);
        velocityInnovationCovariance = localCovariance(4:6, 4:6, i) + ...
            predictedCovariance(4:6, 4:6, j) + eye(3) * 5^2;
        velocityDistance = velocityDifference' * ...
            (velocityInnovationCovariance \ velocityDifference);

        costMatrix(j, i) = positionDistance + motionWeight * velocityDistance;
    end
end
end
