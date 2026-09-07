function [ownship, targets, sensor_config] = scenario_crossing_groups20(sim_config, opts)
% SCENARIO_CROSSING_GROUPS20 20目标四横四竖棋盘式交叉调试场景
%
% 目标在本机前方形成4条近东西向和4条近南北向主航迹：
% - 相邻横线、竖线的平面间距约1km，两个航向的交叉角严格为90度；
% - 每条主航迹可含多个同向目标；第2、第4条横向航迹各有一对
%   平面位置重合、垂直高度相差约1km的目标；
% - 南北向目标在8km高度层，横向目标在9km高度层，副航迹在10km高度层；
% - 目标随本机平移，始终保持在本机前方约80km的有界区域内。
%
% 对外类型统计为非战斗机16、战斗机2、导弹2；敌我属性固定为10敌/10我。
% 非战斗机可选用多个内部物理参数档案，不再形成额外目标类别。

    if nargin < 2
        opts = struct();
    end
    if ~isfield(sim_config, 'ref_lla')
        sim_config.ref_lla = [39.0, 116.0, 0];
    end
    if ~isfield(sim_config, 't_total')
        sim_config.t_total = 300;
    end

    scfg = struct( ...
        'min_approach_distance', 20, ...
        'min_absolute_separation_m', 1000, ...
        'cross_group_altitude_gap_m', 1000, ...
        'cross_altitude_band_m', [8000, 10000], ...
        'cross_time_s', sim_config.t_total * 0.5, ...
        'lane_spacing_m', 1000, ...
        'longitudinal_spacing_m', 1000, ...
        'own_alt', 8000, ...
        'own_speed', 200, ...
        'scene_center_margin_m', 8e3, ...
        'bounded_amplitude_m', 5e3);
    if isfield(sim_config, 'scenario') && isstruct(sim_config.scenario)
        scfg = merge_fields(scfg, sim_config.scenario);
    end
    scfg = merge_fields(scfg, opts);

    altitude_band = sort(double(scfg.cross_altitude_band_m(:)'));
    if numel(altitude_band) ~= 2 || altitude_band(2) <= altitude_band(1)
        error('20目标交叉场景高度带必须为递增的两个高度值');
    end

    % 同平面相邻航线和同点副航迹都至少保留设定的绝对间距。
    % 经纬度近似换算会带来数米级误差；平面网格留2%%余量，确保实际ECEF
    % 三维间距仍不低于配置的最小绝对距离。
    planar_min_spacing = 1.02 * max(scfg.min_absolute_separation_m, ...
        2 * scfg.min_approach_distance);
    lane_spacing = max(scfg.lane_spacing_m, planar_min_spacing);
    longitudinal_spacing = max(scfg.longitudinal_spacing_m, planar_min_spacing);
    altitude_step = max(scfg.cross_group_altitude_gap_m, ...
        scfg.min_absolute_separation_m);
    if altitude_band(2) - altitude_band(1) < 2 * altitude_step
        error(['20目标棋盘场景高度带至少需要容纳三层：南北向、横向主航迹和' ...
            '横向副航迹']);
    end
    amplitude_m = max(scfg.bounded_amplitude_m, 2 * longitudinal_spacing);
    [scfg.scene_center_n_m, scfg.scene_center_e_m] = ...
        sample_omni_scene_center(scfg, scfg.scene_center_margin_m);

    profiles = scenario_target_profiles();
    if isfield(scfg, 'profiles') && isstruct(scfg.profiles) && ~isempty(scfg.profiles)
        profiles = scfg.profiles;
    end
    lat0 = sim_config.ref_lla(1);
    lon0 = sim_config.ref_lla(2);
    own_sensors = {'radar', 'eoir', 'esm', 'iff', 'adsb', 'tcas'};
    ownship = create_ownship([lat0, lon0, scfg.own_alt], ...
        [scfg.own_speed, 0, 0], [0, 0, 0], own_sensors, 'CV', []);

    [eastbound_layout, southbound_layout] = build_chessboard_layout( ...
        lane_spacing, longitudinal_spacing);
    group_a_profiles = pick_profiles_for_group(profiles, false);
    group_b_profiles = pick_profiles_for_group(profiles, true);
    affiliations_a = [1, 2, 1, 2, 1, 2, 1, 2, 1, 2];
    affiliations_b = [2, 1, 2, 1, 2, 1, 2, 1, 2, 1];

    targets = [];
    for i = 1:10
        target_alt = altitude_band(1) + ...
            eastbound_layout(i).altitude_layer * altitude_step;
        targets = [targets, make_group_target(i, group_a_profiles(i), ...
            affiliations_a(i), lat0, lon0, 'eastbound', ...
            eastbound_layout(i), target_alt, amplitude_m, scfg, ...
            sim_config.t_total)]; %#ok<AGROW>
    end
    for i = 1:10
        target_id = 10 + i;
        target_alt = altitude_band(1) + ...
            southbound_layout(i).altitude_layer * altitude_step;
        targets = [targets, make_group_target(target_id, group_b_profiles(i), ...
            affiliations_b(i), lat0, lon0, 'southbound', ...
            southbound_layout(i), target_alt, amplitude_m, scfg, ...
            sim_config.t_total)]; %#ok<AGROW>
    end

    sensor_config = sensor_params();
end

function [eastbound, southbound] = build_chessboard_layout( ...
        lane_spacing_m, longitudinal_spacing_m)
% 四横四竖主线；每条线上的多个目标以约1km纵向间隔组成棋盘节点。
    lane_offsets = [-1.5, -0.5, 0.5, 1.5] * lane_spacing_m;

    % 横向主线目标数为[3,3,2,2]。第2、第4条线各有一组同平面位置的
    % 双层目标，altitude_layer=2 表示相对主横向高度再增加约1km。
    east_line = [1, 1, 1, 2, 2, 2, 3, 3, 4, 4];
    east_long = [-1.5, 0, 1.5, 0, 0, 1.5, -1, 1, -0.5, -0.5] ...
        * longitudinal_spacing_m;
    east_layer = [1, 1, 1, 1, 2, 1, 1, 1, 1, 2];
    east_slot = [1, 2, 3, 1, 2, 3, 1, 2, 1, 2];

    % 竖向主线同样按[3,3,2,2]分配。所有竖向目标处于最低高度层，
    % 与横向主线的交点至少保持约1km垂直隔离。
    south_line = [1, 1, 1, 2, 2, 2, 3, 3, 4, 4];
    south_long = [-1.5, 0, 1.5, -1, 0, 1, -0.5, 0.5, -1.5, -0.5] ...
        * longitudinal_spacing_m;
    south_slot = [1, 2, 3, 1, 2, 3, 1, 2, 1, 2];

    eastbound = repmat(struct('lane_offset_m', 0, ...
        'longitudinal_offset_m', 0, 'line_index', 0, 'slot_index', 0, ...
        'altitude_layer', 1), 1, 10);
    southbound = repmat(struct('lane_offset_m', 0, ...
        'longitudinal_offset_m', 0, 'line_index', 0, 'slot_index', 0, ...
        'altitude_layer', 0), 1, 10);
    for i = 1:10
        eastbound(i).lane_offset_m = lane_offsets(east_line(i));
        eastbound(i).longitudinal_offset_m = east_long(i);
        eastbound(i).line_index = east_line(i);
        eastbound(i).slot_index = east_slot(i);
        eastbound(i).altitude_layer = east_layer(i);

        southbound(i).lane_offset_m = lane_offsets(south_line(i));
        southbound(i).longitudinal_offset_m = south_long(i);
        southbound(i).line_index = south_line(i);
        southbound(i).slot_index = south_slot(i);
    end
end

function tgt = make_group_target(tid, prof, affiliation, lat0, lon0, direction, ...
        layout, altitude_m, amplitude_m, scfg, duration_s)
    if affiliation ~= 1 && affiliation ~= 2
        error('20目标交叉场景的目标必须为敌方(1)或我方(2)');
    end
    rcs = rand_range(prof.rcs_range);
    relative_path = struct( ...
        'enabled', true, ...
        'direction', direction, ...
        'center_n_m', scfg.scene_center_n_m, ...
        'center_e_m', scfg.scene_center_e_m, ...
        'lane_offset_m', layout.lane_offset_m, ...
        'longitudinal_offset_m', layout.longitudinal_offset_m, ...
        'amplitude_m', amplitude_m, ...
        'cross_time_s', scfg.cross_time_s, ...
        'duration_s', duration_s);
    vel_ned = initial_velocity_ned(relative_path, scfg.own_speed);
    pos_lla = lla_from_ne(lat0, lon0, initial_north_m(relative_path), ...
        initial_east_m(relative_path), altitude_m);

    target_options = struct();
    target_options.type_name = prof.model_name;
    target_options.military = prof.military;
    target_options.interClass = prof.interClass;
    target_options.has_adsb = prof.has_adsb;
    target_options.has_iff = prof.has_adi && affiliation == 2;
    target_options.is_emitter = prof.is_emitter;
    if prof.is_emitter
        target_options.emitter_params = make_emitter_params(prof.key);
    end
    if prof.has_adsb
        target_options.icao_code = sprintf('%06X', 10485760 + tid);
        target_options.callsign = sprintf('CCA%04d', mod(tid, 10000));
    end

    tgt = create_target(tid, prof.type_code, affiliation, pos_lla, vel_ned, ...
        rcs, 'CV', [], target_options);
    tgt.group_id = direction;
    tgt.grid_row = layout.line_index;
    tgt.grid_column = layout.slot_index;
    tgt.grid_altitude_layer = layout.altitude_layer;
    tgt.relative_path = relative_path;
end

function velocity = initial_velocity_ned(path, own_speed)
    omega = pi / max(path.duration_s, eps);
    wave_rate = omega * cos(-omega * path.cross_time_s);
    if strcmp(path.direction, 'eastbound')
        velocity = [own_speed, path.amplitude_m * wave_rate, 0];
    else
        velocity = [own_speed - path.amplitude_m * wave_rate, 0, 0];
    end
end

function north_m = initial_north_m(path)
    wave = sin(-pi * path.cross_time_s / path.duration_s);
    if strcmp(path.direction, 'eastbound')
        north_m = path.center_n_m + path.lane_offset_m;
    else
        north_m = path.center_n_m + path.longitudinal_offset_m - path.amplitude_m * wave;
    end
end

function east_m = initial_east_m(path)
    wave = sin(-pi * path.cross_time_s / path.duration_s);
    if strcmp(path.direction, 'eastbound')
        east_m = path.longitudinal_offset_m + path.amplitude_m * wave;
    else
        east_m = path.lane_offset_m;
    end
    if isfield(path, 'center_e_m')
        east_m = east_m + path.center_e_m;
    end
end

function group_profiles = pick_profiles_for_group(profiles, swap_tail)
    civil = profiles(strcmp({profiles.key}, 'civil'));
    fighter = profiles(strcmp({profiles.key}, 'fighter'));
    helicopter = profiles(strcmp({profiles.key}, 'helicopter'));
    missile = profiles(strcmp({profiles.key}, 'missile'));
    transport = profiles(strcmp({profiles.key}, 'transport'));
    awacs = profiles(strcmp({profiles.key}, 'awacs'));
    if swap_tail
        tail = awacs;
    else
        tail = transport;
    end
    group_profiles = [repmat(civil, 1, 6), fighter, helicopter, missile, tail];
end

function lla = lla_from_ne(lat0, lon0, north_m, east_m, alt_m)
    lla = [lat0 + north_m / 111320, ...
        lon0 + east_m / (111320 * cosd(lat0)), alt_m];
end

function ep = make_emitter_params(key)
    ep = struct();
    switch key
        case 'fighter'
            ep.freq = 9.4e9; ep.pri = 500e-6; ep.pw = 1e-6;
            ep.emitter_type = 'airborne_radar';
        case 'awacs'
            ep.freq = 3.0e9; ep.pri = 1000e-6; ep.pw = 5e-6;
            ep.emitter_type = 'aew_radar';
        otherwise
            ep.freq = 9.0e9; ep.pri = 800e-6; ep.pw = 2e-6;
            ep.emitter_type = 'radar';
    end
end

function v = rand_range(range2)
    v = range2(1) + rand() * (range2(2) - range2(1));
end

function s = merge_fields(s, t)
    if ~isstruct(t)
        return;
    end
    fields = fieldnames(t);
    for ii = 1:numel(fields)
        s.(fields{ii}) = t.(fields{ii});
    end
end
