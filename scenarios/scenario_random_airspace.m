function [ownship, targets, sensor_config] = scenario_random_airspace(sim_config, opts)
% SCENARIO_RANDOM_AIRSPACE 随机密集空域仿真场景 (默认场景)
%
% 依据《仿真场景设置》生成:
%   - 在本机探测范围内(默认水平≤80km)随机生成 50~100 批目标;
%   - 对外类型仅使用战斗机/非战斗机/导弹/舰船/其它五类；当前空域档案
%     的物理参照型号可不同，但民航、直升机、运输机和预警机均归为非战斗机。
%   - 除民航外, 敌我属性按 5:5 随机;
%   - 至少存在一组交叉航迹和一组平行贴近航迹
%     (平行间距 = 雷达距离分辨率 × parallel_gap_factor, 大于飞机最小接近距离);
%   - 各目标飞行高度/速度/RCS 范围取自 scenario_target_profiles() (可在GUI中配置);
%   - 运动模型默认 CV。
%
% 输入:
%   sim_config - struct, 仿真配置 (使用 .ref_lla 作为本机/分布中心, .scenario.* 默认值)
%   opts       - struct (可选), 覆盖默认值:
%                .n_targets / .max_range_m / .min_range_m /
%                .range_resolution / .parallel_gap_factor / .profiles /
%                .own_alt / .own_speed
%
% 输出:
%   ownship       - struct, 本机实体
%   targets       - struct数组, 目标实体数组
%   sensor_config - struct, 传感器参数配置

    if nargin < 2
        opts = struct();
    end

    % ===== 读取默认参数 (sim_config.scenario → opts 覆盖) =====
    scfg = struct('n_targets', 100, 'max_range_m', 80e3, 'min_range_m', 1e3, ...
                  'range_resolution', 50, 'min_approach_distance', 20, ...
                  'parallel_gap_factor', 1.0);
    if isfield(sim_config, 'scenario') && isstruct(sim_config.scenario)
        scfg = merge_fields(scfg, sim_config.scenario);
    end
    scfg = merge_fields(scfg, opts);

    n_targets   = max(1, round(getfield_default(scfg, 'n_targets', 100)));
    max_range_m = getfield_default(scfg, 'max_range_m', 80e3);
    min_range_m = getfield_default(scfg, 'min_range_m', 1e3);
    min_approach = getfield_default(scfg, 'min_approach_distance', 20);
    gap_factor   = getfield_default(scfg, 'parallel_gap_factor', 1.0);
    own_alt     = getfield_default(opts, 'own_alt', 8000);
    own_speed   = getfield_default(opts, 'own_speed', 200);

    if isfield(opts, 'profiles')
        profiles = opts.profiles;
    else
        profiles = scenario_target_profiles();
    end

    % 分布中心 (本机水平位置)
    if isfield(sim_config, 'ref_lla')
        lat0 = sim_config.ref_lla(1);
        lon0 = sim_config.ref_lla(2);
    else
        lat0 = 39.0; lon0 = 116.0;
    end

    % ===== 本机 =====
    own_sensors = {'radar', 'eoir', 'esm', 'iff', 'adsb', 'tcas'};
    ownship = create_ownship([lat0, lon0, own_alt], [own_speed, 0, 0], [0, 0, 0], ...
                             own_sensors, 'CV', []);

    % ===== 按比例分配各类型数量 =====
    ratios = [profiles.ratio];
    counts = counts_from_ratios(ratios, n_targets);

    % ===== 生成目标 =====
    targets = [];
    tid = 0;
    for p = 1:numel(profiles)
        prof = profiles(p);
        for c = 1:counts(p)
            tid = tid + 1;
            targets = [targets, make_random_target(tid, prof, lat0, lon0, ...
                min_range_m, max_range_m)]; %#ok<AGROW>
        end
    end

    % ===== 保证: 一组交叉航迹 + 一组平行贴近航迹 =====
    % 通过改写前4个目标的几何关系实现 (保持其类型/属性不变)
    if numel(targets) >= 4
        targets(1) = set_crossing_member(targets(1), lat0, lon0, 40e3,  45, 225, 250, 7000);
        targets(2) = set_crossing_member(targets(2), lat0, lon0, 40e3, 315, 135, 250, 7000);
        gap = min_approach * gap_factor;   % 平行贴近间距 (m, v2: 最小接近距离20m)
        targets(3) = set_parallel_member(targets(3), lat0, lon0, 30e3, 90, 0.0, 240, 8000);
        targets(4) = set_parallel_member(targets(4), lat0, lon0, 30e3, 90, gap, 240, 8000);
    end

    % ===== 传感器参数 =====
    sensor_config = sensor_params();

end

