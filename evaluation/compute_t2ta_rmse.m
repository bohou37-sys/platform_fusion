function result = compute_t2ta_rmse(logs, ground_truth, true_id, options)
% COMPUTE_T2TA_RMSE 计算实际参与 T2TA 关联的历史平台状态位置 RMSE。
%
% 职责：
%   从物理目标—雷达站的完整逐包事件流中识别“纯净确认正确帧”。事件只要
%   地面侧或平台侧涉及该物理目标就进入断点判断；同一站、同一报文帧内必须
%   恰有一个最终确认正确事件，且不得同时存在建立中错联或确认错联。只有
%   纯净帧才按数据链物理sample_time在线性真值轨迹上插值，并与当时正式生效
%   平台位置计算三维误差。v5读取effective_platform_assoc_pos_ecef；旧日志
%   仅在身份一致时回退platform_assoc_pos_ecef，候选不同于生效时禁止串用。
%
% 输入：
%   logs         - T2TA微观事件struct数组；正式地面身份是
%                  (station_id,station_track_id)，旧日志允许ground_id；
%   ground_truth - 含target_info/target_traj的真值结构，位置单位m；
%   true_id      - 待评估物理目标ID；
%   options      - 可选标量struct，`.max_gap_s`控制连续RMSE段最大采样间隔。
%
% 输出：
%   result       - 含available/message/samples/segments/station_summaries、
%                  valid_count/skipped_count和total_rmse_m的标量struct。
%
% 口径与边界：
%   1. 不使用报文到达时刻的1 Hz空间快照替代关联历史状态；
%   2. 不允许调用方先删除错联/拒绝事件，否则这些真实断点无法终止RMSE段；
%   3. 不同站、地面批号切换、平台批号切换、包序号不连续、采样时间超间隔、
%      平台位置缺失以及任何非纯净帧都会强制结束当前段；
%   4. 一条错联事件可同时影响两个物理目标页面，但原始事件不复制，且界面只
%      统一标为“错联”，不引入出向/入向角色；
%   5. 旧日志缺精确字段时安全降级并返回说明，不伪造RMSE。

if nargin < 4 || isempty(options)
    options = struct();
end

result = empty_result(true_id);
required_fields = {'sample_time', 'true_id', 'status', ...
    'platform_assoc_pos_ecef'};

if ~isstruct(logs) || isempty(logs)
    result.message = '微观日志为空。';
    return;
end
missing_fields = required_fields(~isfield(logs, required_fields));
if ~isfield(logs, 'arrival_time') && ~isfield(logs, 'time')
    missing_fields{end + 1} = 'arrival_time/time';
end
if ~isfield(logs, 'station_track_id') && ~isfield(logs, 'ground_id')
    missing_fields{end + 1} = 'station_track_id/ground_id';
end
if ~isfield(logs, 'effective_platform_id') && ~isfield(logs, 'platform_id')
    missing_fields{end + 1} = 'effective_platform_id/platform_id';
end
if ~isfield(logs, 'effective_association_confirmed') && ...
        ~isfield(logs, 'association_confirmed')
    missing_fields{end + 1} = ...
        'effective_association_confirmed/association_confirmed';
end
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

% 物理目标RMSE必须采用双侧事件归属。若“T4地面航迹→T3平台航迹”发生
% 错联，该事件虽然ground true_id不是T3，却必须进入T3事件流并切断T3的
% 连续正确阶段。布尔筛选只纳入原始事件一次，不会增加总体统计事件数。
target_mask = arrayfun(@(event) ...
    event_involves_true_target(event, true_id), logs);
target_logs = logs(target_mask);
if isempty(target_logs)
    result.message = sprintf('日志中没有目标 T%d 的事件。', true_id);
    return;
end

sample_times = arrayfun(@safe_scalar_sample_time, target_logs);
arrival_times = arrayfun(@safe_scalar_arrival_time, target_logs);
station_ids = arrayfun(@safe_scalar_station_id, target_logs);
station_track_ids = arrayfun(@safe_scalar_station_track_id, target_logs);
packet_sequences = arrayfun(@safe_scalar_packet_sequence, target_logs);
[~, order] = sortrows([station_ids(:), sample_times(:), ...
    packet_sequences(:), arrival_times(:), station_track_ids(:)], ...
    [1, 2, 3, 4, 5]);
