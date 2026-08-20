function [sensorData, recognitionConfig, threatConfig] = build_recognition_input_v2(track, preprocessed, sim_config, ownship_state)
% build_recognition_input_v2
% Convert a track-master system track into the 17-source v2 recognition input.

    if nargin < 4
        ownship_state = [];
    end

    cfg = get_v2_cfg(sim_config);
    recognitionConfig = cfg.recognitionConfig;
    threatConfig = cfg.threatConfig;

    sourceNames = { ...
        'Radar', 'ADS-B', 'EOIR', 'ESM', 'ADI', 'T_CAS', ...
        'ground1', 'ground2', 'ground3', 'ground4', 'ground5', ...
        'ground6', 'ground7', 'ground8', 'ground9', 'ground10', ...
        'FusionTrack'};

    batchId = get_recognition_batch_id(track);
    timeValue = get_track_time(track, preprocessed, ownship_state);

    sensorTemplate = struct( ...
        'batch', batchId, ...
        'time', timeValue, ...
        'name', '', ...
        'is_current', false, ...
        'track', [], ...
        'rcs', [], ...
        'type', [], ...
        'friendfoe', [], ...
        'military', [], ...
        'interClass', []);

    sensorData = repmat(sensorTemplate, 1, numel(sourceNames));

    for i = 1:numel(sourceNames)
        sensorData(i).name = sourceNames{i};
    end

    attrs = get_field_default(track, 'sensor_attrs', struct());
    if ~isstruct(attrs)
        attrs = struct();
    end

    sensorData = fill_radar_source(sensorData, attrs, track);
    sensorData = fill_adsb_source(sensorData, attrs);
    sensorData = fill_eoir_source(sensorData, attrs);
    sensorData = fill_esm_source(sensorData, attrs, track);
    sensorData = fill_adi_source(sensorData, attrs, track);
    sensorData = fill_tcas_source(sensorData, attrs);
    sensorData = fill_ground_source(sensorData, attrs, track);
    sensorData = fill_preprocessed_sources(sensorData, preprocessed, track, sim_config);
    sensorData = fill_fusion_track_source(sensorData, track, ownship_state, timeValue);
end

function batchId = get_recognition_batch_id(track)
    % 综合识别以融合航迹ID分批；target_id_true 仅供仿真评估，不能
    % 用于在线识别或传感器属性匹配。
    batchId = get_field_default(track, 'id', []);
end

function cfg = get_v2_cfg(sim_config)
    cfg = recognition_v2_config();
    if nargin > 0 && isstruct(sim_config) && isfield(sim_config, 'recognition_v2')
        cfg = merge_struct(cfg, sim_config.recognition_v2);
        if ~isfield(cfg, 'recognitionConfig')
            cfg.recognitionConfig = struct('conf', cfg.conf, 'labels', cfg.labels);
        end
    end
end

function sensorData = fill_radar_source(sensorData, attrs, ~)
    radarAttrs = first_struct_field(attrs, {'radar_info', 'radar'});
    if isempty(radarAttrs)
        return;
    end

    idx = source_index(sensorData, 'Radar');
    sensorData = copy_recognition_attributes(sensorData, idx, radarAttrs);
end

function sensorData = fill_adsb_source(sensorData, attrs)
    adsbAttrs = first_struct_field(attrs, {'adsb_info', 'adsb'});
    if isempty(adsbAttrs)
        return;
    end

    idx = source_index(sensorData, 'ADS-B');
    sensorData = copy_recognition_attributes(sensorData, idx, adsbAttrs);
end

function sensorData = fill_eoir_source(sensorData, attrs)
    eoirAttrs = first_struct_field(attrs, {'eoir_info', 'eoir'});
    if isempty(eoirAttrs)
        return;
    end

    idx = source_index(sensorData, 'EOIR');
    sensorData = copy_recognition_attributes(sensorData, idx, eoirAttrs);
end

function sensorData = fill_esm_source(sensorData, attrs, ~)
    esmAttrs = first_struct_field(attrs, {'esm_info', 'esm'});
    if isempty(esmAttrs)
        return;
    end

    idx = source_index(sensorData, 'ESM');
    sensorData = copy_recognition_attributes(sensorData, idx, esmAttrs);
end

function sensorData = fill_adi_source(sensorData, attrs, ~)
    idx = source_index(sensorData, 'ADI');
    adiAttrs = first_struct_field(attrs, {'adi_info', 'iff_info'});

    if ~isempty(adiAttrs)
        sensorData = copy_recognition_attributes(sensorData, idx, adiAttrs);
    end
end

function sensorData = fill_tcas_source(sensorData, attrs)
    tcasAttrs = first_struct_field(attrs, {'tcas_info', 'tcas'});
    if isempty(tcasAttrs)
        return;
    end

    idx = source_index(sensorData, 'T_CAS');
    sensorData = copy_recognition_attributes(sensorData, idx, tcasAttrs);
end

function sensorData = fill_ground_source(sensorData, attrs, ~)
    groundAttrs = first_struct_field(attrs, {'ground_radar_info', 'ground_info'});
    if isempty(groundAttrs)
        return;
    end

    idx = source_index(sensorData, 'ground1');
    sensorData = copy_recognition_attributes(sensorData, idx, groundAttrs);
