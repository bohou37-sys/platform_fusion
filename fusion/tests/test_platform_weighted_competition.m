function test_platform_weighted_competition()
% TEST_PLATFORM_WEIGHTED_COMPETITION 验证权重、连续证据、交换事务与健康边界。
% 输入/输出：无；使用确定性矩阵和独立struct，不启动仿真、不写results。
% 单位：代价为无量纲平方，位置m、时间s。失败直接断言；不依赖真值配对。
% 覆盖：首次2/3、弱优势、三次稳定优势、候选变化、组交换、缺包、重复包、
% 跨站独立、软硬异常、占用缺失及正式状态读取；同站唯一是共同验收不变量。
[db,st,o]=fixture();
p=packet([Inf 30;20 Inf],1);
[db,st]=step(db,st,p,o); assert(~any([db.confirmed]));
p.packet_sequence=2;p.sample_time=2;p.arrival_time=10;
[db,st]=step(db,st,p,o); assert_pairs(db,[1 2;2 1]);
p.d2=[10 30;20 15];
for t=3:5
    p=at(p,t); [db,st,x]=step(db,st,p,o);
    assert(isequal(sortrows(x.assignments),[1 1;2 2]));
    if t<5, assert_pairs(db,[1 2;2 1]); else, assert_pairs(db,[1 1;2 2]); end
    q=x.groups(strcmp({x.groups.action},ternary(t<5,'pending','commit')));
    assert(numel(q)==1&&q.streak==t-2&&abs(q.old_cost-35)<1e-9&&abs(q.new_cost-25)<1e-9);
end
assert(x.switch_count==1&&x.switch_relation_count==2);
% 重复包和逆序采样不改变账本与证据。
before=db; saved=st; [db,st,x]=step(db,st,p,o);
assert(~x.accepted_packet&&isequaln(db,before)&&isequaln(st,saved));
p.packet_sequence=6;p.sample_time=4;
[~,~,x]=step(db,st,p,o); assert(~x.accepted_packet);

% 单对优势：100对80不切换，100对60需要三次；中间候选变化重新累计。
[db,st,o]=fixture(); p=packet([10 Inf Inf],1);
for t=1:2, [db,st]=step(db,st,at(p,t),o); end
p.d2=[100 80 Inf]; [db,st,x]=step(db,st,at(p,3),o);assert_pairs(db,[1 1]);assert(isempty(x.groups));
p.d2=[100 60 Inf]; [db,st,x]=step(db,st,at(p,4),o);assert(x.groups(1).streak==1);
p.d2=[100 Inf 60]; [db,st,x]=step(db,st,at(p,5),o);assert_pairs(db,[1 1]); assert(x.groups(1).streak==1);
p.d2=[100 60 Inf]; [db,st,x]=step(db,st,at(p,6),o);assert(x.groups(1).streak==1);
[db,st,x]=step(db,st,at(p,8),o); assert(x.groups(1).streak==1); % 包序号缺口
for t=9:10, [db,st]=step(db,st,at(p,t),o); end
assert_pairs(db,[1 2]);

% 软异常第一次宽限但不选中，第二次解除；恢复清零。
[db,st,o]=fixture(); p=packet(10,1);
for t=1:2, [db,st]=step(db,st,at(p,t),o); end
p.d2=300; [db,st,x]=step(db,st,at(p,3),o);
assert_pairs(db,[1 1]); assert(isempty(x.assignments)&&strcmp(db(1).health_state,'suspect'));
[db,st,x]=step(db,st,at(p,4),o);assert(~any([db.confirmed])&&x.health.soft_break_count==1);
[db,st,o]=fixture();p=packet(10,1);
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
p.d2=300;[db,st]=step(db,st,at(p,3),o);
p.d2=10;[db,st]=step(db,st,at(p,4),o);
assert_pairs(db,[1 1]);assert(db(1).consecutive_validation_failures==0);
% 硬位置保护不能经优惠重进门限。
p.position_gap_m=10001;
[db,st,x]=step(db,st,at(p,5),o);assert(~any([db.confirmed])&&isempty(x.assignments));
assert(x.health.hard_break_count==1);

