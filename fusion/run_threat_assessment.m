function threat = run_threat_assessment(system_tracks, identity, ownship_state, sim_config)
% run_threat_assessment
% Threat assessment wrapper using the v2 threat assessment module.

    ensure_recognition_v2_path();

    cfg = recognition_v2_config();
    if nargin >= 4 && isstruct(sim_config) && isfield(sim_config, 'recognition_v2')
        cfg = merge_struct(cfg, sim_config.recognition_v2);
    end

    if isstruct(sim_config) && isfield(sim_config, 'reset_tracks') && sim_config.reset_tracks
        updateThreatRanking('reset');
    end

    n = numel(system_tracks);
    if n == 0
        threat = [];
        return;
    end

    threat = repmat(empty_threat(), 1, n);

    own_pos = get_field_default(ownship_state, 'pos_ecef', [0, 0, 0]);
    own_vel = get_field_default(ownship_state, 'vel_ecef', [0, 0, 0]);

    for i = 1:n
        track = system_tracks(i);
        threat(i).id = get_field_default(track, 'id', i);

        rel_pos = get_field_default(track, 'pos_ecef', [0, 0, 0]) - own_pos;
        rel_vel = get_field_default(track, 'vel_ecef', [0, 0, 0]) - own_vel;
        range_m = norm(rel_pos);
        speed_ms = norm(get_field_default(track, 'vel_ecef', [0, 0, 0]));
        closing_rate = -dot(rel_pos, rel_vel) / max(1, range_m);

        threat(i).range_m = range_m;
        threat(i).speed_ms = speed_ms;
        threat(i).closing_rate = closing_rate;
        threat(i).tau_s = range_m / max(1, closing_rate);

        [sensorData, ~, threatConfig] = build_recognition_input_v2( ...
            track, struct(), sim_config, ownship_state);
        rec = recognition_from_identity(identity, i);
        recConf = recognition_conf_from_identity(identity, i);

        try
            [thr_v2, mid_v2] = threat_assessment_v2( ...
                rec, ...
                threatConfig, ...
                sensorData, ...
                recConf, ...
                cfg.MaxThreatAge);
        catch ME
            warning('v2 threat assessment failed (track=%d): %s', threat(i).id, ME.message);
            [thr_v2, mid_v2] = fallback_threat(track, rec, recConf, sensorData, threatConfig, cfg.MaxThreatAge);
        end

        threat(i).level_label = char(string(thr_v2.level));
        threat(i).level = level_code_from_v2(thr_v2.level, thr_v2.score);
        threat(i).score = max(0, min(1, thr_v2.score));
        threat(i).alert = alert_from_level(threat(i).level);
        threat(i).F_vector = thr_v2.F_vector;
        threat(i).rank = get_field_default(thr_v2, 'rank', []);
        threat(i).threatRanking = get_field_default(thr_v2, 'threatRanking', []);
        threat(i).threat_intermediate_v2 = mid_v2;
        threat(i).factors = factors_from_intermediate(mid_v2);
    end
end

function threat = empty_threat()
    threat = struct( ...
        'id', 0, ...
        'level', 0, ...
        'score', 0, ...
        'tau_s', Inf, ...
        'alert', 'none', ...
        'factors', struct('type',0,'friendfoe',0,'military',0,'interClass',0, ...
                          'distance',0,'speed',0,'altitude',0,'attackAngle',0), ...
        'range_m', 0, ...
        'speed_ms', 0, ...
        'heading_deg', 0, ...
        'closing_rate', 0, ...
        'level_label', '无威胁', ...
        'F_vector', [], ...
        'rank', [], ...
        'threatRanking', [], ...
        'threat_intermediate_v2', []);
end

function ensure_recognition_v2_path()
    fusionDir = fileparts(mfilename('fullpath'));
    addpath(fullfile(fusionDir, 'recognition_v2'), '-begin');
end

function rec = recognition_from_identity(identity, idx)
    if idx <= numel(identity) && isfield(identity(idx), 'recognition_v2') && ...
            ~isempty(identity(idx).recognition_v2)
        rec = identity(idx).recognition_v2;
        return;
    end

    rec = struct();
    rec.batch = get_field_default(identity(idx), 'id', []);
    rec.time = [];
    rec.type = v2_type_from_type_code(get_field_default(identity(idx), 'type_code', 0));
    rec.friendfoe = v2_friendfoe_from_affil(get_field_default(identity(idx), 'affil', 0));
    rec.military = v2_military_from_identity(identity(idx));
    rec.interClass = inter_class_from_type(rec.type);
