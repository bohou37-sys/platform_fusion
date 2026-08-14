function indices = select_display_indices(frame_idx, max_history_steps, max_points)
%SELECT_DISPLAY_INDICES 生成有界尾迹的显示索引，不影响完整仿真历史。
%   frame_idx 是当前仿真步；max_history_steps 限制尾迹跨度；max_points
%   限制一次写入图形对象的顶点数。最后一个点始终为当前帧。

    if nargin < 2 || isempty(max_history_steps) || ~isfinite(max_history_steps)
        max_history_steps = frame_idx;
    end
    if nargin < 3 || isempty(max_points) || isnan(max_points)
        max_points = 500;
    end

    frame_idx = max(1, round(frame_idx));
    max_history_steps = max(1, round(max_history_steps));
    first_idx = max(1, frame_idx - max_history_steps + 1);
    indices = first_idx:frame_idx;

    if isinf(max_points)
        return;
    end
    max_points = max(2, round(max_points));

    if numel(indices) > max_points
        % 均匀抽样同时保留窗口两端，严格不超过 max_points。
        indices = unique(round(linspace(first_idx, frame_idx, max_points)));
    end
end
