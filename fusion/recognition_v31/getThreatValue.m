function value = getThreatValue(label, labelList, valueList)
% getThreatValue
% 根据标签查找对应的威胁效用值

    label = getCharValue(label);

    labelList = normalizeLabelList(labelList);
    valueList = valueList(:)';

    idx = find(strcmp(labelList, label), 1);

    if isempty(idx)
        error('威胁评估映射表中不存在标签：%s', label);
    end

    value = valueList(idx);
end