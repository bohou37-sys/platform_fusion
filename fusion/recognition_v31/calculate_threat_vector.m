function F = calculate_threat_vector(u)
% calculate_threat_vector
% 计算综合评估向量 F
%
% 输入：
%   u : 加权后的指标效用向量
%
% 输出：
%   F : 综合评估向量

    u = u(:)';
    n = length(u);

    F = zeros(1, n);

    for k = 1:n

        combs = nchoosek(u, k);

        if k == 1
            sum_prod = sum(combs);
        else
            sum_prod = sum(prod(combs, 2));
        end

        num_combs = nchoosek(n, k);

        F(k) = (sum_prod / num_combs)^(1 / k);
    end
end