target_logs = target_logs(order);
sample_times = sample_times(order);

max_gap_s = resolve_max_gap(options, sample_times);
sample_template = struct( ...
    'arrival_time', NaN, ...
    'sample_time', NaN, ...
    'packet_sequence', -1, ...
    'station_id', 1, ...
    'ground_id', -1, ...
    'station_track_id', -1, ...
    'platform_id', -1, ...
    'platform_pos_ecef', [NaN NaN NaN], ...
    'truth_pos_ecef', [NaN NaN NaN], ...
    'error_ecef', [NaN NaN NaN], ...
    'position_error_m', NaN, ...
    'segment_id', 0);
samples = repmat(sample_template, 1, 0);

segment_id = 0;
state_station_ids = zeros(1, 0);
state_ground_ids = zeros(1, 0);
state_qualified = false(1, 0);
state_platform_ids = zeros(1, 0);
state_sample_times = zeros(1, 0);
state_packet_sequences = zeros(1, 0);
state_segment_ids = zeros(1, 0);
candidate_count = 0;

% 按“站号+报文序号”逐帧结算。旧日志没有合法报文序号时，退化为站号+
% sample_time。以帧为单位处理非常关键：若同一帧一条重复站内航迹确认正确、
% 另一条却发生错联，不能只保留正确事件后仍把前后两段错误地连成连续RMSE。
event_index = 1;
while event_index <= numel(target_logs)
    frame_end = event_index;
    while frame_end < numel(target_logs) && same_rmse_frame( ...
            target_logs(event_index), target_logs(frame_end + 1))
        frame_end = frame_end + 1;
    end
    frame_logs = target_logs(event_index:frame_end);
    frame_station_id = safe_scalar_station_id(frame_logs(1));
    station_state_mask = state_station_ids == frame_station_id;

    confirmed_correct_mask = arrayfun( ...
        @event_is_confirmed_correct_for_rmse, frame_logs);
    wrong_mask = arrayfun(@event_is_wrong_for_rmse, frame_logs);
    candidate_count = candidate_count + sum(confirmed_correct_mask);

    % “确认正确时间段”采用目标—站级纯净口径：同一帧必须只有一个最终确认
    % 正确关联，同时不得出现任何建立中/确认错联。只有拒绝/未知而没有确认
    % 正确、多条确认正确或确认正确与错联并存，都不是可连续统计的纯净帧。
    clean_frame = sum(confirmed_correct_mask) == 1 && ~any(wrong_mask);
    if ~clean_frame
        state_qualified(station_state_mask) = false;
        event_index = frame_end + 1;
        continue;
    end

    event = frame_logs(find(confirmed_correct_mask, 1, 'first'));
    ground_id = safe_scalar_ground_id(event);
    station_id = safe_scalar_station_id(event);
    station_track_id = safe_scalar_station_track_id(event);
    if ground_id <= 0
        ground_id = station_track_id;
    end
    platform_id = safe_scalar_effective_platform_id(event);
    sample_time = safe_scalar_sample_time(event);
    arrival_time = safe_scalar_arrival_time(event);
    packet_sequence = safe_scalar_packet_sequence(event);
    platform_position = t2ta_effective_platform_state(event);

    state_index = find(state_station_ids == station_id & ...
        state_ground_ids == station_track_id, 1, 'first');
    if isempty(state_index) && station_track_id > 0
        state_station_ids(end + 1) = station_id; %#ok<AGROW>
        state_ground_ids(end + 1) = station_track_id; %#ok<AGROW>
        state_qualified(end + 1) = false; %#ok<AGROW>
        state_platform_ids(end + 1) = -1; %#ok<AGROW>
        state_sample_times(end + 1) = NaN; %#ok<AGROW>
        state_packet_sequences(end + 1) = -1; %#ok<AGROW>
        state_segment_ids(end + 1) = 0; %#ok<AGROW>
        state_index = numel(state_ground_ids);
    end
    station_state_mask = state_station_ids == station_id;

    truth_position_at_sample = interpolate_truth_position( ...
        truth_time, truth_position, sample_time);
    if isempty(state_index) || ground_id <= 0 || platform_id <= 0 || ...
            ~isfinite(sample_time) || ~isfinite(arrival_time) || ...
            sample_time > arrival_time + 1e-9 || ...
            any(~isfinite(platform_position)) || ...
            any(~isfinite(truth_position_at_sample))
        state_qualified(station_state_mask) = false;
        event_index = frame_end + 1;
        continue;
    end

    sequence_continues = state_packet_sequences(state_index) <= 0 || ...
        packet_sequence <= 0 || ...
        packet_sequence == state_packet_sequences(state_index) + 1;
    continues_segment = state_qualified(state_index) && ...
        platform_id == state_platform_ids(state_index) && ...
        sample_time > state_sample_times(state_index) && ...
        sequence_continues && ...
        (sample_time - state_sample_times(state_index)) <= max_gap_s;
    if ~continues_segment
        segment_id = segment_id + 1;
        state_segment_ids(state_index) = segment_id;
    end

    error_ecef = platform_position - truth_position_at_sample;
    sample = sample_template;
    sample.arrival_time = arrival_time;
    sample.sample_time = sample_time;
    sample.packet_sequence = packet_sequence;
    sample.station_id = station_id;
    sample.ground_id = ground_id;
    sample.station_track_id = station_track_id;
    sample.platform_id = platform_id;
    sample.platform_pos_ecef = platform_position;
    sample.truth_pos_ecef = truth_position_at_sample;
    sample.error_ecef = error_ecef;
    sample.position_error_m = norm(error_ecef);
    sample.segment_id = state_segment_ids(state_index);
    samples(end + 1) = sample; %#ok<AGROW>

    % 当前物理目标在本站本帧只有一个纯净确认正确假设；旧地面批号即使以后
    % 再次出现，也必须重新开段，不能跨越批号接管或中间断点恢复旧段。
    state_qualified(station_state_mask) = false;
    state_qualified(state_index) = true;
    state_platform_ids(state_index) = platform_id;
    state_sample_times(state_index) = sample_time;
    state_packet_sequences(state_index) = packet_sequence;
    event_index = frame_end + 1;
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
    'station_id', 1, ...
    'ground_id', -1, ...
    'station_track_id', -1, ...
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
    segment.station_id = segment_samples(1).station_id;
    segment.ground_id = segment_samples(1).ground_id;
    segment.station_track_id = segment_samples(1).station_track_id;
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
result.station_summaries = summarize_station_rmse(samples);
result.message = sprintf('精确 RMSE 有效样本 %d 个，跳过 %d 个。', ...
    result.valid_count, result.skipped_count);
