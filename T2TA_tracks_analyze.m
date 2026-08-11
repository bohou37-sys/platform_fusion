function T2TA_tracks_analyze(mat_file_path)
% T2TA_TRACKS_ANALYZE 航迹生命周期、精确关联 RMSE 与 3D 空间展示

    project_root = fileparts(mfilename('fullpath'));
    addpath(genpath(project_root));
    
    % ==========================================
    % ★ 绘图样式参数
    % ==========================================
    MACRO_LINE_WIDTH     = 4.5;    
    MACRO_MARKER_SIZE    = 12;     
    REJECTED_MARKER_SIZE = 10;     

    % --- 1. 加载同一结果目录中的微观日志与真值 ---
    if nargin < 1 || isempty(mat_file_path)
        mat_file_path = fullfile(project_root, 'results', 't2tf_micro_log.mat');
    end
    [logs, gt, sim_config, micro_meta, spatial_file] = ...
        load_analysis_inputs(mat_file_path);

    rmse_options = struct();
    if isfield(micro_meta, 'datalink_interval_s') && ...
            isscalar(micro_meta.datalink_interval_s) && ...
            isfinite(micro_meta.datalink_interval_s) && ...
            micro_meta.datalink_interval_s > 0
        rmse_options.max_gap_s = micro_meta.datalink_interval_s + 0.5;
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
    tab_handles = gobjects(n_chunks, 1);
    chunk_id_list = cell(n_chunks, 1);
    
    for k = 1:n_chunks
        s_idx = (k-1)*CHUNK_SIZE + 1;
        e_idx = min(k*CHUNK_SIZE, length(u_ids));
        c_ids = u_ids(s_idx:e_idx);
        chunk_id_list{k} = c_ids;
        
        t = uitab(tg_macro, 'Title', sprintf('目标 %d ~ %d', min(c_ids), max(c_ids)), 'BackgroundColor', 'w');
        tab_handles(k) = t;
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
                    if event_is_confirmed(sub_logs(e))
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
    update_micro_view(ax_micro, lbl_title, logs, current_selected_tid, ...
        gt, rmse_options);
    
    set(fig, 'WindowButtonDownFcn', @(src, event) captureClick(src, ...
        tg_macro, tab_handles, ax_macros, chunk_id_list, ax_micro, lbl_title, ...
        btn_3d, logs, tbl_targets, gt, rmse_options));
    
    % ★ 升级: 从表格读取选中的目标列表，传递给 3D 绘图
    btn_3d.ButtonPushedFcn = @(src, event) open_3d_viewer_from_table( ...
        tbl_targets, logs, gt, sim_config, spatial_file, fig);

    function captureClick(fig_handle, tg_macro, tab_handles, ax_macros, chunk_id_list, ...
            ax_micro, lbl_title, btn_3d, logs, tbl_targets, gt, rmse_options)
        active_idx = find(tab_handles == tg_macro.SelectedTab, 1);
        if isempty(active_idx), return; end
        ax_macro = ax_macros(active_idx);
        if ~click_is_inside_axes(fig_handle, ax_macro)
            return;
        end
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
        update_micro_view(ax_micro, lbl_title, logs, clicked_tid, ...
            gt, rmse_options);
    end

    function open_3d_viewer_from_table(tbl, logs, gt, sim_config, ...
            spatial_file, parent_fig)
        selected_flags = cell2mat(tbl.Data(:, 1));
        tid_list = tbl.UserData(selected_flags);
        if isempty(tid_list), return; end
        open_3d_viewer(tid_list, logs, gt, sim_config, ...
            spatial_file, parent_fig);
    end
end

