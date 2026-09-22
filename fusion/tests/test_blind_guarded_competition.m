function test_blind_guarded_competition()
% TEST_BLIND_GUARDED_COMPETITION 验证切换保护及重求解的行为边界。
% 职责：用可人工核算的确定性代价检验有效旧关系保护、可纠错性及首次建立。
% 输入/输出：无；失败由assert立即报告，不运行场景、不生成或覆盖仿真结果。
% 单位：马氏距离平方及加权代价无量纲，位置m，采样/到达时间s。
% 约束：测试仅调用公开状态机接口；真值字段只用于检验旁路，不决定期望配对。
% 阶段：先首次M/N建立，再执行候选考察；每次输出独立验证同站一对一。
test_weak_advantage();
test_low_cost_correction();
test_group_loss_and_cardinality();
test_useful_exchange();
test_resolve_initial_establishment();
test_resolve_single_vote();
test_resolve_bound_fallback();
test_raw_gate_and_health();
test_missing_and_cross_station();
test_dynamic_weight_history();
test_rejected_packet_lifecycle();
test_order_and_truth_independence();
test_policy_change_rejected();
fprintf('TEST_BLIND_GUARDED_COMPETITION_OK\n');
end

function test_weak_advantage()
% TEST_WEAK_ADVANTAGE 重现P1量级的连续微优势，证明三包并不自动授权替换。
% 无输入/输出；代价无量纲、时间s；原关系健康，弱候选不应清除正式配对。
[db,st,o]=fixture();p=packet([10 Inf],1);
[db,st]=establish(db,st,p,o);
p.d2=[10.197/0.7 9.017];
for t=3:7
    [db,st,x]=step(db,st,at(p,t),o);
    assert_pairs(db,[1 1]);
    assert(any(strcmp({x.original_groups.reason},'insufficient_incumbent_gain')));
    assert(x.resolve_count>=1&&x.switch_count==0);
end
% 弱候选后重新出现明显优势，必须从新包开始连续计数。
p.d2=[100 60];
for t=8:10
    [db,st,x]=step(db,st,at(p,t),o);
    if t<10,assert_pairs(db,[1 1]);else,assert_pairs(db,[1 2]);end
    q=x.groups(ismember({x.groups.action},{'pending','commit'}));
    assert(isscalar(q)&&q.streak==t-7);
end
end

function test_low_cost_correction()
% TEST_LOW_COST_CORRECTION 验证收益门槛封顶不把低代价错误关系永久锁死。
% 无输入/输出；旧加权代价0.7，新代价0.01，改善0.69应超过封顶门槛0.63。
[db,st,o]=fixture();p=packet([1 Inf],1);
[db,st]=establish(db,st,p,o);p.d2=[1 .01];
for t=3:5
    [db,st,x]=step(db,st,at(p,t),o);
    if t<5,assert_pairs(db,[1 1]);else,assert_pairs(db,[1 2]);end
    q=x.groups(ismember({x.groups.action},{'pending','commit'}));
    assert(isscalar(q)&&abs(q.required_gain-.63)<1e-10);
end
end

function test_group_loss_and_cardinality()
% TEST_GROUP_LOSS_AND_CARDINALITY 阻止整组收益或增加匹配数掩盖旧关系损害。
% 无输入/输出；均为门内合成矩阵，手算区分总目标收益与旧关系替换收益。
[db,st,o]=fixture();p=packet([10 Inf;Inf 100],1);
[db,st]=establish(db,st,p,o);
p.d2=[10 20;10 100]; % 旧7+70，新20+10；第一条损失13超过6.75。
for t=3:6
    [db,st,x]=step(db,st,at(p,t),o);assert_pairs(db,[1 1;2 2]);
    q=x.original_groups;
    assert(isscalar(q)&&q.cost_gain>0&&strcmp(q.reason,'protected_local_loss'));
end

[db,st,o]=fixture();p=packet([10 Inf],1);
[db,st]=establish(db,st,p,o);
p=packet([10 8;8 Inf],3); % 原匹配7，新两匹配16；旧成员本身反而恶化1。
for t=3:6
    [db,st,x]=step(db,st,at(p,t),o);assert_pairs(db,[1 1]);
    q=x.original_groups;
    assert(isscalar(q)&&q.cost_gain>300&&q.incumbent_gain<0&& ...
        strcmp(q.reason,'insufficient_incumbent_gain'));
end

