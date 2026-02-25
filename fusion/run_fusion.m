function [tracks, identity, threat] = run_fusion(preprocessed, sim_config)
% RUN_FUSION 融合层主调用函数
%
% 执行航迹关联、状态估计、航迹融合、综合识别和威胁评估
%
% 输入:
%   preprocessed - struct数组, 预处理后的量测数据
%   sim_config   - struct, 仿真配置
%
% 输出:
%   tracks   - struct数组, 融合航迹
%   identity - struct数组, 目标识别结果
%   threat   - struct数组, 威胁评估结果

    tracks   = [];
    identity = [];
    threat   = [];

    if isempty(preprocessed)
        return;
    end

    if isstruct(preprocessed) && isfield(preprocessed, 'ground_truth_ref') && isfield(preprocessed, 'step')
        gt = preprocessed.ground_truth_ref;
        step = preprocessed.step;
        n_targets = gt.n_targets;
        tracks = repmat(struct('id', 0, 'time', 0, 'pos_ecef', [], 'vel_ecef', [], 'source', 'placeholder'), 1, n_targets);
        identity = repmat(struct('id', 0, 'label', '未知'), 1, n_targets);
        threat = repmat(struct('id', 0, 'level', 0), 1, n_targets);

        for i = 1:n_targets
            pos_true = gt.target_traj(i).pos_ecef(:, step)';
            vel_true = gt.target_traj(i).vel_ecef(:, step)';
            noise = randn(1, 3) * 80; % 占位噪声 (m)
            tracks(i).id = gt.target_info(i).id;
            tracks(i).time = preprocessed.time;
            tracks(i).pos_ecef = pos_true + noise;
            tracks(i).vel_ecef = vel_true;
            tracks(i).source = 'placeholder';

            identity(i).id = tracks(i).id;
            identity(i).label = '待识别';

            threat(i).id = tracks(i).id;
            threat(i).level = 0;
        end
    end

end
