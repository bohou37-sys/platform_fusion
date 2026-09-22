function o = normalize_blind_competition_options(o, source)
% NORMALIZE_BLIND_COMPETITION_OPTIONS 归一化盲区航迹竞争、切换保护及诊断配置。
% 输入：o为含健康检查默认值的标量struct；source为用户盲区航迹配置标量struct，
%       缺省为空struct。未知的既有字段保持原流程处理，本函数只覆盖列出的字段。
% 输出：o包含盲区航迹关联模式、固定/时长权重、替换收益与局部损失限制、有限重解
%       次数及诊断级别。距离代价为无量纲马氏距离平方；时长单位s；次数为整数。
% 默认：guarded_competition启用切换保护，age按连续健康时长在0.5～1之间赋权；
%       达到50s取下限，至少3个健康样本。未使用残差方差或其他波动稳定性模型。
%       guarded模式默认允许同盲区航迹单关系替换；新成员须连续3包明显占优，
%       replacement_confirm_count独立控制，收益沿用switch_min_gain_*。
% 对照：显式weighted_competition+fixed+confirmed_cost_weight=0.7复现旧加权
%       竞争；legacy_direct保留更早直分配。age可独立用于weighted模式消融。
% 异常：非法枚举、非有限标量、收益门槛全零、新旧门限冲突均明确报错。
% 盲区专用独立配置；timeout_s是member_timeout_s的内部映射，不与平台配置共享。
% 边界：本函数不读观测或真值、不执行状态迁移；硬/软健康解除参数独立保留。
if nargin<2 || isempty(source), source=struct(); end
assert(isstruct(o)&&isscalar(o)&&isstruct(source)&&isscalar(source), ...
    'BlindAssociation:InvalidOptions','盲区航迹关联基础配置和用户配置必须为标量struct。');
o.assignment_mode='guarded_competition'; o.confirmed_cost_weight=.7;
o.confirmed_weight_mode='age'; o.confirmed_weight_floor=.5;
o.confirmed_weight_time_s=50; o.confirmed_weight_min_samples=3;
o.switch_confirm_count=3; o.switch_max_sample_gap_factor=1.5;
o.switch_min_gain_abs=.5; o.switch_min_gain_rel=.1;
o.switch_gain_cap_ratio=.9;
o.switch_local_loss_abs=5; o.switch_local_loss_rel=.6;
o.switch_resolve_max_iterations=3;
o.same_blind_replacement_enabled=true;o.replacement_confirm_count=3;
o.diagnostic_level='summary'; o.timeout_s=o.member_timeout_s;
names={'assignment_mode','confirmed_cost_weight','confirmed_weight_mode', ...
    'confirmed_weight_floor','confirmed_weight_time_s','confirmed_weight_min_samples', ...
    'switch_confirm_count','switch_max_sample_gap_factor', ...
    'switch_min_gain_abs','switch_min_gain_rel','switch_gain_cap_ratio', ...
    'switch_local_loss_abs','switch_local_loss_rel','switch_resolve_max_iterations', ...
    'same_blind_replacement_enabled', ...
    'replacement_confirm_count','diagnostic_level','gate_threshold_6d'};
for k=1:numel(names)
    if isfield(source,names{k}), o.(names{k})=source.(names{k}); end
end
o.assignment_mode=normalize_choice(o.assignment_mode, ...
    {'weighted_competition','guarded_competition','legacy_direct'}, ...
    'BlindAssociation:InvalidMode','盲区航迹关联模式');
if ~strcmp(o.assignment_mode,'legacy_direct') && ...
        isfield(source,'direct_recheck_gate_6d') && ~isfield(source,'gate_threshold_6d')
    o.gate_threshold_6d=source.direct_recheck_gate_6d;
end
o.confirmed_weight_mode=normalize_choice(o.confirmed_weight_mode, ...
    {'fixed','age'},'BlindAssociation:InvalidWeightMode','确认关系权重模式');
o.diagnostic_level=normalize_choice(o.diagnostic_level, ...
    {'summary','matrix','replay'},'BlindAssociation:InvalidDiagnostics','关联诊断级别');
assert(valid_positive(o.confirmed_cost_weight)&&o.confirmed_cost_weight<=1, ...
    'BlindAssociation:InvalidWeight','确认关系固定权重必须在(0,1]。');
assert(valid_positive(o.confirmed_weight_floor)&&o.confirmed_weight_floor<=1, ...
    'BlindAssociation:InvalidWeightFloor','动态权重下限必须在(0,1]。');
assert(valid_positive(o.confirmed_weight_time_s), ...
    'BlindAssociation:InvalidWeightTime','动态权重达到下限的时长必须为有限正数(s)。');
assert(valid_positive(o.confirmed_weight_min_samples)&& ...
    o.confirmed_weight_min_samples==fix(o.confirmed_weight_min_samples), ...
    'BlindAssociation:InvalidWeightSamples','动态权重最少连续健康样本数必须为正整数。');
