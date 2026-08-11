function plot_t2tf_window_metrics(mat_file_path)
    addpath(genpath(pwd));
% PLOT_T2TF_WINDOW_METRICS 解析日志，可视化 M/N 滑窗过滤后的【关联正确率】
% 
% 说明: 与单帧空间判定不同，此函数统计的是真正满足 2/3 条件的航迹。

    % ==========================================
    % 1. 读取日志 (包含滑窗状态)
    % ==========================================
    if nargin < 1
        mat_file_path = fullfile('results', 't2tf_micro_log.mat');
    end
    
    if ~exist(mat_file_path, 'file')
        error('未能找到日志文件: %s。', mat_file_path);
    end
    
    fprintf('正在加载并解析 T2TF 最终滑窗决策数据...\n');
    data_struct = load(mat_file_path);
    
    if ~isfield(data_struct, 't2tf_micro_logs') || isempty(data_struct.t2tf_micro_logs)
        warning('日志为空，绘图取消。');
        return;
    end
    
    logs = data_struct.t2tf_micro_logs;
    
    % 过滤掉没有真值的占位事件，仅评估真实目标
    logs = logs([logs.true_id] > 0);
    
    unique_times = unique([logs.time]);
    num_reports = length(unique_times);
    
    % ==========================================
    % 2. 核心逻辑：重构 M/N 滑窗时序判定
    % ==========================================
    expected_count = zeros(1, num_reports);
    win_correct    = zeros(1, num_reports);
    win_pending    = zeros(1, num_reports);
    win_false      = zeros(1, num_reports);
    
    % 使用哈希表追踪每个地面航迹最新关联的【平台真身ID】
    % (用于处理 Rejected 状态下，滑窗依旧处于 [✅ ✅ ❌] 保持确认时的溯源)
    gr_to_plat_true = containers.Map('KeyType', 'double', 'ValueType', 'double');
    
    for i = 1:num_reports
        t = unique_times(i);
        events = logs([logs.time] == t);
        
        expected_count(i) = length(events);
        
        c_corr = 0; c_pend = 0; c_fals = 0;
        
        for j = 1:length(events)
            ev = events(j);
            
            % 如果当前有匹配平台（非拒收），刷新其平台真身ID
            if ~strcmp(ev.status, 'rejected')
                gr_to_plat_true(ev.ground_id) = ev.platform_true_id;
            end
            
            % 解析滑窗字符串，统计 '✅' 的数量
            hits = 0;
            if ~isempty(ev.window_str)
                hits = length(strfind(ev.window_str, '✅'));
            end
            
            % 判决逻辑: 命中次数 >= 2 即代表滑窗处于【确认关联】状态
            if hits >= 2
                plat_true = -1;
                if isKey(gr_to_plat_true, ev.ground_id)
                    plat_true = gr_to_plat_true(ev.ground_id);
                end
                
                if plat_true == ev.true_id
                    c_corr = c_corr + 1;      % 确认且关联正确
                elseif plat_true > 0
                    c_fals = c_fals + 1;      % 确认但关联错误
                else
                    c_pend = c_pend + 1;      % 异常回退
                end
            else
                % 命中 < 2，代表处于建航积累期或即将脱离，未产生实际融合
                c_pend = c_pend + 1;
            end
        end
        
        win_correct(i) = c_corr;
        win_pending(i) = c_pend;
        win_false(i)   = c_fals;
    end
    
    fprintf('成功解析 %d 帧滑窗决策序列。\n', num_reports);

