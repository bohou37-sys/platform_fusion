function [measurements, stats] = track_master_measurements_to_fusion( ...
    allSensorMeas, context)
%TRACK_MASTER_MEASUREMENTS_TO_FUSION 在不读取真值的条件下转换一帧实时量测。
template = native_measurement_template();
measurements = repmat(template, 0, 1);
stats = struct('totalDetections', 0, 'converted', 0, 'skipped', 0, ...
    'unsupported', 0, 'invalid', 0, 'sensorCounts', zeros(1, 6), ...
    'sensorId', zeros(1, 0), 'localTrackId', zeros(1, 0), ...
    'rawTruthId', zeros(1, 0));
if isempty(allSensorMeas)
    return;
end

for sensorIndex = 1:numel(allSensorMeas)
    sensorMeas = allSensorMeas(sensorIndex);
    sensorType = lower(string(field_or(sensorMeas, 'sensor_type', '')));
    if sensorType == "ground_radar"
        continue;
    end
    detectionNumber = min(field_or(sensorMeas, 'n_detections', 0), ...
        numel(field_or(sensorMeas, 'detections', [])));
    for detectionIndex = 1:detectionNumber
        stats.totalDetections = stats.totalDetections + 1;
        detection = sensorMeas.detections(detectionIndex);
        [measurement, accepted, reason] = convert_detection( ...
            sensorMeas, detection, context, template);
        if accepted
            measurement.sourceSensorReportIndex = sensorIndex;
            measurement.sourceDetectionIndex = detectionIndex;
            measurements(end + 1, 1) = measurement; %#ok<AGROW>
            stats.converted = stats.converted + 1;
            stats.sensorCounts(measurement.sensorId) = ...
                stats.sensorCounts(measurement.sensorId) + 1;
            stats.sensorId(end + 1) = measurement.sensorId; %#ok<AGROW>
            stats.localTrackId(end + 1) = measurement.trackId; %#ok<AGROW>
            stats.rawTruthId(end + 1) = ...
                field_or(detection, 'target_id_true', 0); %#ok<AGROW>
        else
            stats.skipped = stats.skipped + 1;
            if strcmp(reason, 'unsupported')
                stats.unsupported = stats.unsupported + 1;
            else
                stats.invalid = stats.invalid + 1;
            end
        end
    end
end
end

function [measurement, accepted, reason] = convert_detection( ...
    sensorMeas, detection, context, template)
measurement = template;
accepted = false;
reason = 'invalid';
[sensorId, supported] = map_sensor(sensorMeas);
if ~supported
    reason = 'unsupported';
    return;
end

measurement.sensorId = sensorId;
measurement.time = field_or(sensorMeas, 'time', field_or(context, 'time', 0));
measurement.ownshipPositionEnu = context_vector( ...
    context, 'ownshipPositionEnu');
measurement.ownshipVelocityEnu = context_vector( ...
    context, 'ownshipVelocityEnu');
measurement.truthId = 0;
measurement.trackId = valid_local_track_id( ...
    field_or(detection, 'local_track_id', 0));
measurement.quality = default_quality(sensorId);
attributes = field_or(detection, 'attributes', struct());
measurement.reportedAttributes = attributes;
measurement = apply_reported_attributes(measurement, attributes);
measType = lower(string(field_or(detection, 'meas_type', '')));
value = field_or(detection, 'meas_value', []);
covariance = field_or(detection, 'meas_cov', []);
value = value(:);

