function anim_data = animate_trajectories(ax3d, ax2d, ground_truth, sim_config)
% ANIMATE_TRAJECTORIES 预计算动画数据并初始化3D/2D坐标轴
%
% 预计算所有ENU坐标, 设置坐标轴静态元素(参考圈/十字线/图例),
% 返回 anim_data 供 draw_anim_frame 逐帧绘制
%
% 输入:
%   ax3d         - axes句柄, 3D可视化
%   ax2d         - axes句柄, 2D俯视图
%   ground_truth - struct, 真相数据
%   sim_config   - struct, 仿真配置
%
% 输出:
%   anim_data - struct:
%     .n_steps       - 总步数
%     .dt            - 步长
%     .n_targets     - 目标数
%     .own_enu       - [3 x n_steps] 本机ENU坐标
%     .tgt_enu       - {n_targets x 1} cell, 每项 [3 x n_steps]
%     .tgt_colors    - {n_targets x 1} cell, 每项 [1x3] RGB
%     .tgt_lines3d   - {n_targets x 1} 线型字符串
%     .tgt_names     - {n_targets x 1} 图例名
%     .h_own_line3d  - 本机3D线句柄
%     .h_own_line2d  - 本机2D线句柄
%     .h_own_head3d  - 本机3D当前位置marker
%     .h_own_head2d  - 本机2D当前位置marker
%     .h_tgt_line3d  - {n_targets x 1} 目标3D线句柄
%     .h_tgt_line2d  - {n_targets x 1} 目标2D线句柄
%     .h_tgt_head3d  - {n_targets x 1} 目标3D当前位置marker
%     .h_tgt_head2d  - {n_targets x 1} 目标2D当前位置marker
%     .h_time_txt3d  - 3D时间文本句柄
%     .h_time_txt2d  - 2D时间文本句柄
%     .ax3d, .ax2d   - axes句柄引用

    % ===== 参数提取 =====
    ref_lla  = sim_config.ref_lla;
    ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
    n_steps  = size(ground_truth.ownship_traj.pos_ecef, 2);
    n_targets = ground_truth.n_targets;
    dt = sim_config.dt;

    % 颜色定义
    affil_colors = {
        [0.9, 0.7, 0.0];   % 0=未知
        [0.9, 0.1, 0.1];   % 1=敌方
        [0.1, 0.7, 0.2];   % 2=我方
        [0.0, 0.7, 0.9];   % 3=民航
    };
    affil_names = {'未知', '敌方', '我方', '民航'};
    line_styles = {'-', '--', '-.'};
    motion_list = {'CV', 'CA', 'CT'};

    % ===== 预计算本机 ENU =====
    own_traj = ground_truth.ownship_traj;
    own_ned = zeros(3, n_steps);
    for k = 1:n_steps
        own_ned(:, k) = ecef_to_ned(own_traj.pos_ecef(:, k)', ref_ecef, ref_lla);
    end
    own_enu = [own_ned(2, :); own_ned(1, :); -own_ned(3, :)];  % [E; N; U]

    % ===== 预计算目标 ENU =====
    tgt_enu    = cell(n_targets, 1);
    tgt_colors = cell(n_targets, 1);
    tgt_ls     = cell(n_targets, 1);
    tgt_names  = cell(n_targets, 1);
    tgt_affiliations = zeros(1, n_targets);

    for ti = 1:n_targets
        tgt_traj = ground_truth.target_traj(ti);
        tgt_info = ground_truth.target_info(ti);

        tgt_ned = zeros(3, n_steps);
        for k = 1:n_steps
            tgt_ned(:, k) = ecef_to_ned(tgt_traj.pos_ecef(:, k)', ref_ecef, ref_lla);
        end
        tgt_enu{ti} = [tgt_ned(2, :); tgt_ned(1, :); -tgt_ned(3, :)];

        aidx = tgt_info.affiliation + 1;
        if aidx < 1 || aidx > 4, aidx = 1; end
        tgt_affiliations(ti) = aidx - 1;
        tgt_colors{ti} = affil_colors{aidx};

        tgt_motion = 'CV';
        if isfield(tgt_info, 'motion_model')
            tgt_motion = tgt_info.motion_model;
        end
        ls_idx = find(strcmp(motion_list, tgt_motion), 1);
        if isempty(ls_idx), ls_idx = 1; end
        tgt_ls{ti} = line_styles{ls_idx};

        tgt_names{ti} = sprintf('T%d %s (%s)', ...
            tgt_info.id, tgt_info.model_name, affil_names{aidx});
    end

    % 有界交叉场景的目标随本机前移。全局坐标会叠加本机航程，使本应
    % 正交的相对航迹表现为斜线；下方2D图改为本机相对局部视图以检查网格。
    two_d_local_view = n_targets > 0 && ...
        isfield(ground_truth.target_info, 'trajectory_mode') && ...
        all(strcmp({ground_truth.target_info.trajectory_mode}, 'relative_bounded'));
    own_enu_2d = own_enu;
    tgt_enu_2d = tgt_enu;
    if two_d_local_view
        own_enu_2d = zeros(size(own_enu));
        for ti = 1:n_targets
            tgt_enu_2d{ti} = tgt_enu{ti} - own_enu;
        end
    end

    % ===== 预计算地面雷达站 ENU =====
    gr_enu = [];  % [3 x n_gr] 每列为一个雷达站的ENU坐标
    gr_ids = [];
    if isfield(sim_config, 'ground_radars') && ~isempty(sim_config.ground_radars)
        n_gr = length(sim_config.ground_radars);
        gr_enu = zeros(3, n_gr);
        gr_ids = zeros(1, n_gr);
        for gi = 1:n_gr
            gr_lla  = sim_config.ground_radars(gi).pos_lla;
            gr_ecef = wgs84_to_ecef(gr_lla(1), gr_lla(2), gr_lla(3));
            gr_ned  = ecef_to_ned(gr_ecef', ref_ecef, ref_lla);
            gr_enu(:, gi) = [gr_ned(2); gr_ned(1); -gr_ned(3)];  % NED -> ENU
            gr_ids(gi) = sim_config.ground_radars(gi).id;
        end
    end

    % ===== 计算全局坐标范围 (用于设定坐标轴) =====
    all_e = own_enu(1, :);
    all_n = own_enu(2, :);
    all_u = own_enu(3, :);
    for ti = 1:n_targets
        all_e = [all_e, tgt_enu{ti}(1, :)]; %#ok<AGROW>
        all_n = [all_n, tgt_enu{ti}(2, :)]; %#ok<AGROW>
        all_u = [all_u, tgt_enu{ti}(3, :)]; %#ok<AGROW>
    end
    % 地面站水平位置纳入坐标范围 (只取水平分量)
    if ~isempty(gr_enu)
        all_e = [all_e, gr_enu(1, :)]; %#ok<AGROW>
        all_n = [all_n, gr_enu(2, :)]; %#ok<AGROW>
    end
    % 增大margin以容纳传感器范围显示 (最大传感器范围370km)
    % 如果场景较小, 至少留出50km的空间; 如果场景较大, 留出20%的边距
    data_range_xy = max(all_e) - min(all_e);
    margin_xy = max(50e3, data_range_xy * 0.2);
    margin_z  = max(500, (max(all_u) - min(all_u)) * 0.08);
    xlims = [min(all_e) - margin_xy, max(all_e) + margin_xy];
    ylims = [min(all_n) - margin_xy, max(all_n) + margin_xy];
    zlims = [min(0, min(all_u) - margin_z), max(all_u) + margin_z];
    % 保护性检查: 坐标轴范围必须是有限数且下界<上界
    if ~all(isfinite(xlims)) || xlims(1) >= xlims(2), xlims = [-200e3, 200e3]; end
    if ~all(isfinite(ylims)) || ylims(1) >= ylims(2), ylims = [-200e3, 200e3]; end
    if ~all(isfinite(zlims)) || zlims(1) >= zlims(2), zlims = [0, 15000]; end

    xlims_2d = xlims;
    ylims_2d = ylims;
    if two_d_local_view
        [xlims_2d, ylims_2d] = local_crossing_view_limits(tgt_enu_2d);
    end

    % ===== 初始化 3D 坐标轴 =====
    cla(ax3d);
    hold(ax3d, 'on');
    grid(ax3d, 'on');
    set(ax3d, 'XLim', xlims, 'YLim', ylims, 'ZLim', zlims);
    xlabel(ax3d, '东向 E (m)', 'FontSize', 10);
    ylabel(ax3d, '北向 N (m)', 'FontSize', 10);
    zlabel(ax3d, '高度 U (m)', 'FontSize', 10);
    view(ax3d, 30, 25);

    % 地面参考面
    patch(ax3d, [xlims(1) xlims(2) xlims(2) xlims(1)], ...
                [ylims(1) ylims(1) ylims(2) ylims(2)], ...
                [0 0 0 0], ...
                [0.85, 0.9, 0.85], 'FaceAlpha', 0.12, 'EdgeColor', 'none', ...
                'HandleVisibility', 'off');

    % 起点标记 (静态)
    plot3(ax3d, own_enu(1,1), own_enu(2,1), own_enu(3,1), ...
        'p', 'MarkerSize', 14, 'MarkerFaceColor', [0,0.3,0.9], ...
        'MarkerEdgeColor', 'k', 'HandleVisibility', 'off');
    text(ax3d, own_enu(1,1), own_enu(2,1), own_enu(3,1)+200, ...
        '本机起点', 'FontSize', 8, 'FontWeight', 'bold', ...
        'Color', [0,0.3,0.9], 'HorizontalAlignment', 'center');
    for ti = 1:n_targets
        plot3(ax3d, tgt_enu{ti}(1,1), tgt_enu{ti}(2,1), tgt_enu{ti}(3,1), ...
            'o', 'MarkerSize', 8, 'MarkerFaceColor', tgt_colors{ti}, ...
            'MarkerEdgeColor', 'k', 'HandleVisibility', 'off');
        tinfo = ground_truth.target_info(ti);
        if n_targets <= 8
            text(ax3d, tgt_enu{ti}(1,1), tgt_enu{ti}(2,1), tgt_enu{ti}(3,1)+200, ...
                sprintf('T%d %s', tinfo.id, tinfo.model_name), ...
                'FontSize', 7, 'Color', tgt_colors{ti}, 'FontWeight', 'bold', ...
                'HorizontalAlignment', 'center');
        end
    end

    % 地面雷达站标记 (3D, 静态)
    % 注意: ref_lla 高度为本机高度, 地面站实际在较低海拔
    % 因此使用固定可见塔高绘制, 避免因高度差导致marker不可见
    gr_color = [0.85, 0.45, 0.0];  % 橙色
    gr_tower_h = max(500, (zlims(2) - zlims(1)) * 0.08);  % 雷达塔可见高度
    if ~isempty(gr_enu)
        for gi = 1:size(gr_enu, 2)
            gx = gr_enu(1, gi); gy = gr_enu(2, gi);
            gr_alt = sim_config.ground_radars(gi).pos_lla(3);  % 海拔高度 (m)
            % 雷达塔: 从参考平面(z=0)向上绘制至可见高度
            plot3(ax3d, [gx gx], [gy gy], [0 gr_tower_h], '-', ...
                'Color', gr_color, 'LineWidth', 2.5, 'HandleVisibility', 'off');
            % 底部: 地面三角标记
            plot3(ax3d, gx, gy, 0, 'v', ...
                'MarkerSize', 14, 'MarkerFaceColor', gr_color, ...
                'MarkerEdgeColor', 'k', ...
                'HandleVisibility', 'off');
            % 顶部: 雷达天线标记 (小圆点)
            plot3(ax3d, gx, gy, gr_tower_h, 's', ...
                'MarkerSize', 8, 'MarkerFaceColor', [1,1,0.3], ...
                'MarkerEdgeColor', gr_color, 'HandleVisibility', 'off');
            text(ax3d, gx, gy, gr_tower_h * 1.08, ...
                sprintf('GR%d\n(%.0fm)', gr_ids(gi), gr_alt), ...
                'FontSize', 8, 'FontWeight', 'bold', 'Color', gr_color, ...
                'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom');
        end
    end

    % 动态线条和当前位置marker (初始为空)
    h_own_line3d = plot3(ax3d, NaN, NaN, NaN, '-', ...
        'Color', [0,0.3,0.9], 'LineWidth', 2.5, 'DisplayName', '本机');
    h_own_head3d = plot3(ax3d, NaN, NaN, NaN, 'o', ...
        'MarkerSize', 10, 'MarkerFaceColor', [0,0.3,0.9], ...
        'MarkerEdgeColor', 'w', 'LineWidth', 1.5, 'HandleVisibility', 'off');

    h_tgt_line3d = cell(n_targets, 1);
    h_tgt_head3d = cell(n_targets, 1);
    h_truth_legend3d = gobjects(0);
    % 目标较多时按敌我汇总图例，避免20个条目遮挡轨迹主体。
    if n_targets > 8
        h_truth_legend3d = gobjects(1, 2);
        h_truth_legend3d(1) = plot3(ax3d, NaN, NaN, NaN, '-', 'Color', affil_colors{2}, ...
            'LineWidth', 2, 'DisplayName', '敌方目标');
        h_truth_legend3d(2) = plot3(ax3d, NaN, NaN, NaN, '-', 'Color', affil_colors{3}, ...
            'LineWidth', 2, 'DisplayName', '我方目标');
        max_target_legend_entries = 0;
    else
        max_target_legend_entries = 48;  % R2022a 自动图例最多50项
    end
    for ti = 1:n_targets
        legend_visibility = 'on';
        if ti > max_target_legend_entries
            legend_visibility = 'off';
        end
        h_tgt_line3d{ti} = plot3(ax3d, NaN, NaN, NaN, tgt_ls{ti}, ...
            'Color', tgt_colors{ti}, 'LineWidth', 2, 'DisplayName', tgt_names{ti}, ...
            'HandleVisibility', legend_visibility);
        h_tgt_head3d{ti} = plot3(ax3d, NaN, NaN, NaN, 'o', ...
            'MarkerSize', 8, 'MarkerFaceColor', tgt_colors{ti}, ...
            'MarkerEdgeColor', 'w', 'LineWidth', 1.5, 'HandleVisibility', 'off');
    end
    % R2022a 的 UIAxes 不支持 legend(ax, handles, labels, ...)，该调用会
    % 返回 0x0 GraphicsPlaceholder。使用 DisplayName + show 兼容创建图例。
    lg3d = legend(ax3d, 'show', 'Location', 'northeast', 'FontSize', 7);
    configure_legend(lg3d);

    % 时间文本
    if two_d_local_view
        h_time_txt3d = title(ax3d, '3D全局轨迹（含本机前飞）  t = 0.0s', ...
            'FontSize', 12, 'FontWeight', 'bold');
    else
        h_time_txt3d = title(ax3d, 't = 0.0s', 'FontSize', 12, 'FontWeight', 'bold');
    end

    rotate3d(ax3d, 'on');

    % ===== 初始化 2D 坐标轴 =====
    cla(ax2d);
    hold(ax2d, 'on');
    grid(ax2d, 'on');
    if two_d_local_view
        axis(ax2d, 'equal');
        xlabel(ax2d, '相对东向 E (m)', 'FontSize', 10);
        ylabel(ax2d, '相对北向 N (m)', 'FontSize', 10);
    else
        % 普通全景图优先填满下方宽面板，避免长航程场景被等比例坐标压窄。
        axis(ax2d, 'normal');
        xlabel(ax2d, '东向 E (m)', 'FontSize', 10);
        ylabel(ax2d, '北向 N (m)', 'FontSize', 10);
    end
    set(ax2d, 'XLim', xlims_2d, 'YLim', ylims_2d);

    if ~two_d_local_view
        % 距离标尺圈和方位十字线仅在全景图中绘制。
        own_e0 = own_enu_2d(1, 1);
        own_n0 = own_enu_2d(2, 1);
        max_range = max(sqrt((all_e - own_e0).^2 + (all_n - own_n0).^2));
        ring_radii = compute_ring_radii_anim(max_range);
        theta = linspace(0, 2*pi, 180);
        for ri = 1:length(ring_radii)
            rv = ring_radii(ri);
            plot(ax2d, own_e0 + rv*cos(theta), own_n0 + rv*sin(theta), ':', ...
                'Color', [0.6,0.6,0.6], 'LineWidth', 0.5, ...
                'HandleVisibility', 'off');
            text(ax2d, own_e0 + rv, own_n0, sprintf('%.0fkm', rv/1000), ...
                'FontSize', 7, 'Color', [0.5,0.5,0.5], ...
                'HorizontalAlignment', 'left', 'VerticalAlignment', 'bottom');
        end

        r_max = max_range * 1.1;
        plot(ax2d, [own_e0, own_e0], [own_n0 - r_max, own_n0 + r_max], ':', ...
            'Color', [0.7,0.7,0.7], 'LineWidth', 0.5, ...
            'HandleVisibility', 'off');
        plot(ax2d, [own_e0 - r_max, own_e0 + r_max], [own_n0, own_n0], ':', ...
            'Color', [0.7,0.7,0.7], 'LineWidth', 0.5, ...
            'HandleVisibility', 'off');
        text(ax2d, own_e0, own_n0 + r_max*0.97, 'N', 'FontSize', 10, ...
            'FontWeight', 'bold', 'Color', [0.4,0.4,0.4], ...
            'HorizontalAlignment', 'center');
        text(ax2d, own_e0 + r_max*0.97, own_n0, 'E', 'FontSize', 10, ...
            'FontWeight', 'bold', 'Color', [0.4,0.4,0.4], ...
            'HorizontalAlignment', 'left');

        plot(ax2d, own_enu_2d(1,1), own_enu_2d(2,1), 'p', ...
            'MarkerSize', 12, 'MarkerFaceColor', [0,0.3,0.9], ...
            'MarkerEdgeColor', 'k', 'HandleVisibility', 'off');
        text(ax2d, own_enu_2d(1,1), own_enu_2d(2,1)+600, ...
            sprintf('本机 H=%.0fm', own_enu_2d(3,1)), ...
            'FontSize', 7, 'FontWeight', 'bold', 'Color', [0,0.3,0.9], ...
            'HorizontalAlignment', 'center');
    end
    for ti = 1:n_targets
        tinfo = ground_truth.target_info(ti);
        plot(ax2d, tgt_enu_2d{ti}(1,1), tgt_enu_2d{ti}(2,1), 'o', ...
            'MarkerSize', 7, 'MarkerFaceColor', tgt_colors{ti}, ...
            'MarkerEdgeColor', 'k', 'HandleVisibility', 'off');
        if n_targets <= 8
            text(ax2d, tgt_enu_2d{ti}(1,1), tgt_enu_2d{ti}(2,1)+500, ...
                sprintf('T%d %s\nH=%.0fm', tinfo.id, tinfo.model_name, tgt_enu_2d{ti}(3,1)), ...
                'FontSize', 6, 'Color', tgt_colors{ti}, 'FontWeight', 'bold', ...
                'HorizontalAlignment', 'center');
        end
    end

    % 地面雷达站标记 (2D, 静态)
    h_gr_first = [];  % 初始为空, 确保 &&/ishandle 不会收到 gobjects(0)
    if ~two_d_local_view && ~isempty(gr_enu)
        for gi = 1:size(gr_enu, 2)
            gx = gr_enu(1, gi); gy = gr_enu(2, gi);
            gr_max_r = 350e3;  % 默认覆盖圈半径
            if isfield(sim_config.ground_radars(gi), 'params') && ...
               isfield(sim_config.ground_radars(gi).params, 'max_range')
                gr_max_r = sim_config.ground_radars(gi).params.max_range;
            end
            % 覆盖范围虚线圈
            theta_c = linspace(0, 2*pi, 180);
            plot(ax2d, gx + gr_max_r*cos(theta_c), gy + gr_max_r*sin(theta_c), '--', ...
                'Color', [0.85, 0.45, 0.0], 'LineWidth', 0.8, 'HandleVisibility', 'off');
            % 站点marker (首个加入图例)
            if gi == 1
                h_gr_first = plot(ax2d, gx, gy, 'v', ...
                    'MarkerSize', 11, 'MarkerFaceColor', [0.85, 0.45, 0.0], ...
                    'MarkerEdgeColor', 'k', 'DisplayName', '地面雷达站');
            else
                plot(ax2d, gx, gy, 'v', ...
                    'MarkerSize', 11, 'MarkerFaceColor', [0.85, 0.45, 0.0], ...
                    'MarkerEdgeColor', 'k', 'HandleVisibility', 'off');
            end
            text(ax2d, gx, gy + 600, ...
                sprintf('GR%d\n覆盖%.0fkm', gr_ids(gi), gr_max_r/1000), ...
                'FontSize', 6.5, 'FontWeight', 'bold', 'Color', [0.85, 0.45, 0.0], ...
                'HorizontalAlignment', 'center');
        end
    end

    % 动态线条和marker (初始空)
    h_own_line2d = plot(ax2d, NaN, NaN, '-', 'Color', [0,0.3,0.9], 'LineWidth', 2.5, ...
        'DisplayName', '本机');
    h_own_head2d = plot(ax2d, NaN, NaN, 'o', 'MarkerSize', 9, ...
        'MarkerFaceColor', [0,0.3,0.9], 'MarkerEdgeColor', 'w', 'LineWidth', 1.5, ...
        'HandleVisibility', 'off');

    h_tgt_line2d = cell(n_targets, 1);
    h_tgt_head2d = cell(n_targets, 1);
    h_truth_legend2d = gobjects(0);
    if n_targets > 8
        h_truth_legend2d = gobjects(1, 2);
        h_truth_legend2d(1) = plot(ax2d, NaN, NaN, '-', 'Color', affil_colors{2}, ...
            'LineWidth', 2, 'DisplayName', '敌方目标');
        h_truth_legend2d(2) = plot(ax2d, NaN, NaN, '-', 'Color', affil_colors{3}, ...
            'LineWidth', 2, 'DisplayName', '我方目标');
    end
    for ti = 1:n_targets
        legend_visibility = 'on';
        if ti > max_target_legend_entries
            legend_visibility = 'off';
        end
        h_tgt_line2d{ti} = plot(ax2d, NaN, NaN, tgt_ls{ti}, ...
            'Color', tgt_colors{ti}, 'LineWidth', 2, 'DisplayName', tgt_names{ti}, ...
            'HandleVisibility', legend_visibility);
        h_tgt_head2d{ti} = plot(ax2d, NaN, NaN, 'o', 'MarkerSize', 7, ...
            'MarkerFaceColor', tgt_colors{ti}, 'MarkerEdgeColor', 'w', 'LineWidth', 1.5, ...
            'HandleVisibility', 'off');
    end
    lg2d = legend(ax2d, 'show', 'Location', 'northeast', 'FontSize', 7);
    configure_legend(lg2d);

    if two_d_local_view
        h_time_txt2d = title(ax2d, '目标交叉局部俯视图 (相对本机)  t = 0.0s', ...
            'FontSize', 11, 'FontWeight', 'bold');
    else
        h_time_txt2d = title(ax2d, 't = 0.0s', 'FontSize', 11, 'FontWeight', 'bold');
    end

    % ===== 组装输出 =====
    anim_data = struct();
    anim_data.n_steps     = n_steps;
    anim_data.dt          = dt;
    anim_data.t_total     = sim_config.t_total;
    anim_data.n_targets   = n_targets;
    anim_data.own_enu     = own_enu;
    anim_data.tgt_enu     = tgt_enu;
    anim_data.own_enu_2d  = own_enu_2d;
    anim_data.tgt_enu_2d  = tgt_enu_2d;
    anim_data.two_d_local_view = two_d_local_view;
    anim_data.tgt_colors  = tgt_colors;
    anim_data.tgt_ls      = tgt_ls;
    anim_data.tgt_names   = tgt_names;
    anim_data.tgt_affiliations = tgt_affiliations;

    anim_data.h_own_line3d = h_own_line3d;
    anim_data.h_own_line2d = h_own_line2d;
    anim_data.h_own_head3d = h_own_head3d;
    anim_data.h_own_head2d = h_own_head2d;
    anim_data.h_tgt_line3d = h_tgt_line3d;
    anim_data.h_tgt_line2d = h_tgt_line2d;
    anim_data.h_tgt_head3d = h_tgt_head3d;
    anim_data.h_tgt_head2d = h_tgt_head2d;
    anim_data.h_truth_legend3d = h_truth_legend3d;
    anim_data.h_truth_legend2d = h_truth_legend2d;
    anim_data.h_time_txt3d = h_time_txt3d;
    anim_data.h_time_txt2d = h_time_txt2d;
    anim_data.ax3d = ax3d;
    anim_data.ax2d = ax2d;

end

function [xlims, ylims] = local_crossing_view_limits(tgt_enu)
% 为棋盘交叉局部图预留横向宽画幅，保证1km网格不会被压成窄条。
    all_e = [];
    all_n = [];
    for ti = 1:numel(tgt_enu)
        all_e = [all_e, tgt_enu{ti}(1, :)]; %#ok<AGROW>
        all_n = [all_n, tgt_enu{ti}(2, :)]; %#ok<AGROW>
    end
    e_center = (min(all_e) + max(all_e)) / 2;
    n_center = (min(all_n) + max(all_n)) / 2;
    n_span = max(8e3, max(all_n) - min(all_n) + 2e3);
    e_span = max(16e3, 2.4 * n_span);
    xlims = e_center + [-0.5, 0.5] * e_span;
    ylims = n_center + [-0.5, 0.5] * n_span;
end

function configure_legend(lg)
%CONFIGURE_LEGEND 安全配置 UIAxes 图例，兼容旧版 MATLAB 的空返回值。
    if isempty(lg) || ~isvalid(lg)
        return;
    end
    if isprop(lg, 'AutoUpdate')
        lg.AutoUpdate = 'off';
    end
end

function radii = compute_ring_radii_anim(max_range)
% 根据最大距离计算标尺圈半径
    if max_range <= 0
        radii = [10000, 20000];
        return;
    end
    order = 10^floor(log10(max_range));
    step_val = order;
    if max_range / step_val > 6
        step_val = step_val * 2;
    elseif max_range / step_val < 2
        step_val = step_val / 2;
    end
    radii = step_val:step_val:max_range*1.1;
    if length(radii) > 8
        radii = radii(1:2:end);
    end
end

function cb_legend_click(~, evt)
% 点击图例条目时切换对应线的显示/隐藏
    h = evt.Peer;
    if ~isvalid(h)
        return;
    end
    if strcmp(h.Visible, 'on')
        h.Visible = 'off';
    else
        h.Visible = 'on';
    end
end