end

function sensorData = fill_fusion_track_source(sensorData, track, ownship_state, timeValue)
    idx = source_index(sensorData, 'FusionTrack');
    sensorData(idx).track = make_fusion_track(track, ownship_state, timeValue);
    sensorData(idx).rcs = get_track_rcs(track);
end

function sensorData = fill_preprocessed_sources(sensorData, preprocessed, track, sim_config)
    measurements = collect_current_measurements(preprocessed);
    if isempty(measurements)
        return;
    end

    for mi = 1:numel(measurements)
        meas = measurements(mi);
        if isfield(meas, 'updated') && ~meas.updated
            continue;
        end
        if ~isfield(meas, 'detections') || isempty(meas.detections)
            continue;
        end

        detIdx = match_detection_to_track(meas, track, preprocessed, sim_config);
        if isempty(detIdx)
            continue;
        end

        det = meas.detections(detIdx);
        attrs = get_field_default(det, 'attributes', struct());
        sensorType = lower(char(string(get_field_default(meas, 'sensor_type', ''))));

        switch sensorType
            case 'radar'
                sensorData = fill_radar_detection(sensorData, attrs);
            case 'adsb'
                sensorData = fill_adsb_detection(sensorData, attrs);
            case 'eoir'
                sensorData = fill_eoir_detection(sensorData, attrs);
            case 'esm'
                sensorData = fill_esm_detection(sensorData, attrs);
            case {'iff', 'adi'}
                sensorData = fill_adi_detection(sensorData, attrs);
            case {'tcas', 't_cas'}
                sensorData = fill_tcas_detection(sensorData, attrs);
            case 'ground_radar'
                sensorData = fill_ground_detection(sensorData, attrs, meas);
        end
    end
end

function measurements = collect_current_measurements(preprocessed)
    measurements = [];
    if ~isstruct(preprocessed)
        return;
    end

    if isfield(preprocessed, 'meas') && ~isempty(preprocessed.meas)
        measurements = append_measurements(measurements, preprocessed.meas);
    end
    if isempty(measurements) && isfield(preprocessed, 'onboard_meas') && ~isempty(preprocessed.onboard_meas)
        measurements = append_measurements(measurements, preprocessed.onboard_meas);
    end
    if isempty(measurements) && isfield(preprocessed, 'ground_radar_meas') && ~isempty(preprocessed.ground_radar_meas)
        measurements = append_measurements(measurements, preprocessed.ground_radar_meas);
    end
end

function measurements = append_measurements(measurements, newMeasurements)
    if isempty(newMeasurements)
        return;
    end
    if isempty(measurements)
        measurements = newMeasurements;
    else
        measurements = [measurements, newMeasurements]; %#ok<AGROW>
    end
end

function detIdx = match_detection_to_track(meas, track, preprocessed, sim_config)
    %#ok<INUSD>
    detIdx = [];
    detections = meas.detections;
    if isempty(detections)
        return;
    end

    binding = sensor_binding_for_measurement(track, meas);
    if isempty(binding) || ~isfield(detections, 'local_track_id')
        return;
    end
    localTrackId = [detections.local_track_id];
    detIdx = find(localTrackId == binding.sensor_batch_id, 1);
end

function binding = sensor_binding_for_measurement(track, meas)
binding = [];
if ~isstruct(track) || ~isfield(track, 'sensor_batch_bindings') || ...
        isempty(track.sensor_batch_bindings)
    return;
end
sensorId = sensor_id_from_measurement(meas);
if sensorId <= 0
    return;
end
bindings = track.sensor_batch_bindings;
if ~isstruct(bindings) || ~isfield(bindings, 'sensor_id') || ...
        ~isfield(bindings, 'sensor_batch_id')
    return;
end
index = find([bindings.sensor_id] == sensorId & ...
    [bindings.sensor_batch_id] > 0, 1);
if ~isempty(index)
    binding = bindings(index);
end
end

function sensorId = sensor_id_from_measurement(meas)
sensorId = 0;
sensorType = lower(char(string(get_field_default(meas, 'sensor_type', ''))));
switch sensorType
    case 'radar', sensorId = 1;
    case 'eoir', sensorId = 2;
    case 'esm', sensorId = 3;
    case {'iff', 'adi'}, sensorId = 4;
    case {'tcas', 't_cas'}, sensorId = 5;
    case 'adsb', sensorId = 6;
end
end

function sensorData = fill_radar_detection(sensorData, attrs)
    idx = source_index(sensorData, 'Radar');
    sensorData = copy_recognition_attributes(sensorData, idx, attrs);
    sensorData(idx).is_current = true;
end

function sensorData = fill_adsb_detection(sensorData, attrs)
    idx = source_index(sensorData, 'ADS-B');
    sensorData = copy_recognition_attributes(sensorData, idx, attrs);
    sensorData(idx).is_current = true;
end

function sensorData = fill_eoir_detection(sensorData, attrs)
    idx = source_index(sensorData, 'EOIR');
    sensorData = copy_recognition_attributes(sensorData, idx, attrs);
    sensorData(idx).is_current = true;
