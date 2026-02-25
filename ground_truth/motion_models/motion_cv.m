function state_next = motion_cv(state, dt)
% MOTION_CV 匀速运动模型 (Constant Velocity)
%
% 目标以恒定速度直线运动，无加速度
%
% 状态向量: state = [x, y, z, vx, vy, vz]  (6维)
%   [x, y, z]    - 位置 (m), ECEF或NED坐标
%   [vx, vy, vz] - 速度 (m/s)
%
% 状态转移方程:
%   x(k+1) = x(k) + vx(k)*dt
%   y(k+1) = y(k) + vy(k)*dt
%   z(k+1) = z(k) + vz(k)*dt
%   vx(k+1) = vx(k)
%   vy(k+1) = vy(k)
%   vz(k+1) = vz(k)
%
% 输入:
%   state - [1x6] 或 [6x1], 当前状态 [x, y, z, vx, vy, vz]
%   dt    - 标量, 时间步长 (秒)
%
% 输出:
%   state_next - [1x6], 下一时刻状态

    state = state(:)';  % 确保行向量

    % 状态转移矩阵 F (6x6)
    F = [1, 0, 0, dt, 0,  0;
         0, 1, 0, 0,  dt, 0;
         0, 0, 1, 0,  0,  dt;
         0, 0, 0, 1,  0,  0;
         0, 0, 0, 0,  1,  0;
         0, 0, 0, 0,  0,  1];

    state_next = (F * state(:))';

end
