function m = buildCategoricalBPA(label, c, labels)
% buildCategoricalBPA
% Build a BPA vector for any categorical label set.
%
% Output format:
%   [known_label_1_mass, ..., known_label_N_mass, uncertainty_mass]
%
% Numeric label 0 means unknown. DS_fusion skips label 0 before calling
% this helper; the 0 handling here is retained as a defensive fallback.

    labels = normalizeLabelList(labels);
    labels = removeUnknownLabel(labels);

    numLabels = length(labels);
    m = zeros(1, numLabels + 1);

    if isnumeric(label) && isequal(label, 0)
        m(end) = 1;
        return;
    end

    idx = findLabelIndex(label, labels);

    if isempty(idx)
        error('Unknown categorical label: %s', mat2str(label));
    end

    m(idx) = c;
    m(end) = 1 - c;
end

function idx = findLabelIndex(label, labels)
    if isnumeric(labels)
        idx = find(labels == label, 1);
    else
        label = getCharValue(label);
        idx = find(strcmp(labels, label), 1);
    end
end

function labels = removeUnknownLabel(labels)
    if isnumeric(labels)
        labels = labels(labels ~= 0);
    end
end