% =========================================================================
% 2D 微观视图更新函数 (保持单目标显示)
% =========================================================================
function update_micro_view(ax, lbl_title, logs, tid, gt, rmse_options)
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
        
        win_info = '';
        if isfield(ev, 'window_str') && ~isempty(ev.window_str)
            win_info = sprintf('\n%s', ev.window_str);
        end
        
        if strcmp(ev.status, 'correct')
            if event_is_confirmed(ev)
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

    rmse_result = compute_t2ta_rmse(logs, gt, tid, rmse_options);
    render_rmse_overlay(ax, rmse_result);
    if rmse_result.available && rmse_result.valid_count > 0
        lbl_title.Text = sprintf([ ...
            '物理真相 T%d 关联行为 | 精确历史状态 RMSE %.1f m (%d 样本)'], ...
            tid, rmse_result.total_rmse_m, rmse_result.valid_count);
    elseif rmse_result.available
        lbl_title.Text = sprintf('物理真相 T%d 关联行为 | %s', ...
            tid, rmse_result.message);
    else
        lbl_title.Text = sprintf('物理真相 T%d 关联行为 | RMSE不可用: %s', ...
            tid, rmse_result.message);
    end
    
    ax.YTick = [1, 2, 3]; ax.YTickLabel = {'地面雷达跟踪段', '滑窗判定层 (M/N)', '机载平台跟踪段'};
    
    % ★ 修正：将 ylim 从 4.15 改回 3.8，去除图表顶部多余的空白
    ylim(ax, [0.5, 3.8]); 
    xlim(ax, [max(0, min([sub_logs.time])-10), max([sub_logs.time])+15]);
    xlabel(ax, '数据链报文到达时间 (s)', 'FontWeight', 'bold');

    % =========================================================
    % ★ 右上角：重新绘制全周期关联总质量统计面板
    % =========================================================
    total_frames = length(sub_logs);
    confirmed_correct_frames = 0;  
    
    for k_idx = 1:total_frames
        ev_stat = sub_logs(k_idx);
        % 复用已经封装好的 event_is_confirmed 函数判定达标状态
        if strcmp(ev_stat.status, 'correct') && event_is_confirmed(ev_stat)
            confirmed_correct_frames = confirmed_correct_frames + 1;
        end
    end
    
    if total_frames > 0
        ratio = (confirmed_correct_frames / total_frames) * 100;
    else
        ratio = 0;
    end
    
    stats_str = sprintf(' 关联总帧数 : %d 帧\n 正确关联帧数 : %d 帧\n 正确率 : %.1f%% ', ...
                        total_frames, confirmed_correct_frames, ratio);
                    
    x_min_val = ax.XLim(1);
    x_max_val = ax.XLim(2);
    x_pos = x_max_val - (x_max_val - x_min_val) * 0.02; 
    
    % ★ 修正：将面板悬浮位置也降回 Y=3.7
    y_pos = 3.7; 
    
    text(ax, x_pos, y_pos, stats_str, ...
         'HorizontalAlignment', 'right', ...   
         'VerticalAlignment', 'top', ...       
         'FontSize', 11, ...
         'FontWeight', 'bold', ...
         'Color', [0.1 0.4 0.7], ...           
         'BackgroundColor', [0.94 0.97 1.0], ...
         'EdgeColor', [0.6 0.8 0.9], ...       
         'Margin', 6);
end
% =========================================================================
% ★ 核心升级: 3D 空间支持多目标提取与对比渲染
% =========================================================================
function open_3d_viewer(tid_list, micro_logs, gt, sim_config, ...
        spatial_file, parent_fig)
    if ~exist(spatial_file, 'file')
        uialert(parent_fig, sprintf('未找到 3D 空间快照文件:\n%s', ...
            spatial_file), '缺少数据');
        return;
    end
    
    if length(tid_list) == 1
        title_str = sprintf('3D 空间还原 - 单目标视图 (物理真相 T%d)', tid_list(1));
    else
        title_str = sprintf('3D 空间还原 - 多目标对比视图 (选中 %d 个目标)', length(tid_list));
    end
    
    h = uiprogressdlg(parent_fig, 'Title', '正在重建 3D 物理空间', ...
        'Message', '正在聚合多目标与错联数据...', 'Indeterminate', 'on');
    progress_cleanup = onCleanup(@() close_progress_dialog(h)); %#ok<NASGU>
    try
        data3d = load(spatial_file, 't2tf_3d_spatial_log');
    catch load_error
        uialert(parent_fig, sprintf('空间日志读取失败:\n%s', ...
            load_error.message), '数据错误');
        return;
    end
    if ~isfield(data3d, 't2tf_3d_spatial_log') || ...
            ~validate_spatial_log(data3d.t2tf_3d_spatial_log)
        uialert(parent_fig, '空间日志结构不兼容，请重新运行仿真。', ...
            '数据错误');
        return;
    end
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

    ownship_ecef = extract_ownship_ecef(snapshots);
    ownship_enu  = local_ecef2enu(ownship_ecef);
    
    plat_enus = cell(length(p_ids), 1);
    for i = 1:length(p_ids), plat_enus{i} = extract_traj_enu(snapshots, 'platform_tracks', p_ids(i), @local_ecef2enu); end
    gr_enus = cell(length(g_ids), 1);
    for i = 1:length(g_ids), gr_enus{i} = extract_traj_enu(snapshots, 'ground_tracks', g_ids(i), @local_ecef2enu); end

    dl_pts_enu = []; dl_times = []; dl_status = {};
    for i = 1:length(sub_logs)
        ev = sub_logs(i);
        if isfield(ev, 'ground_pos_ecef') && ...
                isnumeric(ev.ground_pos_ecef) && ...
                numel(ev.ground_pos_ecef) == 3 && ...
                all(isfinite(ev.ground_pos_ecef))
            dl_pts_enu(end+1, :) = local_ecef2enu( ...
                reshape(ev.ground_pos_ecef, 1, 3));
            dl_times(end+1)      = ev.time;
            dl_status{end+1}     = ev.status;
        end
    end
    
    close_progress_dialog(h);
    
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
        ecef_truth = extract_truth_ecef(traj);
        if isempty(ecef_truth), return; end
        enu = local_ecef2enu(ecef_truth);
        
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
        if ~isfield(snapshots(i), field_name)
            continue;
        end
        items = snapshots(i).(field_name);
        if isstruct(items) && ~isempty(items) && ...
                isfield(items, 'id') && isfield(items, 'pos_ecef')
            idx = find([items.id] == target_id, 1);
            if ~isempty(idx) && isnumeric(items(idx).pos_ecef) && ...
                    numel(items(idx).pos_ecef) == 3 && ...
                    all(isfinite(items(idx).pos_ecef))
                ecef_pts(end+1, :) = reshape(items(idx).pos_ecef, 1, 3); %#ok<AGROW>
            end
        end
    end
    enu_traj = ecef2enu_func(ecef_pts);
