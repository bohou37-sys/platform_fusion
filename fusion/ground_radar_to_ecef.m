function ecef_tracks = ground_radar_to_ecef(ground_radar_meas, sim_config)
% GROUND_RADAR_TO_ECEF 将地面雷达球坐标量测转换为ECEF坐标系航迹
%
% =========================================================================
% 功能说明
% =========================================================================
% 对每个地面雷达站的每个球坐标检测, 依次执行:
%   [range, az, el] → spherical_to_cartesian → NED偏移
%   NED偏移        → ned_to_ecef             → ECEF位置
%   协方差         → 雅可比链式变换           → ECEF位置协方差 (3×3)
%   rdot           → 视线方向投影             → ECEF速度近似 + 速度协方差
%
% 用途: 为体系级融合 (run_system_fusion.m) 提供与 platform_tracks
%       同一坐标系 (ECEF) 的地面雷达检测航迹, 供后续关联和融合使用。
%
% =========================================================================
% 输入
% =========================================================================
%   ground_radar_meas - struct数组, 地面雷达站量测
%                       每个元素字段:
%                         .sensor_id     - 整数, 雷达站编号
%                         .sensor_type   - 'ground_radar'
%                         .time          - 量测时刻 (s)
%                         .updated       - 逻辑, 本步是否采样
%                         .n_detections  - 检测目标数
%                         .detections    - struct数组:
%                           .meas_type    - 'range_az_el_rdot'
%                           .meas_value   - [range(m), az(rad), el(rad), rdot(m/s)]
%                           .meas_cov     - [4×4] 对角协方差矩阵
%                           .target_id_true - 真实目标ID (可选, 仅验证用)
%                           .attributes   - struct (RCS等)
%
%   sim_config        - struct, 仿真配置
%                         .ground_radars - struct数组, 站配置:
%                           .id, .pos_lla [lat,lon,alt], .params
%                         .ground_truth_ref - struct (可选, 仅验证模式)
%
% =========================================================================
% 输出
% =========================================================================
%   ecef_tracks - struct数组, ECEF坐标系下的地面雷达检测航迹
%                 每个元素字段:
%                   .id                - 整数, 暂为0 (由融合层分配)
%                   .time              - 量测时刻 (s)
%                   .pos_ecef          - [1×3] ECEF位置 (m)
%                   .vel_ecef          - [1×3] ECEF速度近似 (m/s, 仅径向分量已知)
%                   .cov               - [6×6] 状态协方差 [pos; vel]
%                   .status            - 'tentative' (未确认的新检测)
%                   .source            - 字符串, 如 'GR1'
%                   .station_id        - 来源雷达站编号
%                   .sensor_type       - 'ground_radar'
%                   .datalink_latency  - 数据链时延 (s)
%                   .meas_spherical    - 原始球坐标量测 (调试用)
%                   .station_lla       - 雷达站LLA (调试用)
%                   .target_id_true    - 真实目标ID (来自输入, 仅验证用)
%
% =========================================================================
% 依赖
% =========================================================================
%   spherical_to_cartesian.m  — 球坐标→NED偏移
%   ned_to_ecef.m             — NED→ECEF
%   wgs84_to_ecef.m           — LLA→ECEF (雷达站位置)
%
% =========================================================================
% 实现说明
% =========================================================================
%   阶段1独立功能: 仅做坐标转换, 不做关联/融合
%   速度仅含径向分量 (rdot投影), 正交方向以大先验协方差表示
%   多站检测同一目标各自独立转换, 去重由阶段2关联完成
% =========================================================================

    % --- 输入检查 ---
    ecef_tracks = [];
    if isempty(ground_radar_meas)
        return;
    end

    % --- 可配置常量 ---
    SIGMA_UNOBSERVED  = 500;     % 未观测速度分量先验标准差 (m/s)
    RANGE_MIN         = 1e-6;    % 最小斜距阈值 (防除零)

    % --- 验证模式: 是否有真相数据 ---
    has_truth = isfield(sim_config, 'ground_truth_ref') && ...
                ~isempty(sim_config.ground_truth_ref);
    if has_truth
        gt = sim_config.ground_truth_ref;
        err_accum = [];  % 累积3D误差用于统计
    end

    % --- 遍历每个地面雷达站的量测 ---
    track_idx = 0;

    for mi = 1:length(ground_radar_meas)
        meas = ground_radar_meas(mi);

        % 跳过未采样或零检测的站
        if ~meas.updated || meas.n_detections == 0
            continue;
        end

        % --- 匹配雷达站配置 ---
        station = find_station_by_id(sim_config.ground_radars, meas.sensor_id);
        if isempty(station)
            fprintf('[ground_radar_to_ecef] 警告: 未找到地面雷达站ID=%d的配置\n', ...
                meas.sensor_id);
            continue;
        end

        % 雷达站ECEF位置
        station_pos_ecef = wgs84_to_ecef(station.pos_lla(1), ...
            station.pos_lla(2), station.pos_lla(3));

        % 数据链时延 (s), 默认0
        if isfield(station.params, 'datalink_latency')
            datalink_latency = station.params.datalink_latency;
        else
            datalink_latency = 0;
        end

        % NED→ECEF旋转矩阵 (从 ned_to_ecef.m 提取)
        R_ned2ecef = get_ned_to_ecef_rotation(station.pos_lla);

        % 信号源标识
        source_str = sprintf('GR%d', meas.sensor_id);

        % --- 遍历该站所有检测 ---
        for di = 1:meas.n_detections
            det = meas.detections(di);

            % 提取球坐标量测
            range_meas = det.meas_value(1);
            az_meas    = det.meas_value(2);
            el_meas    = det.meas_value(3);
            rdot_meas  = det.meas_value(4);

            % 防除零: 斜距过小则跳过
            if range_meas < RANGE_MIN
                continue;
            end

            % ===== 步骤1: 球坐标 → NED偏移 =====
            [dx, dy, dz] = spherical_to_cartesian(range_meas, az_meas, el_meas);
            pos_ned = [dx, dy, dz];

            % ===== 步骤2: NED偏移 → ECEF位置 =====
            pos_ecef = ned_to_ecef(pos_ned, station_pos_ecef, station.pos_lla);

            % ===== 步骤3: 协方差变换 (球坐标→ECEF) =====
            cov_spherical = det.meas_cov;
            sigma_r   = sqrt(max(cov_spherical(1,1), 1e-12));
            sigma_az  = sqrt(max(cov_spherical(2,2), 1e-12));
            sigma_el  = sqrt(max(cov_spherical(3,3), 1e-12));
            sigma_rdot = sqrt(max(cov_spherical(4,4), 1e-12));

            % 球坐标→NED的雅可比 (3×3)
            J_ned_spherical = compute_spherical_to_ned_jacobian( ...
                range_meas, az_meas, el_meas);

            % NED→ECEF的雅可比 = R_ned2ecef (旋转矩阵)
            % 链式: J_ecef_spherical = R_ned2ecef * J_ned_spherical
            J_ecef_spherical = R_ned2ecef * J_ned_spherical;

            % 球坐标位置协方差 (3×3对角)
            P_spherical_pos = diag([sigma_r^2, sigma_az^2, sigma_el^2]);

            % ECEF位置协方差 (3×3)
            P_pos = J_ecef_spherical * P_spherical_pos * J_ecef_spherical';

            % ===== 步骤4: 径向速度 → ECEF速度近似 =====
            % 视线方向单位向量 (NED坐标系)
            los_ned = pos_ned / range_meas;

            % 视线方向转到ECEF
            los_ecef = (R_ned2ecef * los_ned(:))';

            % ECEF速度 (仅径向分量, 正交分量=0)
            vel_ecef = rdot_meas * los_ecef;

            % ===== 步骤5: 速度协方差 (3×3) =====
            % 沿LOS方向: 由rdot精度决定
            P_along = sigma_rdot^2 * (los_ecef(:) * los_ecef(:)');

            % 正交方向: 大先验协方差 (未观测)
            P_orth = SIGMA_UNOBSERVED^2 * (eye(3) - los_ecef(:) * los_ecef(:)');

            P_vel = P_along + P_orth;

            % ===== 步骤6: 组装6×6全状态协方差 =====
            P_full = zeros(6, 6);
            P_full(1:3, 1:3) = P_pos;
            P_full(4:6, 4:6) = P_vel;

            % ===== 步骤7: 构建输出struct =====
            track_idx = track_idx + 1;
            ecef_tracks(track_idx).id               = 0;  % 由融合层分配
            ecef_tracks(track_idx).time             = meas.time;
            ecef_tracks(track_idx).pos_ecef         = pos_ecef;
            ecef_tracks(track_idx).vel_ecef         = vel_ecef;
            ecef_tracks(track_idx).cov              = P_full;
            ecef_tracks(track_idx).status           = 'tentative';
            ecef_tracks(track_idx).source           = source_str;
            ecef_tracks(track_idx).station_id       = meas.sensor_id;
            ecef_tracks(track_idx).sensor_type      = 'ground_radar';
            ecef_tracks(track_idx).datalink_latency = datalink_latency;
            ecef_tracks(track_idx).meas_spherical   = det.meas_value;
            ecef_tracks(track_idx).station_lla      = station.pos_lla;

            % 原样转发地面雷达v2识别属性。当前正式字段为rcs、type、
            % friendfoe、military和interClass；本坐标转换函数不重命名、
            % 推断或融合属性，字段适配由run_system_fusion的站级航迹层负责。
            if isfield(det, 'attributes')
                ecef_tracks(track_idx).attributes = det.attributes;
            else
                ecef_tracks(track_idx).attributes = struct();
            end

            % 保留真实目标ID (若存在, 用于验证)
            if isfield(det, 'target_id_true')
                ecef_tracks(track_idx).target_id_true = det.target_id_true;
            else
                ecef_tracks(track_idx).target_id_true = -1;
            end

            % ===== 验证模式: 对比真值 =====
            if has_truth && isfield(det, 'target_id_true') && det.target_id_true > 0
                tid = det.target_id_true;
                % 查找真值位置 (按步索引或时间)
                pos_true = get_true_position(gt, tid, meas.time);
                if ~isempty(pos_true)
                    err3d = norm(pos_ecef - pos_true);
                    err_accum(end+1) = err3d; %#ok<AGROW>
                end
            end
        end
    end

    % % --- 验证模式: 输出误差统计 ---
    % if has_truth && ~isempty(err_accum)
    %     err_mean = mean(err_accum);
    %     err_max  = max(err_accum);
    %     fprintf('[ground_radar_to_ecef] 转换验证: %d个检测, ', length(err_accum));
    %     fprintf('3D误差 均值=%.1f m, 最大=%.1f m\n', err_mean, err_max);
    % end

    % 若无有效检测则返回空
    if track_idx == 0
        ecef_tracks = [];
    end

end

% =========================================================================
% 辅助函数: 按ID查找地面雷达站配置
% =========================================================================
function station = find_station_by_id(ground_radars, sensor_id)
    station = [];
    for i = 1:length(ground_radars)
        if ground_radars(i).id == sensor_id
            station = ground_radars(i);
            return;
        end
    end
end

% =========================================================================
% 辅助函数: 提取NED→ECEF旋转矩阵 (复用 ned_to_ecef.m 逻辑)
% =========================================================================
function R = get_ned_to_ecef_rotation(ref_lla)
    % 从 ned_to_ecef.m 提取的旋转矩阵
    % 满足: pos_ecef = (R * pos_ned(:))' + ref_ecef(:)'
    % 即 d(ecef)/d(ned) = R

    lat_rad = ref_lla(1) * pi / 180;
    lon_rad = ref_lla(2) * pi / 180;

    R = [-sin(lat_rad)*cos(lon_rad), -sin(lon_rad), -cos(lat_rad)*cos(lon_rad);
         -sin(lat_rad)*sin(lon_rad),  cos(lon_rad), -cos(lat_rad)*sin(lon_rad);
          cos(lat_rad),               0,            -sin(lat_rad)];
end

% =========================================================================
% 辅助函数: 计算球坐标→NED偏移的雅可比矩阵 (3×3)
% =========================================================================
function J = compute_spherical_to_ned_jacobian(range, az, el)
    % 球坐标→NED偏移:
    %   dx = range * cos(el) * cos(az)
    %   dy = range * cos(el) * sin(az)
    %   dz = -range * sin(el)
    %
    % 雅可比 J = d[dx,dy,dz] / d[range, az, el]

    cel = cos(el);
    sel = sin(el);
    caz = cos(az);
    saz = sin(az);

    % d(dx)/d(range)  d(dx)/d(az)          d(dx)/d(el)
    % d(dy)/d(range)  d(dy)/d(az)          d(dy)/d(el)
    % d(dz)/d(range)  d(dz)/d(az)          d(dz)/d(el)
    J = [cel*caz,  -range*cel*saz,  -range*sel*caz;
         cel*saz,   range*cel*caz,  -range*sel*saz;
         -sel,      0,              -range*cel];
end

% =========================================================================
% 辅助函数: 从真相数据中查找目标的真实ECEF位置
% =========================================================================
function pos_true = get_true_position(gt, target_id, t)
    % 按目标ID和时间查找真值ECEF位置
    pos_true = [];

    if ~isfield(gt, 'target_traj') || ~isfield(gt, 'target_info')
        return;
    end

    % 定位目标索引
    tidx = -1;
    for i = 1:gt.n_targets
        if gt.target_info(i).id == target_id
            tidx = i;
            break;
        end
    end
    if tidx < 0
        return;
    end

    % 定位时间步 (最近邻)
    traj = gt.target_traj(tidx);
    if ~isfield(traj, 'time') || isempty(traj.time)
        return;
    end

    [~, k] = min(abs(traj.time - t));
    if k > 0 && k <= size(traj.pos_ecef, 2)
        pos_true = traj.pos_ecef(:, k)';
    end
end
