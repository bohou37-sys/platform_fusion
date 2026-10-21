function test_simulation_gui_playback_lifecycle()
% TEST_SIMULATION_GUI_PLAYBACK_LIFECYCLE 验证回放状态和R2022定时器销毁路径。
% 输入/输出：无；失败抛出断言，成功输出稳定OK标记。
% 单位：测试场景2s/0.02s，timer约33ms；播放速度/步间隔为无量纲/帧。
% 范围：真实GUI和timer，覆盖快速暂停/恢复、过期回调、复位、自动末帧、停止、
% 清图、启动即关闭和绘图回调内关闭；不修改算法和默认配置。临时目录接收输出。
% 异常：捕获并排查事件队列排空后的timercb报错，不能只凭主断言或进程退出码判定。

    original_dir = pwd;
    work_dir = tempname;
    mkdir(work_dir);
    cd(work_dir);
    folder_cleanup = onCleanup(@() cd(original_dir)); %#ok<NASGU>
    failure = [];
    transcript = evalc(['try; exercise_playback_states(); ' ...
        'catch test_error; failure = test_error; end; pause(0.2);']);
    fprintf('%s', transcript);
    if ~isempty(failure)
        rethrow(failure);
    end
    assert(~contains(transcript, 'timercb') && ~contains(transcript, 'MATLAB:timer:'), ...
        '事件队列仍报告定时器错误：%s', transcript);
    fprintf('TEST_SIMULATION_GUI_PLAYBACK_LIFECYCLE_OK\n');
end

function exercise_playback_states()
% EXERCISE_PLAYBACK_STATES 在有界事件队列等待下执行真实回放状态转换。
% 输入/输出无；单位沿用主测试。仅操作自身窗口并验证同Tag的其他timer不被清理。
% 默认/异常：onCleanup回收测试资源；所有异步销毁均排空事件队列后再断言。
    other_timer = timer('ExecutionMode', 'fixedSpacing', 'Period', 10, ...
        'StartDelay', 10, 'TimerFcn', @(~, ~) [], 'Tag', 'playback_timer');
    other_cleanup = onCleanup(@() release_timer(other_timer)); %#ok<NASGU>
    start(other_timer);
    main_fig = create_fixture();
    main_cleanup = onCleanup(@() close_main(main_fig)); %#ok<NASGU>
    app = main_fig.UserData;

    for index = 1:20
        invoke(app.h_pb_play);
        current_app = main_fig.UserData;
        current_timer = current_app.playback_timer;
        assert(isvalid(current_timer));
        if index == 1
            old_tick = current_timer.TimerFcn;
            old_timer = current_timer;
        end
        invoke(app.h_pb_play);
        assert_stopped(main_fig);
    end
    pause(0.1);
    assert(~isvalid(old_timer));
    invoke(app.h_pb_play);
    current_app = main_fig.UserData;
    frame_before = current_app.playback_frame;
    feval(old_tick, old_timer, []);
    current_app = main_fig.UserData;
    assert(current_app.playback_frame == frame_before, '过期回调不得推进新回放');
    wait_clock = tic;
    while toc(wait_clock) < 2 && current_app.playback_frame == frame_before
        pause(0.02);
        current_app = main_fig.UserData;
    end
    assert(current_app.playback_frame > frame_before, '真实TimerFcn应能推进帧');
    invoke(app.h_pb_reset);
    assert_stopped(main_fig);
    current_app = main_fig.UserData;
    assert(current_app.playback_frame == 1);

    % 显式触发已发出停止请求的StopFcn，覆盖停止队列尚未排空的删除边界。
    invoke(app.h_pb_play);
    current_app = main_fig.UserData;
    deletion_timer = current_app.playback_timer;
    deletion_callback = deletion_timer.StopFcn;
    stop(deletion_timer);
    if isvalid(deletion_timer)
        feval(deletion_callback, deletion_timer, []);
    end
    pause(0.1);
    assert(~isvalid(deletion_timer));
    invoke(app.h_pb_reset);
    assert_stopped(main_fig);

    % 以真实timer回调直接推进末帧，验证停止后不写回已释放的旧句柄。
    app.h_pb_skip.Value = 5;
    app.h_pb_speed.Value = 6;
    invoke(app.h_pb_play);
    current_app = main_fig.UserData;
    end_timer = current_app.playback_timer;
    if ~isempty(end_timer) && isvalid(end_timer)
        feval(end_timer.TimerFcn, end_timer, []);
    end
    pause(0.1);
    assert_stopped(main_fig);
    current_app = main_fig.UserData;
    assert(current_app.playback_frame == current_app.anim_data.n_steps);

    invoke(app.h_pb_reset);
    app.h_pb_skip.Value = 1;
    app.h_pb_speed.Value = 1;
    invoke(app.h_pb_play);
    invoke(app.h_stop_btn);
    assert_stopped(main_fig);
    invoke(app.h_pb_play);
    invoke(app.h_clear_btn);
    assert_stopped(main_fig);
    close(main_fig);
    pause(0.2);
    assert(isvalid(other_timer) && strcmp(other_timer.Running, 'on'));

    % 启动后立即关闭，覆盖尚有TimerFcn/StopFcn待处理的时序。
    for index = 1:3
        close_fig = create_fixture();
        close_cleanup = onCleanup(@() close_main(close_fig));
        close_app = close_fig.UserData;
        invoke(close_app.h_pb_play);
        close(close_fig);
        assert(~isvalid(close_fig));
        pause(0.1);
        clear close_cleanup;
    end

    % 在真实绘制的XData更新事件中关闭主控，令绘图栈面对已销毁坐标轴。
    draw_fig = create_fixture();
    draw_cleanup = onCleanup(@() close_main(draw_fig)); %#ok<NASGU>
    draw_app = draw_fig.UserData;
    listener = addlistener(draw_app.anim_data.h_own_line3d, 'XData', ...
        'PostSet', @(~, ~) close_main(draw_fig)); %#ok<NASGU>
    invoke(draw_app.h_pb_play);
    pause(0.3);
    assert(~isvalid(draw_fig), '绘制回调中的关闭事件必须完成');
    pause(0.2);
    remaining = timerfindall('Tag', 'playback_timer');
    assert(isscalar(remaining) && remaining == other_timer, '不得残留本测试回放timer');