end

function [logs, gt, sim_config, micro_meta, spatial_file] = ...
        load_analysis_inputs(mat_file_path)
    if isstring(mat_file_path)
        if ~isscalar(mat_file_path)
            error('T2TA:InvalidPath', '日志路径必须是单个字符串。');
        end
        mat_file_path = char(mat_file_path);
    end
    if ~ischar(mat_file_path) || isempty(mat_file_path)
        error('T2TA:InvalidPath', '日志路径必须是非空字符向量或字符串。');
    end
    if ~exist(mat_file_path, 'file')
        error('T2TA:MissingMicroLog', ...
            '未找到日志文件: %s。请先运行最新版仿真。', mat_file_path);
    end

    results_dir = fileparts(mat_file_path);
    if isempty(results_dir)
        results_dir = pwd;
    end
    lite_file = fullfile(results_dir, 'sim_results_lite.mat');
    spatial_file = fullfile(results_dir, 't2tf_3d_spatial_log.mat');

    try
        file_variables = whos('-file', mat_file_path);
        variable_names = {file_variables.name};
        requested_variables = {'t2tf_micro_logs'};
        if ismember('t2tf_micro_log_meta', variable_names)
            requested_variables{end + 1} = 't2tf_micro_log_meta';
        end
        data = load(mat_file_path, requested_variables{:});
    catch load_error
        error('T2TA:MicroLogReadFailed', ...
            '微观日志读取失败: %s', load_error.message);
    end
    if ~isfield(data, 't2tf_micro_logs') || ~isstruct(data.t2tf_micro_logs)
        error('T2TA:InvalidMicroLog', ...
            '日志缺少结构体变量 t2tf_micro_logs。');
    end
    logs = data.t2tf_micro_logs;
    if isempty(logs)
        error('T2TA:EmptyMicroLog', ...
            '微观日志尚无可分析事件，请等待至少一个数据链报文到达。');
    end
    base_fields = {'time', 'true_id', 'ground_id', 'platform_id', 'status'};
    missing_fields = base_fields(~isfield(logs, base_fields));
    if ~isempty(missing_fields)
        error('T2TA:InvalidMicroLog', ...
            '微观日志缺少字段: %s。', strjoin(missing_fields, ', '));
    end
    logs = normalize_legacy_log_fields(logs);
    for event_index = 1:numel(logs)
        scalar_fields = {'time', 'true_id', 'ground_id', 'platform_id'};
        for field_index = 1:numel(scalar_fields)
            field_name = scalar_fields{field_index};
            value = logs(event_index).(field_name);
            if ~isnumeric(value) || ~isscalar(value) || ~isfinite(value)
                error('T2TA:InvalidMicroLog', ...
                    '第 %d 个事件的 %s 必须是有限数值标量。', ...
                    event_index, field_name);
            end
        end
        if isstring(logs(event_index).status) && ...
                isscalar(logs(event_index).status)
            logs(event_index).status = char(logs(event_index).status);
        elseif ~ischar(logs(event_index).status)
            error('T2TA:InvalidMicroLog', ...
                '第 %d 个事件的 status 必须是字符向量或字符串。', event_index);
        end
    end
    logs = logs([logs.true_id] > 0);
    if isempty(logs)
        error('T2TA:EmptyMicroLog', '微观日志中没有有效真实目标事件。');
    end
    micro_meta = struct();
    if isfield(data, 't2tf_micro_log_meta') && ...
            isstruct(data.t2tf_micro_log_meta) && ...
            isscalar(data.t2tf_micro_log_meta)
        micro_meta = data.t2tf_micro_log_meta;
    end

    if ~exist(lite_file, 'file')
        error('T2TA:MissingTruth', ...
            '未找到同批次真值文件: %s。', lite_file);
    end
    try
        data_lite = load(lite_file, 'lite_results');
    catch load_error
        error('T2TA:TruthReadFailed', ...
            '真值文件读取失败: %s', load_error.message);
    end
    if ~isfield(data_lite, 'lite_results') || ...
            ~isstruct(data_lite.lite_results) || ...
            ~isfield(data_lite.lite_results, 'ground_truth') || ...
            ~isfield(data_lite.lite_results, 'sim_config')
        error('T2TA:InvalidTruth', ...
            'sim_results_lite.mat 缺少 ground_truth 或 sim_config。');
    end
    gt = data_lite.lite_results.ground_truth;
    sim_config = data_lite.lite_results.sim_config;
    if ~isstruct(gt) || ~isfield(gt, 'target_info') || ...
            ~isfield(gt, 'target_traj')
        error('T2TA:InvalidTruth', ...
            'ground_truth 缺少 target_info 或 target_traj。');
    end
    if ~isstruct(sim_config) || ~isfield(sim_config, 'ref_lla') || ...
            ~isnumeric(sim_config.ref_lla) || numel(sim_config.ref_lla) ~= 3 || ...
            any(~isfinite(sim_config.ref_lla))
        error('T2TA:InvalidTruth', 'sim_config.ref_lla 不是有效的三元素坐标。');
    end
