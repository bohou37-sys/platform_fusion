function simulation_gui()
% SIMULATION_GUI 空域仿真主控GUI
%
% 提供图形化界面用于:
%   1. 配置本机参数 (位置、速度、运动模型)
%   2. 配置目标列表 (添加/删除/编辑目标)
%   3. 配置仿真参数 (时长、步长)
%   4. 运行仿真
%   5. 3D轨迹可视化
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

    % 目标类型
    app.type_codes  = [1, 2, 3, 4, 5, 6, 7, 8];
    app.type_labels = {'战斗机(1)', '螺旋桨(2)', '直升机(3)', '导弹(4)', ...
                       '无人机(5)', '民航(6)', '运输机(7)', '预警机(8)'};

    % 敌我属性
    app.affil_codes  = [0, 1, 2, 3];
    app.affil_labels = {'未知(0)', '敌方(1)', '我方(2)', '民航(3)'};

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

    % 传感器覆盖范围显示句柄 (仅2D)
    app.sensor_range_handles_2d = struct();
    app.h_sensor_table = [];
    app.h_eval_fig = [];

    % 传感器自定义参数 (可通过⚙按钮修改)
    app.sensor_custom_params = sensor_params();
    % 地面雷达站列表 (可在GUI中配置)
    default_cfg = default_sim_config();
    app.ground_radars = default_cfg.ground_radars;
    % 随机场景配置 (可在GUI"场景配置"对话框中修改)
    app.scenario_profiles = scenario_target_profiles();
    app.scenario_cfg = default_cfg.scenario;

    % ===== 创建主窗口 =====
    fig = uifigure('Name', '空域仿真与多传感器融合追踪系统', ...
        'Position', [50, 50, 1500, 850], ...
        'Color', [0.94, 0.94, 0.94], ...
        'Visible', 'off', ...
        'CloseRequestFcn', @cb_close);

    % 主布局: 左侧控制区 + 右侧可视化区
    main_grid = uigridlayout(fig, [1, 2]);
    main_grid.ColumnWidth = {520, '1x'};
    main_grid.RowHeight = {'1x'};
    main_grid.ColumnSpacing = 10;
    main_grid.RowSpacing = 10;
    main_grid.Padding = [10 10 10 10];

    % ===== 左侧控制面板 =====
    left_panel_outer = uipanel(main_grid, 'Title', '仿真控制', ...
        'FontSize', 12, 'FontWeight', 'bold', 'Tag', 'left_panel');
    left_panel_outer.Layout.Row = 1;
    left_panel_outer.Layout.Column = 1;

    left_panel = uigridlayout(left_panel_outer, [8, 1]);
    left_panel.RowHeight = {90, 250, '2x', 100, 70, 90, 120, 22};
    left_panel.ColumnWidth = {'1x'};
    left_panel.RowSpacing = 10;
    left_panel.Padding = [12 12 12 12];

    % ----- 仿真参数区域 -----
    sim_panel = uipanel(left_panel, 'Title', '仿真参数', 'FontSize', 10, 'Scrollable', 'on');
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
    own_panel = uipanel(left_panel, 'Title', '本机配置', 'FontSize', 10, 'Scrollable', 'on');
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
    tgt_panel = uipanel(left_panel, 'Title', '目标配置', 'FontSize', 10, 'Scrollable', 'on');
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
        'Items', {'随机场景', '20目标交叉'}, ...
        'ItemsData', {'random_airspace', 'groups20_perpendicular'}, ...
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
    tgt_lbl_aff = uilabel(param_grid, 'Text', '属性:', 'HorizontalAlignment', 'left');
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
    run_panel = uipanel(left_panel, 'Title', '运行控制', 'FontSize', 9, 'Scrollable', 'on');
    run_panel.Layout.Row = 4;
    run_grid = uigridlayout(run_panel, [2, 4]);
    run_grid.RowHeight = {30, 30};
    run_grid.ColumnWidth = {'1x', '1x', '1x', '1x'};
    run_grid.Padding = [8 8 12 10];
    run_grid.ColumnSpacing = 8;

    app.h_run_btn = uibutton(run_grid, 'Text', '▶ 运行仿真', 'ButtonPushedFcn', @cb_run_simulation, ...
        'FontSize', 12, 'FontWeight', 'bold', 'BackgroundColor', [0.2, 0.7, 0.3], 'FontColor', 'white');
    app.h_run_btn.Layout.Row = 1; app.h_run_btn.Layout.Column = 1;
    app.h_stop_btn = uibutton(run_grid, 'Text', '■ 停止', 'ButtonPushedFcn', @cb_stop_simulation, ...
        'FontSize', 11, 'FontWeight', 'bold', 'BackgroundColor', [0.8, 0.2, 0.2], 'FontColor', 'white', 'Enable', 'off');
    app.h_stop_btn.Layout.Row = 1; app.h_stop_btn.Layout.Column = 2;
    app.h_clear_btn = uibutton(run_grid, 'Text', '清除图形', 'ButtonPushedFcn', @cb_clear_plot);
    app.h_clear_btn.Layout.Row = 1; app.h_clear_btn.Layout.Column = 3;
    app.h_export_btn = uibutton(run_grid, 'Text', '导出结果', 'ButtonPushedFcn', @cb_export_results);
    app.h_export_btn.Layout.Row = 1; app.h_export_btn.Layout.Column = 4;
    btn_save_cfg = uibutton(run_grid, 'Text', '💾 保存配置', 'ButtonPushedFcn', @cb_save_config, 'FontColor', [0.0, 0.3, 0.6]);
    btn_save_cfg.Layout.Row = 2; btn_save_cfg.Layout.Column = 3;
    btn_load_cfg = uibutton(run_grid, 'Text', '📂 加载配置', 'ButtonPushedFcn', @cb_load_config, 'FontColor', [0.0, 0.3, 0.6]);
    btn_load_cfg.Layout.Row = 2; btn_load_cfg.Layout.Column = 4;

    % ----- 回放控制 -----
    pb_panel = uipanel(left_panel, 'Title', '回放控制', 'FontSize', 9, 'Scrollable', 'on');
    pb_panel.Layout.Row = 5;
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

    % ----- 传感器覆盖显示控制 -----
    sensor_panel = uipanel(left_panel, 'Title', '传感器覆盖显示', 'FontSize', 9, 'Scrollable', 'on');
    sensor_panel.Layout.Row = 6;
    sensor_grid = uigridlayout(sensor_panel, [2, 3]);
    sensor_grid.RowHeight = {26, 26};
    sensor_grid.ColumnWidth = {'1x', '1x', '1x'};
    sensor_grid.Padding = [8 8 12 10];
    sensor_grid.ColumnSpacing = 8;

    app.h_show_radar_range = uicheckbox(sensor_grid, 'Text', '雷达', 'Value', false, 'ValueChangedFcn', @cb_toggle_sensor_range);
    app.h_show_eoir_range = uicheckbox(sensor_grid, 'Text', '光电', 'Value', false, 'ValueChangedFcn', @cb_toggle_sensor_range);
    app.h_show_esm_range = uicheckbox(sensor_grid, 'Text', 'ESM', 'Value', false, 'ValueChangedFcn', @cb_toggle_sensor_range);
    app.h_show_iff_range = uicheckbox(sensor_grid, 'Text', 'ADI', 'Value', false, 'ValueChangedFcn', @cb_toggle_sensor_range);
    app.h_show_adsb_range = uicheckbox(sensor_grid, 'Text', 'ADS-B', 'Value', false, 'ValueChangedFcn', @cb_toggle_sensor_range);
    app.h_show_tcas_range = uicheckbox(sensor_grid, 'Text', 'TCAS', 'Value', false, 'ValueChangedFcn', @cb_toggle_sensor_range);

    % ----- 传感器统计 -----
    sensor_stat_panel = uipanel(left_panel, 'Title', '传感器统计', 'FontSize', 9, 'Scrollable', 'on');
    sensor_stat_panel.Layout.Row = 7;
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

    % 进度条
    app.h_progress = uilabel(left_panel, 'Text', '就绪', 'FontSize', 9, 'FontColor', [0, 0.3, 0.6]);
    app.h_progress.Layout.Row = 8;
    % ===== 右侧可视化区域 (上: 3D, 下: 2D俯视) =====
    right_grid = uigridlayout(main_grid, [2, 1]);
    right_grid.Layout.Row = 1;
    right_grid.Layout.Column = 2;
    right_grid.RowHeight = {'1x', '1x'};
    right_grid.ColumnWidth = {'1x'};
    right_grid.RowSpacing = 10;
    right_grid.Padding = [0 0 0 0];

    % 3D轨迹面板
    panel_3d = uipanel(right_grid, 'Title', '3D轨迹可视化', ...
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
    panel_2d = uipanel(right_grid, 'Title', '空域俯视图', ...
        'FontSize', 11, 'FontWeight', 'bold', 'Tag', 'panel_2d');
    panel_2d.Layout.Row = 2;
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

    % 存储到figure
    set(fig, 'UserData', app);

    % 使窗口在屏幕居中
    movegui(fig, 'center');

    % 显示窗口
    set(fig, 'Visible', 'on');

    fprintf('[GUI] 空域仿真GUI已启动.\n');

    % =====================================================================
    % 回调函数 (全部嵌套在主函数内以访问fig句柄)
    % =====================================================================

    function cb_close(~, ~) %#ok<DEFNU>
        % 关闭窗口
        cb_playback_stop_timer();
        selection = questdlg('确认退出仿真?', '确认', '是', '否', '否');
        if strcmp(selection, '是')
            delete(fig);
        end
    end

    function cb_resize(~, ~) %#ok<DEFNU>
        % 窗口大小变化时重新布局三大面板
        if ~isvalid(fig)
            return;
        end
        fig_pos = get(fig, 'Position');  % [x, y, w, h]
        fig_w = fig_pos(3);
        fig_h = fig_pos(4);

        margin = 10;
        left_w = 450;  % 左侧面板固定宽度
        left_inner_h = 840; % 左侧面板内部设计高度

        % 左侧外层面板: 固定宽度, 高度=窗口高度-2*margin
        lp = findobj(fig, 'Tag', 'left_panel');
        if ~isempty(lp)
            lp_h = fig_h - 2*margin;
            if lp_h < 400, lp_h = 400; end
            set(lp, 'Position', [margin, margin, left_w, lp_h]);

            % 内部面板: 固定高度, 锚定到外层面板顶部
            lp_inner = findobj(lp, 'Tag', 'left_inner');
            if ~isempty(lp_inner)
                % 外层面板内部可用高度 (扣除标题栏约22px)
                outer_inner_h = lp_h - 22;
                inner_y = max(0, outer_inner_h - left_inner_h);
                set(lp_inner, 'Position', [0, inner_y, left_w - 2, left_inner_h]);
            end
        end

        % 右侧区域起始位置和尺寸
        right_x = left_w + 2*margin;
        right_w = fig_w - right_x - margin;
        if right_w < 200, right_w = 200; end

        % 右侧可用高度
        right_h = fig_h - 2*margin;
        if right_h < 200, right_h = 200; end

        % 上下各占一半 (中间留5px间距)
        gap = 5;
        half_h = floor((right_h - gap) / 2);

        % 3D面板 (上半)
        p3d = findobj(fig, 'Tag', 'panel_3d');
        if ~isempty(p3d)
            set(p3d, 'Position', [right_x, margin + half_h + gap, right_w, half_h]);
        end

        % 2D面板 (下半)
        p2d = findobj(fig, 'Tag', 'panel_2d');
        if ~isempty(p2d)
            set(p2d, 'Position', [right_x, margin, right_w, half_h]);
        end
    end

    function cb_model_changed(~, ~)
        % 当型号下拉框变更时, 自动填入类型和RCS
        app = get(fig, 'UserData');
        idx = get(app.h_tgt_model, 'Value');
        db_entry = app.target_db(idx);
        % 设置类型
        set(app.h_tgt_type, 'Value', db_entry.type_code);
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
        set(app.h_tgt_type, 'Value', tgt.type_code);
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
        % 按《仿真场景设置》随机生成密集空域目标场景 (默认场景)
        app = get(fig, 'UserData');

        scenario_type = 'random_airspace';
        if isfield(app, 'h_scn_type') && isvalid(app.h_scn_type)
            scenario_type = get(app.h_scn_type, 'Value');
        end

        % 读取目标批数 (随机场景可配, 文档要求50~100; 20目标交叉场景固定为20)
        n_tgt = str2double(get(app.h_scn_count, 'Value'));
        if isnan(n_tgt) || n_tgt < 1
            n_tgt = app.scenario_cfg.n_targets;
        end
        n_tgt = round(n_tgt);
        if strcmp(scenario_type, 'groups20_perpendicular')
            n_tgt = 20;
            set(app.h_scn_count, 'Value', '20');
        else
            set(app.h_scn_count, 'Value', num2str(n_tgt));
        end

        % 以本机当前经纬度作为分布中心
        sim_cfg_temp = default_sim_config();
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
                opts.lane_spacing_m = 300;
                opts.longitudinal_spacing_m = 250;
                [ownship_s, targets_s, ~] = scenario_crossing_groups20(sim_cfg_temp, opts);
                scenario_msg = '20目标双组垂直交叉场景';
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
        % 随机场景范围配置对话框: 各类型 高度/速度/RCS 范围 + 分布/分辨率参数
        app = get(fig, 'UserData');
        profs = app.scenario_profiles;
        scfg  = app.scenario_cfg;
        n_prof = numel(profs);

        dlg = uifigure('Name', '随机场景配置', 'Position', [280, 160, 640, 460], ...
            'Resize', 'off', 'WindowStyle', 'modal');
        dgrid = uigridlayout(dlg, [4, 1]);
        dgrid.RowHeight = {24, 200, 96, 40};
        dgrid.Padding = [12 12 12 12];
        dgrid.RowSpacing = 8;

        uilabel(dgrid, 'Text', '各目标类型范围 (高度m / 速度m·s⁻¹ / RCS m²):', ...
            'FontWeight', 'bold');

        % 范围表格
        col_names = {'类型', '高度↓', '高度↑', '速度↓', '速度↑', 'RCS↓', 'RCS↑'};
        tdata = cell(n_prof, 7);
        for r = 1:n_prof
            tdata{r,1} = profs(r).name_cn;
            tdata{r,2} = profs(r).alt_range(1);
            tdata{r,3} = profs(r).alt_range(2);
            tdata{r,4} = profs(r).speed_range(1);
            tdata{r,5} = profs(r).speed_range(2);
            tdata{r,6} = profs(r).rcs_range(1);
            tdata{r,7} = profs(r).rcs_range(2);
        end
        h_tbl = uitable(dgrid, 'Data', tdata, 'ColumnName', col_names, ...
            'ColumnEditable', [false, true, true, true, true, true, true], ...
            'RowName', {});

        % 标量参数区
        sgrid = uigridlayout(dgrid, [2, 4]);
        sgrid.RowHeight = {26, 26};
        sgrid.ColumnWidth = {120, 90, 120, 90};
        uilabel(sgrid, 'Text', '最小距离(km):');
        h_rmin = uieditfield(sgrid, 'text', 'Value', num2str(scfg.min_range_m/1000));
        uilabel(sgrid, 'Text', '最大距离(km):');
        h_rmax = uieditfield(sgrid, 'text', 'Value', num2str(scfg.max_range_m/1000));
        uilabel(sgrid, 'Text', '距离分辨率(m):');
        h_rres = uieditfield(sgrid, 'text', 'Value', num2str(scfg.range_resolution));
        uilabel(sgrid, 'Text', '平行间距系数:');
        h_gapf = uieditfield(sgrid, 'text', 'Value', num2str(scfg.parallel_gap_factor));

        ok_btn = uibutton(dgrid, 'Text', '✔ 保存配置', ...
            'BackgroundColor', [0.2, 0.7, 0.3], 'FontColor', 'white', ...
            'ButtonPushedFcn', @(~,~) do_save_scenario_cfg());

        waitfor(dlg);

        function do_save_scenario_cfg()
            app2 = get(fig, 'UserData');
            td = get(h_tbl, 'Data');
            for rr = 1:n_prof
                vals = cellfun(@to_num, td(rr, 2:7));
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
            rres = str2double(get(h_rres, 'Value'));
            gapf = str2double(get(h_gapf, 'Value'));
            if any(isnan([rmin, rmax, rres, gapf]))
                uialert(dlg, '分布/分辨率参数存在无效数字', '输入错误');
                return;
            end
            app2.scenario_cfg.min_range_m         = rmin * 1000;
            app2.scenario_cfg.max_range_m         = rmax * 1000;
            app2.scenario_cfg.range_resolution    = rres;
            app2.scenario_cfg.parallel_gap_factor = gapf;
            set(fig, 'UserData', app2);
            set(app2.h_progress, 'Text', '随机场景配置已更新');
            close(dlg);
        end

        function v = to_num(x)
            if isnumeric(x); v = x; else; v = str2double(x); end
        end
    end

    function cb_run_simulation(~, ~)
        % 运行仿真
        app = get(fig, 'UserData');
        if app.sim_running
            return;
        end

        % 读取日志级别 (1=关闭, 2=错误, 3=警告, 4=信息, 5=调试)
        log_level = get(app.h_log_level, 'Value');

        % 读取仿真参数
    t_total = str2double(get(app.h_sim_time, 'Value'));
    dt_val  = str2double(get(app.h_sim_dt, 'Value'));
    seed    = str2double(get(app.h_rng_seed, 'Value'));

        log_msg(log_level, 4, sprintf('[INFO] 开始仿真配置: t=%.1fs, dt=%.2fs, seed=%d', t_total, dt_val, seed));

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
        sim_config.verbose  = false;  % GUI模式关闭命令行输出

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
        set(app.h_run_btn, 'Enable', 'off');
        set(app.h_stop_btn, 'Enable', 'on');
        set(fig, 'UserData', app);

        try
            % ===== 1. 生成真相轨迹 =====
            set(app.h_progress, 'Text', '[第1层] 生成真相轨迹...');
            drawnow;
            ground_truth = run_ground_truth(ownship, app.targets, sim_config);
            sim_config.ground_truth_ref = ground_truth;

            % ===== 2. 仿真主循环 =====
            n_steps = sim_config.n_steps;
            results = struct();
            results.sensor_meas_history = cell(n_steps, 1);
            results.ground_radar_meas_history = cell(n_steps, 1);
            results.fusion_tracks_history = cell(n_steps, 1);
            results.fusion_identity_history = cell(n_steps, 1);
            results.fusion_threat_history = cell(n_steps, 1);

            % 首次运行体系级融合时重置 persistent 状态
            sim_config.reset_tracks = true;

            for k = 1:n_steps
                % 检查停止
                app = get(fig, 'UserData');
                if ~app.sim_running
                    set(app.h_progress, 'Text', '仿真已停止.');
                    break;
                end

                t = k * sim_config.dt;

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
                all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t, k);

                % 地面固定雷达
                ground_meas = run_ground_radar_models(ground_truth, sim_config, t, k);
                results.ground_radar_meas_history{k} = ground_meas;

                % 汇总所有量测
                if ~isempty(ground_meas)
                    all_sensor_meas = [all_sensor_meas, ground_meas];
                end
                results.sensor_meas_history{k} = all_sensor_meas;

                % 第3层 数据预处理
                preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config);
                % 第4层 正式融合总调度
                [tracks, identity, threat] = ...
                    run_fusion(preprocessed, sim_config);
                sim_config.reset_tracks = false;  % 仅首步重置, 后续保持状态
                results.fusion_tracks_history{k} = tracks;
                results.fusion_identity_history{k} = identity;
                results.fusion_threat_history{k} = threat;

                % 进度更新 (每10%更新一次)
                if mod(k, max(1, round(n_steps/20))) == 0
                    pct = k / n_steps * 100;
                    n_det = 0;
                    if ~isempty(all_sensor_meas)
                        for ss = 1:length(all_sensor_meas)
                            n_det = n_det + all_sensor_meas(ss).n_detections;
                        end
                    end
                    set(app.h_progress, 'Text', ...
                        sprintf('仿真进度: %.0f%% (t=%.1fs, 检测数=%d)', pct, t, n_det));
                    drawnow;
                end
            end

            % 保存结果
            results.ground_truth = ground_truth;
            results.sim_config   = sim_config;
            results.ownship      = ownship;  % 保存本机信息 (包含传感器列表)
            results.fusion_metrics = compute_fusion_metrics(ground_truth, results.fusion_tracks_history, sim_config);
            app.results = results;

            % 显示融合评估窗口
            app = show_fusion_evaluation(app, results);

            % 统计传感器检测总数
            total_detections = 0;
            for k = 1:length(results.sensor_meas_history)
                if ~isempty(results.sensor_meas_history{k})
                    for ss = 1:length(results.sensor_meas_history{k})
                        total_detections = total_detections + results.sensor_meas_history{k}(ss).n_detections;
                    end
                end
            end

            % ===== 3. 初始化动画 =====
            set(app.h_progress, 'Text', ...
                sprintf('初始化轨迹动画... (传感器总检测数: %d)', total_detections));
            drawnow;
            app.anim_data = animate_trajectories(app.h_axes3d, app.h_axes2d, ...
                ground_truth, sim_config);

            % 初始化融合航迹显示
            app.anim_data = init_fused_tracks_visuals(app.anim_data, app.results, sim_config);

            % 设置滑块范围
            set(app.h_pb_slider, 'Limits', [1, app.anim_data.n_steps], ...
                'Value', 1, 'MajorTicks', [], 'MinorTicks', []);

            % 绘制最后一帧 (完整轨迹)
            draw_anim_frame(app.anim_data, app.anim_data.n_steps);
            update_fused_tracks_visuals(app.anim_data, app.anim_data.n_steps);
            set(app.h_pb_slider, 'Value', app.anim_data.n_steps);
            app.playback_frame = app.anim_data.n_steps;

            % 更新传感器统计表
            app = update_sensor_stats_table(app, app.results, app.playback_frame);

            % 启用回放控制
            set(app.h_pb_play,   'Enable', 'on');
            set(app.h_pb_reset,  'Enable', 'on');
            set(app.h_pb_speed,  'Enable', 'on');
            set(app.h_pb_skip,   'Enable', 'on');
            set(app.h_pb_slider, 'Enable', 'on');

            set(app.h_progress, 'Text', ...
                sprintf('仿真完成! %.0fs, %d步, %d目标, 传感器检测数=%d | 可用回放控制重播', ...
                t_total, n_steps, ground_truth.n_targets, total_detections));

        catch me
            % 构建包含完整调用栈的详细错误信息
            stack_info = '';
            for err_si = 1:min(length(me.stack), 8)
                stack_info = [stack_info, sprintf('\n  [%s 第%d行]', me.stack(err_si).name, me.stack(err_si).line)]; %#ok<AGROW>
            end
            full_msg = sprintf('仿真错误: %s%s', me.message, stack_info);
            % 打印完整错误报告到命令行，便于调试
            fprintf('[仿真错误] %s\n', me.getReport('extended', 'hyperlinks', 'off'));
            errordlg(full_msg, '运行错误');
            set(app.h_progress, 'Text', sprintf('错误: %s', me.message));
        end

        % 恢复按钮状态
        app.sim_running = false;
        set(app.h_run_btn, 'Enable', 'on');
        set(app.h_stop_btn, 'Enable', 'off');
        set(fig, 'UserData', app);
    end

    function cb_stop_simulation(~, ~)
        app = get(fig, 'UserData');
        app.sim_running = false;
        % 停止回放timer
        cb_playback_stop_timer();
        set(fig, 'UserData', app);
    end

    function cb_clear_plot(~, ~)
        app = get(fig, 'UserData');
        % 停止回放
        cb_playback_stop_timer();
        app.anim_data = [];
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
        % 播放/暂停切换
        app = get(fig, 'UserData');
        if isempty(app.anim_data)
            return;
        end

        if app.playback_playing
            % 暂停
            cb_playback_stop_timer();
            app.playback_playing = false;
            set(app.h_pb_play, 'Text', '▶');
            set(fig, 'UserData', app);
        else
            % 播放
            if app.playback_frame >= app.anim_data.n_steps
                app.playback_frame = 1;  % 到末尾自动重头
            end
            app.playback_playing = true;
            set(app.h_pb_play, 'Text', '⏸');
            set(fig, 'UserData', app);

            % timer间隔: 基准30fps, 速度倍率由skip_val*spd_val在tick回调中处理
            timer_period = max(0.02, 1/30);

            % 启动timer
            t_obj = timer('ExecutionMode', 'fixedRate', ...
                'Period', timer_period, ...
                'TimerFcn', @cb_playback_tick, ...
                'Tag', 'playback_timer');
            app.playback_timer = t_obj;
            set(fig, 'UserData', app);
            start(t_obj);
        end
    end

    function cb_playback_tick(~, ~)
        % timer tick: 推进帧并绘制
        if ~isvalid(fig)
            return;
        end
        app = get(fig, 'UserData');
        if isempty(app.anim_data) || ~app.playback_playing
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

        if new_frame >= app.anim_data.n_steps
            new_frame = app.anim_data.n_steps;
            % 播放完毕
            app.playback_playing = false;
            set(app.h_pb_play, 'Text', '▶');
            cb_playback_stop_timer();
        end

        app.playback_frame = new_frame;
        set(app.h_pb_slider, 'Value', new_frame);
        set(fig, 'UserData', app);

    draw_anim_frame(app.anim_data, new_frame);
    update_fused_tracks_visuals(app.anim_data, new_frame);

    % 更新传感器统计表
    app = update_sensor_stats_table(app, app.results, new_frame);

        % 更新传感器覆盖范围 (如果有显示)
        if ~isempty(app.results)
            own_pos_enu = app.anim_data.own_enu(:, new_frame);
            sensor_config = app.sensor_custom_params;
            selected_sensors = app.results.ownship.sensors;
            update_sensor_ranges(app, own_pos_enu, sensor_config, selected_sensors);
        end

        drawnow limitrate;
    end

    function cb_playback_reset(~, ~)
        % 重置到第1帧
        app = get(fig, 'UserData');
        if isempty(app.anim_data)
            return;
        end
        cb_playback_stop_timer();
        app.playback_playing = false;
        app.playback_frame = 1;
    set(app.h_pb_play, 'Text', '▶');
        set(app.h_pb_slider, 'Value', 1);
        set(fig, 'UserData', app);
    draw_anim_frame(app.anim_data, 1);
    update_fused_tracks_visuals(app.anim_data, 1);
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

    % 更新传感器统计表
    app = update_sensor_stats_table(app, app.results, val);

        % 更新传感器覆盖范围
        if ~isempty(app.results)
            own_pos_enu = app.anim_data.own_enu(:, val);
            sensor_config = app.sensor_custom_params;
            selected_sensors = app.results.ownship.sensors;
            update_sensor_ranges(app, own_pos_enu, sensor_config, selected_sensors);
        end
    end

    function cb_playback_stop_timer()
        % 停止并删除回放timer
        app = get(fig, 'UserData');
        if ~isempty(app.playback_timer)
            if isvalid(app.playback_timer)
                stop(app.playback_timer);
                delete(app.playback_timer);
            end
            app.playback_timer = [];
            set(fig, 'UserData', app);
        end
        % 清理任何残留timer
        old_timers = timerfind('Tag', 'playback_timer');
        if ~isempty(old_timers)
            stop(old_timers);
            delete(old_timers);
        end
    end

    function cb_toggle_sensor_range(~, ~)
        % 切换传感器覆盖范围显示
        app = get(fig, 'UserData');
        if isempty(app.anim_data) || isempty(app.results)
            return;
        end

        % 获取当前帧和本机位置
        frame_idx = app.playback_frame;
        own_pos_enu = app.anim_data.own_enu(:, frame_idx);

        % 获取传感器参数
        sensor_config = app.sensor_custom_params;

        % 获取选中的传感器
        selected_sensors = app.results.ownship.sensors;

        % 更新传感器覆盖显示
        update_sensor_ranges(app, own_pos_enu, sensor_config, selected_sensors);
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
            affil_str = {'未知','敌方','我方','民航'};
            a_str = affil_str{t.affiliation + 1};
            items{end+1} = sprintf('[%d] %s | %s | %s | Alt=%.0fm', ...
                t.id, t.model_name, t.type_name_en, a_str, t.pos_lla(3)); %#ok<AGROW>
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
        anim_data.h_fused_line3d = cell(n_fused, 1);
        anim_data.h_fused_head3d = cell(n_fused, 1);
        anim_data.h_fused_line2d = cell(n_fused, 1);
        anim_data.h_fused_head2d = cell(n_fused, 1);

        for ii = 1:n_fused
            track_label = sprintf('融合T%d', fused_ids(ii));
            anim_data.h_fused_line3d{ii} = plot3(anim_data.ax3d, NaN, NaN, NaN, '--', ...
                'Color', [0.7, 0.0, 0.8], 'LineWidth', 1.8, 'DisplayName', track_label);
            anim_data.h_fused_head3d{ii} = plot3(anim_data.ax3d, NaN, NaN, NaN, 's', ...
                'MarkerSize', 7, 'MarkerFaceColor', [0.7, 0.0, 0.8], ...
                'MarkerEdgeColor', 'w', 'LineWidth', 1.2, 'HandleVisibility', 'off');

            anim_data.h_fused_line2d{ii} = plot(anim_data.ax2d, NaN, NaN, '--', ...
                'Color', [0.7, 0.0, 0.8], 'LineWidth', 1.6, 'DisplayName', track_label);
            anim_data.h_fused_head2d{ii} = plot(anim_data.ax2d, NaN, NaN, 's', ...
                'MarkerSize', 6, 'MarkerFaceColor', [0.7, 0.0, 0.8], ...
                'MarkerEdgeColor', 'w', 'LineWidth', 1.2, 'HandleVisibility', 'off');
        end
    end

    function update_fused_tracks_visuals(anim_data, frame_idx)
        % 更新融合航迹显示
        if isempty(anim_data) || ~isfield(anim_data, 'fused_enu')
            return;
        end
        n_fused = length(anim_data.fused_enu);
        idx = 1:frame_idx;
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
                'XData', enu(1, idx), 'YData', enu(2, idx));
            set(anim_data.h_fused_head2d{ii}, ...
                'XData', enu(1, frame_idx), 'YData', enu(2, frame_idx));
            % 头部marker跟随主线的Visible状态
            vis = anim_data.h_fused_line2d{ii}.Visible;
            anim_data.h_fused_head2d{ii}.Visible = vis;
            anim_data.h_fused_head3d{ii}.Visible = anim_data.h_fused_line3d{ii}.Visible;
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

    function app_data = show_fusion_evaluation(app_data, results)
        if isempty(results) || ~isfield(results, 'fusion_metrics')
            return;
        end
        if isfield(app_data, 'h_eval_fig') && ~isempty(app_data.h_eval_fig) && isvalid(app_data.h_eval_fig)
            close(app_data.h_eval_fig);
        end

        eval_fig = uifigure('Name', '占位航迹误差评估', 'Position', [200, 200, 420, 360]);
        eval_grid = uigridlayout(eval_fig, [2, 1]);
        eval_grid.RowHeight = {40, '1x'};
        eval_grid.ColumnWidth = {'1x'};
        eval_grid.Padding = [10 10 10 10];

        overall_rmse = results.fusion_metrics.overall_rmse_m;
        if isnan(overall_rmse)
            summary_text = '占位航迹误差: 暂无RMSE';
        else
            summary_text = sprintf('占位航迹误差: 全局RMSE = %.1f m', overall_rmse);
        end
        uilabel(eval_grid, 'Text', summary_text, 'FontWeight', 'bold');

        table = uitable(eval_grid, 'RowName', {});
        table.ColumnName = {'航迹ID', 'RMSE(m)'};
        table.Layout.Row = 2;
        table.Layout.Column = 1;

        per_track = results.fusion_metrics.per_track;
        if ~isempty(per_track)
            table_data = cell(length(per_track), 2);
            for ii = 1:length(per_track)
                table_data{ii, 1} = per_track(ii).id;
                table_data{ii, 2} = per_track(ii).rmse_m;
            end
            table.Data = table_data;
        end

        app_data.h_eval_fig = eval_fig;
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
        % 重新构建2D视图的图例, 包含本机/目标和当前显示的传感器范围
        if isempty(app_data) || ~isfield(app_data, 'anim_data') || isempty(app_data.anim_data)
            return;
        end
        ax2d = app_data.anim_data.ax2d;
        handles = [];
        names = {};

        % 本机
        if isfield(app_data.anim_data, 'h_own_line2d') && ishandle(app_data.anim_data.h_own_line2d)
            handles(end+1) = app_data.anim_data.h_own_line2d; %#ok<AGROW>
            names{end+1} = '本机'; %#ok<AGROW>
        end

        % 目标
        if isfield(app_data.anim_data, 'h_tgt_line2d') && ~isempty(app_data.anim_data.h_tgt_line2d)
            for jj = 1:length(app_data.anim_data.h_tgt_line2d)
                h = app_data.anim_data.h_tgt_line2d{jj};
                if ishandle(h)
                    handles(end+1) = h; %#ok<AGROW>
                    if isfield(app_data.anim_data, 'tgt_names') && length(app_data.anim_data.tgt_names) >= jj
                        names{end+1} = app_data.anim_data.tgt_names{jj}; %#ok<AGROW>
                    else
                        names{end+1} = sprintf('T%d', jj); %#ok<AGROW>
                    end
                end
            end
        end

        % 传感器范围 (2D)
        if isfield(app_data, 'sensor_range_handles_2d')
            sfields = fieldnames(app_data.sensor_range_handles_2d);
            for sf = 1:length(sfields)
                f = sfields{sf};
                h = app_data.sensor_range_handles_2d.(f);
                if isempty(h)
                    continue;
                end
                % h may be array; take first valid handle
                hh = h(1);
                if ishandle(hh)
                    handles(end+1) = hh; %#ok<AGROW>
                    try
                        dn = get(hh, 'DisplayName');
                        if isempty(dn)
                            dn = f;
                        end
                    catch
                        dn = f;
                    end
                    names{end+1} = dn; %#ok<AGROW>
                end
            end
        end

        % 融合航迹 (2D)
        if isfield(app_data, 'anim_data') && isfield(app_data.anim_data, 'h_fused_line2d')
            for ff = 1:length(app_data.anim_data.h_fused_line2d)
                h = app_data.anim_data.h_fused_line2d{ff};
                if ishandle(h)
                    handles(end+1) = h; %#ok<AGROW>
                    names{end+1} = sprintf('融合T%d', app_data.anim_data.fused_ids(ff)); %#ok<AGROW>
                end
            end
        end

        % 应用图例 (避免空图例调用错误)
        if ~isempty(handles)
            try
                % R2022 及部分 uiaxes 环境中，图例点击回调与嵌套函数组合
                % 可能导致解析或对象兼容性问题；图例仅用于显示，不绑定交互回调。
                legend(ax2d, handles, names, 'Location', 'northeast', 'FontSize', 7);
            catch
                % 如果legend设置失败则忽略
            end
        else
            % 移除图例
            try
                legend(ax2d, 'off');
            catch
            end
        end
    end

end
