function test_simulation_gui_windows(output_dir)
% TEST_SIMULATION_GUI_WINDOWS 验证独立绘图窗口、回放和关闭生命周期。
% 输入：output_dir为可选截图目录（字符路径），默认空表示不导出截图。
% 输出：无；失败时assert报错，成功时打印TEST_SIMULATION_GUI_WINDOWS_OK。
% 单位：测试时长2s、步长使用默认0.02s、测试雷达量程80km（内部m）。
% 约束：在无其他主控GUI的会话中运行；仅测试会话覆盖雷达量程和检测概率，
% 生成20目标并走场景/传感器与回放链，不修改正式配置文件或算法模块。
% 异常/清理：onCleanup关闭测试主控及其附属窗口，未传路径时不写截图。

    if nargin < 1
        output_dir = '';
    end
    simulation_gui();
    main_fig = findall(groot, 'Type', 'figure', 'Tag', 'simulation_gui');
    assert(isscalar(main_fig), '测试应在没有其他主控窗口的会话中运行');
    cleanup = onCleanup(@() close_if_valid(main_fig)); %#ok<NASGU>
    app = main_fig.UserData;
    view3d = app.h_view3d_fig;
    view2d = app.h_view2d_fig;
    assert(view3d ~= view2d && view3d ~= main_fig && view2d ~= main_fig);
    assert(ancestor(app.h_axes3d, 'figure') == view3d);
    assert(ancestor(app.h_axes2d, 'figure') == view2d);
    assert(strcmp(view3d.WindowStyle, 'normal') && strcmp(view2d.WindowStyle, 'normal'));
    assert(strcmp(view3d.Resize, 'on') && strcmp(view2d.Resize, 'on'));
    view3d.WindowState = 'maximized';
    view2d.WindowState = 'maximized';
    drawnow;
    assert(strcmp(view3d.WindowState, 'maximized'));
    assert(strcmp(view2d.WindowState, 'maximized'));
    view3d.WindowState = 'normal';
    view2d.WindowState = 'normal';

    close(view3d);
    assert(isvalid(view3d) && strcmp(view3d.Visible, 'off'));
    assert(isvalid(app.h_axes3d) && strcmp(view2d.Visible, 'on'));
    reopen = findall(main_fig, 'Tag', 'open_3d_window');
    feval(reopen.ButtonPushedFcn, reopen, []);
    assert(strcmp(view3d.Visible, 'on'));
    close(view2d);
    reopen = findall(main_fig, 'Tag', 'open_2d_window');
    feval(reopen.ButtonPushedFcn, reopen, []);
    assert(strcmp(view2d.Visible, 'on'));

    % 短时场景覆盖实时绘制和最终回放初始化，运行期间隐藏其中一幅图。
    app.h_sim_time.Value = '2';
    app.h_scn_type.Value = 'groups20_parallel_separated';
    generate = findall(main_fig, 'Type', 'uibutton', 'Text', '生成场景');
    feval(generate.ButtonPushedFcn, generate, []);
    % 测试会话扩大雷达量程，保证两幅图都有可见量测用于渲染校验。
    app = main_fig.UserData;
    app.sensor_custom_params.radar.max_range = 80e3;
    app.sensor_custom_params.radar.ref_range = 80e3;
    app.sensor_custom_params.radar.pd = 1;
    main_fig.UserData = app;
    close(view3d);
    feval(app.h_scene_only_btn.ButtonPushedFcn, app.h_scene_only_btn, []);
    app = main_fig.UserData;
    assert(~app.sim_running && ~isempty(app.results));
    assert(app.anim_data.n_steps == 100);
    assert(isvalid(app.anim_data.h_own_head3d) && isvalid(app.anim_data.h_own_head2d));
    assert(strcmp(view3d.Visible, 'off'));
    feval(app.h_pb_reset.ButtonPushedFcn, app.h_pb_reset, []);
    app = main_fig.UserData;
    assert(app.playback_frame == 1);
    reopen = findall(main_fig, 'Tag', 'open_3d_window');
    feval(reopen.ButtonPushedFcn, reopen, []);
    app.h_pb_slider.Value = app.anim_data.n_steps;
    feval(app.h_pb_slider.ValueChangedFcn, app.h_pb_slider, []);
    app = main_fig.UserData;
    assert(any(isfinite(app.live_view.h_esm3d.XData)));
    assert(any(isfinite(app.live_view.h_esm2d.XData)));
    radar_x = app.live_view.h_radar2d.XData;
    radar_y = app.live_view.h_radar2d.YData;
    assert(any(radar_x >= app.h_axes2d.XLim(1) & radar_x <= app.h_axes2d.XLim(2) & ...
        radar_y >= app.h_axes2d.YLim(1) & radar_y <= app.h_axes2d.YLim(2)));
    drawnow;
    if ~isempty(output_dir)
        if ~isfolder(output_dir)
            mkdir(output_dir);
        end
        exportgraphics(app.h_axes3d, fullfile(output_dir, 'scene_3d.png'));
        exportgraphics(app.h_axes2d, fullfile(output_dir, 'scene_2d.png'));
    end

    % 主控关闭必须清理绘图窗口和实际回放 timer，包括运行状态下的关闭。
    feval(app.h_pb_reset.ButtonPushedFcn, app.h_pb_reset, []);
    app.h_pb_skip.Value = 1;
    app.h_pb_speed.Value = 1;
    feval(app.h_pb_play.ButtonPushedFcn, app.h_pb_play, []);
    % 等待真实回放事件进入并返回，避免只测到timer启动回调尚未完成的状态。
    pause(0.1);
    app = main_fig.UserData;
    playback_timer = app.playback_timer;
    assert(~isempty(playback_timer) && isvalid(playback_timer));
    app.sim_running = true;
    main_fig.UserData = app;
    close(main_fig);
    assert(~isvalid(main_fig) && ~isvalid(view3d) && ~isvalid(view2d));
    % 主控立即销毁，StopFcn在当前回放回调返回后处理定时器删除。
    pause(0.1);
    assert(~isvalid(playback_timer));
    fprintf('TEST_SIMULATION_GUI_WINDOWS_OK\n');
end

function close_if_valid(fig)
    % CLOSE_IF_VALID 测试结束或断言失败时清理仍存在的主控窗口。
    % 输入：fig为测试拥有的主控句柄；输出：无；单位不适用。
    % 默认/异常：有效时调用主控关闭回调，无效时不处理；不关闭其他会话窗口。
    if isvalid(fig)
        close(fig);
    end
end
