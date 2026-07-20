% analyze_ground_radar_ui.m
% 地面雷达站独立跟踪效果展示 UI 

function analyze_ground_radar_ui()
    clear; clc; close all;

    addpath(genpath(pwd));

    % ==========================================
    % 1. 加载轻量级真值与底层日志
    % ==========================================
    res_file = fullfile('results', 'sim_results_lite.mat');
    log_file = fullfile('results', 't2tf_raw_gr_log.mat');

    if ~exist(res_file, 'file') || ~exist(log_file, 'file')
        error('未找到 sim_results_lite.mat 或 t2tf_raw_gr_log.mat，请先运行最新仿真！');
    end

    fprintf('正在加载并重构地面雷达底层数据...\n');
    load(res_file, 'lite_results');
    load(log_file, 't2tf_raw_gr_logs');

    sim_config = lite_results.sim_config;
    gt = lite_results.ground_truth;
    ref_lla = sim_config.ref_lla;
    ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));

    % ==========================================
    % 2. 核心重构：以"地面雷达航迹"为主体的生命字典
    % ==========================================
    gr_db = containers.Map('KeyType', 'int32', 'ValueType', 'any');
    all_sources = {};

    for i = 1:length(t2tf_raw_gr_logs)
        frame = t2tf_raw_gr_logs(i);
        t = frame.time;
        for j = 1:length(frame.tracks)
            tr = frame.tracks(j);
            gid = tr.id;
            tid = tr.true_id;
            
            if tid <= 0, continue; end 
            
            pos_ecef = tr.state(1:3)';
            pos_ned = ecef_to_ned(pos_ecef, ref_ecef, ref_lla);
            pos_enu = [pos_ned(2); pos_ned(1); -pos_ned(3)];
            
            if ~isKey(gr_db, gid)
                entry = struct('id', gid, 'source', tr.source, 'times', t, ...
                               'enu', pos_enu, 'true_ids', tid);
                gr_db(gid) = entry;
            else
                entry = gr_db(gid);
                entry.times(end+1) = t;
                entry.enu(:, end+1) = pos_enu;
                entry.true_ids(end+1) = tid;
                gr_db(gid) = entry;
            end
            all_sources{end+1} = tr.source;
        end
    end

    % 动态提取雷达站数量与颜色映射
    u_sources = unique(all_sources);
    if isempty(u_sources)
        error('日志中没有发现任何雷达站数据！');
    end
    color_palette = lines(max(2, length(u_sources))); 
    source_color_map = containers.Map(u_sources, num_cell(color_palette(1:length(u_sources), :)));

    % ==========================================
    % 3. 建立物理真值到雷达航迹的映射反查表
    % ==========================================
    tgt_db = containers.Map('KeyType', 'int32', 'ValueType', 'any');
    g_keys = cell2mat(keys(gr_db));
    
    for i = 1:length(g_keys)
        gid = g_keys(i);
        entry = gr_db(gid);
        u_tids = unique(entry.true_ids);
        u_tids(u_tids <= 0) = []; 
        
        for j = 1:length(u_tids)
            tid = u_tids(j);
            if ~isKey(tgt_db, tid)
                tgt_db(tid) = gid;
            else
                tgt_db(tid) = unique([tgt_db(tid), gid]);
            end
        end
    end
    
    u_ids = sort(cell2mat(keys(tgt_db))); 
    max_t = sim_config.t_total;

    if isempty(u_ids)
        error('没有找到任何具有真实物理 ID 的地面航迹！');
    end

    % ==========================================
    % 4. 构建 UI 界面
    % ==========================================
    fig = uifigure('Name', '地面雷达跟踪效果展示', 'Position', [50, 50, 1400, 850], 'Color', 'w');
    main_layout = uigridlayout(fig, [2, 1], 'RowHeight', {'3x', '2x'}, 'Padding', [15 15 15 15]);
    
    tg_macro = uitabgroup(main_layout);
    tg_macro.Layout.Row = 1; tg_macro.Layout.Column = 1;
    
    pnl_micro = uipanel(main_layout, 'Title', '断迹与错联情况', 'FontSize', 12, 'FontWeight', 'bold', 'BackgroundColor', '#F8F9FA');
    pnl_micro.Layout.Row = 2; pnl_micro.Layout.Column = 1;
    
    grid_micro = uigridlayout(pnl_micro, [2, 3], 'RowHeight', {35, '1x'}, 'ColumnWidth', {'1x', 160, 160}, 'Padding', [5 5 5 5]);
    lbl_title = uilabel(grid_micro, 'Text', '请在上方选择目标...', 'FontSize', 13, 'FontColor', [0 0.3 0.6], 'FontWeight', 'bold');
    lbl_title.Layout.Row = 1; lbl_title.Layout.Column = 1;
    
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

    % ==========================================
    % 5. 绘制宏观图 (Macro View) 
    % ==========================================
    CHUNK_SIZE = 25; 
    n_chunks = ceil(length(u_ids) / CHUNK_SIZE);
    ax_macros = gobjects(n_chunks, 1);
    chunk_id_list = cell(n_chunks, 1);
    
    for k = 1:n_chunks
        s_idx = (k-1)*CHUNK_SIZE + 1; e_idx = min(k*CHUNK_SIZE, length(u_ids));
        c_ids = u_ids(s_idx:e_idx); chunk_id_list{k} = c_ids;
        
        t = uitab(tg_macro, 'Title', sprintf('物理目标 %d ~ %d', min(c_ids), max(c_ids)), 'BackgroundColor', 'w');
        ax = uiaxes(uigridlayout(t, [1, 1], 'Padding', [0 0 0 0]));
        ax.Layout.Row = 1; ax.Layout.Column = 1; hold(ax, 'on'); grid(ax, 'on'); 

        for i = 1:length(c_ids)
            plot(ax, [0, max_t+5], [c_ids(i), c_ids(i)], '-', 'Color', [0.9, 0.9, 0.9], 'LineWidth', 1.5, 'HitTest', 'off');
        end

        for i = 1:length(c_ids)
            tid = c_ids(i);
            gids_for_tid = tgt_db(tid);
            
            for j = 1:length(gids_for_tid)
                gid = gids_for_tid(j);
                entry = gr_db(gid);
                
                mask = (entry.true_ids == tid);
                plot_t = entry.times; plot_t(~mask) = NaN; 
                
                l_color = source_color_map(entry.source);
                y_offset = (find(strcmp(u_sources, entry.source)) - 1.5) * 0.2; 
                
                plot(ax, plot_t, repmat(tid + y_offset, 1, length(plot_t)), '.-', 'Color', l_color, 'LineWidth', 4, 'HitTest', 'off');
            end
        end
        
        ax.YDir = 'reverse'; ax.YTick = c_ids; 
        ylim(ax, [min(c_ids)-1, max(c_ids)+1]); xlim(ax, [0, max_t+5]);
        xlabel(ax, '仿真时间 (s)', 'FontWeight', 'bold'); ylabel(ax, '物理真值 ID (True ID)', 'FontWeight', 'bold');
        
        h_legs = gobjects(length(u_sources), 1);
        for s_i = 1:length(u_sources)
            h_legs(s_i) = plot(ax, NaN, NaN, '-', 'Color', source_color_map(u_sources{s_i}), 'LineWidth', 4);
        end
        legend(ax, h_legs, u_sources, 'Location', 'northeast', 'FontSize', 10);
        
        ax.ButtonDownFcn = @(src, event) on_macro_click(event, c_ids, ax_micro, lbl_title, tbl_targets, btn_3d, tgt_db, gr_db, max_t);
        ax_macros(k) = ax;
    end

    % ==========================================
    % 6. 交互逻辑
    % ==========================================
    current_selected_tid = u_ids(1);
    t_data{1, 1} = true;
    tbl_targets.Data = t_data;
    btn_3d.Enable = 'on';
    update_micro_view(ax_micro, lbl_title, tgt_db, gr_db, current_selected_tid, max_t);
    
    btn_3d.ButtonPushedFcn = @(src, event) open_3d_viewer_from_table(tbl_targets, tgt_db, gr_db, gt, ref_ecef, ref_lla, sim_config);

    function on_macro_click(event, c_ids, ax_micro, lbl_title, tbl_targets, btn_3d, tgt_db, gr_db, max_t)
        clk_y = event.IntersectionPoint(2); 
        [~, min_idx] = min(abs(c_ids - clk_y));
        clicked_tid = c_ids(min_idx);
        
        t_data_now = tbl_targets.Data;
        t_data_now(:, 1) = {false}; 
        row_idx = find(tbl_targets.UserData == clicked_tid, 1);
        if ~isempty(row_idx)
            t_data_now{row_idx, 1} = true;
            scroll(tbl_targets, 'row', row_idx);
        end
        tbl_targets.Data = t_data_now;
        
        update_btn_state(tbl_targets, btn_3d);
        update_micro_view(ax_micro, lbl_title, tgt_db, gr_db, clicked_tid, max_t);
    end

    function open_3d_viewer_from_table(tbl, tgt_db, gr_db, gt, ref_ecef, ref_lla, sim_config)
        selected_flags = cell2mat(tbl.Data(:, 1));
        tid_list = tbl.UserData(selected_flags);
        if isempty(tid_list), return; end
        open_3d_viewer(tid_list, tgt_db, gr_db, gt, ref_ecef, ref_lla, sim_config);
    end
