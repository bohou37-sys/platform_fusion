function labels = normalizeLabelList(labelsIn)
% normalizeLabelList
% Normalize labels to either a numeric row vector or a 1-by-N cell array.

    if isstruct(labelsIn) && isfield(labelsIn, 'codes')
        labels = labelsIn.codes(:)';

    elseif isnumeric(labelsIn)
        labels = labelsIn(:)';

    elseif iscell(labelsIn)
        labels = labelsIn(:)';
        for i = 1:length(labels)
            labels{i} = getCharValue(labels{i});
        end

    elseif isstring(labelsIn)
        labels = cellstr(labelsIn(:))';

    elseif ischar(labelsIn)
        labels = {labelsIn};

    else
        labels = cell(1, numel(labelsIn));
        for i = 1:numel(labelsIn)
            labels{i} = getCharValue(labelsIn(i));
        end
    end
end
