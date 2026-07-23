function monitor = memory_monitor_sample(monitor, stage, step, sim_time_s)
% MEMORY_MONITOR_SAMPLE 记录一个模块边界的 MATLAB 进程内存快照。

    if nargin < 4
        sim_time_s = NaN;
    end
    if ~isstruct(monitor) || ~isfield(monitor, 'enabled') || ~monitor.enabled
        return;
    end

    snapshot = memory_snapshot();
    record = struct('stage', stage, 'step', step, 'sim_time_s', sim_time_s, ...
        'matlab_mb', bytes_to_mb(snapshot.matlab_bytes), ...
        'delta_from_baseline_mb', NaN, 'delta_from_previous_mb', NaN, ...
        'available_array_mb', bytes_to_mb(snapshot.available_array_bytes));
    if isfield(monitor, 'baseline')
        record.delta_from_baseline_mb = record.matlab_mb - ...
            bytes_to_mb(monitor.baseline.matlab_bytes);
    end
    if ~isempty(monitor.records)
        record.delta_from_previous_mb = record.matlab_mb - monitor.records(end).matlab_mb;
    end
    monitor.records(end + 1, 1) = record;

    if snapshot.available && (~isfield(monitor, 'peak') || ...
            ~monitor.peak.available || snapshot.matlab_bytes > monitor.peak.matlab_bytes)
        monitor.peak = snapshot;
    end
end

function mb = bytes_to_mb(bytes)
    if isempty(bytes) || ~isfinite(bytes)
        mb = NaN;
    else
        mb = double(bytes) / 1024 / 1024;
    end
end
