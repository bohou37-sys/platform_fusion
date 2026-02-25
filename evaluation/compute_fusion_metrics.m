function metrics = compute_fusion_metrics(ground_truth, fusion_tracks_history, sim_config)
% COMPUTE_FUSION_METRICS 计算融合结果评估指标 (RMSE)
%
% 输入:
%   ground_truth          - struct, 真相数据
%   fusion_tracks_history - cell数组, 每步融合航迹
%   sim_config            - struct, 仿真配置
%
% 输出:
%   metrics - struct:
%     .per_track - struct数组, 每个航迹RMSE
%     .overall_rmse_m - 全局RMSE

    metrics = struct();
    metrics.per_track = [];
    metrics.overall_rmse_m = NaN;

    %#ok<*NASGU>
    ref_lla = sim_config.ref_lla;

    if isempty(ground_truth) || isempty(fusion_tracks_history)
        return;
    end

    n_steps = length(fusion_tracks_history);
    n_targets = ground_truth.n_targets;

    rmse_list = NaN(1, n_targets);
    per_track = repmat(struct('id', 0, 'rmse_m', NaN), 1, n_targets);

    for ti = 1:n_targets
        tid = ground_truth.target_info(ti).id;
        errs = [];
        for k = 1:n_steps
            tracks = fusion_tracks_history{k};
            if isempty(tracks)
                continue;
            end
            idx = find([tracks.id] == tid, 1);
            if isempty(idx)
                continue;
            end
            pos_est = tracks(idx).pos_ecef;
            pos_true = ground_truth.target_traj(ti).pos_ecef(:, k)';
            err_vec = pos_est - pos_true;
            errs(end+1) = norm(err_vec); %#ok<AGROW>
        end

        per_track(ti).id = tid;
        if ~isempty(errs)
            per_track(ti).rmse_m = sqrt(mean(errs.^2));
            rmse_list(ti) = per_track(ti).rmse_m;
        end
    end

    metrics.per_track = per_track;
    if any(~isnan(rmse_list))
        metrics.overall_rmse_m = mean(rmse_list(~isnan(rmse_list)));
    end
end
