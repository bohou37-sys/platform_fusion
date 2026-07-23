function report = memory_function_profile(action, state)
% MEMORY_FUNCTION_PROFILE 控制 MATLAB 函数级内存剖析并整理热点。
%
% 用法:
%   state = memory_function_profile('start', true);
%   ... 待诊断的代码 ...
%   report = memory_function_profile('stop', state);
%
% 函数级剖析会增加运行时间和内存，仅建议在复现内存问题时显式开启。

    if nargin < 2
        state = struct();
    end
    report = empty_report();
    action = lower(char(action));

    switch action
        case 'start'
            requested = islogical(state) || isnumeric(state);
            if ~requested || ~logical(state)
                report.reason = '未启用函数级内存剖析';
                return;
            end
            try
                status = profile('status');
                if isfield(status, 'ProfilerStatus') && strcmpi(status.ProfilerStatus, 'on')
                    report.reason = 'MATLAB 剖析器已被其他任务占用，未覆盖其会话';
                    return;
                end
                profile clear;
                profile('-memory', 'on');
                profile on;
                report.enabled = true;
                report.reason = '';
            catch me
                report.reason = sprintf('无法启动函数级内存剖析: %s', me.message);
            end

        case 'stop'
            if ~isstruct(state) || ~isfield(state, 'enabled') || ~state.enabled
                if isstruct(state) && isfield(state, 'reason')
                    report.reason = state.reason;
                end
                return;
            end
            try
                profile off;
                info = profile('info');
                report = profile_info_to_report(info);
                profile clear;
            catch me
                report.reason = sprintf('无法读取函数级内存剖析结果: %s', me.message);
            end

        otherwise
            error('memory_function_profile:InvalidAction', ...
                '不支持的操作: %s。仅支持 start 或 stop。', action);
    end
end

function report = empty_report()
    empty_entry = struct('function_name', '', 'file_name', '', 'calls', 0, ...
        'allocated_mb', 0, 'freed_mb', 0, 'peak_mb', 0);
    report = struct('enabled', false, 'reason', '', ...
        'entries', repmat(empty_entry, 0, 1));
end

function report = profile_info_to_report(info)
    report = empty_report();
    report.enabled = true;
    if ~isstruct(info) || ~isfield(info, 'FunctionTable') || isempty(info.FunctionTable)
        report.reason = 'MATLAB 未返回函数级内存统计';
        return;
    end

    functions = info.FunctionTable;
    entries = repmat(struct('function_name', '', 'file_name', '', 'calls', 0, ...
        'allocated_mb', 0, 'freed_mb', 0, 'peak_mb', 0), numel(functions), 1);
    for idx = 1:numel(functions)
        item = functions(idx);
        entries(idx).function_name = field_text(item, 'CompleteName');
        entries(idx).file_name = field_text(item, 'FileName');
        entries(idx).calls = field_number(item, 'NumCalls');
        entries(idx).allocated_mb = bytes_to_mb(field_number(item, 'TotalMemAllocated'));
        entries(idx).freed_mb = bytes_to_mb(field_number(item, 'TotalMemFreed'));
        entries(idx).peak_mb = bytes_to_mb(field_number(item, 'PeakMem'));
    end

    weights = [[entries.peak_mb]' [entries.allocated_mb]'];
    [~, order] = sortrows(-weights, [1 2]);
    report.entries = entries(order);
end

function value = field_text(data, field_name)
    value = '';
    if isfield(data, field_name) && ~isempty(data.(field_name))
        value = char(data.(field_name));
    end
end

function value = field_number(data, field_name)
    value = 0;
    if isfield(data, field_name) && ~isempty(data.(field_name))
        value = double(data.(field_name));
    end
end

function mb = bytes_to_mb(bytes)
    if isempty(bytes) || ~isfinite(bytes)
        mb = 0;
    else
        mb = double(bytes) / 1024 / 1024;
    end
end
