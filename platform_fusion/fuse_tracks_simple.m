function [fusedState, fusedCovariance] = fuse_tracks_simple( ...
    predictedState, predictedCovariance, localState, localCovariance, ...
    associationWeight)
%FUSE_TRACKS_SIMPLE 信息矩阵加权融合。

associatedIndex = find(associationWeight > 0.01);
if isempty(associatedIndex)
    fusedState = predictedState;
    fusedCovariance = predictedCovariance;
    return;
end

regularization = eye(6) * 1e-6;
informationMatrix = (predictedCovariance + regularization) \ eye(6);
informationVector = informationMatrix * predictedState;

for m = 1:numel(associatedIndex)
    localIndex = associatedIndex(m);
    weight = associationWeight(localIndex);
    localInformationMatrix = ...
        (localCovariance(:, :, localIndex) + regularization) \ eye(6);

    informationMatrix = informationMatrix + weight * localInformationMatrix;
    informationVector = informationVector + ...
        weight * localInformationMatrix * localState(:, localIndex);
end

fusedCovariance = informationMatrix \ eye(6);
fusedState = fusedCovariance * informationVector;
fusedCovariance = (fusedCovariance + fusedCovariance') / 2;
end