end

% =========================================================================
% 微观视图：展示雷达航迹的一生
% =========================================================================
function update_micro_view(ax, lbl_title, tgt_db, gr_db, tid, max_t)
    cla(ax); 
    lbl_title.Text = sprintf('详细信息: 追踪 T%d 的雷达航迹完整存活时间 (红色为错联时段)', tid);
    
    if ~isKey(tgt_db, tid), return; end
    related_gids = tgt_db(tid); n_tracks = length(related_gids);
    
    for i = 1:n_tracks
        plot(ax, [0, max_t+5], [i, i], '-', 'Color', [0.95 0.95 0.95], 'LineWidth', 20); 
    end
    y_labels = cell(1, n_tracks);
    
    for i = 1:n_tracks
        gid = related_gids(i); entry = gr_db(gid);
        mask_correct = (entry.true_ids == tid); mask_wrong = ~mask_correct;
        
        t_corr = entry.times; t_corr(~mask_correct) = NaN;
        plot(ax, t_corr, repmat(i, 1, length(t_corr)), '.-', 'Color', [0, 0.4470, 0.7410], 'LineWidth', 5, 'MarkerSize', 15);
        
        t_wrng = entry.times; t_wrng(~mask_wrong) = NaN;
        plot(ax, t_wrng, repmat(i, 1, length(t_wrng)), '.-', 'Color', [0.85, 0.325, 0.098], 'LineWidth', 5, 'MarkerSize', 15);
        
        text(ax, entry.times(1), i+0.25, '建批', 'Color', [0 0.5 0], 'FontSize', 9, 'FontWeight', 'bold');
        text(ax, entry.times(end), i+0.25, '终结', 'Color', 'r', 'FontSize', 9, 'FontWeight', 'bold');
        
        y_labels{i} = sprintf('%s (ID:%d)', entry.source, entry.id);
    end
    ax.YTick = 1:n_tracks; ax.YTickLabel = y_labels;
    ylim(ax, [0.5, n_tracks + 0.8]); xlim(ax, [0, max_t+5]);
    xlabel(ax, '仿真时间 (s)', 'FontWeight', 'bold');
