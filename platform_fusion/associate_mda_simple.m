function [associationWeightMatrix, hardTarget] = associate_mda_simple( ...
    predictedState, predictedCovariance, localState, localCovariance, ...
    costMatrix, localSensorId, sensorNumber, missPenalty)
%ASSOCIATE_MDA_SIMPLE 对多传感器报告执行多维分配。
% 当状态和协方差输入为空时，只使用给定的原生量测代价矩阵评价组合。
% 这是fusion原始量测处理路径，可避免构造伪六维量测。
targetNumber = size(costMatrix, 1);
localNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, localNumber);
hardTarget = zeros(1, localNumber);
if targetNumber == 0 || localNumber == 0
    return;
end

useStateConsistency = has_state_consistency(predictedState, ...
    predictedCovariance, localState, localCovariance, targetNumber, ...
    localNumber);

if targetNumber > 8
    [associationWeightMatrix, hardTarget] = associate_large_scene_mda( ...
        predictedState, predictedCovariance, localState, localCovariance, ...
        costMatrix, localSensorId, sensorNumber, missPenalty, ...
        useStateConsistency);
    return;
end

maxCandidatePerSensor = 3;
maxTuplePerTarget = 80;
consistencyWeight = 0.35;
missingSensorPenalty = missPenalty / max(sensorNumber * 4, 1);

tupleListByTarget = cell(targetNumber, 1);
for targetIndex = 1:targetNumber
    tupleListByTarget{targetIndex} = build_target_tuple_list( ...
        targetIndex, predictedState, predictedCovariance, localState, ...
        localCovariance, costMatrix, localSensorId, sensorNumber, ...
        missPenalty, missingSensorPenalty, consistencyWeight, ...
        maxCandidatePerSensor, maxTuplePerTarget, useStateConsistency);
end

bestChoice = search_mda_tuple_choice(tupleListByTarget, localNumber);
for targetIndex = 1:targetNumber
    if bestChoice(targetIndex) == 0
        continue;
    end
    selectedTuple = tupleListByTarget{targetIndex}(bestChoice(targetIndex));
    selectedIndex = selectedTuple.trackIndex(selectedTuple.trackIndex > 0);
    for selectedPosition = 1:numel(selectedIndex)
        localIndex = selectedIndex(selectedPosition);
        associationWeightMatrix(targetIndex, localIndex) = 1;
        hardTarget(localIndex) = targetIndex;
    end
end
end

function tupleList = build_target_tuple_list(targetIndex, predictedState, ...
    predictedCovariance, localState, localCovariance, costMatrix, ...
    localSensorId, sensorNumber, missPenalty, missingSensorPenalty, ...
    consistencyWeight, maxCandidatePerSensor, maxTuplePerTarget, ...
    useStateConsistency)
