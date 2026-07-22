function [result, intermediate] = DS_fusion(sensorData, conf, labels)
% DS_fusion
% 基于 D-S 证据理论的综合识别
%
% 输入：
%   sensorData : 多传感器识别数据
%   conf       : 各传感器置信度
%   labels     : 识别标签集合
%
% 输出：
%   result       : 综合识别结果
%   intermediate : 综合识别中间结果

    typeLabels      = normalizeLabelList(labels.type);
    friendfoeLabels = normalizeLabelList(labels.friendfoe);
    militaryLabels  = normalizeLabelList(labels.military);

    typeBPA = {};
    ffBPA   = {};
    milBPA  = {};

    for i = 1:length(sensorData)

        s = sensorData(i);

        sensorName  = getCharValue(s.name);
        sensorName  = strtrim(sensorName);
        sensorField = matlab.lang.makeValidName(sensorName);

        if ~isfield(conf, sensorField)
            error('conf 中缺少传感器 %s 的置信度。', sensorName);
        end

        c = conf.(sensorField);

        % =====================================================
        % 目标类型 BPA
        % =====================================================
        if isfield(s, 'type') && ~isempty(s.type)

            typeLabel = getCharValue(s.type);

            if ~isempty(typeLabel)
                typeBPA{end + 1} = buildTypeBPA(typeLabel, c, typeLabels);
            end
        end

        % =====================================================
        % 敌我属性 BPA
        % =====================================================
        if isfield(s, 'friendfoe') && ~isempty(s.friendfoe)

            useFriendFoe = true;

            if isfield(s, 'useFriendFoe')
                useFriendFoe = logical(s.useFriendFoe);
            end

            if useFriendFoe
                ffLabel = getCharValue(s.friendfoe);

                if ~isempty(ffLabel)
                    ffBPA{end + 1} = buildBinaryBPA(ffLabel, c, friendfoeLabels);
                end
            end
        end

        % =====================================================
        % 军民属性 BPA
        % =====================================================
        if isfield(s, 'military') && ~isempty(s.military)

            useMilitary = true;

            if isfield(s, 'useMilitary')
                useMilitary = logical(s.useMilitary);
            end

            if useMilitary
                milLabel = getCharValue(s.military);

                if ~isempty(milLabel)
                    milBPA{end + 1} = buildBinaryBPA(milLabel, c, militaryLabels);
                end
            end
        end
    end

    % =====================================================
    % D-S 融合
    % =====================================================
    fusedTypeBPA = DS_combine(typeBPA);
    fusedFFBPA   = DS_combine(ffBPA);
    fusedMilBPA  = DS_combine(milBPA);

    % =====================================================
    % 最大 BPA 决策
    % =====================================================
    result.type      = decision(fusedTypeBPA, typeLabels);
    result.friendfoe = decision(fusedFFBPA, friendfoeLabels);
    result.military  = decision(fusedMilBPA, militaryLabels);

    % =====================================================
    % 中间结果保存
    % =====================================================
    intermediate.typeBPA      = typeBPA;
    intermediate.friendfoeBPA = ffBPA;
    intermediate.militaryBPA  = milBPA;

    intermediate.fusedTypeBPA      = fusedTypeBPA;
    intermediate.fusedFriendFoeBPA = fusedFFBPA;
    intermediate.fusedMilitaryBPA  = fusedMilBPA;

    intermediate.typeLabels      = typeLabels;
    intermediate.friendfoeLabels = friendfoeLabels;
    intermediate.militaryLabels  = militaryLabels;
    intermediate.conf            = conf;
end