end

% =========================================================================
% 3D 视图：物理真相与被错联目标同框 
% =========================================================================
function open_3d_viewer(tid_list, tgt_db, gr_db, gt, ref_ecef, ref_lla, sim_config)
    if length(tid_list) == 1
        title_str = sprintf('单目标视图 (物理真实 ID: %d)', tid_list(1));
    else
        title_str = sprintf('多目标视图 (选中 %d 个目标)', length(tid_list));
    end

    fig3d = uifigure('Name', title_str, 'Position', [200, 150, 1100, 800], 'Color', 'w');
    ax3d = uiaxes(uigridlayout(fig3d, [1,1], 'Padding', [0 0 0 0]));
    ax3d.Layout.Row = 1; ax3d.Layout.Column = 1;
    hold(ax3d, 'on'); grid(ax3d, 'on'); view(ax3d, 30, 30); axis(ax3d, 'equal');
    title(ax3d, title_str, 'FontSize', 15, 'FontWeight', 'bold');
    
    if isfield(sim_config, 'ground_radars') && ~isempty(sim_config.ground_radars)
        for i = 1:length(sim_config.ground_radars)
            gr = sim_config.ground_radars(i);
            pos_ecef = wgs84_to_ecef(gr.pos_lla(1), gr.pos_lla(2), gr.pos_lla(3));
            pos_ned = ecef_to_ned(pos_ecef, ref_ecef, ref_lla);
            pos_enu = [pos_ned(2); pos_ned(1); -pos_ned(3)];
            
            plot3(ax3d, pos_enu(1), pos_enu(2), pos_enu(3), '^', 'MarkerFaceColor', '#D95319', ...
                'MarkerEdgeColor', 'k', 'MarkerSize', 14, 'LineWidth', 1.5, 'DisplayName', sprintf('雷达站 GR%d', gr.id));
            text(ax3d, pos_enu(1), pos_enu(2), pos_enu(3) + 1200, sprintf('GR%d 位置', gr.id), ...
                'Color', '#D95319', 'FontWeight', 'bold', 'FontSize', 11, 'HorizontalAlignment', 'center');
        end
    end

    all_gids = [];
    for k = 1:length(tid_list)
        if isKey(tgt_db, tid_list(k)), all_gids = [all_gids, tgt_db(tid_list(k))]; end
    end
    all_gids = unique(all_gids);
    
    all_tids_involved = [];
    for k = 1:length(all_gids)
        entry = gr_db(all_gids(k));
        all_tids_involved = [all_tids_involved, entry.true_ids];
    end
    all_tids_involved = unique(all_tids_involved);
    all_tids_involved(all_tids_involved <= 0) = [];
    
    tgt_colors = lines(max(7, length(all_tids_involved)));

    % ★ 绘制物理真值线，并加入明确的起点标识
    for k = 1:length(all_tids_involved)
        tid = all_tids_involved(k);
        c = tgt_colors(k, :); 
        
        is_main = ismember(tid, tid_list);
        if is_main, l_style = '-'; l_width = 1.5; name_prefix = '★ 主目标真值';
        else, l_style = '--'; l_width = 1.0; name_prefix = '被错联的目标真值'; end

        gt_idx = find([gt.target_info.id] == tid, 1);
        if ~isempty(gt_idx)
            traj = gt.target_traj(gt_idx);
            valid_idx = find(traj.time > 0);
            pos_ecef = traj.pos_ecef(:, valid_idx);
            pos_enu = zeros(3, length(valid_idx));
            for v = 1:length(valid_idx)
                pos_ned = ecef_to_ned(pos_ecef(:, v)', ref_ecef, ref_lla);
                pos_enu(:, v) = [pos_ned(2); pos_ned(1); -pos_ned(3)];
            end
            plot3(ax3d, pos_enu(1,:), pos_enu(2,:), pos_enu(3,:), l_style, 'Color', c, ...
                'LineWidth', l_width, 'DisplayName', sprintf('%s (T%d)', name_prefix, tid));
            plot3(ax3d, pos_enu(1,:), pos_enu(2,:), zeros(size(pos_enu(3,:))), '-', ...
                'Color', [0.9 0.9 0.9], 'HandleVisibility', 'off');
                
            % ★ 核心新增: 在物理真值的起点打上明确的方形标记，标示航迹走向
            plot3(ax3d, pos_enu(1,1), pos_enu(2,1), pos_enu(3,1), 's', ...
                'MarkerFaceColor', c, 'MarkerEdgeColor', 'w', 'MarkerSize', 7, ...
                'HandleVisibility', 'off');
            text(ax3d, pos_enu(1,1), pos_enu(2,1), pos_enu(3,1) + 600, ...
                sprintf('起点 (T%d)', tid), 'Color', c, 'FontSize', 9, ...
                'FontWeight', 'bold', 'HorizontalAlignment', 'center');
        end
    end
    
    % 绘制雷达底层航迹，按目标分配同色系梯度颜色
    for t_idx = 1:length(all_tids_involved)
        current_tid = all_tids_involved(t_idx);
        base_color = tgt_colors(t_idx, :);
        
        if ~isKey(tgt_db, current_tid), continue; end
        
        gids_for_this_tid = tgt_db(current_tid);
        
        for j = 1:length(gids_for_this_tid)
            gid = gids_for_this_tid(j);
            entry = gr_db(gid);
            
            mask = (entry.true_ids == current_tid);
            if sum(mask) == 0, continue; end
            
            c_shade = get_color_shade(base_color, j);
            
            pts = entry.enu; pts(:, ~mask) = NaN;
            
            h_trk = plot3(ax3d, pts(1,:), pts(2,:), pts(3,:), '.-', 'Color', c_shade, ...
                'LineWidth', 2.0, 'MarkerSize', 10, 'DisplayName', sprintf('%s 航迹 G%d (跟踪 T%d)', entry.source, gid, current_tid));
            
            try
                h_trk.DataTipTemplate.DataTipRows(1).Label = '东向 (E)';
                h_trk.DataTipTemplate.DataTipRows(2).Label = '北向 (N)';
                h_trk.DataTipTemplate.DataTipRows(3).Label = '高度 (U)';
                h_trk.DataTipTemplate.DataTipRows(end+1) = dataTipTextRow('内部航迹 ID', repmat({num2str(gid)}, 1, length(entry.times)));
                h_trk.DataTipTemplate.DataTipRows(end+1) = dataTipTextRow('当前错联实体', repmat({num2str(current_tid)}, 1, length(entry.times)));
            catch
            end
        end
    end
    
    xlabel(ax3d, '东向 East (m)', 'FontWeight', 'bold', 'FontSize', 11); 
    ylabel(ax3d, '北向 North (m)', 'FontWeight', 'bold', 'FontSize', 11); 
    zlabel(ax3d, '高度 Up (m)', 'FontWeight', 'bold', 'FontSize', 11);
    legend(ax3d, 'Location', 'northeast', 'FontSize', 10);
end

% 辅助函数: 元胞数组处理
function c = num_cell(mat)
    c = cell(size(mat, 1), 1);
    for i = 1:size(mat, 1)
        c{i} = mat(i, :);
    end
end

% 辅助函数: 同色系梯度着色生成器
function c_out = get_color_shade(c_in, idx)
    switch mod(idx-1, 5)
        case 0, c_out = c_in;                           
        case 1, c_out = c_in * 0.4;                     
        case 2, c_out = c_in + (1 - c_in) * 0.6;        
        case 3, c_out = c_in * 0.7;                     
        case 4, c_out = c_in + (1 - c_in) * 0.3;        
    end
    c_out = max(0, min(1, c_out)); 
end