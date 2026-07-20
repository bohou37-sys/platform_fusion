function value = option_value(options, fieldName, defaultValue)
%OPTION_VALUE 读取非空结构体选项，不存在时返回默认值。
if isstruct(options) && isfield(options, fieldName) && ...
        ~isempty(options.(fieldName))
    value = options.(fieldName);
else
    value = defaultValue;
end
end
