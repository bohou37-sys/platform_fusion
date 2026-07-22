function [sensorData, conf, labels] = build_recognition_input_v31(track, preprocessed, sim_config)
% BUILD_RECOGNITION_INPUT_V31 将系统航迹/量测转换为v3.1识别算法输入

    cfg = get_v31_cfg(sim_config);
    conf = cfg.conf;
    labels = cfg.labels;
    sensorData = repmat(empty_sensor_item(), 1, 0);

    % 识别模块只使用融合航迹发布的传感器属性。不要用
    % detections.target_id_true 匹配量测：它是仿真评估真值，且与融合航迹
    % ID 不存在一一对应关系，不能进入算法链。
    sensorData = collect_track_attributes(track);

    % 对属性传感器没有给出的维度补充低置信度航迹证据，不覆盖已有结论。
    % preprocessed 保留在函数签名中以维持主流程接口兼容；不读取其中真值字段。
    sensorData = add_missing_track_evidence(sensorData, track);
end

function cfg = get_v31_cfg(sim_config)
    cfg = recognition_v31_config();
    if nargin > 0 && isstruct(sim_config) && isfield(sim_config, 'recognition_v31')
        cfg = merge_struct(cfg, sim_config.recognition_v31);
    end
end

function sensorData = collect_track_attributes(track)
    sensorData = repmat(empty_sensor_item(), 1, 0);
    attrs = get_field_default(track, 'sensor_attrs', struct());
    if ~isstruct(attrs)
        return;
    end

    source_map = { ...
        'radar_info', 'radar'; ...
        'esm_info',   'esm'; ...
        'adsb_info',  'adsb'};
    for i = 1:size(source_map, 1)
        attr_name = source_map{i, 1};
        sensor_name = source_map{i, 2};
        if ~isfield(attrs, attr_name) || ...
                ~has_recognition_attribute(attrs.(attr_name), sensor_name)
            continue;
        end
        det = struct('attributes', attrs.(attr_name));
        item = normalize_use_flags(detection_to_sensor_item(sensor_name, det, track));
        if ~isempty(item.name)
            sensorData(end + 1) = item; %#ok<AGROW>
        end
    end
end

function tf = has_recognition_attribute(attrs, sensor_name)
    tf = false;
    if ~isstruct(attrs) || isempty(attrs)
        return;
    end
    switch sensor_name
        case 'adsb'
            tf = valid_code(get_field_default(attrs, 'type_code_adsb', -1));
        case 'esm'
            tf = valid_code(get_field_default(attrs, 'target_type_code', -1)) || ...
                valid_code(get_field_default(attrs, 'affiliation_code', -1)) || ...
                ~isempty(get_field_default(attrs, 'model_name', ''));
        case 'radar'
            tf = valid_code(get_field_default(attrs, 'target_type_code', -1));
    end
end

function tf = valid_code(value)
    tf = isnumeric(value) && isscalar(value) && isfinite(value) && value > 0;
end

function item = detection_to_sensor_item(sensor_type, det, track)
    item = empty_sensor_item();
    item.name = sensor_type;
    attrs = struct();
    if isfield(det, 'attributes') && isstruct(det.attributes)
        attrs = det.attributes;
    end

    switch sensor_type
        case 'adsb'
            type_code = get_field_default(attrs, 'type_code_adsb', -1);
            if valid_code(type_code)
                item.type = type_label_from_code(type_code);
                item.friendfoe = '未知';
                item.military = military_label_from_type(type_code);
            else
                item.name = '';
            end

        case 'esm'
            if isfield(attrs, 'model_name') && ~isempty(attrs.model_name)
                item.type = type_label_from_model(attrs.model_name);
            elseif valid_code(get_field_default(attrs, 'target_type_code', -1))
                item.type = type_label_from_esm_code(attrs.target_type_code, track);
            end
            if valid_code(get_field_default(attrs, 'affiliation_code', -1))
                item.friendfoe = friendfoe_label_from_esm_code(attrs.affiliation_code);
            end
            if strcmp(item.friendfoe, '我方') || strcmp(item.friendfoe, '敌方')
                item.military = '军用';
            end

        case {'radar', 'ground_radar'}
            if valid_code(get_field_default(attrs, 'target_type_code', -1))
                item.type = type_label_from_radar_group(attrs.target_type_code, track);
            else
                item.name = '';
            end
            if ~isempty(item.name)
                item.friendfoe = '未知';
                item.military = military_label_from_type_label(item.type);
            end

        case 'tcas'
            item.type = infer_type_from_track(track);
            item.friendfoe = '未知';
            item.military = '未知';

        otherwise
            item.name = '';
    end
end

