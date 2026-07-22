function value = getCharValue(x)
% getCharValue
% 将 char、string、cell 等统一转成 char

    if isempty(x)
        value = '';
        return;
    end

    if iscell(x)

        if isempty(x{1})
            value = '';
        else
            value = char(x{1});
        end

    elseif isstring(x)

        if ismissing(x)
            value = '';
        else
            value = char(x);
        end

    elseif ischar(x)

        value = x;

    else

        value = char(string(x));
    end

    value = strtrim(value);
end