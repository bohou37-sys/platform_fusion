function F = calculate_threat_vector(u)
% calculate_threat_vector
% 计算综合评估向量 F.
%
% 输入：
%   u : 指标效用向量
%
% 输出：
%   F : 综合评估向量
%
% 对 n 个指标，F(k) 表示 k 个指标联合交互作用下的综合贡献：
%   F(1) = sqrt(mean(u.^2))
%   F(k) = mean(all k-order products)^(1/k), k = 2, ..., n

    u = u(:)';
    n = length(u);

    F = zeros(1, n);

    for k = 1:n

        combs = nchoosek(u, k);

        if k == 1
            F(k) = sqrt(mean(u .^ 2));
            continue;
        else
            sum_prod = sum(prod(combs, 2));
        end

        num_combs = nchoosek(n, k);

        F(k) = (sum_prod / num_combs)^(1 / k);
    end
end
