function identity = run_identification(system_tracks, preprocessed, sim_config)
% run_identification
% Comprehensive target recognition using the v2 D-S recognition module.

    ensure_recognition_v2_path();

    persistent recognitionHistoryData

    cfg = recognition_v2_config();
    if nargin >= 3 && isstruct(sim_config) && isfield(sim_config, 'recognition_v2')
        cfg = merge_struct(cfg, sim_config.recognition_v2);
    end

    if isempty(recognitionHistoryData) || ...
            (isstruct(sim_config) && isfield(sim_config, 'reset_tracks') && sim_config.reset_tracks)
        recognitionHistoryData = initHistory(cfg.MaxBatch, cfg.MaxHistory);
    end

    recognitionHistoryData = update_history_from_measurements( ...
        recognitionHistoryData, preprocessed);

    n = numel(system_tracks);
    if n == 0
        identity = [];
        return;
    end

    identity = repmat(empty_identity(), 1, n);

    for i = 1:n
        identity(i).id = get_recognition_batch_id(system_tracks(i), i);
        if identity(i).id == 1
            aa = 1;
        end

        [sensorData, recognitionConfig] = build_recognition_input_v2( ...
            system_tracks(i), sim_config);
        completedSensorData = completeSensorDataWithHistory(recognitionHistoryData, sensorData);

        try
            [recResult, recMid, recConf] = DS_fusion( ...
                completedSensorData, ...
                recognitionConfig.conf, ...
                recognitionConfig.labels);
        catch ME
            warning('v2 comprehensive recognition failed (track=%d): %s', identity(i).id, ME.message);
            recResult = fallback_recognition(system_tracks(i));
            recConf = fallback_recognition_conf(recResult);
            recMid = struct('error', ME.message, 'sensorData', sensorData);
        end

        identity(i).recognition_v2 = recResult;
        identity(i).recognitionConf_v2 = recConf;
        identity(i).recognition_intermediate_v2 = recMid;
        identity(i).recognition_sensorData_v2 = completedSensorData;
        identity(i).recognitionTruth_v2 = recognition_truth_from_track( ...
            system_tracks(i), preprocessed, identity(i).id);

        identity(i).type_code = type_code_from_label(recResult.type);
        identity(i).label = type_label_from_v2(recResult.type);
        identity(i).affil = affil_code_from_label(recResult.friendfoe, recResult.military);
        identity(i).military = military_label_from_v2(recResult.military);
        identity(i).conf = estimate_v2_confidence(recConf);
        identity(i).level = source_level(completedSensorData);
        identity(i).source = source_name(completedSensorData);
        identity(i) = copy_published_attributes(system_tracks(i), identity(i));

        recognitionHistoryData = update_fusion_track_history(recognitionHistoryData, sensorData);
    end
end

function batchId = get_recognition_batch_id(track, fallbackId)
    batchId = get_field_default(track, 'target_id_true', []);
    if isempty(batchId)
        batchId = get_field_default(track, 'id', fallbackId);
    end
end

function historyData = update_fusion_track_history(historyData, sensorData)
    if isempty(sensorData) || ~isfield(sensorData, 'name')
        return;
    end

    idx = find(strcmp({sensorData.name}, 'FusionTrack'), 1);
    if isempty(idx)
        return;
    end

    historyData = updateHistory(historyData, sensorData(idx));
end

function historyData = update_history_from_measurements(historyData, preprocessed)
    measurements = collect_current_measurements_for_history(preprocessed);
    if isempty(measurements)
        return;
    end

    for i = 1:numel(measurements)
        meas = measurements(i);
        if isfield(meas, 'updated') && ~meas.updated
            continue;
        end
        if ~isfield(meas, 'detections') || isempty(meas.detections)
            continue;
        end
        if ~isfield(meas.detections, 'target_id_true')
            error('run_identification:MissingDetectionTargetIdTrue', ...
                'sensor detections do not contain target_id_true for recognition history update.');
        end

        for j = 1:numel(meas.detections)
            report = sensor_report_from_detection(meas, meas.detections(j), preprocessed);
            historyData = updateHistory(historyData, report);
        end
    end
end

function measurements = collect_current_measurements_for_history(preprocessed)
    measurements = [];
    if ~isstruct(preprocessed)
        return;
    end

    if isfield(preprocessed, 'meas') && ~isempty(preprocessed.meas)
        measurements = append_measurements_for_history(measurements, preprocessed.meas);
    end
    if isempty(measurements) && isfield(preprocessed, 'onboard_meas') && ~isempty(preprocessed.onboard_meas)
        measurements = append_measurements_for_history(measurements, preprocessed.onboard_meas);
    end
    if isempty(measurements) && isfield(preprocessed, 'ground_radar_meas') && ~isempty(preprocessed.ground_radar_meas)
        measurements = append_measurements_for_history(measurements, preprocessed.ground_radar_meas);
    end
end

function measurements = append_measurements_for_history(measurements, newMeasurements)
    if isempty(newMeasurements)
        return;
    end
    if isempty(measurements)
        measurements = newMeasurements;
    else
        measurements = [measurements, newMeasurements]; %#ok<AGROW>
    end
