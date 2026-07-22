function metrics = compute_pipeline_metrics(ground_truth, results)
% COMPUTE_PIPELINE_METRICS 汇总四个处理模块的性能和仿真评估指标。
%
% 真值仅在本函数中用于离线评估，不参与关联、融合、识别或威胁计算。

    metrics = struct();
    metrics.platform_fusion = empty_track_metrics();
    metrics.system_fusion = empty_track_metrics();
    metrics.identification = empty_identification_metrics();
    metrics.threat = empty_threat_metrics();
    metrics.timing = empty_timing_metrics();

    if nargin < 2 || ~isstruct(results)
        return;
    end

    sim_config = field_or(results, 'sim_config', struct());
    gate_m = evaluation_gate_m(sim_config);
    platform_history = field_or(results, 'platform_tracks_history', {});
    system_history = field_or(results, 'fusion_tracks_history', {});
    identity_history = field_or(results, 'fusion_identity_history', {});
    threat_history = field_or(results, 'fusion_threat_history', {});
    diagnostics_history = field_or(results, 'fusion_diagnostics_history', {});

    metrics.platform_fusion = evaluate_track_stage( ...
        ground_truth, platform_history, gate_m);
    metrics.system_fusion = evaluate_track_stage( ...
        ground_truth, system_history, gate_m);
    metrics.identification = evaluate_identification_stage( ...
        ground_truth, system_history, identity_history, gate_m);
    metrics.threat = evaluate_threat_stage(threat_history);
    metrics.timing = evaluate_timing(diagnostics_history);
end

