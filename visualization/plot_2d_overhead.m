function plot_2d_overhead(ax, ground_truth, sim_config)
% PLOT_2D_OVERHEAD 上帝视角2D俯视图 (ENU平面投影)
%
% 绘制整个空域的鸟瞰俯视图, 显示所有轨迹在水平面上的投影,
% 并用颜色圈标注高度信息
%
% 输入:
%   ax           - axes句柄, 绘图目标坐标轴
%   ground_truth - struct, 真相数据 (由run_ground_truth生成)
%   sim_config   - struct, 仿真配置
%
% 特点:
%   - 2D俯视: X=东向(E), Y=北向(N)
%   - 起点/终点标注
%   - 高度用文字标注
%   - 距离标尺圈 (以本机起点为圆心)
%   - 方位角刻度

    cla(ax);
    hold(ax, 'on');
    grid(ax, 'on');
    axis(ax, 'equal');

    % 参考点
    ref_lla  = sim_config.ref_lla;
    ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));

    % 颜色定义 (按敌我属性)
    affil_colors = {
        [0.9, 0.7, 0.0];   % 未知 - 金黄
        [0.9, 0.1, 0.1];   % 敌方 - 红色
        [0.1, 0.7, 0.2];   % 我方 - 绿色
        [0.0, 0.7, 0.9];   % 民航 - 青色
    };
    affil_names = {'未知', '敌方', '我方', '民航'};

    legend_entries = {};
    legend_handles = [];

    % ===== 本机轨迹 =====
    own_traj = ground_truth.ownship_traj;
    n_steps = size(own_traj.pos_ecef, 2);

    own_ned = zeros(3, n_steps);
    for k = 1:n_steps
        own_ned(:, k) = ecef_to_ned(own_traj.pos_ecef(:, k)', ref_ecef, ref_lla);
    end
    own_e = own_ned(2, :);   % 东向
    own_n = own_ned(1, :);   % 北向
    own_u = -own_ned(3, :);  % 高度

    % 绘制本机轨迹
    h_own = plot(ax, own_e, own_n, '-', ...
        'Color', [0.0, 0.3, 0.9], 'LineWidth', 2.5);
    legend_handles(end+1) = h_own;
    legend_entries{end+1} = sprintf('本机 (%.0fm)', own_u(1));

    % 起点
    plot(ax, own_e(1), own_n(1), 'p', ...
        'MarkerSize', 14, 'MarkerFaceColor', [0.0, 0.3, 0.9], ...
        'MarkerEdgeColor', 'k', 'LineWidth', 1);
    text(ax, own_e(1), own_n(1) + 800, ...
        sprintf('本机 H=%.0fm', own_u(1)), ...
        'FontSize', 8, 'FontWeight', 'bold', ...
        'Color', [0.0, 0.3, 0.9], 'HorizontalAlignment', 'center');

    % 终点 (箭头方向)
    plot(ax, own_e(end), own_n(end), '^', ...
        'MarkerSize', 10, 'MarkerFaceColor', [0.0, 0.3, 0.9], ...
        'MarkerEdgeColor', 'k', 'LineWidth', 1);

    % 记录本机起点 (用于距离标尺圈)
    own_e0 = own_e(1);
    own_n0 = own_n(1);

    % ===== 目标轨迹 =====
    n_targets = ground_truth.n_targets;
    max_range = 0;  % 记录最远距离

    for ti = 1:n_targets
        tgt_traj = ground_truth.target_traj(ti);
        tgt_info = ground_truth.target_info(ti);

        tgt_ned = zeros(3, n_steps);
        for k = 1:n_steps
            tgt_ned(:, k) = ecef_to_ned(tgt_traj.pos_ecef(:, k)', ref_ecef, ref_lla);
        end
        tgt_e = tgt_ned(2, :);
        tgt_n = tgt_ned(1, :);
        tgt_u = -tgt_ned(3, :);

        % 颜色
        affil_idx = tgt_info.affiliation + 1;
        if affil_idx < 1 || affil_idx > 4, affil_idx = 1; end
        clr = affil_colors{affil_idx};

        % 线型
        line_styles = {'-', '--', '-.'};
        motion_list = {'CV', 'CA', 'CT'};
        tgt_motion = 'CV';
        if isfield(tgt_info, 'motion_model')
            tgt_motion = tgt_info.motion_model;
        end
        ls_idx = find(strcmp(motion_list, tgt_motion), 1);
        if isempty(ls_idx), ls_idx = 1; end
        ls = line_styles{ls_idx};

        % 绘制轨迹
        h_tgt = plot(ax, tgt_e, tgt_n, ls, 'Color', clr, 'LineWidth', 2);
        legend_handles(end+1) = h_tgt; %#ok<AGROW>
        legend_entries{end+1} = sprintf('T%d %s (%s)', ...
            tgt_info.id, tgt_info.model_name, affil_names{affil_idx}); %#ok<AGROW>

        % 起点标记
        plot(ax, tgt_e(1), tgt_n(1), 'o', ...
            'MarkerSize', 8, 'MarkerFaceColor', clr, ...
            'MarkerEdgeColor', 'k', 'LineWidth', 1);
        text(ax, tgt_e(1), tgt_n(1) + 600, ...
            sprintf('T%d %s\nH=%.0fm', tgt_info.id, tgt_info.model_name, tgt_u(1)), ...
            'FontSize', 7, 'Color', clr, 'FontWeight', 'bold', ...
            'HorizontalAlignment', 'center');

        % 终点
        plot(ax, tgt_e(end), tgt_n(end), '^', ...
            'MarkerSize', 7, 'MarkerFaceColor', clr, ...
            'MarkerEdgeColor', 'k', 'LineWidth', 1);

        % 沿轨迹标记 (每20%)
        mark_interval = max(1, floor(n_steps / 5));
        for mi = mark_interval:mark_interval:n_steps-mark_interval
            plot(ax, tgt_e(mi), tgt_n(mi), '.', 'MarkerSize', 6, 'Color', clr);
        end

        % 更新最远距离
        tgt_dist = sqrt((tgt_e - own_e0).^2 + (tgt_n - own_n0).^2);
        max_range = max(max_range, max(tgt_dist));
    end

    % 本机自身最远距离
    own_dist = sqrt((own_e - own_e0).^2 + (own_n - own_n0).^2);
    max_range = max(max_range, max(own_dist));

    % ===== 距离标尺圈 (以本机起点为圆心) =====
    ring_radii = compute_ring_radii(max_range);
    theta = linspace(0, 2*pi, 180);
    for ri = 1:length(ring_radii)
        r = ring_radii(ri);
        plot(ax, own_e0 + r*cos(theta), own_n0 + r*sin(theta), ':', ...
            'Color', [0.6, 0.6, 0.6], 'LineWidth', 0.5);
        % 距离标注 (在右侧)
        text(ax, own_e0 + r, own_n0, sprintf('%.0fkm', r/1000), ...
            'FontSize', 7, 'Color', [0.5, 0.5, 0.5], ...
            'HorizontalAlignment', 'left', 'VerticalAlignment', 'bottom');
    end

    % ===== 方位角十字线 =====
    r_max = max_range * 1.1;
    plot(ax, [own_e0, own_e0], [own_n0 - r_max, own_n0 + r_max], ':', ...
        'Color', [0.7, 0.7, 0.7], 'LineWidth', 0.5);
    plot(ax, [own_e0 - r_max, own_e0 + r_max], [own_n0, own_n0], ':', ...
        'Color', [0.7, 0.7, 0.7], 'LineWidth', 0.5);
    text(ax, own_e0, own_n0 + r_max*0.98, 'N', ...
        'FontSize', 10, 'FontWeight', 'bold', 'Color', [0.4,0.4,0.4], ...
        'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom');
    text(ax, own_e0 + r_max*0.98, own_n0, 'E', ...
        'FontSize', 10, 'FontWeight', 'bold', 'Color', [0.4,0.4,0.4], ...
        'HorizontalAlignment', 'left', 'VerticalAlignment', 'middle');

    % ===== 坐标轴 =====
    xlabel(ax, '东向 E (m)', 'FontSize', 10);
    ylabel(ax, '北向 N (m)', 'FontSize', 10);
    title(ax, sprintf('空域俯视图 (%.0fs, %d目标, 参考点: %.2f°N %.2f°E)', ...
        sim_config.t_total, n_targets, ref_lla(1), ref_lla(2)), ...
        'FontSize', 11, 'FontWeight', 'bold');

    legend(ax, legend_handles, legend_entries, ...
        'Location', 'northeast', 'FontSize', 7);

    hold(ax, 'off');

end

function radii = compute_ring_radii(max_range)
% 根据最大距离计算合理的标尺圈半径
    if max_range <= 0
        radii = [10000, 20000];
        return;
    end
    % 选择合理的间距
    order = 10^floor(log10(max_range));
    step = order;
    if max_range / step > 6
        step = step * 2;
    elseif max_range / step < 2
        step = step / 2;
    end
    radii = step:step:max_range*1.1;
    if length(radii) > 8
        radii = radii(1:2:end);  % 间隔取
    end
    if isempty(radii)
        radii = max_range;
    end
end
