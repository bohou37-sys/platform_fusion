function [weights, CR] = cal_ahp_weight(A)
% cal_ahp_weight
% AHP 层次分析法权重计算

    [n, m] = size(A);

    if n ~= m
        error('AHP 判断矩阵必须为方阵。');
    end

    % =====================================================
    % 1. 算术平均法求权重
    % =====================================================
    sum_cols = sum(A, 1);
    A_norm = A ./ repmat(sum_cols, n, 1);

    sum_rows = sum(A_norm, 2);

    weights = (sum_rows / n)';

    % =====================================================
    % 2. 一致性检验
    % =====================================================
    W_col = weights';

    AW = A * W_col;

    lambda_max = sum(AW ./ (n * W_col));

    CI = (lambda_max - n) / (n - 1);

    RI_list = [0, 0, 0.58, 0.90, 1.12, 1.24, 1.32, 1.41, 1.45];

    if n > length(RI_list)
        warning('指标数量超过 9 个，RI 值可能不准确。');
        RI = 1.45;
    else
        RI = RI_list(n);
    end

    if RI == 0
        CR = 0;
    else
        CR = CI / RI;
    end
end