switch measType
    case "range_az_el_rdot"
        if numel(value) < 4, return; end
        measurement.kind = 'radar4d';
        measurement.z = value(1:4);
        measurement.R = regularize_covariance(covariance, 4, ...
            [50, 0.5 * pi / 180, 0.8 * pi / 180, 5].^2);
        measurement.angleIndex = [2, 3];
        if isfield(attributes, 'rcs_meas')
            measurement.rcsValue = attributes.rcs_meas;
        end
    case "az_el"
        if numel(value) < 2, return; end
        measurement.kind = 'bearing2d';
        measurement.z = value(1:2);
        measurement.R = regularize_covariance(covariance, 2, ...
            [0.1 * pi / 180, 0.1 * pi / 180].^2);
        measurement.angleIndex = [1, 2];
    case "az_el_emitter"
        if numel(value) < 2, return; end
        measurement.kind = 'bearing2d';
        measurement.z = value(1:2);
        measurement.R = regularize_covariance(covariance, 2, ...
            [2.0 * pi / 180, 5.0 * pi / 180].^2);
        measurement.angleIndex = [1, 2];
    case "az_emitter"
        % 当前ESM只上报一维方位角，不虚构俯仰角。
        if numel(value) < 1, return; end
        measurement.kind = 'azimuth1d';
        measurement.z = value(1);
        measurement.R = regularize_covariance(covariance, 1, ...
            (11.0 * pi / 180)^2);
        measurement.angleIndex = 1;
    case "range_az_identity"
        if numel(value) < 2, return; end
        measurement.kind = 'range_azimuth2d';
        measurement.z = value(1:2);
        measurement.R = regularize_covariance(covariance, 2, ...
            [100, 3.0 * pi / 180].^2);
        measurement.angleIndex = 2;
        if isfield(attributes, 'identity_code')
            measurement.sideValue = attributes.identity_code;
        end
    case "range_alt_bearing"
        if numel(value) < 3, return; end
        [measurement.z, measurement.R] = convert_tcas(value, covariance);
        measurement.kind = 'range_az_el3d';
        measurement.angleIndex = [2, 3];
    case "adi_pos"
        % ADI上报绝对经纬高；融合内部使用目标相对本机ENU位置。
        if numel(value) < 3, return; end
        measurement = convert_adi_position(measurement, value, ...
            covariance, context);
    case "pos_vel_alt"
        if numel(value) < 6, return; end
        measurement = convert_adsb(measurement, value, covariance, ...
            attributes, context);
    otherwise
        reason = 'unsupported';
        return;
end
accepted = true;
reason = '';
end

function value = context_vector(context, fieldName)
value = zeros(3, 1);
if isstruct(context) && isfield(context, fieldName) && ...
        isnumeric(context.(fieldName)) && numel(context.(fieldName)) == 3 && ...
        all(isfinite(context.(fieldName)(:)))
    value = double(context.(fieldName)(:));
end
end

function trackId = valid_local_track_id(value)
trackId = 0;
if isnumeric(value) && isscalar(value) && isfinite(value) && ...
        value > 0 && value == round(value)
    trackId = double(value);
end
end

function [sensorId, supported] = map_sensor(sensorMeas)
supported = true;
switch lower(string(field_or(sensorMeas, 'sensor_type', '')))
    case "radar", sensorId = 1;
    case "eoir", sensorId = 2;
    case "esm", sensorId = 3;
    case "iff", sensorId = 4;
    case "tcas", sensorId = 5;
    case "adsb", sensorId = 6;
    otherwise
        sensorId = 0;
        supported = false;
end
end

function measurement = apply_reported_attributes(measurement, attributes)
if isfield(attributes, 'type_code_adsb')
    measurement.typeValue = attributes.type_code_adsb;
end
if isfield(attributes, 'identity_code')
    measurement.sideValue = attributes.identity_code;
end
if isfield(attributes, 'affiliation_code')
    measurement.sideValue = normalize_affiliation_code( ...
        attributes.affiliation_code);
end
end

function sideValue = normalize_affiliation_code(code)
% ESM编码0未知/1敌/2我/3友/4中立，统一为0未知/1敌/2我/3民航。
switch double(code)
    case 1
        sideValue = 1;
    case {2, 3}
        sideValue = 2;
    case 4
        sideValue = 3;
    otherwise
        sideValue = 0;
end
end

function quality = default_quality(sensorId)
qualityTable = [0.90, 0.84, 0.65, 0.88, 0.94, 0.98];
quality = qualityTable(sensorId);
end

function [z, R] = convert_tcas(value, covariance)
rangeValue = max(value(1), 1);
relativeAltitude = value(2);
azimuth = value(3);
elevation = asin(max(-0.99, min(0.99, relativeAltitude / rangeValue)));
z = [rangeValue; azimuth; elevation];
fallback = [75, 5 * pi / 180, 3 * pi / 180].^2;
if size(covariance, 1) >= 3 && size(covariance, 2) >= 3
    rangeVariance = max(covariance(1, 1), fallback(1));
    bearingVariance = max(covariance(3, 3), fallback(2));
    altitudeVariance = max(covariance(2, 2), 30^2);
    elevationVariance = altitudeVariance / max(rangeValue^2, 1);
    fallback = [rangeVariance, bearingVariance, elevationVariance];
end
R = diag(fallback);
end

function measurement = convert_adi_position(measurement, value, ...
    covariance, context)
refLlaDeg = context.refLlaDeg;
targetEcef = lla_to_ecef(value(1:3)');
rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);
targetEnu = rotation * (targetEcef(:) - refEcef(:));
measurement.kind = 'position3d';
measurement.z = targetEnu - context.ownshipPositionEnu(:);
measurement.R = geodetic_position_covariance(covariance, value(1));
measurement.angleIndex = zeros(1, 0);
end

