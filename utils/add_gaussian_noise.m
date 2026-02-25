function noisy = add_gaussian_noise(value, sigma)
% ADD_GAUSSIAN_NOISE 给数值添加高斯白噪声
%
% 输入:
%   value - 标量或向量, 原始值
%   sigma - 标量或向量(与value同维), 噪声标准差
%
% 输出:
%   noisy - 与value同维, 加噪后的值

    noisy = value + sigma .* randn(size(value));

end