[db,st,o]=fixture(struct('same_blind_replacement_enabled',false));p=packet(10,1);
[db,st]=establish(db,st,p,o);p=packet([100;1],3);
[db,~,x]=step(db,st,p,o);assert_pairs(db,[1 1]);
assert(any(strcmp({x.original_groups.reason},'protected_old_member_drop')), ...
    '健康旧地面成员不能仅因竞争被变成未关联。');
end

function test_useful_exchange()
% TEST_USEFUL_EXCHANGE 验证局部保护允许有界牺牲和整组原子纠错。
% 无输入/输出；旧加权代价21/14，新代价10/15，净改善10且局部损失仅1。
[db,st,o]=fixture();p=packet([30 Inf;Inf 20],1);
[db,st]=establish(db,st,p,o);p.d2=[30 10;15 20];
for t=3:5
    [db,st,x]=step(db,st,at(p,t),o);
    q=x.groups(ismember({x.groups.action},{'pending','commit'}));
    assert(isscalar(q)&&abs(q.incumbent_gain-10)<1e-10);
    if t<5,assert_pairs(db,[1 1;2 2]);else,assert_pairs(db,[1 2;2 1]);end
end
assert(x.switch_count==1&&x.switch_relation_count==2);
end

function test_resolve_initial_establishment()
% TEST_RESOLVE_INITIAL_ESTABLISHMENT 拒绝不合格交换后为空闲盲区航迹找到安全首次配对。
% 无输入/输出；旧G1-P1应保留，G2由初提议的占用P1改为可用P3。
% 首次M/N仍须两个真实报文，不能把同包原求解/重新求解累计成两票。
[db,st,o]=fixture();p=packet([10 Inf Inf],1);
[db,st]=establish(db,st,p,o);p=packet([10 8 Inf;8 Inf 100],3);
[db,st,x]=step(db,st,p,o);
assert_pairs(db,[1 1]);
assert(x.resolve_count>=1&&isequal(sortrows(x.assignments),[1 1;2 3]));
k=find([db.station_track_id]==2&[db.blind_track_id]==3,1);
assert(~isempty(k)&&sum(db(k).window)==1&&~db(k).confirmed);
assert(~any([db.station_track_id]==2&[db.blind_track_id]==1), ...
    '被拒绝的中间提议不应进入候选窗口。');
[db,~,x]=step(db,st,at(p,4),o);assert_pairs(db,[1 1;2 3]);
assert(strcmp(x.establishment_reasons{2},'confirmed'));
end

function test_resolve_single_vote()
% TEST_RESOLVE_SINGLE_VOTE 一个组被阻止而另一个组可切换时，重求解不能多投票。
% 无输入/输出；独立组G1弱优势，G2强优势；G2严格在第三个新报文提交。
[db,st,o]=fixture();p=packet([10 Inf Inf Inf;Inf Inf 10 Inf],1);
[db,st]=establish(db,st,p,o);p.d2=[100 69 Inf Inf;Inf Inf 100 10];
for t=3:5
    [db,st,x]=step(db,st,at(p,t),o);
    assert(x.resolve_count>=1);
    q=x.groups(ismember({x.groups.action},{'pending','commit'}));
    assert(isscalar(q)&&q.streak==t-2,'重求解使同一报文贡献了多次切换证据。');
    if t<5,assert_pairs(db,[1 1;2 3]);else,assert_pairs(db,[1 1;2 4]);end
end
% 重复包不得改变权重历史、窗口、候选次数或正式配对。
p=at(p,5);saved=db;state_saved=st;
[db,st,x]=step(db,st,p,o);
assert(~x.accepted_packet&&isequaln(db,saved)&&isequaln(st,state_saved));
end

function test_resolve_bound_fallback()
% TEST_RESOLVE_BOUND_FALLBACK 第二次候选仍不合格时，求解上限只回退坏连通组。
% 无输入/输出；前三关系构成两轮不同局部伤害，第四关系独立且可明显改善。
% 上限1次额外求解：坏组完整保留，有益独立组仍按三个真实报文原子提交。
[db,st,o]=fixture(struct('switch_resolve_max_iterations',1));
D=inf(4,5);D(1,1)=10;D(2,2)=100;D(3,3)=10;D(4,4)=100;
p=packet(D,1);[db,st]=establish(db,st,p,o);
p.d2=[10 20 Inf Inf Inf;Inf 100 10 Inf Inf;8 30 10 Inf Inf;Inf Inf Inf 100 10];
for t=3:5
    [db,st,x]=step(db,st,at(p,t),o);
    assert(x.resolve_count==1&&x.fallback_used,'额外求解次数上限未正确执行。');
    q=x.groups(ismember({x.groups.action},{'pending','commit'}));
    assert(isscalar(q)&&q.streak==t-2);
    expected=[1 1;2 2;3 3;4 4];if t==5,expected(4,2)=5;end
    assert_pairs(db,expected);