end

function report = sensor_report_from_detection(meas, detection, preprocessed)
    batchId = get_field_default(detection, 'target_id_true', []);
    if isempty(batchId) || batchId <= 0
        report = [];
        return;
    end

    report = empty_sensor_report(batchId, get_measurement_time(meas, preprocessed), ...
        source_name_from_measurement(meas));

    attrs = get_field_default(detection, 'attributes', struct());
    fields = {'rcs', 'type', 'friendfoe', 'military', 'interClass'};
    for k = 1:numel(fields)
        fieldName = fields{k};
        if isstruct(attrs) && isfield(attrs, fieldName) && ~isempty(attrs.(fieldName))
            report.(fieldName) = attrs.(fieldName);
        end
    end
end

function report = empty_sensor_report(batchId, timeValue, sourceName)
    report = struct( ...
        'batch', batchId, ...
        'time', timeValue, ...
        'name', sourceName, ...
        'track', [], ...
        'rcs', [], ...
        'type', [], ...
        'friendfoe', [], ...
        'military', [], ...
        'interClass', []);
end

function timeValue = get_measurement_time(meas, preprocessed)
    timeValue = get_field_default(meas, 'time', []);
    if isempty(timeValue)
        timeValue = get_field_default(preprocessed, 'time', 0);
    end
end

function sourceName = source_name_from_measurement(meas)
    sensorType = lower(char(string(get_field_default(meas, 'sensor_type', ''))));
    switch sensorType
        case 'radar'
            sourceName = 'Radar';
        case 'adsb'
            sourceName = 'ADS-B';
        case 'eoir'
            sourceName = 'EOIR';
        case 'esm'
            sourceName = 'ESM';
        case {'iff', 'adi'}
            sourceName = 'ADI';
        case {'tcas', 't_cas'}
            sourceName = 'T_CAS';
        case 'ground_radar'
            sensorId = get_field_default(meas, 'sensor_id', 1);
            if isempty(sensorId) || ~isnumeric(sensorId)
                sensorId = 1;
            end
            sourceName = sprintf('ground%d', max(1, min(10, round(sensorId))));
        otherwise
            sourceName = char(string(get_field_default(meas, 'sensor_type', 'Unknown')));
    end
end

function identity = empty_identity()
    identity = struct( ...
        'id', 0, ...
        'affil', 0, ...
        'type_code', 0, ...
        'label', '未知', ...
        'model_name', '未知', ...
        'conf', 0, ...
        'iff_code', -1, ...
        'esm_info', [], ...
        'adsb_icao', '', ...
        'adsb_callsign', '', ...
        'level', 4, ...
        'source', 'recognition_v2', ...
        'military', '未知', ...
        'recognition_v2', [], ...
        'recognitionConf_v2', [], ...
        'recognition_intermediate_v2', [], ...
        'recognition_sensorData_v2', [], ...
        'recognitionTruth_v2', []);
end

function ensure_recognition_v2_path()
    fusionDir = fileparts(mfilename('fullpath'));
    addpath(fullfile(fusionDir, 'recognition_v2'), '-begin');
end

function identity = copy_published_attributes(track, identity)
    if ~isfield(track, 'sensor_attrs') || ~isstruct(track.sensor_attrs)
        return;
    end

    attrs = track.sensor_attrs;

    if isfield(attrs, 'iff_code') && isnumeric(attrs.iff_code) && ...
            isscalar(attrs.iff_code) && isfinite(attrs.iff_code) && attrs.iff_code >= 0
        identity.iff_code = attrs.iff_code;
    end

    if isfield(attrs, 'esm_info') && isstruct(attrs.esm_info)
        identity.esm_info = attrs.esm_info;
        if isfield(attrs.esm_info, 'model_name') && ~isempty(attrs.esm_info.model_name)
            identity.model_name = char(string(attrs.esm_info.model_name));
        end
    end

    if isfield(attrs, 'adsb_info') && isstruct(attrs.adsb_info)
        if isfield(attrs.adsb_info, 'icao_code') && ~isempty(attrs.adsb_info.icao_code)
            identity.adsb_icao = char(string(attrs.adsb_info.icao_code));
        end
        if isfield(attrs.adsb_info, 'callsign') && ~isempty(attrs.adsb_info.callsign)
            identity.adsb_callsign = char(string(attrs.adsb_info.callsign));
        end
    end
end