assert(valid_positive(o.switch_confirm_count)&&o.switch_confirm_count==fix(o.switch_confirm_count), ...
    'BlindAssociation:InvalidSwitchCount','连续切换次数必须为正整数。');
assert(valid_positive(o.gate_threshold_6d)&&valid_positive(o.switch_max_sample_gap_factor), ...
    'BlindAssociation:InvalidGate','门限和允许采样间隔倍数必须为有限正数。');
assert(valid_nonnegative(o.switch_min_gain_abs)&&valid_nonnegative(o.switch_min_gain_rel)&& ...
    (o.switch_min_gain_abs>0||o.switch_min_gain_rel>0), ...
    'BlindAssociation:InvalidSwitchGain','绝对和相对切换收益门槛必须为有限非负数，且不能同时为零。');
assert(valid_positive(o.switch_gain_cap_ratio)&&o.switch_gain_cap_ratio<1&& ...
    o.switch_min_gain_rel<=o.switch_gain_cap_ratio, ...
    'BlindAssociation:InvalidSwitchGainCap','收益限幅比例必须在(0,1)，且不得小于相对收益门槛。');
assert(valid_nonnegative(o.switch_local_loss_abs)&&valid_nonnegative(o.switch_local_loss_rel), ...
    'BlindAssociation:InvalidSwitchLoss','局部损失的绝对和相对预算必须为有限非负数。');
assert(valid_nonnegative(o.switch_resolve_max_iterations)&& ...
    o.switch_resolve_max_iterations==fix(o.switch_resolve_max_iterations), ...
    'BlindAssociation:InvalidResolveCount','额外重新求解次数必须为非负整数。');
if ~strcmp(o.assignment_mode,'legacy_direct') && isfield(source,'direct_recheck_gate_6d')
    assert(valid_positive(source.direct_recheck_gate_6d), ...
        'BlindAssociation:InvalidGate','既有盲区航迹关联软门限必须为有限正数。');
    if isfield(source,'gate_threshold_6d')
        assert(source.gate_threshold_6d==source.direct_recheck_gate_6d, ...
            'BlindAssociation:ConflictingGate','新旧盲区航迹关联软门限配置冲突。');
    end
end
assert(islogical(o.same_blind_replacement_enabled)&&isscalar(o.same_blind_replacement_enabled), ...
    'BlindAssociation:InvalidReplacementEnabled','同盲区航迹替换开关必须为逻辑标量。');
assert(valid_positive(o.replacement_confirm_count)&& ...
    o.replacement_confirm_count==fix(o.replacement_confirm_count), ...
    'BlindAssociation:InvalidReplacementCount','同盲区航迹替换连续次数必须为正整数。');
if ~strcmp(o.assignment_mode,'legacy_direct'),o.direct_recheck_gate_6d=o.gate_threshold_6d;end
o.suppress_conflict_output=true;
if isfield(source,'suppress_conflict_output'),o.suppress_conflict_output=source.suppress_conflict_output;end
assert(islogical(o.suppress_conflict_output)&&isscalar(o.suppress_conflict_output), ...
    'BlindAssociation:InvalidSuppression','冲突输出抑制开关必须为逻辑标量。');
assert(valid_positive(o.direct_hard_break_gate_6d)&& ...
    o.direct_hard_break_gate_6d>=o.gate_threshold_6d, ...
    'BlindAssociation:InvalidHardGate','硬门限必须为有限正数，且不得小于普通候选门限。');
end

function value = normalize_choice(value, allowed, error_id, description)
% NORMALIZE_CHOICE 统一配置枚举的字符表示并拒绝数组和缺失字符串。
% 输入为任意用户值、允许的字符元胞数组、错误标识与中文名称；输出为行字符。
% 无单位；标量string允许转换，其他类型或未知值明确报错，不做大小写猜测。
% 本函数只验证配置语法，不改变关联模式的处理阶段和运行状态。
if isstring(value)&&isscalar(value)&&~ismissing(value), value=char(value); end
assert(ischar(value)&&isrow(value)&&any(strcmp(value,allowed)), ...
    error_id,'%s不受支持；允许值为%s。',description,strjoin(allowed,'、'));
end

function yes = valid_positive(x)
% VALID_POSITIVE 检查有限正标量配置。
% 输入为任意配置值，输出为逻辑标量；数值的单位由调用字段约定。
% 字符串、复数、非标量、NaN和Inf均返回false，不进行隐式转换或状态修改。
yes=valid_nonnegative(x)&&x>0;
end

function yes = valid_nonnegative(x)
% VALID_NONNEGATIVE 检查有限非负实数标量配置。
% 输入为任意配置值，输出为逻辑标量；数值的单位由调用字段约定。
% 缺失值、逻辑值、复数及数组均返回false；仅用于配置边界校验，无状态副作用。
yes=isnumeric(x)&&isreal(x)&&isscalar(x)&&isfinite(x)&&x>=0;
end
