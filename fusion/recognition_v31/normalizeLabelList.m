function labels = normalizeLabelList(labelsIn)
% normalizeLabelList
% 将标签统一转为 1×N cell 数组

    if iscell(labelsIn)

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