function res = decision(m, labels)
% decision
% 最大 BPA 决策

    labels = normalizeLabelList(labels);

    if isempty(m)
        res = '';
        return;
    end

    validMass = m(1:length(labels));

    [~, idx] = max(validMass);

    res = labels{idx};
end