function item = infer_from_track(track)
    item = empty_sensor_item();
    item.name = 'track';
    type_code = get_field_default(track, 'type_code', 0);
    if valid_code(type_code)
        item.type = type_label_from_code(type_code);
    else
        item.type = infer_type_from_track(track);
    end
    item.friendfoe = friendfoe_label_from_track(track);
    item.military = military_label_from_type_label(item.type);
    item = normalize_use_flags(item);
end

function sensorData = add_missing_track_evidence(sensorData, track)
    if isempty(sensorData)
        sensorData = infer_from_track(track);
        return;
    end

    has_type = any(~cellfun('isempty', {sensorData.type}));
    has_friendfoe = has_known_label({sensorData.friendfoe});
    has_military = has_known_label({sensorData.military});
    fallback = infer_from_track(track);
    item = empty_sensor_item();
    item.name = 'track';
    if ~has_type
        item.type = fallback.type;
    end
    if ~has_friendfoe && ~strcmp(fallback.friendfoe, '未知')
        item.friendfoe = fallback.friendfoe;
    end
    if ~has_military
        item.military = fallback.military;
    end
    item = normalize_use_flags(item);
    if ~isempty(item.type) || ~isempty(item.friendfoe) || ~isempty(item.military)
        sensorData(end + 1) = item; %#ok<AGROW>
    end
end

function tf = has_known_label(values)
    tf = any(cellfun(@(value) ~isempty(value) && ...
        ~strcmp(char(string(value)), '未知'), values));
end

function label = friendfoe_label_from_track(track)
    affiliation = get_field_default(track, 'affiliation', 0);
    if affiliation == 1
        label = '敌方';
    elseif affiliation == 2
        label = '我方';
    else
        label = '未知';
    end
end

function item = empty_sensor_item()
    item = struct('name', '', 'type', '', 'friendfoe', '', 'military', '', ...
                  'useFriendFoe', true, 'useMilitary', true);
end

function item = normalize_use_flags(item)
    if isempty(item.friendfoe) || strcmp(item.friendfoe, '未知')
        item.useFriendFoe = false;
    end
    if isempty(item.military) || strcmp(item.military, '未知')
        item.useMilitary = false;
    end
end

function label = infer_type_from_track(track)
    speed_kmh = norm(get_field_default(track, 'vel_ecef', [0,0,0])) * 3.6;
    if speed_kmh > 2200
        label = '导弹';
    elseif speed_kmh > 900
        label = '战斗机';
    elseif speed_kmh > 650
        label = '民航';
    elseif speed_kmh > 250
        label = '无人机';
    else
        label = '直升机';
    end
end

function label = type_label_from_code(type_code)
    switch type_code
        case 1; label = '战斗机';
        case 2; label = '螺旋桨机';
        case 3; label = '直升机';
        case 4; label = '导弹';
        case 5; label = '无人机';
        case 6; label = '民航';
        case 7; label = '运输机';
        case 8; label = '预警机';
        otherwise; label = '无人机';
    end
end

function label = type_label_from_model(model_name)
    name = lower(char(string(model_name)));
    if contains(name, 'brahmos') || contains(name, 'missile')
        label = '导弹';
    elseif contains(name, 'f-16') || contains(name, 'f16') || contains(name, 'fighter')
        label = '战斗机';
    elseif contains(name, 'ah-64') || contains(name, 'ah64') || contains(name, 'helicopter')
        label = '直升机';
    elseif contains(name, 'p-3') || contains(name, 'p3')
        label = '螺旋桨机';
    elseif contains(name, 'b737') || contains(name, 'airliner')
        label = '民航';
    elseif contains(name, 'y-20') || contains(name, 'transport')
        label = '运输机';
    elseif contains(name, 'kj') || contains(name, 'awacs')
        label = '预警机';
    else
        label = '无人机';
    end
end

function label = type_label_from_radar_group(group_code, track)
    switch group_code
        case 1; label = '民航';
        case 2; label = '战斗机';
        case 3; label = '导弹';
        otherwise; label = infer_type_from_track(track);
    end
end

function label = type_label_from_esm_code(code, track)
    switch code
        case 3; label = '导弹';
        case 1; label = infer_type_from_track(track);
        otherwise; label = infer_type_from_track(track);
    end
end

function label = friendfoe_label_from_esm_code(code)
    switch code
        case 1; label = '敌方';
        case 2; label = '我方';
        otherwise; label = '未知';
    end
end

function label = military_label_from_type(type_code)
    if type_code == 6
        label = '民用';
    else
        label = '军用';
    end
end

function label = military_label_from_type_label(type_label)
    if strcmp(type_label, '民航')
        label = '民用';
    else
        label = '军用';
    end
end

function val = get_field_default(s, field, default_val)
    if isstruct(s) && isfield(s, field) && ~isempty(s.(field))
        val = s.(field);
    else
        val = default_val;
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
