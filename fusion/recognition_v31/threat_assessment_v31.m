function [threatResult, threatIntermediate] = threat_assessment_v31(recognitionResult, threatConfig)
% THREAT_ASSESSMENT_V31 v3.1综合威胁评估函数

    labelNames = normalizeLabelList(threatConfig.label_names);

    A           = threatConfig.A;
    entropyData = threatConfig.entropyData;
    utility     = threatConfig.baseUtility;

    utility = utility(:)';

    typeUtility = getThreatValue( ...
        recognitionResult.type, ...
        threatConfig.typeThreatLabels, ...
        threatConfig.typeThreatValues);

    utility(end) = typeUtility;

    friendfoeFactor = getThreatValue( ...
        recognitionResult.friendfoe, ...
        threatConfig.friendfoeThreatLabels, ...
        threatConfig.friendfoeThreatValues);

    militaryFactor = getThreatValue( ...
        recognitionResult.military, ...
        threatConfig.militaryThreatLabels, ...
        threatConfig.militaryThreatValues);

    correctionFactor = 0.5 * friendfoeFactor + 0.5 * militaryFactor;

    [weightsAHP, CR] = cal_ahp_weight(A);
    weightsEntropy = cal_entropy_weight(entropyData);

    alpha = threatConfig.weightBlendAlpha;
    finalWeights = alpha * weightsAHP + (1 - alpha) * weightsEntropy;
    finalWeights = finalWeights / sum(finalWeights);

    weightedUtility = utility .* finalWeights;
    F_vector = calculate_threat_vector(weightedUtility);

    baseScore = max(F_vector);
    finalScore = baseScore * correctionFactor;
    threatLevel = classifyThreatLevel(finalScore);

    threatResult.score    = finalScore;
    threatResult.level    = threatLevel;
    threatResult.F_vector = F_vector;

    threatIntermediate.labelNames        = labelNames;
    threatIntermediate.utilityVector     = utility;
    threatIntermediate.weightedUtility   = weightedUtility;
    threatIntermediate.typeUtility       = typeUtility;
    threatIntermediate.friendfoeFactor   = friendfoeFactor;
    threatIntermediate.militaryFactor    = militaryFactor;
    threatIntermediate.correctionFactor  = correctionFactor;

    threatIntermediate.weightsAHP        = weightsAHP;
    threatIntermediate.CR                = CR;
    threatIntermediate.weightsEntropy    = weightsEntropy;
    threatIntermediate.finalWeights      = finalWeights;

    threatIntermediate.F_vector          = F_vector;
    threatIntermediate.baseScore         = baseScore;
    threatIntermediate.finalScore        = finalScore;
    threatIntermediate.threatLevel       = threatLevel;
end