end

function result = empty_result(true_id)
% EMPTY_RESULT 构造字段固定的不可用RMSE结果。
%
% 输入true_id为目标ID；输出available=false的标量struct，数值统计为0/NaN，
% 样本、分段和分站摘要为空。所有提前返回路径共用该模板。
result = struct( ...
    'true_id', true_id, ...
    'available', false, ...
    'message', '', ...
    'samples', struct([]), ...
    'segments', struct([]), ...
    'station_summaries', struct([]), ...
    'valid_count', 0, ...
    'skipped_count', 0, ...
    'total_rmse_m', NaN);
end

function [time, position, ok] = prepare_truth_trajectory(trajectory)
% PREPARE_TRUTH_TRAJECTORY 清洗并排序单目标真值时间—位置序列。
%
% 输入trajectory需含time和pos_ecef；输出升序唯一time、对应3×N ECEF(m)及
% 可用标志ok。兼容3×N/N×3，丢弃非有限点和重复时刻，不插值或外推。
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
% INTERPOLATE_TRUTH_POSITION 在物理采样时刻线性插值三维ECEF真值位置。
%
% 输入time为升序秒向量、truth_position为3×N(m)、sample_time单位s；输出
% 1×3位置。采样越界或数据不足时返回NaN，不执行外推。
position = [NaN NaN NaN];
if ~isfinite(sample_time) || isempty(time) || ...
        sample_time < time(1) || sample_time > time(end)
    return;
end
if isscalar(time)
    if abs(sample_time - time(1)) <= eps(max(1, abs(time(1))))
        position = truth_position(:, 1)';
    end
    return;
