function state_next = motion_ct(state, omega, dt)
% MOTION_CT 协调转弯模型 (Constant Turn / Coordinated Turn)
%
% 目标在水平面上以恒定角速率进行圆周运动，垂直方向匀速
%
% 状态向量: state = [x, y, z, vx, vy, vz]  (6维)
%   [x, y, z]    - 位置 (m)
%   [vx, vy, vz] - 速度 (m/s)
%
% 输入:
%   state - [1x6] 或 [6x1], 当前状态
%   omega - 标量, 转弯角速率 (rad/s), 正值为逆时针
%   dt    - 标量, 时间步长 (秒)
%
% 输出:
%   state_next - [1x6], 下一时刻状态
%
% 状态转移:
%   当 omega ≈ 0 时退化为CV模型
%   x(k+1)  = x(k) + sin(omega*dt)/omega * vx(k) - (1-cos(omega*dt))/omega * vy(k)
%   y(k+1)  = y(k) + (1-cos(omega*dt))/omega * vx(k) + sin(omega*dt)/omega * vy(k)
%   z(k+1)  = z(k) + vz(k)*dt
%   vx(k+1) = cos(omega*dt)*vx(k) - sin(omega*dt)*vy(k)
%   vy(k+1) = sin(omega*dt)*vx(k) + cos(omega*dt)*vy(k)
%   vz(k+1) = vz(k)

    state = state(:)';  % 确保行向量

    if abs(omega) < 1e-10
        % omega ≈ 0, 退化为匀速直线模型
        state_next = motion_cv(state, dt);
        return;
    end

    % 提取状态分量
    x  = state(1); y  = state(2); z  = state(3);
    vx = state(4); vy = state(5); vz = state(6);

    % 预计算三角函数
    sin_wt = sin(omega * dt);
    cos_wt = cos(omega * dt);

    % 状态转移
    x_next  = x + sin_wt/omega * vx - (1-cos_wt)/omega * vy;
    y_next  = y + (1-cos_wt)/omega * vx + sin_wt/omega * vy;
    z_next  = z + vz * dt;
    vx_next = cos_wt * vx - sin_wt * vy;
    vy_next = sin_wt * vx + cos_wt * vy;
    vz_next = vz;

    state_next = [x_next, y_next, z_next, vx_next, vy_next, vz_next];

end