end

function sensorData = fill_esm_detection(sensorData, attrs)
    idx = source_index(sensorData, 'ESM');
    sensorData = copy_recognition_attributes(sensorData, idx, attrs);
    sensorData(idx).is_current = true;
end

function sensorData = fill_adi_detection(sensorData, attrs)
    idx = source_index(sensorData, 'ADI');
    sensorData = copy_recognition_attributes(sensorData, idx, attrs);
    sensorData(idx).is_current = true;
end

function sensorData = fill_tcas_detection(sensorData, attrs)
    idx = source_index(sensorData, 'T_CAS');
    sensorData = copy_recognition_attributes(sensorData, idx, attrs);
    sensorData(idx).is_current = true;
end

function sensorData = fill_ground_detection(sensorData, attrs, meas)
    idx = ground_source_index(sensorData, meas);
    sensorData = copy_recognition_attributes(sensorData, idx, attrs);
end

function sensorData = copy_recognition_attributes(sensorData, idx, attrs)
    fields = {'rcs', 'type', 'friendfoe', 'military', 'interClass'};
    for fi = 1:numel(fields)
        fieldName = fields{fi};
        if isstruct(attrs) && isfield(attrs, fieldName) && ~isempty(attrs.(fieldName))
            sensorData(idx).(fieldName) = attrs.(fieldName);
        end
    end
end

function idx = ground_source_index(sensorData, meas)
    sensorId = get_field_default(meas, 'sensor_id', 1);
    if isempty(sensorId) || ~isnumeric(sensorId)
        sensorId = 1;
    end
    sensorId = max(1, min(10, round(sensorId)));
    idx = source_index(sensorData, sprintf('ground%d', sensorId));
end

function fusionTrack = make_fusion_track(track, ownship_state, timeValue)
    pos = get_field_default(track, 'pos_ecef', [0, 0, 0]);
    vel = get_field_default(track, 'vel_ecef', [0, 0, 0]);

    if isstruct(ownship_state) && isfield(ownship_state, 'pos_ecef') && ~isempty(ownship_state.pos_ecef)
        relPos = pos - ownship_state.pos_ecef;
    else
        relPos = pos;
    end

    fusionTrack = struct();
    fusionTrack.time = timeValue;
    fusionTrack.range_m = norm(relPos);
    fusionTrack.speed_ms = norm(vel);
    fusionTrack.altitude_m = ecef_altitude(pos);
    fusionTrack.attack_angle_deg = attack_angle_from_track(relPos, vel);
end

function angleDeg = attack_angle_from_track(relPos, vel)
    if norm(relPos) <= 0 || norm(vel) <= 0
        angleDeg = 90;
        return;
    end

    losToOwn = -relPos / norm(relPos);
    velDir = vel / norm(vel);
    cosineValue = min(max(dot(losToOwn, velDir), -1), 1);
    angleDeg = acosd(cosineValue);
end

function altitude = ecef_altitude(pos)
    altitude = 0;
    try
        [~, ~, altitude] = ecef_to_wgs84(pos(1), pos(2), pos(3));
    catch
        altitude = norm(pos) - 6371000;
    end
end

function rcs = get_track_rcs(track)
    rcs = [];
    attrs = get_field_default(track, 'sensor_attrs', struct());
    if isstruct(attrs) && isfield(attrs, 'rcs') && ~isempty(attrs.rcs)
        rcs = attrs.rcs;
    elseif isfield(track, 'rcs') && ~isempty(track.rcs)
        rcs = track.rcs;
    end
end

function timeValue = get_track_time(track, preprocessed, ownship_state)
    timeValue = get_field_default(track, 'time', []);
    if isempty(timeValue) && isstruct(ownship_state)
        timeValue = get_field_default(ownship_state, 'time', []);
    end
    if isempty(timeValue) && isstruct(preprocessed)
        timeValue = get_field_default(preprocessed, 'time', []);
    end
    if isempty(timeValue)
        timeValue = 0;
    end
end

function idx = source_index(sensorData, sourceName)
    idx = find(strcmp({sensorData.name}, sourceName), 1);
end

function attrs = first_struct_field(parent, fieldNames)
    attrs = [];
    for i = 1:numel(fieldNames)
        fieldName = fieldNames{i};
        if isstruct(parent) && isfield(parent, fieldName) && isstruct(parent.(fieldName)) && ...
                ~isempty(parent.(fieldName))
            attrs = parent.(fieldName);
            return;
        end
    end
end

function value = get_field_default(s, field, defaultValue)
    if isstruct(s) && isfield(s, field) && ~isempty(s.(field))
        value = s.(field);
    else
        value = defaultValue;
    end
end

function out = merge_struct(base, override)
    out = base;
    if ~isstruct(override)
        return;
    end

    names = fieldnames(override);
    for i = 1:numel(names)
        name = names{i};
        if isfield(out, name) && isstruct(out.(name)) && isstruct(override.(name))
            out.(name) = merge_struct(out.(name), override.(name));
        else
            out.(name) = override.(name);
        end
    end
end
