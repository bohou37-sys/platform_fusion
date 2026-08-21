function [result, intermediate, recognitionConf] = DS_fusion(sensorData, conf, labels)
% DS_fusion
% D-S evidence fusion for type, friend/foe, military/civil and inter-class
% labels. Labels may be numeric codes or text labels.

    typeLabels = normalizeLabelList(labels.type);
    friendfoeLabels = normalizeLabelList(labels.friendfoe);
    militaryLabels = normalizeLabelList(labels.military);
    interClassLabels = normalizeLabelList(labels.interClass);

    typeBPA = {};
    ffBPA = {};
    milBPA = {};
    interClassBPA = {};

    for i = 1:length(sensorData)
        s = sensorData(i);

        sensorName = getCharValue(s.name);
        sensorName = strtrim(sensorName);
        sensorField = matlab.lang.makeValidName(sensorName);

        if ~isfield(conf, sensorField)
            error('conf is missing confidence for sensor: %s', sensorName);
        end

        c = conf.(sensorField);

        if hasKnownLabel(s, 'type')
            typeBPA{end + 1} = buildCategoricalBPA(s.type, c, typeLabels); %#ok<AGROW>
        end

        if hasKnownLabel(s, 'friendfoe')
            ffBPA{end + 1} = buildCategoricalBPA(s.friendfoe, c, friendfoeLabels); %#ok<AGROW>
        end

        if hasKnownLabel(s, 'military')
            milBPA{end + 1} = buildCategoricalBPA(s.military, c, militaryLabels); %#ok<AGROW>
        end

        if hasKnownLabel(s, 'interClass')
            interClassBPA{end + 1} = buildCategoricalBPA(s.interClass, c, interClassLabels); %#ok<AGROW>
        end
    end

    [typeModelOutput, typeModelBPA] = inferFusionTrackTypeBPA(sensorData, typeLabels);

    if ~isempty(typeModelBPA)
        typeBPA{end + 1} = typeModelBPA;
    end

    fusedTypeBPA = DS_combine(typeBPA);
    fusedFFBPA = DS_combine(ffBPA);
    fusedMilBPA = DS_combine(milBPA);
    fusedInterClassBPA = DS_combine(interClassBPA);


    result.batch = getSensorDataField(sensorData, 'batch');
    result.time = getSensorDataField(sensorData, 'time');
    result.type = decision(fusedTypeBPA, typeLabels);
    result.friendfoe = decision(fusedFFBPA, friendfoeLabels);
    result.military = decision(fusedMilBPA, militaryLabels);
    result.interClass = decision(fusedInterClassBPA, interClassLabels);

    recognitionConf.batch = result.batch;
    recognitionConf.time = result.time;
    recognitionConf.type = getDecisionConfidence(fusedTypeBPA, typeLabels, result.type);
    recognitionConf.friendfoe = getDecisionConfidence(fusedFFBPA, friendfoeLabels, result.friendfoe);
    recognitionConf.military = getDecisionConfidence(fusedMilBPA, militaryLabels, result.military);
    recognitionConf.interClass = getDecisionConfidence(fusedInterClassBPA, interClassLabels, result.interClass);

    intermediate.batch = result.batch;
    intermediate.time = result.time;
    intermediate.typeBPA = typeBPA;
    intermediate.typeModelOutput = typeModelOutput;
    intermediate.friendfoeBPA = ffBPA;
    intermediate.militaryBPA = milBPA;
    intermediate.interClassBPA = interClassBPA;

    intermediate.fusedTypeBPA = fusedTypeBPA;
    intermediate.fusedFriendFoeBPA = fusedFFBPA;
    intermediate.fusedMilitaryBPA = fusedMilBPA;
    intermediate.fusedInterClassBPA = fusedInterClassBPA;

    intermediate.typeLabels = typeLabels;
    intermediate.friendfoeLabels = friendfoeLabels;
    intermediate.militaryLabels = militaryLabels;
    intermediate.interClassLabels = interClassLabels;
    intermediate.conf = conf;
    intermediate.recognitionConf = recognitionConf;
end

function value = getSensorDataField(sensorData, fieldName)
    if isempty(sensorData) || ~isfield(sensorData, fieldName) || isempty(sensorData(1).(fieldName))
        value = [];
    else
        value = sensorData(1).(fieldName);
    end
end

function tf = hasKnownLabel(s, fieldName)
    tf = false;

    if ~isfield(s, fieldName) || isempty(s.(fieldName))
        return;
    end

    value = s.(fieldName);

    if isnumeric(value) && all(value == 0)
        return;
    end

    tf = true;
end

function confValue = getDecisionConfidence(m, labels, decisionLabel)
    labels = normalizeLabelList(labels);
    knownLabels = removeUnknownLabel(labels);

    if isempty(m)
        confValue = getEmptyConfidence(labels, decisionLabel);
        return;
    end

    if isnumeric(labels) && isequal(decisionLabel, 0)
        confValue = m(end);
        return;
    end

    idx = findLabelIndex(decisionLabel, knownLabels);

    if isempty(idx)
        confValue = 0;
    else
        confValue = m(idx);
    end
end

function confValue = getEmptyConfidence(labels, decisionLabel)
    if isnumeric(labels) && isequal(decisionLabel, 0)
        confValue = 1;
    else
        confValue = 0;
    end
end

function labels = removeUnknownLabel(labels)
    if isnumeric(labels)
        labels = labels(labels ~= 0);
    end
end

function idx = findLabelIndex(label, labels)
    if isnumeric(labels)
        idx = find(labels == label, 1);
    else
        label = getCharValue(label);
        idx = find(strcmp(labels, label), 1);
    end
end
