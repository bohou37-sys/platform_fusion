function test_platform_same_platform_replacement()
% TEST_PLATFORM_SAME_PLATFORM_REPLACEMENT 验证三包同平台替换及原子释放边界。
% 无输入/输出；确定性代价矩阵驱动正式状态机，不改仿真结果、不使用真值决策。
% 代价为无量纲马氏距离平方，位置m，报文时间s；断言每包所有站均一对一。
% 覆盖持续/弱优势、证据中断、原关系健康、复杂占用、首次窗口隔离及新版本。
test_three_packets_and_release();
test_gain_and_disable();
test_candidate_and_packet_continuity();
test_health_and_missing();
test_complex_and_cross_station();
test_unrelated_first_confirmation();
test_replacement_during_resolve();
test_weight_restart();
test_configuration_and_order();
fprintf('TEST_PLATFORM_SAME_PLATFORM_REPLACEMENT_OK\n');
end

function test_three_packets_and_release()
% TEST_THREE_PACKETS_AND_RELEASE 三包交接保持平台始终绑定且不把释放记为健康故障。
% 无输入输出；旧代价60，新代价10，收益50，门槛6；时间按独立1s报文推进。
[db,st,o]=fixture();[db,st]=establish(db,st,packet(120,1),o);
epoch=db([db.confirmed]).relation_epoch;p=packet([120;10],3);
for t=3:5
    [db,st,x]=step(db,st,at(p,t),o);q=replacement(x);
    assert(q.streak==t-2&&q.required_count==3&&q.replacement_gain==50&&q.required_gain==6);
    assert(x.health.break_count==0);
    if t<5,assert_pairs(db,[1 1]);else,assert_pairs(db,[2 1]);end
end
old=db([db.station_track_id]==1);fresh=db([db.station_track_id]==2);
assert(~old.confirmed&&sum(old.window)==0&&old.direct_break_count==0);
assert(strcmp(old.last_break_reason,'same_platform_replacement'));
assert(fresh.confirmed&&fresh.relation_epoch~=epoch&&strcmp(fresh.confirmation_reason,'same_platform_replacement'));
assert(x.replacement_count==1&&x.released_member_count==1&&x.switch_relation_count==1);
assert(strcmp(x.establishment_reasons{1},'released_by_same_platform_replacement'));
% 释放的是旧关系，成员还在账本；接替关系硬失效后，旧成员重新积累首次窗口。
p.d2=[10;Inf];[db,st]=step(db,st,at(p,6),o);assert(~any([db.confirmed]));
[db,~]=step(db,st,at(p,7),o);assert_pairs(db,[1 1]);
end

function test_gain_and_disable()
% TEST_GAIN_AND_DISABLE 弱优势不能靠帧数放行；关闭功能能复现禁止健康成员退出。
% 无输入输出；原代价60对55的收益5小于6；低代价封顶仍允许强证据替换。
for enabled=[false true]
    [db,st,o]=fixture(struct('same_platform_replacement_enabled',enabled));
    [db,st]=establish(db,st,packet(120,1),o);
    value=10;if enabled,value=55;end
    for t=3:9
        [db,st,x]=step(db,st,packet([120;value],t),o);assert_pairs(db,[1 1]);
        assert(x.replacement_count==0);
    end
end
[db,st,o]=fixture();[db,st]=establish(db,st,packet(.2,1),o);
for t=3:5
    [db,st,x]=step(db,st,packet([.2;.001],t),o);q=replacement(x);
    assert(abs(q.required_gain-.09)<1e-12);
end
assert_pairs(db,[2 1]);
end

function test_candidate_and_packet_continuity()
% TEST_CANDIDATE_AND_PACKET_CONTINUITY 候选改变、弱优势、包缺口均清票，重复包不投票。
% 无输入输出；同一平台两个挑战者交替，必须同一身份独立连续三包才可提交。
[db,st,o]=fixture();[db,st]=establish(db,st,packet(120,1),o);
values={[120;10;Inf],[120;Inf;10],[120;10;Inf],[120;55;Inf],[120;10;Inf]};
for j=1:numel(values)
    [db,st,x]=step(db,st,packet(values{j},j+2),o);assert_pairs(db,[1 1]);
    if j~=4,q=replacement(x);assert(q.streak==1);end
end
before=db;saved=st;p=packet(values{end},7);
[db,st,x]=step(db,st,p,o);assert(~x.accepted_packet&&isequaln(db,before)&&isequaln(st,saved));
p.packet_sequence=8;p.sample_time=6;
[db,st,x]=step(db,st,p,o);assert(~x.accepted_packet&&isequaln(st,saved));
for t=9:11
    [db,st,x]=step(db,st,packet(values{end},t),o);q=replacement(x);assert(q.streak==t-8);
    if t<11,assert_pairs(db,[1 1]);else,assert_pairs(db,[2 1]);end
end
end

