function test_blind_competition_bank_integration()
% TEST_BLIND_COMPETITION_BANK_INTEGRATION 验证竞争接入盲区库后的生效/候选边界。
% 无输入输出；确定性ECEF直线场景，位置m、速度m/s、时间s，rng固定。
% 两站之一提供稳定锚点，另一站成员竞争；验证等待期不断旧归属、不重复新生、
% 原子互换、释放成员重新路由、心跳/合包/重复包语义及冲突隐藏恢复。
% 仅用真值作旁路标签，不写正式结果文件；失败由assert报告。
rng(37);
test_exchange_keeps_effective();
test_replacement_newborn_routing();
test_packet_continuity();
test_conflict_suppression_recovery();
test_newborn_unchanged();
test_mode_change_requires_reset();
fprintf('TEST_BLIND_COMPETITION_BANK_INTEGRATION_OK\n');
end

function test_exchange_keeps_effective()
% TEST_EXCHANGE_KEEPS_EFFECTIVE 两个既有盲区的成员交换必须整组提交且无额外出生。
% 无输入输出；站1固定0/1000m锚点，站2从第2秒起交换到900/100m。
s=fixture();
for t=0:4
    x=[0 1000];if t>=2,x=[900 100];end
    rx=[member(1,1,0,t);member(1,2,1000,t);member(2,1,x(1),t);member(2,2,x(2),t)];
    [s,d]=step(s,rx,t,headers([1 2],t));
    assert(numel(s.blind_tracks_db)==2&&s.blind_next_id==20002);
    if t>=1
        a=s.blind_link_assoc_db([s.blind_link_assoc_db.station_id]==2 & [s.blind_link_assoc_db.confirmed]);
        expected=[1 20000;2 20001];if t==4,expected=[1 20001;2 20000];end
        assert(isequal(sortrows([[a.station_track_id]',[a.blind_track_id]']),expected));
        assert(all(strcmp({s.blind_tracks_db.status},'confirmed')));
    end
    if t>=2,assert(d.newborn_track_count==0);end
end
end

function test_replacement_newborn_routing()
% TEST_REPLACEMENT_NEWBORN_ROUTING 同盲区新成员考察时不出生，提交后旧成员可新生。
% 无输入输出；站1锚点0m，站2旧成员900m仍在原始门内，新成员50m连续占优。
s=fixture();
for t=0:4
    rx=[member(1,1,0,t);member(2,1,0,t)];
    if t>=2,rx(2)=member(2,1,900,t);rx(3)=member(2,2,50,t);end
    [s,d]=step(s,rx,t,headers([1 2],t));
    if t==2||t==3
        assert(d.newborn_track_count==0&&numel(s.blind_tracks_db)==1);
        a=s.blind_link_assoc_db([s.blind_link_assoc_db.station_id]==2 & [s.blind_link_assoc_db.confirmed]);
        assert(isscalar(a)&&a.station_track_id==1);
    elseif t==4
        assert(d.newborn_track_count==1&&numel(s.blind_tracks_db)==2);
        a=s.blind_link_assoc_db([s.blind_link_assoc_db.station_id]==2 & [s.blind_link_assoc_db.confirmed]);
        assert(isscalar(a)&&a.station_track_id==2&&a.blind_track_id==20000);
        a=s.blind_link_assoc_db([s.blind_link_assoc_db.station_id]==2 & ...
            [s.blind_link_assoc_db.station_track_id]==1 & [s.blind_link_assoc_db.blind_track_id]==20001);
        assert(isscalar(a)&&sum(a.window)==1&&~a.confirmed);
    end
end
end

function test_packet_continuity()
% TEST_PACKET_CONTINUITY 空心跳/合包缺号中断证据，重复包和基础时钟不能增加票数。
% 无输入输出；序号是实际报文身份，处理时刻和采样时刻均为秒。
s=fixture();
for t=0:2
    rx=[member(1,1,0,t);member(2,1,0,t)];
    if t==2,rx(2)=member(2,1,900,t);rx(3)=member(2,2,50,t);end
    [s,~]=step(s,rx,t,headers([1 2],t));