% 对三条关系的循环交换，规范排序不依赖输入顺序。
[db,st,o]=fixture();p=packet(diag_cost(3,20),1);
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
p.d2=[20 1 Inf;Inf 20 1;1 Inf 20];
for t=3:5,[db,st]=step(db,st,at(p,t),o);end
assert_pairs(db,[1 2;2 3;3 1]);
[db2,st2,o]=fixture();p2=packet(diag_cost(3,20),1);
p2.ground_ids=[3 1 2];p2.platform_ids=[2 3 1];
base=diag_cost(3,20);p2.d2=base(p2.ground_ids,p2.platform_ids);
for t=1:2,[db2,st2]=step(db2,st2,at(p2,t),o);end
p2.d2=p.d2(p2.ground_ids,p2.platform_ids);
for t=3:5,[db2,st2]=step(db2,st2,at(p2,t),o);end
assert_pairs(db2,[1 2;2 3;3 1]);

% 缺报旧成员仍占用平台，新目标不能凭2/3抢占。
[db,st,o]=fixture();p=packet(10,1);
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
p.ground_ids=2;
for t=3:5,[db,st,x]=step(db,st,at(p,t),o);assert_pairs(db,[1 1]);end
assert(any(strcmp({x.groups.reason},'incumbent_unavailable_or_suspect')));
[db,st]=step(db,st,at(p,8),o); % 旧关系超过5秒未观察
assert_pairs(db,[2 1]);

% 不同站可以共享P；新增站不推进第一站证据。
[db,st,o]=fixture();p=packet(10,1);
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
p.station_id=2;
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
assert(sum([db.confirmed])==2);assert(numel(st.stations)==2);
p.alive_platform_ids=[];
[db,~,x]=step(db,st,at(p,3),o);
assert(~any([db.confirmed])&&x.expired_count==2);
% 平台未知真值等旁路字段不进入在线代价/提交。
[db,st,o]=fixture();p=packet([3 8],1);p.truth_id=999;
[a,b,c]=step(db,st,p,o);p.truth_id=1;
[d,e,f]=step(db,st,p,o);assert(isequaln(a,d)&&isequaln(b,e)&&isequaln(c,f));
% 正式平台位置与候选平台位置分离。
event=struct('platform_id',8,'effective_platform_id',7, ...
    'platform_assoc_pos_ecef',[8 8 8],'effective_platform_assoc_pos_ecef',[7 7 7], ...
    'effective_platform_assoc_vel_ecef',[1 2 3],'effective_platform_state_time',13);
[pos,~,t]=t2ta_effective_platform_state(event);assert(isequal(pos,[7 7 7])&&t==13);
event=rmfield(event,{'effective_platform_assoc_pos_ecef','effective_platform_assoc_vel_ecef','effective_platform_state_time'});
assert(all(isnan(t2ta_effective_platform_state(event))));
% 独立组各自累计，组2候选抖动不清空组1；组1必须在第三包准时提交。
[db,st,o]=fixture();p=packet([10 Inf Inf Inf Inf;Inf Inf 10 Inf Inf],1);
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
p.d2=[100 10 Inf Inf Inf;Inf Inf 100 10 Inf];
[db,st]=step(db,st,at(p,3),o);
p.d2(2,:)=[Inf Inf 100 Inf 10]; [db,st]=step(db,st,at(p,4),o);
p.d2(2,:)=[Inf Inf 100 10 Inf]; [db,st]=step(db,st,at(p,5),o);
assert_pairs(db,[1 2;2 3]);
% 缺失交换组成员必须中断连续证据，补报后从1重新累计。
[db,st,o]=fixture();p=packet(diag_cost(2,100),1);
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
p.d2=[100 1;1 100]; [db,st]=step(db,st,at(p,3),o);
missing=p;missing.ground_ids=1;missing.d2=missing.d2(1,:);missing.position_gap_m=missing.position_gap_m(1,:);
[db,st]=step(db,st,at(missing,4),o);
[db,st,x]=step(db,st,at(p,5),o);assert_pairs(db,[1 1;2 2]);
assert(x.groups(strcmp({x.groups.action},'pending')).streak==1);
% 门限使用未加权D；200准入，201不得通过0.7优惠入门；数值舍入有界。
[db,st,o]=fixture();p=packet(200,1);
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
p.d2=201;[db,st,x]=step(db,st,at(p,3),o);assert(isempty(x.assignments));
p.d2=-1e-12;[db,st,x]=step(db,st,at(p,4),o);assert(numel(x.clamped_roundoff_indices)==1);
p.d2=-1e-3;[db,~,x]=step(db,st,at(p,5),o);assert(~any([db.confirmed])&&isempty(x.assignments));
% 歧义配置与非法次数必须在启动时失败，不可静默使用默认值。
bad={struct('confirmed_cost_weight',0),struct('switch_confirm_count',2.5), ...
    struct('gate_threshold_6d',100,'direct_recheck_gate_6d',200)};