end

function recConf = recognition_conf_from_identity(identity, idx)
    if idx <= numel(identity) && isfield(identity(idx), 'recognitionConf_v2') && ...
            ~isempty(identity(idx).recognitionConf_v2)
        recConf = identity(idx).recognitionConf_v2;
        return;
    end

    conf = get_field_default(identity(idx), 'conf', 0.5);
    recConf = struct('batch', get_field_default(identity(idx), 'id', []), ...
        'time', [], 'type', conf, 'friendfoe', conf, ...
        'military', conf, 'interClass', conf);
end

function typeCode = v2_type_from_type_code(typeCodeOld)
    switch typeCodeOld
        case 1
            typeCode = 1;
        case 4
            typeCode = 3;
        case {2, 3, 5, 6, 7, 8}
            typeCode = 2;
        case 9
            typeCode = 4;
        otherwise
            typeCode = 0;
    end
end

function friendfoe = v2_friendfoe_from_affil(affil)
    switch affil
        case 1
            friendfoe = 1;
        case 2
            friendfoe = 2;
        otherwise
            friendfoe = 0;
    end
end

function military = v2_military_from_identity(id)
    if isstruct(id) && isfield(id, 'military')
        switch char(string(id.military))
            case '军用'
                military = 1;
                return;
            case '民用'
                military = 2;
                return;
        end
    end

    if isstruct(id) && isfield(id, 'affil') && id.affil == 3
        military = 2;
    elseif isstruct(id) && isfield(id, 'affil') && any(id.affil == [1, 2])
        military = 1;
    else
        military = 0;
    end
end

function interClass = inter_class_from_type(typeCode)
    switch typeCode
        case {1, 2, 3}
            interClass = 1;
        case 4
            interClass = 2;
        otherwise
            interClass = 0;
    end
end

function [thr, mid] = fallback_threat(track, rec, recConf, sensorData, threatConfig, MaxThreatAge)
    [thr, mid] = threat_assessment_v2(rec, threatConfig, sensorData, recConf, MaxThreatAge);
    if ~isfield(thr, 'score') || isempty(thr.score)
        speed = norm(get_field_default(track, 'vel_ecef', [0, 0, 0]));
        thr.score = max(0, min(1, speed / 500));
        thr.level = classifyThreatLevel(thr.score);
        thr.F_vector = thr.score;
    end
end

function code = level_code_from_v2(levelLabel, score)
    label = char(string(levelLabel));
    if strcmp(label, '无威胁') || score <= 0
        code = 0;
    elseif strcmp(label, '低威胁') || strcmp(label, '中低威胁')
        code = 1;
    elseif strcmp(label, '中威胁')
        code = 2;
    elseif strcmp(label, '中高威胁')
        code = 3;
    else
        code = 4;
    end
end

function alert = alert_from_level(level)
    if level <= 1
        alert = 'none';
    elseif level == 2
        alert = 'advisory';
    elseif level == 3
        alert = 'warning';
    else
        alert = 'critical';
    end
end

function factors = factors_from_intermediate(mid)
    factors = struct('type',0,'friendfoe',0,'military',0,'interClass',0, ...
        'distance',0,'speed',0,'altitude',0,'attackAngle',0);

    if ~isstruct(mid)
        return;
    end

    pairs = { ...
        'type', 'typeUtility'; ...
        'friendfoe', 'friendfoeUtility'; ...
        'military', 'militaryUtility'; ...
        'interClass', 'interClassUtility'; ...
        'distance', 'distanceUtility'; ...
        'speed', 'speedUtility'; ...
        'altitude', 'altitudeUtility'; ...
        'attackAngle', 'attackAngleUtility'};

    for i = 1:size(pairs, 1)
        outField = pairs{i, 1};
        midField = pairs{i, 2};
        if isfield(mid, midField) && ~isempty(mid.(midField))
            factors.(outField) = mid.(midField);
        end
    end
end

function value = get_field_default(s, field, defaultValue)
    if isstruct(s) && isfield(s, field) && ~isempty(s.(field))
        value = s.(field);
    else
        value = defaultValue;
    end
end

function out = merge_struct(base, override)
    out = base;
    if ~isstruct(override)
        return;
    end

    names = fieldnames(override);
    for i = 1:numel(names)
        name = names{i};
        if isfield(out, name) && isstruct(out.(name)) && isstruct(override.(name))
            out.(name) = merge_struct(out.(name), override.(name));
        else
            out.(name) = override.(name);
        end
    end
end
