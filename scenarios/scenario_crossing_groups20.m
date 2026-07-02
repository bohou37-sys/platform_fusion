function [ownship, targets, sensor_config] = scenario_crossing_groups20(sim_config, opts)
% SCENARIO_CROSSING_GROUPS20 20目标双组垂直交叉场景
%
% 生成两组目标, 每组10批:
%   A组: 大致自西向东飞行;
%   B组: 大致自南向北飞行;
%   两组航向近似垂直, 在仿真中段短暂穿越同一交叉空域。
%
% 目标类型比例按《仿真场景设置v2》:
%   民航:战斗机:直升机:导弹:运输机:预警机 = 6:1:1:1:0.5:0.5
% 对20批目标折算为: 12/2/2/2/1/1。
% 最小接近距离按 sim_config.scenario.min_approach_distance, 默认20m。

    if nargin < 2
        opts = struct();
    end

    if ~isfield(sim_config, 'ref_lla')
        sim_config.ref_lla = [39.0, 116.0, 0];
    end

    scfg = struct('min_approach_distance', 20, 'cross_time_s', 120, ...
                  'lane_spacing_m', 300, 'longitudinal_spacing_m', 250, ...
                  'heading_jitter_deg', 3, 'own_alt', 8000, 'own_speed', 200);
    if isfield(sim_config, 'scenario') && isstruct(sim_config.scenario)
        scfg = merge_fields(scfg, sim_config.scenario);
    end
    scfg = merge_fields(scfg, opts);

    profiles = scenario_target_profiles();
    lat0 = sim_config.ref_lla(1);
    lon0 = sim_config.ref_lla(2);

    own_sensors = {'radar', 'eoir', 'esm', 'iff', 'adsb', 'tcas'};
    ownship = create_ownship([lat0, lon0, scfg.own_alt], [scfg.own_speed, 0, 0], ...
        [0, 0, 0], own_sensors, 'CV', []);

    group_a_profiles = pick_profiles_for_group(profiles, false);
    group_b_profiles = pick_profiles_for_group(profiles, true);

    targets = [];
    tid = 0;
    lane_spacing = max(scfg.lane_spacing_m, scfg.min_approach_distance * 2);
    longitudinal_spacing = max(scfg.longitudinal_spacing_m, scfg.min_approach_distance * 2);

    lane_offsets = ((1:10) - 5.5) * lane_spacing;
    longitudinal_offsets = ((1:10) - 5.5) * longitudinal_spacing;

    for i = 1:10
        tid = tid + 1;
        prof = group_a_profiles(i);
        targets = [targets, make_group_target(tid, prof, lat0, lon0, ...
            'eastbound', lane_offsets(i), longitudinal_offsets(i), scfg)]; %#ok<AGROW>
    end

    for i = 1:10
        tid = tid + 1;
        prof = group_b_profiles(i);
        targets = [targets, make_group_target(tid, prof, lat0, lon0, ...
            'northbound', lane_offsets(i), -longitudinal_offsets(i), scfg)]; %#ok<AGROW>
    end

    sensor_config = sensor_params();
end

function tgt = make_group_target(tid, prof, lat0, lon0, direction, lane_offset, longitudinal_offset, scfg)
    speed = rand_range(prof.speed_range);
    alt = rand_range(prof.alt_range);
    rcs = rand_range(prof.rcs_range);

    if strcmp(direction, 'eastbound')
        nominal_heading = 90;
        east0 = -speed * scfg.cross_time_s + longitudinal_offset;
        north0 = lane_offset;
    else
        nominal_heading = 0;
        east0 = lane_offset;
        north0 = -speed * scfg.cross_time_s + longitudinal_offset;
    end

    heading = nominal_heading + (rand() * 2 - 1) * scfg.heading_jitter_deg;
    vel_ned = [speed * cosd(heading), speed * sind(heading), 0];
    pos_lla = lla_from_ne(lat0, lon0, north0, east0, alt);

    if prof.force_civil
        affiliation = 3;
    elseif rand() < 0.5
        affiliation = 1;
    else
        affiliation = 2;
    end

    opts = struct();
    opts.type_name = prof.model_name;
    opts.has_adsb = prof.has_adsb;
    opts.has_iff = prof.has_adi && (affiliation == 2);
    opts.is_emitter = prof.is_emitter;
    if prof.is_emitter
        opts.emitter_params = make_emitter_params(prof.key);
    end
    if prof.has_adsb
        opts.icao_code = sprintf('%06X', 10485760 + tid);
        opts.callsign = sprintf('CCA%04d', mod(tid, 10000));
    end

    tgt = create_target(tid, prof.type_code, affiliation, pos_lla, vel_ned, ...
        rcs, 'CV', [], opts);
    tgt.group_id = direction;
end

function group_profiles = pick_profiles_for_group(profiles, swap_tail)
% 每组10批: 民航6、战斗1、直升1、导弹1、运输/预警二选一。
% 两组合计即 v2 比例对应的20批分配: 12/2/2/2/1/1。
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
    lat = lat0 + north_m / 111320;
    lon = lon0 + east_m / (111320 * cosd(lat0));
    lla = [lat, lon, alt_m];
end

function ep = make_emitter_params(key)
    ep = struct();
    switch key
        case 'fighter'
            ep.freq = 9.4e9;  ep.pri = 500e-6;  ep.pw = 1e-6;  ep.emitter_type = 'airborne_radar';
        case 'awacs'
            ep.freq = 3.0e9;  ep.pri = 1000e-6; ep.pw = 5e-6;  ep.emitter_type = 'aew_radar';
        otherwise
            ep.freq = 9.0e9;  ep.pri = 800e-6;  ep.pw = 2e-6;  ep.emitter_type = 'radar';
    end
end

function v = rand_range(range2)
    v = range2(1) + rand() * (range2(2) - range2(1));
end

function s = merge_fields(s, t)
    if ~isstruct(t); return; end
    f = fieldnames(t);
    for ii = 1:numel(f)
        s.(f{ii}) = t.(f{ii});
    end
end
