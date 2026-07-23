function monitor = memory_monitor_init(memory_config)
% MEMORY_MONITOR_INIT 创建轻量级进程内存采样器。
% 采样记录的是 MATLAB 进程占用，适合发现历史数据或持久状态的持续增长。

    if nargin < 1 || ~isstruct(memory_config)
        memory_config = struct();
    end

    enabled = field_or(memory_config, 'enabled', true);
    sample_stride = field_or(memory_config, 'sample_stride', 100);
    if ~isfinite(sample_stride) || sample_stride < 1
        sample_stride = 100;
    end

    baseline = memory_snapshot();
    empty_record = struct('stage', '', 'step', 0, 'sim_time_s', 0, ...
        'matlab_mb', NaN, 'delta_from_baseline_mb', NaN, ...
        'delta_from_previous_mb', NaN, 'available_array_mb', NaN);
    monitor = struct( ...
        'enabled', logical(enabled), ...
        'sample_stride', round(sample_stride), ...
        'baseline', baseline, ...
        'peak', baseline, ...
        'records', repmat(empty_record, 0, 1));
end

function value = field_or(data, field_name, default_value)
    value = default_value;
    if isstruct(data) && isfield(data, field_name) && ~isempty(data.(field_name))
        value = data.(field_name);
    end
end
