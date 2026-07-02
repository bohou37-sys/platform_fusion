function due = sensor_update_due(k, dt, data_rate)
% SENSOR_UPDATE_DUE 判断当前仿真步是否为该传感器的数据率采样时刻
%
% 用"采样计数跨越"替代旧的"连续时间 mod(t, 1/data_rate) 取模"判据。
% 原判据在传感器数据率高于仿真步进率(1/dt)的一半时会永远判定为"到达采样时刻"
% (即高频传感器如光电告警 48Hz 在 dt=0.1s 下会退化为每步都刷新, 实际48Hz节奏丢失)。
% 这里按 floor(k*data_rate*dt) 是否较上一仿真步增加来判断是否采样。这样即使
% data_rate 不是 1/dt 的整数约数，也能在平均意义上严格保持标称数据率。
%
% 输入:
%   k         - 整数, 当前仿真步索引 (从1开始)
%   dt        - 标量, 仿真步长 (s) (见 default_sim_config.m)
%   data_rate - 标量, 传感器数据率 (Hz)
%
% 输出:
%   due - 逻辑值, true 表示本步该传感器应产生新量测(即使可能0个探测目标);
%         false 表示本步跳过(采样周期未到, 不应输出量测)
%
% 说明:
%   当前步的累计采样数为 floor(k * data_rate * dt)。
%   若它大于上一仿真步 floor((k-1) * data_rate * dt), 表示本步跨过了一个采样时刻。
%   若 data_rate > 1/dt (传感器比仿真步进还快), 本函数最多每步返回一次 true,
%   即该传感器的输出会被限幅到 1/dt。若需要完整还原某传感器的真实数据率, 应确保
%   sim_config.dt <= 1/该传感器data_rate (见 claude.md §7 关于dt与传感器节奏的说明)。

    if nargin < 3 || isempty(data_rate) || data_rate <= 0
        due = false;
        return;
    end

    prev_sample_count = floor((k - 1) * data_rate * dt);
    curr_sample_count = floor(k * data_rate * dt);
    due = (curr_sample_count > prev_sample_count);

end
