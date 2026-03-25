function meas_transformed = coordinate_transform(raw_meas, ownship_state, sim_config)
% COORDINATE_TRANSFORM 将各传感器原始量测统一转换到ECEF坐标系
%
% =========================================================================
% 功能说明
% =========================================================================
% 将不同传感器在各自坐标系中的量测值, 统一转换到ECEF坐标系下的
% 位置/速度表示, 便于后续融合处理。
%
% 各传感器原始量测坐标:
%   雷达/地面雷达: [range, az, el, rdot]  → 本机NED极坐标 → ECEF
%   光电/红外:     [az, el]               → 本机NED方向 (无测距, 保留方向)
%   ESM:           [az, el]               → 本机NED方向 (无测距, 保留方向)
%   IFF:           [range, az]            → 本机NED极坐标 → ECEF (二维)
%   ADS-B:         [lat, lon, alt, vx, vy, vz] → WGS-84 → ECEF
%   TCAS:          [rel_range, rel_alt, bearing] → 本机NED → ECEF
%
% =========================================================================
% 输入
% =========================================================================
%   raw_meas      - struct数组, 原始传感器量测 (来自 run_sensor_models)
%                   每个元素:
%                     .sensor_type    - 字符串
%                     .n_detections   - 检测数
%                     .detections(d)  - struct, 每个检测
%                       .meas_type    - 量测类型
%                       .meas_value   - 量测值
%                       .meas_cov     - 量测协方差
%                       .attributes   - 附加属性
%
%   ownship_state - struct, 本机当前状态
%                     .pos_ecef  - [1x3] ECEF位置 (m)
%                     .pos_lla   - [1x3] 经纬高 (deg,deg,m)
%                     .vel_ecef  - [1x3] ECEF速度 (m/s)
%                     .attitude  - [1x3] 姿态角 (roll,pitch,yaw, rad)
%
%   sim_config    - struct, 仿真配置
%
% =========================================================================
% 输出
% =========================================================================
%   meas_transformed - struct数组, 与输入结构相同, 新增字段:
%                      .detections(d).pos_ecef     - [1x3] ECEF位置估计 (m)
%                        (仅对有测距能力的传感器有效, 否则为NaN)
%                      .detections(d).vel_ecef     - [1x3] ECEF速度估计 (m/s)
%                        (仅ADS-B有效, 否则为NaN)
%                      .detections(d).az_ned       - 方位角 NED (rad)
%                      .detections(d).el_ned       - 俯仰角 NED (rad)
%                      .detections(d).range_m      - 斜距 (m), 无测距则NaN
%                      .detections(d).coord_valid  - 是否成功转换
%
% =========================================================================
% TODO: 实现坐标转换逻辑
% =========================================================================
% 当前版本: 占位实现, 透传输入并填充NaN占位字段
%
% 实现要点:
%   1. 雷达/地面雷达: spherical_to_cartesian → NED偏移 → ned_to_ecef
%   2. 光电/ESM: 仅转换方向角到NED参考系, pos_ecef = NaN
%   3. IFF: range+az → NED(假设el=0) → ned_to_ecef
%   4. ADS-B: wgs84_to_ecef 直接转换
%   5. TCAS: range+bearing+rel_alt → NED → ned_to_ecef
% =========================================================================

    meas_transformed = raw_meas;

    for si = 1:length(raw_meas)
        for di = 1:raw_meas(si).n_detections
            % 占位: 填充转换后字段为NaN
            meas_transformed(si).detections(di).pos_ecef    = [NaN, NaN, NaN];
            meas_transformed(si).detections(di).vel_ecef    = [NaN, NaN, NaN];
            meas_transformed(si).detections(di).az_ned      = NaN;
            meas_transformed(si).detections(di).el_ned      = NaN;
            meas_transformed(si).detections(di).range_m     = NaN;
            meas_transformed(si).detections(di).coord_valid = false;
        end
    end

end
