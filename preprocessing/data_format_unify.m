function meas_unified = data_format_unify(meas_synced)
% DATA_FORMAT_UNIFY 将异构传感器量测统一为标准格式
%
% =========================================================================
% 功能说明
% =========================================================================
% 不同传感器输出的量测维度、类型各不相同。本函数将所有量测封装为
% 统一的标准量测结构体, 以便融合层统一处理。
%
% 标准量测结构体字段:
%   .source_sensor  - 字符串, 来源传感器类型
%   .time           - 量测时刻 (s)
%   .target_id_true - 真实目标ID (仿真用)
%   .has_position   - bool, 是否包含位置信息
%   .has_velocity   - bool, 是否包含速度信息
%   .has_identity   - bool, 是否包含身份信息
%   .pos_ecef       - [1x3], ECEF位置 (m), 无则NaN
%   .vel_ecef       - [1x3], ECEF速度 (m/s), 无则NaN
%   .az_rad         - 方位角 (rad), 无则NaN
%   .el_rad         - 俯仰角 (rad), 无则NaN
%   .range_m        - 斜距 (m), 无则NaN
%   .range_rate     - 径向速度 (m/s), 无则NaN
%   .meas_cov       - 量测协方差 (原始)
%   .meas_cov_ecef  - ECEF坐标下的协方差 (经雅克比变换)
%   .attributes     - struct, 附加属性 (身份/RCS/辐射源特征等)
%
% =========================================================================
% 输入
% =========================================================================
%   meas_synced - struct数组, 时间同步后的传感器量测
%
% =========================================================================
% 输出
% =========================================================================
%   meas_unified - struct数组, 标准化后的量测列表
%                  (展平: 所有传感器的所有检测合并为一维数组)
%
% =========================================================================
% TODO: 实现格式统一逻辑
% =========================================================================
% 当前版本: 占位实现, 展平所有检测并填充默认字段
%
% 实现要点:
%   1. 遍历所有传感器的所有检测
%   2. 根据 sensor_type 填充标准字段
%   3. 雷达/地面雷达: has_position=true, 转换pos_ecef
%   4. 光电/ESM: has_position=false, 仅保留角度
%   5. ADS-B: has_position=true, has_velocity=true
%   6. IFF: has_position=true (2D), has_identity=true
%   7. TCAS: has_position=true (粗略)
%   8. 计算ECEF下的协方差 (雅克比变换)
% =========================================================================

    meas_unified = [];
    idx = 0;

    empty_meas = struct( ...
        'source_sensor',  '', ...
        'time',           0, ...
        'target_id_true', 0, ...
        'has_position',   false, ...
        'has_velocity',   false, ...
        'has_identity',   false, ...
        'pos_ecef',       [NaN, NaN, NaN], ...
        'vel_ecef',       [NaN, NaN, NaN], ...
        'az_rad',         NaN, ...
        'el_rad',         NaN, ...
        'range_m',        NaN, ...
        'range_rate',     NaN, ...
        'meas_cov',       [], ...
        'meas_cov_ecef',  [], ...
        'attributes',     struct());

    for si = 1:length(meas_synced)
        for di = 1:meas_synced(si).n_detections
            idx = idx + 1;
            m = empty_meas;
            m.source_sensor  = meas_synced(si).sensor_type;
            m.time           = meas_synced(si).time;
            m.target_id_true = meas_synced(si).detections(di).target_id_true;
            m.meas_cov       = meas_synced(si).detections(di).meas_cov;
            m.attributes     = meas_synced(si).detections(di).attributes;

            if idx == 1
                meas_unified = m;
            else
                meas_unified(idx) = m; %#ok<AGROW>
            end
        end
    end

end