end
end

function test_raw_gate_and_health()
% TEST_RAW_GATE_AND_HEALTH 原始门限和独立解除机制始终优先于加权/切换保护。
% 无输入/输出；201超过200门限，虽优惠后门内仍不得作为候选；位置单位m。
[db,st,o]=fixture();p=packet(10,1);[db,st]=establish(db,st,p,o);
p.d2=201;[db,st,x]=step(db,st,at(p,3),o);
assert_pairs(db,[1 1]);assert(isempty(x.assignments)&&isinf(x.weighted_cost));
[db,~,x]=step(db,st,at(p,4),o);
assert(~any([db.confirmed])&&x.health.soft_break_count==1);
[db,st,o]=fixture();p=packet(10,1);[db,st]=establish(db,st,p,o);
p.position_gap_m=10001;[db,~,x]=step(db,st,at(p,3),o);
assert(~any([db.confirmed])&&isempty(x.assignments)&&x.health.hard_break_count==1);
end

function test_missing_and_cross_station()
% TEST_MISSING_AND_CROSS_STATION 缺报中断证据，不允许跨站报文推进本站组。
% 无输入/输出；同一盲区航迹可以被不同站关联，同站端点占用始终唯一。
[db,st,o]=fixture();p=packet([100 Inf;Inf 100],1);
[db,st]=establish(db,st,p,o);p.d2=[100 1;1 100];
[db,st]=step(db,st,at(p,3),o);
missing=at(p,4);missing.ground_ids=1;missing.d2=missing.d2(1,:);
missing.position_gap_m=missing.position_gap_m(1,:);
[db,st]=step(db,st,missing,o);assert_pairs(db,[1 1;2 2]);
[db,st,x]=step(db,st,at(p,5),o);
q=x.groups(strcmp({x.groups.action},'pending'));assert(isscalar(q)&&q.streak==1);
other=at(p,5);other.station_id=2;[db,st]=step(db,st,other,o);
[db,st]=step(db,st,at(other,6),o);
assert(sum([db.confirmed])==4);
[db,st,x]=step(db,st,at(p,6),o);
q=x.groups(strcmp({x.groups.action},'pending'));assert(isscalar(q)&&q.streak==2);
[db,~,~]=step(db,st,at(p,7),o);assert_pairs(db,[1 2;2 1]);
end

function test_dynamic_weight_history()
% TEST_DYNAMIC_WEIGHT_HISTORY 动态优惠按本关系连续健康历史累积并可靠重置。
% 无输入/输出；权重下限0.5，50s达到下限，至少3个健康样本；时长单位s。
% 验证缺报、采样序号缺口、软异常、解除及同批号重建不继承失效证据。
[db,st,o]=fixture(struct('confirmed_weight_mode','age'));p=packet(10,1);
[db,st]=establish(db,st,p,o);
for t=3:54
    [db,st,x]=step(db,st,at(p,t),o);
    expected=1;if t>=4,expected=1-.5*min((t-2)/50,1);end
    assert(abs(x.incumbent_weight-expected)<1e-10);
end
assert(abs(x.incumbent_weight-.5)<1e-10&&x.incumbent_healthy_samples>=3);
missing=packet(zeros(0,1),55);[db,st]=step(db,st,missing,o);
assert_pairs(db,[1 1]);
for t=56:58
    [db,st,x]=step(db,st,at(p,t),o);
    expected=1;if t==58,expected=.98;end
    assert(abs(x.incumbent_weight-expected)<1e-10, ...
        '缺报恢复的健康时长没有从首个有效包重新起算。');
end
% 当前原关系第一包超门限仍保留；恢复后不能直接享受旧优惠。
bad=at(p,59);bad.d2=201;[db,st]=step(db,st,bad,o);assert_pairs(db,[1 1]);
for t=60:62
    [db,st,x]=step(db,st,at(p,t),o);
    expected=1;if t==62,expected=.98;end
    assert(abs(x.incumbent_weight-expected)<1e-10);
end
% 序号/时间缺口重新起算；不借到达延迟增长健康年龄。
for t=65:67
    [db,st,x]=step(db,st,at(p,t),o);
    expected=1;if t==67,expected=.98;end
    assert(abs(x.incumbent_weight-expected)<1e-10);