for j=1:numel(bad)
    failed=false;
    try,init_system_fusion_state(struct('system_fusion',struct('platform_assoc',bad{j})));
    catch error,failed=startsWith(error.identifier,'T2TA:');end
    assert(failed,'无效平台竞争配置未被明确拒绝。');
end
fprintf('TEST_PLATFORM_WEIGHTED_COMPETITION_OK\n');
end

function [db,st,o]=fixture()
% FIXTURE 创建独立空账本及显式旧竞争配置；无磁盘读写和persistent状态。
% 输出db/state/options，固定weighted_competition和0.7优惠，独立于生产默认策略。
% 首次2/3、连续3次切换；时间s、距离m和无量纲代价沿用被测接口。
cfg=struct('assignment_mode','weighted_competition', ...
    'confirmed_weight_mode','fixed','confirmed_cost_weight',.7);
initial=init_system_fusion_state(struct('system_fusion',struct('platform_assoc',cfg)));
db=initial.platform_link_assoc_db; st=struct(); o=initial.options.platform_assoc;
end

function p=packet(D,t)
% PACKET 创建合成单站比较输入，D为无量纲矩阵，t为采样时刻s。
% 输出位置差固定100m的候选包，到达延迟8s；身份使用连续正整数。
p=struct('station_id',1,'ground_ids',1:size(D,1),'platform_ids',1:size(D,2), ...
    'alive_platform_ids',1:size(D,2),'d2',D,'position_gap_m',ones(size(D))*100, ...
    'sample_time',t,'arrival_time',t+8,'packet_sequence',t,'station_interval_s',1);
end

function p=at(p,t)
% AT 设置新包的独立时刻/序号，不改变候选状态；t单位s，固定延迟8s。
p.sample_time=t;p.arrival_time=t+8;p.packet_sequence=t;
end

function [db,st,x]=step(db,st,p,o)
% STEP 调用公开纯状态机，并在每次输出检查全部站的正式占用唯一性。
% 输入/输出与被测函数一致，位置m、时间s；此检查与内部实现独立。
[db,st,x]=update_platform_weighted_association(db,st,p,o);
for sid=unique([db.station_id])
    q=db([db.station_id]==sid&[db.confirmed]);
    assert(numel(unique([q.station_track_id]))==numel(q));
    assert(numel(unique([q.platform_id]))==numel(q));
end
end

function assert_pairs(db,wanted)
% ASSERT_PAIRS 按身份比较站1的生效关系，不依赖账本顺序或候选字段。
% 输入db和期望的批号/平台二列矩阵，无输出；不符直接报错。
q=db([db.station_id]==1&[db.confirmed]);
got=sortrows([[q.station_track_id]',[q.platform_id]']);
assert(isequal(got,sortrows(wanted)),'正式配对与预期不符。');
end

function D=diag_cost(n,value)
% DIAG_COST 创建仅对角线可用的n目标门内代价；其余Inf表示禁止边。
D=inf(n);D(1:n+1:end)=value;
end

function v=ternary(flag,a,b)
% TERNARY 选择测试预期事件名；输入逻辑与两个字符值，输出一个字符值。
if flag,v=a;else,v=b;end
end
