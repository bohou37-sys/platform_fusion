function [ownship, targets, sensor_config] = scenario_crossing_close_groups20(sim_config, opts)
% SCENARIO_CROSSING_CLOSE_GROUPS20 20目标双组近距正交交叉调试场景。
%
% 本场景与 scenario_crossing_groups20 的棋盘式交叉场景并行保留：
%   - A组10个目标初始位于交叉区域西侧，整体由西向东飞行；
%   - B组10个目标初始位于交叉区域南侧，整体由南向北飞行；
%   - 两组在仿真中段以近似90度经过同一交叉空域；
%   - 组内横向/纵向航路间隔默认300m，可在300~1000m范围内配置；
%   - 两组交叉采用150m横向错位，实际最小距离不低于
%     sim_config.scenario.min_approach_distance（默认20m），不会重合；
%   - 类型总数为民航12、战斗机2、直升机2、导弹2、运输机1、预警机1；
%     全部20个目标固定为10敌/10我。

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
        'lane_spacing_m', 300, ...
        'longitudinal_spacing_m', 300, ...
        'crossing_lateral_offset_m', 150, ...
        'cross_time_s', sim_config.t_total * 0.5, ...
        'own_alt', 8000, ...
        'own_speed', 200, ...
        'scene_center_margin_m', 1e3);
    if isfield(sim_config, 'scenario') && isstruct(sim_config.scenario)
        scfg = merge_fields(scfg, sim_config.scenario);
    end
    scfg = merge_fields(scfg, opts);

    lane_spacing_m = max(scfg.lane_spacing_m, 2 * scfg.min_approach_distance);
    longitudinal_spacing_m = max(scfg.longitudinal_spacing_m, ...
        2 * scfg.min_approach_distance);
    crossing_offset_m = max(scfg.crossing_lateral_offset_m, ...
        scfg.min_approach_distance);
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

    group_a_profiles = pick_profiles_for_group(profiles, false);
    group_b_profiles = pick_profiles_for_group(profiles, true);
    group_a_affiliations = [1, 2, 1, 2, 1, 2, 1, 2, 1, 2];
    group_b_affiliations = [2, 1, 2, 1, 2, 1, 2, 1, 2, 1];
    lane_offsets_m = ((1:10) - 5.5) * lane_spacing_m;
    longitudinal_offsets_m = ((1:10) - 5.5) * longitudinal_spacing_m;

    targets = [];
    for i = 1:10
        targets = [targets, make_group_target(i, group_a_profiles(i), ...
            group_a_affiliations(i), lat0, lon0, 'eastbound_linear', ...
            lane_offsets_m(i), longitudinal_offsets_m(i), scfg, ...
            sim_config.t_total)]; %#ok<AGROW>
    end
    for i = 1:10
        targets = [targets, make_group_target(10 + i, group_b_profiles(i), ...
            group_b_affiliations(i), lat0, lon0, 'northbound_linear', ...
            lane_offsets_m(i) + crossing_offset_m, -longitudinal_offsets_m(i), ...
            scfg, sim_config.t_total)]; %#ok<AGROW>
    end

    sensor_config = sensor_params();
end

function tgt = make_group_target(tid, prof, affiliation, lat0, lon0, direction, ...
        lane_offset_m, longitudinal_offset_m, scfg, duration_s)
    relative_path = struct( ...
        'enabled', true, ...
        'direction', direction, ...
        'center_n_m', scfg.scene_center_n_m, ...
        'center_e_m', scfg.scene_center_e_m, ...
        'lane_offset_m', lane_offset_m, ...
        'longitudinal_offset_m', longitudinal_offset_m, ...
        'own_speed_mps', scfg.own_speed, ...
        'target_speed_mps', rand_range(prof.speed_range), ...
        'cross_time_s', scfg.cross_time_s, ...
        'duration_s', duration_s);
    velocity = initial_velocity_ned(relative_path);
    [north_m, east_m] = initial_relative_position(relative_path);
    pos_lla = lla_from_ne(lat0, lon0, north_m, east_m, rand_range(prof.alt_range));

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

    tgt = create_target(tid, prof.type_code, affiliation, pos_lla, velocity, ...
        rand_range(prof.rcs_range), 'CV', [], target_options);
    tgt.group_id = direction;
    tgt.group_lane_offset_m = lane_offset_m;
    tgt.group_longitudinal_offset_m = longitudinal_offset_m;
    tgt.relative_path = relative_path;
end

function [north_m, east_m] = initial_relative_position(path)
    delta_t_s = -path.cross_time_s;
    if strcmp(path.direction, 'eastbound_linear')
        north_m = path.center_n_m + path.lane_offset_m - ...
            path.own_speed_mps * delta_t_s;
        east_m = path.longitudinal_offset_m + ...
            path.target_speed_mps * delta_t_s;
    else
        north_m = path.center_n_m + path.longitudinal_offset_m + ...
            (path.target_speed_mps - path.own_speed_mps) * delta_t_s;
        east_m = path.lane_offset_m;
    end
    if isfield(path, 'center_e_m')
        east_m = east_m + path.center_e_m;
    end
end

function velocity = initial_velocity_ned(path)
    if strcmp(path.direction, 'eastbound_linear')
        velocity = [0, path.target_speed_mps, 0];
    else
        velocity = [path.target_speed_mps, 0, 0];
    end
end

function group_profiles = pick_profiles_for_group(profiles, use_awacs)
    civil = profile_by_key(profiles, 'civil');
    fighter = profile_by_key(profiles, 'fighter');
    helicopter = profile_by_key(profiles, 'helicopter');
    missile = profile_by_key(profiles, 'missile');
    if use_awacs
        tail = profile_by_key(profiles, 'awacs');
    else
        tail = profile_by_key(profiles, 'transport');
    end
    group_profiles = [repmat(civil, 1, 6), fighter, helicopter, missile, tail];
end

function profile = profile_by_key(profiles, key)
    idx = find(strcmp({profiles.key}, key), 1);
    if isempty(idx)
        error('场景档案中缺少目标类型: %s', key);
    end
    profile = profiles(idx);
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
