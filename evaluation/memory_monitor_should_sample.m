function should_sample = memory_monitor_should_sample(monitor, step)
% MEMORY_MONITOR_SHOULD_SAMPLE 判断当前仿真帧是否需要采样。

    should_sample = false;
    if ~isstruct(monitor) || ~isfield(monitor, 'enabled') || ~monitor.enabled
        return;
    end
    if nargin < 2 || ~isfinite(step) || step < 1
        return;
    end
    stride = 100;
    if isfield(monitor, 'sample_stride') && isfinite(monitor.sample_stride)
        stride = max(1, round(monitor.sample_stride));
    end
    should_sample = step == 1 || mod(step - 1, stride) == 0;
end
