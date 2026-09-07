function [tracks, identity] = fusion_tracks_to_track_master( ...
    trackBank, ownshipFusion, refLlaDeg, currentTime)
%FUSION_TRACKS_TO_TRACK_MASTER 将相对 ENU 航迹转换为 ECEF 输出。
trackTemplate = struct('id', 0, 'time', 0, 'pos_ecef', zeros(1, 3), ...
    'vel_ecef', zeros(1, 3), 'cov', eye(6), 'status', 'tentative', ...
    'source', '', 'identifier', 0, 'type_code', 0, 'affiliation', -1, ...
    'quality', 0, 'sensor_attrs', sensor_attrs_template(), ...
    'sensor_batch_bindings', empty_sensor_batch_bindings());
identityTemplate = struct('id', 0, 'affil', 0, 'type_code', 0, ...
    'label', 'unknown', 'model_name', 'unknown', 'conf', 0, ...
    'iff_code', -1);
tracks = repmat(trackTemplate, 1, numel(trackBank));
identity = repmat(identityTemplate, 1, numel(trackBank));
rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);
stateRotation = blkdiag(rotation', rotation');
sourceNames = {'radar', 'eoir', 'esm', 'iff', 'tcas', 'adsb'};

for index = 1:numel(trackBank)
    internal = trackBank(index);
    targetPositionEnu = ownshipFusion.positionEnu(:) + internal.state(1:3);
    targetVelocityEnu = ownshipFusion.velocityEnu(:) + internal.state(4:6);
    tracks(index).id = internal.trackId;
    tracks(index).time = currentTime;
    tracks(index).pos_ecef = ...
        (refEcef(:) + rotation' * targetPositionEnu(:))';
    tracks(index).vel_ecef = (rotation' * targetVelocityEnu(:))';
    tracks(index).cov = stateRotation * internal.covariance * stateRotation';
    if internal.confirmed && internal.missCount > 0
        tracks(index).status = 'coasting';
    elseif internal.confirmed
        tracks(index).status = 'confirmed';
    end
    used = find(internal.sourceTrackId > 0);
    if isempty(used)
        tracks(index).source = 'unknown';
    else
        tracks(index).source = strjoin(sourceNames(used), '+');
    end
    tracks(index).identifier = internal.targetIdentifier;
    tracks(index).type_code = internal.typeValue;
    tracks(index).affiliation = internal.sideValue;
    tracks(index).quality = internal.quality;
    tracks(index).sensor_attrs = public_sensor_attrs(internal);
    % 对外发布当前有效的“传感器批号→平台融合航迹”绑定。每个子项
    % 直接携带平台航迹批号，便于下游单独传递和读取映射记录。
    tracks(index).sensor_batch_bindings = public_sensor_batch_bindings(internal);

    identity(index).id = internal.trackId;
    identity(index).affil = max(internal.sideValue, 0);
    identity(index).type_code = internal.typeValue;
    identity(index).label = identity_label(internal.typeValue, ...
        internal.sideValue);
    identity(index).conf = min(max(internal.quality, 0), 1);
    if numel(internal.sourceTrackId) >= 4 && internal.sourceTrackId(4) > 0
        identity(index).iff_code = max(internal.sideValue, 0);
    end
end
end

function bindings = empty_sensor_batch_bindings()
bindings = repmat(struct('sensor_id', 0, 'sensor_name', '', ...
    'sensor_batch_id', 0, 'platform_fusion_batch_id', 0, ...
    'last_association_time', NaN, ...
    'association_count', 0), 0, 1);
end

function bindings = public_sensor_batch_bindings(internal)
bindings = empty_sensor_batch_bindings();
if isfield(internal, 'recognitionSourceTrackId') && ...
        ~isempty(internal.recognitionSourceTrackId) && ...
        any(internal.recognitionSourceTrackId > 0)
    batchIds = internal.recognitionSourceTrackId;
    timeField = 'recognitionSourceTrackLastTime';
    countField = 'recognitionSourceTrackBindCount';
elseif isfield(internal, 'sourceTrackId') && ~isempty(internal.sourceTrackId)
    % 兼容尚未升级的会话。
    batchIds = internal.sourceTrackId;
    timeField = 'sourceTrackLastTime';
    countField = 'sourceTrackBindCount';
else
    return;
end
sensorNames = {'radar', 'eoir', 'esm', 'iff', 'tcas', 'adsb'};
for sensorId = 1:min(numel(batchIds), numel(sensorNames))
    sensorBatchId = batchIds(sensorId);
    if ~isnumeric(sensorBatchId) || ~isscalar(sensorBatchId) || ...
            ~isfinite(sensorBatchId) || sensorBatchId <= 0
        continue;
    end
    binding = struct('sensor_id', sensorId, ...
        'sensor_name', sensorNames{sensorId}, ...
        'sensor_batch_id', double(sensorBatchId), ...
        'platform_fusion_batch_id', double(internal.trackId), ...
        'last_association_time', indexed_value(internal, ...
            timeField, sensorId, NaN), ...
        'association_count', indexed_value(internal, ...
            countField, sensorId, 0));
    bindings(end + 1, 1) = binding; %#ok<AGROW>
end
end

function value = indexed_value(data, fieldName, index, defaultValue)
value = defaultValue;
if ~isstruct(data) || ~isfield(data, fieldName) || ...
        numel(data.(fieldName)) < index
    return;
end
candidate = data.(fieldName)(index);
if isnumeric(candidate) && isscalar(candidate) && isfinite(candidate)
    value = double(candidate);
end
end

function attrs = sensor_attrs_template()
attrs = struct('radar_info', [], 'eoir_info', [], 'esm_info', [], ...
    'adi_info', [], 'tcas_info', [], 'adsb_info', [], 'iff_code', -1);
end

function attrs = public_sensor_attrs(internal)
attrs = sensor_attrs_template();
if ~isfield(internal, 'sensorAttrs') || isempty(internal.sensorAttrs)
    return;
end
field_names = {'radar_info', 'eoir_info', 'esm_info', 'adi_info', ...
    'tcas_info', 'adsb_info'};
count = min(numel(field_names), numel(internal.sensorAttrs));
for index = 1:count
    value = internal.sensorAttrs{index};
    if ~isempty(value) && ~isempty(fieldnames(value))
        attrs.(field_names{index}) = value;
    end
end
if ~isempty(attrs.adi_info) && isfield(attrs.adi_info, 'identity_code')
    attrs.iff_code = attrs.adi_info.identity_code;
end
end

function label = identity_label(typeValue, sideValue)
if typeValue > 0 && sideValue >= 0
    label = sprintf('type-%d/side-%d', typeValue, sideValue);
elseif typeValue > 0
    label = sprintf('type-%d', typeValue);
elseif sideValue >= 0
    label = sprintf('side-%d', sideValue);
else
    label = 'unknown';
end
end