function metrics = evaluate_track_stage(ground_truth, track_history, gate_m)
    metrics = empty_track_metrics();
    if isempty(ground_truth) || isempty(track_history) || ...
            ~isfield(ground_truth, 'n_targets') || ground_truth.n_targets <= 0
        return;
    end

    n_targets = ground_truth.n_targets;
    seen_targets = false(1, n_targets);
    pos_sq_error = [];
    vel_sq_error = [];
    active_counts = [];

    for k = 1:numel(track_history)
        tracks = track_history{k};
        tracks = published_tracks(tracks);
        active_counts(end + 1) = numel(tracks); %#ok<AGROW>
        for i = 1:numel(tracks)
            metrics.track_samples = metrics.track_samples + 1;
            [target_index, position_error] = match_track_to_truth( ...
                tracks(i), ground_truth, k);
            if isempty(target_index) || position_error > gate_m
                continue;
            end
            metrics.matched_samples = metrics.matched_samples + 1;
            seen_targets(target_index) = true;
            pos_sq_error(end + 1) = position_error ^ 2; %#ok<AGROW>
            if isfield(tracks(i), 'vel_ecef') && ...
                    numel(tracks(i).vel_ecef) == 3
                vel_true = ground_truth.target_traj(target_index).vel_ecef(:, k)';
                vel_sq_error(end + 1) = norm( ...
                    tracks(i).vel_ecef(:)' - vel_true) ^ 2; %#ok<AGROW>
            end
        end
    end

    metrics.truth_targets = n_targets;
    metrics.targets_seen = sum(seen_targets);
    metrics.coverage_pct = 100 * metrics.targets_seen / n_targets;
    if metrics.track_samples > 0
        metrics.match_rate_pct = 100 * metrics.matched_samples / metrics.track_samples;
    end
    if ~isempty(pos_sq_error)
        metrics.position_rmse_m = sqrt(mean(pos_sq_error));
    end
    if ~isempty(vel_sq_error)
        metrics.velocity_rmse_ms = sqrt(mean(vel_sq_error));
    end
    if ~isempty(active_counts)
        metrics.mean_active_tracks = mean(active_counts);
        metrics.max_active_tracks = max(active_counts);
    end
end

function metrics = evaluate_identification_stage(ground_truth, track_history, ...
        identity_history, gate_m)
    metrics = empty_identification_metrics();
    if isempty(ground_truth) || isempty(track_history) || isempty(identity_history)
        return;
    end

    n_steps = min(numel(track_history), numel(identity_history));
    confidences = [];
    for k = 1:n_steps
        tracks = published_tracks(track_history{k});
        identities = identity_history{k};
        if isempty(tracks) || isempty(identities) || ~isfield(identities, 'id')
            continue;
        end
        for i = 1:numel(tracks)
            [target_index, position_error] = match_track_to_truth( ...
                tracks(i), ground_truth, k);
            if isempty(target_index) || position_error > gate_m
                continue;
            end
            id_index = find([identities.id] == tracks(i).id, 1);
            if isempty(id_index)
                continue;
            end
            identity = identities(id_index);
            metrics.evaluated_samples = metrics.evaluated_samples + 1;
            true_info = ground_truth.target_info(target_index);

            type_ok = isfield(identity, 'type_code') && ...
                identity.type_code == true_info.type_code;
            affil_ok = isfield(identity, 'affil') && ...
                identity.affil == true_info.affiliation;
            metrics.type_correct = metrics.type_correct + type_ok;
            metrics.affil_correct = metrics.affil_correct + affil_ok;
            metrics.joint_correct = metrics.joint_correct + (type_ok && affil_ok);
            if isfield(identity, 'conf') && isfinite(identity.conf)
                confidences(end + 1) = identity.conf; %#ok<AGROW>
            end
        end
    end

    if metrics.evaluated_samples > 0
        metrics.type_accuracy_pct = 100 * metrics.type_correct / metrics.evaluated_samples;
        metrics.affil_accuracy_pct = 100 * metrics.affil_correct / metrics.evaluated_samples;
        metrics.joint_accuracy_pct = 100 * metrics.joint_correct / metrics.evaluated_samples;
    end
    if ~isempty(confidences)
        metrics.mean_confidence = mean(confidences);
    end
end

function metrics = evaluate_threat_stage(threat_history)
    metrics = empty_threat_metrics();
    if isempty(threat_history)
        return;
    end

    scores = [];
    for k = 1:numel(threat_history)
        threats = threat_history{k};
        if isempty(threats)
            continue;
        end
        metrics.evaluated_samples = metrics.evaluated_samples + numel(threats);
        for i = 1:numel(threats)
            if isfield(threats(i), 'score') && isfinite(threats(i).score)
                scores(end + 1) = threats(i).score; %#ok<AGROW>
            end
            if isfield(threats(i), 'level') && isfinite(threats(i).level)
                level = round(threats(i).level);
                if level >= 0 && level <= 4
                    metrics.level_counts(level + 1) = ...
                        metrics.level_counts(level + 1) + 1;
                end
            end
        end
    end
    if ~isempty(scores)
        metrics.mean_score = mean(scores);
        metrics.max_score = max(scores);
    end
end

function timing = evaluate_timing(diagnostics_history)
    timing = empty_timing_metrics();
    if isempty(diagnostics_history)
        return;
    end
    stage_fields = {'platform_s', 'system_s', 'identification_s', 'threat_s', 'total_s'};
    for f = 1:numel(stage_fields)
        field_name = stage_fields{f};
        values = [];
        for k = 1:numel(diagnostics_history)
            diagnostic = diagnostics_history{k};
            if ~isstruct(diagnostic) || ~isfield(diagnostic, 'timing') || ...
                    ~isstruct(diagnostic.timing) || ...
                    ~isfield(diagnostic.timing, field_name)
                continue;
            end
            value = diagnostic.timing.(field_name);
            if isfinite(value)
                values(end + 1) = value; %#ok<AGROW>
            end
        end
        timing.(field_name) = timing_statistics(values);
    end
end

function stat = timing_statistics(values)
    stat = struct('calls', 0, 'mean_ms', NaN, 'p95_ms', NaN, 'max_ms', NaN);
    if isempty(values)
        return;
    end
    values_ms = sort(values * 1000);
    stat.calls = numel(values_ms);
    stat.mean_ms = mean(values_ms);
    stat.p95_ms = values_ms(max(1, ceil(0.95 * numel(values_ms))));
    stat.max_ms = max(values_ms);
end

function tracks = published_tracks(tracks)
    if isempty(tracks) || ~isstruct(tracks)
        tracks = [];
        return;
    end
    keep = false(1, numel(tracks));
    for i = 1:numel(tracks)
        if is_fallback_track(tracks(i))
            continue;
        end
        if ~isfield(tracks(i), 'status') || isempty(tracks(i).status)
            keep(i) = true;
            continue;
        end
        status = lower(char(string(tracks(i).status)));
        keep(i) = strcmp(status, 'confirmed') || strcmp(status, 'coasting');
    end
    tracks = tracks(keep);
end

function tf = is_fallback_track(track)
    tf = false;
    if isfield(track, 'source') && ~isempty(track.source)
        tf = strcmpi(char(string(track.source)), 'fallback');
    end
end

function [target_index, position_error] = match_track_to_truth(track, ground_truth, step)
    target_index = [];
    position_error = Inf;
    if ~isfield(track, 'pos_ecef') || numel(track.pos_ecef) ~= 3 || ...
            step < 1 || isempty(ground_truth.target_traj)
        return;
    end
    n_targets = ground_truth.n_targets;
    if step > size(ground_truth.target_traj(1).pos_ecef, 2)
        return;
    end

    target_id = field_or(track, 'target_id_true', 0);
    if isnumeric(target_id) && isscalar(target_id) && target_id > 0
        candidate = find([ground_truth.target_info.id] == target_id, 1);
        if ~isempty(candidate)
            target_index = candidate;
        end
    end
    if isempty(target_index)
        distances = Inf(1, n_targets);
        for i = 1:n_targets
            distances(i) = norm(track.pos_ecef(:)' - ...
                ground_truth.target_traj(i).pos_ecef(:, step)');
        end
        [position_error, target_index] = min(distances);
        return;
    end
    position_error = norm(track.pos_ecef(:)' - ...
        ground_truth.target_traj(target_index).pos_ecef(:, step)');
end

function gate_m = evaluation_gate_m(sim_config)
    gate_m = 5000;
    if isstruct(sim_config) && isfield(sim_config, 'evaluation_gate_m') && ...
            isfinite(sim_config.evaluation_gate_m) && sim_config.evaluation_gate_m > 0
        gate_m = sim_config.evaluation_gate_m;
    end
end

function metrics = empty_track_metrics()
    metrics = struct('truth_targets', 0, 'targets_seen', 0, ...
        'coverage_pct', NaN, 'track_samples', 0, 'matched_samples', 0, ...
        'match_rate_pct', NaN, 'position_rmse_m', NaN, ...
        'velocity_rmse_ms', NaN, 'mean_active_tracks', NaN, ...
        'max_active_tracks', NaN);
end

function metrics = empty_identification_metrics()
    metrics = struct('evaluated_samples', 0, 'type_correct', 0, ...
        'affil_correct', 0, 'joint_correct', 0, ...
        'type_accuracy_pct', NaN, 'affil_accuracy_pct', NaN, ...
        'joint_accuracy_pct', NaN, 'mean_confidence', NaN);
end

function metrics = empty_threat_metrics()
    metrics = struct('evaluated_samples', 0, 'mean_score', NaN, ...
        'max_score', NaN, 'level_counts', zeros(1, 5));
end

function timing = empty_timing_metrics()
    statistic = struct('calls', 0, 'mean_ms', NaN, 'p95_ms', NaN, 'max_ms', NaN);
    timing = struct('platform_s', statistic, 'system_s', statistic, ...
        'identification_s', statistic, 'threat_s', statistic, ...
        'total_s', statistic);
end

function value = field_or(s, field_name, default_value)
    if isstruct(s) && isfield(s, field_name) && ~isempty(s.(field_name))
        value = s.(field_name);
    else
        value = default_value;
    end
end
