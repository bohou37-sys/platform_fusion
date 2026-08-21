function res = decision(m, labels)
% decision
% Select the known label with the largest BPA mass.

    ambiguityThreshold = 0.1;

    labels = normalizeLabelList(labels);
    decisionLabels = removeUnknownLabel(labels);

    if isempty(m)
        if isnumeric(labels)
            res = 0;
        else
            res = '';
        end
        return;
    end

    validMass = m(1:length(decisionLabels));

    if isempty(validMass) || max(validMass) <= 0
        if isnumeric(labels)
            res = 0;
        else
            res = '';
        end
        return;
    end

    sortedMass = sort(validMass, 'descend');
    if length(sortedMass) >= 2 && sortedMass(1) - sortedMass(2) < ambiguityThreshold
        if isnumeric(labels)
            res = 0;
        else
            res = '';
        end
        return;
    end

    [~, idx] = max(validMass);

    if isnumeric(decisionLabels)
        res = decisionLabels(idx);
    else
        res = decisionLabels{idx};
    end
end

function labels = removeUnknownLabel(labels)
    if isnumeric(labels)
        labels = labels(labels ~= 0);
    end
end
