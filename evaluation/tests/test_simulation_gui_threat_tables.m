function test_simulation_gui_threat_tables(output_dir)
% TEST_SIMULATION_GUI_THREAT_TABLES 验证真实融合链到双表、回放和独立评估窗口。
% 输入：可选output_dir为截图目录，默认空不写截图；输出：无，失败断言/成功OK。
% 单位：两目标距本机约5km、测试1s、默认步长0.02s，位置内部m、速度m/s。
% 约束：在无其他主控GUI的会话中运行，正式四模块算法不作替换；只修改测试
% 会话的目标和时间，临时目录接收模块输出。onCleanup关闭测试窗口并恢复工作目录。
% 覆盖：表格父窗口、同帧匹配、排序/高亮、当前/末帧一致、回放清空、评估最大化。

    if nargin < 1
        output_dir = '';
    end
    original_dir = pwd;
    work_dir = tempname;
    mkdir(work_dir);
    cd(work_dir);
    folder_cleanup = onCleanup(@() restore_directory(original_dir)); %#ok<NASGU>
    simulation_gui();
    main_fig = findall(groot, 'Type', 'figure', 'Tag', 'simulation_gui');
    assert(isscalar(main_fig));
    window_cleanup = onCleanup(@() close_main(main_fig)); %#ok<NASGU>
    app = main_fig.UserData;
    assert(ancestor(app.h_fusion_table3d, 'figure') == app.h_view3d_fig);
    assert(ancestor(app.h_fusion_table2d, 'figure') == app.h_view2d_fig);
    assert(isempty(app.h_fusion_table3d.Data));
    styles = app.h_fusion_table3d.StyleConfigurations;
    assert(height(styles) == 1 && isequal(styles.TargetIndex{1}, 3));
    options = struct('has_adsb', true, 'has_iff', true, 'is_emitter', true, ...
        'type_name', 'F-16', 'military', 1, 'interClass', 1, ...
        'emitter_params', struct('freq', 9e9, 'pri', 800e-6, 'pw', 2e-6));
    own_lla = [39, 116, 8000];
    own_pos = wgs84_to_ecef(own_lla(1), own_lla(2), own_lla(3));
    targets = [];
    for index = 1:2
        pos = ned_to_ecef([5000, (index * 2 - 3) * 1500, 0], own_pos, own_lla);
        [lat, lon, alt] = ecef_to_wgs84(pos(1), pos(2), pos(3));
        target = create_target(index, 1, index, [lat, lon, alt], ...
            [180, 0, 0], 5, 'CV', [], options);
        targets = [targets, target]; %#ok<AGROW>
    end
    app.targets = targets;
    app.target_count = 2;
    app.h_sim_time.Value = '1';
    app.h_live_labels.Value = false;
    main_fig.UserData = app;
    feval(app.h_run_btn.ButtonPushedFcn, app.h_run_btn, []);
    app = main_fig.UserData;
    assert(~app.sim_running && ~isempty(app.results));
    assert(~isempty(app.results.fusion_tracks_history{end}));
    own_state = struct('pos_ecef', app.results.ground_truth.ownship_traj.pos_ecef(:, end)', ...
        'pos_lla', app.results.ground_truth.ownship_traj.pos_lla(:, end)');
    rows = build_fusion_track_table(app.results.fusion_tracks_history{end}, ...
        app.results.fusion_identity_history{end}, app.results.fusion_threat_history{end}, own_state);
    assert(~isempty(rows));
    assert(isequal(app.h_fusion_table3d.Data, rows));
    assert(isequal(app.h_fusion_table2d.Data, rows));
    scores = cell2mat(rows(:, 3));
    assert(issorted(scores, 'descend'));
    eval_fig = app.h_eval_fig;
    assert(isvalid(eval_fig) && eval_fig ~= main_fig && eval_fig ~= app.h_view3d_fig);
    assert(strcmp(eval_fig.WindowStyle, 'normal'));
    eval_fig.WindowState = 'maximized';
    drawnow;
    assert(strcmp(eval_fig.WindowState, 'maximized'));
    eval_fig.WindowState = 'normal';
    if ~isempty(output_dir)
        if ~isfolder(output_dir), mkdir(output_dir); end
        exportapp(app.h_view3d_fig, fullfile(output_dir, 'threat_table_3d.png'));
        exportapp(app.h_view2d_fig, fullfile(output_dir, 'threat_table_2d.png'));
        exportapp(eval_fig, fullfile(output_dir, 'fusion_evaluation.png'));
    end
    feval(app.h_pb_reset.ButtonPushedFcn, app.h_pb_reset, []);
    app = main_fig.UserData;
    assert(app.playback_frame == 1);
    first_rows = build_fusion_track_table(app.results.fusion_tracks_history{1}, ...
        app.results.fusion_identity_history{1}, app.results.fusion_threat_history{1}, own_state);
    % 首帧雷达未达到起批点数，应清空最终帧列表，避免把末帧威胁留在回放中。
    assert(isempty(first_rows) && isempty(app.h_fusion_table3d.Data));
    app.h_pb_slider.Value = app.anim_data.n_steps;
    feval(app.h_pb_slider.ValueChangedFcn, app.h_pb_slider, []);
    assert(isequal(app.h_fusion_table2d.Data, rows));
    close(eval_fig);
    feval(app.h_show_eval_btn.ButtonPushedFcn, app.h_show_eval_btn, []);
    app = main_fig.UserData;
    assert(isvalid(app.h_eval_fig) && app.h_eval_fig ~= eval_fig);
    feval(app.h_clear_btn.ButtonPushedFcn, app.h_clear_btn, []);
    assert(isempty(app.h_fusion_table3d.Data) && isempty(app.h_fusion_table2d.Data));
    fprintf('TEST_SIMULATION_GUI_THREAT_TABLES_OK\n');
end

function close_main(fig)
% CLOSE_MAIN 关闭测试拥有的有效主控窗口并交由其清理附属窗口。
% 输入figure句柄，输出无，单位不适用；已销毁时返回，不清理其他用户窗口。
    if isvalid(fig), close(fig); end
end

function restore_directory(original_dir)
% RESTORE_DIRECTORY 恢复测试前工作目录，保留临时结果便于定位失败。
% 输入为原目录绝对路径，输出无；单位不适用。异常退出同样由onCleanup调用。
% 约束：不删除目录，不修改项目中用户已有的结果文件。
    cd(original_dir);
end
