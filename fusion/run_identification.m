function identity = run_identification(system_tracks, preprocessed, sim_config)
% RUN_IDENTIFICATION 目标综合识别: 融合全传感器属性进行多层级身份判定
%
% =========================================================================
% 功能说明
% =========================================================================
% 对体系级航迹中的每个目标，综合利用所有传感器提供的属性信息，
% 按优先级进行身份识别（敌我属性 + 目标类型 + 型号推断）。
%
% 四级识别优先级（由高到低）:
%   Level 1 — ADS-B识别: 收到有效ADS-B广播 → 直接获取ICAO/航班号/机型
%   Level 2 — IFF识别:   收到有效IFF应答   → 判定敌我 + 高度核验
%   Level 3 — ESM识别:   截获辐射源信号    → 比对频率/PRI/PW数据库
%   Level 4 — 航迹推断:  无上述信息        → 从运动特征(速度/高度/机动性)推断
%
% =========================================================================
% 输入
% =========================================================================
%   system_tracks - struct数组, 体系级融合航迹
%                   (来自 run_system_fusion.m 输出)
%                   关键字段:
%                     .id            - 体系级航迹编号
%                     .pos_ecef      - [1x3] 位置 ECEF (m)
%                     .vel_ecef      - [1x3] 速度 ECEF (m/s)
%                     .sensor_attrs  - struct:
%                       .adsb_info   - struct或[], ADS-B信息
%                       .iff_code    - 整数或-1, IFF应答码
%                       .esm_info    - struct或[], ESM辐射源特征
%
%   preprocessed  - struct, 完整预处理输出 (含所有传感器量测属性)
%                   字段: .onboard_meas, .ground_radar_meas,
%                         .ownship_state, .time, .step
%                   说明: 识别模块可从中提取原始传感器属性数据
%
%   sim_config    - struct, 仿真配置
%                     .dt, .ref_lla
%                     .ground_truth_ref (仅仿真调试用)
%
% =========================================================================
% 输出
% =========================================================================
%   identity - struct数组, 每条航迹的识别结果 (与 system_tracks 一一对应)
%              字段:
%                .id           - 与 system_tracks.id 对应的航迹编号
%                .affil        - 敌我属性: 0=未知, 1=敌方, 2=我方, 3=民航
%                .type_code    - 目标类型: 0=未知, 1=战斗机, 2=螺旋桨机,
%                                          3=直升机, 4=导弹, 5=无人机, 6=民航
%                .label        - 字符串, 类型标签 (如 '战斗机')
%                .model_name   - 字符串, 推断型号 (如 'F-16', 未知则 '未知')
%                .conf         - 置信度 [0, 1]
%                .iff_code     - 整数或-1, IFF应答编码 (-1表示无应答)
%                .esm_info     - struct或[], ESM截获的辐射特征
%                .adsb_icao    - 字符串或'', ADS-B的ICAO地址
%                .adsb_callsign- 字符串或'', ADS-B的航班号
%                .level        - 识别层级: 1/2/3/4 (越小越可靠)
%                .source       - 字符串, 识别来源 ('adsb'/'iff'/'esm'/'track')
%
% =========================================================================
% 识别流程 (v3.1算法接入)
% =========================================================================
%   for each track:
%     [1] ADS-B识别:
%         if track.sensor_attrs.adsb_info 不为空:
%             identity.adsb_icao    = adsb_info.icao;
%             identity.adsb_callsign= adsb_info.callsign;
%             identity.type_code    = adsb_info.type_code;  % 由type_code映射
%             identity.affil        = 3;   % 民航
%             identity.level        = 1;
%             continue
%
%     [2] IFF识别:
%         if track.sensor_attrs.iff_code > 0:
%             if code in friendly_db:
%                 identity.affil = 2; identity.level = 2
%             else:
%                 identity.affil = 0 (未证实); identity.level = 2
%             % 进一步利用ESM确定型号
%
%     [3] ESM识别:
%         if track.sensor_attrs.esm_info 不为空:
%             match = lookup_emitter_db(esm_info.freq, esm_info.pri, esm_info.pw)
%             identity.model_name = match.name; identity.type_code = match.type
%             identity.level = 3
%
%     [4] 航迹特征推断:
%         speed_kmh = norm(track.vel_ecef) * 3.6
%         altitude_m = ecef_to_wgs84(track.pos_ecef)(3)
%         if speed_kmh > 1500: type_code=1(战斗机) elseif speed_kmh > 800: type_code=6(民航)
%         identity.level = 4; identity.conf = 0.3
%
% =========================================================================
% 当前实现:
%   使用 recognition_v31/build_recognition_input_v31.m 将系统量测转换为
%   v3.1算法输入, 再调用 DS_fusion.m 得到类型/敌我/军民属性。
% =========================================================================

    n = length(system_tracks);
    if n == 0
        identity = [];
        return;
    end

    identity = repmat(struct( ...
        'id', 0, 'affil', 0, 'type_code', 0, 'label', '未知', ...
        'model_name', '未知', 'conf', 0, 'iff_code', -1, ...
        'esm_info', [], 'adsb_icao', '', 'adsb_callsign', '', ...
        'level', 4, 'source', 'recognition_v31', ...
        'military', '未知', 'recognition_v31', [], ...
        'recognition_intermediate_v31', []), 1, n);

    for i = 1:n
        identity(i).id = system_tracks(i).id;

        [sensorData, conf, labels] = build_recognition_input_v31( ...
            system_tracks(i), preprocessed, sim_config);

        try
            [recResult, recMid] = DS_fusion(sensorData, conf, labels);
        catch ME
            warning('v3.1综合识别失败(track=%d): %s', identity(i).id, ME.message);
            recResult = fallback_recognition(system_tracks(i));
            recMid = struct('error', ME.message, 'sensorData', sensorData);
        end

        identity(i).recognition_v31 = recResult;
        identity(i).recognition_intermediate_v31 = recMid;
        identity(i).type_code = type_code_from_label(recResult.type);
        identity(i).label = label_or_unknown(recResult.type);
        identity(i).affil = affil_code_from_label(recResult.friendfoe, recResult.military);
        identity(i).military = label_or_unknown(recResult.military);
        identity(i).conf = estimate_v31_confidence(recMid);
        identity(i).level = source_level(sensorData);
        identity(i).source = source_name(sensorData);
        identity(i) = copy_published_attributes(system_tracks(i), identity(i));
    end

