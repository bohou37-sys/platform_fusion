function result = compute_t2ta_rmse(logs, ground_truth, true_id, options)
% COMPUTE_T2TA_RMSE 计算实际参与 T2TA 关联的历史平台状态位置 RMSE。
%
% 仅纳入 status='correct' 且 association_confirmed=true 的事件。
% 真值在 packet.sample_time 处线性插值；平台位置直接读取关联阶段记录的
% platform_assoc_pos_ecef，绝不使用报文到达时刻的 1 Hz 空间快照。

if nargin < 4 || isempty(options)
    options = struct();
end

result = empty_result(true_id);
required_fields = {'time', 'sample_time', 'true_id', 'ground_id', 'platform_id', ...
    'status', 'association_confirmed', 'platform_assoc_pos_ecef'};

if ~isstruct(logs) || isempty(logs)
    result.message = '微观日志为空。';
    return;
end
missing_fields = required_fields(~isfield(logs, required_fields));
if ~isempty(missing_fields)
    result.message = sprintf('旧日志缺少精确 RMSE 字段: %s。请重新运行仿真。', ...
        strjoin(missing_fields, ', '));
    return;
end
if ~isstruct(ground_truth) || ...
        ~isfield(ground_truth, 'target_info') || ...
        ~isfield(ground_truth, 'target_traj') || ...
        isempty(ground_truth.target_info) || isempty(ground_truth.target_traj)
    result.message = '真值结构缺少 target_info 或 target_traj。';
    return;
end
if ~isfield(ground_truth.target_info, 'id')
    result.message = '真值 target_info 缺少 id 字段。';
    return;
end

truth_ids = arrayfun(@safe_truth_id, ground_truth.target_info);
target_index = find(truth_ids == true_id, 1, 'first');
if isempty(target_index) || target_index > numel(ground_truth.target_traj)
    result.message = sprintf('真值中未找到目标 T%d。', true_id);
    return;
end
[truth_time, truth_position, truth_ok] = prepare_truth_trajectory( ...
    ground_truth.target_traj(target_index));
if ~truth_ok
    result.message = sprintf('目标 T%d 的真值轨迹无有效位置样本。', true_id);
    return;
end

target_mask = arrayfun(@safe_event_true_id, logs) == true_id;
target_logs = logs(target_mask);
if isempty(target_logs)
    result.message = sprintf('日志中没有目标 T%d 的事件。', true_id);
    return;
end

sample_times = arrayfun(@safe_scalar_sample_time, target_logs);
arrival_times = arrayfun(@safe_scalar_arrival_time, target_logs);
[~, order] = sortrows([sample_times(:), arrival_times(:)], [1, 2]);
target_logs = target_logs(order);
sample_times = sample_times(order);

max_gap_s = resolve_max_gap(options, sample_times);
sample_template = struct( ...
    'arrival_time', NaN, ...
    'sample_time', NaN, ...
    'ground_id', -1, ...
    'platform_id', -1, ...
    'platform_pos_ecef', [NaN NaN NaN], ...
    'truth_pos_ecef', [NaN NaN NaN], ...
    'error_ecef', [NaN NaN NaN], ...
    'position_error_m', NaN, ...
    'segment_id', 0);
samples = repmat(sample_template, 1, 0);

segment_id = 0;
state_ground_ids = zeros(1, 0);
state_qualified = false(1, 0);
state_platform_ids = zeros(1, 0);
state_sample_times = zeros(1, 0);
state_segment_ids = zeros(1, 0);
candidate_count = 0;

