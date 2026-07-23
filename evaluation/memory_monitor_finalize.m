function report = memory_monitor_finalize(monitor, named_values, diagnostics_history, function_profile)
% MEMORY_MONITOR_FINALIZE 汇总运行时采样、主要结果对象大小和融合模块峰值。

    if nargin < 2 || ~isstruct(named_values)
        named_values = struct();
    end
    if nargin < 3
        diagnostics_history = {};
    end
    if nargin < 4 || ~isstruct(function_profile)
        function_profile = struct('enabled', false, 'reason', '', 'entries', []);
    end

    report = struct();
    report.enabled = isstruct(monitor) && isfield(monitor, 'enabled') && monitor.enabled;
    report.sample_stride = field_or(monitor, 'sample_stride', NaN);
    report.baseline = field_or(monitor, 'baseline', memory_snapshot());
    report.peak = field_or(monitor, 'peak', report.baseline);
    report.records = field_or(monitor, 'records', []);
    report.retained_objects = named_value_sizes(named_values);
    report.fusion_modules = summarize_fusion_modules(diagnostics_history);
    report.function_profile = function_profile;
end

function entries = named_value_sizes(named_values)
    names = fieldnames(named_values);
    entries = repmat(struct('name', '', 'bytes', 0, 'mb', 0), numel(names), 1);
    for idx = 1:numel(names)
        value = named_values.(names{idx}); %#ok<NASGU>
        info = whos('value');
        entries(idx).name = names{idx};
        entries(idx).bytes = info.bytes;
        entries(idx).mb = double(info.bytes) / 1024 / 1024;
    end
    if ~isempty(entries)
        [~, order] = sort([entries.bytes], 'descend');
        entries = entries(order);
    end
end

function modules = summarize_fusion_modules(diagnostics_history)
    names = {'platform', 'system', 'identification', 'threat'};
    modules = repmat(struct('name', '', 'samples', 0, ...
        'max_delta_mb', NaN, 'max_process_mb', NaN), numel(names), 1);
    for n = 1:numel(names)
        modules(n).name = names{n};
        delta_field = [names{n} '_delta_mb'];
        after_field = ['after_' names{n} '_mb'];
        deltas = [];
        process_mb = [];
        for idx = 1:numel(diagnostics_history)
            item = diagnostics_history{idx};
            if ~isstruct(item) || ~isfield(item, 'memory') || ...
                    ~isstruct(item.memory) || ~field_or(item.memory, 'sampled', false)
                continue;
            end
            if isfield(item.memory, delta_field) && isfinite(item.memory.(delta_field))
                deltas(end + 1) = item.memory.(delta_field); %#ok<AGROW>
            end
            if isfield(item.memory, after_field) && isfinite(item.memory.(after_field))
                process_mb(end + 1) = item.memory.(after_field); %#ok<AGROW>
            end
        end
        modules(n).samples = numel(deltas);
        if ~isempty(deltas)
            modules(n).max_delta_mb = max(deltas);
        end
        if ~isempty(process_mb)
            modules(n).max_process_mb = max(process_mb);
        end
    end
end

function value = field_or(data, field_name, default_value)
    value = default_value;
    if isstruct(data) && isfield(data, field_name) && ~isempty(data.(field_name))
        value = data.(field_name);
    end
end
