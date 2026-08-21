function attrs = complete_recognition_attributes(attrs)
% COMPLETE_RECOGNITION_ATTRIBUTES Fill unknown v2 recognition fields.
%
% If a sensor reports any v2 recognition attribute in this frame, the
% remaining v2 recognition attributes must also be present. Unknown values
% are encoded as 0.

    fields = {'rcs', 'type', 'friendfoe', 'military', 'interClass'};
    hasRecognitionAttribute = false;

    for i = 1:numel(fields)
        fieldName = fields{i};
        if isfield(attrs, fieldName) && ~isempty(attrs.(fieldName))
            hasRecognitionAttribute = true;
            break;
        end
    end

    if ~hasRecognitionAttribute
        return;
    end

    for i = 1:numel(fields)
        fieldName = fields{i};
        if ~isfield(attrs, fieldName) || isempty(attrs.(fieldName))
            attrs.(fieldName) = 0;
        end
    end
end