end

function logs = normalize_legacy_log_fields(logs)
    optional_fields = {'d2', 'platform_true_id', 'window_str', ...
        'ground_pos_ecef'};
    optional_defaults = {NaN, -1, '', []};
    for field_index = 1:numel(optional_fields)
        field_name = optional_fields{field_index};
        if isfield(logs, field_name)
            continue;
        end
        default_value = optional_defaults{field_index};
        for event_index = 1:numel(logs)
            logs(event_index).(field_name) = default_value;
        end
    end
end

function confirmed = event_is_confirmed(event)
    confirmed = false;
    if isfield(event, 'association_confirmed') && ...
            isscalar(event.association_confirmed)
        value = event.association_confirmed;
        if islogical(value)
            confirmed = value;
            return;
        elseif isnumeric(value) && isfinite(value)
            confirmed = value ~= 0;
            return;
        end
    end
    if isfield(event, 'window_hits') && isnumeric(event.window_hits) && ...
            isscalar(event.window_hits) && isfinite(event.window_hits)
        confirmed = event.window_hits >= 2;
        return;
    end
    if isfield(event, 'window_str') && ~isempty(event.window_str)
        confirmed = length(strfind(event.window_str, '✅')) >= 2;
    end
end

function inside = click_is_inside_axes(fig_handle, expected_axes)
    inside = false;
    try
        object = hittest(fig_handle);
        while ~isempty(object) && isvalid(object)
            if isequal(object, expected_axes)
                inside = true;
                return;
            end
            if isequal(object, fig_handle) || ~isprop(object, 'Parent')
                return;
            end
            object = object.Parent;
        end
    catch
        inside = false;
    end
end