for event_index = 1:numel(target_logs)
    event = target_logs(event_index);
    is_correct = ischar(event.status) || isstring(event.status);
    is_correct = is_correct && strcmp(char(event.status), 'correct');
    is_confirmed = safe_confirmation_value(event.association_confirmed);
    ground_id = safe_scalar_ground_id(event);
    platform_id = safe_scalar_platform_id(event);
    sample_time = safe_scalar_sample_time(event);
    arrival_time = safe_scalar_arrival_time(event);
    platform_position = normalize_position(event.platform_assoc_pos_ecef);

    state_index = find(state_ground_ids == ground_id, 1, 'first');
    if isempty(state_index) && ground_id > 0
        state_ground_ids(end + 1) = ground_id; %#ok<AGROW>
        state_qualified(end + 1) = false; %#ok<AGROW>
        state_platform_ids(end + 1) = -1; %#ok<AGROW>
        state_sample_times(end + 1) = NaN; %#ok<AGROW>
        state_segment_ids(end + 1) = 0; %#ok<AGROW>
        state_index = numel(state_ground_ids);
    end

    is_candidate = is_correct && is_confirmed && ...
        ground_id > 0 && platform_id > 0;
    if ~is_candidate
        if ~isempty(state_index)
            state_qualified(state_index) = false;
        end
        continue;
    end
    candidate_count = candidate_count + 1;

    truth_position_at_sample = interpolate_truth_position( ...
        truth_time, truth_position, sample_time);
    if ~isfinite(sample_time) || ~isfinite(arrival_time) || ...
            sample_time > arrival_time + 1e-9 || ...
            any(~isfinite(platform_position)) || ...
            any(~isfinite(truth_position_at_sample))
        state_qualified(state_index) = false;
        continue;
    end

    continues_segment = state_qualified(state_index) && ...
        platform_id == state_platform_ids(state_index) && ...
        sample_time >= state_sample_times(state_index) && ...
        (sample_time - state_sample_times(state_index)) <= max_gap_s;
    if ~continues_segment
        segment_id = segment_id + 1;
        state_segment_ids(state_index) = segment_id;
    end

    error_ecef = platform_position - truth_position_at_sample;
    sample = sample_template;
    sample.arrival_time = arrival_time;
    sample.sample_time = sample_time;
    sample.ground_id = ground_id;
    sample.platform_id = platform_id;
    sample.platform_pos_ecef = platform_position;
    sample.truth_pos_ecef = truth_position_at_sample;
    sample.error_ecef = error_ecef;
    sample.position_error_m = norm(error_ecef);
    sample.segment_id = state_segment_ids(state_index);
    samples(end + 1) = sample; %#ok<AGROW>

    state_qualified(state_index) = true;
    state_platform_ids(state_index) = platform_id;
    state_sample_times(state_index) = sample_time;
end

result.available = true;
result.samples = samples;
result.valid_count = numel(samples);
result.skipped_count = candidate_count - result.valid_count;
if isempty(samples)
    result.message = sprintf('目标 T%d 没有可用于精确 RMSE 的确认正确样本。', true_id);
    return;
end

segment_template = struct( ...
    'ground_id', -1, ...
    'platform_id', -1, ...
    'start_arrival_time', NaN, ...
    'end_arrival_time', NaN, ...
    'start_sample_time', NaN, ...
    'end_sample_time', NaN, ...
    'sample_count', 0, ...
    'rmse_m', NaN);
segments = repmat(segment_template, 1, 0);
segment_ids = unique([samples.segment_id], 'stable');
for index = 1:numel(segment_ids)
    in_segment = [samples.segment_id] == segment_ids(index);
    segment_samples = samples(in_segment);
    errors = reshape([segment_samples.error_ecef], 3, [])';

    segment = segment_template;
    segment.ground_id = segment_samples(1).ground_id;
    segment.platform_id = segment_samples(1).platform_id;
    segment.start_arrival_time = segment_samples(1).arrival_time;
    segment.end_arrival_time = segment_samples(end).arrival_time;
    segment.start_sample_time = segment_samples(1).sample_time;
    segment.end_sample_time = segment_samples(end).sample_time;
    segment.sample_count = numel(segment_samples);
    segment.rmse_m = sqrt(mean(sum(errors.^2, 2)));
    segments(end + 1) = segment; %#ok<AGROW>
end

all_errors = reshape([samples.error_ecef], 3, [])';
result.segments = segments;
result.total_rmse_m = sqrt(mean(sum(all_errors.^2, 2)));
result.message = sprintf('精确 RMSE 有效样本 %d 个，跳过 %d 个。', ...
    result.valid_count, result.skipped_count);
end

