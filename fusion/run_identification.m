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
% 识别流程 (待实现)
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
% 占位实现 (待替换)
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
        'level', 4, 'source', 'track'), 1, n);

    type_labels = {'未知','战斗机','螺旋桨机','直升机','导弹','无人机','民航'};

    for i = 1:n
        identity(i).id = system_tracks(i).id;

        % TODO: 实现多层识别逻辑
        % [1] ADS-B优先
        % [2] IFF次之
        % [3] ESM辐射源数据库比对
        % [4] 航迹运动特征推断

        % 占位: 从航迹速度做最粗略的类型猜测 (置信度很低)
        spd_kmh = norm(system_tracks(i).vel_ecef) * 3.6;
        if spd_kmh > 2000
            identity(i).type_code = 4; % 导弹
        elseif spd_kmh > 1000
            identity(i).type_code = 1; % 战斗机
        elseif spd_kmh > 600
            identity(i).type_code = 6; % 民航
        elseif spd_kmh > 200
            identity(i).type_code = 5; % 无人机/螺旋桨
        else
            identity(i).type_code = 3; % 直升机等
        end
        identity(i).label = type_labels{identity(i).type_code + 1};
        identity(i).conf  = 0.2;  % 占位置信度极低
    end

end
