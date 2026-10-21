
function draw_anim_frame(anim_data, frame_idx)
% DRAW_ANIM_FRAME 绘制指定基础帧的真值动画及共用时间标题。
% 输入：anim_data为已初始化的动画struct，含ENU轨迹(m)、时钟(s)及图形句柄；
% frame_idx为从1开始的整数帧下标，越界时夹紧到有效范围。
% 输出：无，原位更新两幅图的本机/目标轨迹、当前点和时间标题。
% 默认/异常：未指定历史窗口时显示至当前帧，单轨迹默认最多500点；
% 缺少局部俯视坐标时使用全局ENU。调用方须保证轨迹与点线句柄有效。
% 约束：只服务初始化、回放和末帧真值绘制；实时量测/融合刷新不调用整帧
% 真值绘制，仅共用标题更新函数，不重置用户相机或坐标范围。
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

    update_anim_frame_titles(anim_data, frame_idx);

end