function truth = recognition_truth_from_track(track, preprocessed, batchId)
    truth = [];

    if ~isstruct(preprocessed) || ~isfield(preprocessed, 'ground_truth_ref') || ...
            isempty(preprocessed.ground_truth_ref)
        return;
    end

    targetId = get_field_default(track, 'target_id_true', []);
    if isempty(targetId) || targetId <= 0
        return;
    end

    gt = preprocessed.ground_truth_ref;
    if ~isfield(gt, 'target_info') || isempty(gt.target_info) || ...
            ~isfield(gt.target_info, 'id')
        return;
    end

    idx = find([gt.target_info.id] == targetId, 1);
    if isempty(idx)
        return;
    end

    info = gt.target_info(idx);
    truth = struct();
    truth.batch = batchId;
    truth.time = get_field_default(track, 'time', []);
    truth.target_id_true = targetId;
    truth.type = get_field_default(info, 'type_code', 0);
    truth.friendfoe = get_field_default(info, 'affiliation', 0);
    truth.military = get_field_default(info, 'military', 0);
    truth.interClass = get_field_default(info, 'interClass', 0);
end

function rec = fallback_recognition(track)
    rec = struct();
    rec.batch = get_field_default(track, 'id', []);
    rec.time = get_field_default(track, 'time', []);
    rec.type = infer_type_from_track(track);
    rec.friendfoe = 0;
    rec.military = military_from_type(rec.type);
    rec.interClass = inter_class_from_type(rec.type);
end

function recConf = fallback_recognition_conf(rec)
    recConf = struct();
    recConf.batch = get_field_default(rec, 'batch', []);
    recConf.time = get_field_default(rec, 'time', []);
    recConf.type = 0.35;
    recConf.friendfoe = 1;
    recConf.military = 0.35;
    recConf.interClass = 0.35;
end

function typeCode = infer_type_from_track(track)
    speed = norm(get_field_default(track, 'vel_ecef', [0, 0, 0]));
    pos = get_field_default(track, 'pos_ecef', [0, 0, 0]);
    altitude = ecef_altitude(pos);

    if speed < 30
        typeCode = 4;
    elseif speed < 250
        typeCode = 2;
    elseif altitude > 1000
        typeCode = 1;
    else
        typeCode = 3;
    end
end

function altitude = ecef_altitude(pos)
    altitude = 0;
    try
        [~, ~, altitude] = ecef_to_wgs84(pos(1), pos(2), pos(3));
    catch
        altitude = norm(pos) - 6371000;
    end
end

function code = type_code_from_label(label)
    if isnumeric(label)
        switch label
            case 1
                code = 1;
            case 2
                code = 6;
            case 3
                code = 4;
            case 4
                code = 9;
            case 5
                code = 0;
            otherwise
                code = 0;
        end
        return;
    end

    code = 0;
end

function label = type_label_from_v2(typeCode)
    switch typeCode
        case 1
            label = '战斗机';
        case 2
            label = '非战斗机';
        case 3
            label = '导弹';
        case 4
            label = '舰船';
        case 5
            label = '其它';
        otherwise
            label = '未知';
    end
end

function code = affil_code_from_label(friendfoe, military)
    if isnumeric(friendfoe)
        switch friendfoe
            case 1
                code = 1;
            case 2
                code = 2;
            case 3
                code = 3;
            otherwise
                code = 0;
        end
        return;
    end

    if isnumeric(military) && military == 2
        code = 3;
    else
        code = 0;
    end
end

function label = military_label_from_v2(militaryCode)
    switch militaryCode
        case 1
            label = '军用';
        case 2
            label = '民用';
        otherwise
            label = '未知';
    end
end

function military = military_from_type(typeCode)
    if isempty(typeCode)
        military = 0;
    elseif any(typeCode == [1, 3, 4])
        military = 1;
    else
        military = 0;
    end
end

function interClass = inter_class_from_type(typeCode)
    switch typeCode
        case {1, 2, 3}
            interClass = 1;
        case 4
            interClass = 2;
        otherwise
            interClass = 0;
    end
end

function conf = estimate_v2_confidence(recConf)
    vals = [];
    fields = {'type', 'friendfoe', 'military', 'interClass'};

    for i = 1:numel(fields)
        fieldName = fields{i};
        if isstruct(recConf) && isfield(recConf, fieldName) && ~isempty(recConf.(fieldName))
            vals(end + 1) = recConf.(fieldName); %#ok<AGROW>
        end
    end

    if isempty(vals)
        conf = 0;
    else
        conf = mean(vals);
    end

    conf = max(0, min(1, conf));
end

function lvl = source_level(sensorData)
    names = {sensorData.name};

    if any(strcmp(names, 'ADS-B'))
        lvl = 1;
    elseif any(strcmp(names, 'ADI'))
        lvl = 2;
    elseif any(strcmp(names, 'ESM'))
        lvl = 3;
    else
        lvl = 4;
    end
end

function src = source_name(sensorData)
    activeMask = false(1, numel(sensorData));
    for i = 1:numel(sensorData)
        activeMask(i) = has_source_info(sensorData(i));
    end

    names = unique({sensorData(activeMask).name}, 'stable');
    src = strjoin(names, '+');
    if isempty(src)
        src = 'FusionTrack';
    end
end

function tf = has_source_info(s)
    fields = {'track', 'rcs', 'type', 'friendfoe', 'military', 'interClass'};
    tf = false;

    for i = 1:numel(fields)
        fieldName = fields{i};
        if isfield(s, fieldName) && ~isempty(s.(fieldName))
            tf = true;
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
