function update_anim_frame_titles(anim_data, frame_idx)
% UPDATE_ANIM_FRAME_TITLES 同步两幅态势图的当前显示时刻和基础帧号。
% 输入：anim_data为动画struct，含dt(s)、t_total(s)、n_steps和两幅图标题句柄；
% frame_idx为从1开始的整数基础帧下标，越界时夹紧到[1,n_steps]。
% 输出：无，原位更新有效标题句柄；已销毁的标题跳过，隐藏窗口照常更新。
% 默认/异常：缺省two_d_local_view时使用通用标题；时钟字段须由动画初始化提供，
% n_steps须为正整数。不补造缺失时钟，不改变仿真状态或回放游标。
% 约束：时刻沿用真值层frame_idx*dt约定，保留0.02s基础时钟精度；
% 仅设置文本，不更新轨迹、坐标范围、相机或事件队列，供实时和回放共用。

    frame_idx = max(1, min(frame_idx, anim_data.n_steps));
    time_str = sprintf('t = %.2fs / %.2fs  [帧 %d/%d]', ...
        frame_idx * anim_data.dt, anim_data.t_total, frame_idx, anim_data.n_steps);
    three_d_title = '3D轨迹';
    two_d_title = '俯视图';
    if isfield(anim_data, 'two_d_local_view') && anim_data.two_d_local_view
        three_d_title = '3D全局轨迹（含本机前飞）';
        two_d_title = '目标交叉局部俯视图 (相对本机)';
    end
    if isgraphics(anim_data.h_time_txt3d, 'text')
        set(anim_data.h_time_txt3d, 'String', sprintf('%s  %s', three_d_title, time_str));
    end
    if isgraphics(anim_data.h_time_txt2d, 'text')
        set(anim_data.h_time_txt2d, 'String', sprintf('%s  %s', two_d_title, time_str));
    end
end
