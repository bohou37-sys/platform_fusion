function [tracks, identity, threat] = ...
    run_platform_fusion_adapter(preprocessed, sim_config)
%RUN_PLATFORM_FUSION_ADAPTER 将GUI输入适配到平台级在线融合接口。
tracks = [];
identity = [];
threat = [];
if nargin < 1 || isempty(preprocessed)
    return;
end
if nargin < 2 || isempty(sim_config)
    sim_config = field_or(preprocessed, 'sim_config', struct());
end

ownship_state = field_or(preprocessed, 'ownship_state', struct());
onboard_meas = collect_onboard_measurements(preprocessed);
platform_tracks = run_platform_fusion( ...
    onboard_meas, ownship_state, sim_config);

% GUI只发布已确认航迹；coasting是已确认航迹的暂时失配状态，也应保留。
tracks = publish_established_tracks(platform_tracks);
identity = identity_from_platform_tracks(tracks);
if ~isempty(tracks)
    threat = run_threat_assessment(tracks, identity, ownship_state, sim_config);
end
end

function tracks = publish_established_tracks(tracks)
if isempty(tracks)
    return;
end
keep_mask = ismember(string({tracks.status}), ["confirmed", "coasting"]);
tracks = tracks(keep_mask);
end

function identity = identity_from_platform_tracks(tracks)
template = struct('id', 0, 'affil', 0, 'type_code', 0, ...
    'label', 'unknown', 'model_name', 'unknown', 'conf', 0, ...
    'iff_code', -1);
identity = repmat(template, 1, numel(tracks));
for index = 1:numel(tracks)
    identity(index).id = tracks(index).id;
    raw_affiliation = field_or(tracks(index), 'affiliation', -1);
    identity(index).affil = max(raw_affiliation, 0);
    identity(index).type_code = field_or(tracks(index), 'type_code', 0);
    identity(index).conf = min(max(field_or(tracks(index), ...
        'quality', 0), 0), 1);
    identity(index).label = identity_label(identity(index).type_code, ...
        raw_affiliation);
    sensor_attrs = field_or(tracks(index), 'sensor_attrs', struct());
    identity(index).iff_code = field_or(sensor_attrs, 'iff_code', -1);
end
end

function label = identity_label(type_code, affiliation)
if type_code > 0 && affiliation >= 0
    label = sprintf('type-%d/side-%d', type_code, affiliation);
elseif type_code > 0
    label = sprintf('type-%d', type_code);
elseif affiliation >= 0
    label = sprintf('side-%d', affiliation);
else
    label = 'unknown';
end
end

function measurements = collect_onboard_measurements(preprocessed)
if isfield(preprocessed, 'onboard_meas')
    measurements = preprocessed.onboard_meas;
    return;
end
measurements = field_or(preprocessed, 'meas', []);
if isempty(measurements) || ~isfield(measurements, 'sensor_type')
    return;
end
sensor_types = lower(string({measurements.sensor_type}));
measurements = measurements(sensor_types ~= "ground_radar");
end

function value = field_or(s, field_name, default_value)
if isstruct(s) && isfield(s, field_name) && ~isempty(s.(field_name))
    value = s.(field_name);
else
    value = default_value;
end
end