function test_health_and_missing()
% TEST_HEALTH_AND_MISSING 首次软异常及缺任一端均不能给挑战者替换票。
% 无输入输出；软异常宽限保留正式身份，恢复后重新连续；硬异常走独立解除。
for variant=1:4
    [db,st,o]=fixture();[db,st]=establish(db,st,packet(120,1),o);
    [db,st]=step(db,st,packet([120;10],3),o);
    p=packet([120;10],4);
    if variant==1,p.d2(1)=300;
    elseif variant==2,p.ground_ids=2;p.d2=10;p.position_gap_m=100;
    elseif variant==3,p.ground_ids=1;p.d2=120;p.position_gap_m=100;
    else,p.platform_ids=[];p.d2=zeros(2,0);p.position_gap_m=zeros(2,0);
    end
    [db,st,x]=step(db,st,p,o);assert_pairs(db,[1 1]);assert(x.replacement_count==0);
    for t=5:7
        [db,st,x]=step(db,st,packet([120;10],t),o);q=replacement(x);assert(q.streak==t-4);
    end
    assert_pairs(db,[2 1]);
end
[db,st,o]=fixture();[db,st]=establish(db,st,packet(120,1),o);
[db,st,x]=step(db,st,packet([300;10],3),o);assert(x.health.suspect_count==1);
[db,~,x]=step(db,st,packet([300;10],4),o);
assert(~any([db.confirmed]&[db.station_track_id]==1)&&x.health.soft_break_count==1&&x.replacement_count==0);
[db,st,o]=fixture();[db,st]=establish(db,st,packet(120,1),o);
p=packet([120;10],3);p.position_gap_m(1)=10001;
[db,~,x]=step(db,st,p,o);assert(x.health.hard_break_count==1&&x.replacement_count==0);
assert(~any([db.confirmed]&[db.station_track_id]==1));
end

function test_complex_and_cross_station()
% TEST_COMPLEX_AND_CROSS_STATION 已确认挑战者不能套用简单替换，跨站确认互不抢占。
% 无输入输出；复杂提议改变两条旧关系，必须拒绝原提议；其他站不能累计本站票。
[db,st,o]=fixture();[db,st]=establish(db,st,packet([120 Inf;Inf 120],1),o);
[db,~,x]=step(db,st,packet([120 Inf;10 120;Inf 1],3),o);
assert_pairs(db,[1 1;2 2]);assert(strcmp(x.original_groups.reason,'replacement_complex_group'));
[db,st,o]=fixture();[db,st]=establish(db,st,packet(120,1),o);
[db,st]=step(db,st,packet([120;10],3),o);
other=packet(1,1);other.station_id=2;[db,st]=step(db,st,other,o);
[db,st]=step(db,st,at(other,2),o);assert(sum([db.confirmed])==2);
for t=4:5,[db,st,x]=step(db,st,packet([120;10],t),o);q=replacement(x);assert(q.streak==t-2);end
assert_pairs(db,[2 1]);assert(sum([db.confirmed])==2);
end

function test_unrelated_first_confirmation()
% TEST_UNRELATED_FIRST_CONFIRMATION 无关首次候选不因连通组变化清票或被顺带确认。
% 无输入输出；第三包新增G3-P2且通过基准边连入替换组，但G3只有一票。
[db,st,o]=fixture();[db,st]=establish(db,st,packet([120 Inf],1),o);
for t=3:4,[db,st]=step(db,st,packet([120 Inf;10 Inf],t),o);end
p=packet([120 Inf;10 20;Inf 30],5);
[db,st,x]=step(db,st,p,o);q=replacement(x);assert(q.streak==3&&size(q.new_pairs,1)==2);
assert_pairs(db,[2 1]);k=find([db.station_track_id]==3&[db.platform_id]==2);
assert(isscalar(k)&&~db(k).confirmed&&sum(db(k).window)==1);
[db,~]=step(db,st,at(p,6),o);assert_pairs(db,[2 1;3 2]);
end

function test_replacement_during_resolve()
% TEST_REPLACEMENT_DURING_RESOLVE 独立坏组触发重求解，不得让替换组在同包多投票。
% 无输入输出；G1改配仅收益1小于门槛5，G2由新G3在同平台强证据接替。
[db,st,o]=fixture();[db,st]=establish(db,st,packet([100 Inf Inf;Inf Inf 120],1),o);
for t=3:5
    [db,st,x]=step(db,st,packet([100 49 Inf;Inf Inf 120;Inf Inf 10],t),o);
    q=replacement(x);assert(q.streak==t-2&&x.resolve_count>=1);
    if t<5,assert_pairs(db,[1 1;2 3]);else,assert_pairs(db,[1 1;3 3]);end
end
end

function test_weight_restart()
% TEST_WEIGHT_RESTART 接替关系不继承旧成员积累的最强优惠。
% 无输入输出；时长s，原关系积累超过50s后替换，新版本从1权重重新起算。
[db,st,o]=fixture(struct('confirmed_weight_mode','age'));
[db,st]=establish(db,st,packet(120,1),o);
for t=3:54,[db,st]=step(db,st,packet(120,t),o);end
for t=55:57,[db,st,x]=step(db,st,packet([120;10],t),o);end
assert_pairs(db,[2 1]);assert(x.replacement_count==1);
[db,st,x]=step(db,st,packet([120;10],58),o);assert(x.incumbent_weight(2)==1);
[~,~,x]=step(db,st,packet([120;10],59),o);assert(abs(x.incumbent_weight(2)-.98)<1e-12);
end