end
st=s.blind_competition_state;
[s,d]=step(s,rx,2.02,struct([]));
assert(isempty(d.competition)&&isequaln(st,s.blind_competition_state));
[s,~]=step(s,member(1,1,0,3),3,headers([1 2],3)); % 站2空心跳
rx=[member(1,1,0,4);member(2,1,900,4);member(2,2,50,4)];
[s,d]=step(s,rx,4,headers([1 2],4));
q=d.competition(2).decision.groups; q=q(strcmp({q.action},'pending'));
assert(isscalar(q)&&q.streak==1);
before=s.blind_link_assoc_db;
rx(2).last_rx_time=4.1;rx(3).last_rx_time=4.1;
[s,d]=step(s,rx,4.1,headers(2,4));
assert(~d.competition.decision.accepted_packet&&isequaln(before,s.blind_link_assoc_db));
% 两份本站报文同一步合并，旧包遗留成员不属于新包，不能为其延续证据。
rx=[member(1,1,0,7);member(2,1,900,6);member(2,2,50,7)];rx(2).last_rx_time=7;
[s,d]=step(s,rx,7,headers([1 2],7));
assert(~any([d.fresh_members.station_id]==2 & [d.fresh_members.station_track_id]==1));
assert(~any(arrayfun(@(q) q.streak>1,d.competition(2).decision.groups)));
end

function test_conflict_suppression_recovery()
% TEST_CONFLICT_SUPPRESSION_RECOVERY 冲突只隐藏发布，不删内部轨迹，解除后同ID恢复。
% 无输入输出；测试双账本支持不同平台、旧所有者保持、关闭开关和超时删除。
s=fixture();
for t=0:1,[s,~]=step(s,[member(1,1,0,t);member(2,1,0,t)],t,headers([1 2],t));end
p=repmat(struct('station_id',1,'station_track_id',1,'platform_id',101,'confirmed',true),2,1);
p(2).station_id=2;p(2).platform_id=102;
[s.blind_tracks_db,~]=update_platform_blind_handover(s.blind_tracks_db,s.blind_link_assoc_db,p,2);
saved=s.blind_tracks_db;
out=assemble_blind_system_tracks(saved,s.blind_link_assoc_db,p,2);
assert(isempty(out)&&~saved.platform_owned&&strcmp(saved.ownership_status,'conflict'));
legacy=assemble_blind_system_tracks(saved,s.blind_link_assoc_db,p,2,false);
assert(isscalar(legacy)&&legacy.id==20000&&isequaln(saved,s.blind_tracks_db));
[obs,d]=observe_blind_output_suppression(struct(),saved,s.blind_link_assoc_db,p,out,2,true);
assert(isequal(d.suppressed_ids,20000)&&isequal(d.support.platform_ids,[101 102]));
[s.blind_tracks_db,~]=update_platform_blind_handover(saved,s.blind_link_assoc_db,s.platform_link_assoc_db,3);
out=assemble_blind_system_tracks(s.blind_tracks_db,s.blind_link_assoc_db,s.platform_link_assoc_db,3);
assert(isscalar(out)&&out.id==20000);
[~,d]=observe_blind_output_suppression(obs,s.blind_tracks_db,s.blind_link_assoc_db,s.platform_link_assoc_db,out,3,true);
assert(strcmp(d.events.reason,'restored')&&d.events.duration_s==1);
% 原所有者仍为支持之一时，冲突不撤销原所有者，抑制策略不强行接管。
saved.platform_owned=true;saved.platform_id=101;
[held,~]=update_platform_blind_handover(saved,s.blind_link_assoc_db,p,4);
assert(held.platform_owned&&held.platform_id==101&&strcmp(held.ownership_status,'conflict'));
assert(isempty(assemble_blind_system_tracks(held,s.blind_link_assoc_db,p,4)));
s.blind_tracks_db=saved;
[s,d]=step(s,s.rx_link_tracks,12,struct([]));
assert(isempty(s.blind_tracks_db)&&isequal(d.deleted_track_ids,20000));
[~,d]=observe_blind_output_suppression(obs,s.blind_tracks_db,s.blind_link_assoc_db,p,out([]),12,true);
assert(strcmp(d.events.reason,'deleted'));
end

