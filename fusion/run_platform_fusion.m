function platform_tracks = run_platform_fusion(onboard_meas, ownship_state, sim_config)
%RUN_PLATFORM_FUSION 将本机六类传感器原生量测融合为平台级航迹。
%   PLATFORM_TRACKS = RUN_PLATFORM_FUSION(ONBOARD_MEAS, OWNSHIP_STATE,
%   SIM_CONFIG) 维护跨帧在线会话，执行原生量测关联、批量EKF更新和
%   航迹管理。正式融合链不读取真值，也不接收地面雷达量测。
%
%   输出字段：
%     id, time, pos_ecef, vel_ecef, cov, status, source, sensor_attrs,
%     sensor_batch_bindings, target_id_true
%   status 取 tentative / confirmed / coasting。
%   target_id_true仅供仿真评估，不参与关联、滤波或航迹管理。

% local_track_id 是传感器完成内部正确起批后上报的本地批号。
% 它仅在同一传感器类型内有效，不同传感器的相同数值不能视为同一目标。
% target_id_true 仅供评估，绝不进入融合决策。
persistent platform_session platform_session_key
persistent truth_vote_track_id truth_vote_target_id truth_vote_count

if nargin < 1 || isempty(onboard_meas)
    onboard_meas = [];
end
if nargin < 2 || isempty(ownship_state)
    error('run_platform_fusion:MissingOwnshipState', ...
        'ownship_state is required.');
end
if nargin < 3 || isempty(sim_config)
    error('run_platform_fusion:MissingConfig', ...
        'sim_config is required.');
end
validate_ownship_state(ownship_state);

% 接口边界只允许本机六类传感器；即使调用方误传地面雷达也主动剔除。
onboard_meas = keep_onboard_measurements(onboard_meas);
current_time = field_or(ownship_state, 'time', measurement_time(onboard_meas));
frame_index = field_or(ownship_state, 'step', 1);
current_key = session_key(sim_config);

need_reset = isempty(platform_session) || frame_index <= 1 || ...
    isempty(platform_session_key) || ...
    ~strcmp(platform_session_key, current_key) || ...
    current_time < platform_session.lastTime - 1e-9;
if need_reset
    % GUI 已维护回放和离线评估用的结果历史。在线会话默认不再复制
    % 全帧 track/frameInfo；用户显式启用的平台分析仍保留其专属诊断历史。
    analysis_settings = platform_fusion_analysis_settings();
    options = joint_fusion_options(struct( ...
        'storeHistory', logical(analysis_settings.enabled), ...
        'platformAnalysisOwner', true));
    platform_session = init_track_master_online(sim_config, options);
    platform_session_key = current_key;
    truth_vote_track_id = zeros(1, 0);
    truth_vote_target_id = zeros(1, 0);
    truth_vote_count = zeros(1, 0);
end

[platform_session, platform_tracks, ~, frame_info] = ...
    step_track_master_online(platform_session, onboard_meas, ...
    ownship_state, current_time, frame_index);

% 真值仅在融合决策完成后，根据诊断用的量测真值ID与已分配系统航迹ID
% 建立累计投票映射。该映射不会回写platform_session，也不会进入下一帧
% 的MDA代价、EKF状态或航迹管理。
[truth_vote_track_id, truth_vote_target_id, truth_vote_count] = ...
    update_truth_votes(truth_vote_track_id, truth_vote_target_id, ...
    truth_vote_count, frame_info);
platform_tracks = attach_target_truth_id(platform_tracks, ...
    truth_vote_track_id, truth_vote_target_id, truth_vote_count);

% 转换器负责输出方案规定的统一字段；这里再做接口契约检查，避免后端
% 改动后静默丢失平台级字段。
validate_platform_tracks(platform_tracks);
end

function validate_ownship_state(ownship_state)
required_fields = {'pos_ecef', 'vel_ecef'};
for index = 1:numel(required_fields)
    field_name = required_fields{index};
    if ~isfield(ownship_state, field_name) || ...
            numel(ownship_state.(field_name)) ~= 3
        error('run_platform_fusion:InvalidOwnshipState', ...
            'ownship_state.%s must contain three elements.', field_name);
    end
end
end

function onboard_meas = keep_onboard_measurements(sensor_meas)
if isempty(sensor_meas)
    onboard_meas = [];
    return;
