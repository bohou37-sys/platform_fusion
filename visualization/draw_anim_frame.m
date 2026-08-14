
function draw_anim_frame(anim_data, frame_idx)
    if frame_idx < 1
        frame_idx = 1;
    end
    if frame_idx > anim_data.n_steps
        frame_idx = anim_data.n_steps;
    end

    max_history_steps = frame_idx;
    if isfield(anim_data, 'display_max_history_steps')
        max_history_steps = anim_data.display_max_history_steps;
    end
    max_points = 500;
    if isfield(anim_data, 'display_max_points')
        max_points = anim_data.display_max_points;
    end
    idx = select_display_indices(frame_idx, max_history_steps, max_points);
    t_now = frame_idx * anim_data.dt;

    % ===== 更新本机 =====
    % 3D线
    set(anim_data.h_own_line3d, ...
        'XData', anim_data.own_enu(1, idx), ...
        'YData', anim_data.own_enu(2, idx), ...
        'ZData', anim_data.own_enu(3, idx));
    % 3D当前位置
    set(anim_data.h_own_head3d, ...
        'XData', anim_data.own_enu(1, frame_idx), ...
        'YData', anim_data.own_enu(2, frame_idx), ...
        'ZData', anim_data.own_enu(3, frame_idx));
    % 2D线（20目标有界交叉场景使用相对本机局部坐标）
    own_enu_2d = anim_data.own_enu;
    tgt_enu_2d = anim_data.tgt_enu;
    if isfield(anim_data, 'own_enu_2d')
        own_enu_2d = anim_data.own_enu_2d;
    end
    if isfield(anim_data, 'tgt_enu_2d')
        tgt_enu_2d = anim_data.tgt_enu_2d;
    end
    set(anim_data.h_own_line2d, ...
        'XData', own_enu_2d(1, idx), ...
        'YData', own_enu_2d(2, idx));
    % 2D当前位置
    set(anim_data.h_own_head2d, ...
        'XData', own_enu_2d(1, frame_idx), ...
        'YData', own_enu_2d(2, frame_idx));

    % ===== 更新目标 =====
    for ti = 1:anim_data.n_targets
        enu = anim_data.tgt_enu{ti};
        % 3D线
        set(anim_data.h_tgt_line3d{ti}, ...
            'XData', enu(1, idx), ...
            'YData', enu(2, idx), ...
            'ZData', enu(3, idx));
        % 3D当前位置
        set(anim_data.h_tgt_head3d{ti}, ...
            'XData', enu(1, frame_idx), ...
            'YData', enu(2, frame_idx), ...
            'ZData', enu(3, frame_idx));
        % 2D线
        set(anim_data.h_tgt_line2d{ti}, ...
            'XData', tgt_enu_2d{ti}(1, idx), ...
            'YData', tgt_enu_2d{ti}(2, idx));
        % 2D当前位置
        set(anim_data.h_tgt_head2d{ti}, ...
            'XData', tgt_enu_2d{ti}(1, frame_idx), ...
            'YData', tgt_enu_2d{ti}(2, frame_idx));
    end

    % ===== 更新时间显示 =====
    time_str = sprintf('t = %.1fs / %.1fs  [帧 %d/%d]', ...
        t_now, anim_data.t_total, frame_idx, anim_data.n_steps);
    three_d_title = '3D轨迹';
    if isfield(anim_data, 'two_d_local_view') && anim_data.two_d_local_view
        three_d_title = '3D全局轨迹（含本机前飞）';
    end
    set(anim_data.h_time_txt3d, 'String', ...
        sprintf('%s  %s', three_d_title, time_str));
    two_d_title = '俯视图';
    if isfield(anim_data, 'two_d_local_view') && anim_data.two_d_local_view
        two_d_title = '目标交叉局部俯视图 (相对本机)';
    end
    set(anim_data.h_time_txt2d, 'String', ...
        sprintf('%s  %s', two_d_title, time_str));

end
