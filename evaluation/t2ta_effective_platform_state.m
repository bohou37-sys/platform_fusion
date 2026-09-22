function [pos, vel, t] = t2ta_effective_platform_state(event)
% T2TA_EFFECTIVE_PLATFORM_STATE 读取正式生效平台的历史状态，防止候选位置串用。
% 输入event为单条新旧微观日志；输出ECEF位置m、速度m/s及物理时刻s。
% 新日志显式effective字段优先（即使缺失值也不以其他平台替代）；旧日志仅在
% 候选与生效ID一致或没有候选ID字段时回退原位置。不能确认身份时返回NaN。
pos=nan(1,3); vel=nan(1,3); t=NaN;
if isfield(event,'effective_platform_assoc_pos_ecef')
    pos=vector(event.effective_platform_assoc_pos_ecef);
    if isfield(event,'effective_platform_assoc_vel_ecef'), vel=vector(event.effective_platform_assoc_vel_ecef); end
    if isfield(event,'effective_platform_state_time'), t=event.effective_platform_state_time; end
    return;
end
if isfield(event,'effective_platform_id')&&isfield(event,'platform_id') && ...
        ~isequal(event.effective_platform_id,event.platform_id), return; end
if isfield(event,'platform_assoc_pos_ecef'), pos=vector(event.platform_assoc_pos_ecef); end
if isfield(event,'platform_assoc_vel_ecef'), vel=vector(event.platform_assoc_vel_ecef); end
if isfield(event,'platform_state_time'), t=event.platform_state_time;
elseif isfield(event,'sample_time'), t=event.sample_time; end
end

function v = vector(x)
% VECTOR 将合法三维实数状态规范为行向量；无效输入保持缺失值。
% 输入任意状态字段，输出1×3 double，单位沿用位置或速度调用方。
v=nan(1,3);
if isnumeric(x)&&isreal(x)&&numel(x)==3, v=reshape(double(x),1,3); end
end

