function memory_monitor_save_checkpoint(monitor, results_dir)
% MEMORY_MONITOR_SAVE_CHECKPOINT 保存最近一次内存采样，供内存异常后追溯。
%
% 文件固定为 results/memory_diagnostics_latest.mat，只保留最新一次运行的
% 小型诊断数据，不保存完整仿真历史，避免诊断本身带来明显内存或磁盘负担。

    if nargin < 2 || isempty(results_dir)
        results_dir = 'results';
    end
    if ~isstruct(monitor) || ~isfield(monitor, 'enabled') || ~monitor.enabled
        return;
    end
    try
        if ~exist(results_dir, 'dir')
            mkdir(results_dir);
        end
        checkpoint = struct('memory_diagnostics_latest', monitor);
        save(fullfile(results_dir, 'memory_diagnostics_latest.mat'), ...
            '-struct', 'checkpoint');
    catch
        % 内存诊断不能因路径、权限或磁盘异常影响仿真主流程。
    end
end
