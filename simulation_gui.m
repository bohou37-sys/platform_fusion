function simulation_gui()
% SIMULATION_GUI 空域仿真主控GUI
%
% 提供图形化界面用于:
%   1. 配置本机参数 (位置、速度、运动模型)
%   2. 配置目标列表 (添加/删除/编辑目标)
%   3. 配置仿真参数 (时长、步长)
%   4. 运行仿真
%   5. 3D轨迹可视化
% 输入/输出：无；主控状态保存在主控figure.UserData，创建两个独立绘图窗口。
% 单位：内部位置m、时间s；界面角度和坐标转换按各配置字段约定处理。
% 默认行为：启动时显示主控和两个可最大化的非模态绘图窗口。
% 生命周期：绘图窗口X仅隐藏，主控X销毁全部附属窗口并停止回放。
% 异常/边界：入口解析失败时报错；本函数调度正式模块并显示结果，
% 窗口布局和显隐不参与传感器、融合、识别或威胁算法计算。
    % 从本文件位置解析工程路径，避免当前工作目录改变函数优先级。
    project_root = fileparts(mfilename('fullpath'));
    platform_fusion_root = fullfile(project_root, 'platform_fusion');
    fusion_root = fullfile(project_root, 'fusion');
    addpath(genpath(project_root), '-end');
    addpath(platform_fusion_root, '-begin');

    % GUI恢复调用fusion目录下的正式融合总入口。
    expected_fusion_entry = fullfile(fusion_root, 'run_fusion.m');
    actual_fusion_entry = which('run_fusion');
    if isempty(actual_fusion_entry) || ~strcmpi(actual_fusion_entry, expected_fusion_entry)
        error('simulation_gui:FusionEntryNotFound', ...
            '平台融合入口解析失败，期望: %s，实际: %s', ...
            expected_fusion_entry, actual_fusion_entry);
    end

    % ===== 应用数据 (存储在figure的UserData中) =====
    app = struct();
    app.targets = [];       % 目标struct数组
    app.target_count = 0;   % 目标计数器 (用于ID递增)
    app.sim_running = false;
    app.close_requested = false;
    app.results = [];       % 仿真结果

    % 目标型号数据库
    app.target_db = target_database();
    app.db_names = {};
    for ii = 1:length(app.target_db)
        app.db_names{end+1} = app.target_db(ii).name;
    end

    % 运动模型列表
    app.motion_models = {'CV', 'CA', 'CT'};
    app.motion_labels = {'CV (匀速)', 'CA (匀加速)', 'CT (协调转弯)'};

    % 目标类型。型号只定义物理参数，所有对外类型均以该统一目录为准。
    type_catalog = target_type_catalog();
    app.type_codes = [[type_catalog.code], 0];
    app.type_labels = cell(1, numel(app.type_codes));
    for ii = 1:numel(type_catalog)
        app.type_labels{ii} = sprintf('%s(%d)', ...
            type_catalog(ii).name_cn, type_catalog(ii).code);
    end
    app.type_labels{end} = '未知(0)';

    % 敌我
    app.affil_codes  = [0, 1, 2, 3];
    app.affil_labels = {'未知(0)', '敌方(1)', '我方(2)', '友方(3)'};

    % 传感器列表
    app.sensor_names = {'radar', 'eoir', 'esm', 'iff', 'adsb', 'tcas'};
    app.sensor_labels = {'雷达', '光电告警', '雷达告警', 'ADI', 'ADS-B', 'TCAS'};

    % 回放状态 (提前初始化, 避免cb_close访问不存在字段)
    app.anim_data = [];
    app.playback_timer = [];
    app.playback_playing = false;
    app.playback_frame = 1;
    app.playback_speed_vals = [1, 2, 5, 10, 20, 50];
    app.playback_skip_vals  = [1, 5, 10, 50, 100];

    app.h_sensor_table = [];
    app.h_eval_fig = [];
    app.h_view3d_fig = [];
    app.h_view2d_fig = [];
    app.h_fusion_table3d = [];
    app.h_fusion_table2d = [];
    app.h_fusion_table_panel3d = [];
    app.h_fusion_table_panel2d = [];
    app.h_progress = [];
    app.h_progress_percent = [];
    app.h_progress_dialog = [];
    app.h_step_log = [];
    app.h_memory_profile = [];
    app.h_show_platform_tracks = [];
    app.h_show_fused_tracks = [];
    app.h_live_display = [];
    app.h_live_refresh_hz = [];
    app.h_live_history_steps = [];
    app.h_live_labels = [];
    app.h_show_radar_meas = [];
    app.h_show_esm_meas = [];
    app.h_radar_history_steps = [];
    app.h_esm_history_steps = [];
    app.h_platform_history_steps = [];
    app.h_system_history_steps = [];
    app.h_show_eval_btn = [];
    app.live_view = [];
    app.live_metrics = live_metrics_init();

    % 传感器自定义参数 (可通过⚙按钮修改)
    app.sensor_custom_params = sensor_params();
    % 地面雷达站列表 (可在GUI中配置)
    default_cfg = default_sim_config();
    app.ground_radars = default_cfg.ground_radars;
    % 场景物理参数档案与随机空域几何配置 (可在GUI"场景配置"对话框中修改)
    app.scenario_profiles = scenario_target_profiles();
    app.scenario_cfg = default_cfg.scenario;

    % ===== 创建主窗口 =====
    fig = uifigure('Name', '空域仿真与多传感器融合追踪系统', ...
        'Position', [50, 50, 600, 850], ...
        'Tag', 'simulation_gui', ...
        'Color', [0.94, 0.94, 0.94], ...
        'Visible', 'off', ...
        'CloseRequestFcn', @cb_close);

    % 主窗口集中承载控制，绘图使用独立窗口。
    main_grid = uigridlayout(fig, [2, 1]);
    main_grid.ColumnWidth = {'1x'};
    main_grid.RowHeight = {32, '1x'};
    main_grid.ColumnSpacing = 10;
    main_grid.RowSpacing = 10;
    main_grid.Padding = [10 10 10 10];

    view_buttons = uigridlayout(main_grid, [1, 2]);
    view_buttons.Layout.Row = 1;
    view_buttons.ColumnWidth = {'1x', '1x'};
    view_buttons.RowHeight = {'1x'};
    view_buttons.Padding = [0 0 0 0];
    uibutton(view_buttons, 'Text', '打开3D轨迹窗口', ...
        'Tag', 'open_3d_window', ...
        'ButtonPushedFcn', @(~, ~) cb_show_view_window('h_view3d_fig'));
    uibutton(view_buttons, 'Text', '打开空域俯视窗口', ...
        'Tag', 'open_2d_window', ...
        'ButtonPushedFcn', @(~, ~) cb_show_view_window('h_view2d_fig'));

    % ===== 左侧控制面板 =====
    % 左侧分为两个功能页签，避免固定高度滚动容器在 R2022 中裁剪底部控件。
    left_panel_outer = uipanel(main_grid, 'Title', '仿真控制', ...
        'FontSize', 12, 'FontWeight', 'bold', 'Tag', 'left_panel');
    left_panel_outer.Layout.Row = 2;
    left_panel_outer.Layout.Column = 1;

    left_outer_grid = uigridlayout(left_panel_outer, [1, 1]);
    left_outer_grid.RowHeight = {'1x'};
    left_outer_grid.ColumnWidth = {'1x'};
    left_outer_grid.Padding = [2 2 2 2];

    left_tabs = uitabgroup(left_outer_grid, 'Tag', 'left_control_tabs');
    left_tabs.Layout.Row = 1;
    left_tabs.Layout.Column = 1;
    scene_tab = uitab(left_tabs, 'Title', '场景配置', 'Tag', 'scene_config_tab');
    runtime_tab = uitab(left_tabs, 'Title', '运行与回放', 'Tag', 'runtime_control_tab');

    % 场景页只保留生成场景所需控件，目标配置始终取得剩余高度。
    left_scene_grid = uigridlayout(scene_tab, [3, 1]);
    left_scene_grid.RowHeight = {84, 238, '1x'};
    left_scene_grid.ColumnWidth = {'1x'};
    left_scene_grid.RowSpacing = 8;
    left_scene_grid.Padding = [8 8 8 8];

    % 运行页独立承载执行、回放和统计，避免被目标编辑区挤压。
    left_runtime_grid = uigridlayout(runtime_tab, [6, 1]);
    left_runtime_grid.RowHeight = {134, 64, 148, 84, '1x', 46};
    left_runtime_grid.ColumnWidth = {'1x'};
    left_runtime_grid.RowSpacing = 8;
    left_runtime_grid.Padding = [8 8 8 8];

    % ----- 仿真参数区域 -----
    sim_panel = uipanel(left_scene_grid, 'Title', '仿真参数', 'FontSize', 10, 'Scrollable', 'on');
    sim_panel.Layout.Row = 1;
    sim_grid = uigridlayout(sim_panel, [2, 6]);
    sim_grid.ColumnWidth = {70, 70, 70, 70, 50, 70};
    sim_grid.RowHeight = {22, 22};
    sim_grid.Padding = [8 8 12 10];
    sim_grid.ColumnSpacing = 8;

    sim_lbl_time = uilabel(sim_grid, 'Text', '总时间(s):', 'HorizontalAlignment', 'left');
    sim_lbl_time.Layout.Row = 1; sim_lbl_time.Layout.Column = 1;
    app.h_sim_time = uieditfield(sim_grid, 'text', 'Value', '300');
    app.h_sim_time.Layout.Row = 1; app.h_sim_time.Layout.Column = 2;

    sim_lbl_dt = uilabel(sim_grid, 'Text', '步长(s):', 'HorizontalAlignment', 'left');
    sim_lbl_dt.Layout.Row = 1; sim_lbl_dt.Layout.Column = 3;
    app.h_sim_dt = uieditfield(sim_grid, 'text', 'Value', '0.02', ...
        'Tooltip', '需 <= 1/(最快传感器数据率); 当前最快为光电告警48Hz, 建议不高于0.02s');
    app.h_sim_dt.Layout.Row = 1; app.h_sim_dt.Layout.Column = 4;

    sim_lbl_seed = uilabel(sim_grid, 'Text', '种子:', 'HorizontalAlignment', 'left');
    sim_lbl_seed.Layout.Row = 1; sim_lbl_seed.Layout.Column = 5;
    app.h_rng_seed = uieditfield(sim_grid, 'text', 'Value', '42');
    app.h_rng_seed.Layout.Row = 1; app.h_rng_seed.Layout.Column = 6;

    sim_lbl_log = uilabel(sim_grid, 'Text', '日志:', 'HorizontalAlignment', 'left');
    sim_lbl_log.Layout.Row = 2; sim_lbl_log.Layout.Column = 1;
    app.h_log_level = uidropdown(sim_grid, 'Items', {'关闭', '错误', '警告', '信息', '调试'}, ...
        'ItemsData', 1:5, 'Value', 3);
    app.h_log_level.Layout.Row = 2; app.h_log_level.Layout.Column = [2 3];

    sim_lbl_scn = uilabel(sim_grid, 'Text', '批数:', 'HorizontalAlignment', 'left');
    sim_lbl_scn.Layout.Row = 2; sim_lbl_scn.Layout.Column = 4;
    app.h_scn_count = uieditfield(sim_grid, 'text', 'Value', '100', ...
        'Tooltip', '随机场景目标批数 (v2文档100, 可配50~100)');
    app.h_scn_count.Layout.Row = 2; app.h_scn_count.Layout.Column = [5 6];

    % ----- 本机配置区域 -----
    own_panel = uipanel(left_scene_grid, 'Title', '本机配置', 'FontSize', 10, 'Scrollable', 'on');
    own_panel.Layout.Row = 2;
    own_grid = uigridlayout(own_panel, [5, 6]);
    own_grid.ColumnWidth = {60, 70, 60, 70, 60, 70};
    own_grid.RowHeight = {22, 22, 22, 22, 105};
    own_grid.Padding = [8 8 12 10];
    own_grid.ColumnSpacing = 8;

    own_lbl_lat = uilabel(own_grid, 'Text', '纬度(°):', 'HorizontalAlignment', 'left');
    own_lbl_lat.Layout.Row = 1; own_lbl_lat.Layout.Column = 1;
    app.h_own_lat = uieditfield(own_grid, 'text', 'Value', '39.0');
    app.h_own_lat.Layout.Row = 1; app.h_own_lat.Layout.Column = 2;
    own_lbl_lon = uilabel(own_grid, 'Text', '经度(°):', 'HorizontalAlignment', 'left');
    own_lbl_lon.Layout.Row = 1; own_lbl_lon.Layout.Column = 3;
    app.h_own_lon = uieditfield(own_grid, 'text', 'Value', '116.0');
    app.h_own_lon.Layout.Row = 1; app.h_own_lon.Layout.Column = 4;
    own_lbl_alt = uilabel(own_grid, 'Text', '高度(m):', 'HorizontalAlignment', 'left');
    own_lbl_alt.Layout.Row = 1; own_lbl_alt.Layout.Column = 5;
    app.h_own_alt = uieditfield(own_grid, 'text', 'Value', '8000');
    app.h_own_alt.Layout.Row = 1; app.h_own_alt.Layout.Column = 6;

    own_lbl_vn = uilabel(own_grid, 'Text', 'Vn(m/s):', 'HorizontalAlignment', 'left');
    own_lbl_vn.Layout.Row = 2; own_lbl_vn.Layout.Column = 1;
    app.h_own_vn = uieditfield(own_grid, 'text', 'Value', '200');
    app.h_own_vn.Layout.Row = 2; app.h_own_vn.Layout.Column = 2;
    own_lbl_ve = uilabel(own_grid, 'Text', 'Ve(m/s):', 'HorizontalAlignment', 'left');
    own_lbl_ve.Layout.Row = 2; own_lbl_ve.Layout.Column = 3;
    app.h_own_ve = uieditfield(own_grid, 'text', 'Value', '0');
    app.h_own_ve.Layout.Row = 2; app.h_own_ve.Layout.Column = 4;
    own_lbl_vd = uilabel(own_grid, 'Text', 'Vd(m/s):', 'HorizontalAlignment', 'left');
    own_lbl_vd.Layout.Row = 2; own_lbl_vd.Layout.Column = 5;
    app.h_own_vd = uieditfield(own_grid, 'text', 'Value', '0');
    app.h_own_vd.Layout.Row = 2; app.h_own_vd.Layout.Column = 6;

    own_lbl_motion = uilabel(own_grid, 'Text', '运动模型:', 'HorizontalAlignment', 'left');
    own_lbl_motion.Layout.Row = 3; own_lbl_motion.Layout.Column = 1;
    app.h_own_motion = uidropdown(own_grid, 'Items', app.motion_labels, 'ItemsData', 1:length(app.motion_labels), 'Value', 1);
    app.h_own_motion.Layout.Row = 3; app.h_own_motion.Layout.Column = [2 3];
    own_lbl_omega = uilabel(own_grid, 'Text', 'ω(rad/s):', 'HorizontalAlignment', 'left');
    own_lbl_omega.Layout.Row = 3; own_lbl_omega.Layout.Column = 4;
    app.h_own_omega = uieditfield(own_grid, 'text', 'Value', '0');
    app.h_own_omega.Layout.Row = 3; app.h_own_omega.Layout.Column = [5 6];

    own_lbl_an = uilabel(own_grid, 'Text', 'An(m/s²):', 'HorizontalAlignment', 'left');
    own_lbl_an.Layout.Row = 4; own_lbl_an.Layout.Column = 1;
    app.h_own_an = uieditfield(own_grid, 'text', 'Value', '0');
    app.h_own_an.Layout.Row = 4; app.h_own_an.Layout.Column = 2;
    own_lbl_ae = uilabel(own_grid, 'Text', 'Ae(m/s²):', 'HorizontalAlignment', 'left');
    own_lbl_ae.Layout.Row = 4; own_lbl_ae.Layout.Column = 3;
    app.h_own_ae = uieditfield(own_grid, 'text', 'Value', '0');
    app.h_own_ae.Layout.Row = 4; app.h_own_ae.Layout.Column = 4;
    own_lbl_ad = uilabel(own_grid, 'Text', 'Ad(m/s²):', 'HorizontalAlignment', 'left');
    own_lbl_ad.Layout.Row = 4; own_lbl_ad.Layout.Column = 5;
    app.h_own_ad = uieditfield(own_grid, 'text', 'Value', '0');
    app.h_own_ad.Layout.Row = 4; app.h_own_ad.Layout.Column = 6;

    own_lbl_sensors = uilabel(own_grid, 'Text', '传感器:', 'HorizontalAlignment', 'left');
    own_lbl_sensors.Layout.Row = 5; own_lbl_sensors.Layout.Column = 1;
    sensor_grid = uigridlayout(own_grid, [3, 6]);
    sensor_grid.Layout.Row = 5;
    sensor_grid.Layout.Column = [2 6];
    sensor_grid.RowHeight = {24, 22, 24};
    sensor_grid.ColumnWidth = {'1x', '1x', '1x', '1x', '1x', '1x'};
    sensor_grid.Padding = [4 2 4 2];
    sensor_grid.RowSpacing = 2;
    app.h_sensor_chk = gobjects(1, 6);
    app.h_sensor_cfg_btn = gobjects(1, 6);
    for sj = 1:6
        app.h_sensor_chk(sj) = uicheckbox(sensor_grid, 'Text', app.sensor_labels{sj}, 'Value', true);
        app.h_sensor_chk(sj).Layout.Row = 1;
        app.h_sensor_chk(sj).Layout.Column = sj;
        cfg_btn = uibutton(sensor_grid, 'Text', '⚙', ...
            'ButtonPushedFcn', @(~,~) cb_open_sensor_config(sj), ...
            'FontSize', 9, 'Tooltip', sprintf('配置 %s 参数', app.sensor_labels{sj}));
        cfg_btn.Layout.Row = 2;
        cfg_btn.Layout.Column = sj;
        app.h_sensor_cfg_btn(sj) = cfg_btn;
    end
    % 地面雷达站配置按钮 (占整行第3行)
    gr_cfg_btn = uibutton(sensor_grid, 'Text', '🗼 地面雷达站配置...', ...
        'ButtonPushedFcn', @cb_open_ground_radar_config, ...
        'FontSize', 9, 'FontColor', [0.0, 0.3, 0.6], ...
        'Tooltip', '配置地面固定雷达站位置与参数');
    gr_cfg_btn.Layout.Row = 3;
    gr_cfg_btn.Layout.Column = [1 6];
    % ----- 目标配置区域 -----
    tgt_panel = uipanel(left_scene_grid, 'Title', '目标配置', 'FontSize', 10, ...
        'Scrollable', 'on', 'Tag', 'target_config_panel');
    tgt_panel.Layout.Row = 3;
    tgt_grid = uigridlayout(tgt_panel, [2, 2]);
    tgt_grid.RowHeight = {175, 155};
    tgt_grid.ColumnWidth = {'1x', 110};
    tgt_grid.Padding = [8 8 12 10];
    tgt_grid.ColumnSpacing = 8;
    tgt_grid.RowSpacing = 6;
    tgt_grid.Scrollable = 'on';

    app.h_target_list = uilistbox(tgt_grid, 'Items', {}, 'Value', {}, 'ValueChangedFcn', @cb_target_select);
    app.h_target_list.Layout.Row = 1;
    app.h_target_list.Layout.Column = 1;

    btn_grid = uigridlayout(tgt_grid, [6, 1]);
    btn_grid.RowHeight = {24, 24, 24, 24, 24, 24};
    btn_grid.ColumnWidth = {'1x'};
    btn_grid.Padding = [2 2 2 2];
    btn_grid.RowSpacing = 3;
    btn_grid.Layout.Row = 1;
    btn_grid.Layout.Column = 2;
    uibutton(btn_grid, 'Text', '添加', 'ButtonPushedFcn', @cb_add_target);
    uibutton(btn_grid, 'Text', '删除', 'ButtonPushedFcn', @cb_remove_target);
    uibutton(btn_grid, 'Text', '更新', 'ButtonPushedFcn', @cb_update_target);
    app.h_scn_type = uidropdown(btn_grid, ...
        'Items', {'随机场景', '20目标交叉', '20目标近距交叉', '20目标纯平行'}, ...
        'ItemsData', {'random_airspace', 'groups20_perpendicular', ...
        'groups20_crossing_close', 'groups20_parallel_separated'}, ...
        'Value', 'random_airspace', ...
        'Tooltip', '选择目标场景生成方式');
    uibutton(btn_grid, 'Text', '生成场景', 'ButtonPushedFcn', @cb_generate_random, ...
        'FontColor', [0.1, 0.4, 0.1], 'Tooltip', '按所选场景生成目标批次');
    uibutton(btn_grid, 'Text', '场景配置', 'ButtonPushedFcn', @cb_scenario_config, ...
        'FontColor', [0.0, 0.3, 0.6], 'Tooltip', '配置随机场景的高度/速度/RCS范围等');

    param_grid = uigridlayout(tgt_grid, [6, 6]);
    param_grid.RowHeight = {22, 22, 22, 22, 22, 22};
    param_grid.ColumnWidth = {60, 70, 60, 70, 60, 70};
    param_grid.Padding = [2 2 2 2];
    param_grid.ColumnSpacing = 8;
    param_grid.RowSpacing = 4;
    param_grid.Layout.Row = 2;
    param_grid.Layout.Column = [1 2];

    tgt_lbl_model = uilabel(param_grid, 'Text', '型号:', 'HorizontalAlignment', 'left');
    tgt_lbl_model.Layout.Row = 1; tgt_lbl_model.Layout.Column = 1;
    app.h_tgt_model = uidropdown(param_grid, 'Items', app.db_names, 'ItemsData', 1:length(app.db_names), ...
        'Value', 1, 'ValueChangedFcn', @cb_model_changed);
    app.h_tgt_model.Layout.Row = 1; app.h_tgt_model.Layout.Column = 2;
    tgt_lbl_type = uilabel(param_grid, 'Text', '类型:', 'HorizontalAlignment', 'left');
    tgt_lbl_type.Layout.Row = 1; tgt_lbl_type.Layout.Column = 3;
    app.h_tgt_type = uidropdown(param_grid, 'Items', app.type_labels, 'ItemsData', 1:length(app.type_labels), 'Value', 1);
    app.h_tgt_type.Layout.Row = 1; app.h_tgt_type.Layout.Column = 4;
    tgt_lbl_aff = uilabel(param_grid, 'Text', '敌我:', 'HorizontalAlignment', 'left');
    tgt_lbl_aff.Layout.Row = 1; tgt_lbl_aff.Layout.Column = 5;
    app.h_tgt_affil = uidropdown(param_grid, 'Items', app.affil_labels, 'ItemsData', 1:length(app.affil_labels), 'Value', 1);
    app.h_tgt_affil.Layout.Row = 1; app.h_tgt_affil.Layout.Column = 6;

    tgt_lbl_lat = uilabel(param_grid, 'Text', '纬度(°):', 'HorizontalAlignment', 'left');
    tgt_lbl_lat.Layout.Row = 2; tgt_lbl_lat.Layout.Column = 1;
    app.h_tgt_lat = uieditfield(param_grid, 'text', 'Value', '39.5');
    app.h_tgt_lat.Layout.Row = 2; app.h_tgt_lat.Layout.Column = 2;
    tgt_lbl_lon = uilabel(param_grid, 'Text', '经度(°):', 'HorizontalAlignment', 'left');
    tgt_lbl_lon.Layout.Row = 2; tgt_lbl_lon.Layout.Column = 3;
    app.h_tgt_lon = uieditfield(param_grid, 'text', 'Value', '116.5');
    app.h_tgt_lon.Layout.Row = 2; app.h_tgt_lon.Layout.Column = 4;
    tgt_lbl_alt = uilabel(param_grid, 'Text', '高度(m):', 'HorizontalAlignment', 'left');
    tgt_lbl_alt.Layout.Row = 2; tgt_lbl_alt.Layout.Column = 5;
    app.h_tgt_alt = uieditfield(param_grid, 'text', 'Value', '9000');
    app.h_tgt_alt.Layout.Row = 2; app.h_tgt_alt.Layout.Column = 6;

    tgt_lbl_vn = uilabel(param_grid, 'Text', 'Vn(m/s):', 'HorizontalAlignment', 'left');
    tgt_lbl_vn.Layout.Row = 3; tgt_lbl_vn.Layout.Column = 1;
    app.h_tgt_vn = uieditfield(param_grid, 'text', 'Value', '-200');
    app.h_tgt_vn.Layout.Row = 3; app.h_tgt_vn.Layout.Column = 2;
    tgt_lbl_ve = uilabel(param_grid, 'Text', 'Ve(m/s):', 'HorizontalAlignment', 'left');
    tgt_lbl_ve.Layout.Row = 3; tgt_lbl_ve.Layout.Column = 3;
    app.h_tgt_ve = uieditfield(param_grid, 'text', 'Value', '0');
    app.h_tgt_ve.Layout.Row = 3; app.h_tgt_ve.Layout.Column = 4;
    tgt_lbl_vd = uilabel(param_grid, 'Text', 'Vd(m/s):', 'HorizontalAlignment', 'left');
    tgt_lbl_vd.Layout.Row = 3; tgt_lbl_vd.Layout.Column = 5;
    app.h_tgt_vd = uieditfield(param_grid, 'text', 'Value', '0');
    app.h_tgt_vd.Layout.Row = 3; app.h_tgt_vd.Layout.Column = 6;

    tgt_lbl_rcs = uilabel(param_grid, 'Text', 'RCS(m²):', 'HorizontalAlignment', 'left');
    tgt_lbl_rcs.Layout.Row = 4; tgt_lbl_rcs.Layout.Column = 1;
    app.h_tgt_rcs = uieditfield(param_grid, 'text', 'Value', '5');
    app.h_tgt_rcs.Layout.Row = 4; app.h_tgt_rcs.Layout.Column = 2;
    tgt_lbl_motion = uilabel(param_grid, 'Text', '运动模型:', 'HorizontalAlignment', 'left');
    tgt_lbl_motion.Layout.Row = 4; tgt_lbl_motion.Layout.Column = 3;
    app.h_tgt_motion = uidropdown(param_grid, 'Items', app.motion_labels, 'ItemsData', 1:length(app.motion_labels), 'Value', 1);
    app.h_tgt_motion.Layout.Row = 4; app.h_tgt_motion.Layout.Column = 4;
    tgt_lbl_omega = uilabel(param_grid, 'Text', 'ω:', 'HorizontalAlignment', 'left');
    tgt_lbl_omega.Layout.Row = 4; tgt_lbl_omega.Layout.Column = 5;
    app.h_tgt_omega = uieditfield(param_grid, 'text', 'Value', '0');
    app.h_tgt_omega.Layout.Row = 4; app.h_tgt_omega.Layout.Column = 6;

    tgt_lbl_an = uilabel(param_grid, 'Text', 'An(m/s²):', 'HorizontalAlignment', 'left');
    tgt_lbl_an.Layout.Row = 5; tgt_lbl_an.Layout.Column = 1;
    app.h_tgt_an = uieditfield(param_grid, 'text', 'Value', '0');
    app.h_tgt_an.Layout.Row = 5; app.h_tgt_an.Layout.Column = 2;
    tgt_lbl_ae = uilabel(param_grid, 'Text', 'Ae(m/s²):', 'HorizontalAlignment', 'left');
    tgt_lbl_ae.Layout.Row = 5; tgt_lbl_ae.Layout.Column = 3;
    app.h_tgt_ae = uieditfield(param_grid, 'text', 'Value', '0');
    app.h_tgt_ae.Layout.Row = 5; app.h_tgt_ae.Layout.Column = 4;
    tgt_lbl_ad = uilabel(param_grid, 'Text', 'Ad(m/s²):', 'HorizontalAlignment', 'left');
    tgt_lbl_ad.Layout.Row = 5; tgt_lbl_ad.Layout.Column = 5;
    app.h_tgt_ad = uieditfield(param_grid, 'text', 'Value', '0');
    app.h_tgt_ad.Layout.Row = 5; app.h_tgt_ad.Layout.Column = 6;

    flag_grid = uigridlayout(param_grid, [1, 3]);
    flag_grid.RowHeight = {22};
    flag_grid.ColumnWidth = {'1x', '1x', '1x'};
    flag_grid.Padding = [2 2 2 2];
    flag_grid.Layout.Row = 6;
    flag_grid.Layout.Column = [1 6];
    app.h_tgt_iff = uicheckbox(flag_grid, 'Text', 'ADI', 'Value', false);
    app.h_tgt_adsb = uicheckbox(flag_grid, 'Text', 'ADS-B', 'Value', false);
    app.h_tgt_emitter = uicheckbox(flag_grid, 'Text', '辐射源', 'Value', false);

    % ----- 运行控制 -----
    run_panel = uipanel(left_runtime_grid, 'Title', '运行控制', 'FontSize', 9, 'Scrollable', 'on');
    run_panel.Layout.Row = 1;
    run_grid = uigridlayout(run_panel, [3, 4]);
    run_grid.RowHeight = {30, 26, 28};
    run_grid.ColumnWidth = {'1x', '1x', '1x', '1x'};
    run_grid.Padding = [8 8 12 10];
    run_grid.ColumnSpacing = 8;

    app.h_run_btn = uibutton(run_grid, 'Text', '▶ 运行仿真', 'ButtonPushedFcn', @cb_run_simulation, ...
        'FontSize', 12, 'FontWeight', 'bold', 'BackgroundColor', [0.2, 0.7, 0.3], 'FontColor', 'white');
    app.h_run_btn.Layout.Row = 1; app.h_run_btn.Layout.Column = 1;
    app.h_scene_only_btn = uibutton(run_grid, 'Text', '仅生成场景', ...
        'ButtonPushedFcn', @cb_run_scene_only, 'Tooltip', ...
        '生成真值和传感器量测后可视化，跳过融合、识别、威胁评估和精度统计', ...
        'Tag', 'scene_only_btn');
    app.h_scene_only_btn.Layout.Row = 1; app.h_scene_only_btn.Layout.Column = 2;
    app.h_stop_btn = uibutton(run_grid, 'Text', '■ 停止', 'ButtonPushedFcn', @cb_stop_simulation, ...
        'FontSize', 11, 'FontWeight', 'bold', 'BackgroundColor', [0.8, 0.2, 0.2], 'FontColor', 'white', 'Enable', 'off');
    app.h_stop_btn.Layout.Row = 1; app.h_stop_btn.Layout.Column = 3;
    app.h_clear_btn = uibutton(run_grid, 'Text', '清除图形', 'ButtonPushedFcn', @cb_clear_plot);
    app.h_clear_btn.Layout.Row = 1; app.h_clear_btn.Layout.Column = 4;
    app.h_export_btn = uibutton(run_grid, 'Text', '导出结果', 'ButtonPushedFcn', @cb_export_results);
    app.h_export_btn.Layout.Row = 2; app.h_export_btn.Layout.Column = 1;
    app.h_show_eval_btn = uibutton(run_grid, 'Text', '查看评估', ...
        'ButtonPushedFcn', @cb_show_fusion_evaluation, 'Enable', 'off', ...
        'Tooltip', '重新打开本次完整仿真的平台融合、体系融合、识别、威胁和内存分析结果');
    app.h_show_eval_btn.Layout.Row = 2; app.h_show_eval_btn.Layout.Column = 2;
    btn_save_cfg = uibutton(run_grid, 'Text', '💾 保存配置', 'ButtonPushedFcn', @cb_save_config, 'FontColor', [0.0, 0.3, 0.6]);
    btn_save_cfg.Layout.Row = 3; btn_save_cfg.Layout.Column = [1 2];
    btn_load_cfg = uibutton(run_grid, 'Text', '📂 加载配置', 'ButtonPushedFcn', @cb_load_config, 'FontColor', [0.0, 0.3, 0.6]);
    btn_load_cfg.Layout.Row = 3; btn_load_cfg.Layout.Column = [3 4];
    app.h_step_log = uicheckbox(run_grid, 'Text', '逐步日志', 'Value', false, ...
        'Tooltip', '每个仿真步输出检测数、模块输出和耗时；开启后会降低运行速度');
    app.h_step_log.Layout.Row = 2; app.h_step_log.Layout.Column = 3;
    app.h_memory_profile = uicheckbox(run_grid, 'Text', '内存剖析', 'Value', false, ...
        'Tooltip', '启用 MATLAB 函数级内存热点采样（最多前1000步）；完整运行的进程级内存和模块峰值始终保留');
    app.h_memory_profile.Layout.Row = 2; app.h_memory_profile.Layout.Column = 4;

    % ----- 回放控制 -----
    pb_panel = uipanel(left_runtime_grid, 'Title', '回放控制', 'FontSize', 9, 'Scrollable', 'on');
    pb_panel.Layout.Row = 2;
    pb_grid = uigridlayout(pb_panel, [1, 7]);
    pb_grid.ColumnWidth = {32, 32, 40, 60, 50, 60, '1x'};
    pb_grid.RowHeight = {30};
    pb_grid.Padding = [8 8 12 10];
    pb_grid.ColumnSpacing = 8;

    app.h_pb_play = uibutton(pb_grid, 'Text', '▶', 'ButtonPushedFcn', @cb_playback_play, 'Enable', 'off');
    app.h_pb_reset = uibutton(pb_grid, 'Text', '⏮', 'ButtonPushedFcn', @cb_playback_reset, 'Enable', 'off');
    uilabel(pb_grid, 'Text', '速度:', 'HorizontalAlignment', 'left');
    app.h_pb_speed = uidropdown(pb_grid, 'Items', {'1x', '2x', '5x', '10x', '20x', '50x'}, 'ItemsData', 1:6, ...
        'Value', 3, 'Enable', 'off', 'ValueChangedFcn', @cb_playback_speed);
    uilabel(pb_grid, 'Text', '步间隔:', 'HorizontalAlignment', 'left');
    app.h_pb_skip = uidropdown(pb_grid, 'Items', {'1步', '5步', '10步', '50步', '100步'}, 'ItemsData', 1:5, ...
        'Value', 3, 'Enable', 'off');
    app.h_pb_slider = uislider(pb_grid, 'Limits', [1 100], 'Value', 1, 'Enable', 'off', 'ValueChangedFcn', @cb_playback_slider);

    % ----- 实时点迹图层控制 -----
    sensor_panel = uipanel(left_runtime_grid, 'Title', '点迹图层显示', 'FontSize', 9);
    sensor_panel.Layout.Row = 3;
    sensor_grid = uigridlayout(sensor_panel, [4, 3]);
    sensor_grid.RowHeight = {26, 26, 26, 26};
    sensor_grid.ColumnWidth = {'1x', 54, 68};
    sensor_grid.Padding = [6 6 8 6];
    sensor_grid.ColumnSpacing = 8;

    app.h_show_radar_meas = uicheckbox(sensor_grid, 'Text', '雷达监测点迹', 'Value', true, ...
        'ValueChangedFcn', @cb_toggle_track_visibility, ...
        'Tooltip', '显示或隐藏最近N步内的雷达距离/方位/俯仰量测点。');
    app.h_show_radar_meas.Layout.Row = 1;
    app.h_show_radar_meas.Layout.Column = 1;
    radar_tail_label = uilabel(sensor_grid, 'Text', '最近N步:', 'HorizontalAlignment', 'right');
    radar_tail_label.Layout.Row = 1;
    radar_tail_label.Layout.Column = 2;
    app.h_radar_history_steps = uieditfield(sensor_grid, 'numeric', 'Value', 300, ...
        'Limits', [1, 1e6], 'RoundFractionalValues', 'on', ...
        'ValueChangedFcn', @cb_live_display_options_changed, ...
        'Tooltip', '雷达量测点迹最多保留的最近仿真步数。');
    app.h_radar_history_steps.Layout.Row = 1;
    app.h_radar_history_steps.Layout.Column = 3;
    app.h_show_esm_meas = uicheckbox(sensor_grid, 'Text', 'ESM检测点迹', 'Value', true, ...
        'ValueChangedFcn', @cb_toggle_track_visibility, ...
        'Tooltip', '显示或隐藏最近N步内的ESM方位投影点；ESM不提供距离，投影不代表真实位置。');
    app.h_show_esm_meas.Layout.Row = 2;
    app.h_show_esm_meas.Layout.Column = 1;
    esm_tail_label = uilabel(sensor_grid, 'Text', '最近N步:', 'HorizontalAlignment', 'right');
    esm_tail_label.Layout.Row = 2;
    esm_tail_label.Layout.Column = 2;
    app.h_esm_history_steps = uieditfield(sensor_grid, 'numeric', 'Value', 300, ...
        'Limits', [1, 1e6], 'RoundFractionalValues', 'on', ...
        'ValueChangedFcn', @cb_live_display_options_changed, ...
        'Tooltip', 'ESM方位检测点迹最多保留的最近仿真步数。');
    app.h_esm_history_steps.Layout.Row = 2;
    app.h_esm_history_steps.Layout.Column = 3;
    app.h_show_platform_tracks = uicheckbox(sensor_grid, 'Text', '平台融合', 'Value', true, ...
        'ValueChangedFcn', @cb_toggle_track_visibility, ...
        'Tooltip', '显示或隐藏最近N步内的平台融合点迹。');
    app.h_show_platform_tracks.Layout.Row = 3;
    app.h_show_platform_tracks.Layout.Column = 1;
    platform_tail_label = uilabel(sensor_grid, 'Text', '最近N步:', 'HorizontalAlignment', 'right');
    platform_tail_label.Layout.Row = 3;
    platform_tail_label.Layout.Column = 2;
    app.h_platform_history_steps = uieditfield(sensor_grid, 'numeric', 'Value', 300, ...
        'Limits', [1, 1e6], 'RoundFractionalValues', 'on', ...
        'ValueChangedFcn', @cb_live_display_options_changed, ...
        'Tooltip', '平台融合点迹最多保留的最近仿真步数。');
    app.h_platform_history_steps.Layout.Row = 3;
    app.h_platform_history_steps.Layout.Column = 3;
    app.h_show_fused_tracks = uicheckbox(sensor_grid, 'Text', '体系融合', 'Value', true, ...
        'ValueChangedFcn', @cb_toggle_track_visibility, ...
        'Tooltip', '显示或隐藏最近N步内的体系融合点迹。');
    app.h_show_fused_tracks.Layout.Row = 4;
    app.h_show_fused_tracks.Layout.Column = 1;
    system_tail_label = uilabel(sensor_grid, 'Text', '最近N步:', 'HorizontalAlignment', 'right');
    system_tail_label.Layout.Row = 4;
    system_tail_label.Layout.Column = 2;
    app.h_system_history_steps = uieditfield(sensor_grid, 'numeric', 'Value', 300, ...
        'Limits', [1, 1e6], 'RoundFractionalValues', 'on', ...
        'ValueChangedFcn', @cb_live_display_options_changed, ...
        'Tooltip', '体系融合点迹最多保留的最近仿真步数。');
    app.h_system_history_steps.Layout.Row = 4;
    app.h_system_history_steps.Layout.Column = 3;

    % ----- 实时态势显示控制 -----
    live_panel = uipanel(left_runtime_grid, 'Title', '实时态势显示', 'FontSize', 9);
    live_panel.Layout.Row = 4;
    live_grid = uigridlayout(live_panel, [2, 4]);
    live_grid.RowHeight = {24, 24};
    live_grid.ColumnWidth = {82, 92, 72, '1x'};
    live_grid.Padding = [6 6 8 6];
    live_grid.ColumnSpacing = 6;

    app.h_live_display = uicheckbox(live_grid, 'Text', '实时态势', 'Value', true, ...
        'ValueChangedFcn', @cb_live_display_options_changed, ...
        'Tooltip', '融合链仍按每个仿真步执行；此开关只控制运行中的轻量绘制。');
    app.h_live_display.Layout.Row = 1; app.h_live_display.Layout.Column = 1;
    app.h_live_labels = uicheckbox(live_grid, 'Text', '当前点标签', 'Value', true, ...
        'ValueChangedFcn', @cb_live_display_options_changed, ...
        'Tooltip', '仅标注当前量测和当前融合航迹，避免为全部历史点创建大量文字对象。');
    app.h_live_labels.Layout.Row = 1; app.h_live_labels.Layout.Column = 2;

    refresh_label = uilabel(live_grid, 'Text', '刷新频率:', 'HorizontalAlignment', 'right');
    refresh_label.Layout.Row = 1; refresh_label.Layout.Column = 3;
    app.h_live_refresh_hz = uidropdown(live_grid, ...
        'Items', {'5 Hz', '10 Hz', '20 Hz', '每步 (50 Hz)'}, ...
        'ItemsData', [5, 10, 20, 50], 'Value', 10, ...
        'ValueChangedFcn', @cb_live_display_options_changed, ...
        'Tooltip', '界面刷新频率；每步刷新适合短场景调试，长场景建议使用 5~20 Hz。');
    app.h_live_refresh_hz.Layout.Row = 1; app.h_live_refresh_hz.Layout.Column = 4;
    tail_label = uilabel(live_grid, 'Text', '尾迹步数:', 'HorizontalAlignment', 'right');
    tail_label.Layout.Row = 2; tail_label.Layout.Column = 3;
    app.h_live_history_steps = uidropdown(live_grid, ...
        'Items', {'20 步', '100 步', '300 步', '500 步', '1000 步', '全部'}, ...
        'ItemsData', [20, 100, 300, 500, 1000, 0], 'Value', 300, ...
        'ValueChangedFcn', @cb_live_display_options_changed, ...
        'Tooltip', '当前最多绘制的仿真步数；“全部”会绘制完整历史，长场景下旋转和图层切换会明显变慢。');
    app.h_live_history_steps.Layout.Row = 2; app.h_live_history_steps.Layout.Column = 4;

    % ----- 传感器统计 -----
    sensor_stat_panel = uipanel(left_runtime_grid, 'Title', '传感器统计', 'FontSize', 9, 'Scrollable', 'on');
    sensor_stat_panel.Layout.Row = 5;
    sensor_stat_grid = uigridlayout(sensor_stat_panel, [1, 1]);
    sensor_stat_grid.RowHeight = {'1x'};
    sensor_stat_grid.ColumnWidth = {'1x'};
    sensor_stat_grid.Padding = [8 8 12 10];

    app.h_sensor_table = uitable(sensor_stat_grid, ...
        'ColumnName', {'传感器', '启用', '总检测数', '当前帧'}, ...
        'RowName', {});
    app.h_sensor_table.Layout.Row = 1;
    app.h_sensor_table.Layout.Column = 1;

    app = update_sensor_stats_table(app, [], []);

    % 运行状态显示在主窗口底部；运行时保持主窗口可交互。
    progress_grid = uigridlayout(left_runtime_grid, [1, 2]);
    progress_grid.Layout.Row = 6;
    progress_grid.RowHeight = {'1x'};
    progress_grid.ColumnWidth = {'1x', 52};
    progress_grid.Padding = [2 2 2 2];
    app.h_progress = uilabel(progress_grid, 'Text', '就绪', 'FontSize', 9, ...
        'FontColor', [0, 0.3, 0.6]);
    app.h_progress.Layout.Row = 1; app.h_progress.Layout.Column = 1;
    app.h_progress_percent = uilabel(progress_grid, 'Text', '0%', 'FontSize', 9, ...
        'HorizontalAlignment', 'right', 'FontColor', [0, 0.3, 0.6]);
    app.h_progress_percent.Layout.Row = 1; app.h_progress_percent.Layout.Column = 2;
    % ===== 独立可视化窗口，可通过原生标题栏最大化 =====
    app.h_view3d_fig = uifigure('Name', '3D轨迹可视化', ...
        'Position', [660, 180, 980, 720], 'Resize', 'on', ...
        'Tag', 'scene_3d_window', 'Visible', 'off', ...
        'CloseRequestFcn', @cb_hide_view_window);
    view3d_grid = uigridlayout(app.h_view3d_fig, [2, 1]);
    view3d_grid.RowHeight = {'2x', '1x'};
    view3d_grid.ColumnWidth = {'1x'};
    view3d_grid.Padding = [4 4 4 4];
    app.h_view2d_fig = uifigure('Name', '空域俯视图', ...
        'Position', [700, 100, 980, 720], 'Resize', 'on', ...
        'Tag', 'scene_2d_window', 'Visible', 'off', ...
        'CloseRequestFcn', @cb_hide_view_window);
    view2d_grid = uigridlayout(app.h_view2d_fig, [2, 1]);
    view2d_grid.RowHeight = {'2x', '1x'};
    view2d_grid.ColumnWidth = {'1x'};
    view2d_grid.Padding = [4 4 4 4];

    % 3D轨迹面板
    panel_3d = uipanel(view3d_grid, 'Title', '3D轨迹可视化', ...
        'FontSize', 11, 'FontWeight', 'bold', 'Tag', 'panel_3d');
    panel_3d.Layout.Row = 1;
    panel_3d.Layout.Column = 1;

    panel_3d_grid = uigridlayout(panel_3d, [1, 1]);
    panel_3d_grid.RowHeight = {'1x'};
    panel_3d_grid.ColumnWidth = {'1x'};
    panel_3d_grid.Padding = [8 8 8 8];

    app.h_axes3d = uiaxes('Parent', panel_3d_grid);
    app.h_axes3d.Layout.Row = 1;
    app.h_axes3d.Layout.Column = 1;
    grid(app.h_axes3d, 'on');
    hold(app.h_axes3d, 'on');
    xlabel(app.h_axes3d, '东向 E (m)');
    ylabel(app.h_axes3d, '北向 N (m)');
    zlabel(app.h_axes3d, '高度 U (m)');
    title(app.h_axes3d, '等待运行仿真...', 'FontSize', 12);
    view(app.h_axes3d, 30, 25);
    try
        rotate3d(app.h_axes3d, 'on');
    catch
    end

    % 2D俯视图面板
    panel_2d = uipanel(view2d_grid, 'Title', '空域俯视图', ...
        'FontSize', 11, 'FontWeight', 'bold', 'Tag', 'panel_2d');
    panel_2d.Layout.Row = 1;
    panel_2d.Layout.Column = 1;

    panel_2d_grid = uigridlayout(panel_2d, [1, 1]);
    panel_2d_grid.RowHeight = {'1x'};
    panel_2d_grid.ColumnWidth = {'1x'};
    panel_2d_grid.Padding = [8 8 8 8];

    app.h_axes2d = uiaxes('Parent', panel_2d_grid);
    app.h_axes2d.Layout.Row = 1;
    app.h_axes2d.Layout.Column = 1;
    grid(app.h_axes2d, 'on');
    hold(app.h_axes2d, 'on');
    xlabel(app.h_axes2d, '东向 E (m)');
    ylabel(app.h_axes2d, '北向 N (m)');
    title(app.h_axes2d, '等待运行仿真...', 'FontSize', 12);
    axis(app.h_axes2d, 'equal');

    [app.h_fusion_table_panel3d, app.h_fusion_table3d] = ...
        create_fusion_track_table(view3d_grid, 'fusion_track_table3d');
    [app.h_fusion_table_panel2d, app.h_fusion_table2d] = ...
        create_fusion_track_table(view2d_grid, 'fusion_track_table2d');

    % 存储到figure
    set(fig, 'UserData', app);

    % 使窗口在屏幕居中
    movegui(fig, 'center');
    movegui(app.h_view3d_fig, 'onscreen');
    movegui(app.h_view2d_fig, 'onscreen');

    % 显示窗口
    set(fig, 'Visible', 'on');
    set(app.h_view3d_fig, 'Visible', 'on');
    set(app.h_view2d_fig, 'Visible', 'on');
    drawnow;

    fprintf('[GUI] 空域仿真GUI已启动.\n');

    % =====================================================================
    % 回调函数 (全部嵌套在主函数内以访问fig句柄)
    % =====================================================================

    function [panel, track_table] = create_fusion_track_table(parent, table_tag)
        % CREATE_FUSION_TRACK_TABLE 在独立绘图窗口底部建立只读融合航迹表。
        % 输入：parent为两行网格布局，table_tag为唯一控件标签；输出为面板和表句柄。
        % 单位由列名标注；默认空表，威胁度列高亮且数值降序由数据构造器保证。
        % 约束：只在窗口初始化时创建图元和样式，纵横滚动由uitable提供；
        % 不存储逐帧历史，不开放编辑/交互列排序以免覆盖强制威胁排序。
        [empty_rows, columns] = build_fusion_track_table([], [], [], struct());
        panel = uipanel(parent, 'Title', '体系融合航迹 | 等待输出', ...
            'FontWeight', 'bold', 'FontSize', 11);
        panel.Layout.Row = 2;
        panel.Layout.Column = 1;
        table_grid = uigridlayout(panel, [1, 1]);
        table_grid.Padding = [4 4 4 4];
        track_table = uitable(table_grid, 'Data', empty_rows, ...
            'ColumnName', columns, 'RowName', {}, 'Tag', table_tag, ...
            'ColumnEditable', false(1, numel(columns)), ...
            'ColumnSortable', false(1, numel(columns)), ...
            'ColumnWidth', {46, 78, 76, 86, 90, 66, 86, 80, 80, 82, 94, 80, 98, 82, 92, 130});
        score_style = uistyle('BackgroundColor', [1, 0.93, 0.68], ...
            'FontColor', [0.60, 0.12, 0.03], 'FontWeight', 'bold');
        addStyle(track_table, score_style, 'column', 3);
    end

    function update_fusion_track_tables(app_data, tracks, identity, threat, ownship_state)
        % UPDATE_FUSION_TRACK_TABLES 一次构造当前帧数据并同步两个独立窗口的列表。
        % 输入：主控struct及同帧体系航迹、识别、威胁、本机发布状态；输出：无。
        % 单位沿用构造器列名；只更新当前帧，空输出清空列表，未知威胁不冒充0。
        % 约束：调用方按显示节奏限流；复用控件/样式，仅内容变化时写Data。
        % 异常：窗口或表句柄失效时跳过；不改变输入数组的顺序或算法输出。
        [rows, ~] = build_fusion_track_table(tracks, identity, threat, ownship_state);
        title_text = sprintf('体系融合航迹 | %d批 | 威胁度降序', size(rows, 1));
        if isfield(ownship_state, 'time') && isscalar(ownship_state.time) && ...
                isfinite(ownship_state.time)
            title_text = sprintf('%s | t=%.2fs', title_text, ownship_state.time);
        end
        tables = {app_data.h_fusion_table3d, app_data.h_fusion_table2d};
        panels = {app_data.h_fusion_table_panel3d, app_data.h_fusion_table_panel2d};
        for table_index = 1:numel(tables)
            if ~isempty(tables{table_index}) && isvalid(tables{table_index})
                if ~isequaln(tables{table_index}.Data, rows)
                    tables{table_index}.Data = rows;
                end
            end
            if ~isempty(panels{table_index}) && isvalid(panels{table_index})
                panels{table_index}.Title = title_text;
            end
        end
    end

    function cb_show_view_window(field_name)
        % CB_SHOW_VIEW_WINDOW 显示并激活主控拥有的独立绘图窗口。
        % 输入：field_name为UserData中的h_view3d_fig或h_view2d_fig；无单位。
        % 输出：无；保留原坐标轴、当前帧和最大化状态，不重建场景数据。
        % 默认/异常：主控或绘图句柄已失效时直接返回；仅由两个打开按钮调用。
        if ~gui_is_alive()
            return;
        end
        app_view = get(fig, 'UserData');
        view_fig = app_view.(field_name);
        if ~isempty(view_fig) && isvalid(view_fig)
            view_fig.Visible = 'on';
            figure(view_fig);
        end
    end

    function cb_hide_view_window(view_fig, ~)
        % CB_HIDE_VIEW_WINDOW 处理绘图窗口关闭请求，将其隐藏以保留更新句柄。
        % 输入：view_fig为触发关闭请求的绘图figure；事件参数不使用。
        % 输出：无；Visible置off，不停止仿真或回放，不改变显示数据。
        % 约束/异常：由有效窗口的CloseRequestFcn调用；主控销毁时使用delete。
        % 保留坐标轴和实时/回放句柄，重新打开时直接显示当前画面。
        view_fig.Visible = 'off';
    end

    function cb_close(~, ~) %#ok<DEFNU>
        % CB_CLOSE 结束主控窗口生命周期并清理其附属绘图和评估窗口。
        % 输入：窗口关闭事件参数不使用；输出：无；时间/位置单位不适用。
        % 默认：立即停止回放timer并安排释放、销毁附属窗口和主控，不等待算法返回。
        % 异常/约束：主控已失效则返回；运行链在下一次存活检查时退出，
        % 当前不可中断模块调用仍由原计算流程完成，不在本回调改变算法状态。
        % X 必须立即移除界面；计算链在当前不可中断调用返回后通过
        % gui_is_alive() 退出，不能要求用户再用任务管理器结束 MATLAB。
        if ~gui_is_alive()
            return;
        end
        app_close = get(fig, 'UserData');
        if isfield(app_close, 'sim_running') && app_close.sim_running
            app_close.sim_running = false;
            app_close.close_requested = true;
            set(fig, 'UserData', app_close);
        end
        cb_playback_stop_timer();
        if isfield(app_close, 'h_eval_fig') && ~isempty(app_close.h_eval_fig) && ...
                isvalid(app_close.h_eval_fig)
            delete(app_close.h_eval_fig);
        end
        view_fields = {'h_view3d_fig', 'h_view2d_fig'};
        for view_index = 1:numel(view_fields)
            view_fig = app_close.(view_fields{view_index});
            if ~isempty(view_fig) && isvalid(view_fig)
                delete(view_fig);
            end
        end
        delete(fig);
    end

    function cb_model_changed(~, ~)
        % 当型号下拉框变更时, 自动填入类型和RCS
        app = get(fig, 'UserData');
        idx = get(app.h_tgt_model, 'Value');
        db_entry = app.target_db(idx);
        % 设置类型
        type_idx = find(app.type_codes == db_entry.type_code, 1);
        if ~isempty(type_idx)
            set(app.h_tgt_type, 'Value', type_idx);
        end
        % 设置RCS
    set(app.h_tgt_rcs, 'Value', num2str(db_entry.rcs_typical));
    app = update_sensor_stats_table(app, app.results, app.playback_frame);
    set(fig, 'UserData', app);
    end

    function cb_add_target(~, ~)
        % 从编辑区读取参数并添加到目标列表
        app = get(fig, 'UserData');
        app.target_count = app.target_count + 1;
        tgt = read_target_params(app, app.target_count);
        if isempty(app.targets)
            app.targets = tgt;
        else
            app.targets(end+1) = tgt;
        end
        update_target_listbox(app);

        % 添加后自动选中新目标
        set(app.h_target_list, 'Value', length(app.targets));

        set(fig, 'UserData', app);
    set(app.h_progress, 'Text', ...
            sprintf('已添加目标 %d: %s', tgt.id, tgt.model_name));
    end

    function cb_remove_target(~, ~)
        % 删除选中的目标
        app = get(fig, 'UserData');
        idx = get(app.h_target_list, 'Value');
        if isempty(app.targets) || idx < 1
            return;
        end
        removed_name = app.targets(idx).model_name;
        app.targets(idx) = [];

        % 更新列表显示
        update_target_listbox(app);

        % 设置选中项 (必须在update_target_listbox之后, 且只有非空列表才设置)
        if ~isempty(app.targets)
            new_idx = min(idx, length(app.targets));
            set(app.h_target_list, 'Value', new_idx);
        end

        set(fig, 'UserData', app);
    set(app.h_progress, 'Text', sprintf('已删除目标: %s', removed_name));
    end

    function cb_update_target(~, ~)
        % 更新选中的目标参数
        app = get(fig, 'UserData');
        idx = get(app.h_target_list, 'Value');
        if isempty(app.targets) || idx < 1
            return;
        end
        old_id = app.targets(idx).id;
        tgt = read_target_params(app, old_id);
        app.targets(idx) = tgt;
        update_target_listbox(app);

        % 更新后保持选中当前项
        set(app.h_target_list, 'Value', idx);

        set(fig, 'UserData', app);
    set(app.h_progress, 'Text', ...
            sprintf('已更新目标 %d: %s', tgt.id, tgt.model_name));
    end

    function cb_target_select(~, ~)
        % 选中目标列表中的项时, 填充编辑区
        app = get(fig, 'UserData');
        idx = get(app.h_target_list, 'Value');

        % 检查有效性: idx必须是标量且在有效范围内
        if isempty(app.targets) || isempty(idx) || ~isscalar(idx) || idx < 1 || idx > length(app.targets)
            return;
        end

        tgt = app.targets(idx);
        % 填充各控件
        db_idx = find(strcmp(app.db_names, tgt.model_name), 1);
        if ~isempty(db_idx)
            set(app.h_tgt_model, 'Value', db_idx);
        end
        type_idx = find(app.type_codes == tgt.type_code, 1);
        if ~isempty(type_idx)
            set(app.h_tgt_type, 'Value', type_idx);
        end
        affil_idx = find(app.affil_codes == tgt.affiliation, 1);
        if ~isempty(affil_idx)
            set(app.h_tgt_affil, 'Value', affil_idx);
        end
    set(app.h_tgt_lat, 'Value', num2str(tgt.pos_lla(1)));
    set(app.h_tgt_lon, 'Value', num2str(tgt.pos_lla(2)));
    set(app.h_tgt_alt, 'Value', num2str(tgt.pos_lla(3)));
    set(app.h_tgt_vn, 'Value', num2str(tgt.vel_ned(1)));
    set(app.h_tgt_ve, 'Value', num2str(tgt.vel_ned(2)));
    set(app.h_tgt_vd, 'Value', num2str(tgt.vel_ned(3)));
    set(app.h_tgt_rcs, 'Value', num2str(tgt.rcs));
        motion_idx = find(strcmp(app.motion_models, tgt.motion_model), 1);
        if ~isempty(motion_idx)
            set(app.h_tgt_motion, 'Value', motion_idx);
        end
    set(app.h_tgt_omega, 'Value', num2str(tgt.omega));
        % 加速度
        if isfield(tgt, 'acc_ned') && length(tgt.acc_ned) >= 3
            set(app.h_tgt_an, 'Value', num2str(tgt.acc_ned(1)));
            set(app.h_tgt_ae, 'Value', num2str(tgt.acc_ned(2)));
            set(app.h_tgt_ad, 'Value', num2str(tgt.acc_ned(3)));
        else
            set(app.h_tgt_an, 'Value', '0');
            set(app.h_tgt_ae, 'Value', '0');
            set(app.h_tgt_ad, 'Value', '0');
        end
        set(app.h_tgt_iff, 'Value', tgt.has_iff);
        set(app.h_tgt_adsb, 'Value', tgt.has_adsb);
        set(app.h_tgt_emitter, 'Value', tgt.is_emitter);
    end

    function cb_generate_random(~, ~)
        %CB_GENERATE_RANDOM 按场景下拉选择生成目标与本机初始状态。
        %   输入为按钮回调参数且不使用；输出无。场景类型从GUI下拉框读取，
        %   随机目标数按输入框取值，三种20目标场景固定生成20个目标。
        %   生成后将内部scenario_name存入app状态，供后续仿真结果归档命名；
        %   单位和轨迹约束由具体scenario_*生成器执行。
        app = get(fig, 'UserData');

        scenario_type = 'random_airspace';
        if isfield(app, 'h_scn_type') && isvalid(app.h_scn_type)
            scenario_type = get(app.h_scn_type, 'Value');
        end
        app.scenario_name = char(string(scenario_type));

        % 读取目标批数 (随机场景可配, 文档要求50~100; 20目标交叉场景固定为20)
        n_tgt = str2double(get(app.h_scn_count, 'Value'));
        if isnan(n_tgt) || n_tgt < 1
            n_tgt = app.scenario_cfg.n_targets;
        end
        n_tgt = round(n_tgt);
        if any(strcmp(scenario_type, {'groups20_perpendicular', ...
                'groups20_crossing_close', 'groups20_parallel_separated'}))
            n_tgt = 20;
            set(app.h_scn_count, 'Value', '20');
        else
            set(app.h_scn_count, 'Value', num2str(n_tgt));
        end

        % 以本机当前经纬度作为分布中心
        sim_cfg_temp = default_sim_config();
        configured_total_s = str2double(get(app.h_sim_time, 'Value'));
        configured_dt_s = str2double(get(app.h_sim_dt, 'Value'));
        if isfinite(configured_total_s) && configured_total_s > 0
            sim_cfg_temp.t_total = configured_total_s;
        end
        if isfinite(configured_dt_s) && configured_dt_s > 0
            sim_cfg_temp.dt = configured_dt_s;
        end
        sim_cfg_temp.n_steps = round(sim_cfg_temp.t_total / sim_cfg_temp.dt);
        own_lat = str2double(get(app.h_own_lat, 'Value'));
        own_lon = str2double(get(app.h_own_lon, 'Value'));
        if ~isnan(own_lat) && ~isnan(own_lon)
            sim_cfg_temp.ref_lla = [own_lat, own_lon, 0];
        end

        % 组装随机场景选项 (使用GUI中配置的范围档案)
        opts = app.scenario_cfg;
        opts.n_targets = n_tgt;
        opts.profiles  = app.scenario_profiles;

        % 用GUI"种子"字段固定随机数状态, 使目标集合本身也可由种子复现
        % (此前仅run_ground_truth内部rng(seed)使轨迹递推/传感器噪声可复现,
        %  目标集合生成未受种子控制; 见 claude.md §4.4 "数据复现与分发")
        seed_val = str2double(get(app.h_rng_seed, 'Value'));
        if ~isnan(seed_val)
            rng(seed_val);
        end

        switch scenario_type
            case 'groups20_perpendicular'
                opts.cross_time_s = sim_cfg_temp.t_total * 0.5;
                [ownship_s, targets_s, ~] = scenario_crossing_groups20(sim_cfg_temp, opts);
                scenario_msg = '20目标双组网格交叉场景';
            case 'groups20_crossing_close'
                opts.cross_time_s = sim_cfg_temp.t_total * 0.5;
                [ownship_s, targets_s, ~] = scenario_crossing_close_groups20(sim_cfg_temp, opts);
                scenario_msg = '20目标双组近距交叉场景';
            case 'groups20_parallel_separated'
                [ownship_s, targets_s, ~] = scenario_parallel_separated_groups20(sim_cfg_temp, opts);
                scenario_msg = '20目标纯平行场景';
            otherwise
                [ownship_s, targets_s, ~] = scenario_random_airspace(sim_cfg_temp, opts);
                scenario_msg = '随机密集空域场景';
        end

        % 填充本机参数
        set(app.h_own_lat, 'Value', num2str(ownship_s.pos_lla(1)));
        set(app.h_own_lon, 'Value', num2str(ownship_s.pos_lla(2)));
        set(app.h_own_alt, 'Value', num2str(ownship_s.pos_lla(3)));
        set(app.h_own_vn, 'Value', num2str(ownship_s.vel_ned(1)));
        set(app.h_own_ve, 'Value', num2str(ownship_s.vel_ned(2)));
        set(app.h_own_vd, 'Value', num2str(ownship_s.vel_ned(3)));
        own_motion_idx = find(strcmp(app.motion_models, ownship_s.motion_model), 1);
        if ~isempty(own_motion_idx)
            set(app.h_own_motion, 'Value', own_motion_idx);
        end

        % 填充目标
        app.targets = targets_s;
        app.target_count = length(targets_s);
        update_target_listbox(app);
        app = update_sensor_stats_table(app, app.results, app.playback_frame);
        set(fig, 'UserData', app);
        set(app.h_progress, 'Text', ...
            sprintf('已生成%s(%d批目标)', scenario_msg, length(targets_s)));
    end

    function cb_scenario_config(~, ~)
        % 物理参数档案范围 + 随机空域几何参数配置对话框。
        app = get(fig, 'UserData');
        profs = app.scenario_profiles;
        scfg  = app.scenario_cfg;
        n_prof = numel(profs);

        dlg = uifigure('Name', '随机场景与物理档案配置', 'Position', [280, 160, 760, 500], ...
            'Resize', 'off', 'WindowStyle', 'modal');
        dgrid = uigridlayout(dlg, [5, 1]);
        dgrid.RowHeight = {24, 220, 22, 62, 40};
        dgrid.Padding = [12 12 12 12];
        dgrid.RowSpacing = 8;

        uilabel(dgrid, 'Text', '各物理参数档案范围（高度 m / 速度 m·s⁻¹ / RCS m²）:', ...
            'FontWeight', 'bold');

        % 范围表格
        col_names = {'对外类型', '代表型号', '高度↓', '高度↑', '速度↓', '速度↑', 'RCS↓', 'RCS↑'};
        tdata = cell(n_prof, 8);
        for r = 1:n_prof
            tdata{r,1} = profs(r).name_cn;
            tdata{r,2} = profs(r).model_name;
            tdata{r,3} = profs(r).alt_range(1);
            tdata{r,4} = profs(r).alt_range(2);
            tdata{r,5} = profs(r).speed_range(1);
            tdata{r,6} = profs(r).speed_range(2);
            tdata{r,7} = profs(r).rcs_range(1);
            tdata{r,8} = profs(r).rcs_range(2);
        end
        h_tbl = uitable(dgrid, 'Data', tdata, 'ColumnName', col_names, ...
            'ColumnEditable', [false, false, true, true, true, true, true, true], ...
            'ColumnWidth', {96, 92, 68, 68, 74, 74, 68, 68}, ...
            'RowName', {});

        uilabel(dgrid, 'Text', '以下几何参数仅对“随机空域”场景生效:', ...
            'FontColor', [0.35, 0.35, 0.35]);

        % 随机空域几何参数区
        sgrid = uigridlayout(dgrid, [2, 4]);
        sgrid.RowHeight = {26, 26};
        sgrid.ColumnWidth = {150, 90, 150, 90};
        uilabel(sgrid, 'Text', '最小距离(km):');
        h_rmin = uieditfield(sgrid, 'text', 'Value', num2str(scfg.min_range_m/1000));
        uilabel(sgrid, 'Text', '最大距离(km):');
        h_rmax = uieditfield(sgrid, 'text', 'Value', num2str(scfg.max_range_m/1000));
        uilabel(sgrid, 'Text', '平行贴近间距系数:');
        h_gapf = uieditfield(sgrid, 'text', 'Value', num2str(scfg.parallel_gap_factor));

        ok_btn = uibutton(dgrid, 'Text', '✔ 保存配置', ...
            'BackgroundColor', [0.2, 0.7, 0.3], 'FontColor', 'white', ...
            'ButtonPushedFcn', @(~,~) do_save_scenario_cfg());

        waitfor(dlg);

        function do_save_scenario_cfg()
            app2 = get(fig, 'UserData');
            td = get(h_tbl, 'Data');
            for rr = 1:n_prof
                vals = cellfun(@to_num, td(rr, 3:8));
                if any(isnan(vals))
                    uialert(dlg, sprintf('第%d行存在无效数字', rr), '输入错误');
                    return;
                end
                app2.scenario_profiles(rr).alt_range   = [vals(1), vals(2)];
                app2.scenario_profiles(rr).speed_range = [vals(3), vals(4)];
                app2.scenario_profiles(rr).rcs_range   = [vals(5), vals(6)];
            end
            rmin = str2double(get(h_rmin, 'Value'));
            rmax = str2double(get(h_rmax, 'Value'));
            gapf = str2double(get(h_gapf, 'Value'));
            if any(isnan([rmin, rmax, gapf])) || rmin < 0 || rmax <= rmin || gapf <= 0
                uialert(dlg, '随机空域几何参数无效', '输入错误');
                return;
            end
            app2.scenario_cfg.min_range_m         = rmin * 1000;
            app2.scenario_cfg.max_range_m         = rmax * 1000;
            app2.scenario_cfg.parallel_gap_factor = gapf;
            set(fig, 'UserData', app2);
            set(app2.h_progress, 'Text', '场景与物理档案配置已更新');
            close(dlg);
        end

        function v = to_num(x)
            if isnumeric(x); v = x; else; v = str2double(x); end
        end
    end

    function cb_run_scene_only(~, ~)
        cb_run_simulation([], [], true);
    end

    function cb_run_simulation(~, ~, varargin)
        % CB_RUN_SIMULATION 调度真相/传感器/融合/评估链并按显示频率发布当前帧。
        % 输入：按钮参数不使用，可选varargin{1}=true表示仅生成场景；输出：无。
        % 单位：仿真时刻s、位置m、速度m/s；显示表按列名转换单位。
        % 默认完整链结束后打开独立评估窗口；场景模式不生成识别/威胁或伪造排序。
        % 生命周期：每步检查主控存活/停止请求，关闭后退出；错误报告到命令行和GUI。
        % 阶段边界：列表仅消费体系融合、识别和威胁输出，不回写其他分系统。
        % 运行仿真
        app = get(fig, 'UserData');
        if app.sim_running
            return;
        end
        cb_playback_stop_timer();
        app = get(fig, 'UserData');
        scene_only = ~isempty(varargin) && logical(varargin{1});

        % 读取日志级别 (1=关闭, 2=错误, 3=警告, 4=信息, 5=调试)
        log_level = get(app.h_log_level, 'Value');

        % 读取仿真参数
    t_total = str2double(get(app.h_sim_time, 'Value'));
    dt_val  = str2double(get(app.h_sim_dt, 'Value'));
    seed    = str2double(get(app.h_rng_seed, 'Value'));

        if scene_only
            run_mode_text = '仅生成场景';
        else
            run_mode_text = '完整融合链';
        end
        log_msg(log_level, 4, sprintf('[INFO] 开始仿真配置: t=%.1fs, dt=%.2fs, seed=%d, 模式=%s', ...
            t_total, dt_val, seed, run_mode_text));

        if isnan(t_total) || isnan(dt_val) || isnan(seed)
            errordlg('仿真参数输入无效!', '参数错误');
            return;
        end

        if isempty(app.targets)
            errordlg('请先添加至少一个目标!', '配置错误');
            return;
        end

        % 构建sim_config
        sim_config = default_sim_config();
        sim_config.t_total = t_total;
        sim_config.dt      = dt_val;
        sim_config.n_steps = round(t_total / dt_val);
        sim_config.rng_seed = seed;
        if isfield(app, 'scenario_name') && ~isempty(app.scenario_name)
            sim_config.scenario_name = char(string(app.scenario_name));
        elseif isfield(app, 'h_scn_type') && isvalid(app.h_scn_type)
            sim_config.scenario_name = char(get(app.h_scn_type, 'Value'));
        end
        sim_config.verbose  = false;  % GUI模式关闭命令行输出
        sim_config.memory_monitor.function_profile = ...
            get(app.h_memory_profile, 'Value');
        live_config = live_display_config(app, sim_config.dt);

        rng(sim_config.rng_seed);

        % 构建本机
    own_lat = str2double(get(app.h_own_lat, 'Value'));
    own_lon = str2double(get(app.h_own_lon, 'Value'));
    own_alt = str2double(get(app.h_own_alt, 'Value'));
    own_vn  = str2double(get(app.h_own_vn, 'Value'));
    own_ve  = str2double(get(app.h_own_ve, 'Value'));
    own_vd  = str2double(get(app.h_own_vd, 'Value'));
        own_motion_idx = get(app.h_own_motion, 'Value');
        own_motion = app.motion_models{own_motion_idx};

        % 获取选中的传感器
        selected_sensors = {};
        for si = 1:6
            if get(app.h_sensor_chk(si), 'Value')
                selected_sensors{end+1} = app.sensor_names{si}; %#ok<AGROW>
            end
        end

        own_pos_lla  = [own_lat, own_lon, own_alt];
        own_vel_ned  = [own_vn, own_ve, own_vd];
        own_attitude = [0, 0, 0];

        ownship = create_ownship(own_pos_lla, own_vel_ned, own_attitude, ...
                                 selected_sensors, own_motion, []);

        % 更新参考原点为本机水平位置, 高度固定为海平面(0m)
        % 注意: ref_lla高度必须为0, 否则飞行高度低于本机的目标ENU Z轴为负值
        sim_config.ref_lla = [own_lat, own_lon, 0];

        % 读取omega
    own_omega = str2double(get(app.h_own_omega, 'Value'));
        if ~isnan(own_omega)
            ownship.omega = own_omega;
        end

        % 读取加速度 (CA模型)
    own_an = str2double(get(app.h_own_an, 'Value'));
    own_ae = str2double(get(app.h_own_ae, 'Value'));
    own_ad = str2double(get(app.h_own_ad, 'Value'));
        if isnan(own_an), own_an = 0; end
        if isnan(own_ae), own_ae = 0; end
        if isnan(own_ad), own_ad = 0; end
        ownship.acc_ned = [own_an, own_ae, own_ad];

        % 目标已在app.targets中

        % 传感器参数 (使用GUI中配置的自定义参数)
        sensor_config = app.sensor_custom_params;

        % 地面雷达站配置 (使用GUI中配置的站点)
        sim_config.ground_radars = app.ground_radars;

        % 协作机载平台轨迹生成
        % 设置运行状态
        app.sim_running = true;
        app.close_requested = false;
        update_fusion_track_tables(app, [], [], [], struct());
        set(app.h_run_btn, 'Enable', 'off');
        set(app.h_scene_only_btn, 'Enable', 'off');
        set(app.h_show_eval_btn, 'Enable', 'off');
        set(app.h_stop_btn, 'Enable', 'on');
        app = open_run_progress_dialog(app);
        set(fig, 'UserData', app);
        run_timer = tic;
        sim_config.platform_analysis_start_clock = run_timer;
        sim_config.platform_analysis_start_datetime = char(datetime( ...
            'now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
        runtime_timing = runtime_timing_init();
        window_closed = false;
        stopped_by_user = false;
        memory_monitor = memory_monitor_init(sim_config.memory_monitor);
        function_memory_profile = memory_function_profile('start', ...
            sim_config.memory_monitor.function_profile);
        function_memory_report = [];

        try
            % ===== 1. 生成真相轨迹 =====
            if ~set_run_progress(app, 0, ...
                    sprintf('[第1层] 生成真相轨迹: %d目标, %d步', ...
                    numel(app.targets), sim_config.n_steps))
                return;
            end
            stage_timer = tic;
            ground_truth = run_ground_truth(ownship, app.targets, sim_config);
            runtime_timing.ground_truth_s = toc(stage_timer);
            sim_config.ground_truth_ref = ground_truth;
            memory_monitor = memory_monitor_sample(memory_monitor, ...
                '真相轨迹生成', 0, 0);
            memory_monitor_save_checkpoint(memory_monitor, sim_config.results_dir);

            % 显示层在主循环前完成初始化。真相和融合仍按每个仿真步计算，
            % 仅绘图按用户设置的频率和尾迹窗口限流。
            stage_timer = tic;
            app = get(fig, 'UserData');
            app.anim_data = animate_trajectories(app.h_axes3d, app.h_axes2d, ...
                ground_truth, sim_config);
            app.anim_data.display_max_history_steps = live_config.history_steps;
            app.anim_data.display_max_points = live_config.max_points_per_track;
            app.live_view = init_live_situation_view(app.anim_data, live_config.max_labels);
            app.live_metrics = live_metrics_init(live_config);
            refresh_live_layer_legends(app);
            setappdata(fig, 'track_anim_data', app.anim_data);
            set(fig, 'UserData', app);
            draw_anim_frame(app.anim_data, 1);
            drawnow;
            runtime_timing.initial_visualization_s = toc(stage_timer);

            % ===== 2. 仿真主循环 =====
            n_steps = sim_config.n_steps;
            function_profile_max_steps = 1000;
            if isfield(sim_config.memory_monitor, 'function_profile_max_steps') && ...
                    isfinite(sim_config.memory_monitor.function_profile_max_steps)
                function_profile_max_steps = max(1, round( ...
                    sim_config.memory_monitor.function_profile_max_steps));
            end
            function_profile_max_steps = min(n_steps, function_profile_max_steps);
            results = struct();
            results.sensor_meas_history = cell(n_steps, 1);
            results.ground_radar_meas_history = cell(n_steps, 1);
            results.fusion_tracks_history = cell(n_steps, 1);
            results.platform_tracks_history = cell(n_steps, 1);
            results.fusion_identity_history = cell(n_steps, 1);
            results.fusion_threat_history = cell(n_steps, 1);
            results.fusion_diagnostics_history = cell(n_steps, 1);
            if scene_only
                results.run_mode = 'scene_only';
            else
                results.run_mode = 'full_pipeline';
            end
            results.fusion_skipped = scene_only;
            results.history_storage = 'compact_runtime_v1';
            memory_monitor = memory_monitor_sample(memory_monitor, ...
                '结果历史预分配', 0, 0);
            memory_monitor_save_checkpoint(memory_monitor, sim_config.results_dir);

            % 首次运行体系级融合时重置 persistent 状态
            if ~scene_only
                sim_config.reset_tracks = true;
            end

            for k = 1:n_steps
                % 检查停止或窗口关闭。drawnow 在上一轮进度更新中处理按钮和关闭事件。
                if ~gui_is_alive()
                    window_closed = true;
                    break;
                end
                app = get(fig, 'UserData');
                if ~app.sim_running
                    stopped_by_user = true;
                    set_run_progress(app, (k - 1) / n_steps, '仿真已停止，正在退出当前运行...');
                    break;
                end

                t = k * sim_config.dt;
                sample_memory = memory_monitor_should_sample(memory_monitor, k);
                if sample_memory
                    memory_monitor = memory_monitor_sample(memory_monitor, ...
                        '帧开始', k, t);
                end

                % 本机状态
                ownship_state = struct();
                ownship_state.pos_ecef = ground_truth.ownship_traj.pos_ecef(:, k)';
                ownship_state.pos_lla  = ground_truth.ownship_traj.pos_lla(:, k)';
                ownship_state.vel_ecef = ground_truth.ownship_traj.vel_ecef(:, k)';
                ownship_state.attitude = ownship.attitude;
                ownship_state.sensors  = ownship.sensors;
                ownship_state.time     = t;
                ownship_state.step     = k;

                % 传感器仿真 (机载)
                stage_timer = tic;
                all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t, k);
                runtime_timing.onboard_sensor_s = runtime_timing.onboard_sensor_s + toc(stage_timer);
                if sample_memory
                    memory_monitor = memory_monitor_sample(memory_monitor, ...
                        '机载传感器', k, t);
                end

                % 地面固定雷达
                stage_timer = tic;
                ground_meas = run_ground_radar_models(ground_truth, sim_config, t, k);
                runtime_timing.ground_radar_s = runtime_timing.ground_radar_s + toc(stage_timer);
                results.ground_radar_meas_history{k} = ground_meas;
                if sample_memory
                    memory_monitor = memory_monitor_sample(memory_monitor, ...
                        '地面雷达', k, t);
                end

                % 汇总所有量测
                if ~isempty(ground_meas)
                    all_sensor_meas = [all_sensor_meas, ground_meas];
                end
                results.sensor_meas_history{k} = all_sensor_meas;

                n_det = sensor_detection_count(all_sensor_meas);
                live_platform_tracks = [];
                live_system_tracks = [];
                live_identity = [];
                live_threat = [];
                if scene_only
                    progress_text = sprintf([ ...
                        '场景步骤 %d/%d (%.1f%%), t=%.2fs, 检测=%d, ' ...
                        '已跳过融合/识别/威胁评估, 已用=%.1fs'], ...
                        k, n_steps, 100 * k / n_steps, t, n_det, toc(run_timer));
                else
                    % 第3层 数据预处理和第4层完整融合链
                    stage_timer = tic;
                    preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config);
                    runtime_timing.preprocessing_s = runtime_timing.preprocessing_s + toc(stage_timer);
                    if sample_memory
                        memory_monitor = memory_monitor_sample(memory_monitor, ...
                            '预处理', k, t);
                    end
                    stage_timer = tic;
                    [tracks, identity, threat, diagnostics] = run_fusion(preprocessed, sim_config);
                    runtime_timing.fusion_pipeline_s = runtime_timing.fusion_pipeline_s + toc(stage_timer);
                    sim_config.reset_tracks = false;  % 仅首步重置, 后续保持状态
                    % 长时运行只保存回放、评估和结果窗口需要的字段。识别/威胁
                    % 的完整中间量仅服务当前帧，不再随 results 持续累积。
                    stage_timer = tic;
                    [history_system_tracks, history_platform_tracks, ...
                        history_identity, history_threat, history_diagnostics] = ...
                        compact_runtime_history_frame(tracks, ...
                        diagnostics.platform_tracks, identity, threat, diagnostics);
                    runtime_timing.history_snapshot_s = runtime_timing.history_snapshot_s + toc(stage_timer);
                    results.fusion_tracks_history{k} = history_system_tracks;
                    results.platform_tracks_history{k} = history_platform_tracks;
                    results.fusion_identity_history{k} = history_identity;
                    results.fusion_threat_history{k} = history_threat;
                    results.fusion_diagnostics_history{k} = history_diagnostics;
                    live_platform_tracks = diagnostics.platform_tracks;
                    live_system_tracks = tracks;
                    live_identity = identity;
                    live_threat = threat;
                    if sample_memory
                        memory_monitor = memory_monitor_sample(memory_monitor, ...
                            '融合识别威胁链', k, t);
                    end

                    platform_ms = diagnostics.timing.platform_s * 1000;
                    system_ms = diagnostics.timing.system_s * 1000;
                    identification_ms = diagnostics.timing.identification_s * 1000;
                    threat_ms = diagnostics.timing.threat_s * 1000;
                    step_ms = diagnostics.timing.total_s * 1000;
                    progress_text = sprintf([ ...
                        '步骤 %d/%d (%.1f%%), t=%.2fs, 检测=%d, 平台=%d, 体系=%d, ' ...
                        '识别=%d, 威胁=%d, 耗时[平=%.1f,系=%.1f,识=%.1f,威=%.1f,总=%.1f]ms, 已用=%.1fs'], ...
                        k, n_steps, 100 * k / n_steps, t, n_det, ...
                        numel(diagnostics.platform_tracks), numel(tracks), ...
                        numel(identity), numel(threat), platform_ms, system_ms, ...
                        identification_ms, threat_ms, step_ms, toc(run_timer));
                end
                if sample_memory
                    memory_monitor = memory_monitor_sample(memory_monitor, ...
                        '帧结果历史写入', k, t);
                    memory_monitor_save_checkpoint(memory_monitor, sim_config.results_dir);
                end
                if step_log_enabled(app)
                    fprintf('[仿真步骤] %s\n', progress_text);
                end
                % 每步提取四类点迹的轻量坐标缓存。绘制可按较低频率进行，
                % 但“最近N步”始终以仿真步为单位，不受界面刷新率影响。
                stage_timer = tic;
                app = capture_live_point_history(app, sim_config, ownship_state, ...
                    all_sensor_meas, live_platform_tracks, live_system_tracks, ...
                    live_identity, k);
                runtime_timing.live_cache_s = runtime_timing.live_cache_s + toc(stage_timer);
                set(fig, 'UserData', app);
                live_frame_drawn = false;
                table_config = live_display_config(app, sim_config.dt);
                table_due = k == n_steps || mod(k - 1, table_config.refresh_stride) == 0;
                render_due = live_display_due(app, k, n_steps, sim_config.dt);
                if render_due || table_due
                    stage_timer = tic;
                    if render_due
                    [app, live_frame_drawn] = update_live_situation_view(app, ...
                        sim_config, ownship_state, all_sensor_meas, ...
                        live_platform_tracks, live_system_tracks, live_identity, k);
                    end
                    update_fusion_track_tables(app, live_system_tracks, live_identity, ...
                        live_threat, ownship_state);
                    runtime_timing.live_render_s = runtime_timing.live_render_s + toc(stage_timer);
                    set(fig, 'UserData', app);
                end
                stage_timer = tic;
                progress_alive = set_run_progress(app, k / n_steps, progress_text, live_frame_drawn);
                runtime_timing.progress_ui_s = runtime_timing.progress_ui_s + toc(stage_timer);
                if ~progress_alive
                    window_closed = true;
                    break;
                end

                % 函数级 profiler 的完整长时会话会在 profile('info') 时产生很长
                % 的收尾阻塞；热点定位采样前若干步已足够，完整内存趋势仍持续记录。
                if isempty(function_memory_report) && isstruct(function_memory_profile) && ...
                        isfield(function_memory_profile, 'enabled') && ...
                        function_memory_profile.enabled && k >= function_profile_max_steps
                    app = get(fig, 'UserData');
                    set_run_progress(app, k / n_steps, sprintf( ...
                        '正在汇总函数级内存热点（前%d步采样）...', function_profile_max_steps), false);
                    function_memory_report = memory_function_profile('stop', function_memory_profile);
                    function_memory_profile = struct('enabled', false, ...
                        'reason', '函数级内存热点已完成限定步数采样', 'entries', []);
                end
            end

            if window_closed || ~gui_is_alive()
                memory_function_profile('stop', function_memory_profile);
                return;
            end
            if stopped_by_user
                memory_function_profile('stop', function_memory_profile);
                finish_stopped_run(get(fig, 'UserData'));
                return;
            end
            app = get(fig, 'UserData');
            close_run_progress_dialog(app);

            % 保存结果
            stage_timer = tic;
            % 运行计时句柄仅供平台分析会话使用，不写入通用仿真结果配置。
            analysis_timing_fields = { ...
                'platform_analysis_start_clock', ...
                'platform_analysis_start_datetime'};
            for timing_index = 1:numel(analysis_timing_fields)
                if isfield(sim_config, analysis_timing_fields{timing_index})
                    sim_config = rmfield(sim_config, ...
                        analysis_timing_fields{timing_index});
                end
            end
            results.ground_truth = ground_truth;
            results.sim_config   = sim_config;
            results.ownship      = ownship;  % 保存本机信息 (包含传感器列表)
            if scene_only
                results.fusion_metrics = [];
                results.pipeline_metrics = [];
            else
                set_run_progress(app, 1, '仿真步已完成，正在汇总航迹融合精度...', false);
                if stop_requested()
                    memory_function_profile('stop', function_memory_profile);
                    finish_stopped_run(get(fig, 'UserData'));
                    return;
                end
                results.fusion_metrics = compute_fusion_metrics(ground_truth, results.fusion_tracks_history, sim_config);
                set_run_progress(app, 1, '正在汇总体系融合、识别和威胁评估结果...', false);
                if stop_requested()
                    memory_function_profile('stop', function_memory_profile);
                    finish_stopped_run(get(fig, 'UserData'));
                    return;
                end
                results.pipeline_metrics = compute_pipeline_metrics(ground_truth, results);
            end
            set_run_progress(app, 1, '正在汇总综合识别准确率...', false);
            if stop_requested()
                memory_function_profile('stop', function_memory_profile);
                finish_stopped_run(get(fig, 'UserData'));
                return;
            end
            % 历史中已保留逐帧识别结果；GUI结果页只需准确率，避免汇总阶段
            % 再复制数十万条 recognition_v2/recognitionTruth_v2 结构体样本。
            [results.recognitionResults_v2, results.recognitionTruth_v2, ...
                results.recognitionAccuracy_v2] = ...
                collectRecognitionAccuracyFromIdentityHistory( ...
                results.fusion_identity_history, false);
            memory_monitor = memory_monitor_sample(memory_monitor, ...
                '性能指标计算', n_steps, sim_config.t_total);
            if isempty(function_memory_report)
                set_run_progress(app, 1, '正在整理内存诊断结果...', false);
                if stop_requested()
                    memory_function_profile('stop', function_memory_profile);
                    finish_stopped_run(get(fig, 'UserData'));
                    return;
                end
                function_memory_report = memory_function_profile('stop', ...
                    function_memory_profile);
            end
            memory_named_values = struct( ...
                'ground_truth', ground_truth, ...
                'sensor_meas_history', results.sensor_meas_history, ...
                'ground_radar_meas_history', results.ground_radar_meas_history, ...
                'platform_tracks_history', results.platform_tracks_history, ...
                'system_tracks_history', results.fusion_tracks_history, ...
                'identity_history', results.fusion_identity_history, ...
                'threat_history', results.fusion_threat_history, ...
                'fusion_diagnostics_history', results.fusion_diagnostics_history);
            results.memory_profile = memory_monitor_finalize(memory_monitor, ...
                memory_named_values, results.fusion_diagnostics_history, ...
                function_memory_report);
            results.memory_profile.function_profile_max_steps = function_profile_max_steps;
            app = get(fig, 'UserData');
            final_live_config = live_display_config(app, sim_config.dt);
            app.live_metrics.enabled = final_live_config.enabled;
            app.live_metrics.refresh_hz = final_live_config.refresh_hz;
            app.live_metrics.history_steps = final_live_config.history_steps;
            app.live_metrics.refresh_stride = final_live_config.refresh_stride;
            results.display_diagnostics = live_metrics_finalize(app.live_metrics, ...
                sim_config, final_live_config);
            runtime_timing.offline_metrics_s = toc(stage_timer);
            print_memory_profile_summary(results.memory_profile);
            app.results = results;
            set(fig, 'UserData', app);

            % 统计传感器检测总数
            stage_timer = tic;
            total_detections = 0;
            for k = 1:length(results.sensor_meas_history)
                if ~isempty(results.sensor_meas_history{k})
                    for ss = 1:length(results.sensor_meas_history{k})
                        total_detections = total_detections + results.sensor_meas_history{k}(ss).n_detections;
                    end
                end
            end

            % ===== 3. 初始化动画 =====
            if ~set_run_progress(app, 1, ...
                    sprintf('初始化轨迹动画... (传感器总检测数: %d)', total_detections))
                return;
            end
            if isempty(app.anim_data)
                app.anim_data = animate_trajectories(app.h_axes3d, app.h_axes2d, ...
                    ground_truth, sim_config);
            end
            % The controls may change while the simulation runs.  Read them
            % again before the final frame so the selected tail window applies.
            final_live_config = live_display_config(app, sim_config.dt);
            app.anim_data.display_max_history_steps = final_live_config.history_steps;
            app.anim_data.display_max_points = final_live_config.max_points_per_track;

            % 初始化融合航迹显示
            app.anim_data = init_fused_tracks_visuals(app.anim_data, app.results, sim_config);
            refresh_live_layer_legends(app);
            % 图层回调使用专用appdata读取动画句柄，避免回放或其他回调覆盖
            % figure.UserData 后使显隐控制失效。
            setappdata(fig, 'track_anim_data', app.anim_data);

            % 设置滑块范围
            set(app.h_pb_slider, 'Limits', [1, app.anim_data.n_steps], ...
                'Value', 1, 'MajorTicks', [], 'MinorTicks', []);

            % 绘制最后一帧 (完整轨迹)
            draw_anim_frame(app.anim_data, app.anim_data.n_steps);
            update_fused_tracks_visuals(app.anim_data, app.anim_data.n_steps);
            set(app.h_pb_slider, 'Value', app.anim_data.n_steps);
            app.playback_frame = app.anim_data.n_steps;
            update_fusion_track_tables(app, ...
                history_cell_value(results, 'fusion_tracks_history', app.playback_frame), ...
                history_cell_value(results, 'fusion_identity_history', app.playback_frame), ...
                history_cell_value(results, 'fusion_threat_history', app.playback_frame), ...
                result_ownship_state(results, ground_truth, app.playback_frame, sim_config.dt));

            % 更新传感器统计表
            app = update_sensor_stats_table(app, app.results, app.playback_frame);

            % 启用回放控制
            set(app.h_pb_play,   'Enable', 'on');
            set(app.h_pb_reset,  'Enable', 'on');
            set(app.h_pb_speed,  'Enable', 'on');
            set(app.h_pb_skip,   'Enable', 'on');
            set(app.h_pb_slider, 'Enable', 'on');
            % 轨迹图层开关通过 figure.UserData 读取动画句柄；必须在动画
            % 初始化后立即回写，避免回调继续拿到仿真前的空 anim_data。
            set(fig, 'UserData', app);
            runtime_timing.final_visualization_s = toc(stage_timer);
            runtime_timing.total_s = toc(run_timer);
            runtime_timing.other_s = runtime_timing_other_s(runtime_timing);
            results.runtime_timing = runtime_timing;
            app.results = results;
            set(fig, 'UserData', app);

            if scene_only
                set_run_progress(app, 1, sprintf([ ...
                    '场景生成完成! %.0fs, %d步, %d目标, 传感器检测数=%d | ' ...
                    '未执行融合、识别、威胁评估 | 可用回放控制重播'], ...
                    t_total, n_steps, ground_truth.n_targets, total_detections));
            else
                set_run_progress(app, 1, ...
                    sprintf('仿真完成! %.0fs, %d步, %d目标, 传感器检测数=%d | 可用回放控制重播', ...
                    t_total, n_steps, ground_truth.n_targets, total_detections));

                % 结果窗口放在主界面最终绘制后创建，避免被最后一帧刷新遮挡。
                set(app.h_show_eval_btn, 'Enable', 'on');
                try
                    app = show_fusion_evaluation(app, results);
                catch evaluation_error
                    warning('simulation_gui:EvaluationWindow', ...
                        '融合与评估结果窗口未能自动打开：%s', evaluation_error.message);
                    set_run_progress(app, 1, ...
                        '仿真完成，评估窗口未自动显示；可点击“查看评估”重新打开。');
                end
                set(fig, 'UserData', app);
            end

        catch me
            memory_function_profile('stop', function_memory_profile);
            % 构建包含完整调用栈的详细错误信息
            stack_info = '';
            for err_si = 1:min(length(me.stack), 8)
                stack_info = [stack_info, sprintf('\n  [%s 第%d行]', me.stack(err_si).name, me.stack(err_si).line)]; %#ok<AGROW>
            end
            full_msg = sprintf('仿真错误: %s%s', me.message, stack_info);
            % 打印完整错误报告到命令行，便于调试
            fprintf('[仿真错误] %s\n', me.getReport('extended', 'hyperlinks', 'off'));
            if gui_is_alive()
                app = get(fig, 'UserData');
                close_run_progress_dialog(app);
                errordlg(full_msg, '运行错误');
                set_run_progress(app, 0, sprintf('错误: %s', me.message));
            end
        end

        % 恢复按钮状态
        if ~gui_is_alive()
            return;
        end
        app = get(fig, 'UserData');
        app.sim_running = false;
        close_run_progress_dialog(app);
        set(app.h_run_btn, 'Enable', 'on');
        set(app.h_scene_only_btn, 'Enable', 'on');
        set(app.h_stop_btn, 'Enable', 'off');
        set(fig, 'UserData', app);
    end

    function config = live_display_config(app_data, dt)
        config = struct();
        config.enabled = ui_checkbox_value(app_data, 'h_live_display', true);
        config.refresh_hz = 10;
        if isfield(app_data, 'h_live_refresh_hz') && ...
                ~isempty(app_data.h_live_refresh_hz) && isvalid(app_data.h_live_refresh_hz)
            config.refresh_hz = get(app_data.h_live_refresh_hz, 'Value');
        end
        config.history_steps = live_history_steps(app_data);
        config.radar_history_steps = live_layer_history_steps(app_data, ...
            'h_radar_history_steps');
        config.esm_history_steps = live_layer_history_steps(app_data, ...
            'h_esm_history_steps');
        config.platform_history_steps = live_layer_history_steps(app_data, ...
            'h_platform_history_steps');
        config.system_history_steps = live_layer_history_steps(app_data, ...
            'h_system_history_steps');
        config.max_points_per_track = 500;
        if isinf(config.history_steps)
            config.max_points_per_track = Inf;
        end
        config.max_labels = 60;
        config.refresh_stride = max(1, round(1 / max(config.refresh_hz * dt, eps)));
    end

    function steps = live_history_steps(app_data)
        steps = 300;
        if isfield(app_data, 'h_live_history_steps') && ...
                ~isempty(app_data.h_live_history_steps) && isvalid(app_data.h_live_history_steps)
            steps = get(app_data.h_live_history_steps, 'Value');
        end
        if steps == 0
            steps = Inf;
            return;
        end
        steps = max(1, round(steps));
    end

    function steps = live_layer_history_steps(app_data, field_name)
        % 每个点迹图层独立使用最近N个仿真步；非法输入退回300步。
        steps = 300;
        if isfield(app_data, field_name) && ~isempty(app_data.(field_name)) && ...
                isvalid(app_data.(field_name))
            steps = get(app_data.(field_name), 'Value');
        end
        if ~isscalar(steps) || ~isfinite(steps)
            steps = 300;
        end
        steps = max(1, round(steps));
    end

    function metrics = live_metrics_init(config)
        if nargin < 1
            config = struct('enabled', true, 'refresh_hz', 10, ...
                'history_steps', 300, 'refresh_stride', 5);
        end
        metrics = struct('enabled', config.enabled, ...
            'refresh_hz', config.refresh_hz, ...
            'history_steps', config.history_steps, ...
            'refresh_stride', config.refresh_stride, ...
            'render_count', 0, 'render_total_s', 0, 'render_max_s', 0, ...
            'last_render_s', NaN, 'last_step', 0);
    end

    function diagnostics = live_metrics_finalize(metrics, sim_config, config)
        diagnostics = metrics;
        diagnostics.max_points_per_track = config.max_points_per_track;
        diagnostics.max_labels = config.max_labels;
        diagnostics.simulation_dt_s = sim_config.dt;
        if metrics.render_count > 0
            diagnostics.mean_render_ms = 1000 * metrics.render_total_s / metrics.render_count;
            diagnostics.max_render_ms = 1000 * metrics.render_max_s;
        else
            diagnostics.mean_render_ms = NaN;
            diagnostics.max_render_ms = NaN;
        end
    end

    function due = live_display_due(app_data, step_index, n_steps, dt)
        config = live_display_config(app_data, dt);
        due = config.enabled && (step_index == 1 || step_index == n_steps || ...
            mod(step_index - 1, config.refresh_stride) == 0);
    end

    function live_view = init_live_situation_view(anim_data, max_labels)
        % 单层散点和固定文本池用于实时态势，避免逐帧创建大量图形对象。
        live_view = struct();
        ax3d = anim_data.ax3d;
        ax2d = anim_data.ax2d;
        radar_color = [0.10, 0.65, 0.92];
        esm_color = [0.10, 0.65, 0.25];
        platform_color = [0.95, 0.45, 0.05];
        system_color = [0.70, 0.00, 0.80];
        live_view.h_radar3d = plot3(ax3d, NaN, NaN, NaN, 'o', ...
            'MarkerSize', 5, 'MarkerFaceColor', radar_color, ...
            'MarkerEdgeColor', [1 1 1], 'LineStyle', 'none', ...
            'DisplayName', '雷达监测点迹');
        live_view.h_radar2d = plot(ax2d, NaN, NaN, 'o', ...
            'MarkerSize', 5, 'MarkerFaceColor', radar_color, ...
            'MarkerEdgeColor', [1 1 1], 'LineStyle', 'none', ...
            'DisplayName', '雷达监测点迹');
        live_view.h_esm3d = plot3(ax3d, NaN, NaN, NaN, '^', ...
            'MarkerSize', 6, 'MarkerFaceColor', esm_color, ...
            'MarkerEdgeColor', [1 1 1], 'LineStyle', 'none', ...
            'DisplayName', 'ESM方位检测点');
        live_view.h_esm2d = plot(ax2d, NaN, NaN, '^', ...
            'MarkerSize', 6, 'MarkerFaceColor', esm_color, ...
            'MarkerEdgeColor', [1 1 1], 'LineStyle', 'none', ...
            'DisplayName', 'ESM方位检测点');
        live_view.h_platform3d = plot3(ax3d, NaN, NaN, NaN, 'd', ...
            'MarkerSize', 7, 'MarkerFaceColor', platform_color, ...
            'MarkerEdgeColor', 'w', 'LineStyle', 'none', ...
            'DisplayName', '平台融合点迹');
        live_view.h_platform2d = plot(ax2d, NaN, NaN, 'd', ...
            'MarkerSize', 6, 'MarkerFaceColor', platform_color, ...
            'MarkerEdgeColor', 'w', 'LineStyle', 'none', ...
            'DisplayName', '平台融合点迹');
        live_view.h_system3d = plot3(ax3d, NaN, NaN, NaN, 's', ...
            'MarkerSize', 8, 'MarkerFaceColor', system_color, ...
            'MarkerEdgeColor', 'w', 'LineStyle', 'none', ...
            'DisplayName', '体系融合点迹');
        live_view.h_system2d = plot(ax2d, NaN, NaN, 's', ...
            'MarkerSize', 7, 'MarkerFaceColor', system_color, ...
            'MarkerEdgeColor', 'w', 'LineStyle', 'none', ...
            'DisplayName', '体系融合点迹');
        live_view.h_label3d = gobjects(max_labels, 1);
        live_view.h_label2d = gobjects(max_labels, 1);
        for label_index = 1:max_labels
            live_view.h_label3d(label_index) = text(ax3d, NaN, NaN, NaN, '', ...
                'FontSize', 7, 'FontWeight', 'bold', 'Color', [0.15 0.15 0.15], ...
                'BackgroundColor', [1 1 1], 'Margin', 1, 'Interpreter', 'none', 'Visible', 'off', ...
                'HandleVisibility', 'off', 'HitTest', 'off');
            live_view.h_label2d(label_index) = text(ax2d, NaN, NaN, '', ...
                'FontSize', 7, 'FontWeight', 'bold', 'Color', [0.15 0.15 0.15], ...
                'BackgroundColor', [1 1 1], 'Margin', 1, 'Interpreter', 'none', 'Visible', 'off', ...
                'HandleVisibility', 'off', 'HitTest', 'off');
        end
        live_view.max_labels = max_labels;
        live_view.label_layers = repmat({''}, max_labels, 1);
        live_view.history = init_live_point_history();
    end

    function history = init_live_point_history()
        % 仅缓存各层点坐标，不缓存历史标签，避免长仿真中大量文本对象和字符串占用内存。
        empty_layer = struct('steps', zeros(1, 0), 'enu3d', {{}}, 'enu2d', {{}});
        history = struct('radar', empty_layer, 'esm', empty_layer, ...
            'platform', empty_layer, 'system', empty_layer);
    end

    function refresh_live_layer_legends(app_data)
        % 图例只解释四类数据点迹；中性真值背景和本机起点不进入图例。
        if isempty(app_data.anim_data) || isempty(app_data.live_view)
            return;
        end
        axes_list = {app_data.anim_data.ax3d, app_data.anim_data.ax2d};
        for axis_index = 1:numel(axes_list)
            ax = axes_list{axis_index};
            if ~isgraphics(ax)
                continue;
            end
            try
                lg = legend(ax, 'show', 'Location', 'northeast', 'FontSize', 8);
                if ~isempty(lg) && isvalid(lg) && isprop(lg, 'AutoUpdate')
                    lg.AutoUpdate = 'off';
                end
            catch
            end
        end
    end

    function app_data = capture_live_point_history(app_data, sim_config, ownship_state, ...
            all_sensor_meas, platform_tracks, system_tracks, identity, frame_index)
        % 按每个仿真步缓存四类点迹坐标；历史标签不缓存，只显示当前帧标签。
        if isempty(app_data.anim_data) || isempty(app_data.live_view)
            return;
        end
        live_view = app_data.live_view;
        if ~isfield(live_view, 'history') || isempty(live_view.history)
            live_view.history = init_live_point_history();
        end
        [radar_enu, radar_enu2d] = live_radar_measurements( ...
            all_sensor_meas, ownship_state, sim_config, app_data.anim_data, frame_index, false);
        [esm_enu, esm_enu2d] = live_esm_measurements( ...
            all_sensor_meas, ownship_state, sim_config, app_data.anim_data, frame_index, false);
        platform_tracks = published_fusion_tracks(platform_tracks);
        system_tracks = published_fusion_tracks(system_tracks);
        [platform_enu, platform_enu2d] = live_track_points( ...
            platform_tracks, identity, 'P', 'platform', ownship_state, sim_config, ...
            app_data.anim_data, frame_index, false);
        [system_enu, system_enu2d] = live_track_points( ...
            system_tracks, identity, 'S', 'system', ownship_state, sim_config, ...
            app_data.anim_data, frame_index, false);

        live_view.history.radar = append_live_history_layer( ...
            live_view.history.radar, frame_index, radar_enu, radar_enu2d);
        live_view.history.esm = append_live_history_layer( ...
            live_view.history.esm, frame_index, esm_enu, esm_enu2d);
        live_view.history.platform = append_live_history_layer( ...
            live_view.history.platform, frame_index, platform_enu, platform_enu2d);
        live_view.history.system = append_live_history_layer( ...
            live_view.history.system, frame_index, system_enu, system_enu2d);

        config = live_display_config(app_data, sim_config.dt);
        max_steps = max([config.radar_history_steps, config.esm_history_steps, ...
            config.platform_history_steps, config.system_history_steps]);
        live_view.history = prune_live_point_history(live_view.history, frame_index, max_steps);
        app_data.live_view = live_view;
    end

    function layer = append_live_history_layer(layer, frame_index, enu3d, enu2d)
        % 没有量测的步骤无需占用cell；查询时仍按真实frame编号截取窗口。
        if isempty(enu3d)
            return;
        end
        layer.steps(end + 1) = frame_index;
        layer.enu3d{end + 1} = enu3d;
        layer.enu2d{end + 1} = enu2d;
    end

    function history = prune_live_point_history(history, frame_index, max_steps)
        layer_names = fieldnames(history);
        first_step = max(1, frame_index - max_steps + 1);
        for layer_index = 1:numel(layer_names)
            name = layer_names{layer_index};
            layer = history.(name);
            keep = layer.steps >= first_step;
            layer.steps = layer.steps(keep);
            layer.enu3d = layer.enu3d(keep);
            layer.enu2d = layer.enu2d(keep);
            history.(name) = layer;
        end
    end

    function [enu3d, enu2d] = live_history_window(layer, frame_index, history_steps)
        enu3d = zeros(3, 0);
        enu2d = zeros(3, 0);
        if isempty(layer) || ~isfield(layer, 'steps') || isempty(layer.steps)
            return;
        end
        first_step = max(1, frame_index - history_steps + 1);
        keep = layer.steps >= first_step & layer.steps <= frame_index;
        if any(keep)
            enu3d = [layer.enu3d{keep}];
            enu2d = [layer.enu2d{keep}];
        end
    end

    function [app_data, rendered] = update_live_situation_view(app_data, ...
            sim_config, ownship_state, all_sensor_meas, platform_tracks, ...
            system_tracks, identity, frame_index)
        % UPDATE_LIVE_SITUATION_VIEW 刷新当前显示帧的有界点迹、标签与双图时间。
        % 输入：主控/仿真struct、本机状态、当前传感器量测、平台/体系航迹、
        % 识别结果及从1开始的基础帧号；内部位置m、时刻s，标签角度deg。
        % 输出：app_data为更新后的显示缓存/耗时统计；rendered表示完成刷新。
        % 默认/异常：未初始化图形时直接返回；关闭实时显示时只更新可见性，
        % 不推进显示帧标题。尾窗和标签上限由现有显示配置控制。
        % 约束：标题与本次点迹使用同一frame_index，共用回放标题格式；
        % 不重绘真值全轨迹、不改相机/坐标范围、不修改算法和基础仿真时钟。
        rendered = false;
        if isempty(app_data.anim_data) || isempty(app_data.live_view)
            return;
        end
        config = live_display_config(app_data, sim_config.dt);
        app_data.anim_data.display_max_history_steps = config.history_steps;
        app_data.anim_data.display_max_points = config.max_points_per_track;
        if ~config.enabled
            app_data = apply_live_view_visibility(app_data);
            return;
        end

        render_timer = tic;
        live_view = app_data.live_view;
        [~, ~, radar_labels] = live_radar_measurements( ...
            all_sensor_meas, ownship_state, sim_config, app_data.anim_data, frame_index);
        [~, ~, esm_labels] = live_esm_measurements( ...
            all_sensor_meas, ownship_state, sim_config, app_data.anim_data, frame_index);
        platform_tracks = published_fusion_tracks(platform_tracks);
        system_tracks = published_fusion_tracks(system_tracks);
        [~, ~, platform_labels] = live_track_points( ...
            platform_tracks, identity, 'P', 'platform', ownship_state, sim_config, ...
            app_data.anim_data, frame_index);
        [~, ~, system_labels] = live_track_points( ...
            system_tracks, identity, 'S', 'system', ownship_state, sim_config, ...
            app_data.anim_data, frame_index);

        [radar_enu, radar_enu2d] = live_history_window( ...
            live_view.history.radar, frame_index, config.radar_history_steps);
        [esm_enu, esm_enu2d] = live_history_window( ...
            live_view.history.esm, frame_index, config.esm_history_steps);
        [platform_enu, platform_enu2d] = live_history_window( ...
            live_view.history.platform, frame_index, config.platform_history_steps);
        [system_enu, system_enu2d] = live_history_window( ...
            live_view.history.system, frame_index, config.system_history_steps);

        set(live_view.h_radar3d, 'XData', radar_enu(1, :), ...
            'YData', radar_enu(2, :), 'ZData', radar_enu(3, :));
        set(live_view.h_radar2d, 'XData', radar_enu2d(1, :), ...
            'YData', radar_enu2d(2, :));
        set(live_view.h_esm3d, 'XData', esm_enu(1, :), ...
            'YData', esm_enu(2, :), 'ZData', esm_enu(3, :));
        set(live_view.h_esm2d, 'XData', esm_enu2d(1, :), ...
            'YData', esm_enu2d(2, :));
        set(live_view.h_platform3d, 'XData', platform_enu(1, :), ...
            'YData', platform_enu(2, :), 'ZData', platform_enu(3, :));
        set(live_view.h_platform2d, 'XData', platform_enu2d(1, :), ...
            'YData', platform_enu2d(2, :));
        set(live_view.h_system3d, 'XData', system_enu(1, :), ...
            'YData', system_enu(2, :), 'ZData', system_enu(3, :));
        set(live_view.h_system2d, 'XData', system_enu2d(1, :), ...
            'YData', system_enu2d(2, :));

        labels = [radar_labels, esm_labels, platform_labels, system_labels];
        app_data.live_view = update_live_labels(app_data.live_view, labels);
        app_data = apply_live_view_visibility(app_data);
        update_anim_frame_titles(app_data.anim_data, frame_index);
        elapsed_s = toc(render_timer);
        app_data.live_metrics.render_count = app_data.live_metrics.render_count + 1;
        app_data.live_metrics.render_total_s = app_data.live_metrics.render_total_s + elapsed_s;
        app_data.live_metrics.render_max_s = max(app_data.live_metrics.render_max_s, elapsed_s);
        app_data.live_metrics.last_render_s = elapsed_s;
        app_data.live_metrics.last_step = frame_index;
        rendered = true;
    end

    function [enu, enu2d, labels] = live_radar_measurements(sensor_meas, ...
            ownship_state, sim_config, anim_data, frame_index, include_labels)
        if nargin < 6
            include_labels = true;
        end
        enu = zeros(3, 0);
        enu2d = zeros(3, 0);
        labels = repmat(struct('pos3d', [], 'pos2d', [], 'text', '', 'layer', 'radar'), 1, 0);
        if isempty(sensor_meas)
            return;
        end
        for sensor_index = 1:numel(sensor_meas)
            sensor = sensor_meas(sensor_index);
            if ~isfield(sensor, 'sensor_type') || ~strcmpi(sensor.sensor_type, 'radar') || ...
                    ~isfield(sensor, 'detections') || isempty(sensor.detections)
                continue;
            end
            for det_index = 1:numel(sensor.detections)
                det = sensor.detections(det_index);
                if ~isfield(det, 'meas_value') || numel(det.meas_value) < 3
                    continue;
                end
                meas = det.meas_value;
                [north_m, east_m, down_m] = spherical_to_cartesian(meas(1), meas(2), meas(3));
                pos_ecef = ned_to_ecef([north_m, east_m, down_m], ...
                    ownship_state.pos_ecef, ownship_state.pos_lla);
                [point_enu, point_enu2d] = ecef_to_live_enu(pos_ecef, ...
                    sim_config, anim_data, frame_index);
                enu(:, end + 1) = point_enu; %#ok<AGROW>
                enu2d(:, end + 1) = point_enu2d; %#ok<AGROW>
                if include_labels
                    labels(end + 1) = struct('pos3d', point_enu, 'pos2d', point_enu2d, ...
                        'text', sprintf('雷达\nR %.1fkm A %.1fdeg E %.1fdeg', ...
                        meas(1) / 1000, meas(2) * 180 / pi, meas(3) * 180 / pi), ...
                        'layer', 'radar'); %#ok<AGROW>
                end
            end
        end
    end

    function [enu, enu2d, labels] = live_esm_measurements(sensor_meas, ...
            ownship_state, sim_config, anim_data, frame_index, include_labels)
        % ESM量测仅有方位角。以视图自适应距离投影为方向提示，绝不使用真值距离。
        if nargin < 6
            include_labels = true;
        end
        enu = zeros(3, 0);
        enu2d = zeros(3, 0);
        labels = repmat(struct('pos3d', [], 'pos2d', [], 'text', '', 'layer', 'esm'), 1, 0);
        if isempty(sensor_meas)
            return;
        end
        projection_range_m = esm_display_projection_range(anim_data);
        for sensor_index = 1:numel(sensor_meas)
            sensor = sensor_meas(sensor_index);
            if ~isfield(sensor, 'sensor_type') || ~strcmpi(sensor.sensor_type, 'esm') || ...
                    ~isfield(sensor, 'detections') || isempty(sensor.detections)
                continue;
            end
            for det_index = 1:numel(sensor.detections)
                det = sensor.detections(det_index);
                if ~isfield(det, 'meas_value') || ~isscalar(det.meas_value) || ...
                        ~isfinite(det.meas_value)
                    continue;
                end
                az_rad = det.meas_value;
                [north_m, east_m, down_m] = spherical_to_cartesian( ...
                    projection_range_m, az_rad, 0);
                pos_ecef = ned_to_ecef([north_m, east_m, down_m], ...
                    ownship_state.pos_ecef, ownship_state.pos_lla);
                [point_enu, point_enu2d] = ecef_to_live_enu(pos_ecef, ...
                    sim_config, anim_data, frame_index);
                enu(:, end + 1) = point_enu; %#ok<AGROW>
                enu2d(:, end + 1) = point_enu2d; %#ok<AGROW>
                if include_labels
                    labels(end + 1) = struct('pos3d', point_enu, 'pos2d', point_enu2d, ...
                        'text', sprintf('ESM方位\nA %.1fdeg\n投影 %.0fkm', ...
                        az_rad * 180 / pi, projection_range_m / 1000), ...
                        'layer', 'esm'); %#ok<AGROW>
                end
            end
        end
    end

    function projection_range_m = esm_display_projection_range(anim_data)
        % 该距离只用于把无距离的ESM方位显示到当前视图内，不代表量测距离。
        x_limits = xlim(anim_data.ax2d);
        y_limits = ylim(anim_data.ax2d);
        projection_range_m = min(20e3, 0.25 * max(diff(x_limits), diff(y_limits)));
        projection_range_m = max(2e3, projection_range_m);
    end

    function [enu, enu2d, labels] = live_track_points(tracks, identity, ...
            prefix, layer_name, ownship_state, sim_config, anim_data, frame_index, include_labels)
        if nargin < 9
            include_labels = true;
        end
        enu = zeros(3, 0);
        enu2d = zeros(3, 0);
        labels = repmat(struct('pos3d', [], 'pos2d', [], 'text', '', 'layer', layer_name), 1, 0);
        if isempty(tracks)
            return;
        end
        for track_index = 1:numel(tracks)
            if ~isfield(tracks(track_index), 'pos_ecef') || ...
                    numel(tracks(track_index).pos_ecef) ~= 3
                continue;
            end
            [point_enu, point_enu2d] = ecef_to_live_enu( ...
                tracks(track_index).pos_ecef, sim_config, anim_data, frame_index);
            enu(:, end + 1) = point_enu; %#ok<AGROW>
            enu2d(:, end + 1) = point_enu2d; %#ok<AGROW>
            if include_labels
                labels(end + 1) = struct('pos3d', point_enu, 'pos2d', point_enu2d, ...
                    'text', live_track_label(prefix, tracks(track_index), identity, ownship_state), ...
                    'layer', layer_name); %#ok<AGROW>
            end
        end
    end

    function [enu, enu2d] = ecef_to_live_enu(pos_ecef, sim_config, anim_data, frame_index)
        ref_lla = sim_config.ref_lla;
        ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
        pos_ned = ecef_to_ned(pos_ecef, ref_ecef, ref_lla);
        enu = [pos_ned(2); pos_ned(1); -pos_ned(3)];
        enu2d = enu;
        if isfield(anim_data, 'two_d_local_view') && anim_data.two_d_local_view && ...
                frame_index <= size(anim_data.own_enu, 2)
            enu2d = enu - anim_data.own_enu(:, frame_index);
        end
    end

    function label = live_track_label(prefix, track, identity, ownship_state)
        recognition_label = '未识别';
        confidence = NaN;
        if ~isempty(identity) && isstruct(identity) && isfield(track, 'id') && isfield(identity, 'id')
            identity_index = find([identity.id] == track.id, 1);
            if ~isempty(identity_index)
                if isfield(identity(identity_index), 'label') && ~isempty(identity(identity_index).label)
                    recognition_label = char(string(identity(identity_index).label));
                end
                if isfield(identity(identity_index), 'conf') && isfinite(identity(identity_index).conf)
                    confidence = identity(identity_index).conf;
                end
            end
        end
        rel_ned = ecef_to_ned(track.pos_ecef, ownship_state.pos_ecef, ownship_state.pos_lla);
        [range_m, az_rad, el_rad] = cartesian_to_spherical(rel_ned(1), rel_ned(2), rel_ned(3));
        if isfinite(confidence)
            identity_text = sprintf('%s %.2f', recognition_label, confidence);
        else
            identity_text = recognition_label;
        end
        label = sprintf('%s%d %s\nR %.1fkm A %.1fdeg E %.1fdeg', ...
            prefix, track.id, identity_text, range_m / 1000, ...
            az_rad * 180 / pi, el_rad * 180 / pi);
    end

    function live_view = update_live_labels(live_view, labels)
        label_count = min(numel(labels), live_view.max_labels);
        live_view.active_label_count = label_count;
        for label_index = 1:live_view.max_labels
            is_active = label_index <= label_count;
            if is_active
                label = labels(label_index);
                pos3d = label.pos3d;
                pos2d = label.pos2d;
                set(live_view.h_label3d(label_index), 'Position', ...
                    [pos3d(1), pos3d(2), pos3d(3) + 150], ...
                    'String', label.text, 'Visible', 'on');
                set(live_view.h_label2d(label_index), 'Position', ...
                    [pos2d(1), pos2d(2) + 150, 0], ...
                    'String', label.text, 'Visible', 'on');
                live_view.label_layers{label_index} = label.layer;
            else
                set(live_view.h_label3d(label_index), 'Visible', 'off');
                set(live_view.h_label2d(label_index), 'Visible', 'off');
                live_view.label_layers{label_index} = '';
            end
        end
    end

    function app_data = apply_live_view_visibility(app_data)
        if ~isfield(app_data, 'live_view') || isempty(app_data.live_view)
            return;
        end
        live_view = app_data.live_view;
        enabled = ui_checkbox_value(app_data, 'h_live_display', true);
        set_live_handles_visible({live_view.h_radar3d, live_view.h_radar2d}, ...
            enabled && ui_checkbox_value(app_data, 'h_show_radar_meas', true));
        set_live_handles_visible({live_view.h_esm3d, live_view.h_esm2d}, ...
            enabled && ui_checkbox_value(app_data, 'h_show_esm_meas', true));
        set_live_handles_visible({live_view.h_platform3d, live_view.h_platform2d}, ...
            enabled && ui_checkbox_value(app_data, 'h_show_platform_tracks', true));
        set_live_handles_visible({live_view.h_system3d, live_view.h_system2d}, ...
            enabled && ui_checkbox_value(app_data, 'h_show_fused_tracks', true));
        set_live_labels_visible(app_data, live_view, ...
            enabled && ui_checkbox_value(app_data, 'h_live_labels', true));
    end

    function set_live_handles_visible(handles, is_visible)
        value = 'off';
        if is_visible
            value = 'on';
        end
        for index = 1:numel(handles)
            handle = handles{index};
            if isgraphics(handle)
                set(handle, 'Visible', value);
            end
        end
    end

    function set_live_labels_visible(app_data, live_view, is_visible)
        active_count = 0;
        if isfield(live_view, 'active_label_count')
            active_count = live_view.active_label_count;
        end
        for label_index = 1:numel(live_view.h_label3d)
            value = 'off';
            if is_visible && label_index <= active_count && ...
                    live_label_layer_visible(app_data, live_view, label_index)
                value = 'on';
            end
            if isgraphics(live_view.h_label3d(label_index))
                set(live_view.h_label3d(label_index), 'Visible', value);
            end
            if isgraphics(live_view.h_label2d(label_index))
                set(live_view.h_label2d(label_index), 'Visible', value);
            end
        end
    end

    function is_visible = live_label_layer_visible(app_data, live_view, label_index)
        is_visible = true;
        if ~isfield(live_view, 'label_layers') || label_index > numel(live_view.label_layers)
            return;
        end
        switch live_view.label_layers{label_index}
            case 'radar'
                is_visible = ui_checkbox_value(app_data, 'h_show_radar_meas', true);
            case 'esm'
                is_visible = ui_checkbox_value(app_data, 'h_show_esm_meas', true);
            case 'platform'
                is_visible = ui_checkbox_value(app_data, 'h_show_platform_tracks', true);
            case 'system'
                is_visible = ui_checkbox_value(app_data, 'h_show_fused_tracks', true);
        end
    end

    function cb_live_display_options_changed(~, ~)
        if ~gui_is_alive()
            return;
        end
        app = get(fig, 'UserData');
        if ~isempty(app.anim_data)
            config = live_display_config(app, app.anim_data.dt);
            app.anim_data.display_max_history_steps = config.history_steps;
            app.anim_data.display_max_points = config.max_points_per_track;
            setappdata(fig, 'track_anim_data', app.anim_data);
        end
        app = apply_live_view_visibility(app);
        if ~app.sim_running && ~isempty(app.anim_data)
            frame_index = max(1, min(app.playback_frame, app.anim_data.n_steps));
            draw_anim_frame(app.anim_data, frame_index);
            update_fused_tracks_visuals(app.anim_data, frame_index);
            app = refresh_live_history_from_results(app, frame_index);
        end
        set(fig, 'UserData', app);
        drawnow limitrate;
    end

    function app_data = refresh_live_history_from_results(app_data, frame_index)
        % REFRESH_LIVE_HISTORY_FROM_RESULTS 从已保存结果恢复指定帧的有界点迹和列表。
        % 输入：主控struct、仿真帧下标；输出为更新后的主控struct。
        % 单位：帧为基础仿真步，位置m、时刻s；列表恢复该帧威胁排序而非最终排名。
        % 默认/异常：缺少结果或绘图缓存时返回；帧下标夹紧到有效范围。
        % 约束：只遍历显示尾窗，列表仅读取当前帧，未输出项清空，不跨帧补造威胁。
        % 仿真结束后，设置N值或拖动回放时从已保存结果重建对应时间窗口。
        if ~isfield(app_data, 'results') || isempty(app_data.results) || ...
                ~isfield(app_data.results, 'ground_truth') || ...
                ~isfield(app_data.results, 'sim_config') || isempty(app_data.live_view)
            return;
        end
        results = app_data.results;
        sim_config = results.sim_config;
        ground_truth = results.ground_truth;
        frame_index = max(1, min(frame_index, ...
            size(ground_truth.ownship_traj.pos_ecef, 2)));
        config = live_display_config(app_data, sim_config.dt);
        max_steps = max([config.radar_history_steps, config.esm_history_steps, ...
            config.platform_history_steps, config.system_history_steps]);
        first_step = max(1, frame_index - max_steps + 1);
        app_data.live_view.history = init_live_point_history();
        last_state = [];
        last_meas = [];
        last_platform = [];
        last_system = [];
        last_identity = [];
        for step_index = first_step:frame_index
            ownship_state = result_ownship_state(results, ground_truth, step_index, sim_config.dt);
            sensor_meas = history_cell_value(results, 'sensor_meas_history', step_index);
            platform_tracks = history_cell_value(results, 'platform_tracks_history', step_index);
            system_tracks = history_cell_value(results, 'fusion_tracks_history', step_index);
            identity = history_cell_value(results, 'fusion_identity_history', step_index);
            app_data = capture_live_point_history(app_data, sim_config, ownship_state, ...
                sensor_meas, platform_tracks, system_tracks, identity, step_index);
            last_state = ownship_state;
            last_meas = sensor_meas;
            last_platform = platform_tracks;
            last_system = system_tracks;
            last_identity = identity;
        end
        [app_data, ~] = update_live_situation_view(app_data, sim_config, last_state, ...
            last_meas, last_platform, last_system, last_identity, frame_index);
        update_fusion_track_tables(app_data, last_system, last_identity, ...
            history_cell_value(results, 'fusion_threat_history', frame_index), last_state);
    end

    function ownship_state = result_ownship_state(results, ground_truth, step_index, dt)
        ownship_state = struct();
        ownship_state.pos_ecef = ground_truth.ownship_traj.pos_ecef(:, step_index)';
        ownship_state.pos_lla = ground_truth.ownship_traj.pos_lla(:, step_index)';
        ownship_state.vel_ecef = ground_truth.ownship_traj.vel_ecef(:, step_index)';
        ownship_state.attitude = results.ownship.attitude;
        ownship_state.sensors = results.ownship.sensors;
        ownship_state.time = step_index * dt;
        ownship_state.step = step_index;
    end

    function value = history_cell_value(results, field_name, step_index)
        value = [];
        if isfield(results, field_name) && numel(results.(field_name)) >= step_index
            value = results.(field_name){step_index};
        end
    end

    function alive = gui_is_alive()
        alive = ~isempty(fig) && isvalid(fig);
    end

    function app_data = open_run_progress_dialog(app_data)
        % uiprogressdlg 会阻塞 uifigure 的旋转、缩放和图层开关。运行状态
        % 统一显示在主窗口底部，停止由主窗口“停止”按钮处理。
        app_data.h_progress_dialog = [];
    end

    function close_run_progress_dialog(app_data)
        if ~isfield(app_data, 'h_progress_dialog') || ...
                isempty(app_data.h_progress_dialog)
            return;
        end
        try
            if isvalid(app_data.h_progress_dialog)
                delete(app_data.h_progress_dialog);
            end
        catch
        end
    end

    function alive = set_run_progress(app_data, fraction, status_text, force_draw)
        if nargin < 4
            force_draw = true;
        end
        % 进度更新是运行循环唯一的 UI 写入口；窗口关闭后立即返回 false。
        alive = gui_is_alive();
        if ~alive
            return;
        end
        fraction = max(0, min(1, fraction));
        try
            if isfield(app_data, 'h_progress') && ...
                    ~isempty(app_data.h_progress) && isvalid(app_data.h_progress)
                set(app_data.h_progress, 'Text', status_text);
            end
            if isfield(app_data, 'h_progress_percent') && ...
                    ~isempty(app_data.h_progress_percent) && ...
                    isvalid(app_data.h_progress_percent)
                set(app_data.h_progress_percent, 'Text', sprintf('%.1f%%', 100 * fraction));
            end
            if isfield(app_data, 'h_progress_dialog') && ...
                    ~isempty(app_data.h_progress_dialog) && ...
                    isvalid(app_data.h_progress_dialog)
                if app_data.h_progress_dialog.CancelRequested
                    app_data.sim_running = false;
                    set(fig, 'UserData', app_data);
                    app_data.h_progress_dialog.Message = '正在停止并汇总已完成步骤...';
                else
                    app_data.h_progress_dialog.Value = fraction;
                    app_data.h_progress_dialog.Message = status_text;
                end
            end
            if force_draw
                drawnow;
            else
                drawnow limitrate;
            end
        catch
            alive = false;
            return;
        end
        alive = gui_is_alive();
    end

    function requested = stop_requested()
        requested = false;
        if ~gui_is_alive()
            return;
        end
        current_app = get(fig, 'UserData');
        requested = isfield(current_app, 'sim_running') && ~current_app.sim_running;
    end

    function count = sensor_detection_count(sensor_meas)
        count = 0;
        if isempty(sensor_meas)
            return;
        end
        for sensor_index = 1:numel(sensor_meas)
            if isfield(sensor_meas(sensor_index), 'n_detections') && ...
                    isfinite(sensor_meas(sensor_index).n_detections)
                count = count + sensor_meas(sensor_index).n_detections;
            end
        end
    end

    function enabled = step_log_enabled(app_data)
        enabled = false;
        if isfield(app_data, 'h_step_log') && ...
                ~isempty(app_data.h_step_log) && isvalid(app_data.h_step_log)
            enabled = get(app_data.h_step_log, 'Value');
        end
    end

    function cb_stop_simulation(~, ~)
        % CB_STOP_SIMULATION 请求停止仿真并停止本主控的回放。
        % 输入事件参数不使用，输出无，单位不适用；窗口无效时直接返回。
        % 默认先写入停止标志再释放timer，避免旧app副本恢复已清空的timer引用；
        % 仿真由原主循环检查标志退出，不在本回调中断其他分系统函数。
        if ~gui_is_alive()
            return;
        end
        app = get(fig, 'UserData');
        app.sim_running = false;
        set(fig, 'UserData', app);
        % 停止回放timer
        cb_playback_stop_timer();
    end

    function finish_stopped_run(app_data)
        % 停止时不处理不完整结果，也不初始化动画或评估窗口。
        close_run_progress_dialog(app_data);
        app_data.sim_running = false;
        if isfield(app_data, 'close_requested') && app_data.close_requested
            cb_playback_stop_timer();
            if gui_is_alive()
                delete(fig);
            end
            return;
        end
        if gui_is_alive()
            set(app_data.h_run_btn, 'Enable', 'on');
            set(app_data.h_scene_only_btn, 'Enable', 'on');
            set(app_data.h_stop_btn, 'Enable', 'off');
            set(app_data.h_progress, 'Text', '仿真已停止，未生成不完整结果');
            set(fig, 'UserData', app_data);
        end
    end

    function cb_clear_plot(~, ~)
        % CB_CLEAR_PLOT 清除两幅图、实时列表及显示缓存，停止回放。
        % 输入事件参数不使用；输出无，图形位置m、时间s不参与此操作。
        % 默认清空当前列表并禁用回放，保留已有results供独立评估窗口查看。
        % 约束：由有效主控按钮调用，不修改仿真、融合、识别和威胁算法状态。
        app = get(fig, 'UserData');
        update_fusion_track_tables(app, [], [], [], struct());
        % 停止回放
        cb_playback_stop_timer();
        app = get(fig, 'UserData');
        app.anim_data = [];
        app.live_view = [];
        app.live_metrics = live_metrics_init();
        if isappdata(fig, 'track_anim_data')
            rmappdata(fig, 'track_anim_data');
        end
        app.playback_frame = 1;
        app.playback_playing = false;
        % 禁用回放控件
    set(app.h_pb_play, 'Enable', 'off', 'Text', '▶');
        set(app.h_pb_reset, 'Enable', 'off');
        set(app.h_pb_speed, 'Enable', 'off');
        set(app.h_pb_skip, 'Enable', 'off');
        set(app.h_pb_slider, 'Enable', 'off');

        cla(app.h_axes3d);
        grid(app.h_axes3d, 'on');
        title(app.h_axes3d, '等待运行仿真...', 'FontSize', 12);
        xlabel(app.h_axes3d, '东向 E (m)');
        ylabel(app.h_axes3d, '北向 N (m)');
        zlabel(app.h_axes3d, '高度 U (m)');
        cla(app.h_axes2d);
        grid(app.h_axes2d, 'on');
        title(app.h_axes2d, '等待运行仿真...', 'FontSize', 12);
        xlabel(app.h_axes2d, '东向 E (m)');
        ylabel(app.h_axes2d, '北向 N (m)');
    set(app.h_progress, 'Text', '图形已清除.');
        set(fig, 'UserData', app);
    end

    function cb_show_fusion_evaluation(~, ~)
        if ~gui_is_alive()
            return;
        end

        app = get(fig, 'UserData');
        if isempty(app.results) || ~isfield(app.results, 'pipeline_metrics') || ...
                isempty(app.results.pipeline_metrics)
            uialert(fig, ['当前没有完整融合链结果。请使用“运行仿真”完成一次完整流程；' ...
                '“仅生成场景”不会生成航迹融合、识别、威胁和内存分析。'], '暂无评估结果');
            return;
        end

        try
            app = show_fusion_evaluation(app, app.results);
            set(fig, 'UserData', app);
        catch me
            uialert(fig, sprintf('无法打开融合与评估结果窗口：%s', me.message), '打开评估失败');
        end
    end

    function cb_export_results(~, ~)
        app = get(fig, 'UserData');
        if isempty(app.results)
            errordlg('没有可导出的仿真结果! 请先运行仿真.', '导出错误');
            return;
        end

        % 让用户选择导出格式
        choice = questdlg('选择导出格式:', '导出仿真结果', ...
            'MAT (MATLAB)', 'JSON', '两者都要', 'MAT (MATLAB)');

        if isempty(choice)
            return;  % 用户取消
        end

        % 保存MAT格式
        if strcmp(choice, 'MAT (MATLAB)') || strcmp(choice, '两者都要')
            [filename, pathname] = uiputfile('*.mat', '保存仿真结果 (MAT)', 'sim_results.mat');
            if filename ~= 0
                sim_results = app.results; %#ok<NASGU>
                save(fullfile(pathname, filename), 'sim_results');
                set(app.h_progress, 'Text', ...
                    sprintf('MAT已保存: %s', filename));
            end
        end

        % 保存JSON格式
        if strcmp(choice, 'JSON') || strcmp(choice, '两者都要')
            [filename, pathname] = uiputfile('*.json', '保存仿真结果 (JSON)', 'sim_results.json');
            if filename ~= 0
                export_results_to_json(app.results, fullfile(pathname, filename));
                set(app.h_progress, 'Text', ...
                    sprintf('JSON已保存: %s', filename));
            end
        end
    end

    function cb_save_config(~, ~)
        % 将GUI所有配置信息保存到 .mat 文件
        app = get(fig, 'UserData');

        cfg = struct();
        cfg.save_time = datestr(now, 'yyyy-mm-dd HH:MM:SS');

        % 仿真参数
        cfg.sim_time  = get(app.h_sim_time, 'Value');
        cfg.sim_dt    = get(app.h_sim_dt, 'Value');
        cfg.rng_seed  = get(app.h_rng_seed, 'Value');
        cfg.memory_profile = get(app.h_memory_profile, 'Value');
        cfg.live_display = get(app.h_live_display, 'Value');
        cfg.live_refresh_hz = get(app.h_live_refresh_hz, 'Value');
        cfg.live_history_steps = get(app.h_live_history_steps, 'Value');
        cfg.live_labels = get(app.h_live_labels, 'Value');
        cfg.show_radar_meas = get(app.h_show_radar_meas, 'Value');
        cfg.show_esm_meas = get(app.h_show_esm_meas, 'Value');
        cfg.radar_history_steps = get(app.h_radar_history_steps, 'Value');
        cfg.esm_history_steps = get(app.h_esm_history_steps, 'Value');
        cfg.platform_history_steps = get(app.h_platform_history_steps, 'Value');
        cfg.system_history_steps = get(app.h_system_history_steps, 'Value');
        cfg.show_platform_tracks = get(app.h_show_platform_tracks, 'Value');
        cfg.show_fused_tracks = get(app.h_show_fused_tracks, 'Value');

        % 本机参数
    cfg.own_lat   = get(app.h_own_lat, 'Value');
    cfg.own_lon   = get(app.h_own_lon, 'Value');
    cfg.own_alt   = get(app.h_own_alt, 'Value');
    cfg.own_vn    = get(app.h_own_vn, 'Value');
    cfg.own_ve    = get(app.h_own_ve, 'Value');
    cfg.own_vd    = get(app.h_own_vd, 'Value');
        cfg.own_motion_idx = get(app.h_own_motion, 'Value');
    cfg.own_omega = get(app.h_own_omega, 'Value');
    cfg.own_an    = get(app.h_own_an, 'Value');
    cfg.own_ae    = get(app.h_own_ae, 'Value');
    cfg.own_ad    = get(app.h_own_ad, 'Value');

        % 传感器勾选
        cfg.sensor_enabled = zeros(1, 6);
        for si = 1:6
            cfg.sensor_enabled(si) = get(app.h_sensor_chk(si), 'Value');
        end

        % 传感器自定义参数
        cfg.sensor_custom_params = app.sensor_custom_params;

        % 地面雷达站配置
        cfg.ground_radars = app.ground_radars;
        % 目标列表 (保存目标的关键参数)
        cfg.n_targets = length(app.targets);
        cfg.targets = struct();
        for ti = 1:length(app.targets)
            t = app.targets(ti);
            cfg.targets(ti).id          = t.id;
            cfg.targets(ti).type_code   = t.type_code;
            cfg.targets(ti).affiliation = t.affiliation;
            cfg.targets(ti).model_name  = t.model_name;
            cfg.targets(ti).pos_lla     = t.pos_lla;
            cfg.targets(ti).vel_ned     = t.vel_ned;
            cfg.targets(ti).rcs         = t.rcs;
            cfg.targets(ti).motion_model = t.motion_model;
            cfg.targets(ti).omega       = t.omega;
            cfg.targets(ti).acc_ned     = t.acc_ned;
            cfg.targets(ti).has_iff     = t.has_iff;
            cfg.targets(ti).has_adsb    = t.has_adsb;
            cfg.targets(ti).is_emitter  = t.is_emitter;
            if isfield(t, 'relative_path') && isstruct(t.relative_path)
                cfg.targets(ti).relative_path = t.relative_path;
            end
        end

        % 选择导出格式
        choice = questdlg('选择导出格式:', '保存配置', ...
            'MAT (MATLAB)', 'JSON', '两者都要', 'MAT (MATLAB)');

        if isempty(choice)
            return;
        end

        % 保存MAT格式
        if strcmp(choice, 'MAT (MATLAB)') || strcmp(choice, '两者都要')
            default_name = sprintf('sim_config_%s.mat', datestr(now, 'yyyymmdd_HHMMSS'));
            [filename, pathname] = uiputfile('*.mat', '保存仿真配置 (MAT)', default_name);
            if filename ~= 0
                gui_config = cfg; %#ok<NASGU>
                save(fullfile(pathname, filename), 'gui_config');
                set(app.h_progress, 'Text', ...
                    sprintf('MAT配置已保存: %s', filename));
            end
        end

        % 保存JSON格式
        if strcmp(choice, 'JSON') || strcmp(choice, '两者都要')
            default_name = sprintf('sim_config_%s.json', datestr(now, 'yyyymmdd_HHMMSS'));
            [filename, pathname] = uiputfile('*.json', '保存仿真配置 (JSON)', default_name);
            if filename ~= 0
                export_config_to_json(cfg, fullfile(pathname, filename));
                set(app.h_progress, 'Text', ...
                    sprintf('JSON配置已保存: %s', filename));
            end
        end
    end

    function cb_load_config(~, ~)
        % 从 .mat 文件加载GUI配置
        app = get(fig, 'UserData');

        [filename, pathname] = uigetfile('*.mat', '加载仿真配置');
        if filename == 0
            return;
        end

        data = load(fullfile(pathname, filename));
        if ~isfield(data, 'gui_config')
            errordlg('所选文件不是有效的仿真配置文件!', '加载错误');
            return;
        end
        cfg = data.gui_config;

        % 小工具: 数值转字符串
        function s = to_str(v)
            if isstring(v) || ischar(v)
                s = v;
            elseif isnumeric(v)
                s = num2str(v);
            else
                s = '';
            end
        end

        % 恢复仿真参数
    if isfield(cfg, 'sim_time'), set(app.h_sim_time, 'Value', to_str(cfg.sim_time)); end
    if isfield(cfg, 'sim_dt'),   set(app.h_sim_dt, 'Value', to_str(cfg.sim_dt)); end
    if isfield(cfg, 'rng_seed'), set(app.h_rng_seed, 'Value', to_str(cfg.rng_seed)); end
    if isfield(cfg, 'memory_profile'), set(app.h_memory_profile, 'Value', logical(cfg.memory_profile)); end
    if isfield(cfg, 'live_display'), set(app.h_live_display, 'Value', logical(cfg.live_display)); end
    if isfield(cfg, 'live_refresh_hz'), set(app.h_live_refresh_hz, 'Value', cfg.live_refresh_hz); end
    if isfield(cfg, 'live_history_steps'), set(app.h_live_history_steps, 'Value', cfg.live_history_steps); end
    if isfield(cfg, 'live_labels'), set(app.h_live_labels, 'Value', logical(cfg.live_labels)); end
    if isfield(cfg, 'show_radar_meas'), set(app.h_show_radar_meas, 'Value', logical(cfg.show_radar_meas)); end
    if isfield(cfg, 'show_esm_meas'), set(app.h_show_esm_meas, 'Value', logical(cfg.show_esm_meas)); end
    if isfield(cfg, 'radar_history_steps'), set(app.h_radar_history_steps, 'Value', cfg.radar_history_steps); end
    if isfield(cfg, 'esm_history_steps'), set(app.h_esm_history_steps, 'Value', cfg.esm_history_steps); end
    if isfield(cfg, 'platform_history_steps'), set(app.h_platform_history_steps, 'Value', cfg.platform_history_steps); end
    if isfield(cfg, 'system_history_steps'), set(app.h_system_history_steps, 'Value', cfg.system_history_steps); end
    if isfield(cfg, 'show_platform_tracks'), set(app.h_show_platform_tracks, 'Value', logical(cfg.show_platform_tracks)); end
    if isfield(cfg, 'show_fused_tracks'), set(app.h_show_fused_tracks, 'Value', logical(cfg.show_fused_tracks)); end

        % 恢复本机参数
    if isfield(cfg, 'own_lat'),  set(app.h_own_lat, 'Value', to_str(cfg.own_lat)); end
    if isfield(cfg, 'own_lon'),  set(app.h_own_lon, 'Value', to_str(cfg.own_lon)); end
    if isfield(cfg, 'own_alt'),  set(app.h_own_alt, 'Value', to_str(cfg.own_alt)); end
    if isfield(cfg, 'own_vn'),   set(app.h_own_vn, 'Value', to_str(cfg.own_vn)); end
    if isfield(cfg, 'own_ve'),   set(app.h_own_ve, 'Value', to_str(cfg.own_ve)); end
    if isfield(cfg, 'own_vd'),   set(app.h_own_vd, 'Value', to_str(cfg.own_vd)); end
        if isfield(cfg, 'own_motion_idx'), set(app.h_own_motion, 'Value', cfg.own_motion_idx); end
    if isfield(cfg, 'own_omega'), set(app.h_own_omega, 'Value', to_str(cfg.own_omega)); end
    if isfield(cfg, 'own_an'), set(app.h_own_an, 'Value', to_str(cfg.own_an)); end
    if isfield(cfg, 'own_ae'), set(app.h_own_ae, 'Value', to_str(cfg.own_ae)); end
    if isfield(cfg, 'own_ad'), set(app.h_own_ad, 'Value', to_str(cfg.own_ad)); end

        % 恢复传感器勾选
        if isfield(cfg, 'sensor_enabled')
            for si = 1:min(6, length(cfg.sensor_enabled))
                set(app.h_sensor_chk(si), 'Value', cfg.sensor_enabled(si));
            end
        end

        % 恢复传感器自定义参数
        if isfield(cfg, 'sensor_custom_params')
            app.sensor_custom_params = cfg.sensor_custom_params;
        end

        % 恢复地面雷达站配置
        if isfield(cfg, 'ground_radars') && ~isempty(cfg.ground_radars)
            app.ground_radars = cfg.ground_radars;
        end
        % 目标数量（兼容旧配置）
        n_targets = 0;
        if isfield(cfg, 'n_targets') && ~isempty(cfg.n_targets)
            n_targets = cfg.n_targets;
        elseif isfield(cfg, 'targets')
            n_targets = length(cfg.targets);
        end

        % 恢复目标列表
        if isfield(cfg, 'targets') && n_targets > 0
            app.targets = [];
            for ti = 1:n_targets
                ct = cfg.targets(ti);
                opts = struct();
                opts.type_name  = ct.model_name;
                opts.has_iff    = ct.has_iff;
                opts.has_adsb   = ct.has_adsb;
                opts.is_emitter = ct.is_emitter;
                opts.omega      = ct.omega;
                if isfield(ct, 'acc_ned')
                    opts.acc_ned = ct.acc_ned;
                end
                tgt = create_target(ct.id, ct.type_code, ct.affiliation, ...
                    ct.pos_lla, ct.vel_ned, ct.rcs, ct.motion_model, [], opts);
                if isfield(ct, 'relative_path') && isstruct(ct.relative_path)
                    tgt.relative_path = ct.relative_path;
                end
                if isempty(app.targets)
                    app.targets = tgt;
                else
                    app.targets(end+1) = tgt;
                end
            end
            app.target_count = n_targets;
            update_target_listbox(app);
        end

        set(fig, 'UserData', app);

        % 设置列表默认选中并刷新编辑区
        if n_targets > 0
            set(app.h_target_list, 'Value', 1);
            cb_target_select([], []);
        end

        save_info = '';
        if isfield(cfg, 'save_time')
            save_info = sprintf(' (保存于 %s)', cfg.save_time);
        end
    set(app.h_progress, 'Text', ...
        sprintf('配置已加载: %s%s, %d个目标', filename, save_info, n_targets));
    end

    % =====================================================================
    % 回放控制回调
    % =====================================================================

    function cb_playback_play(~, ~)
        % CB_PLAYBACK_PLAY 切换已有结果的回放或暂停状态并管理本主控timer。
        % 输入：按钮事件参数不使用；输出：无，回放状态写入figure.UserData。
        % 单位：timer周期为s，速度倍率和步间隔为无量纲倍率/仿真帧数。
        % 默认：无动画时返回，末尾播放从首帧开始；暂停只停止本主控回放。
        % 生命周期：TimerFcn校验来源后更新，StopFcn防重入地删除timer；仅消费历史，
        % 不重新运行传感器、融合或评估。有效主控句柄是本回调的调用前提。
        % 播放/暂停切换
        if ~gui_is_alive()
            return;
        end
        app = get(fig, 'UserData');
        if isempty(app.anim_data)
            return;
        end

        if app.playback_playing
            % 暂停
            cb_playback_stop_timer();
        else
            % 播放
            cb_playback_stop_timer();
            app = get(fig, 'UserData');
            if app.playback_frame >= app.anim_data.n_steps
                app.playback_frame = 1;  % 到末尾自动重头
            end
            app.playback_playing = true;
            set(app.h_pb_play, 'Text', '⏸');
            set(fig, 'UserData', app);

            % timer间隔: 基准30fps, 速度倍率由skip_val*spd_val在tick回调中处理
            timer_period = round(max(0.02, 1/30), 3);

            % 启动timer
            t_obj = timer('ExecutionMode', 'fixedRate', ...
                'Period', timer_period, ...
                'BusyMode', 'drop', ...
                'TimerFcn', @cb_playback_tick, ...
                'StopFcn', @cb_delete_playback_timer, ...
                'Tag', 'playback_timer');
            app.playback_timer = t_obj;
            set(fig, 'UserData', app);
            start(t_obj);
        end
    end

    function cb_playback_tick(source_timer, ~)
        % CB_PLAYBACK_TICK 按回放速度和步间隔推进帧，更新两个独立绘图窗口。
        % 输入：source_timer为触发本帧的timer，事件参数不使用；输出无。
        % 单位：步间隔为仿真帧数，图形位置为m、帧时刻为s。
        % 默认：到最后一帧停止回放；未播放、主控关闭或来源不是当前timer时返回。
        % 异常：绘制期间主控关闭导致的句柄失效终止本回调；主控仍有效时
        % 原样抛出绘制错误。只消费已有历史，不执行新的融合或识别计算。
        % timer tick: 推进帧并绘制
        if ~gui_is_alive() || isempty(source_timer) || ~isvalid(source_timer)
            return;
        end
        try
        app = get(fig, 'UserData');
        if isempty(app.anim_data) || ~app.playback_playing || ...
                isempty(app.playback_timer) || ~isvalid(app.playback_timer) || ...
                app.playback_timer ~= source_timer
            return;
        end

        % 获取步间隔和速度
        skip_idx = get(app.h_pb_skip, 'Value');
        skip_val = app.playback_skip_vals(skip_idx);
        spd_idx  = get(app.h_pb_speed, 'Value');
        spd_val  = app.playback_speed_vals(spd_idx);

        % 每个tick推进 skip_val * spd_val 帧
        step_advance = max(1, round(skip_val * spd_val));
        new_frame = app.playback_frame + step_advance;

        new_frame = min(new_frame, app.anim_data.n_steps);
        reached_end = new_frame >= app.anim_data.n_steps;

        app.playback_frame = new_frame;
        set(app.h_pb_slider, 'Value', new_frame);
        set(fig, 'UserData', app);

    draw_anim_frame(app.anim_data, new_frame);
    if ~gui_is_alive()
        return;
    end
    update_fused_tracks_visuals(app.anim_data, new_frame);
    if ~gui_is_alive()
        return;
    end
    app = refresh_live_history_from_results(app, new_frame);
    if ~gui_is_alive()
        return;
    end

    % 更新传感器统计表
    app = update_sensor_stats_table(app, app.results, new_frame);
    set(fig, 'UserData', app);

        % 绘制结束再停机，禁止把停止前app副本写回并恢复旧timer。
        if reached_end
            cb_playback_stop_timer();
        end
        % 当前timer回调内不派发新回调，用户操作在本帧返回后正常处理。
        drawnow limitrate nocallbacks;
        catch playback_error
            % 图形属性监听器或绘制回调可能已关闭主控并销毁坐标轴。
            if gui_is_alive()
                rethrow(playback_error);
            end
        end
    end

    function cb_playback_reset(~, ~)
        % CB_PLAYBACK_RESET 停止当前回放并恢复首帧图形、列表与滑块。
        % 输入事件参数不使用，输出无；帧号无量纲，显示位置m、时刻s。
        % 无动画/窗口无效时返回；停止后重新读取主控状态，不写回旧timer句柄。
        % 约束：只读取已保存结果，窗口在绘制中关闭时终止后续UI写入。
        if ~gui_is_alive()
            return;
        end
        % 重置到第1帧
        app = get(fig, 'UserData');
        if isempty(app.anim_data)
            return;
        end
        cb_playback_stop_timer();
        app = get(fig, 'UserData');
        app.playback_playing = false;
        app.playback_frame = 1;
    set(app.h_pb_play, 'Text', '▶');
        set(app.h_pb_slider, 'Value', 1);
        set(fig, 'UserData', app);
    draw_anim_frame(app.anim_data, 1);
    if ~gui_is_alive(), return; end
    update_fused_tracks_visuals(app.anim_data, 1);
    if ~gui_is_alive(), return; end
    app = refresh_live_history_from_results(app, 1);
    if ~gui_is_alive(), return; end
    set(fig, 'UserData', app);
    end

    function cb_playback_speed(~, ~)
        % 速度改变 (无需额外操作, tick回调中实时读取)
    end

    function cb_playback_slider(src, ~)
        % 滑块拖动
        app = get(fig, 'UserData');
        if isempty(app.anim_data)
            return;
        end
        val = round(get(src, 'Value'));
        if val < 1, val = 1; end
        if val > app.anim_data.n_steps, val = app.anim_data.n_steps; end
        app.playback_frame = val;
        set(fig, 'UserData', app);
    draw_anim_frame(app.anim_data, val);
    update_fused_tracks_visuals(app.anim_data, val);
    app = refresh_live_history_from_results(app, val);

    % 更新传感器统计表
    app = update_sensor_stats_table(app, app.results, val);
    set(fig, 'UserData', app);

    end

    function cb_playback_stop_timer()
        % CB_PLAYBACK_STOP_TIMER 停止主控拥有的回放timer并解除其状态引用。
        % 输入/输出：无；单位不适用。先同步清空timer引用和播放标志，再停止timer。
        % 运行中由StopFcn删除，已停止的timer由同一防重入释放函数处理。
        % 异常/边界：只清理本主控的timer，不按公共Tag删除其他GUI的定时器；
        % 主控已失效时直接返回，重复停止或timer已销毁时不重复释放。
        if ~gui_is_alive()
            return;
        end
        app = get(fig, 'UserData');
        playback_timer = app.playback_timer;
        app.playback_timer = [];
        app.playback_playing = false;
        if isvalid(app.h_pb_play)
            set(app.h_pb_play, 'Text', '▶');
        end
        set(fig, 'UserData', app);
        if ~isempty(playback_timer)
            if isvalid(playback_timer)
                if strcmp(playback_timer.Running, 'on')
                    stop(playback_timer);
                else
                    cb_delete_playback_timer(playback_timer, []);
                end
            end
        end
    end

    function cb_delete_playback_timer(playback_timer, ~)
        % CB_DELETE_PLAYBACK_TIMER 在回放timer停止后释放其资源。
        % 输入：playback_timer为StopFcn提供的timer句柄；事件参数不使用。
        % 输出：无；单位不适用。先清空StopFcn再删除，防止R2022的DeletionStopFcn
        % 在对象仍有效时再次进入本回调，引发递归删除及timercb失效句柄报错。
        % 约束：不访问主控或坐标轴，允许主控已关闭；只处理传入的有效timer。
        if ~isempty(playback_timer) && isvalid(playback_timer)
            playback_timer.StopFcn = '';
            delete(playback_timer);
        end
    end

    function cb_toggle_track_visibility(~, ~)
        % 图例点击在 R2022 UIAxes 下不稳定，点迹图层由明确的复选框控制。
        if ~gui_is_alive()
            return;
        end
        app = get(fig, 'UserData');
        anim_data = [];
        if isappdata(fig, 'track_anim_data')
            anim_data = getappdata(fig, 'track_anim_data');
        elseif isfield(app, 'anim_data')
            anim_data = app.anim_data;
        end
        if ~isempty(anim_data)
            layer_visibility = struct( ...
                'platform', ui_checkbox_value(app, 'h_show_platform_tracks', true), ...
                'system', ui_checkbox_value(app, 'h_show_fused_tracks', true));
            set_track_layer_visibility(anim_data, layer_visibility);
        end
        app = apply_live_view_visibility(app);
        set(fig, 'UserData', app);
        drawnow limitrate;
    end

    function value = ui_checkbox_value(app_data, field_name, default_value)
        value = default_value;
        if isfield(app_data, field_name) && ~isempty(app_data.(field_name)) && ...
                isvalid(app_data.(field_name))
            value = get(app_data.(field_name), 'Value');
        end
    end

    % =====================================================================
    % 传感器参数配置弹窗
    % =====================================================================

    function cb_open_sensor_config(sensor_idx)
        % 打开指定传感器的参数配置弹窗
        app = get(fig, 'UserData');
        sname  = app.sensor_names{sensor_idx};
        slabel = app.sensor_labels{sensor_idx};

        % 获取当前传感器参数
        if isfield(app.sensor_custom_params, sname)
            cur_params = app.sensor_custom_params.(sname);
        else
            cur_params = sensor_params().(sname);
        end

        % 根据传感器类型定义可编辑参数列表: {字段名, 中文标签, 单位}
        switch sname
            case 'radar'
                param_defs = {
                    'ref_range',        '基准探测距离',  'm';
                    'max_range',        '探测距离上限',  'm';
                    'range_resolution', '距离分辨率',    'm';
                    'az_halfwidth_deg', '前方半张角',    'deg';
                    'pd',               '检测概率',      '';
                    'sigma_range',      '距离噪声σ',    'm';
                    'sigma_az',         '方位角噪声σ', 'deg';
                    'sigma_el',         '俯仰角噪声σ', 'deg';
                    'sigma_rdot',       '速度噪声σ',    'm/s';
                    'data_rate',        '数据更新率',    'Hz';
                };
            case 'eoir'
                param_defs = {
                    'max_range_clear','晴天最大距离',  'm';
                    'max_range_haze', '薄雾最大距离',  'm';
                    'max_range_rain', '小雨最大距离',  'm';
                    'pd',             '检测概率',      '';
                    'sigma_az',       '方位角噪声σ', 'deg';
                    'sigma_el',       '俯仰角噪声σ', 'deg';
                    'data_rate',      '帧率',          'Hz';
                };
            case 'esm'
                param_defs = {
                    'max_range',    '最大截获距离',  'm';
                    'sigma_az',     '方位角噪声σ', 'deg';
                    'poi',          '截获概率',      '';
                    'data_rate',    '数据率',        'Hz';
                    'conf_known',   '已知可信度',    '';
                    'conf_unknown', '未知可信度',    '';
                };
            case 'iff'
                param_defs = {
                    'max_range',     '作用距离',      'm';
                    'response_prob', '上报概率',      '';
                    'sigma_pos',     '位置噪声σ',    'm';
                    'sigma_alt',     '高度噪声σ',    'm';
                    'data_rate',     '更新率',        'Hz';
                };
            case 'adsb'
                param_defs = {
                    'max_range',  '最大接收距离',  'm';
                    'sigma_pos',  '位置噪声σ',    'm';
                    'sigma_vel',  '速度噪声σ',    'm/s';
                    'sigma_alt',  '高度噪声σ',    'm';
                    'data_rate',  '更新率',        'Hz';
                };
            case 'tcas'
                param_defs = {
                    'max_range',     '最大监视距离', 'm';
                    'sigma_range',   '距离噪声σ',   'm';
                    'sigma_alt',     '高度噪声σ',   'm';
                    'sigma_bearing', '方位噪声σ',   'deg';
                    'ta_threshold',  'TA门限',       's';
                    'ra_threshold',  'RA门限',       's';
                };
            otherwise
                param_defs = {};
        end

        if isempty(param_defs)
            msgbox(sprintf('传感器 %s 暂无可配置参数', slabel), '提示');
            return;
        end

        n_params = size(param_defs, 1);
        dlg_h = 80 + n_params * 34 + 50;
        dlg_w = 400;

        dlg = uifigure('Name', sprintf('配置 %s 参数', slabel), ...
            'Position', [300, 200, dlg_w, dlg_h], ...
            'Resize', 'off', 'WindowStyle', 'modal');
        dlg_grid = uigridlayout(dlg, [n_params + 2, 3]);
        dlg_grid.ColumnWidth = {160, 140, 60};
        dlg_grid.RowHeight = [repmat({30}, 1, n_params), {10}, {36}];
        dlg_grid.Padding = [12 12 12 12];
        dlg_grid.RowSpacing = 4;

        % 创建字段编辑框
        h_edits = gobjects(n_params, 1);
        for pdi = 1:n_params
            fname  = param_defs{pdi, 1};
            flabel = param_defs{pdi, 2};
            funit  = param_defs{pdi, 3};

            lbl = uilabel(dlg_grid, 'Text', sprintf('%s:', flabel), ...
                'HorizontalAlignment', 'right');
            lbl.Layout.Row = pdi; lbl.Layout.Column = 1;

            cur_val = '';
            if isfield(cur_params, fname)
                v = cur_params.(fname);
                if isnumeric(v) && isscalar(v)
                    cur_val = num2str(v);
                end
            end
            ef = uieditfield(dlg_grid, 'text', 'Value', cur_val);
            ef.Layout.Row = pdi; ef.Layout.Column = 2;
            h_edits(pdi) = ef;

            if ~isempty(funit)
                uilabel(dlg_grid, 'Text', funit, 'HorizontalAlignment', 'left');
            else
                uilabel(dlg_grid, 'Text', '');
            end
            dlg_grid.Children(end).Layout.Row = pdi;
            dlg_grid.Children(end).Layout.Column = 3;
        end

        % 确认按钮
        ok_btn = uibutton(dlg_grid, 'Text', '✔ 确认', ...
            'BackgroundColor', [0.2, 0.7, 0.3], 'FontColor', 'white', ...
            'ButtonPushedFcn', @(~,~) do_save_sensor_params());
        ok_btn.Layout.Row = n_params + 2; ok_btn.Layout.Column = [1 3];

        waitfor(dlg);

        function do_save_sensor_params()
            app2 = get(fig, 'UserData');
            new_p = app2.sensor_custom_params.(sname);
            valid = true;
            for pi2 = 1:n_params
                fname2 = param_defs{pi2, 1};
                raw = get(h_edits(pi2), 'Value');
                v = str2double(raw);
                if isnan(v)
                    uialert(dlg, sprintf('"%s" 输入无效，请填入数字', param_defs{pi2,2}), '输入错误');
                    valid = false;
                    break;
                end
                new_p.(fname2) = v;
            end
            if valid
                app2.sensor_custom_params.(sname) = new_p;
                set(fig, 'UserData', app2);
                set(app2.h_progress, 'Text', sprintf('%s 参数已更新', slabel));
                close(dlg);
            end
        end
    end

    % =====================================================================
    % 地面雷达站配置弹窗
    % =====================================================================

    function cb_open_ground_radar_config(~, ~)
        % 打开地面雷达站配置弹窗
        app = get(fig, 'UserData');

        dlg = uifigure('Name', '地面雷达站配置', ...
            'Position', [250, 150, 560, 420], 'Resize', 'off', 'WindowStyle', 'modal');
        dlg_grid = uigridlayout(dlg, [3, 1]);
        dlg_grid.RowHeight = {'1x', 120, 40};
        dlg_grid.ColumnWidth = {'1x'};
        dlg_grid.Padding = [10 10 10 10];
        dlg_grid.RowSpacing = 8;

        % 上方: 雷达站列表
        tbl = uitable(dlg_grid, 'RowName', {}, ...
            'ColumnName', {'ID', '纬度(°)', '经度(°)', '高度(m)', '最大距离(km)'}, ...
            'ColumnEditable', [false, true, true, true, true], ...
            'ColumnWidth', {40, 90, 90, 80, 110});
        tbl.Layout.Row = 1; tbl.Layout.Column = 1;

        % 填充现有雷达站数据
        function refresh_table()
            gr2 = app.ground_radars;
            if isempty(gr2)
                tbl.Data = {};
                return;
            end
            td = cell(length(gr2), 5);
            for gi = 1:length(gr2)
                td{gi, 1} = gr2(gi).id;
                td{gi, 2} = gr2(gi).pos_lla(1);
                td{gi, 3} = gr2(gi).pos_lla(2);
                td{gi, 4} = gr2(gi).pos_lla(3);
                td{gi, 5} = gr2(gi).params.max_range / 1000;
            end
            tbl.Data = td;
        end
        refresh_table();

        % 监听表格编辑事件
        tbl.CellEditCallback = @(src, evt) on_table_edit(src, evt);
        function on_table_edit(src, evt)
            app2 = get(fig, 'UserData');
            ri = evt.Indices(1);
            ci = evt.Indices(2);
            new_val = evt.NewData;
            if ~isnumeric(new_val) || isnan(new_val)
                src.Data{ri, ci} = evt.PreviousData;
                return;
            end
            switch ci
                case 2; app2.ground_radars(ri).pos_lla(1) = new_val;
                case 3; app2.ground_radars(ri).pos_lla(2) = new_val;
                case 4; app2.ground_radars(ri).pos_lla(3) = new_val;
                case 5; app2.ground_radars(ri).params.max_range = new_val * 1000;
            end
            set(fig, 'UserData', app2);
            app = app2;
        end

        % 中间: 新增输入行
        add_grid = uigridlayout(dlg_grid, [2, 6]);
        add_grid.Layout.Row = 2; add_grid.Layout.Column = 1;
        add_grid.RowHeight = {22, 30};
        add_grid.ColumnWidth = {80, 80, 80, 80, 90, '1x'};
        add_grid.Padding = [4 4 4 4];
        add_grid.RowSpacing = 4;
        lbl_lat2 = uilabel(add_grid, 'Text', '纬度(°)');
        lbl_lat2.Layout.Row = 1; lbl_lat2.Layout.Column = 1;
        lbl_lon2 = uilabel(add_grid, 'Text', '经度(°)');
        lbl_lon2.Layout.Row = 1; lbl_lon2.Layout.Column = 2;
        lbl_alt2 = uilabel(add_grid, 'Text', '高度(m)');
        lbl_alt2.Layout.Row = 1; lbl_alt2.Layout.Column = 3;
        lbl_rng2 = uilabel(add_grid, 'Text', '最大距离(km)');
        lbl_rng2.Layout.Row = 1; lbl_rng2.Layout.Column = 4;
        h_lat = uieditfield(add_grid, 'text', 'Value', '39.0');
        h_lat.Layout.Row = 2; h_lat.Layout.Column = 1;
        h_lon = uieditfield(add_grid, 'text', 'Value', '116.0');
        h_lon.Layout.Row = 2; h_lon.Layout.Column = 2;
        h_alt = uieditfield(add_grid, 'text', 'Value', '50');
        h_alt.Layout.Row = 2; h_alt.Layout.Column = 3;
        h_rng = uieditfield(add_grid, 'text', 'Value', '350');
        h_rng.Layout.Row = 2; h_rng.Layout.Column = 4;
        uibutton(add_grid, 'Text', '➕ 添加站', ...
            'ButtonPushedFcn', @(~,~) do_add_station());
        add_grid.Children(end).Layout.Row = 2; add_grid.Children(end).Layout.Column = 5;
        uibutton(add_grid, 'Text', '🗑 删除选中', ...
            'ButtonPushedFcn', @(~,~) do_remove_station());
        add_grid.Children(end).Layout.Row = 2; add_grid.Children(end).Layout.Column = 6;

        % 底部: 关闭按钮
        uibutton(dlg_grid, 'Text', '✔ 关闭', ...
            'BackgroundColor', [0.2, 0.7, 0.3], 'FontColor', 'white', ...
            'ButtonPushedFcn', @(~,~) close(dlg));
        dlg_grid.Children(end).Layout.Row = 3; dlg_grid.Children(end).Layout.Column = 1;

        function do_add_station()
            app2 = get(fig, 'UserData');
            new_lat = str2double(get(h_lat, 'Value'));
            new_lon = str2double(get(h_lon, 'Value'));
            new_alt = str2double(get(h_alt, 'Value'));
            new_rng = str2double(get(h_rng, 'Value'));
            if any(isnan([new_lat, new_lon, new_alt, new_rng]))
                uialert(dlg, '请填写有效的数值参数', '输入错误');
                return;
            end
            new_id = 1;
            if ~isempty(app2.ground_radars)
                new_id = max([app2.ground_radars.id]) + 1;
            end
            sensor_cfg2 = app2.sensor_custom_params;
            new_gr_params = sensor_cfg2.ground_radar;
            new_gr_params.max_range = new_rng * 1000;
            new_station = struct('id', new_id, ...
                'pos_lla', [new_lat, new_lon, new_alt], ...
                'params', new_gr_params);
            if isempty(app2.ground_radars)
                app2.ground_radars = new_station;
            else
                app2.ground_radars(end+1) = new_station;
            end
            set(fig, 'UserData', app2);
            app = app2;
            refresh_table();
            set(app2.h_progress, 'Text', sprintf('已添加地面雷达站 #%d (%.1f°N, %.1f°E)', new_id, new_lat, new_lon));
        end

        function do_remove_station()
            app2 = get(fig, 'UserData');
            sel_rows = tbl.Selection;
            if isempty(sel_rows) || isempty(app2.ground_radars)
                uialert(dlg, '请先在表格中点击选择要删除的行', '提示');
                return;
            end
            row = sel_rows(1);
            if row < 1 || row > length(app2.ground_radars)
                return;
            end
            del_id = app2.ground_radars(row).id;
            app2.ground_radars(row) = [];
            set(fig, 'UserData', app2);
            app = app2;
            refresh_table();
            set(app2.h_progress, 'Text', sprintf('已删除地面雷达站 #%d', del_id));
        end

        waitfor(dlg);
    end

    % =====================================================================
    % 辅助函数
    % =====================================================================

    function tgt = read_target_params(app_data, tgt_id)
        % 从GUI控件读取目标参数, 返回target struct
        model_idx  = get(app_data.h_tgt_model, 'Value');
        model_name = app_data.db_names{model_idx};
        type_idx   = get(app_data.h_tgt_type, 'Value');
        type_code  = app_data.type_codes(type_idx);
        affil_idx  = get(app_data.h_tgt_affil, 'Value');
        affiliation = app_data.affil_codes(affil_idx);

    lat_val = str2double(get(app_data.h_tgt_lat, 'Value'));
    lon_val = str2double(get(app_data.h_tgt_lon, 'Value'));
    alt_val = str2double(get(app_data.h_tgt_alt, 'Value'));
    vn_val  = str2double(get(app_data.h_tgt_vn, 'Value'));
    ve_val  = str2double(get(app_data.h_tgt_ve, 'Value'));
    vd_val  = str2double(get(app_data.h_tgt_vd, 'Value'));
    rcs_val = str2double(get(app_data.h_tgt_rcs, 'Value'));

        motion_idx = get(app_data.h_tgt_motion, 'Value');
        motion_str = app_data.motion_models{motion_idx};

    omega_val = str2double(get(app_data.h_tgt_omega, 'Value'));
        if isnan(omega_val), omega_val = 0; end

        % 加速度 (CA模型)
    an_val = str2double(get(app_data.h_tgt_an, 'Value'));
    ae_val = str2double(get(app_data.h_tgt_ae, 'Value'));
    ad_val = str2double(get(app_data.h_tgt_ad, 'Value'));
        if isnan(an_val), an_val = 0; end
        if isnan(ae_val), ae_val = 0; end
        if isnan(ad_val), ad_val = 0; end

        has_iff_val    = get(app_data.h_tgt_iff, 'Value');
        has_adsb_val   = get(app_data.h_tgt_adsb, 'Value');
        is_emitter_val = get(app_data.h_tgt_emitter, 'Value');

        opts = struct();
        opts.type_name  = model_name;
        db_entry = app_data.target_db(model_idx);
        opts.military = db_entry.military;
        opts.interClass = db_entry.interClass;
        opts.has_iff    = logical(has_iff_val);
        opts.has_adsb   = logical(has_adsb_val);
        opts.is_emitter = logical(is_emitter_val);
        opts.omega      = omega_val;
        opts.acc_ned    = [an_val, ae_val, ad_val];

        pos_lla = [lat_val, lon_val, alt_val];
        vel_ned = [vn_val, ve_val, vd_val];

        tgt = create_target(tgt_id, type_code, affiliation, ...
            pos_lla, vel_ned, rcs_val, motion_str, [], opts);
    end

    function update_target_listbox(app_data)
        % 更新目标列表显示
        items = {};
        for ti = 1:length(app_data.targets)
            t = app_data.targets(ti);
            affil_str = {'未知','敌方','我方','友方'};
            a_str = affil_str{t.affiliation + 1};
            type_catalog = target_type_catalog();
            type_idx = find([type_catalog.code] == t.type_code, 1);
            if isempty(type_idx)
                type_name = '未知';
            else
                type_name = type_catalog(type_idx).name_cn;
            end
            model_name = char(string(t.model_name));
            if isempty(model_name)
                model_name = '未设置';
            end
            items{end+1} = sprintf('[%d] %s | 型号:%s | %s | Alt=%.0fm', ...
                t.id, type_name, model_name, a_str, t.pos_lla(3)); %#ok<AGROW>
        end

        % 更新列表项
        app_data.h_target_list.Items = items;
        app_data.h_target_list.ItemsData = 1:length(items);

        % 确保Value有效: 如果当前Value无效或为空，重置为空数组
        current_val = app_data.h_target_list.Value;
        if isempty(items)
            app_data.h_target_list.Value = {};
        elseif isempty(current_val) || (isnumeric(current_val) && (~isscalar(current_val) || current_val < 1 || current_val > length(items)))
            app_data.h_target_list.Value = 1;
        end
    end

    function app_data = update_sensor_stats_table(app_data, results, frame_idx)
        % 更新传感器统计表
        if isempty(app_data) || ~isfield(app_data, 'h_sensor_table') || isempty(app_data.h_sensor_table)
            return;
        end
        if ~isvalid(app_data.h_sensor_table)
            return;
        end

        sensor_names = app_data.sensor_names;
        sensor_labels = app_data.sensor_labels;
        if ~isempty(results) && isfield(results, 'sim_config') && isfield(results.sim_config, 'ground_radars') && ~isempty(results.sim_config.ground_radars)
            sensor_names = [sensor_names, {'ground_radar'}];
            sensor_labels = [sensor_labels, {'地面雷达'}];
        end
        n_sensors = length(sensor_names);
        total_counts = zeros(1, n_sensors);
        frame_counts = zeros(1, n_sensors);

        enabled = false(1, n_sensors);
        if ~isempty(results) && isfield(results, 'ownship') && isfield(results.ownship, 'sensors')
            for jj = 1:n_sensors
                if strcmp(sensor_names{jj}, 'ground_radar')
                    enabled(jj) = true;
                else
                    enabled(jj) = ismember(sensor_names{jj}, results.ownship.sensors);
                end
            end
        elseif isfield(app_data, 'h_sensor_chk') && ~isempty(app_data.h_sensor_chk)
            for jj = 1:n_sensors
                if strcmp(sensor_names{jj}, 'ground_radar')
                    enabled(jj) = true;
                else
                    enabled(jj) = logical(get(app_data.h_sensor_chk(jj), 'Value'));
                end
            end
        end

        if ~isempty(results) && isfield(results, 'sensor_meas_history')
            meas_hist = results.sensor_meas_history;
            for kk = 1:length(meas_hist)
                meas = meas_hist{kk};
                if isempty(meas)
                    continue;
                end
                for mm = 1:length(meas)
                    idx = find(strcmp(sensor_names, meas(mm).sensor_type), 1);
                    if ~isempty(idx)
                        total_counts(idx) = total_counts(idx) + meas(mm).n_detections;
                        if nargin >= 3 && ~isempty(frame_idx) && kk == frame_idx
                            frame_counts(idx) = frame_counts(idx) + meas(mm).n_detections;
                        end
                    end
                end
            end
        end

        table_data = cell(n_sensors, 4);
        for jj = 1:n_sensors
            table_data{jj, 1} = sensor_labels{jj};
            if enabled(jj)
                table_data{jj, 2} = '是';
            else
                table_data{jj, 2} = '否';
            end
            table_data{jj, 3} = total_counts(jj);
            table_data{jj, 4} = frame_counts(jj);
        end

        app_data.h_sensor_table.Data = table_data;
    end

    function anim_data = init_fused_tracks_visuals(anim_data, results, sim_config)
        % 初始化融合航迹显示
        if isempty(results) || ~isfield(results, 'fusion_tracks_history') || isempty(results.fusion_tracks_history)
            return;
        end
        [fused_ids, fused_enu] = build_fused_tracks_enu(results, sim_config);
        if isempty(fused_ids)
            return;
        end

        n_fused = length(fused_ids);
        anim_data.fused_ids = fused_ids;
        anim_data.fused_enu = fused_enu;
        anim_data.fused_enu_2d = fused_enu;
        if isfield(anim_data, 'two_d_local_view') && anim_data.two_d_local_view
            for ii = 1:n_fused
                anim_data.fused_enu_2d{ii} = fused_enu{ii} - anim_data.own_enu;
            end
        end
        anim_data.h_fused_line3d = cell(n_fused, 1);
        anim_data.h_fused_head3d = cell(n_fused, 1);
        anim_data.h_fused_line2d = cell(n_fused, 1);
        anim_data.h_fused_head2d = cell(n_fused, 1);
        anim_data.h_fused_legend3d = plot3(anim_data.ax3d, NaN, NaN, NaN, '--', ...
            'Color', [0.7, 0.0, 0.8], 'LineWidth', 1.8, ...
            'HandleVisibility', 'off');
        anim_data.h_fused_legend2d = plot(anim_data.ax2d, NaN, NaN, '--', ...
            'Color', [0.7, 0.0, 0.8], 'LineWidth', 1.6, ...
            'HandleVisibility', 'off');

        for ii = 1:n_fused
            anim_data.h_fused_line3d{ii} = plot3(anim_data.ax3d, NaN, NaN, NaN, '--', ...
                'Color', [0.7, 0.0, 0.8], 'LineWidth', 1.8, 'HandleVisibility', 'off');
            anim_data.h_fused_head3d{ii} = plot3(anim_data.ax3d, NaN, NaN, NaN, 's', ...
                'MarkerSize', 7, 'MarkerFaceColor', [0.7, 0.0, 0.8], ...
                'MarkerEdgeColor', 'w', 'LineWidth', 1.2, 'HandleVisibility', 'off');

            anim_data.h_fused_line2d{ii} = plot(anim_data.ax2d, NaN, NaN, '--', ...
                'Color', [0.7, 0.0, 0.8], 'LineWidth', 1.6, 'HandleVisibility', 'off');
            anim_data.h_fused_head2d{ii} = plot(anim_data.ax2d, NaN, NaN, 's', ...
                'MarkerSize', 6, 'MarkerFaceColor', [0.7, 0.0, 0.8], ...
                'MarkerEdgeColor', 'w', 'LineWidth', 1.2, 'HandleVisibility', 'off');
        end
        % 平台融合已写入 platform_tracks_history；此前仅绘制体系级层，
        % 会导致平台融合的实际输出在GUI中不可见。
        anim_data = init_platform_tracks_visuals(anim_data, results, sim_config);
    end

    function anim_data = init_platform_tracks_visuals(anim_data, results, sim_config)
        % 初始化平台级融合航迹：橙色点划线，与紫色体系级航迹区分。
        if isempty(results) || ~isfield(results, 'platform_tracks_history') || ...
                isempty(results.platform_tracks_history)
            return;
        end
        [platform_ids, platform_enu] = build_platform_tracks_enu(results, sim_config);
        if isempty(platform_ids)
            return;
        end

        n_platform = length(platform_ids);
        platform_color = [0.95, 0.45, 0.05];
        anim_data.platform_ids = platform_ids;
        anim_data.platform_enu = platform_enu;
        anim_data.platform_enu_2d = platform_enu;
        if isfield(anim_data, 'two_d_local_view') && anim_data.two_d_local_view
            for ii = 1:n_platform
                anim_data.platform_enu_2d{ii} = platform_enu{ii} - anim_data.own_enu;
            end
        end
        anim_data.h_platform_line3d = cell(n_platform, 1);
        anim_data.h_platform_head3d = cell(n_platform, 1);
        anim_data.h_platform_line2d = cell(n_platform, 1);
        anim_data.h_platform_head2d = cell(n_platform, 1);
        anim_data.h_platform_legend3d = plot3(anim_data.ax3d, NaN, NaN, NaN, '-.', ...
            'Color', platform_color, 'LineWidth', 1.6, 'HandleVisibility', 'off');
        anim_data.h_platform_legend2d = plot(anim_data.ax2d, NaN, NaN, '-.', ...
            'Color', platform_color, 'LineWidth', 1.5, 'HandleVisibility', 'off');

        for ii = 1:n_platform
            anim_data.h_platform_line3d{ii} = plot3(anim_data.ax3d, NaN, NaN, NaN, '-.', ...
                'Color', platform_color, 'LineWidth', 1.6, 'HandleVisibility', 'off');
            anim_data.h_platform_head3d{ii} = plot3(anim_data.ax3d, NaN, NaN, NaN, 'd', ...
                'MarkerSize', 6, 'MarkerFaceColor', platform_color, ...
                'MarkerEdgeColor', 'w', 'LineWidth', 1.0, 'HandleVisibility', 'off');
            anim_data.h_platform_line2d{ii} = plot(anim_data.ax2d, NaN, NaN, '-.', ...
                'Color', platform_color, 'LineWidth', 1.5, 'HandleVisibility', 'off');
            anim_data.h_platform_head2d{ii} = plot(anim_data.ax2d, NaN, NaN, 'd', ...
                'MarkerSize', 5, 'MarkerFaceColor', platform_color, ...
                'MarkerEdgeColor', 'w', 'LineWidth', 1.0, 'HandleVisibility', 'off');
        end
    end

    function update_fused_tracks_visuals(anim_data, frame_idx)
        % 保持既有函数名，回放时同时更新平台级与体系级航迹。
        update_platform_tracks_visuals(anim_data, frame_idx);
        if isempty(anim_data) || ~isfield(anim_data, 'fused_enu')
            return;
        end
        n_fused = length(anim_data.fused_enu);
        idx = display_frame_indices(anim_data, frame_idx);
        for ii = 1:n_fused
            enu = anim_data.fused_enu{ii};
            if isempty(enu)
                continue;
            end
            set(anim_data.h_fused_line3d{ii}, ...
                'XData', enu(1, idx), 'YData', enu(2, idx), 'ZData', enu(3, idx));
            set(anim_data.h_fused_head3d{ii}, ...
                'XData', enu(1, frame_idx), 'YData', enu(2, frame_idx), 'ZData', enu(3, frame_idx));
            set(anim_data.h_fused_line2d{ii}, ...
                'XData', anim_data.fused_enu_2d{ii}(1, idx), ...
                'YData', anim_data.fused_enu_2d{ii}(2, idx));
            set(anim_data.h_fused_head2d{ii}, ...
                'XData', anim_data.fused_enu_2d{ii}(1, frame_idx), ...
                'YData', anim_data.fused_enu_2d{ii}(2, frame_idx));
            % 头部marker跟随主线的Visible状态
            vis = anim_data.h_fused_line2d{ii}.Visible;
            anim_data.h_fused_head2d{ii}.Visible = vis;
            anim_data.h_fused_head3d{ii}.Visible = anim_data.h_fused_line3d{ii}.Visible;
        end
    end

    function update_platform_tracks_visuals(anim_data, frame_idx)
        if isempty(anim_data) || ~isfield(anim_data, 'platform_enu')
            return;
        end
        idx = display_frame_indices(anim_data, frame_idx);
        for ii = 1:length(anim_data.platform_enu)
            enu = anim_data.platform_enu{ii};
            if isempty(enu)
                continue;
            end
            set(anim_data.h_platform_line3d{ii}, ...
                'XData', enu(1, idx), 'YData', enu(2, idx), 'ZData', enu(3, idx));
            set(anim_data.h_platform_head3d{ii}, ...
                'XData', enu(1, frame_idx), 'YData', enu(2, frame_idx), 'ZData', enu(3, frame_idx));
            set(anim_data.h_platform_line2d{ii}, ...
                'XData', anim_data.platform_enu_2d{ii}(1, idx), ...
                'YData', anim_data.platform_enu_2d{ii}(2, idx));
            set(anim_data.h_platform_head2d{ii}, ...
                'XData', anim_data.platform_enu_2d{ii}(1, frame_idx), ...
                'YData', anim_data.platform_enu_2d{ii}(2, frame_idx));
            vis = anim_data.h_platform_line2d{ii}.Visible;
            anim_data.h_platform_head2d{ii}.Visible = vis;
            anim_data.h_platform_head3d{ii}.Visible = anim_data.h_platform_line3d{ii}.Visible;
        end
    end

    function [fused_ids, fused_enu] = build_fused_tracks_enu(results, sim_config)
        fused_ids = [];
        fused_enu = {};
        if isempty(results) || ~isfield(results, 'fusion_tracks_history')
            return;
        end

        n_steps = length(results.fusion_tracks_history);
        if n_steps == 0
            return;
        end

        all_ids = [];
        for k = 1:n_steps
            tracks = published_fusion_tracks(results.fusion_tracks_history{k});
            if isempty(tracks)
                continue;
            end
            all_ids = [all_ids, [tracks.id]]; %#ok<AGROW>
        end
        fused_ids = unique(all_ids);
        if isempty(fused_ids)
            return;
        end

        ref_lla = sim_config.ref_lla;
        ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));

        fused_enu = cell(length(fused_ids), 1);
        for ii = 1:length(fused_ids)
            fused_enu{ii} = NaN(3, n_steps);
        end

        for k = 1:n_steps
            tracks = published_fusion_tracks(results.fusion_tracks_history{k});
            if isempty(tracks)
                continue;
            end
            for ii = 1:length(tracks)
                tidx = find(fused_ids == tracks(ii).id, 1);
                if isempty(tidx)
                    continue;
                end
                pos_ned = ecef_to_ned(tracks(ii).pos_ecef, ref_ecef, ref_lla);
                fused_enu{tidx}(:, k) = [pos_ned(2); pos_ned(1); -pos_ned(3)];
            end
        end
    end

    function [platform_ids, platform_enu] = build_platform_tracks_enu(results, sim_config)
        platform_ids = [];
        platform_enu = {};
        if isempty(results) || ~isfield(results, 'platform_tracks_history')
            return;
        end

        n_steps = length(results.platform_tracks_history);
        if n_steps == 0
            return;
        end
        all_ids = [];
        for k = 1:n_steps
            tracks = published_fusion_tracks(results.platform_tracks_history{k});
            if ~isempty(tracks)
                all_ids = [all_ids, [tracks.id]]; %#ok<AGROW>
            end
        end
        platform_ids = unique(all_ids);
        if isempty(platform_ids)
            return;
        end

        ref_lla = sim_config.ref_lla;
        ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
        platform_enu = cell(length(platform_ids), 1);
        for ii = 1:length(platform_ids)
            platform_enu{ii} = NaN(3, n_steps);
        end
        for k = 1:n_steps
            tracks = published_fusion_tracks(results.platform_tracks_history{k});
            for ii = 1:length(tracks)
                track_index = find(platform_ids == tracks(ii).id, 1);
                if isempty(track_index)
                    continue;
                end
                pos_ned = ecef_to_ned(tracks(ii).pos_ecef, ref_ecef, ref_lla);
                platform_enu{track_index}(:, k) = [pos_ned(2); pos_ned(1); -pos_ned(3)];
            end
        end
    end

    function tracks = published_fusion_tracks(tracks)
        % GUI仅显示已建立航迹，未确认航迹仍在融合内部保留以等待确认。
        if isempty(tracks) || ~isfield(tracks, 'status')
            tracks = [];
            return;
        end
        published_mask = ismember(string({tracks.status}), ...
            ["confirmed", "coasting"]);
        tracks = tracks(published_mask);
    end

    function idx = display_frame_indices(anim_data, frame_idx)
        max_history_steps = frame_idx;
        if isfield(anim_data, 'display_max_history_steps')
            max_history_steps = anim_data.display_max_history_steps;
        end
        max_points = 500;
        if isfield(anim_data, 'display_max_points')
            max_points = anim_data.display_max_points;
        end
        idx = select_display_indices(frame_idx, max_history_steps, max_points);
    end

    function app_data = show_fusion_evaluation(app_data, results)
        % SHOW_FUSION_EVALUATION 在独立、可最大化的非模态窗口展示完成结果。
        % 输入：主控struct、包含pipeline_metrics的结果；输出更新评估窗口句柄的struct。
        % 单位由各指标行标注，默认复用既有结果，缺少评估数据时不创建窗口。
        % 生命周期：重开先关闭旧评估窗口，主控关闭时清理；仅展示离线汇总，
        % 不重新运行算法或把结果嵌入两幅实时态势窗口。
        if isempty(results) || ~isfield(results, 'pipeline_metrics')
            return;
        end
        if isfield(app_data, 'h_eval_fig') && ~isempty(app_data.h_eval_fig) && isvalid(app_data.h_eval_fig)
            close(app_data.h_eval_fig);
        end

        eval_fig = uifigure('Name', '融合与评估结果', 'Position', [100, 90, 1000, 650], ...
            'Tag', 'fusion_evaluation_window', 'Resize', 'on', 'WindowStyle', 'normal');
        eval_grid = uigridlayout(eval_fig, [2, 1]);
        eval_grid.RowHeight = {46, '1x'};
        eval_grid.ColumnWidth = {'1x'};
        eval_grid.Padding = [10 10 10 10];

        metrics = results.pipeline_metrics;
        recognitionAccuracy = field_or(results, 'recognitionAccuracy_v2', []);
        summary_text = sprintf(['平台RMSE: %s m | 体系RMSE: %s m | ' ...
            '类型识别准确率: %s | 威胁输出: %d | 融合链均值: %s ms'], ...
            metric_text(metrics.platform_fusion.position_rmse_m, '%.1f'), ...
            metric_text(metrics.system_fusion.position_rmse_m, '%.1f'), ...
            metric_text(recognition_accuracy_pct(recognitionAccuracy, 'type'), '%.1f%%'), ...
            metrics.threat.evaluated_samples, ...
            metric_text(metrics.timing.total_s.mean_ms, '%.1f'));
        summary_label = uilabel(eval_grid, 'Text', summary_text, 'FontWeight', 'bold');
        summary_label.Layout.Row = 1;
        summary_label.Layout.Column = 1;

        tabs = uitabgroup(eval_grid);
        tabs.Layout.Row = 2;
        tabs.Layout.Column = 1;

        add_stage_tab(tabs, '平台内航迹融合', track_metric_rows( ...
            metrics.platform_fusion, metrics.timing.platform_s));
        add_stage_tab(tabs, '体系级融合', track_metric_rows( ...
            metrics.system_fusion, metrics.timing.system_s));
        add_stage_tab(tabs, '综合识别', identification_metric_rows( ...
            recognitionAccuracy, metrics.timing.identification_s));
        lastThreatStats = last_frame_threat_stats(field_or(results, 'fusion_threat_history', {}));
        add_stage_tab(tabs, '威胁评估', threat_metric_rows( ...
            lastThreatStats, metrics.timing.threat_s));
        if isfield(results, 'runtime_timing') && isstruct(results.runtime_timing)
            add_stage_tab(tabs, '耗时拆分', runtime_timing_rows( ...
                results.runtime_timing, metrics.timing));
        end
        if isfield(results, 'memory_profile') && isstruct(results.memory_profile)
            add_stage_tab(tabs, '内存诊断', memory_metric_rows(results.memory_profile));
        end
        if isfield(results, 'display_diagnostics') && isstruct(results.display_diagnostics)
            add_stage_tab(tabs, '显示诊断', display_metric_rows(results.display_diagnostics));
        end

        app_data.h_eval_fig = eval_fig;
    end

    function add_stage_tab(tab_group, title_text, rows)
        tab = uitab(tab_group, 'Title', title_text);
        grid = uigridlayout(tab, [1, 1]);
        grid.Padding = [10 10 10 10];
        table = uitable(grid, 'Data', rows, 'RowName', {}, ...
            'ColumnName', {'指标', '结果'}, 'ColumnWidth', {260, '1x'});
        table.Layout.Row = 1;
        table.Layout.Column = 1;
    end

    function rows = track_metric_rows(stage, timing)
        rows = { ...
            '真值目标数', stage.truth_targets; ...
            '已覆盖目标数', stage.targets_seen; ...
            '目标覆盖率', metric_text(stage.coverage_pct, '%.1f%%'); ...
            '输出航迹样本数', stage.track_samples; ...
            '有效匹配率', metric_text(stage.match_rate_pct, '%.1f%%'); ...
            '位置RMSE (m)', metric_text(stage.position_rmse_m, '%.2f'); ...
            '速度RMSE (m/s)', metric_text(stage.velocity_rmse_ms, '%.2f'); ...
            '平均活跃航迹数', metric_text(stage.mean_active_tracks, '%.2f'); ...
            '最大活跃航迹数', metric_text(stage.max_active_tracks, '%.0f'); ...
            '调用次数', timing.calls; ...
            '平均耗时 (ms)', metric_text(timing.mean_ms, '%.2f'); ...
            'P95耗时 (ms)', metric_text(timing.p95_ms, '%.2f'); ...
            '最大耗时 (ms)', metric_text(timing.max_ms, '%.2f')};
    end

    function rows = identification_metric_rows(recognitionAccuracy, timing)
        rows = { ...
            '已评估航迹样本数', recognition_accuracy_sample_count(recognitionAccuracy); ...
            '类型识别准确率', metric_text(recognition_accuracy_pct(recognitionAccuracy, 'type'), '%.1f%%'); ...
            '敌我识别准确率', metric_text(recognition_accuracy_pct(recognitionAccuracy, 'friendfoe'), '%.1f%%'); ...
            '军民识别准确率', metric_text(recognition_accuracy_pct(recognitionAccuracy, 'military'), '%.1f%%'); ...
            '类间识别准确率', metric_text(recognition_accuracy_pct(recognitionAccuracy, 'interClass'), '%.1f%%'); ...
            '调用次数', timing.calls; ...
            '平均耗时 (ms)', metric_text(timing.mean_ms, '%.2f'); ...
            'P95耗时 (ms)', metric_text(timing.p95_ms, '%.2f'); ...
            '最大耗时 (ms)', metric_text(timing.max_ms, '%.2f')};
    end

    function nSamples = recognition_accuracy_sample_count(recognitionAccuracy)
        nSamples = [];
        if isstruct(recognitionAccuracy) && isfield(recognitionAccuracy, 'nSamples') && ...
                ~isempty(recognitionAccuracy.nSamples)
            nSamples = recognitionAccuracy.nSamples;
        end
    end

    function accuracyPct = recognition_accuracy_pct(recognitionAccuracy, fieldName)
        accuracyPct = NaN;
        if isstruct(recognitionAccuracy) && isfield(recognitionAccuracy, fieldName) && ...
                isstruct(recognitionAccuracy.(fieldName)) && ...
                isfield(recognitionAccuracy.(fieldName), 'accuracy') && ...
                ~isempty(recognitionAccuracy.(fieldName).accuracy)
            accuracyPct = 100 * recognitionAccuracy.(fieldName).accuracy;
        end
    end

    function rows = threat_metric_rows(lastThreatStats, timing)
        rows = { ...
            '最后一帧目标数', lastThreatStats.nTargets; ...
            '无威胁数量', lastThreatStats.none; ...
            '低威胁数量', lastThreatStats.low; ...
            '中低威胁数量', lastThreatStats.mediumLow; ...
            '中威胁数量', lastThreatStats.medium; ...
            '中高威胁数量', lastThreatStats.mediumHigh; ...
            '高威胁数量', lastThreatStats.high; ...
            '调用次数', timing.calls; ...
            '平均耗时 (ms)', metric_text(timing.mean_ms, '%.2f'); ...
            'P95耗时 (ms)', metric_text(timing.p95_ms, '%.2f'); ...
            '最大耗时 (ms)', metric_text(timing.max_ms, '%.2f')};
    end

    function stats = last_frame_threat_stats(threatHistory)
        stats = struct('nTargets', 0, 'none', 0, 'low', 0, ...
            'mediumLow', 0, 'medium', 0, 'mediumHigh', 0, 'high', 0);

        threatFrame = [];
        if iscell(threatHistory)
            for k = numel(threatHistory):-1:1
                if ~isempty(threatHistory{k})
                    threatFrame = threatHistory{k};
                    break;
                end
            end
        elseif isstruct(threatHistory)
            threatFrame = threatHistory;
        end

        if isempty(threatFrame)
            return;
        end

        stats.nTargets = numel(threatFrame);
        for i = 1:numel(threatFrame)
            label = threat_level_label(threatFrame(i));
            switch label
                case '无威胁'
                    stats.none = stats.none + 1;
                case '低威胁'
                    stats.low = stats.low + 1;
                case '中低威胁'
                    stats.mediumLow = stats.mediumLow + 1;
                case '中威胁'
                    stats.medium = stats.medium + 1;
                case '中高威胁'
                    stats.mediumHigh = stats.mediumHigh + 1;
                case '高威胁'
                    stats.high = stats.high + 1;
            end
        end
    end

    function label = threat_level_label(threatItem)
        label = '';
        if isstruct(threatItem) && isfield(threatItem, 'level_label') && ...
                ~isempty(threatItem.level_label)
            label = char(string(threatItem.level_label));
            return;
        end

        if ~isstruct(threatItem) || ~isfield(threatItem, 'level') || isempty(threatItem.level)
            return;
        end

        switch threatItem.level
            case 0
                label = '无威胁';
            case 1
                label = '低威胁';
            case 2
                label = '中威胁';
            case 3
                label = '中高威胁';
            case 4
                label = '高威胁';
        end
    end

    function rows = display_metric_rows(report)
        rows = { ...
            '实时显示启用', logical_text(field_or(report, 'enabled', false)); ...
            '界面刷新频率 (Hz)', metric_text(field_or(report, 'refresh_hz', NaN), '%.0f'); ...
            '刷新步间隔', metric_text(field_or(report, 'refresh_stride', NaN), '%.0f'); ...
            '尾迹窗口 (仿真步)', metric_text(field_or(report, 'history_steps', NaN), '%.0f'); ...
            '单条航迹最大顶点数', metric_text(field_or(report, 'max_points_per_track', NaN), '%.0f'); ...
            '当前点标签上限', metric_text(field_or(report, 'max_labels', NaN), '%.0f'); ...
            '实际绘制帧数', metric_text(field_or(report, 'render_count', NaN), '%.0f'); ...
            '平均绘制耗时 (ms)', metric_text(field_or(report, 'mean_render_ms', NaN), '%.2f'); ...
            '最大绘制耗时 (ms)', metric_text(field_or(report, 'max_render_ms', NaN), '%.2f')};
    end

    function timing = runtime_timing_init()
        % 外层阶段计时不改变处理链，只用于解释整次GUI运行的墙钟耗时。
        timing = struct( ...
            'ground_truth_s', 0, ...
            'initial_visualization_s', 0, ...
            'onboard_sensor_s', 0, ...
            'ground_radar_s', 0, ...
            'preprocessing_s', 0, ...
            'fusion_pipeline_s', 0, ...
            'history_snapshot_s', 0, ...
            'live_cache_s', 0, ...
            'live_render_s', 0, ...
            'progress_ui_s', 0, ...
            'offline_metrics_s', 0, ...
            'final_visualization_s', 0, ...
            'other_s', 0, ...
            'total_s', 0);
    end

    function other_s = runtime_timing_other_s(timing)
        accounted_s = field_or(timing, 'ground_truth_s', 0) + ...
            field_or(timing, 'initial_visualization_s', 0) + ...
            field_or(timing, 'onboard_sensor_s', 0) + ...
            field_or(timing, 'ground_radar_s', 0) + ...
            field_or(timing, 'preprocessing_s', 0) + ...
            field_or(timing, 'fusion_pipeline_s', 0) + ...
            field_or(timing, 'history_snapshot_s', 0) + ...
            field_or(timing, 'live_cache_s', 0) + ...
            field_or(timing, 'live_render_s', 0) + ...
            field_or(timing, 'progress_ui_s', 0) + ...
            field_or(timing, 'offline_metrics_s', 0) + ...
            field_or(timing, 'final_visualization_s', 0);
        other_s = max(0, field_or(timing, 'total_s', 0) - accounted_s);
    end

    function rows = runtime_timing_rows(runtime_timing, module_timing)
        total_s = field_or(runtime_timing, 'total_s', NaN);
        rows = { ...
            '说明', '阶段项互不重叠；融合模块子项属于“融合链”内部明细，不能重复累加。'; ...
            '本次运行总耗时', runtime_timing_value_text(total_s, total_s); ...
            '真相轨迹生成', runtime_timing_value_text(field_or(runtime_timing, 'ground_truth_s', NaN), total_s); ...
            '初始态势视图', runtime_timing_value_text(field_or(runtime_timing, 'initial_visualization_s', NaN), total_s); ...
            '机载传感器仿真', runtime_timing_value_text(field_or(runtime_timing, 'onboard_sensor_s', NaN), total_s); ...
            '地面雷达仿真', runtime_timing_value_text(field_or(runtime_timing, 'ground_radar_s', NaN), total_s); ...
            '量测预处理', runtime_timing_value_text(field_or(runtime_timing, 'preprocessing_s', NaN), total_s); ...
            '融合链总计', runtime_timing_value_text(field_or(runtime_timing, 'fusion_pipeline_s', NaN), total_s); ...
            '  平台融合（融合链内部）', runtime_timing_value_text(module_timing_total_s(module_timing, 'platform_s'), total_s); ...
            '  体系融合（融合链内部）', runtime_timing_value_text(module_timing_total_s(module_timing, 'system_s'), total_s); ...
            '  综合识别（融合链内部）', runtime_timing_value_text(module_timing_total_s(module_timing, 'identification_s'), total_s); ...
            '  威胁评估（融合链内部）', runtime_timing_value_text(module_timing_total_s(module_timing, 'threat_s'), total_s); ...
            '紧凑历史快照', runtime_timing_value_text(field_or(runtime_timing, 'history_snapshot_s', NaN), total_s); ...
            '实时点迹缓存', runtime_timing_value_text(field_or(runtime_timing, 'live_cache_s', NaN), total_s); ...
            '实时视图绘制', runtime_timing_value_text(field_or(runtime_timing, 'live_render_s', NaN), total_s); ...
            '进度条与GUI事件', runtime_timing_value_text(field_or(runtime_timing, 'progress_ui_s', NaN), total_s); ...
            '离线指标与内存汇总', runtime_timing_value_text(field_or(runtime_timing, 'offline_metrics_s', NaN), total_s); ...
            '最终回放视图初始化', runtime_timing_value_text(field_or(runtime_timing, 'final_visualization_s', NaN), total_s); ...
            '其他/未细分调度', runtime_timing_value_text(field_or(runtime_timing, 'other_s', NaN), total_s)};
    end

    function total_s = module_timing_total_s(module_timing, field_name)
        total_s = NaN;
        if ~isstruct(module_timing) || ~isfield(module_timing, field_name)
            return;
        end
        item = module_timing.(field_name);
        calls = field_or(item, 'calls', NaN);
        mean_ms = field_or(item, 'mean_ms', NaN);
        if isfinite(calls) && isfinite(mean_ms)
            total_s = calls * mean_ms / 1000;
        end
    end

    function text_value = runtime_timing_value_text(value_s, total_s)
        if ~isfinite(value_s)
            text_value = '-';
            return;
        end
        if ~isfinite(total_s) || total_s <= 0
            text_value = sprintf('%.2f s', value_s);
            return;
        end
        text_value = sprintf('%.2f s (%.1f%%)', value_s, 100 * value_s / total_s);
    end

    function text_value = logical_text(value)
        text_value = '否';
        if logical(value)
            text_value = '是';
        end
    end

    function rows = memory_metric_rows(report)
        baseline_mb = memory_bytes_to_mb(field_or(report, 'baseline', struct()), 'matlab_bytes');
        peak_mb = memory_bytes_to_mb(field_or(report, 'peak', struct()), 'matlab_bytes');
        rows = { ...
            '说明', '进程级数据用于定位持续累积；函数级数据用于定位函数热点。函数级剖析会增加运行开销'; ...
            '采样间隔 (帧)', metric_text(field_or(report, 'sample_stride', NaN), '%.0f'); ...
            'MATLAB 进程基线 (MB)', metric_text(baseline_mb, '%.1f'); ...
            'MATLAB 进程峰值 (MB)', metric_text(peak_mb, '%.1f'); ...
            '进程峰值增长 (MB)', metric_text(peak_mb - baseline_mb, '%.1f')};

        retained = field_or(report, 'retained_objects', []);
        for idx = 1:min(8, numel(retained))
            rows(end + 1, :) = {sprintf('保留对象 #%d: %s', idx, retained(idx).name), ...
                metric_text(retained(idx).mb, '%.2f MB')}; %#ok<AGROW>
        end

        modules = field_or(report, 'fusion_modules', []);
        for idx = 1:numel(modules)
            if modules(idx).samples > 0
                rows(end + 1, :) = {sprintf('融合模块: %s', modules(idx).name), ...
                    sprintf('单次峰值增量 %s MB；采样后进程峰值 %s MB', ...
                    metric_text(modules(idx).max_delta_mb, '%.2f'), ...
                    metric_text(modules(idx).max_process_mb, '%.1f'))}; %#ok<AGROW>
            end
        end

        function_profile = field_or(report, 'function_profile', struct());
        if isfield(function_profile, 'enabled') && function_profile.enabled
            max_steps = field_or(report, 'function_profile_max_steps', NaN);
            rows(end + 1, :) = {'函数级内存剖析', sprintf( ...
                '已启用；热点仅采样前%s步，以下为 PeakMem/累计分配最大的函数', ...
                metric_text(max_steps, '%.0f'))}; %#ok<AGROW>
            entries = field_or(function_profile, 'entries', []);
            for idx = 1:min(10, numel(entries))
                rows(end + 1, :) = {sprintf('函数热点 #%d: %s', idx, entries(idx).function_name), ...
                    sprintf('峰值 %.2f MB，累计分配 %.2f MB，调用 %d 次\n%s', ...
                    entries(idx).peak_mb, entries(idx).allocated_mb, ...
                    entries(idx).calls, entries(idx).file_name)}; %#ok<AGROW>
            end
        elseif isfield(function_profile, 'reason') && ~isempty(function_profile.reason)
            rows(end + 1, :) = {'函数级内存剖析', function_profile.reason}; %#ok<AGROW>
        end
    end

    function print_memory_profile_summary(report)
        if ~isstruct(report) || ~isfield(report, 'baseline') || ~isfield(report, 'peak')
            return;
        end
        baseline_mb = memory_bytes_to_mb(report.baseline, 'matlab_bytes');
        peak_mb = memory_bytes_to_mb(report.peak, 'matlab_bytes');
        fprintf('[内存诊断] MATLAB进程: 基线=%.1f MB, 峰值=%.1f MB, 增长=%.1f MB\n', ...
            baseline_mb, peak_mb, peak_mb - baseline_mb);
        retained = field_or(report, 'retained_objects', []);
        for idx = 1:min(3, numel(retained))
            fprintf('[内存诊断] 保留对象 #%d: %s = %.2f MB\n', ...
                idx, retained(idx).name, retained(idx).mb);
        end
        function_profile = field_or(report, 'function_profile', struct());
        entries = field_or(function_profile, 'entries', []);
        for idx = 1:min(3, numel(entries))
            fprintf('[内存诊断] 函数热点 #%d: %s, Peak=%.2f MB, Alloc=%.2f MB\n', ...
                idx, entries(idx).function_name, entries(idx).peak_mb, ...
                entries(idx).allocated_mb);
        end
    end

    function mb = memory_bytes_to_mb(data, field_name)
        mb = NaN;
        if isstruct(data) && isfield(data, field_name) && ...
                isfinite(data.(field_name))
            mb = double(data.(field_name)) / 1024 / 1024;
        end
    end

    function value = field_or(data, field_name, default_value)
        value = default_value;
        if isstruct(data) && isfield(data, field_name) && ~isempty(data.(field_name))
            value = data.(field_name);
        end
    end

    function text_value = metric_text(value, format_spec)
        if isempty(value) || ~isnumeric(value) || ~isscalar(value) || ~isfinite(value)
            text_value = '暂无数据';
        else
            text_value = sprintf(format_spec, value);
        end
    end

    function refresh_track_legends(anim_data)
        % R2022 在 AutoUpdate='off' 后不会把后来创建的融合项加入
        % legend('show')，故只传入固定的聚合句柄，不依赖自动收集。
        refresh_one_track_legend(anim_data.ax3d, anim_data, '3d');
        refresh_one_track_legend(anim_data.ax2d, anim_data, '2d');
    end

    function refresh_one_track_legend(ax, anim_data, view_name)
        handles = gobjects(0);
        labels = {};
        if strcmp(view_name, '3d')
            own_field = 'h_own_line3d';
            truth_field = 'h_truth_legend3d';
            platform_field = 'h_platform_legend3d';
            fused_field = 'h_fused_legend3d';
        else
            own_field = 'h_own_line2d';
            truth_field = 'h_truth_legend2d';
            platform_field = 'h_platform_legend2d';
            fused_field = 'h_fused_legend2d';
        end
        [handles, labels] = append_legend_handle(handles, labels, anim_data, own_field, '本机');
        [handles, labels] = append_legend_handle(handles, labels, anim_data, truth_field, '敌方目标', 1);
        [handles, labels] = append_legend_handle(handles, labels, anim_data, truth_field, '我方目标', 2);
        [handles, labels] = append_legend_handle(handles, labels, anim_data, platform_field, '平台融合航迹');
        [handles, labels] = append_legend_handle(handles, labels, anim_data, fused_field, '体系融合航迹');
        if isempty(handles)
            return;
        end
        try
            lg = legend(ax, handles, labels, 'Location', 'northeast', 'FontSize', 8);
            if ~isempty(lg) && isvalid(lg) && isprop(lg, 'AutoUpdate')
                lg.AutoUpdate = 'off';
            end
        catch
        end
    end

    function [handles, labels] = append_legend_handle(handles, labels, anim_data, field_name, label, index)
        if nargin < 6
            index = 1;
        end
        if ~isfield(anim_data, field_name)
            return;
        end
        h = anim_data.(field_name);
        if numel(h) < index
            return;
        end
        h = h(index);
        if isgraphics(h)
            handles(end + 1) = h; %#ok<AGROW>
            labels{end + 1} = label; %#ok<AGROW>
        end
    end

    function update_sensor_ranges(app_data, own_pos_enu, sensor_config, selected_sensors)
        % 更新传感器覆盖范围显示
        % 输入:
        %   app_data - GUI app数据结构
        %   own_pos_enu - 本机当前ENU位置 [3x1]
        %   sensor_config - 传感器参数配置
        %   selected_sensors - 本机已选传感器列表 cell array

        if isempty(app_data) || ~isfield(app_data, 'h_axes2d') || ~ishandle(app_data.h_axes2d)
            return;
        end

        sensor_types = {'radar', 'eoir', 'esm', 'iff', 'adsb', 'tcas'};
        checkbox_handles = [app_data.h_show_radar_range, app_data.h_show_eoir_range, ...
                           app_data.h_show_esm_range, app_data.h_show_iff_range, ...
                           app_data.h_show_adsb_range, app_data.h_show_tcas_range];

        % 20目标交叉场景的2D图是相对本机的局部网格视图，传感器量程圈
        % 属于全局坐标，不能混绘；仅清理旧圈，避免错误图例或坐标污染。
        if isfield(app_data, 'anim_data') && ~isempty(app_data.anim_data) && ...
                isfield(app_data.anim_data, 'two_d_local_view') && ...
                app_data.anim_data.two_d_local_view
            for idx = 1:length(sensor_types)
                app_data = clear_sensor_coverage(app_data, sensor_types{idx});
            end
            return;
        end

        % 获取figure句柄 (timer回调时gcbf可能为空)
        fig_tmp = [];
        if isfield(app_data, 'h_axes2d') && ishandle(app_data.h_axes2d)
            fig_tmp = ancestor(app_data.h_axes2d, 'figure');
        end
        if isempty(fig_tmp)
            fig_tmp = gcbf;
        end

        % 读取日志级别 (如果存在)
        if ~isempty(fig_tmp)
            try
                app_tmp = get(fig_tmp, 'UserData');
                if isfield(app_tmp, 'h_log_level')
                    log_level = get(app_tmp.h_log_level, 'Value');
                else
                    log_level = 3;
                end
            catch
                log_level = 3;
            end
        else
            log_level = 3;
        end

        for idx = 1:length(sensor_types)
            sensor_type = sensor_types{idx};
            show_range = get(checkbox_handles(idx), 'Value');

            % 检查传感器是否被选中
            is_selected = ismember(sensor_type, selected_sensors);

            % 先清除旧图形
            log_msg(log_level, 5, sprintf('[DEBUG] Clearing visuals for sensor %s', sensor_type));
            app_data = clear_sensor_coverage(app_data, sensor_type);

            if show_range && is_selected
                % 显示传感器覆盖范围 (只绘制2D)
                log_msg(log_level, 4, sprintf('[INFO] Drawing sensor range for %s', sensor_type));
                app_data = draw_sensor_coverage_2d(app_data, sensor_type, own_pos_enu, sensor_config);
            else
                log_msg(log_level, 5, sprintf('[DEBUG] Not drawing %s (show=%d, selected=%d)', sensor_type, show_range, is_selected));
            end
        end

        % 更新app_data到figure
        fig_handle = fig_tmp;
        if ~isempty(fig_handle)
            set(fig_handle, 'UserData', app_data);
        end

        % 更新2D图例，将传感器范围也加入/移除
        app_data = update_ax2d_legend(app_data);
        log_msg(log_level, 5, '[DEBUG] Updated 2D legend');
        if ~isempty(fig_handle)
            set(fig_handle, 'UserData', app_data);
        end
    end

    function app_data = draw_sensor_coverage_2d(app_data, sensor_type, own_pos_enu, sensor_config)
        % 绘制传感器覆盖范围 (仅2D平面, 避免图例过多)
        % 输入:
        %   app_data - GUI app数据结构
        %   sensor_type - 传感器类型字符串
        %   own_pos_enu - 本机ENU位置 [3x1]
        %   sensor_config - 传感器参数配置

        % 获取传感器参数和颜色
        params = sensor_config.(sensor_type);

        % 传感器显示名称
        sensor_names_cn = struct('radar', '雷达', 'eoir', '光电', ...
                                'esm', '雷达告警', 'iff', 'ADI', ...
                                'adsb', 'ADS-B', 'tcas', 'TCAS');
        display_name = sensor_names_cn.(sensor_type);

        % 根据传感器类型确定范围(从参数读取)和颜色
        switch sensor_type
            case 'radar'
                % 雷达探测距离随RCS变化, 覆盖范围以基准距离绘制
                if isfield(params, 'ref_range'); max_range = params.ref_range;
                else;                            max_range = params.max_range; end
                color = [1, 0, 0];  % 红色
                line_style = '-';
                line_width = 2;
            case 'eoir'
                max_range = params.max_range_clear;
                color = [0, 0.8, 0];  % 绿色
                line_style = '-';
                line_width = 2;
            case 'esm'
                max_range = params.max_range;
                color = [0, 0, 1];  % 蓝色
                line_style = '--';
                line_width = 1.5;
            case 'iff'
                max_range = params.max_range;
                color = [1, 1, 0];  % 黄色 (ADI)
                line_style = '--';
                line_width = 1.5;
            case 'adsb'
                max_range = params.max_range;
                color = [0, 0.8, 0.8];  % 青色
                line_style = ':';
                line_width = 1.5;
            case 'tcas'
                max_range = params.max_range;
                color = [1, 0, 1];  % 品红色
                line_style = ':';
                line_width = 1.5;
            otherwise
                max_range = 80e3;
                color = [0.5, 0.5, 0.5];
                line_style = '-';
                line_width = 1;
        end

        % 方位覆盖: 前方扇区(雷达) 或 全向圆
        az_mode = 'omni';
        if isfield(params, 'az_mode'); az_mode = params.az_mode; end
        if strcmpi(az_mode, 'front')
            halfwidth = 90;
            if isfield(params, 'az_halfwidth_deg'); halfwidth = params.az_halfwidth_deg; end
            % 以正北为中心的扇形 (方位北起顺时针: E=R*sin(az), N=R*cos(az))
            az = linspace(-halfwidth, halfwidth, 80);
            x_arc = own_pos_enu(1) + max_range * sind(az);
            y_arc = own_pos_enu(2) + max_range * cosd(az);
            x_poly = [own_pos_enu(1), x_arc, own_pos_enu(1)];
            y_poly = [own_pos_enu(2), y_arc, own_pos_enu(2)];
            h2d = plot(app_data.h_axes2d, x_poly, y_poly, ...
                'Color', color, 'LineStyle', line_style, 'LineWidth', line_width, ...
                'DisplayName', sprintf('%s (%.0fkm/±%.0f°)', display_name, max_range/1000, halfwidth));
        else
            theta = linspace(0, 2*pi, 100);
            x_circle = own_pos_enu(1) + max_range * cos(theta);  % E
            y_circle = own_pos_enu(2) + max_range * sin(theta);  % N
            h2d = plot(app_data.h_axes2d, x_circle, y_circle, ...
                'Color', color, 'LineStyle', line_style, 'LineWidth', line_width, ...
                'DisplayName', sprintf('%s (%.0fkm)', display_name, max_range/1000));
        end

        % 保存句柄
        if ~isfield(app_data.sensor_range_handles_2d, sensor_type)
            app_data.sensor_range_handles_2d.(sensor_type) = [];
        end
        app_data.sensor_range_handles_2d.(sensor_type) = h2d;
    end

    function app_data = clear_sensor_coverage(app_data, sensor_type)
        % 清除传感器覆盖范围图形 (仅2D)
        if isempty(app_data)
            return;
        end
        if isfield(app_data, 'sensor_range_handles_2d') && isfield(app_data.sensor_range_handles_2d, sensor_type)
            h = app_data.sensor_range_handles_2d.(sensor_type);
            if ~isempty(h)
                % h may be array of handles
                for hh_idx = 1:length(h)
                    hh = h(hh_idx);
                    if ishandle(hh)
                        try
                            delete(hh);
                        catch
                        end
                    end
                end
            end
            % remove field
            app_data.sensor_range_handles_2d = rmfield(app_data.sensor_range_handles_2d, sensor_type);
        end
    end

    function export_results_to_json(results, filepath)
        % 将仿真结果导出为JSON格式 (AI可读, 简化版)
        fid = fopen(filepath, 'w', 'n', 'UTF-8');
        fprintf(fid, '{\n');
        fprintf(fid, '  "metadata": {\n');
        fprintf(fid, '    "export_time": "%s",\n', datestr(now, 'yyyy-mm-dd HH:MM:SS'));
        fprintf(fid, '    "n_steps": %d,\n', results.sim_config.n_steps);
        fprintf(fid, '    "dt_s": %.3f,\n', results.sim_config.dt);
        fprintf(fid, '    "total_time_s": %.1f,\n', results.sim_config.t_total);
        fprintf(fid, '    "ref_lla": [%.6f, %.6f, %.1f]\n', results.sim_config.ref_lla);
        fprintf(fid, '  },\n');

        % 传感器检测统计
        fprintf(fid, '  "sensor_statistics": {\n');
        total_det = 0;
        sensor_counts = struct();
        for k = 1:length(results.sensor_meas_history)
            if ~isempty(results.sensor_meas_history{k})
                for s = 1:length(results.sensor_meas_history{k})
                    sm = results.sensor_meas_history{k}(s);
                    if ~isfield(sensor_counts, sm.sensor_type)
                        sensor_counts.(sm.sensor_type) = 0;
                    end
                    sensor_counts.(sm.sensor_type) = sensor_counts.(sm.sensor_type) + sm.n_detections;
                    total_det = total_det + sm.n_detections;
                end
            end
        end
        fprintf(fid, '    "total_detections": %d,\n', total_det);
        sensor_types = fieldnames(sensor_counts);
        for st_idx = 1:length(sensor_types)
            st = sensor_types{st_idx};
            if st_idx < length(sensor_types)
                fprintf(fid, '    "%s": %d,\n', st, sensor_counts.(st));
            else
                fprintf(fid, '    "%s": %d\n', st, sensor_counts.(st));
            end
        end
        fprintf(fid, '  },\n');

        % 轨迹摘要
        fprintf(fid, '  "trajectory_summary": {\n');
        fprintf(fid, '    "ownship": {\n');
        own_traj = results.ground_truth.ownship_traj;
        fprintf(fid, '      "start_lla": [%.6f, %.6f, %.1f],\n', own_traj.pos_lla(:,1));
        fprintf(fid, '      "end_lla": [%.6f, %.6f, %.1f],\n', own_traj.pos_lla(:,end));
        fprintf(fid, '      "max_speed_ms": %.2f,\n', max(vecnorm(own_traj.vel_ecef, 2, 1)));
        fprintf(fid, '      "total_distance_m": %.1f\n', sum(vecnorm(diff(own_traj.pos_ecef, 1, 2), 2, 1)));
        fprintf(fid, '    },\n');
        fprintf(fid, '    "targets": [\n');
        n_tgt = results.ground_truth.n_targets;
        for tgt_idx = 1:n_tgt
            tgt_traj = results.ground_truth.target_traj(tgt_idx);
            tgt_info = results.ground_truth.target_info(tgt_idx);
            fprintf(fid, '      {\n');
            fprintf(fid, '        "id": %d,\n', tgt_info.id);
            fprintf(fid, '        "model": "%s",\n', tgt_info.model_name);
            fprintf(fid, '        "start_lla": [%.6f, %.6f, %.1f],\n', tgt_traj.pos_lla(:,1));
            fprintf(fid, '        "end_lla": [%.6f, %.6f, %.1f],\n', tgt_traj.pos_lla(:,end));
            fprintf(fid, '        "max_speed_ms": %.2f\n', max(vecnorm(tgt_traj.vel_ecef, 2, 1)));
            if tgt_idx < n_tgt
                fprintf(fid, '      },\n');
            else
                fprintf(fid, '      }\n');
            end
        end
        fprintf(fid, '    ]\n');
        fprintf(fid, '  },\n');
        fprintf(fid, '  "note": "完整数据请查看对应的MAT文件"\n');
        fprintf(fid, '}\n');
        fclose(fid);
    end

    function export_config_to_json(cfg, filepath)
        % 将GUI配置导出为JSON格式
        fid = fopen(filepath, 'w', 'n', 'UTF-8');
        if fid < 0
            return;
        end
        fprintf(fid, '{\n');
        fprintf(fid, '  "save_time": "%s",\n', cfg.save_time);
        fprintf(fid, '  "simulation": {\n');
        fprintf(fid, '    "total_time_s": %s,\n', cfg.sim_time);
        fprintf(fid, '    "time_step_s": %s,\n', cfg.sim_dt);
        fprintf(fid, '    "rng_seed": %s\n', cfg.rng_seed);
        fprintf(fid, '  },\n');
        fprintf(fid, '  "display": {\n');
        fprintf(fid, '    "live_enabled": %s,\n', lower(mat2str(logical(cfg.live_display))));
        fprintf(fid, '    "refresh_hz": %g,\n', cfg.live_refresh_hz);
        fprintf(fid, '    "history_steps": %g,\n', cfg.live_history_steps);
        fprintf(fid, '    "current_point_labels": %s,\n', lower(mat2str(logical(cfg.live_labels))));
        fprintf(fid, '    "show_radar_measurements": %s,\n', lower(mat2str(logical(cfg.show_radar_meas))));
        fprintf(fid, '    "show_esm_measurements": %s,\n', lower(mat2str(logical(cfg.show_esm_meas))));
        fprintf(fid, '    "radar_history_steps": %g,\n', cfg.radar_history_steps);
        fprintf(fid, '    "esm_history_steps": %g,\n', cfg.esm_history_steps);
        fprintf(fid, '    "platform_history_steps": %g,\n', cfg.platform_history_steps);
        fprintf(fid, '    "system_history_steps": %g,\n', cfg.system_history_steps);
        fprintf(fid, '    "show_platform_tracks": %s,\n', lower(mat2str(logical(cfg.show_platform_tracks))));
        fprintf(fid, '    "show_system_tracks": %s\n', lower(mat2str(logical(cfg.show_fused_tracks))));
        fprintf(fid, '  },\n');
        fprintf(fid, '  "ownship": {\n');
        fprintf(fid, '    "position_lla": [%s, %s, %s],\n', cfg.own_lat, cfg.own_lon, cfg.own_alt);
        fprintf(fid, '    "velocity_ned_ms": [%s, %s, %s],\n', cfg.own_vn, cfg.own_ve, cfg.own_vd);
        fprintf(fid, '    "acceleration_ned_ms2": [%s, %s, %s],\n', cfg.own_an, cfg.own_ae, cfg.own_ad);
        fprintf(fid, '    "motion_model_index": %d,\n', cfg.own_motion_idx);
        fprintf(fid, '    "omega": %s,\n', cfg.own_omega);
        % sensors_enabled array
        se = cfg.sensor_enabled;
        if length(se) < 6
            se = [se, zeros(1, 6-length(se))];
        end
        fprintf(fid, '    "sensors_enabled": [%d, %d, %d, %d, %d, %d]\n', se(1), se(2), se(3), se(4), se(5), se(6));
        fprintf(fid, '  },\n');
        fprintf(fid, '  "targets": [\n');
        for ti = 1:cfg.n_targets
            t = cfg.targets(ti);
            fprintf(fid, '    {\n');
            fprintf(fid, '      "id": %d,\n', t.id);
            fprintf(fid, '      "model_name": "%s",\n', t.model_name);
            fprintf(fid, '      "type_code": %d,\n', t.type_code);
            fprintf(fid, '      "affiliation": %d,\n', t.affiliation);
            fprintf(fid, '      "position_lla": [%.6f, %.6f, %.1f],\n', t.pos_lla);
            fprintf(fid, '      "velocity_ned_ms": [%.2f, %.2f, %.2f],\n', t.vel_ned);
            fprintf(fid, '      "acceleration_ned_ms2": [%.2f, %.2f, %.2f],\n', t.acc_ned);
            fprintf(fid, '      "rcs_m2": %.2f,\n', t.rcs);
            fprintf(fid, '      "motion_model": "%s",\n', t.motion_model);
            fprintf(fid, '      "omega": %.4f,\n', t.omega);
            fprintf(fid, '      "has_iff": %s,\n', lower(mat2str(t.has_iff)));
            fprintf(fid, '      "has_adsb": %s,\n', lower(mat2str(t.has_adsb)));
            if isfield(t, 'relative_path') && isstruct(t.relative_path)
                fprintf(fid, '      "relative_path": %s,\n', jsonencode(t.relative_path));
            end
            fprintf(fid, '      "is_emitter": %s\n', lower(mat2str(t.is_emitter)));
            if ti < cfg.n_targets
                fprintf(fid, '    },\n');
            else
                fprintf(fid, '    }\n');
            end
        end
        fprintf(fid, '  ]\n');
        fprintf(fid, '}\n');
        fclose(fid);
    end

    function log_msg(current_level, msg_level, message)
        % 简单的日志输出函数
        % current_level: 1=关闭, 2=错误, 3=警告, 4=信息, 5=调试
        % msg_level: 消息的级别
        if current_level >= msg_level
            fprintf('%s %s\n', datestr(now, 'HH:MM:SS'), message);
        end
    end

    function app_data = update_ax2d_legend(app_data)
        % 仅使用带HandleVisibility的汇总图层构建图例。不要把每条融合
        % 航迹塞入图例，否则R2022 UIAxes会留下空白图例框或创建失败。
        if isempty(app_data) || ~isfield(app_data, 'anim_data') || isempty(app_data.anim_data)
            return;
        end
        ax2d = app_data.anim_data.ax2d;
        try
            lg = legend(ax2d, 'show', 'Location', 'northeast', 'FontSize', 8);
            if ~isempty(lg) && isvalid(lg) && isprop(lg, 'AutoUpdate')
                lg.AutoUpdate = 'off';
            end
        catch
        end
    end

end