function render_rmse_overlay(ax, rmse_result)
    if ~rmse_result.available || isempty(rmse_result.samples)
        return;
    end

    % 1. 绘制单帧 RMSE (黄框，保留防重叠交错设计，精简文字)
    samples = rmse_result.samples;
    for index = 1:numel(samples)
        sample = samples(index);
        % 利用 mod 使得高度在 1.36 和 1.54 之间交错，完美防重叠
        label_y = 1.36 + mod(index, 2) * 0.18;
        text(ax, sample.arrival_time, label_y, ...
            sprintf('%.1fm', sample.position_error_m), ...
            'HorizontalAlignment', 'center', ...
            'VerticalAlignment', 'middle', ...
            'FontSize', 8, 'FontWeight', 'bold', ...
            'Color', [0.65 0.45 0.0], ...
            'BackgroundColor', [1.0 0.98 0.88], ...
            'EdgeColor', [0.9 0.7 0.1], ...
            'Margin', 2, 'Clipping', 'on');
    end

    % 2. 绘制连续段平均 RMSE (蓝框及箭头，悬挂于 Y=3 的下方)
    segments = rmse_result.segments;
    for index = 1:numel(segments)
        segment = segments(index);
        if segment.sample_count < 2 || ...
                ~isfinite(segment.start_arrival_time) || ...
                ~isfinite(segment.end_arrival_time)
            continue;
        end
        x_start = segment.start_arrival_time;
        x_end = segment.end_arrival_time;
        x_center = mean([x_start, x_end]);
        
        % 绘制蓝色双向箭头 (悬挂高度 Y=2.65)
        plot(ax, [x_start, x_end], [2.65, 2.65], '-', ...
            'Color', [0.2 0.4 0.8], 'LineWidth', 1.5);
        plot(ax, x_start, 2.65, '<', 'Color', [0.2 0.4 0.8], ...
            'MarkerFaceColor', [0.2 0.4 0.8], 'MarkerSize', 5);
        plot(ax, x_end, 2.65, '>', 'Color', [0.2 0.4 0.8], ...
            'MarkerFaceColor', [0.2 0.4 0.8], 'MarkerSize', 5);
            
        % 绘制简洁版平均 RMSE (紧贴箭头上方 Y=2.85)
        text(ax, x_center, 2.85, ...
            sprintf('平均RMSE: %.1fm', segment.rmse_m), ...
            'HorizontalAlignment', 'center', ...
            'VerticalAlignment', 'bottom', ...
            'FontSize', 9, 'FontWeight', 'bold', ...
            'Color', [0.1 0.3 0.7], ...
            'BackgroundColor', [0.93 0.96 1.0], ...
            'EdgeColor', [0.5 0.7 0.9], ...
            'Margin', 2, 'Clipping', 'on');
    end
end

function ok = validate_spatial_log(spatial_log)
    ok = isstruct(spatial_log) && isscalar(spatial_log) && ...
        isfield(spatial_log, 'snapshots') && ...
        isstruct(spatial_log.snapshots) && ...
        ~isempty(spatial_log.snapshots) && ...
        isfield(spatial_log.snapshots, 'ownship_pos_ecef');
end

function ownship_ecef = extract_ownship_ecef(snapshots)
    ownship_ecef = zeros(0, 3);
    for index = 1:numel(snapshots)
        if ~isfield(snapshots(index), 'ownship_pos_ecef')
            continue;
        end
        position = snapshots(index).ownship_pos_ecef;
        if isnumeric(position) && numel(position) == 3 && ...
                all(isfinite(position))
            ownship_ecef(end + 1, :) = reshape(position, 1, 3); %#ok<AGROW>
        end
    end
end

function ecef_truth = extract_truth_ecef(trajectory)
    ecef_truth = zeros(0, 3);
    if ~isstruct(trajectory) || ~isfield(trajectory, 'time') || ...
            ~isfield(trajectory, 'pos_ecef') || ...
            ~isnumeric(trajectory.time) || ~isnumeric(trajectory.pos_ecef)
        return;
    end
    time = trajectory.time(:)';
    position = trajectory.pos_ecef;
    if size(position, 1) ~= 3 && size(position, 2) == 3
        position = position';
    end
    if size(position, 1) ~= 3
        return;
    end
    count = min(numel(time), size(position, 2));
    time = time(1:count);
    position = position(:, 1:count);
    valid = isfinite(time) & time > 0 & all(isfinite(position), 1);
    ecef_truth = position(:, valid)';
end

function close_progress_dialog(dialog_handle)
    try
        if ~isempty(dialog_handle) && isvalid(dialog_handle)
            close(dialog_handle);
        end
    catch
        % 关闭父窗口时进度框可能已被 MATLAB 自动销毁，无需再次处理。
    end
end
