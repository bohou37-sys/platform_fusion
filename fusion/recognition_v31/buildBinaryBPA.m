function m = buildBinaryBPA(label, c, binaryLabels)
% buildBinaryBPA
% 构造二分类 BPA
%
% BPA 向量格式：
%   [类别1, 类别2, 不确定度]

    binaryLabels = normalizeLabelList(binaryLabels);

    numLabels = length(binaryLabels);
    m = zeros(1, numLabels + 1);

    label = getCharValue(label);

    idx = find(strcmp(binaryLabels, label), 1);

    if isempty(idx)
        error('未知二分类标签：%s', label);
    end

    m(idx) = c;
    m(end) = 1 - c;
end