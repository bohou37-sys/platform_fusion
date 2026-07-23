function local_track_id = sensor_local_track_id(ground_truth, sensor_type, target_id)
% SENSOR_LOCAL_TRACK_ID 维护各传感器内部稳定的本地航迹批号。
% 每个传感器在首次检测到一个真实目标时分配下一个本地批号；之后即使
% 目标暂时未被检测，重新出现时仍使用原批号。传感器之间编号空间独立，
% 因此相同真实目标在不同传感器中的批号可不同。
%
% 调用 sensor_local_track_id(ground_truth, '__reset__', 0) 开始新仿真。
% 真值 target_id 只在本仿真器内部维护这份“正确本地起批”映射，不会
% 透传到平台融合决策；平台侧只接收 local_track_id。

    persistent state
    local_track_id = 0;

    sensor_key = lower(char(string(sensor_type)));
    if strcmp(sensor_key, '__reset__')
        state = struct('sensor_keys', {{}}, 'target_ids', {{}}, ...
            'local_track_ids', {{}}, 'next_track_ids', []);
        return;
    end

    if ~is_valid_target_id(ground_truth, target_id)
        return;
    end
    if isempty(state)
        sensor_local_track_id(ground_truth, '__reset__', 0);
    end

    sensor_index = find(strcmp(state.sensor_keys, sensor_key), 1);
    if isempty(sensor_index)
        sensor_index = numel(state.sensor_keys) + 1;
        state.sensor_keys{sensor_index} = sensor_key;
        state.target_ids{sensor_index} = zeros(1, 0);
        state.local_track_ids{sensor_index} = zeros(1, 0);
        state.next_track_ids(sensor_index) = 1;
    end

    target_ids = state.target_ids{sensor_index};
    target_index = find(target_ids == target_id, 1);
    if isempty(target_index)
        local_track_id = state.next_track_ids(sensor_index);
        state.next_track_ids(sensor_index) = local_track_id + 1;
        state.target_ids{sensor_index}(end + 1) = target_id;
        state.local_track_ids{sensor_index}(end + 1) = local_track_id;
    else
        local_track_id = state.local_track_ids{sensor_index}(target_index);
    end
end

function valid = is_valid_target_id(ground_truth, target_id)
    valid = isstruct(ground_truth) && isnumeric(target_id) && ...
        isscalar(target_id) && isfinite(target_id) && target_id > 0;
end