end

[db,st,o]=fixture(struct('confirmed_weight_mode','age'));p=packet([10 Inf],1);
[db,st]=establish(db,st,p,o);
for t=3:7,[db,st]=step(db,st,at(p,t),o);end
old_epoch=db([db.confirmed]).relation_epoch;
p.d2=[Inf 10];[db,st]=step(db,st,at(p,8),o);
assert(~any([db.confirmed]));
[db,st]=step(db,st,at(p,9),o);assert_pairs(db,[1 2]);
assert(db([db.confirmed]).relation_epoch~=old_epoch);
[db,st,x]=step(db,st,at(p,10),o);assert(x.incumbent_weight==1);
[db,st,x]=step(db,st,at(p,11),o);assert(abs(x.incumbent_weight-.98)<1e-10);
% 再回到原三元身份必须是新关系版本，不能复活其此前的健康时长。
p.d2=[10 Inf];[db,st]=step(db,st,at(p,12),o);
[db,st]=step(db,st,at(p,13),o);assert_pairs(db,[1 1]);
assert(db([db.confirmed]).relation_epoch~=old_epoch);
[db,st,x]=step(db,st,at(p,14),o);assert(x.incumbent_weight==1);
[~,~,x]=step(db,st,at(p,15),o);assert(abs(x.incumbent_weight-.98)<1e-10);
end

function test_rejected_packet_lifecycle()
% TEST_REJECTED_PACKET_LIFECYCLE 拒绝重复证据时仍允许独立生命周期按当前到达状态推进。
% 无输入/输出；时间单位s。兼容既有语义：重复包不投票，但超时或盲区航迹消失仍删账。
% 过期后的新有效报文必须重新首次建立，不能复用被删除关系的窗口或切换票数。
[db,st,o]=fixture(struct('confirmed_weight_mode','age'));p=packet([10 Inf],1);
[db,st]=establish(db,st,p,o);p.d2=[100 10];
[db,st]=step(db,st,at(p,3),o);[db,st,x]=step(db,st,at(p,4),o);
q=x.groups(strcmp({x.groups.action},'pending'));assert(isscalar(q)&&q.streak==2);
saved=st;duplicate=at(p,4);duplicate.arrival_time=18;
[db,st,x]=step(db,st,duplicate,o);
assert(~x.accepted_packet&&isempty(db)&&x.expired_count>0&&isequaln(st,saved), ...
    '重复包只能推进独立过期，不能增加候选证据。');
[db,st]=step(db,st,at(p,11),o);
assert(~any([db.confirmed])&&numel(db)==1&&sum(db.window)==1);
[db,~]=step(db,st,at(p,12),o);assert_pairs(db,[1 2]);

[db,st,o]=fixture(struct('confirmed_weight_mode','age'));p=packet(10,1);
[db,st]=establish(db,st,p,o);saved=st;
duplicate=at(p,2);duplicate.alive_blind_track_ids=[];
[db,st,x]=step(db,st,duplicate,o);
assert(~x.accepted_packet&&isempty(db)&&x.expired_count==1&&isequaln(st,saved));
[db,st]=step(db,st,at(p,3),o);assert(~any([db.confirmed]));
[db,st]=step(db,st,at(p,4),o);assert_pairs(db,[1 1]);
[~,~,x]=step(db,st,at(p,5),o);assert(x.incumbent_weight==1);
end

function test_order_and_truth_independence()
% TEST_ORDER_AND_TRUTH_INDEPENDENCE 行列排列和真值旁路字段不改变受保护决策。
% 无输入/输出；比较身份配对；truth字段故意矛盾以排除离线真值泄漏。
[a,sa,o]=fixture();[b,sb]=fixture();
base=inf(3);base(1:4:end)=20;D=[20 1 Inf;Inf 20 1;1 Inf 20];
for t=1:5
    current=base;if t>=3,current=D;end
    p=packet(current,t);p.truth_id=[11 12 13];
    z=p;z.ground_ids=[3 1 2];z.blind_track_ids=[2 3 1];
    z.d2=current(z.ground_ids,z.blind_track_ids);z.truth_id=[99 99 99];
    [a,sa]=step(a,sa,p,o);[b,sb]=step(b,sb,z,o);
    assert(isequal(active_pairs(a),active_pairs(b)));
end
assert_pairs(a,[1 2;2 3;3 1]);
[db,st,o]=fixture();p=packet([2 5],1);p.truth_id=1;
[a,sa,x]=step(db,st,p,o);p.truth_id=999;
[b,sb,y]=step(db,st,p,o);
assert(isequaln(a,b)&&isequaln(sa,sb)&&isequaln(x,y));
end