end
position = interp1(time, truth_position', sample_time, 'linear', NaN);
position = normalize_position(position);
end

function max_gap_s = resolve_max_gap(options, sample_times)
% RESOLVE_MAX_GAP 解析RMSE连续分段的最大采样时间间隔。
%
% 输入为可选配置和候选采样时刻；输出正标量秒。合法options.max_gap_s优先，
% 否则使用有效采样间隔中位数×1.1；不足两个时刻时返回Inf。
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
% SAFE_SCALAR_SAMPLE_TIME 读取有限性稍后统一校验的数值采样时刻。
%
% 输入单事件；输出double标量，字段缺失或非标量时NaN。单位s。
value = NaN;
if isfield(event, 'sample_time') && isnumeric(event.sample_time) && ...
        isscalar(event.sample_time)
    value = double(event.sample_time);
end
end

function value = safe_truth_id(target_info)
% SAFE_TRUTH_ID 读取真值目标信息ID，非法时返回NaN供目标查找跳过。
value = NaN;
if isfield(target_info, 'id') && isnumeric(target_info.id) && ...
        isscalar(target_info.id) && isfinite(target_info.id)
    value = double(target_info.id);
end
end

function value = safe_scalar_arrival_time(event)
% SAFE_SCALAR_ARRIVAL_TIME 读取报文到达时刻并兼容旧time字段。
%
% 正式arrival_time有限时优先；否则读取time；两者均非法返回NaN。单位s。
value = NaN;
if isfield(event, 'arrival_time') && isnumeric(event.arrival_time) && ...
        isscalar(event.arrival_time) && isfinite(event.arrival_time)
    value = double(event.arrival_time);
elseif isfield(event, 'time') && isnumeric(event.time) && isscalar(event.time)
    value = double(event.time);
end
end

function involved = event_involves_true_target(event, true_id)
% EVENT_INVOLVES_TRUE_TARGET 判断事件地面侧或任一平台侧是否涉及目标。
%
% 输入：
%   event   - 单条正式或兼容旧版T2TA微观事件；
%   true_id - 当前计算RMSE的物理目标正整数真值ID。
%
% 输出：
%   involved- logical标量。true_id、platform_true_id或
%             effective_platform_true_id任一合法值等于true_id时返回true。
%
% 关键约束：
%   该函数只扩大“断点事件”的可见范围。真正进入RMSE的样本仍必须通过
%   confirmed_correct及最终确认校验，因此平台侧涉及目标的错联事件只负责切段，
%   不会被错误纳入位置误差平均。候选平台与最终平台可能不同，两个真值字段均
%   检查，确保同站冲突结算期间不漏掉受影响目标。
involved = false;
if ~isnumeric(true_id) || ~isscalar(true_id) || ...
        ~isfinite(true_id) || true_id <= 0
    return;
end
field_names = {'true_id', 'platform_true_id', ...
    'effective_platform_true_id'};
for field_index = 1:numel(field_names)
    name = field_names{field_index};
    if ~isfield(event, name)
        continue;
    end
    value = event.(name);
    if isnumeric(value) && isscalar(value) && isfinite(value) && ...
            value == true_id
        involved = true;
        return;
    end
end
end

function value = safe_scalar_packet_sequence(event)
% SAFE_SCALAR_PACKET_SEQUENCE 读取数据链报文序号并提供旧日志回退。
%
% 输入：
%   event - 单条T2TA微观事件。
%
% 输出：
%   value - 合法正整数报文序号；字段缺失、非有限、非正或非标量时返回-1。
%
% 边界：
%   正式多链路日志使用(station_id,packet_sequence)定义一次站级报文帧；旧
%   日志返回-1后由same_rmse_frame按sample_time分帧，不从数组下标猜序号。
value = -1;
if isfield(event, 'packet_sequence') && ...
        isnumeric(event.packet_sequence) && ...
        isscalar(event.packet_sequence) && isfinite(event.packet_sequence) && ...
        event.packet_sequence > 0
    value = round(double(event.packet_sequence));
end
end

function same = same_rmse_frame(first_event, second_event)
% SAME_RMSE_FRAME 判断两条事件是否属于同一雷达站的同一数据链报文帧。
%
% 输入：
%   first_event/second_event - 两条已经按站号、采样时刻和报文序号排序的
%                              T2TA微观事件。
%
% 输出：
%   same - logical标量。同站且正式报文序号相同返回true；任一事件没有合法
%          序号时，退化为有限sample_time在1e-9 s容差内相同。
%
% 关键约束：
%   不使用arrival_time分帧，因为不同链路时延会改变到达时刻；站号始终是
%   身份的一部分，绝不把不同雷达站恰好同序号的报文合成一帧。
same = false;
if safe_scalar_station_id(first_event) ~= ...
        safe_scalar_station_id(second_event)
    return;
end
first_sequence = safe_scalar_packet_sequence(first_event);
second_sequence = safe_scalar_packet_sequence(second_event);
if first_sequence > 0 && second_sequence > 0
    same = first_sequence == second_sequence;
    return;
end
first_time = safe_scalar_sample_time(first_event);
second_time = safe_scalar_sample_time(second_event);
same = isfinite(first_time) && isfinite(second_time) && ...
    abs(first_time - second_time) <= 1e-9;
end

function correct = event_is_confirmed_correct_for_rmse(event)
% EVENT_IS_CONFIRMED_CORRECT_FOR_RMSE 判断事件能否成为严格RMSE候选。
%
% 输入：
%   event - 单条规范化或旧版T2TA微观事件。
%
% 输出：
%   correct - 仅当最终判定为confirmed_correct时返回true。
%
% 兼容顺序：
%   正式日志优先读取decision_outcome，确保同站冲突结算后的降级状态不会被
%   旧association_confirmed反向覆盖；旧日志没有该字段时，才联合status和
%   最终/旧确认字段恢复确认正确语义。
outcome = safe_decision_outcome(event);
if ~isempty(outcome)
    correct = strcmp(outcome, 'confirmed_correct') && ...
        safe_effective_confirmation(event);
    return;
end
status = safe_status_text(event);
correct = strcmp(status, 'correct') && safe_effective_confirmation(event);
end

function wrong = event_is_wrong_for_rmse(event)
% EVENT_IS_WRONG_FOR_RMSE 判断同帧是否存在会打断纯净正确段的错联。
%
% 输入：
%   event - 单条规范化或旧版T2TA微观事件。
%
% 输出：
%   wrong - 建立中错联或确认错联均为true；门限拒绝、确认未知和正确事件为
%           false。任何true都会使该目标—站级整帧退出RMSE并强制切段。
outcome = safe_decision_outcome(event);
if ~isempty(outcome)
    wrong = strcmp(outcome, 'establishing_wrong') || ...
        strcmp(outcome, 'confirmed_wrong');
    return;
end
wrong = strcmp(safe_status_text(event), 'false_alarm');
end

function outcome = safe_decision_outcome(event)
% SAFE_DECISION_OUTCOME 读取正式互斥判决类别，缺失或空值返回空字符向量。
%
% 本函数只做文本规范化，不依据真值重新判定。支持char和string标量；其他
% 类型、空文本或缺字段均返回''，由调用方进入旧schema兼容路径。
outcome = '';
if ~isfield(event, 'decision_outcome')
    return;
end
value = event.decision_outcome;
if isstring(value) && isscalar(value)
    value = char(value);
end
if ischar(value) && ~isempty(strtrim(value))
    outcome = strtrim(value);
end
end

function status = safe_status_text(event)
% SAFE_STATUS_TEXT 读取旧日志correct/false_alarm状态，非法时返回空文本。
status = '';
if ~isfield(event, 'status')
    return;
end
value = event.status;
if isstring(value) && isscalar(value)
    value = char(value);
end
if ischar(value)
    status = strtrim(value);
end
end

function confirmed = safe_effective_confirmation(event)
% SAFE_EFFECTIVE_CONFIRMATION 读取同站冲突结算后的最终确认状态。
%
% 正式schema只要存在effective_association_confirmed就必须以其为准，即使值
% 为false也不能回退旧字段；旧日志缺该字段时才读取association_confirmed。
confirmed = false;
if isfield(event, 'effective_association_confirmed')
    confirmed = safe_confirmation_value( ...
        event.effective_association_confirmed);
elseif isfield(event, 'association_confirmed')
    confirmed = safe_confirmation_value(event.association_confirmed);
end
end

function value = safe_scalar_platform_id(event)
% SAFE_SCALAR_PLATFORM_ID 读取平台航迹批号，缺失或非法时返回-1。
value = -1;
if isfield(event, 'platform_id') && isnumeric(event.platform_id) && ...
        isscalar(event.platform_id) && isfinite(event.platform_id)
    value = double(event.platform_id);
end
end

function value = safe_scalar_ground_id(event)
% SAFE_SCALAR_GROUND_ID 读取旧ground_id兼容批号，缺失或非法时返回-1。
value = -1;
if isfield(event, 'ground_id') && isnumeric(event.ground_id) && ...
        isscalar(event.ground_id) && isfinite(event.ground_id)
    value = double(event.ground_id);
end
end

function value = safe_scalar_effective_platform_id(event)
% SAFE_SCALAR_EFFECTIVE_PLATFORM_ID 读取最终生效的平台航迹批号。
%
% 输入：
%   event - 单条T2TA微观事件。
%
% 输出：
%   value - 正式effective_platform_id为合法正值时优先；否则回退旧
%           platform_id；两者均非法时返回-1。
%
% 边界：
%   该回退只兼容旧日志。事件是否最终确认正确仍由decision_outcome和
%   effective_association_confirmed独立控制，候选platform_id不能自行变成
%   生效关联，也不能让已降级的同站冲突重新进入RMSE。
if isfield(event, 'effective_platform_id') && ...
        isnumeric(event.effective_platform_id) && ...
        isscalar(event.effective_platform_id) && ...
        isfinite(event.effective_platform_id) && ...
        event.effective_platform_id > 0
    value = double(event.effective_platform_id);
    return;
end
value = safe_scalar_platform_id(event);
end

function value = safe_scalar_station_track_id(event)
% SAFE_SCALAR_STATION_TRACK_ID 读取本站航迹批号并兼容schema v2的ground_id。
%
% 输入：
%   event - 单条T2TA微观事件。
%
% 输出：
%   value - 合法有限数值批号；正式字段缺失时回退ground_id，仍缺失则-1。
if isfield(event, 'station_track_id') && ...
        isnumeric(event.station_track_id) && ...
        isscalar(event.station_track_id) && isfinite(event.station_track_id)
    value = double(event.station_track_id);
else
    value = safe_scalar_ground_id(event);
end
end

function value = safe_scalar_station_id(event)
% SAFE_SCALAR_STATION_ID 读取雷达站编号并为旧单站日志提供确定性回退。
%
% 输入：
%   event - 单条T2TA微观事件。
%
% 输出：
%   value - 合法正整数站号；schema v2以前没有station_id时返回1，明确表示
%           “旧单站兼容站”，而不是从source字符串猜测。
value = 1;
if isfield(event, 'station_id') && isnumeric(event.station_id) && ...
        isscalar(event.station_id) && isfinite(event.station_id) && ...
        event.station_id >= 1
    value = round(double(event.station_id));
end
end

function summaries = summarize_station_rmse(samples)
% SUMMARIZE_STATION_RMSE 按雷达站汇总确认正确样本的三维位置RMSE。
%
% 输入：
%   samples   - 已通过时间、位置和确认状态校验的RMSE样本数组。
%
% 输出：
%   summaries - 1×N struct数组，字段station_id、sample_count和rmse_m，按
%               station_id升序排列。空输入返回带字段空结构数组。
template = struct('station_id', 0, 'sample_count', 0, 'rmse_m', NaN);
summaries = repmat(template, 1, 0);
if isempty(samples)
    return;
end
station_ids = unique([samples.station_id], 'sorted');
for station_index = 1:numel(station_ids)
    mask = [samples.station_id] == station_ids(station_index);
    station_samples = samples(mask);
    errors = reshape([station_samples.error_ecef], 3, [])';
    summary = template;
    summary.station_id = station_ids(station_index);
    summary.sample_count = numel(station_samples);
    summary.rmse_m = sqrt(mean(sum(errors .^ 2, 2)));
    summaries(end + 1) = summary; %#ok<AGROW>
end
end

function confirmed = safe_confirmation_value(value)
% SAFE_CONFIRMATION_VALUE 将逻辑/有限数值确认字段转换为logical。
%
% 输入非标量、文本或非有限值时返回false，不解析window字符串。
confirmed = false;
if islogical(value) && isscalar(value)
    confirmed = value;
elseif isnumeric(value) && isscalar(value) && isfinite(value)
    confirmed = value ~= 0;
end
end

function position = normalize_position(value)
% NORMALIZE_POSITION 将合法三元素数值位置规范为1×3 double。
%
% 输入不是恰好三元素数值时返回全NaN；单位由调用方约定为ECEF米。
position = [NaN NaN NaN];
if isnumeric(value) && numel(value) == 3
    position = double(reshape(value, 1, 3));
end
end
