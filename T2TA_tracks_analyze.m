function plot_track_gantt(mat_file_path)
    addpath(genpath(pwd));
% PLOT_TRACK_GANTT 航迹生命周期甘特图与航迹的 3D 空间展示
    
    % ==========================================
    % ★ 绘图样式参数
    % ==========================================
    MACRO_LINE_WIDTH     = 4.5;    
    MACRO_MARKER_SIZE    = 12;     
    REJECTED_MARKER_SIZE = 10;     

    % --- 1. 数据加载 ---
    if nargin < 1
        mat_file_path = fullfile('results', 't2tf_micro_log.mat');
    end
    if ~exist(mat_file_path, 'file')
        error('未找到日志文件: %s。请确认已运行最新版的仿真程序。', mat_file_path);
    end
    
    data = load(mat_file_path);
    logs = data.t2tf_micro_logs;
    
    % ★ 加载真值数据 (用于 3D 绘制与起点标记)
    res_file = fullfile('results', 'sim_results_lite.mat');
    if exist(res_file, 'file')
        data_lite = load(res_file);
        gt = data_lite.lite_results.ground_truth;
        sim_config = data_lite.lite_results.sim_config;
    else
        error('未找到 sim_results_lite.mat，无法绘制上帝视角真值！请先运行仿真。');
    end

    % --- 2. 构建 UI 界面 ---
    fig = uifigure('Name', '体系级航迹关联结果分析', 'Position', [50, 50, 1400, 850], 'Color', 'w');
    main_layout = uigridlayout(fig, [2, 1], 'RowHeight', {'3x', '2x'}, 'Padding', [15 15 15 15]);
    
    tg_macro = uitabgroup(main_layout);
    tg_macro.Layout.Row = 1; tg_macro.Layout.Column = 1;
    
    pnl_micro = uipanel(main_layout, 'Title', '目标关联判定细节与空间多选', 'FontSize', 12, 'FontWeight', 'bold', 'BackgroundColor', '#F8F9FA');
    pnl_micro.Layout.Row = 2; pnl_micro.Layout.Column = 1;
    
    % ★ 升级: [2, 2] -> [2, 3] 以容纳多选表格
    grid_micro = uigridlayout(pnl_micro, [2, 3], 'RowHeight', {35, '1x'}, 'ColumnWidth', {'1x', 160, 160}, 'Padding', [5 5 5 5]);
    lbl_title = uilabel(grid_micro, 'Text', '请在上方选择航迹...', 'FontSize', 13, 'FontColor', [0 0.3 0.6], 'FontWeight', 'bold');
    lbl_title.Layout.Row = 1; lbl_title.Layout.Column = 1;
    
    u_ids = unique([logs.true_id]);
    max_t = max([logs.time]);

    % ★ 升级: 插入目标多选表格
    tbl_targets = uitable(grid_micro);
    tbl_targets.Layout.Row = [1 2]; tbl_targets.Layout.Column = 2;
    tbl_targets.ColumnName = {'✔', '物理目标'};
    tbl_targets.ColumnWidth = {30, '1x'};
    tbl_targets.RowName = {};
    tbl_targets.ColumnEditable = [true, false];
    
    t_data = cell(length(u_ids), 2);
    for i = 1:length(u_ids)
        t_data{i, 1} = false; 
        t_data{i, 2} = sprintf('目标 T%d', u_ids(i));
    end
    tbl_targets.Data = t_data;
    tbl_targets.UserData = u_ids; 

    btn_3d = uibutton(grid_micro, 'Text', '🌐 展示三维航迹', 'FontSize', 13, 'FontWeight', 'bold', 'BackgroundColor', '#D95319', 'FontColor', 'w');
    btn_3d.Layout.Row = [1 2]; btn_3d.Layout.Column = 3;
    btn_3d.Enable = 'off';
    
    tbl_targets.CellEditCallback = @(src, event) update_btn_state(src, btn_3d);
    
    ax_micro = uiaxes(grid_micro);
    ax_micro.Layout.Row = 2; ax_micro.Layout.Column = 1;
    hold(ax_micro, 'on'); grid(ax_micro, 'on');

    function update_btn_state(tbl, btn)
        if any(cell2mat(tbl.Data(:, 1))), btn.Enable = 'on'; else, btn.Enable = 'off'; end
    end

    % --- 3. 绘制上半部分 (分页宏观线段聚类图) ---
    CHUNK_SIZE = 25; 
    n_chunks = ceil(length(u_ids) / CHUNK_SIZE);
    ax_macros = gobjects(n_chunks, 1);
    chunk_id_list = cell(n_chunks, 1);
    
    for k = 1:n_chunks
        s_idx = (k-1)*CHUNK_SIZE + 1;
        e_idx = min(k*CHUNK_SIZE, length(u_ids));
        c_ids = u_ids(s_idx:e_idx);
        chunk_id_list{k} = c_ids;
        
        t = uitab(tg_macro, 'Title', sprintf('目标 %d ~ %d', min(c_ids), max(c_ids)), 'BackgroundColor', 'w');
        ax = uiaxes(uigridlayout(t, [1, 1], 'Padding', [0 0 0 0]));
        ax.Layout.Row = 1; ax.Layout.Column = 1;
        hold(ax, 'on'); grid(ax, 'on'); 

        for i = 1:length(c_ids)
            plot(ax, [0, max_t+5], [c_ids(i), c_ids(i)], '-', 'Color', [0.9, 0.9, 0.9], 'LineWidth', 1, 'HitTest', 'off');
        end

        for i = 1:length(c_ids)
            tid = c_ids(i);
            sub_logs = logs([logs.true_id] == tid);
            [~, sort_idx] = sort([sub_logs.time]);
            sub_logs = sub_logs(sort_idx);
            
            for e = 1:length(sub_logs)
                if strcmp(sub_logs(e).status, 'correct')
                    num_hits = length(strfind(sub_logs(e).window_str, '✅'));
                    if num_hits >= 2
                        sub_logs(e).disp_status = 'confirmed';    
                    else
                        sub_logs(e).disp_status = 'establishing'; 
                    end
                else
                    sub_logs(e).disp_status = sub_logs(e).status;
                end
            end
            
            idx = 1;
            while idx <= length(sub_logs)
                start_idx = idx;
                while idx < length(sub_logs) && ...
                      sub_logs(idx+1).time - sub_logs(idx).time <= 8.5 && ...
                      strcmp(sub_logs(idx+1).disp_status, sub_logs(start_idx).disp_status) && ...
                      sub_logs(idx+1).platform_id == sub_logs(start_idx).platform_id && ...
                      sub_logs(idx+1).ground_id == sub_logs(start_idx).ground_id
                    idx = idx + 1;
                end
                
                T = [sub_logs(start_idx:idx).time];
                Y = repmat(tid, 1, length(T));
                
                ls = '-'; if length(T) == 1, ls = 'none'; end
                
                if strcmp(sub_logs(start_idx).disp_status, 'confirmed')
                    plot(ax, T, Y, 'Color', [0.2 0.8 0.2], 'LineStyle', ls, 'Marker', '.', 'LineWidth', MACRO_LINE_WIDTH, 'MarkerSize', MACRO_MARKER_SIZE, 'HitTest', 'off');
                elseif strcmp(sub_logs(start_idx).disp_status, 'establishing')
                    if length(T) > 1, ls = '--'; end
                    plot(ax, T, Y, 'Color', [0.9 0.5 0.1], 'LineStyle', ls, 'Marker', '.', 'LineWidth', 2.5, 'MarkerSize', MACRO_MARKER_SIZE, 'HitTest', 'off');
                elseif strcmp(sub_logs(start_idx).disp_status, 'false_alarm')
                    plot(ax, T, Y, 'x', 'Color', [0.9 0.1 0.1], 'LineWidth', 2.5, 'MarkerSize', MACRO_MARKER_SIZE+2, 'HitTest', 'off');
                elseif strcmp(sub_logs(start_idx).disp_status, 'rejected')
                    plot(ax, T, Y, '.', 'Color', [0.4 0.4 0.4], 'MarkerSize', REJECTED_MARKER_SIZE, 'HitTest', 'off');
                end
                idx = idx + 1;
            end
        end
        
        ax.YDir = 'reverse'; ax.YTick = c_ids; 
        ylim(ax, [min(c_ids)-1, max(c_ids)+1]); xlim(ax, [0, max_t+5]);
        xlabel(ax, '仿真时间 (s)', 'FontWeight', 'bold'); ylabel(ax, '真实目标 ID (True ID)', 'FontWeight', 'bold');
        
        h_c = plot(ax, NaN, NaN, 'Color', [0.2 0.8 0.2], 'LineStyle', '-', 'Marker', '.', 'LineWidth', MACRO_LINE_WIDTH, 'MarkerSize', MACRO_MARKER_SIZE);
        h_e = plot(ax, NaN, NaN, 'Color', [0.9 0.5 0.1], 'LineStyle', '--', 'Marker', '.', 'LineWidth', 2.5, 'MarkerSize', MACRO_MARKER_SIZE);
        h_f = plot(ax, NaN, NaN, 'x', 'Color', [0.9 0.1 0.1], 'LineWidth', 2.5, 'MarkerSize', MACRO_MARKER_SIZE+2);
        h_r = plot(ax, NaN, NaN, '.', 'Color', [0.4 0.4 0.4], 'MarkerSize', REJECTED_MARKER_SIZE);
        legend(ax, [h_c, h_e, h_f, h_r], {'正式融合 (达标)', '启动期 (单帧命中)', '虚警错联', '门限拒绝'}, 'Location', 'northeast', 'FontSize', 10);
        ax_macros(k) = ax;
    end

    % --- 4. 界面交互绑定 ---
    % 初始状态
    current_selected_tid = u_ids(1);
    t_data{1, 1} = true;
    tbl_targets.Data = t_data;
    btn_3d.Enable = 'on';
    update_micro_view(ax_micro, lbl_title, btn_3d, logs, current_selected_tid);
    
    set(fig, 'WindowButtonDownFcn', @(src, event) captureClick(src, tg_macro, ax_macros, chunk_id_list, ax_micro, lbl_title, btn_3d, logs, tbl_targets));
    
    % ★ 升级: 从表格读取选中的目标列表，传递给 3D 绘图
    btn_3d.ButtonPushedFcn = @(src, event) open_3d_viewer_from_table(tbl_targets, logs, gt, sim_config);

    function captureClick(~, tg_macro, ax_macros, chunk_id_list, ax_micro, lbl_title, btn_3d, logs, tbl_targets)
        active_idx = find(tg_macro.Children == tg_macro.SelectedTab, 1);
        if isempty(active_idx), return; end
        ax_macro = ax_macros(active_idx);
        c_ids = chunk_id_list{active_idx};
        cp = ax_macro.CurrentPoint; clk_x = cp(1,1); clk_y = cp(1,2);
        xl = ax_macro.XLim; yl = ax_macro.YLim;
        if clk_x < xl(1) || clk_x > xl(2) || clk_y < yl(1) || clk_y > yl(2), return; end
        
        [~, min_idx] = min(abs(c_ids - clk_y));
        clicked_tid = c_ids(min_idx);
        
        % ★ 更新表格勾选状态并滚动
        t_data_now = tbl_targets.Data;
        t_data_now(:, 1) = {false}; 
        row_idx = find(tbl_targets.UserData == clicked_tid, 1);
        if ~isempty(row_idx)
            t_data_now{row_idx, 1} = true;
            scroll(tbl_targets, 'row', row_idx);
        end
        tbl_targets.Data = t_data_now;
        
        update_btn_state(tbl_targets, btn_3d);
        update_micro_view(ax_micro, lbl_title, btn_3d, logs, clicked_tid);
    end

    function open_3d_viewer_from_table(tbl, logs, gt, sim_config)
        selected_flags = cell2mat(tbl.Data(:, 1));
        tid_list = tbl.UserData(selected_flags);
        if isempty(tid_list), return; end
        open_3d_viewer(tid_list, logs, gt, sim_config);
    end
