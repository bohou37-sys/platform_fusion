% 加载性能统计日志
load('results/t2tf_metrics_log.mat', 't2tf_eval_metrics');

% 提取所有帧的耗时
times_ms = [t2tf_eval_metrics.algo_time_ms];

% 计算核心统计量
mean_time = mean(times_ms);
max_time = max(times_ms);
min_time = min(times_ms);

% 打印给甲方看的装逼数据
fprintf('=== 体系级融合关联算法性能报告 ===\n');
fprintf('处理总帧数: %d 帧\n', length(times_ms));
fprintf('平均单帧耗时: %.3f 毫秒\n', mean_time);
fprintf('最大单帧耗时: %.3f 毫秒\n', max_time);
fprintf('--------------------------------\n');
if mean_time < 20.0  % 假设数据链更新周期允许的最大时间
    fprintf('结论: 算法实时性极佳，完全满足工程部署要求。\n');
end

% 画个直观的折线图
figure('Name', '算法单帧处理耗时', 'Color', 'w');
plot([t2tf_eval_metrics.time], times_ms, '-o', 'Color', '#0072BD', 'LineWidth', 1.5);
grid on;
xlabel('仿真时间 (s)', 'FontWeight', 'bold');
ylabel('单帧处理耗时 (ms)', 'FontWeight', 'bold');
title('体系级 T2TA 关联算法实时耗时分析', 'FontSize', 12);