function result = empty_result(true_id)
result = struct( ...
    'true_id', true_id, ...
    'available', false, ...
    'message', '', ...
    'samples', struct([]), ...
    'segments', struct([]), ...
    'valid_count', 0, ...
    'skipped_count', 0, ...
    'total_rmse_m', NaN);
end

function [time, position, ok] = prepare_truth_trajectory(trajectory)
time = [];
position = [];
ok = false;
if ~isstruct(trajectory) || ~isfield(trajectory, 'time') || ...
        ~isfield(trajectory, 'pos_ecef') || ...
        ~isnumeric(trajectory.time) || ~isnumeric(trajectory.pos_ecef)
    return;
end

time = double(trajectory.time(:)');
position = double(trajectory.pos_ecef);
if size(position, 1) ~= 3 && size(position, 2) == 3
    position = position';
end
if size(position, 1) ~= 3
    return;
end
sample_count = min(numel(time), size(position, 2));
time = time(1:sample_count);
position = position(:, 1:sample_count);
valid = isfinite(time) & all(isfinite(position), 1);
time = time(valid);
position = position(:, valid);
if isempty(time)
    return;
end
[time, sort_index] = sort(time);
position = position(:, sort_index);
[time, unique_index] = unique(time, 'stable');
position = position(:, unique_index);
ok = ~isempty(time);
end

function position = interpolate_truth_position(time, truth_position, sample_time)
position = [NaN NaN NaN];
if ~isfinite(sample_time) || isempty(time) || ...
        sample_time < time(1) || sample_time > time(end)
    return;
end
if numel(time) == 1
    if abs(sample_time - time(1)) <= eps(max(1, abs(time(1))))
        position = truth_position(:, 1)';
    end
    return;
end
position = interp1(time, truth_position', sample_time, 'linear', NaN);
position = normalize_position(position);
end

function max_gap_s = resolve_max_gap(options, sample_times)
max_gap_s = NaN;
if isstruct(options) && isfield(options, 'max_gap_s') && ...
        isscalar(options.max_gap_s) && isfinite(options.max_gap_s) && ...
        options.max_gap_s > 0
    max_gap_s = double(options.max_gap_s);
end
if isfinite(max_gap_s)
    return;
end

valid_times = unique(sample_times(isfinite(sample_times)));
gaps = diff(valid_times);
gaps = gaps(gaps > 0);
if isempty(gaps)
    max_gap_s = Inf;
else
    max_gap_s = median(gaps) * 1.1 + 1e-9;
end
end

function value = safe_scalar_sample_time(event)
value = NaN;
if isfield(event, 'sample_time') && isnumeric(event.sample_time) && ...
        isscalar(event.sample_time)
    value = double(event.sample_time);
end
end

function value = safe_event_true_id(event)
value = NaN;
if isfield(event, 'true_id') && isnumeric(event.true_id) && ...
        isscalar(event.true_id) && isfinite(event.true_id)
    value = double(event.true_id);
end
end

function value = safe_truth_id(target_info)
value = NaN;
if isfield(target_info, 'id') && isnumeric(target_info.id) && ...
        isscalar(target_info.id) && isfinite(target_info.id)
    value = double(target_info.id);
end
end

function value = safe_scalar_arrival_time(event)
value = NaN;
if isfield(event, 'time') && isnumeric(event.time) && isscalar(event.time)
    value = double(event.time);
end
end

function value = safe_scalar_platform_id(event)
value = -1;
if isfield(event, 'platform_id') && isnumeric(event.platform_id) && ...
        isscalar(event.platform_id) && isfinite(event.platform_id)
    value = double(event.platform_id);
end
end

function value = safe_scalar_ground_id(event)
value = -1;
if isfield(event, 'ground_id') && isnumeric(event.ground_id) && ...
        isscalar(event.ground_id) && isfinite(event.ground_id)
    value = double(event.ground_id);
end
end

function confirmed = safe_confirmation_value(value)
confirmed = false;
if islogical(value) && isscalar(value)
    confirmed = value;
elseif isnumeric(value) && isscalar(value) && isfinite(value)
    confirmed = value ~= 0;
end
end

function position = normalize_position(value)
position = [NaN NaN NaN];
if isnumeric(value) && numel(value) == 3
    position = double(reshape(value, 1, 3));
end
end
