function [system_tracks, platform_tracks, identity, threat, diagnostics] = ...
        compact_runtime_history_frame(system_tracks, platform_tracks, identity, threat, diagnostics)
% COMPACT_RUNTIME_HISTORY_FRAME 生成 GUI 回放和离线评估所需的轻量历史快照。
%
% 在线融合、识别和威胁模块在当前帧需要完整中间量；但将这些对象逐帧保存到
% results 会把传感器证据、D-S 中间量和重复航迹长期累积。这里仅保留下游
% 指标、回放和结果窗口实际读取的字段，不影响当前帧的融合决策。

    system_tracks = compact_tracks(system_tracks);
    platform_tracks = compact_tracks(platform_tracks);
    identity = compact_identity(identity);
    threat = compact_threat(threat);
    diagnostics = compact_diagnostics(diagnostics);
end

function snapshots = compact_tracks(tracks)
    template = struct('id', 0, 'time', NaN, 'pos_ecef', nan(1, 3), ...
        'vel_ecef', nan(1, 3), 'cov', nan(6, 6), 'status', '', ...
        'source', '', 'target_id_true', 0, 'type_code', 0, ...
        'affiliation', -1, 'quality', NaN);
    snapshots = repmat(template, size(tracks));
    for index = 1:numel(tracks)
        snapshots(index).id = scalar_number(tracks(index), 'id', 0);
        snapshots(index).time = scalar_number(tracks(index), 'time', NaN);
        snapshots(index).pos_ecef = vector_value(tracks(index), 'pos_ecef', 3);
        snapshots(index).vel_ecef = vector_value(tracks(index), 'vel_ecef', 3);
        snapshots(index).cov = matrix_value(tracks(index), 'cov', 6, 6);
        snapshots(index).status = text_value(tracks(index), 'status');
        snapshots(index).source = text_value(tracks(index), 'source');
        snapshots(index).target_id_true = scalar_number(tracks(index), ...
            'target_id_true', 0);
        snapshots(index).type_code = scalar_number(tracks(index), ...
            'type_code', 0);
        snapshots(index).affiliation = scalar_number(tracks(index), ...
            'affiliation', -1);
        snapshots(index).quality = scalar_number(tracks(index), 'quality', NaN);
    end
end

function snapshots = compact_identity(identity)
    template = struct('id', 0, 'affil', 0, 'type_code', 0, 'label', '', ...
        'model_name', '', 'conf', NaN, 'iff_code', -1, 'military', '', ...
        'recognition_v2', [], 'recognitionTruth_v2', []);
    snapshots = repmat(template, size(identity));
    for index = 1:numel(identity)
        snapshots(index).id = scalar_number(identity(index), 'id', 0);
        snapshots(index).affil = scalar_number(identity(index), 'affil', 0);
        snapshots(index).type_code = scalar_number(identity(index), ...
            'type_code', 0);
        snapshots(index).label = text_value(identity(index), 'label');
        snapshots(index).model_name = text_value(identity(index), 'model_name');
        snapshots(index).conf = scalar_number(identity(index), 'conf', NaN);
        snapshots(index).iff_code = scalar_number(identity(index), 'iff_code', -1);
        snapshots(index).military = text_value(identity(index), 'military');
        snapshots(index).recognition_v2 = field_value(identity(index), ...
            'recognition_v2', []);
        snapshots(index).recognitionTruth_v2 = field_value(identity(index), ...
            'recognitionTruth_v2', []);
    end
end

function snapshots = compact_threat(threat)
    factor_template = struct('type', 0, 'friendfoe', 0, 'military', 0, ...
        'interClass', 0, 'distance', 0, 'speed', 0, 'altitude', 0, ...
        'attackAngle', 0);
    template = struct('id', 0, 'level', 0, 'score', NaN, 'tau_s', NaN, ...
        'alert', '', 'factors', factor_template, 'range_m', NaN, ...
        'speed_ms', NaN, 'heading_deg', NaN, 'closing_rate', NaN, ...
        'level_label', '', 'F_vector', [], 'rank', [], 'threatRanking', []);
    snapshots = repmat(template, size(threat));
    for index = 1:numel(threat)
        snapshots(index).id = scalar_number(threat(index), 'id', 0);
        snapshots(index).level = scalar_number(threat(index), 'level', 0);
        snapshots(index).score = scalar_number(threat(index), 'score', NaN);
        snapshots(index).tau_s = scalar_number(threat(index), 'tau_s', NaN);
        snapshots(index).alert = text_value(threat(index), 'alert');
        snapshots(index).factors = factor_value(threat(index), 'factors', factor_template);
        snapshots(index).range_m = scalar_number(threat(index), 'range_m', NaN);
        snapshots(index).speed_ms = scalar_number(threat(index), 'speed_ms', NaN);
        snapshots(index).heading_deg = scalar_number(threat(index), 'heading_deg', NaN);
        snapshots(index).closing_rate = scalar_number(threat(index), 'closing_rate', NaN);
        snapshots(index).level_label = text_value(threat(index), 'level_label');
        snapshots(index).F_vector = field_value(threat(index), 'F_vector', []);
        snapshots(index).rank = field_value(threat(index), 'rank', []);
        snapshots(index).threatRanking = field_value(threat(index), 'threatRanking', []);
    end
end

function snapshot = compact_diagnostics(diagnostics)
    snapshot = struct('timing', struct('platform_s', NaN, 'system_s', NaN, ...
        'identification_s', NaN, 'threat_s', NaN, 'total_s', NaN), ...
        'memory', field_value(diagnostics, 'memory', struct()));
    if ~isstruct(diagnostics) || ~isfield(diagnostics, 'timing') || ...
            ~isstruct(diagnostics.timing)
        return;
    end
    fields = fieldnames(snapshot.timing);
    for index = 1:numel(fields)
        snapshot.timing.(fields{index}) = scalar_number(diagnostics.timing, ...
            fields{index}, NaN);
    end
end

function value = scalar_number(data, field_name, default_value)
    value = default_value;
    candidate = field_value(data, field_name, []);
    if (isnumeric(candidate) || islogical(candidate)) && isscalar(candidate)
        value = double(candidate);
    end
end

function value = vector_value(data, field_name, length_value)
    value = nan(1, length_value);
    candidate = field_value(data, field_name, []);
    if isnumeric(candidate) && numel(candidate) == length_value
        value = reshape(double(candidate), 1, length_value);
    end
end

function value = matrix_value(data, field_name, row_count, column_count)
    value = nan(row_count, column_count);
    candidate = field_value(data, field_name, []);
    if isnumeric(candidate) && isequal(size(candidate), [row_count, column_count])
        value = double(candidate);
    end
end

function value = text_value(data, field_name)
    value = '';
    candidate = field_value(data, field_name, '');
    if ischar(candidate) || (isstring(candidate) && isscalar(candidate))
        value = char(string(candidate));
    end
end

function value = factor_value(data, field_name, default_value)
    value = default_value;
    candidate = field_value(data, field_name, struct());
    if ~isstruct(candidate)
        return;
    end
    fields = fieldnames(default_value);
    for index = 1:numel(fields)
        value.(fields{index}) = scalar_number(candidate, fields{index}, ...
            default_value.(fields{index}));
    end
end

function value = field_value(data, field_name, default_value)
    value = default_value;
    if isstruct(data) && isfield(data, field_name)
        value = data.(field_name);
    end
end