end

% =========================================================================
% 2D 微观视图更新函数 (保持单目标显示)
% =========================================================================
function update_micro_view(ax, lbl_title, btn_3d, logs, tid)
    cla(ax); 
    lbl_title.Text = sprintf('关联判定详细信息: 物理真相层 T%d 航迹的全周期关联行为', tid);
    
    sub_logs = logs([logs.true_id] == tid);
    if isempty(sub_logs), return; end
    
    plot(ax, [0, max([logs.time])+5], [3, 3], '-', 'Color', [0.95 0.95 0.95], 'LineWidth', 20); 
    plot(ax, [0, max([logs.time])+5], [1, 1], '-', 'Color', [0.95 0.95 0.95], 'LineWidth', 20); 
    
    u_gids = unique([sub_logs.ground_id]);
    for j = 1:length(u_gids)
        if u_gids(j) == -1, continue; end
        idx = [sub_logs.ground_id] == u_gids(j); T = [sub_logs(idx).time];
        plot(ax, [min(T), max(T)], [1, 1], '.-', 'Color', [0.9 0.6 0.1], 'LineWidth', 5, 'MarkerSize', 15);
        text(ax, min(T), 1.2, sprintf('G:%d', u_gids(j)), 'Color', [0.8 0.5 0.1], 'FontWeight', 'bold', 'FontSize', 11);
    end
    
    u_pids = unique([sub_logs.platform_id]);
    for j = 1:length(u_pids)
        if u_pids(j) == -1, continue; end
        idx = [sub_logs.platform_id] == u_pids(j); T = [sub_logs(idx).time];
        plot(ax, [min(T), max(T)], [3, 3], '.-', 'Color', [0.2 0.5 0.9], 'LineWidth', 5, 'MarkerSize', 15);
        text(ax, min(T), 3.2, sprintf('P:%d', u_pids(j)), 'Color', [0.1 0.4 0.8], 'FontWeight', 'bold', 'FontSize', 11);
    end
    
    for j = 1:length(sub_logs)
        ev = sub_logs(j);
        offset_y = 2.15 + mod(j,2)*0.3; 
        
        win_info = ''; num_hits = 0;
        if isfield(ev, 'window_str') && ~isempty(ev.window_str)
            win_info = sprintf('\n%s', ev.window_str);
            num_hits = length(strfind(ev.window_str, '✅'));
        end
        
        if strcmp(ev.status, 'correct')
            if num_hits >= 2
                plot(ax, [ev.time, ev.time], [1.15, 2.85], '--', 'Color', [0.2 0.8 0.2], 'LineWidth', 1.5);
                plot(ax, ev.time, 2, 'o', 'MarkerFaceColor', [0.2 0.8 0.2], 'MarkerEdgeColor', 'w', 'MarkerSize', 8);
                text(ax, ev.time, offset_y, sprintf('t=%.1fs%s', ev.time, win_info), 'Color', [0.1 0.6 0.1], 'FontSize', 9, 'HorizontalAlignment', 'center');
            else
                plot(ax, [ev.time, ev.time], [1.15, 2.85], '--', 'Color', [0.9 0.5 0.1], 'LineWidth', 1.5);
                plot(ax, ev.time, 2, 'o', 'MarkerFaceColor', [0.9 0.5 0.1], 'MarkerEdgeColor', 'w', 'MarkerSize', 8);
                text(ax, ev.time, offset_y, sprintf('t=%.1fs%s', ev.time, win_info), 'Color', [0.8 0.4 0.0], 'FontSize', 9, 'HorizontalAlignment', 'center');
            end
        elseif strcmp(ev.status, 'false_alarm')
            plot(ax, [ev.time, ev.time], [1.15, 2.85], '--', 'Color', [0.9 0.2 0.2], 'LineWidth', 1.5);
            plot(ax, ev.time, 2, 'x', 'Color', [0.9 0.2 0.2], 'LineWidth', 2, 'MarkerSize', 10);
            text(ax, ev.time, offset_y, sprintf('t=%.1fs\n错连 P:%d%s', ev.time, ev.platform_id, win_info), 'Color', [0.9 0.2 0.2], 'FontSize', 9, 'FontWeight', 'bold', 'HorizontalAlignment', 'center');
        elseif strcmp(ev.status, 'rejected')
            plot(ax, [ev.time, ev.time], [1.15, 1.85], '--', 'Color', [0.6 0.6 0.6], 'LineWidth', 1.5);
            plot(ax, ev.time, 2, 'o', 'MarkerEdgeColor', [0.4 0.4 0.4], 'LineWidth', 1.5, 'MarkerSize', 8);
            text(ax, ev.time, offset_y, sprintf('t=%.1fs\n门限拒绝%s', ev.time, win_info), 'Color', [0.4 0.4 0.4], 'FontSize', 9, 'HorizontalAlignment', 'center');
        end
    end
    
    ax.YTick = [1, 2, 3]; ax.YTickLabel = {'地面雷达跟踪段', '滑窗判定层 (M/N)', '机载平台跟踪段'};
    ylim(ax, [0.5, 3.8]); xlim(ax, [max(0, min([sub_logs.time])-10), max([sub_logs.time])+15]);
    xlabel(ax, '仿真时间 (s)', 'FontWeight', 'bold');