sensorCandidate = cell(1, sensorNumber);
for sensorIndex = 1:sensorNumber
    gatedIndex = find(localSensorId == sensorIndex & ...
        isfinite(costMatrix(targetIndex, :)));
    if ~isempty(gatedIndex)
        [~, order] = sort(costMatrix(targetIndex, gatedIndex), 'ascend');
        keepNumber = min(maxCandidatePerSensor, numel(order));
        gatedIndex = gatedIndex(order(1:keepNumber));
    end
    sensorCandidate{sensorIndex} = [0, gatedIndex(:)'];
end

currentTuple = zeros(1, sensorNumber);
tupleList = enumerate_sensor_tuple(1, currentTuple, sensorCandidate, ...
    targetIndex, predictedState, predictedCovariance, localState, ...
    localCovariance, costMatrix, sensorNumber, missPenalty, ...
    missingSensorPenalty, consistencyWeight, useStateConsistency);

[~, order] = sort([tupleList.cost], 'ascend');
tupleList = tupleList(order);
if numel(tupleList) > maxTuplePerTarget
    missTupleIndex = find([tupleList.trackCount] == 0, 1, 'first');
    tupleList = tupleList(1:maxTuplePerTarget);
    if ~isempty(missTupleIndex) && missTupleIndex > maxTuplePerTarget
        tupleList(end) = build_miss_tuple(sensorNumber, missPenalty);
        [~, order] = sort([tupleList.cost], 'ascend');
        tupleList = tupleList(order);
    end
end
end

function tupleList = enumerate_sensor_tuple(sensorIndex, currentTuple, ...
    sensorCandidate, targetIndex, predictedState, predictedCovariance, ...
    localState, localCovariance, costMatrix, sensorNumber, missPenalty, ...
    missingSensorPenalty, consistencyWeight, useStateConsistency)
tupleTemplate = struct('trackIndex', zeros(1, sensorNumber), ...
    'cost', inf, 'trackCount', 0);
tupleList = repmat(tupleTemplate, 0, 1);
if sensorIndex > sensorNumber
    candidateTuple = evaluate_tuple(currentTuple, targetIndex, ...
        predictedState, predictedCovariance, localState, localCovariance, ...
        costMatrix, sensorNumber, missPenalty, missingSensorPenalty, ...
        consistencyWeight, useStateConsistency);
    if isfinite(candidateTuple.cost)
        tupleList = candidateTuple;
    end
    return;
end

choices = sensorCandidate{sensorIndex};
for choiceIndex = 1:numel(choices)
    nextTuple = currentTuple;
    nextTuple(sensorIndex) = choices(choiceIndex);
    childTupleList = enumerate_sensor_tuple(sensorIndex + 1, nextTuple, ...
        sensorCandidate, targetIndex, predictedState, predictedCovariance, ...
        localState, localCovariance, costMatrix, sensorNumber, ...
        missPenalty, missingSensorPenalty, consistencyWeight, ...
        useStateConsistency);
    tupleList = [tupleList; childTupleList(:)]; %#ok<AGROW>
end
end

function tuple = evaluate_tuple(trackIndex, targetIndex, predictedState, ...
    predictedCovariance, localState, localCovariance, costMatrix, ...
    sensorNumber, missPenalty, missingSensorPenalty, consistencyWeight, ...
    useStateConsistency)
selectedIndex = trackIndex(trackIndex > 0);
trackCount = numel(selectedIndex);
tuple.trackIndex = trackIndex;
tuple.trackCount = trackCount;
if trackCount == 0
    tuple.cost = missPenalty;
    return;
end

pairwiseCost = sum(costMatrix(targetIndex, selectedIndex));
if ~isfinite(pairwiseCost)
    tuple.cost = inf;
    return;
end

missingCost = (sensorNumber - trackCount) * missingSensorPenalty;
if useStateConsistency
    consistencyCost = calculate_tuple_consistency_cost( ...
        predictedState(:, targetIndex), ...
        predictedCovariance(:, :, targetIndex), localState, ...
        localCovariance, selectedIndex);
else
    consistencyCost = 0;
end
tuple.cost = pairwiseCost + missingCost + consistencyWeight * consistencyCost;
end

function missTuple = build_miss_tuple(sensorNumber, missPenalty)
missTuple.trackIndex = zeros(1, sensorNumber);
missTuple.cost = missPenalty;
missTuple.trackCount = 0;
end

function bestChoice = search_mda_tuple_choice(tupleListByTarget, localNumber)
targetNumber = numel(tupleListByTarget);
bestChoice = zeros(1, targetNumber);
currentChoice = zeros(1, targetNumber);
usedLocalTrack = false(1, localNumber);
minRemainingCost = zeros(1, targetNumber + 1);
for targetIndex = targetNumber:-1:1
    minRemainingCost(targetIndex) = minRemainingCost(targetIndex + 1) + ...
        tupleListByTarget{targetIndex}(1).cost;
end
bestCost = inf;
[~, bestChoice] = search_mda_tuple_recursive(1, 0, usedLocalTrack, ...
    currentChoice, bestCost, bestChoice, tupleListByTarget, ...
    minRemainingCost, targetNumber);
end

function [bestCost, bestChoice] = search_mda_tuple_recursive(targetIndex, ...
    currentCost, usedTrack, choice, bestCost, bestChoice, ...
    tupleListByTarget, minRemainingCost, targetNumber)
if targetIndex > targetNumber
    if currentCost < bestCost
        bestCost = currentCost;
        bestChoice = choice;
    end
    return;
end

tupleList = tupleListByTarget{targetIndex};
for tupleIndex = 1:numel(tupleList)
    nextCost = currentCost + tupleList(tupleIndex).cost;
    if nextCost + minRemainingCost(targetIndex + 1) >= bestCost
        continue;
    end
    selectedIndex = tupleList(tupleIndex).trackIndex( ...
        tupleList(tupleIndex).trackIndex > 0);
    if ~isempty(selectedIndex) && any(usedTrack(selectedIndex))
        continue;
    end
    nextUsedTrack = usedTrack;
    nextUsedTrack(selectedIndex) = true;
    nextChoice = choice;
    nextChoice(targetIndex) = tupleIndex;
    [bestCost, bestChoice] = search_mda_tuple_recursive( ...
        targetIndex + 1, nextCost, nextUsedTrack, nextChoice, ...
        bestCost, bestChoice, tupleListByTarget, minRemainingCost, ...
        targetNumber);
end
end

function consistencyCost = calculate_tuple_consistency_cost( ...
    predictedState, predictedCovariance, localState, localCovariance, ...
    selectedIndex)
trackCount = numel(selectedIndex);
if trackCount <= 1
    consistencyCost = 0;
    return;
end

dimension = size(localState, 1);
informationMatrix = regularized_inverse(predictedCovariance * 4);
informationVector = informationMatrix * predictedState;
for selectedPosition = 1:trackCount
    localIndex = selectedIndex(selectedPosition);
    localInformation = regularized_inverse(localCovariance(:, :, localIndex));
    informationMatrix = informationMatrix + localInformation;
    informationVector = informationVector + ...
        localInformation * localState(:, localIndex);
end

consensusCovariance = regularized_inverse(informationMatrix);
consensusState = consensusCovariance * informationVector;
consistencyCost = 0;
for selectedPosition = 1:trackCount
    localIndex = selectedIndex(selectedPosition);
    difference = localState(:, localIndex) - consensusState;
    localInformation = regularized_inverse(localCovariance(:, :, localIndex));
    consistencyCost = consistencyCost + difference' * localInformation * ...
        difference;
end
consistencyCost = consistencyCost / max(trackCount - 1, 1);
consistencyCost = min(consistencyCost, dimension * 30);
end

function inverseMatrix = regularized_inverse(covarianceMatrix)
dimension = size(covarianceMatrix, 1);
covarianceMatrix = (covarianceMatrix + covarianceMatrix') / 2;
inverseMatrix = (covarianceMatrix + eye(dimension) * 1e-6) \ eye(dimension);
end

function tf = has_state_consistency(predictedState, predictedCovariance, ...
    localState, localCovariance, targetNumber, localNumber)
tf = ~isempty(predictedState) && ~isempty(predictedCovariance) && ...
    ~isempty(localState) && ~isempty(localCovariance) && ...
    size(predictedState, 2) >= targetNumber && ...
    size(predictedCovariance, 3) >= targetNumber && ...
    size(localState, 2) >= localNumber && ...
    size(localCovariance, 3) >= localNumber;
end

function [associationWeightMatrix, hardTarget] = associate_large_scene_mda( ...
    predictedState, predictedCovariance, localState, localCovariance, ...
    costMatrix, localSensorId, sensorNumber, missPenalty, ...
    useStateConsistency)
targetNumber = size(costMatrix, 1);
localNumber = size(costMatrix, 2);
associationWeightMatrix = zeros(targetNumber, localNumber);
hardTarget = zeros(1, localNumber);
for sensorIndex = 1:sensorNumber
    sensorLocalIndex = find(localSensorId == sensorIndex);
    if isempty(sensorLocalIndex)
        continue;
    end
    assignment = global_assignment_simple(costMatrix(:, sensorLocalIndex), ...
        missPenalty);
    for targetIndex = 1:targetNumber
        if assignment(targetIndex) > 0
            localIndex = sensorLocalIndex(assignment(targetIndex));
            associationWeightMatrix(targetIndex, localIndex) = 1;
            hardTarget(localIndex) = targetIndex;
        end
    end
end

if ~useStateConsistency
    return;
end

for targetIndex = 1:targetNumber
    selectedIndex = find(associationWeightMatrix(targetIndex, :) > 0);
    while numel(selectedIndex) >= 2
        informationMatrix = regularized_inverse( ...
            predictedCovariance(:, :, targetIndex) * 4);
        informationVector = informationMatrix * predictedState(:, targetIndex);
        for localIndex = selectedIndex
            localInformation = regularized_inverse( ...
                localCovariance(:, :, localIndex));
            informationMatrix = informationMatrix + localInformation;
            informationVector = informationVector + ...
                localInformation * localState(:, localIndex);
        end
        consensusState = informationMatrix \ informationVector;
        residual = zeros(1, numel(selectedIndex));
        for selectedPosition = 1:numel(selectedIndex)
            localIndex = selectedIndex(selectedPosition);
            difference = localState(:, localIndex) - consensusState;
            residual(selectedPosition) = difference' * ...
                regularized_inverse(localCovariance(:, :, localIndex)) * ...
                difference;
        end
        [maximumResidual, worstPosition] = max(residual);
        if maximumResidual <= 30
            break;
        end
        worstIndex = selectedIndex(worstPosition);
        associationWeightMatrix(targetIndex, worstIndex) = 0;
        hardTarget(worstIndex) = 0;
        selectedIndex(worstPosition) = [];
    end
end
end