function test_configuration_and_order()
% TEST_CONFIGURATION_AND_ORDER 默认三票、非法配置拒绝、版本重置及身份排序一致。
% 无输入输出；输入truth旁路字段故意不同，决策不得读取它。
cfg=init_system_fusion_state(default_sim_config());
assert(cfg.options.platform_assoc.same_platform_replacement_enabled&&cfg.options.platform_assoc.replacement_confirm_count==3);
for bad={struct('replacement_confirm_count',0),struct('replacement_confirm_count',1.5),struct('same_platform_replacement_enabled',1)}
    failed=false;
    try
        fixture(bad{1});
    catch ex
        failed=startsWith(ex.identifier,'T2TA:InvalidReplacement');
    end
    assert(failed);
end
[a,sa,o]=fixture();[b,sb]=fixture();
for t=1:5
    D=[120;Inf];if t>=3,D=[120;10];end
    p=packet(D,t);p.truth_id=[1;2];q=p;q.ground_ids=[2 1];q.d2=flipud(D);q.truth_id=[999;999];
    [a,sa]=step(a,sa,p,o);[b,sb]=step(b,sb,q,o);assert(isequal(active(a),active(b)));
end
assert_pairs(a,[2 1]);
for name={'replacement_confirm_count','same_platform_replacement_enabled'}
    changed=o;if strcmp(name{1},'replacement_confirm_count'),changed.(name{1})=5;else,changed.(name{1})=false;end
    failed=false;
    try
        step(a,sa,packet([120;10],6),changed);
    catch ex
        failed=strcmp(ex.identifier,'T2TA:CompetitionPolicyChanged');
    end
    assert(failed);
end
end

function [db,st,o]=fixture(extra)
% FIXTURE 构造显式固定0.5保护与生产收益门槛，extra可覆盖配置以测试边界。
% 输入可选配置struct；输出正式空账本、竞争状态及归一化选项；不改全局状态。
if nargin<1,extra=struct();end
cfg=struct('assignment_mode','guarded_competition','confirmed_weight_mode','fixed','confirmed_cost_weight',.5);
names=fieldnames(extra);for j=1:numel(names),cfg.(names{j})=extra.(names{j});end
s=init_system_fusion_state(struct('system_fusion',struct('platform_assoc',cfg)));
db=s.platform_link_assoc_db;st=struct();o=s.options.platform_assoc;
end

function p=packet(D,t)
% PACKET 构造同站独立报文；D无量纲，位置差100m，采样t秒、到达t+8秒。
% 输出身份与矩阵维度一致的struct，Inf为不可分配候选，默认当前平台均存活。
p=struct('station_id',1,'ground_ids',1:size(D,1),'platform_ids',1:size(D,2), ...
    'alive_platform_ids',1:size(D,2),'d2',D,'position_gap_m',100*ones(size(D)), ...
    'sample_time',t,'arrival_time',t+8,'packet_sequence',t,'station_interval_s',1);
end

function p=at(p,t)
% AT 只修改独立报文时刻与序号，单位s；不改变目标或代价。
p.sample_time=t;p.arrival_time=t+8;p.packet_sequence=t;
end

function [db,st]=establish(db,st,p,o)
% ESTABLISH 用两份真实报文经过首次2/3建立旧关系，不直接伪造确认标记。
% 输入输出沿用正式状态机；时间s，无磁盘副作用。
for t=1:2,[db,st]=step(db,st,at(p,t),o);end
end

function [db,st,x]=step(db,st,p,o)
% STEP 调用公开关联接口并逐站验证确认关系一对一；不依赖实现内部索引。
% 输入输出沿用被测接口，无副作用；发生非法占用立即使测试失败。
[db,st,x]=update_platform_weighted_association(db,st,p,o);
for sid=unique([db.station_id])
    a=db([db.station_id]==sid&[db.confirmed]);
    assert(numel(unique([a.station_track_id]))==numel(a)&&numel(unique([a.platform_id]))==numel(a));
end
end

function q=replacement(x)
% REPLACEMENT 取唯一待确认/已提交简单替换诊断，不把取消历史误作当前票数。
% 输入本包诊断，输出一条组struct；身份及无量纲收益由调用测试独立断言。
q=x.groups(strcmp({x.groups.kind},'same_platform_replacement')&ismember({x.groups.action},{'pending','commit'}));
assert(isscalar(q));
end

function pairs=active(db)
% ACTIVE 提取站1正式配对身份，排序后比较，避免行列排列影响期望值。
% 输入账本struct，输出两列数值身份矩阵，无单位及副作用。
a=db([db.station_id]==1&[db.confirmed]);pairs=sortrows([[a.station_track_id]',[a.platform_id]']);
end

function assert_pairs(db,wanted)
% ASSERT_PAIRS 验证正式配对及平台连续性，不以求解器提议代替实际生效账本。
% 输入账本和期望两列身份矩阵，无输出；不匹配即断言失败。
assert(isequal(active(db),sortrows(wanted)),'正式替换结果不符合期望。');
end
