function snapshot = memory_snapshot()
% MEMORY_SNAPSHOT 读取当前 MATLAB 进程的内存快照。
%
% 输出字段单位均为字节；当当前平台不支持 memory 函数时，available=false，
% 调用方仍可继续运行，不会因诊断功能中断仿真。

    snapshot = struct( ...
        'available', false, ...
        'matlab_bytes', NaN, ...
        'available_array_bytes', NaN, ...
        'max_array_bytes', NaN, ...
        'physical_memory_bytes', NaN, ...
        'error_message', '');

    try
        [user_memory, system_memory] = memory;
        snapshot.available = isfield(user_memory, 'MemUsedMATLAB');
        if isfield(user_memory, 'MemUsedMATLAB')
            snapshot.matlab_bytes = double(user_memory.MemUsedMATLAB);
        end
        if isfield(user_memory, 'MemAvailableAllArrays')
            snapshot.available_array_bytes = double(user_memory.MemAvailableAllArrays);
        end
        if isfield(user_memory, 'MaxPossibleArrayBytes')
            snapshot.max_array_bytes = double(user_memory.MaxPossibleArrayBytes);
        end
        if isfield(system_memory, 'PhysicalMemory')
            physical_memory = system_memory.PhysicalMemory;
            if isstruct(physical_memory) && isfield(physical_memory, 'Total')
                snapshot.physical_memory_bytes = double(physical_memory.Total);
            elseif isnumeric(physical_memory) && isscalar(physical_memory)
                snapshot.physical_memory_bytes = double(physical_memory);
            end
        end
    catch me
        snapshot.error_message = me.message;
    end
end
