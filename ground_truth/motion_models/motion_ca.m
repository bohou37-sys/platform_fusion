function state_next = motion_ca(state, dt)
% MOTION_CA 匀加速运动模型 (Constant Acceleration)
%
% 目标以恒定加速度运动
%
% 状态向量: state = [x, y, z, vx, vy, vz, ax, ay, az]  (9维)
%   [x, y, z]    - 位置 (m)
%   [vx, vy, vz] - 速度 (m/s)
%   [ax, ay, az] - 加速度 (m/s^2)
%
% 状态转移方程:
%   x(k+1)  = x(k) + vx(k)*dt + 0.5*ax(k)*dt^2
%   vx(k+1) = vx(k) + ax(k)*dt
%   ax(k+1) = ax(k)
%   (y, z 同理)
%
% 输入:
%   state - [1x9] 或 [9x1], 当前状态 [x, y, z, vx, vy, vz, ax, ay, az]
%   dt    - 标量, 时间步长 (秒)
%
% 输出:
%   state_next - [1x9], 下一时刻状态

    state = state(:)';  % 确保行向量

    % 状态转移矩阵 F (9x9)
    F = [1, 0, 0, dt, 0,  0,  0.5*dt^2, 0,        0;
         0, 1, 0, 0,  dt, 0,  0,        0.5*dt^2,  0;
         0, 0, 1, 0,  0,  dt, 0,        0,         0.5*dt^2;
         0, 0, 0, 1,  0,  0,  dt,       0,         0;
         0, 0, 0, 0,  1,  0,  0,        dt,        0;
         0, 0, 0, 0,  0,  1,  0,        0,         dt;
         0, 0, 0, 0,  0,  0,  1,        0,         0;
         0, 0, 0, 0,  0,  0,  0,        1,         0;
         0, 0, 0, 0,  0,  0,  0,        0,         1];

    state_next = (F * state(:))';

end