end

function identity = copy_published_attributes(track, identity)
% 将融合器已关联到本航迹的属性原样带到兼容输出字段，不读取仿真真值。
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
            identity.model_name = label_or_unknown(attrs.esm_info.model_name);
        end
    end
    if isfield(attrs, 'adsb_info') && isstruct(attrs.adsb_info)
        if isfield(attrs.adsb_info, 'icao_code') && ~isempty(attrs.adsb_info.icao_code)
            identity.adsb_icao = label_or_unknown(attrs.adsb_info.icao_code);
        end
        if isfield(attrs.adsb_info, 'callsign') && ~isempty(attrs.adsb_info.callsign)
            identity.adsb_callsign = label_or_unknown(attrs.adsb_info.callsign);
        end
    end
end

function rec = fallback_recognition(track)
    rec.type = infer_type_from_speed(track);
    rec.friendfoe = '未知';
    rec.military = '未知';
end

function label = infer_type_from_speed(track)
    speed_kmh = norm(track.vel_ecef) * 3.6;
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

function code = type_code_from_label(label)
    switch label_or_unknown(label)
        case '战斗机'; code = 1;
        case '螺旋桨机'; code = 2;
        case '直升机'; code = 3;
        case '导弹'; code = 4;
        case '无人机'; code = 5;
        case '民航'; code = 6;
        case '运输机'; code = 7;
        case '预警机'; code = 8;
        otherwise; code = 0;
    end
end

function code = affil_code_from_label(friendfoe, military)
    ff = label_or_unknown(friendfoe);
    mil = label_or_unknown(military);
    if strcmp(ff, '敌方')
        code = 1;
    elseif strcmp(ff, '我方')
        code = 2;
    elseif strcmp(mil, '民用')
        code = 3;
    else
        code = 0;
    end
end

function conf = estimate_v31_confidence(recMid)
    conf = 0.2;
    fields = {'fusedTypeBPA', 'fusedFriendFoeBPA', 'fusedMilitaryBPA'};
    vals = [];
    for i = 1:numel(fields)
        f = fields{i};
        if isstruct(recMid) && isfield(recMid, f) && ~isempty(recMid.(f))
            bpa = recMid.(f);
            vals(end + 1) = max(bpa(1:end-1)); %#ok<AGROW>
        end
    end
    if ~isempty(vals)
        conf = mean(vals);
    end
    conf = max(0, min(1, conf));
end

function lvl = source_level(sensorData)
    names = {sensorData.name};
    if any(strcmp(names, 'adsb'))
        lvl = 1;
    elseif any(strcmp(names, 'iff'))
        lvl = 2;
    elseif any(strcmp(names, 'esm'))
        lvl = 3;
    else
        lvl = 4;
    end
end

function src = source_name(sensorData)
    names = unique({sensorData.name}, 'stable');
    src = strjoin(names, '+');
    if isempty(src)
        src = 'track';
    end
end

function label = label_or_unknown(label_in)
    if isempty(label_in)
        label = '未知';
    else
        label = char(string(label_in));
    end
end