% ==========================================
    % 3. 准备绘图窗口
    % ==========================================
    figure('Name', '体系级滑窗关联正确率 (M/N 过滤后)', 'Position', [150, 150, 1200, 600], 'Color', 'w');
    hold on; grid on;

    % --- ★ 修正：绘制三态堆叠柱状图 (正确、挂起、错联全覆盖，杜绝悬空缺口) ---
    bar_data = [win_correct', win_pending', win_false'];
    h_bar = bar(unique_times, bar_data, 'stacked', 'BarWidth', 0.8); 

    % 1. 绿色: 正确融合
    h_bar(1).FaceColor = [0.1, 0.7, 0.1]; 
    h_bar(1).EdgeColor = 'w';             
    h_bar(1).LineWidth = 1.0;             
    
    % 2. 灰色: 滑窗正在积累(M=1)或航迹断裂(M<2)，不造成危害
    h_bar(2).FaceColor = [0.7, 0.7, 0.7]; 
    h_bar(2).EdgeColor = 'w';             
    h_bar(2).LineWidth = 1.0;             

   % 3. 浅红色: 错联 (融入柱状图顶部，调淡颜色以凸显前方的深红色文字与折线)
    h_bar(3).FaceColor = [0.95, 0.6, 0.6]; 
    h_bar(3).EdgeColor = 'w';             
    h_bar(3).LineWidth = 1.0;

    % --- 绘制错联折线图 (保留折线以强化视觉警告趋势) ---
    h_line = plot(unique_times, win_false, '-s', ...
        'Color', [0.6, 0.0, 0.0], 'LineWidth', 2.5, ...
        'MarkerSize', 8, 'MarkerFaceColor', [0.9, 0.1, 0.1], 'MarkerEdgeColor', 'w');

    % ==========================================
    % 4. 添加精准数据标签
    % ==========================================
    for i = 1:num_reports
        x = unique_times(i);
        c_val = win_correct(i);
        p_val = win_pending(i);
        e_val = expected_count(i);
        f_val = win_false(i);
        
        if e_val > 0
            acc_rate = (c_val / e_val) * 100;
        else
            acc_rate = 0;
        end
        
        % 绿色部分：确认正确
        if c_val > 0
            text(x, c_val / 2, num2str(c_val), ...
                'HorizontalAlignment', 'center', ...
                'Color', 'w', 'FontSize', 11, 'FontWeight', 'bold');
        end
        
        % 灰色部分：积累中/未确认
        if p_val > 0
            text(x, c_val + p_val / 2, num2str(p_val), ...
                'HorizontalAlignment', 'center', ...
                'Color', 'k', 'FontSize', 10, 'FontWeight', 'bold');
        end
        
        % 柱顶上方：总数 & 最终正确率
        if e_val > 0
            top_label = sprintf('总:%d\n%.1f%%', e_val, acc_rate);
            text(x, e_val + max(1, e_val*0.02), top_label, ... 
                'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom', ...
                'Color', [0 0.4 0], 'FontSize', 9, 'FontWeight', 'bold'); 
        end
            
        % 红线点右上方：错联
        if f_val > 0
            text(x + 0.8, f_val + max(0.5, e_val*0.02), sprintf('错联:%d', f_val), ...
                'Color', [0.9, 0.1, 0.1], 'FontSize', 11, 'FontWeight', 'bold');
        end
    end

    % ==========================================
    % 5. 格式化
    % ==========================================
    xticks(unique_times);
    xticklabels(arrayfun(@(x) sprintf('%.1fs', x), unique_times, 'UniformOutput', false));
    xtickangle(45);

    xlabel('数据链报文到达绝对时间 (s)', 'FontSize', 12, 'FontWeight', 'bold');
    ylabel('目标航迹数量 (个)', 'FontSize', 12, 'FontWeight', 'bold');
    title('体系级航迹关联正确率 (经过 M/N=2/3 滑窗过滤)', 'FontSize', 15, 'FontWeight', 'bold', 'Color', [0.1 0.1 0.4]);

   legend([h_bar(1), h_bar(2), h_bar(3), h_line], ...
        {'确认关联正确 (滑窗M≥2 且对象一致)', ...
         '滑窗未达标/断开 (处于安全挂起状态)', ...
         '错联目标占比', ...
         '错联趋势线'}, ...
        'Location', 'southwest', 'FontSize', 11);

    max_y = max([expected_count, win_false, 10]); 
    ylim([0, max_y * 1.15]); 
    xlim([max(0, unique_times(1)-4), unique_times(end)+4]);

    ax = gca;
    ax.YGrid = 'on'; ax.XGrid = 'off';
    ax.GridColor = [0.8 0.8 0.8]; ax.GridLineStyle = '--';

    hold off;
    fprintf('最终决策统计图表展示完成！\n');
end