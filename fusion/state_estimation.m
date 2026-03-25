function track_updated = state_estimation(track, associated_meas, filter_type, dt)
% STATE_ESTIMATION 状态估计与滤波: 用关联量测更新航迹状态
%
% =========================================================================
% 功能说明
% =========================================================================
% 对航迹执行预测-更新循环:
%   预测: 使用运动模型将航迹状态外推到当前时刻
%   更新: 利用关联量测修正预测状态
%
% 支持滤波器:
%   'EKF' — 扩展卡尔曼滤波 (Extended Kalman Filter)
%           线性化非线性量测方程, 使用雅克比矩阵
%   'UKF' — 无迹卡尔曼滤波 (Unscented Kalman Filter)
%           sigma点采样, 无需计算雅克比矩阵
%   'PF'  — 粒子滤波 (Particle Filter)
%           序贯蒙特卡洛, 适用于强非线性/非高斯场景
%
% 状态向量: x = [px, py, pz, vx, vy, vz]' (ECEF, 6维)
% 运动模型: CV (匀速直线), 过程噪声 Q
%
% =========================================================================
% 输入
% =========================================================================
%   track           - struct, 待更新的航迹
%                     .pos_ecef  - [1x3] 位置 (m)
%                     .vel_ecef  - [1x3] 速度 (m/s)
%                     .cov       - [6x6] 状态协方差
%                     .time      - 上次更新时刻 (s)
%
%   associated_meas - struct数组, 关联到此航迹的量测
%                     每个元素:
%                       .pos_ecef, .meas_cov_ecef, .source_sensor
%                     可为空 (仅做预测不更新)
%
%   filter_type     - 字符串, 滤波器类型: 'EKF' / 'UKF' / 'PF'
%                     默认: 'EKF'
%
%   dt              - 标量, 预测步长 (s)
%
% =========================================================================
% 输出
% =========================================================================
%   track_updated - struct, 更新后的航迹
%                   .pos_ecef  - [1x3] 更新后位置
%                   .vel_ecef  - [1x3] 更新后速度
%                   .cov       - [6x6] 更新后协方差
%                   .time      - 当前时刻
%                   .innovation- [Nx1] 新息向量 (最近一次更新)
%                   .S         - 新息协方差矩阵
%
% =========================================================================
% TODO: 实现状态估计逻辑
% =========================================================================
% 当前版本: 占位实现, 仅做CV预测不更新
%
% EKF实现要点:
%   预测:
%     x_pred = F * x
%     P_pred = F * P * F' + Q
%   更新:
%     z_pred = h(x_pred)         % 量测预测
%     H = dh/dx|x_pred           % 量测雅克比
%     S = H * P_pred * H' + R    % 新息协方差
%     K = P_pred * H' / S        % 卡尔曼增益
%     x = x_pred + K * (z - z_pred)
%     P = (I - K*H) * P_pred
% =========================================================================

    if nargin < 3 || isempty(filter_type)
        filter_type = 'EKF';
    end

    track_updated = track;

    % 占位: CV预测 (不更新)
    if ~isempty(dt) && dt > 0
        track_updated.pos_ecef = track.pos_ecef + track.vel_ecef * dt;
        % 速度不变 (CV假设)
        % 协方差膨胀 (简化)
        if isfield(track, 'cov') && ~isempty(track.cov)
            q = 1.0;  % 过程噪声强度 (m/s^2)^2
            Q = q * dt * eye(6);
            F = [eye(3), dt*eye(3); zeros(3), eye(3)];
            track_updated.cov = F * track.cov * F' + Q;
        end
    end

    track_updated.innovation = [];
    track_updated.S          = [];

end