end
if ~isstruct(sensor_meas) || ~isfield(sensor_meas, 'sensor_type')
    error('run_platform_fusion:InvalidMeasurements', ...
        'onboard_meas must be a sensor measurement struct array.');
end
sensor_types = lower(string({sensor_meas.sensor_type}));
allowed_types = ["radar", "eoir", "esm", "iff", "adsb", "tcas"];
onboard_meas = sensor_meas(ismember(sensor_types, allowed_types));
end

function current_time = measurement_time(onboard_meas)
current_time = 0;
if ~isempty(onboard_meas) && isfield(onboard_meas, 'time')
    time_values = [onboard_meas.time];
    time_values = time_values(isfinite(time_values));
    if ~isempty(time_values)
        current_time = max(time_values);
    end
end
end

function key = session_key(sim_config)
dt = config_value(sim_config, 'dt', NaN);
n_steps = config_value(sim_config, 'n_steps', NaN);
rng_seed = config_value(sim_config, 'rng_seed', NaN);
ref_lla = config_value(sim_config, 'ref_lla', [NaN, NaN, NaN]);
ref_lla = ref_lla(:)';
if numel(ref_lla) < 3
    ref_lla(end + 1:3) = NaN;
end
key = sprintf('dt=%.12g;n=%g;seed=%g;ref=%.12g,%.12g,%.12g', ...
    dt, n_steps, rng_seed, ref_lla(1), ref_lla(2), ref_lla(3));
end

function validate_platform_tracks(platform_tracks)
if isempty(platform_tracks)
    return;
end
required_fields = {'id', 'time', 'pos_ecef', 'vel_ecef', 'cov', ...
    'status', 'source', 'sensor_attrs', 'sensor_batch_bindings', ...
    'target_id_true'};
missing = required_fields(~isfield(platform_tracks, required_fields));
if ~isempty(missing)
    error('run_platform_fusion:InvalidOutput', ...
        'Platform track output is missing field: %s.', missing{1});
end
for index = 1:numel(platform_tracks)
    if numel(platform_tracks(index).pos_ecef) ~= 3 || ...
            numel(platform_tracks(index).vel_ecef) ~= 3 || ...
            ~isequal(size(platform_tracks(index).cov), [6, 6])
        error('run_platform_fusion:InvalidOutputShape', ...
            'Platform track %d has an invalid state or covariance shape.', ...
            platform_tracks(index).id);
    end
end
end

function [vote_track_id, vote_target_id, vote_count] = ...
    update_truth_votes(vote_track_id, vote_target_id, vote_count, frame_info)
raw_truth_id = field_or(frame_info, 'rawTruthId', zeros(1, 0));
assigned_track_id = field_or(frame_info, 'assignedTrackId', zeros(1, 0));
pair_count = min(numel(raw_truth_id), numel(assigned_track_id));
for index = 1:pair_count
    track_id = assigned_track_id(index);
    target_id = raw_truth_id(index);
    if ~isfinite(track_id) || ~isfinite(target_id) || ...
            track_id <= 0 || target_id <= 0
        continue;
    end
    pair_index = find(vote_track_id == track_id & ...
        vote_target_id == target_id, 1);
    if isempty(pair_index)
        vote_track_id(end + 1) = track_id; %#ok<AGROW>
        vote_target_id(end + 1) = target_id; %#ok<AGROW>
        vote_count(end + 1) = 1; %#ok<AGROW>
    else
        vote_count(pair_index) = vote_count(pair_index) + 1;
    end
end
end

function platform_tracks = attach_target_truth_id(platform_tracks, ...
    vote_track_id, vote_target_id, vote_count)
for track_index = 1:numel(platform_tracks)
    platform_tracks(track_index).target_id_true = 0;
    candidate_index = find(vote_track_id == platform_tracks(track_index).id);
    if isempty(candidate_index)
        continue;
    end
    [~, best_position] = max(vote_count(candidate_index));
    platform_tracks(track_index).target_id_true = ...
        vote_target_id(candidate_index(best_position));
end
end

function value = config_value(config, field_name, default_value)
if isstruct(config) && isfield(config, field_name) && ...
        ~isempty(config.(field_name))
    value = config.(field_name);
else
    value = default_value;
end
end

function value = field_or(s, field_name, default_value)
if isstruct(s) && isfield(s, field_name) && ~isempty(s.(field_name))
    value = s.(field_name);
else
    value = default_value;
end
end
