function weights = cal_entropy_weight(data)
% cal_entropy_weight
% 熵权法计算客观权重

    [n, m] = size(data);

    sum_cols = sum(data, 1);

    sum_cols(sum_cols == 0) = 1;

    P = data ./ repmat(sum_cols, n, 1);

    k = 1 / log(n);

    P_safe = P;
    P_safe(P_safe == 0) = eps;

    E = -k * sum(P_safe .* log(P_safe), 1);

    d = 1 - E;

    if sum(d) == 0
        weights = ones(1, m) / m;
    else
        weights = d / sum(d);
    end
end