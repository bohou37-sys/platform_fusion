function plot_3d_scene(ax, ground_truth, sim_config)
% PLOT_3D_SCENE 在指定Axes上绘制3D轨迹可视化
%
% 输入:
%   ax           - axes句柄, 绘图目标坐标轴
%   ground_truth - struct, 真相数据 (由run_ground_truth生成)
%   sim_config   - struct, 仿真配置
%
% 功能:
%   - 绘制本机轨迹 (蓝色粗线)
%   - 绘制各目标轨迹 (颜色区分敌我属性)
%   - 标注起点/终点
%   - 显示目标型号、类型信息
%   - NED → ENU 坐标转换 (X=东, Y=北, Z=上)

    % 清除当前坐标轴
    cla(ax);
    hold(ax, 'on');
    grid(ax, 'on');

    % 参考点 (用于ECEF→NED转换)
    ref_lla  = sim_config.ref_lla;
    ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));

    % 颜色定义 (按敌我属性)
    % 0=未知(黄色), 1=敌方(红色), 2=我方(绿色), 3=民航(青色)
    affil_colors = {
        [0.9, 0.7, 0.0];   % 未知 - 金黄
        [0.9, 0.1, 0.1];   % 敌方 - 红色
        [0.1, 0.7, 0.2];   % 我方 - 绿色
        [0.0, 0.7, 0.9];   % 民航 - 青色
    };
    affil_names = {'未知', '敌方', '我方', '民航'};

    % 运动模型标记符号
    motion_markers = struct('CV', 'o', 'CA', 's', 'CT', 'd');

    legend_entries = {};
    legend_handles = [];

    % ===== 绘制本机轨迹 =====
    own_traj = ground_truth.ownship_traj;
    n_steps = size(own_traj.pos_ecef, 2);

    % ECEF → NED (相对参考点)
    own_ned = zeros(3, n_steps);
    for k = 1:n_steps
        own_ned(:, k) = ecef_to_ned(own_traj.pos_ecef(:, k)', ref_ecef, ref_lla);
    end

    % NED → ENU: E=ned(2), N=ned(1), U=-ned(3)
    own_e = own_ned(2, :);
    own_n = own_ned(1, :);
    own_u = -own_ned(3, :);

    h_own = plot3(ax, own_e, own_n, own_u, '-', ...
        'Color', [0.0, 0.3, 0.9], 'LineWidth', 3);
    legend_handles(end+1) = h_own;
    legend_entries{end+1} = '本机';

    % 起点标记
    plot3(ax, own_e(1), own_n(1), own_u(1), ...
        'p', 'MarkerSize', 16, 'MarkerFaceColor', [0.0, 0.3, 0.9], ...
        'MarkerEdgeColor', 'k', 'LineWidth', 1);
    text(ax, own_e(1), own_n(1), own_u(1) + 200, ...
        '本机起点', 'FontSize', 9, 'FontWeight', 'bold', ...
        'Color', [0.0, 0.3, 0.9], 'HorizontalAlignment', 'center');

    % 终点箭头 (用三角标记)
    plot3(ax, own_e(end), own_n(end), own_u(end), ...
        '^', 'MarkerSize', 12, 'MarkerFaceColor', [0.0, 0.3, 0.9], ...
        'MarkerEdgeColor', 'k', 'LineWidth', 1);

    % ===== 绘制目标轨迹 =====
    n_targets = ground_truth.n_targets;

    for ti = 1:n_targets
        tgt_traj = ground_truth.target_traj(ti);
        tgt_info = ground_truth.target_info(ti);

        % ECEF → NED
        tgt_ned = zeros(3, n_steps);
        for k = 1:n_steps
            tgt_ned(:, k) = ecef_to_ned(tgt_traj.pos_ecef(:, k)', ref_ecef, ref_lla);
        end

        % NED → ENU
        tgt_e = tgt_ned(2, :);
        tgt_n = tgt_ned(1, :);
        tgt_u = -tgt_ned(3, :);

        % 颜色 (按敌我属性)
        affil_idx = tgt_info.affiliation + 1;  % 0-based → 1-based
        if affil_idx < 1 || affil_idx > 4
            affil_idx = 1;
        end
        clr = affil_colors{affil_idx};

        % 线型 (区分运动模型)
        line_styles = {'-', '--', '-.'};
        motion_list = {'CV', 'CA', 'CT'};
        tgt_motion = 'CV';  % 默认
        if isfield(tgt_info, 'motion_model')
            tgt_motion = tgt_info.motion_model;
        end
        ls_idx = find(strcmp(motion_list, tgt_motion), 1);
        if isempty(ls_idx), ls_idx = 1; end
        ls = line_styles{ls_idx};

        % 绘制轨迹
        h_tgt = plot3(ax, tgt_e, tgt_n, tgt_u, ls, ...
            'Color', clr, 'LineWidth', 2);
        legend_handles(end+1) = h_tgt; %#ok<AGROW>
        legend_entries{end+1} = sprintf('T%d %s (%s)', ...
            tgt_info.id, tgt_info.model_name, affil_names{affil_idx}); %#ok<AGROW>

        % 起点
        if isfield(motion_markers, tgt_motion)
            mk = motion_markers.(tgt_motion);
        else
            mk = 'o';
        end
        plot3(ax, tgt_e(1), tgt_n(1), tgt_u(1), ...
            mk, 'MarkerSize', 10, 'MarkerFaceColor', clr, ...
            'MarkerEdgeColor', 'k', 'LineWidth', 1);

        % 起点标签
        text(ax, tgt_e(1), tgt_n(1), tgt_u(1) + 200, ...
            sprintf('T%d %s', tgt_info.id, tgt_info.model_name), ...
            'FontSize', 8, 'Color', clr, 'FontWeight', 'bold', ...
            'HorizontalAlignment', 'center');

        % 终点
        plot3(ax, tgt_e(end), tgt_n(end), tgt_u(end), ...
            '^', 'MarkerSize', 8, 'MarkerFaceColor', clr, ...
            'MarkerEdgeColor', 'k', 'LineWidth', 1);

        % 沿轨迹添加时间戳标记 (每隔约20%的时间)
        n_marks = 5;
        mark_interval = max(1, floor(n_steps / n_marks));
        for mi = mark_interval:mark_interval:n_steps-mark_interval
            plot3(ax, tgt_e(mi), tgt_n(mi), tgt_u(mi), ...
                '.', 'MarkerSize', 8, 'Color', clr);
        end
    end

    % ===== 坐标轴设置 =====
    xlabel(ax, '东向 E (m)', 'FontSize', 11);
    ylabel(ax, '北向 N (m)', 'FontSize', 11);
    zlabel(ax, '高度 U (m)', 'FontSize', 11);
    title(ax, sprintf('3D轨迹可视化 (%.0fs, %d个目标)', ...
        sim_config.t_total, n_targets), 'FontSize', 13, 'FontWeight', 'bold');

    % 图例
    legend(ax, legend_handles, legend_entries, ...
        'Location', 'northeast', 'FontSize', 8);

    % 视角
    view(ax, 30, 25);
    axis(ax, 'equal');

    % 地面参考网格 (在最低高度处画一个半透明平面)
    % 获取所有轨迹范围
    xl = get(ax, 'XLim');
    yl = get(ax, 'YLim');
    zl = get(ax, 'ZLim');

    % 微调Z轴范围以确保地面可见
    if zl(1) > 0
        zl(1) = 0;
        set(ax, 'ZLim', zl);
    end

    % 添加地面参考面 (z=0)
    patch(ax, [xl(1) xl(2) xl(2) xl(1)], ...
              [yl(1) yl(1) yl(2) yl(2)], ...
              [0 0 0 0], ...
              [0.85, 0.9, 0.85], 'FaceAlpha', 0.15, 'EdgeColor', 'none');

    hold(ax, 'off');
    rotate3d(ax, 'on');

end
