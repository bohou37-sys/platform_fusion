function [tracks, identity] = fusion_tracks_to_track_master( ...
    trackBank, ownshipFusion, refLlaDeg, currentTime)
%FUSION_TRACKS_TO_TRACK_MASTER 将相对 ENU 航迹转换为 ECEF 输出。
trackTemplate = struct('id', 0, 'time', 0, 'pos_ecef', zeros(1, 3), ...
    'vel_ecef', zeros(1, 3), 'cov', eye(6), 'status', 'tentative', ...
    'source', '', 'identifier', 0, 'type_code', 0, 'affiliation', -1, ...
    'quality', 0, 'sensor_attrs', sensor_attrs_template());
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
