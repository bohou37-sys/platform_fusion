function value = getThreatValue(label, labelList, valueList, confidence)
% getThreatValue
% Look up threat utility/factor by label and recognition confidence.
%
% Utility is interpolated between 0.5 and the configured quantized value:
%   utility = 0.5 + confidence * (quantizedValue - 0.5)

    if isempty(label)
        value = 0.5;
        return;
    end

    if nargin < 4 || isempty(confidence)
        confidence = 1;
    end

    confidence = min(max(confidence, 0), 1);

    labelList = normalizeLabelList(labelList);
    valueList = valueList(:)';

    if isnumeric(labelList)
        idx = find(labelList == label, 1);
    else
        label = getCharValue(label);
        idx = find(strcmp(labelList, label), 1);
    end

    if isempty(idx)
        if isnumeric(label)
            value = 0;
            return;
        end
        error('Threat mapping does not contain label: %s', mat2str(label));
    end

    quantizedValue = valueList(idx);
    value = 0.5 + confidence * (quantizedValue - 0.5);
end
