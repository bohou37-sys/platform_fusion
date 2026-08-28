function [threatResult, threatIntermediate] = threat_assessment_v2(recognitionResult, threatConfig, sensorData, recognitionConf, MaxThreatAge)
% threat_assessment
% Threat assessment using eight attributes:
%   type, friendfoe, military, inter-class, distance, speed, altitude,
%   attack angle.

    if nargin < 3
        error('threat_assessment requires sensorData to calculate kinematic utilities.');
    end

    if nargin < 4
        recognitionConf = struct();
    end

    if nargin < 5 || isempty(MaxThreatAge)
        MaxThreatAge = 60;
    end

    labelNames = threatConfig.label_names;
    batchId = getSensorDataField(sensorData, 'batch');
    timeValue = getSensorDataField(sensorData, 'time');

    typeUtility = getThreatValue( ...
        recognitionResult.type, ...
        threatConfig.typeThreatLabels, ...
        threatConfig.typeThreatValues, ...
        getConfidence(recognitionConf, 'type'));

    friendfoeUtility = getThreatValue( ...
        recognitionResult.friendfoe, ...
        threatConfig.friendfoeThreatLabels, ...
        threatConfig.friendfoeThreatValues, ...
        getConfidence(recognitionConf, 'friendfoe'));

    militaryUtility = getThreatValue( ...
        recognitionResult.military, ...
        threatConfig.militaryThreatLabels, ...
        threatConfig.militaryThreatValues, ...
        getConfidence(recognitionConf, 'military'));

    interClassUtility = getThreatValue( ...
        recognitionResult.interClass, ...
        threatConfig.interClassThreatLabels, ...
        threatConfig.interClassThreatValues, ...
        getConfidence(recognitionConf, 'interClass'));

    track = getFusionTrack(sensorData);

    if isempty(track)
        distanceUtility = 0.5;
        speedUtility = 0.5;
        altitudeUtility = 0.5;
        attackAngleUtility = 0.5;
    else
        distanceUtility = distanceToUtility(track.range_m);
        speedUtility = speedToUtility(track.speed_ms);
        altitudeUtility = altitudeToUtility(track.altitude_m);
        attackAngleUtility = attackAngleToUtility(track.attack_angle_deg);
    end

    utility = [ ...
        typeUtility, ...
        friendfoeUtility, ...
        militaryUtility, ...
        interClassUtility, ...
        distanceUtility, ...
        speedUtility, ...
        altitudeUtility, ...
        attackAngleUtility];

    F_vector = calculate_threat_vector(utility);

    finalScore = F_vector(1);
    threatLevel = classifyThreatLevel(finalScore);

    if isADIOwnTarget(sensorData)
        F_vector = zeros(size(F_vector));
        finalScore = 0;
        threatLevel = '无威胁';
    end

    threatRanking = updateThreatRanking(batchId, timeValue, F_vector, threatLevel, MaxThreatAge);
    threatRank = getCurrentThreatRank(threatRanking, batchId);

    threatResult.batch = batchId;
    threatResult.time = timeValue;
    threatResult.score = finalScore;
    threatResult.level = threatLevel;
    threatResult.F_vector = F_vector;
    threatResult.rank = threatRank;
    threatResult.threatRanking = threatRanking;

    threatIntermediate.batch = batchId;
    threatIntermediate.time = timeValue;
    threatIntermediate.labelNames = labelNames;
    threatIntermediate.utilityVector = utility;
    threatIntermediate.typeUtility = typeUtility;
    threatIntermediate.friendfoeUtility = friendfoeUtility;
    threatIntermediate.militaryUtility = militaryUtility;
    threatIntermediate.interClassUtility = interClassUtility;
    threatIntermediate.distanceUtility = distanceUtility;
    threatIntermediate.speedUtility = speedUtility;
    threatIntermediate.altitudeUtility = altitudeUtility;
    threatIntermediate.attackAngleUtility = attackAngleUtility;
    threatIntermediate.F_vector = F_vector;
    threatIntermediate.finalScore = finalScore;
    threatIntermediate.threatLevel = threatLevel;
    threatIntermediate.fusionTrack = track;
    threatIntermediate.recognitionConf = recognitionConf;
    threatIntermediate.threatRank = threatRank;
    threatIntermediate.threatRanking = threatRanking;
end

function confidence = getConfidence(recognitionConf, fieldName)
    if isfield(recognitionConf, fieldName) && ~isempty(recognitionConf.(fieldName))
        confidence = recognitionConf.(fieldName);
    else
        confidence = 1;
    end
end

function value = getSensorDataField(sensorData, fieldName)
    if isempty(sensorData) || ~isfield(sensorData, fieldName) || isempty(sensorData(1).(fieldName))
        value = [];
    else
        value = sensorData(1).(fieldName);
    end
end

function isOwnTarget = isADIOwnTarget(sensorData)
    isOwnTarget = false;

    if isempty(sensorData) || ~isfield(sensorData, 'name') || ~isfield(sensorData, 'friendfoe')
        return;
    end

    idx = find(strcmp({sensorData.name}, 'ADI'), 1);

    if isempty(idx) || isempty(sensorData(idx).friendfoe)
        return;
    end

    isOwnTarget = isequal(sensorData(idx).friendfoe, 2);
end

function threatRank = getCurrentThreatRank(threatRanking, batchId)
    threatRank = [];

    if isempty(batchId) || isempty(threatRanking)
        return;
    end

    idx = find([threatRanking.batch] == batchId, 1);

    if ~isempty(idx)
        threatRank = threatRanking(idx).rank;
    end
end

function track = getFusionTrack(sensorData)
    idx = find(strcmp({sensorData.name}, 'FusionTrack'), 1);

    if isempty(idx) || isempty(sensorData(idx).track)
        track = [];
        return;
    end

    track = latestTrackSample(sensorData(idx).track);
end

function value = distanceToUtility(rangeM)
    value = clamp01(1 - rangeM / 100000);
end

function value = speedToUtility(speedMs)
    value = clamp01(speedMs / 500);
end

function value = altitudeToUtility(altitudeM)
    value = clamp01(1 - abs(altitudeM - 6000) / 12000);
end

function value = attackAngleToUtility(angleDeg)
    value = clamp01(1 - abs(angleDeg) / 90);
end

function value = clamp01(value)
    value = min(max(value, 0), 1);
end
