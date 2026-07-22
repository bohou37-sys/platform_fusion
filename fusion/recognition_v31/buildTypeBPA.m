function m = buildTypeBPA(label, c, typeLabels)
% buildTypeBPA
% 构造目标类型 BPA
%
% BPA 向量格式：
%   [类型1, 类型2, ..., 不确定度]

    typeLabels = normalizeLabelList(typeLabels);

    numTypes = length(typeLabels);
    m = zeros(1, numTypes + 1);

    label = getCharValue(label);

    idx = find(strcmp(typeLabels, label), 1);

    if isempty(idx)
        error('未知目标类型标签：%s', label);
    end

    m(idx) = c;
    m(end) = 1 - c;
end