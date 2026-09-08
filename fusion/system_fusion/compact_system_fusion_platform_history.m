function compact_tracks = compact_system_fusion_platform_history( ...
        platform_tracks, frame_time)
% COMPACT_SYSTEM_FUSION_PLATFORM_HISTORY 压缩体系融合内部的平台历史快照。
%
% =========================================================================
% 一、函数职责
% =========================================================================
% 数据链报文存在传输时延。报文到达体系模块后，必须回到报文sample_time，
% 使用当时的平台航迹状态执行T2TF关联。因此run_system_fusion需要维护一份
% 固定长度的平台历史环形缓冲。
%
% 平台级实时输出通常还包含sensor_attrs、sensor_batch_bindings、source、
% contributing_sources以及其他识别接口字段。这些字段对历史时刻的6维运动学
% 关联没有作用；若按50 Hz连续保存30 s，会显著增加体系模块自身的常驻内存。
%
% 本函数把完整平台航迹转换为只包含以下字段的轻量历史快照：
%   id             - 平台航迹批号；
%   time           - 该航迹状态的物理时刻，单位s；
%   pos_ecef       - ECEF位置，1x3，单位m；
%   vel_ecef       - ECEF速度，1x3，单位m/s；
%   cov            - 至少覆盖位置和速度的协方差，通常为6x6；
%   target_id_true - 仅供仿真离线评估的真值探针，不进入在线关联代价。
%
% =========================================================================
% 二、输入
% =========================================================================
% platform_tracks
%   run_platform_fusion在当前仿真步输出的完整struct数组，可以为空。函数只读
%   访问该数组，不会删除或改写实时接口中的sensor_batch_bindings等字段。
%
% frame_time
%   当前历史帧的物理时刻，单位s。若某条平台航迹没有合法time字段，则使用
%   frame_time作为回退值。必须为有限实数标量。
%
% =========================================================================
% 三、输出
% =========================================================================
% compact_tracks
%   与输入具有相同数组形状的轻量struct数组。输入为空时返回0x1类型稳定空
%   数组。输出故意不含sensor_batch_bindings；这只影响体系模块内部历史，
%   不影响当前帧实时platform_tracks和最终system_tracks。
%
% =========================================================================
% 四、异常与兼容行为
% =========================================================================
%   - platform_tracks为空时兼容MATLAB常用的普通[]和空struct数组；非空且
%     不是struct时抛出InvalidTracks，避免静默生成错误历史；
%   - frame_time非法时抛出InvalidFrameTime；
%   - 可选字段缺失时使用保守默认值：time回退到frame_time、velocity置零、
%     covariance置空、target_id_true置-1；
%   - id和pos_ecef属于关联必需字段。字段缺失时保留NaN占位，使下游验证或
%     代价构造能够显式暴露问题，而不是误用其他批号或坐标。
%
% =========================================================================
% 五、模块边界
% =========================================================================
% 本函数只做内存中的字段投影，不写磁盘、不读取GUI历史、不调用平台融合，
% 也不承担回放数据压缩。它属于体系级关联融合内部实现细节。

if ~isnumeric(frame_time) || ~isscalar(frame_time) || ...
        ~isreal(frame_time) || ~isfinite(frame_time)
    error('compact_system_fusion_platform_history:InvalidFrameTime', ...
        'frame_time必须是有限实数标量，单位s。');
end

template = struct( ...
    'id', NaN, ...
    'time', double(frame_time), ...
    'pos_ecef', nan(1, 3), ...
    'vel_ecef', zeros(1, 3), ...
    'cov', [], ...
    'target_id_true', -1);

if isempty(platform_tracks)
    compact_tracks = repmat(template, 0, 1);
    return;
end
if ~isstruct(platform_tracks)
    error('compact_system_fusion_platform_history:InvalidTracks', ...
        '非空platform_tracks必须是struct数组。');
end

compact_tracks = repmat(template, size(platform_tracks));
for track_index = 1:numel(platform_tracks)
    source_track = platform_tracks(track_index);

    if isfield(source_track, 'id') && isnumeric(source_track.id) && ...
            isscalar(source_track.id) && isfinite(source_track.id)
        compact_tracks(track_index).id = double(source_track.id);
    end

    if isfield(source_track, 'time') && isnumeric(source_track.time) && ...
            isscalar(source_track.time) && isfinite(source_track.time)
        compact_tracks(track_index).time = double(source_track.time);
    end

    if isfield(source_track, 'pos_ecef') && isnumeric(source_track.pos_ecef) && ...
            numel(source_track.pos_ecef) >= 3 && ...
            all(isfinite(source_track.pos_ecef(1:3)))
        compact_tracks(track_index).pos_ecef = ...
            reshape(double(source_track.pos_ecef(1:3)), 1, 3);
    end

    if isfield(source_track, 'vel_ecef') && isnumeric(source_track.vel_ecef) && ...
            numel(source_track.vel_ecef) >= 3 && ...
            all(isfinite(source_track.vel_ecef(1:3)))
        compact_tracks(track_index).vel_ecef = ...
            reshape(double(source_track.vel_ecef(1:3)), 1, 3);
    end

    if isfield(source_track, 'cov') && isnumeric(source_track.cov) && ...
            ismatrix(source_track.cov) && size(source_track.cov, 1) >= 6 && ...
            size(source_track.cov, 2) >= 6
        compact_tracks(track_index).cov = double(source_track.cov(1:6, 1:6));
    end

    if isfield(source_track, 'target_id_true') && ...
            isnumeric(source_track.target_id_true) && ...
            isscalar(source_track.target_id_true) && ...
            isfinite(source_track.target_id_true)
        compact_tracks(track_index).target_id_true = ...
            double(source_track.target_id_true);
    end
end
end