end

% =========================================================================
% ★ 核心升级: 3D 空间支持多目标提取与对比渲染
% =========================================================================
function open_3d_viewer(tid_list, micro_logs, gt, sim_config)
    spatial_file = fullfile('results', 't2tf_3d_spatial_log.mat');
    if ~exist(spatial_file, 'file')
        uialert(gcf, '未找到 3D 空间快照文件。请确认仿真已生成该文件。', '缺少数据');
        return;
    end
    
    if length(tid_list) == 1
        title_str = sprintf('3D 空间还原 - 单目标视图 (物理真相 T%d)', tid_list(1));
    else
        title_str = sprintf('3D 空间还原 - 多目标对比视图 (选中 %d 个目标)', length(tid_list));
    end
    
    h = uiprogressdlg(gcf, 'Title', '正在重建 3D 物理空间', 'Message', '正在聚合多目标与错联数据...', 'Indeterminate', 'on');
    data3d = load(spatial_file);
    spatial_log = data3d.t2tf_3d_spatial_log;
    
    % ★ 提取所有选中目标的日志汇总
    sub_logs = [];
    for k = 1:length(tid_list)
        sub_logs = [sub_logs, micro_logs([micro_logs.true_id] == tid_list(k))];
    end
    
    % 提取错联涉及的真实物理目标 ID (肇事者)
    culprit_true_ids = [];
    fa_logs = sub_logs(strcmp({sub_logs.status}, 'false_alarm'));
    if ~isempty(fa_logs) && isfield(fa_logs, 'platform_true_id')
        culprit_true_ids = unique([fa_logs.platform_true_id]);
        culprit_true_ids(culprit_true_ids <= 0) = []; 
    end
    % 移除已经存在于 tid_list 中的主目标
    culprit_true_ids = setdiff(culprit_true_ids, tid_list);
    
    p_ids = unique([sub_logs.platform_id]); p_ids(p_ids <= 0) = [];
    g_ids = unique([sub_logs.ground_id]);   g_ids(g_ids <= 0) = [];
    snapshots = spatial_log.snapshots;
    ref_lla   = sim_config.ref_lla;
    
    function enu = local_ecef2enu(ecef_pts)
        if isempty(ecef_pts), enu = []; return; end
        ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
        lat = ref_lla(1)*pi/180; lon = ref_lla(2)*pi/180;
        R_ned = [-sin(lat)*cos(lon), -sin(lat)*sin(lon),  cos(lat);
                 -sin(lon),               cos(lon),                0;
                 -cos(lat)*cos(lon), -cos(lat)*sin(lon), -sin(lat)];
        R_enu = [0 1 0; 1 0 0; 0 0 -1] * R_ned; 
        enu = (R_enu * (ecef_pts - ref_ecef)')'; 
    end

    ownship_ecef = reshape([snapshots.ownship_pos_ecef], 3, [])';
    ownship_enu  = local_ecef2enu(ownship_ecef);
    
    plat_enus = cell(length(p_ids), 1);
    for i = 1:length(p_ids), plat_enus{i} = extract_traj_enu(snapshots, 'platform_tracks', p_ids(i), @local_ecef2enu); end
    gr_enus = cell(length(g_ids), 1);
    for i = 1:length(g_ids), gr_enus{i} = extract_traj_enu(snapshots, 'ground_tracks', g_ids(i), @local_ecef2enu); end

    dl_pts_enu = []; dl_times = []; dl_status = {};
    for i = 1:length(sub_logs)
        ev = sub_logs(i);
        if isfield(ev, 'ground_pos_ecef') && ~isempty(ev.ground_pos_ecef)
            dl_pts_enu(end+1, :) = local_ecef2enu(ev.ground_pos_ecef);
            dl_times(end+1)      = ev.time;
            dl_status{end+1}     = ev.status;
        end
    end
    
    close(h);
    
    % --- 绘制窗口 ---
    fig3d = uifigure('Name', title_str, 'Position', [100, 100, 1200, 900], 'Color', 'w');
    grid3d = uigridlayout(fig3d, [2, 1], 'RowHeight', {'1x', '1x'});
    
    pnl_macro = uipanel(grid3d, 'Title', '宏观 3D (包含真值、雷达站、载机运动轨迹)', 'FontSize', 12, 'FontWeight', 'bold');
    ax_macro = uiaxes(uigridlayout(pnl_macro, [1,1], 'Padding', [0 0 0 0]));
    ax_macro.Layout.Row = 1; ax_macro.Layout.Column = 1; hold(ax_macro, 'on'); grid(ax_macro, 'on'); view(ax_macro, 3);
    
    pnl_micro = uipanel(grid3d, 'Title', '聚焦 3D (显示目标及关联航迹、被错联目标真值)', 'FontSize', 12, 'FontWeight', 'bold', 'BackgroundColor', '#F8F9FA');
    ax_micro = uiaxes(uigridlayout(pnl_micro, [1,1], 'Padding', [0 0 0 0]));
    ax_micro.Layout.Row = 1; ax_micro.Layout.Column = 1; hold(ax_micro, 'on'); grid(ax_micro, 'on'); view(ax_micro, 3);
    
    plat_colors = [0.2 0.5 0.9; 0.1 0.7 0.8; 0.4 0.4 1.0]; 
    gr_colors   = [0.9 0.5 0.0; 0.9 0.2 0.2; 0.8 0.7 0.1]; 
    culp_colors = [0.8 0.0 0.8; 1.0 0.2 0.6; 0.5 0.0 0.5];              

    % 1. 画雷达站
    if isfield(sim_config, 'ground_radars') && ~isempty(sim_config.ground_radars)
        for i = 1:length(sim_config.ground_radars)
            gr = sim_config.ground_radars(i);
            pos_ecef = wgs84_to_ecef(gr.pos_lla(1), gr.pos_lla(2), gr.pos_lla(3));
            pos_enu = local_ecef2enu(pos_ecef);
            plot3(ax_macro, pos_enu(1), pos_enu(2), pos_enu(3), '^', 'MarkerFaceColor', '#D95319', 'MarkerSize', 12, 'DisplayName', '地面雷达站');
            plot3(ax_micro, pos_enu(1), pos_enu(2), pos_enu(3), '^', 'MarkerFaceColor', '#D95319', 'MarkerSize', 12, 'HandleVisibility', 'off');
        end
    end
    
    % 2. 画载机本体
    plot3(ax_macro, ownship_enu(:,1), ownship_enu(:,2), ownship_enu(:,3), 'Color', [0.3 0.3 0.3], 'LineStyle', '-', 'LineWidth', 1.5, 'DisplayName', '载机飞行轨迹');

    function plot_perfect_truth(ax, target_id, c, l_width, name)
        gt_idx = find([gt.target_info.id] == target_id, 1);
        if isempty(gt_idx), return; end
        
        traj = gt.target_traj(gt_idx);
        v_idx = find(traj.time > 0);
        if isempty(v_idx), return; end
        
        enu = local_ecef2enu(traj.pos_ecef(:, v_idx)');
        
        plot3(ax, enu(:,1), enu(:,2), enu(:,3), '-', 'Color', c, 'LineWidth', l_width, 'DisplayName', name);
        plot3(ax, enu(:,1), enu(:,2), zeros(size(enu(:,3))), '-', 'Color', [0.9 0.9 0.9], 'HandleVisibility', 'off'); 
        
        plot3(ax, enu(1,1), enu(1,2), enu(1,3), 's', 'MarkerFaceColor', c, 'MarkerEdgeColor', 'w', 'MarkerSize', 8, 'HandleVisibility', 'off');
        text(ax, enu(1,1), enu(1,2), enu(1,3)+600, sprintf('起点 (T%d)', target_id), 'Color', c, 'FontSize', 10, 'FontWeight', 'bold', 'HorizontalAlignment', 'center');
    end

    % ★ 3. 循环绘制多个主目标的真值 (生成多维颜色)
    tgt_colors = lines(max(7, length(tid_list)));
    for k = 1:length(tid_list)
        tid = tid_list(k);
        c = tgt_colors(k, :); 
        plot_perfect_truth(ax_macro, tid, c, 3.0, sprintf('主目标真值 T%d', tid));
        plot_perfect_truth(ax_micro, tid, c, 3.5, sprintf('主目标真值 T%d', tid));
    end
    
    for i = 1:length(culprit_true_ids)
        c = culp_colors(mod(i-1, size(culp_colors,1))+1, :);
        plot_perfect_truth(ax_macro, culprit_true_ids(i), c, 2.0, sprintf('被错联目标真值 T%d', culprit_true_ids(i)));
        plot_perfect_truth(ax_micro, culprit_true_ids(i), c, 2.5, sprintf('被错联目标真值 T%d', culprit_true_ids(i)));
    end
    
    xlabel(ax_macro, '东向 East (m)', 'FontWeight', 'bold'); ylabel(ax_macro, '北向 North (m)', 'FontWeight', 'bold'); zlabel(ax_macro, '高度 Up (m)', 'FontWeight', 'bold');
    legend(ax_macro, 'Location', 'best');
    
    % 4. 微观图附加绘制
    function plot_3d_with_shadow(ax, pts, color, lineStyle, lineWidth, name)
        if isempty(pts), return; end
        plot3(ax, pts(:,1), pts(:,2), pts(:,3), 'Color', color, 'LineStyle', lineStyle, 'LineWidth', lineWidth, 'DisplayName', name);
    end

    for i = 1:length(plat_enus)
        c = plat_colors(mod(i-1, size(plat_colors,1))+1, :);
        plot_3d_with_shadow(ax_micro, plat_enus{i}, c, '--', 2.5, sprintf('目标所属载机航迹 P:%d', p_ids(i)));
    end
    for i = 1:length(gr_enus)
        c = gr_colors(mod(i-1, size(gr_colors,1))+1, :);
        plot_3d_with_shadow(ax_micro, gr_enus{i}, c, '-.', 3.0, sprintf('地面雷达航迹 G:%d', g_ids(i)));
    end
    
    for i = 1:size(dl_pts_enu, 1)
        pt = dl_pts_enu(i, :);
        st = dl_status{i};
        if strcmp(st, 'correct'), m_color = [0.2 0.8 0.2]; m_type = 'o';
        elseif strcmp(st, 'false_alarm'), m_color = [0.9 0.2 0.2]; m_type = 'x';
        else, m_color = [0.4 0.4 0.4]; m_type = 's'; end
        plot3(ax_micro, pt(1), pt(2), pt(3), m_type, 'MarkerFaceColor', m_color, 'MarkerEdgeColor', 'w', 'MarkerSize', 12, 'HandleVisibility', 'off');
        text(ax_micro, pt(1), pt(2), pt(3) + 150, sprintf(' t=%.1fs', dl_times(i)), 'FontSize', 10, 'FontWeight', 'bold', 'Color', m_color);
    end
    
    xlabel(ax_micro, '东向 East (m)', 'FontWeight', 'bold'); ylabel(ax_micro, '北向 North (m)', 'FontWeight', 'bold'); zlabel(ax_micro, '高度 Up (m)', 'FontWeight', 'bold');
    legend(ax_micro, 'Location', 'best');
    axis(ax_macro, 'equal'); axis(ax_micro, 'equal');
end

function enu_traj = extract_traj_enu(snapshots, field_name, target_id, ecef2enu_func)
    ecef_pts = [];
    for i = 1:length(snapshots)
        items = snapshots(i).(field_name);
        if ~isempty(items)
            idx = find([items.id] == target_id, 1);
            if ~isempty(idx), ecef_pts(end+1, :) = items(idx).pos_ecef; end
        end
    end
    enu_traj = ecef2enu_func(ecef_pts);
end