function R = geodetic_position_covariance(covariance, latitudeDeg)
fallbackSigmaMeter = [30, 30, 20];
if size(covariance, 1) < 3 || size(covariance, 2) < 3
    R = diag(fallbackSigmaMeter.^2);
    return;
end
earthRadius = 6378137;
northScale = earthRadius * pi / 180;
eastScale = earthRadius * cosd(latitudeDeg) * pi / 180;
jacobian = [0, eastScale, 0; northScale, 0, 0; 0, 0, 1];
R = jacobian * covariance(1:3, 1:3) * jacobian';
R = regularize_covariance(R, 3, fallbackSigmaMeter.^2);
end

function measurement = convert_adsb(measurement, value, covariance, ...
    attributes, context)
identifier = adsb_identifier(attributes);
if identifier > 0
    measurement.targetIdentifier = identifier;
end
refLlaDeg = context.refLlaDeg;
targetEcef = lla_to_ecef(value(1:3)');
rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);
targetEnu = rotation * (targetEcef(:) - refEcef(:));
targetVelocityEnu = rotation * value(4:6);
measurement.kind = 'state6d';
measurement.z = [targetEnu - context.ownshipPositionEnu(:); ...
    targetVelocityEnu - context.ownshipVelocityEnu(:)];
measurement.R = adsb_state_covariance(covariance, value(1), refLlaDeg);
measurement.angleIndex = zeros(1, 0);
end

function identifier = adsb_identifier(attributes)
identifier = 0;
if isfield(attributes, 'icao_code') && ~isempty(attributes.icao_code)
    identifier = stable_identifier(attributes.icao_code);
elseif isfield(attributes, 'icao') && ~isempty(attributes.icao)
    identifier = stable_identifier(attributes.icao);
elseif isfield(attributes, 'callsign') && ~isempty(attributes.callsign)
    identifier = stable_identifier(attributes.callsign);
end
end

function R = adsb_state_covariance(covariance, latitudeDeg, refLlaDeg)
% ADS-B 是带位置、速度和稳定ICAO标识的六维高可信报告；此处仅保留
% 与声明性能一致的数值下限，不能退化为雷达级的几十米/二十米每秒精度。
defaultSigma = [8, 8, 18, 1.2, 1.2, 1.2];
R = diag(defaultSigma.^2);
if size(covariance, 1) < 6 || size(covariance, 2) < 6
    return;
end
earthRadius = 6378137;
latScale = earthRadius * pi / 180;
lonScale = earthRadius * cos(latitudeDeg * pi / 180) * pi / 180;
positionCovariance = diag([ ...
    max(covariance(2, 2) * lonScale^2, defaultSigma(1)^2), ...
    max(covariance(1, 1) * latScale^2, defaultSigma(2)^2), ...
    max(covariance(3, 3), defaultSigma(3)^2)]);
rotation = ecef_to_enu_rotation(refLlaDeg);
velocityCovariance = rotation * covariance(4:6, 4:6) * rotation';
for index = 1:3
    velocityCovariance(index, index) = max( ...
        velocityCovariance(index, index), defaultSigma(index + 3)^2);
end
R = blkdiag(positionCovariance, velocityCovariance);
R = regularize_covariance(R, 6, defaultSigma.^2);
end

function covariance = regularize_covariance(covariance, dimension, fallbackDiag)
if isempty(covariance) || size(covariance, 1) < dimension || ...
        size(covariance, 2) < dimension
    covariance = diag(fallbackDiag(:));
else
    covariance = covariance(1:dimension, 1:dimension);
end
covariance = real((covariance + covariance') / 2);
for index = 1:dimension
    if ~isfinite(covariance(index, index)) || covariance(index, index) <= 0
        covariance(index, index) = fallbackDiag(index);
    end
end
covariance = covariance + eye(dimension) * 1e-9;
end

function identifier = stable_identifier(value)
textValue = char(string(value));
hash = uint32(2166136261);
for index = 1:numel(textValue)
    hash = bitxor(hash, uint32(textValue(index)));
    hash = uint32(mod(uint64(hash) * uint64(16777619), uint64(2^32)));
end
identifier = max(double(hash), 1);
end

function value = field_or(s, fieldName, defaultValue)
if isstruct(s) && isfield(s, fieldName)
    value = s.(fieldName);
else
    value = defaultValue;
end
end