end

function main_fig = create_fixture()
% CREATE_FIXTURE 建立一目标100帧场景和真实回放图元，不执行融合算法。
% 输入无；输出主控figure；场景2s、dt=0.02s、位置WGS-84/deg,m、速度m/s。
% 默认慢速单帧推进；本函数不得在用户已有主控窗口的同一会话执行。
    simulation_gui();
    main_fig = findall(groot, 'Type', 'figure', 'Tag', 'simulation_gui');
    assert(isscalar(main_fig));
    app = main_fig.UserData;
    app.targets = create_target(1, 1, 1, [39.04, 116, 8000], ...
        [180, 0, 0], 5, 'CV', [], struct());
    app.target_count = 1;
    app.h_sim_time.Value = '2';
    app.h_live_labels.Value = false;
    main_fig.UserData = app;
    invoke(app.h_scene_only_btn);
    app = main_fig.UserData;
    assert(~isempty(app.anim_data) && app.anim_data.n_steps == 100);
    invoke(app.h_pb_reset);
    app.h_pb_skip.Value = 1;
    app.h_pb_speed.Value = 1;
end

function assert_stopped(main_fig)
% ASSERT_STOPPED 校验暂停/结束后的原子状态，不接受失效timer句柄占位。
% 输入主控figure、输出无、单位无；异步StopFcn销毁在外层等待后另外校验。
    app = main_fig.UserData;
    assert(~app.playback_playing && isempty(app.playback_timer));
end

function invoke(button)
% INVOKE 同步触发测试窗口按钮的正式回调，不改变控件启用状态。
% 输入button句柄、输出无、单位无；由调用方确保按钮属于有效测试窗口。
    feval(button.ButtonPushedFcn, button, []);
end

function close_main(fig)
% CLOSE_MAIN 回收本测试的有效主控及附属窗口，重复调用无副作用。
% 输入figure句柄、输出无、单位无；不使用close all或全局Tag清理用户窗口。
    if isvalid(fig), close(fig); end
end

function release_timer(timer_object)
% RELEASE_TIMER 回收测试哨兵timer，先解除停止回调以防重复进入销毁逻辑。
% 输入timer句柄、输出无、单位无；已失效时返回，不操作其他timer。
    if isvalid(timer_object)
        timer_object.StopFcn = '';
        stop(timer_object);
        delete(timer_object);
    end
end
