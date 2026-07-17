function [ownship, targets, sensor_config] = scenario_crossing_groups20(sim_config, opts)
% SCENARIO_CROSSING_GROUPS20 20目标双组有界垂直交叉场景
%
% 生成两组目标, 每组10批:
%   A组: 相对本机大致自西向东穿越;
%   B组: 相对本机大致自北向南穿越;
%   两组在本机前方的有界会遇区短暂交叉。
%
% 所有目标始终保持在本机前方、EOIR清晰条件30km检测包线内，
% 且位于机载雷达前向方位扇区内。20批目标的敌我属性固定为
% 10敌/10我；民航仅表示目标类型，仍保留其ADS-B等信源特性。

    if nargin < 2
        opts = struct();
    end

    if ~isfield(sim_config, 'ref_lla')
        sim_config.ref_lla = [39.0, 116.0, 0];
    end
    if ~isfield(sim_config, 't_total')
        sim_config.t_total = 300;
    end

    scfg = struct('min_approach_distance', 20, ...
                  'cross_time_s', sim_config.t_total * 0.5, ...
                  'lane_spacing_m', 300, 'longitudinal_spacing_m', 250, ...
                  'own_alt', 8000, 'own_speed', 200, ...
                  'forward_offset_m', 20e3, 'bounded_amplitude_m', 5e3);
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

    lane_spacing = max(scfg.lane_spacing_m, scfg.min_approach_distance * 2);
    longitudinal_spacing = max(scfg.longitudinal_spacing_m, scfg.min_approach_distance * 2);
    amplitude_m = max(scfg.bounded_amplitude_m, longitudinal_spacing * 2);

    % A/B采用半个正弦周期: t=0分别在西侧/北侧, 中段交叉, 结束在东侧/南侧。
    % 通过解析最小距离检查选择横向错位；必要时自动增大航路间隔。
    [lane_offsets_a, lane_offsets_b, longitudinal_offsets] = build_safe_group_layout( ...
        lane_spacing, longitudinal_spacing, amplitude_m, scfg.min_approach_distance);

    % 每组各5敌/5我；两组合计严格为10敌/10我。
    % 民航在本场景中仅是机型类别，不强制使用阵营值3。
    affiliations_a = [1, 2, 1, 2, 1, 2, 1, 2, 1, 2];
    affiliations_b = [2, 1, 2, 1, 2, 1, 2, 1, 2, 1];

    targets = [];
    tid = 0;
    for i = 1:10
        tid = tid + 1;
        targets = [targets, make_group_target(tid, group_a_profiles(i), ...
            affiliations_a(i), lat0, lon0, 'eastbound', lane_offsets_a(i), ...
            longitudinal_offsets(i), amplitude_m, scfg, sim_config.t_total)]; %#ok<AGROW>
    end

    for i = 1:10
        tid = tid + 1;
        targets = [targets, make_group_target(tid, group_b_profiles(i), ...
            affiliations_b(i), lat0, lon0, 'southbound', lane_offsets_b(i), ...
            -longitudinal_offsets(i), amplitude_m, scfg, sim_config.t_total)]; %#ok<AGROW>
    end

    sensor_config = sensor_params();
end

function tgt = make_group_target(tid, prof, affiliation, lat0, lon0, direction, lane_offset, longitudinal_offset, amplitude_m, scfg, duration_s)
    alt = rand_range(prof.alt_range);
    rcs = rand_range(prof.rcs_range);

    if affiliation ~= 1 && affiliation ~= 2
        error('20目标交叉场景的目标必须指定敌方(1)或我方(2)属性');
    end

    relative_path = struct( ...
        'enabled', true, ...
        'direction', direction, ...
        'center_n_m', scfg.forward_offset_m, ...
        'lane_offset_m', lane_offset, ...
        'longitudinal_offset_m', longitudinal_offset, ...
        'amplitude_m', amplitude_m, ...
        'cross_time_s', scfg.cross_time_s, ...
        'duration_s', duration_s);

    % 初始速度与相对轨迹一致，供GUI和导出接口读取。
    vel_ned = initial_velocity_ned(relative_path, scfg.own_speed);
    pos_lla = lla_from_ne(lat0, lon0, initial_north_m(relative_path), ...
        initial_east_m(relative_path), alt);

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

    % 对外保持CV标签，实际由relative_path触发真值层的相对有界轨迹生成。
    % 这样GUI、保存配置和旧版本调用方仍只会看到已支持的运动模型名称。
    tgt = create_target(tid, prof.type_code, affiliation, pos_lla, vel_ned, ...
        rcs, 'CV', [], opts);
    tgt.group_id = direction;
    tgt.relative_path = relative_path;
end

function velocity = initial_velocity_ned(path, own_speed)
    omega = pi / path.duration_s;
    phase = -omega * path.cross_time_s;
    wave_rate = omega * cos(phase);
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
end

function [lane_offsets_a, lane_offsets_b, longitudinal_offsets] = build_safe_group_layout(lane_spacing, longitudinal_spacing, amplitude_m, min_distance_m)
% 在两组垂直交叉航迹中选择布局，保证任意跨组目标对不小于最小间距。
    shift_factors = [0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875];
    for attempt = 1:12
        lane_offsets_a = ((1:10) - 5.5) * lane_spacing;
        longitudinal_offsets = ((1:10) - 5.5) * longitudinal_spacing;
        best_distance_m = -inf;
        best_offsets_b = [];

        for shift_factor = shift_factors
            candidate_offsets_b = lane_offsets_a + lane_spacing * shift_factor;
            distance_m = min_cross_group_distance(lane_offsets_a, candidate_offsets_b, ...
                longitudinal_offsets, -longitudinal_offsets, amplitude_m);
            if distance_m > best_distance_m
                best_distance_m = distance_m;
                best_offsets_b = candidate_offsets_b;
            end
        end

        if best_distance_m >= min_distance_m
            lane_offsets_b = best_offsets_b;
            return;
        end

        % 极端配置下增大布局尺度后重试，保证最小间距仍由场景设置约束。
        lane_spacing = lane_spacing * 1.25;
        longitudinal_spacing = longitudinal_spacing * 1.25;
    end

    error('无法构造满足最小接近距离 %.1fm 的20目标交叉布局', min_distance_m);
end

function min_distance_m = min_cross_group_distance(lane_offsets_a, lane_offsets_b, longitudinal_offsets_a, longitudinal_offsets_b, amplitude_m)
% 半正弦周期内，计算任意A/B目标对的解析最小水平距离。
    min_distance_m = inf;
    for ia = 1:numel(lane_offsets_a)
        for ib = 1:numel(lane_offsets_b)
            east0_m = longitudinal_offsets_a(ia) - lane_offsets_b(ib);
            north0_m = lane_offsets_a(ia) - longitudinal_offsets_b(ib);
            wave = -(east0_m + north0_m) / max(2 * amplitude_m, eps);
            wave = min(1, max(-1, wave));
            distance_m = hypot(east0_m + amplitude_m * wave, ...
                north0_m + amplitude_m * wave);
            min_distance_m = min(min_distance_m, distance_m);
        end
    end
end

function group_profiles = pick_profiles_for_group(profiles, swap_tail)
% 每组10批: 民航6、战斗1、直升1、导弹1、运输/预警二选一。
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
    if ~isstruct(t)
        return;
    end
    fields = fieldnames(t);
    for ii = 1:numel(fields)
        s.(fields{ii}) = t.(fields{ii});
    end
end
