function state_next = motion_composite(state, dt, segment_info)
% MOTION_COMPOSITE 组合机动模型
%
% 通过组合和切换基本运动模型，模拟S形机动、螺旋机动、跃升/俯冲等复杂战术动作
%
% 输入:
%   state        - [1x6] 或 [1x9], 当前状态 (维度取决于当前模型)
%   dt           - 标量, 时间步长 (秒)
%   segment_info - struct, 当前航段信息:
%                  .model  - 字符串, 当前航段运动模型 ('CV','CA','CT')
%                  .omega  - 标量 (可选), CT模型转弯角速率 (rad/s)
%
% 输出:
%   state_next - 下一时刻状态 (维度与输入一致)

    state = state(:)';

    switch upper(segment_info.model)
        case 'CV'
            % 匀速直线段
            if length(state) == 9
                state6 = state(1:6);  % 忽略加速度分量
            else
                state6 = state;
            end
            state6_next = motion_cv(state6, dt);
            if length(state) == 9
                state_next = [state6_next, 0, 0, 0]; % 加速度归零
            else
                state_next = state6_next;
            end

        case 'CA'
            % 匀加速段
            if length(state) == 6
                % 需要扩展为9维 (加速度默认0)
                state9 = [state, 0, 0, 0];
            else
                state9 = state;
            end
            state9_next = motion_ca(state9, dt);
            if length(state) == 6
                state_next = state9_next(1:6);
            else
                state_next = state9_next;
            end

        case 'CT'
            % 协调转弯段
            omega = 0;
            if isfield(segment_info, 'omega')
                omega = segment_info.omega;
            end
            if length(state) >= 6
                state6 = state(1:6);
            else
                error('CT模型至少需要6维状态向量');
            end
            state6_next = motion_ct(state6, omega, dt);
            if length(state) == 9
                state_next = [state6_next, 0, 0, 0];
            else
                state_next = state6_next;
            end

        otherwise
            error('未知运动模型: %s', segment_info.model);
    end

end