function test_newborn_unchanged()
% TEST_NEWBORN_UNCHANGED 相同输入下新旧模式新生簇完全一致，含不可链式合并场景。
% 无输入输出；三站位置间隔使相邻兼容、首尾不兼容，且站1有两个成员。
a=fixture();b=a;b.options.blind_assoc.assignment_mode='legacy_direct';
rx=[member(1,1,0,0);member(1,2,10000,0);member(2,1,2500,0);member(3,1,5000,0)];
[a,da]=step(a,rx,0,headers([1 2 3],0));[b,db]=step(b,rx,0,headers([1 2 3],0));
assert(isequaln(da.newborn_clusters,db.newborn_clusters)&&isequaln(a.blind_tracks_db,b.blind_tracks_db));
end

function test_mode_change_requires_reset()
% TEST_MODE_CHANGE_REQUIRES_RESET 模式切换必须重置，禁止复用另一模式的连续证据。
% 无输入输出；两种方向均以正式持久接口调用，验证稳定的异常标识。
for guarded=[true false]
    s=fixture();
    if ~guarded,s.options.blind_assoc.assignment_mode='legacy_direct';end
    [s,~]=step(s,member(1,1,0,0),0,headers(1,0));
    if guarded
        s.options.blind_assoc.assignment_mode='legacy_direct';
    else
        s.options.blind_assoc.assignment_mode='guarded_competition';
    end
    rejected=false;
    try
        step(s,member(1,1,0,1),1,headers(1,1));
    catch ex
        rejected=strcmp(ex.identifier,'BlindAssociation:CompetitionPolicyChanged');
        if ~rejected,rethrow(ex);end
    end
    assert(rejected,'切换盲区关联模式必须重置已有运行状态。');
end
end

function s=fixture()
% FIXTURE 初始化独立盲区状态，使用正式默认age权重及保护配置，无持久副作用。
s=init_system_fusion_state(struct());
end

function [s,d]=step(s,rx,t,h)
% STEP 通过公开盲区库接口持久保存第6输出；输入时间s，输出库及只读诊断。
[s.blind_tracks_db,s.blind_link_assoc_db,s.rx_link_tracks,s.blind_next_id,d,s.blind_competition_state]= ...
    update_blind_track_bank(s.blind_tracks_db,s.blind_link_assoc_db,rx,s.platform_link_assoc_db, ...
    s.blind_next_id,t,s.options,s.blind_competition_state,h);
end

function h=headers(ids,t)
% HEADERS 构造每站一份真实新报文头，时间s，周期1s，含零目标心跳。
h=struct('station_id',{},'packet_sequence',{},'sample_time',{},'station_interval_s',{});
for sid=ids,h(end+1)=struct('station_id',sid,'packet_sequence',t+1,'sample_time',t,'station_interval_s',1);end
end

function r=member(s,g,x,t)
% MEMBER 构造正式数据链缓存；ECEF位置m、静止速度m/s、协方差使用固定150m/30m/s。
% 复合身份与包序号独立于真值标签；输出字段匹配接收端契约。
r=struct('station_id',s,'station_track_id',g,'sample_time',t,'last_rx_time',t, ...
    'last_sequence_number',t+1,'blind_track_id',NaN,'pos_ecef',[x 0 0],'vel_ecef',[0 0 0], ...
    'cov',diag([150 150 150 30 30 30].^2),'source',sprintf('GR%d_datalink_%d',s,g), ...
    'rcs',10,'type_code',1,'friendfoe',0,'military',1,'datalink_rx_count',t+1,'target_id_true',g);
end
