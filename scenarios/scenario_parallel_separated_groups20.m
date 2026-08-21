function [ownship, targets, sensor_config] = scenario_parallel_separated_groups20(sim_config, opts)
% SCENARIO_PARALLEL_SEPARATED_GROUPS20 20目标纯平行航迹调试场景。
%
% 20个目标全部沿东向飞行，航迹不交叉：
%   - 每个目标使用独立的平行航路，标称横向间隔20m；
%   - 实际横向间隔在配置值上增加2%%余量，保证ECEF实际距离不低于
%     min_track_separation_m 和 min_approach_distance；
%   - 类型总数为民航12、战斗机2、直升机2、导弹2、运输机1、预警机1；
%   - 全部20个目标的敌我属性固定为10敌/10我。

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
        'min_track_separation_m', 20, ...
        'track_spacing_m', 20, ...
        'own_alt', 8000, ...
        'own_speed', 200, ...
        'scene_center_margin_m', 1e3);
    if isfield(sim_config, 'scenario') && isstruct(sim_config.scenario)
        scfg = merge_fields(scfg, sim_config.scenario);
    end
    scfg = merge_fields(scfg, opts);

    required_spacing_m = max([scfg.min_approach_distance, ...
        scfg.min_track_separation_m, scfg.track_spacing_m]);
    lane_spacing_m = 1.02 * required_spacing_m;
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

    target_profiles = build_target_profiles(profiles);
    affiliations = repmat([1, 2], 1, 10);
    lane_offsets_m = ((1:20) - 10.5) * lane_spacing_m;

    targets = [];
    for i = 1:20
        targets = [targets, make_parallel_target(i, target_profiles(i), ...
            affiliations(i), lat0, lon0, lane_offsets_m(i), scfg, ...
            sim_config.t_total)]; %#ok<AGROW>
    end

    sensor_config = sensor_params();
end

function target_profiles = build_target_profiles(profiles)
    civil = profile_by_key(profiles, 'civil');
    fighter = profile_by_key(profiles, 'fighter');
    helicopter = profile_by_key(profiles, 'helicopter');
    missile = profile_by_key(profiles, 'missile');
    transport = profile_by_key(profiles, 'transport');
    awacs = profile_by_key(profiles, 'awacs');
    target_profiles = [repmat(civil, 1, 12), repmat(fighter, 1, 2), ...
        repmat(helicopter, 1, 2), repmat(missile, 1, 2), transport, awacs];
end

function tgt = make_parallel_target(tid, prof, affiliation, lat0, lon0, ...
        lane_offset_m, scfg, duration_s)
    speed_mps = rand_range(prof.speed_range);
    relative_path = struct( ...
        'enabled', true, ...
        'direction', 'eastbound_linear', ...
        'center_n_m', scfg.scene_center_n_m, ...
        'center_e_m', scfg.scene_center_e_m, ...
        'lane_offset_m', lane_offset_m, ...
        'longitudinal_offset_m', 0, ...
        'own_speed_mps', scfg.own_speed, ...
        'target_speed_mps', speed_mps, ...
        'cross_time_s', 0, ...
        'duration_s', duration_s);
    pos_lla = lla_from_ne(lat0, lon0, ...
        scfg.scene_center_n_m + lane_offset_m, scfg.scene_center_e_m, ...
        rand_range(prof.alt_range));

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

    tgt = create_target(tid, prof.type_code, affiliation, pos_lla, ...
        [0, speed_mps, 0], rand_range(prof.rcs_range), 'CV', [], target_options);
    tgt.group_id = 'parallel_eastbound';
    tgt.parallel_lane_index = tid;
    tgt.parallel_lane_spacing_m = 1.02 * max([scfg.min_approach_distance, ...
        scfg.min_track_separation_m, scfg.track_spacing_m]);
    tgt.relative_path = relative_path;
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