% =====================================================================
% 辅助函数
% =====================================================================

function tgt = make_random_target(tid, prof, lat0, lon0, rmin, rmax)
% 在 [rmin,rmax] 水平距离内随机生成一个该类型目标
    bearing = rand() * 360;                          % 出现方位 (deg, 北起顺时针)
    grange  = rmin + rand() * (rmax - rmin);         % 水平距离 (m)
    d_lat = grange * cosd(bearing) / 111320;
    d_lon = grange * sind(bearing) / (111320 * cosd(lat0));
    lat = lat0 + d_lat;
    lon = lon0 + d_lon;
    alt = rand_range(prof.alt_range);
    pos_lla = [lat, lon, alt];

    speed   = rand_range(prof.speed_range);
    heading = rand() * 360;                           % 航向 (deg)
    vel_ned = [speed * cosd(heading), speed * sind(heading), 0];

    rcs = rand_range(prof.rcs_range);

    % 敌我属性
    if prof.force_civil
        affiliation = 0;                              % 民航目标敌我未知
    elseif rand() < 0.5
        affiliation = 1;                              % 敌方
    else
        affiliation = 2;                              % 我方
    end

    opts = struct();
    opts.type_name  = prof.model_name;
    opts.military   = prof.military;
    opts.interClass = prof.interClass;
    opts.has_adsb   = prof.has_adsb;
    opts.has_iff    = prof.has_adi && (affiliation == 2);  % ADI-out: 友军军机
    opts.is_emitter = prof.is_emitter;
    if prof.is_emitter
        opts.emitter_params = make_emitter_params(prof.key);
    end
    if prof.has_adsb
        opts.icao_code = sprintf('%06X', 10485760 + tid);   % 0xA00000 + id
        opts.callsign  = sprintf('CCA%04d', mod(tid, 10000));
    end

    tgt = create_target(tid, prof.type_code, affiliation, pos_lla, vel_ned, ...
                        rcs, 'CV', [], opts);
end

function tgt = set_crossing_member(tgt, lat0, lon0, grange, appear_brg, head_deg, speed, alt)
% 将目标改写为交叉航迹成员: 在 appear_brg 方位 grange 处, 以 head_deg 航向飞行
    d_lat = grange * cosd(appear_brg) / 111320;
    d_lon = grange * sind(appear_brg) / (111320 * cosd(lat0));
    tgt.pos_lla  = [lat0 + d_lat, lon0 + d_lon, alt];
    tgt.pos_ecef = wgs84_to_ecef(tgt.pos_lla(1), tgt.pos_lla(2), tgt.pos_lla(3));
    tgt.vel_ned  = [speed * cosd(head_deg), speed * sind(head_deg), 0];
    tgt.motion_model = 'CV';
end

function tgt = set_parallel_member(tgt, lat0, lon0, grange, appear_brg, lateral_off, speed, alt)
% 将目标改写为平行贴近航迹成员: 同向北飞, 沿东向偏移 lateral_off (m)
    d_lat = grange * cosd(appear_brg) / 111320;
    d_lon = (grange * sind(appear_brg) + lateral_off) / (111320 * cosd(lat0));
    tgt.pos_lla  = [lat0 + d_lat, lon0 + d_lon, alt];
    tgt.pos_ecef = wgs84_to_ecef(tgt.pos_lla(1), tgt.pos_lla(2), tgt.pos_lla(3));
    tgt.vel_ned  = [speed, 0, 0];          % 同向北飞 → 保持平行
    tgt.motion_model = 'CV';
end

function ep = make_emitter_params(key)
% 按目标类型生成辐射源参数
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

function counts = counts_from_ratios(ratios, n_total)
% 按比例将 n_total 分配为整数数量, 保证总和恰为 n_total
    raw = ratios(:)' / sum(ratios) * n_total;
    counts = floor(raw);
    rem = n_total - sum(counts);
    if rem > 0
        frac = raw - counts;
        [~, order] = sort(frac, 'descend');
        for ii = 1:rem
            idx = order(mod(ii - 1, numel(order)) + 1);
            counts(idx) = counts(idx) + 1;
        end
    end
end

function v = rand_range(rng2)
% 在 [rng2(1), rng2(2)] 区间均匀采样
    v = rng2(1) + rand() * (rng2(2) - rng2(1));
end

function s = merge_fields(s, t)
% 将 t 的字段并入 s (覆盖同名字段)
    if ~isstruct(t); return; end
    f = fieldnames(t);
    for ii = 1:numel(f)
        s.(f{ii}) = t.(f{ii});
    end
end

function v = getfield_default(s, field, default_val)
    if isstruct(s) && isfield(s, field)
        v = s.(field);
    else
        v = default_val;
    end
end