function test_policy_change_rejected()
% TEST_POLICY_CHANGE_REJECTED 防止运行中修改决策参数复用旧版本候选证据。
% 无输入/输出；参数调整必须从空状态重新运行；错误标识须明确而非静默重置。
[db,st,o]=fixture();p=packet([10 Inf],1);[db,st]=step(db,st,p,o);
names={'switch_min_gain_abs','window_m','window_n','timeout_s', ...
    'direct_soft_failure_limit','direct_hard_break_gate_6d','direct_hard_break_position_m'};
for j=1:numel(names)
    changed=o;changed.(names{j})=changed.(names{j})+1;failed=false;
    try,step(db,st,at(p,2),changed);
    catch exception,failed=strcmp(exception.identifier,'BlindAssociation:CompetitionPolicyChanged');end
    assert(failed,'运行中改变决策参数%s未被拒绝。',names{j});
end
end

function [db,st,o]=fixture(extra)
% FIXTURE 创建显式保护模式配置，避免测试依赖生产默认策略的变化。
% 输入extra为可选配置覆盖struct，无量纲/秒按各字段定义；输出空账本和归一化选项。
if nargin<1,extra=struct();end
cfg=struct('assignment_mode','guarded_competition','confirmed_weight_mode','fixed', ...
    'confirmed_cost_weight',.7,'confirmed_weight_floor',.5, ...
    'confirmed_weight_time_s',50,'confirmed_weight_min_samples',3, ...
    'switch_min_gain_abs',2,'switch_min_gain_rel',.1,'switch_gain_cap_ratio',.9, ...
    'switch_local_loss_abs',5,'switch_local_loss_rel',.25,'switch_resolve_max_iterations',3);
names=fieldnames(extra);for k=1:numel(names),cfg.(names{k})=extra.(names{k});end
initial=init_system_fusion_state(struct('system_fusion',struct('blind_assoc',cfg)));
db=initial.blind_link_assoc_db;st=struct();o=initial.options.blind_assoc;
end

function p=packet(D,t)
% PACKET 构造独立站报文，代价D无量纲，时间t为秒，位置差恒100m。
% 输出矩阵与身份一致的输入，固定8s到达时延；Inf表示禁止候选，不引入随机数。
p=struct('station_id',1,'ground_ids',1:size(D,1),'blind_track_ids',1:size(D,2), ...
    'alive_blind_track_ids',1:size(D,2),'d2',D,'position_gap_m',100*ones(size(D)), ...
    'sample_time',t,'arrival_time',t+8,'packet_sequence',t,'station_interval_s',1);
end

function p=at(p,t)
% AT 设置采样/到达时间及包序号，单位s；不改变候选身份和代价。
p.sample_time=t;p.arrival_time=t+8;p.packet_sequence=t;
end

function [db,st]=establish(db,st,p,o)
% ESTABLISH 连续送入两个真实报文，执行首次2/3确认而非直接伪造正式关系。
% 输入公开状态机数据，时间单位s；输出首次窗口后的账本和历史。
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
end

function [db,st,x]=step(db,st,p,o)
% STEP 调用正式接口并独立验证所有站同站一对一；输入输出沿用被测接口。
% 无副作用和磁盘输出；异常或非法重复占用直接使本测试失败。
[db,st,x]=update_blind_weighted_association(db,st,p,o);
for sid=unique([db.station_id])
    q=db([db.station_id]==sid&[db.confirmed]);
    assert(numel(unique([q.station_track_id]))==numel(q));
    assert(numel(unique([q.blind_track_id]))==numel(q));
end
end

function pairs=active_pairs(db)
% ACTIVE_PAIRS 返回站1正式身份配对，不依赖账本创建顺序及内部候选矩阵索引。
% 输入账本struct，输出按地面批号/盲区航迹ID排序的二列矩阵，无单位。
q=db([db.station_id]==1&[db.confirmed]);
pairs=sortrows([[q.station_track_id]',[q.blind_track_id]']);
end

function assert_pairs(db,wanted)
% ASSERT_PAIRS 断言站1正式关系，wanted为真实身份二列矩阵，不含候选配对。
% 无输出；在每包观察最终原子提交结果，不要求内部实现具体求解顺序。
assert(isequal(active_pairs(db),sortrows(wanted)),'保护模式的正式配对不符合期望。');
end
