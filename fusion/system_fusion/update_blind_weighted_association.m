function [db, state, out] = update_blind_weighted_association(db, state, p, o)
% UPDATE_BLIND_WEIGHTED_ASSOCIATION 执行单站竞争、切换保护、持续证据和原子换配。
% 职责：在原始6维门限内给予当前确认关系代价优惠；统一求解候选，按配对
% 差异的连通组累计连续证据；独立维护健康与首次M/N，不读取任何真值。
% 输入：db为正式账本；state为本函数上次输出（首次可为空struct）；
% p含站号、批号/盲区航迹ID、d2、position_gap_m矩阵、采样/到达时间(s)、包序号、
% 本站周期(s)和当前存活盲区航迹ID；o为归一化blind_assoc配置。
% 输出：db为整包提交后的唯一账本；state含分站候选组与关系版本；
% out含本帧提议索引、加权矩阵、基准/组诊断及健康计数。距离为无量纲平方，
% 位置为m。重复/逆序包不推进证据；空候选合法。维度或身份非法直接报错。
% guarded_competition增加实际收益、局部损失、有限重求解；weighted_competition保留基线。
% 可选age权重按关系版本及连续健康采样时长计算；保护不绕过原始门限/健康解除。
% guarded模式可允许未确认新成员在同盲区航迹连续3包明显占优后接替，旧成员释放；
% 简单替换仅改变一条旧确认关系，健康异常与复杂释放不走此路径。
% 盲区独立状态机，以平台保护策略的已验证版本为基础，避免另一任务的修改影响本模块。
% 本函数仅接收已有盲区候选，不执行新生聚类、最佳来源选择或平台接管。
% 约束：同站一对一，跨站独立；只对最终提议更新一次候选证据；缺失占用不能抢占。
guarded=strcmp(o.assignment_mode,'guarded_competition');
if isempty(state) || ~isfield(state,'stations')
    state=struct('next_epoch',1,'stations',struct('id',{},'sequence',{}, ...
        'sample_time',{},'groups',{}));
end
% 策略参数属于一次运行，禁止带旧候选状态在运行中改变保护语义。
signature=policy_signature(o);
if isfield(state,'policy_signature')
    assert(strcmp(state.policy_signature,signature),'BlindAssociation:CompetitionPolicyChanged', ...
        '关联策略已改变，请重置体系关联状态后重新运行。');
else
    state.policy_signature=signature;
end
g=p.ground_ids(:); ids=p.blind_track_ids(:); D=p.d2;
% 仅将接近零的负舍入值归零；原始输入仍由调用方完整记录，异常负值不准入。
roundoff=isfinite(D)&D<0&D>=-1e-10;
D(roundoff)=0;
assert(isequal(size(D),[numel(g),numel(ids)]) && ...
    isequal(size(p.position_gap_m),size(D)), 'BlindAssociation:MatrixSize','候选矩阵维度不一致。');
assert(numel(unique(g))==numel(g) && numel(unique(ids))==numel(ids) && ...
    all(isfinite(g)&g>0) && all(isfinite(ids)&ids>0), ...
    'BlindAssociation:CandidateIdentity','候选身份必须唯一且为有限正值。');
s=find([state.stations.id]==p.station_id,1);
if isempty(s)
    s=numel(state.stations)+1;
    state.stations(s)=struct('id',p.station_id,'sequence',-1, ...
        'sample_time',-Inf,'groups',empty_groups());
end
summary=struct('checked_count',0,'suspect_count',0,'break_count',0, ...
    'hard_break_count',0,'soft_break_count',0);
out=struct('accepted_packet',true,'assignments',zeros(0,2), ...
    'weighted_cost',inf(size(D)),'baseline',zeros(0,2), ...
    'groups',empty_groups(),'health',summary,'switch_count',0, ...
    'switch_relation_count',0,'expired_count',0,'held_count',0);
out.negative_roundoff_tolerance=1e-10;
out.clamped_roundoff_indices=find(roundoff);
out.incumbent_blind_track_id=nan(numel(g),1);
out.incumbent_raw_d2=nan(numel(g),1);
out.incumbent_weighted_cost=nan(numel(g),1);
out.incumbent_weight=nan(numel(g),1);
out.incumbent_healthy_age_s=nan(numel(g),1);
out.incumbent_healthy_samples=zeros(numel(g),1);
out.original_assignments=zeros(0,2);out.original_groups=empty_groups();
out.guard_attempts=struct('iteration',{},'assignments',{},'groups',{},'retained_pairs',{});
out.resolve_count=0;out.fallback_used=false;out.guard_schema_version=2;
out.replacement_count=0;out.released_member_count=0;
out.establishment_reasons=repmat({'not_evaluated'},numel(g),1);
% 生命周期先于新证据；过去的候选不能为已消失盲区航迹或断报成员续命。
if ~isempty(db)
    expire=~ismember([db.blind_track_id],p.alive_blind_track_ids) | ...
        p.arrival_time-[db.last_update_time]>o.timeout_s;
    out.expired_count=sum(expire); db(expire)=[];
end
assert_unique(db,p.station_id);
st=state.stations(s);
if p.packet_sequence<=st.sequence || p.sample_time<=st.sample_time
    out.accepted_packet=false; return;
end
continuous=p.packet_sequence==st.sequence+1 && ...
    p.sample_time-st.sample_time<=o.switch_max_sample_gap_factor*p.station_interval_s+1e-8;
if ~continuous, st.groups=empty_groups(); end
for k=find([db.station_id]==p.station_id & [db.confirmed])
    r=find(g==db(k).station_track_id,1); c=find(ids==db(k).blind_track_id,1);
    if isempty(r), continue; end
    out.incumbent_blind_track_id(r)=db(k).blind_track_id;
    if ~isempty(c), out.incumbent_raw_d2(r)=p.d2(r,c); end
end

% 健康计数完全独立于候选胜出；保留旧输出不能冲掉软异常。
for k=find([db.station_id]==p.station_id & [db.confirmed])
    r=find(g==db(k).station_track_id,1); c=find(ids==db(k).blind_track_id,1);
    if isempty(r)||isempty(c), continue; end
    d=D(r,c); gap=p.position_gap_m(r,c);
    out.health.checked_count=out.health.checked_count+1;
    db(k).last_update_time=p.arrival_time; db(k).last_sample_time=p.sample_time;
    db(k).last_validation_time=p.arrival_time;
    db(k).last_validation_d2=d; db(k).last_position_gap_m=gap;
    reason='';
    if ~isfinite(d)||d<0||~isfinite(gap)
        reason='nonfinite_revalidation';
    elseif gap>o.direct_hard_break_position_m
        reason='position_hard_limit';
    elseif d>o.direct_hard_break_gate_6d
        reason='mahalanobis_hard_limit';
    end
    if ~isempty(reason)
        db(k).consecutive_validation_failures=db(k).consecutive_validation_failures+1;
        [db(k),state]=break_entry(db(k),state,p.arrival_time,reason);
        out.health.hard_break_count=out.health.hard_break_count+1;
    elseif d<=o.gate_threshold_6d
        db(k).health_state='confirmed'; db(k).consecutive_validation_failures=0;
        db(k).last_valid_time=p.arrival_time;
    else
        db(k).consecutive_validation_failures=db(k).consecutive_validation_failures+1;
        if db(k).consecutive_validation_failures>=o.direct_soft_failure_limit
            [db(k),state]=break_entry(db(k),state,p.arrival_time,'soft_gate_consecutive');
            out.health.soft_break_count=out.health.soft_break_count+1;
        else
            db(k).health_state='suspect';
            out.health.suspect_count=out.health.suspect_count+1;
        end
    end
end
out.health.break_count=out.health.hard_break_count+out.health.soft_break_count;
W=D;
eligible=isfinite(D)&D>=0&D<=o.gate_threshold_6d & ...
    isfinite(p.position_gap_m)&p.position_gap_m<=o.direct_hard_break_position_m;
eligible(:,~ismember(ids,p.alive_blind_track_ids))=false;
W(~eligible)=Inf;
old=find([db.station_id]==p.station_id & [db.confirmed]);
fixed=zeros(0,2);
if ~isfield(state,'weight_history'),state.weight_history=struct([]);end
[weights,state.weight_history,weight_records]=blind_association_incumbent_weights( ...
    db,state.weight_history,p,o,false);
for k=old
    r=find(g==db(k).station_track_id,1); c=find(ids==db(k).blind_track_id,1);
    if ~isempty(r)&&~isempty(c)&&eligible(r,c)&&strcmp(db(k).health_state,'confirmed')
        W(r,c)=weights(r,c)*D(r,c);
        out.incumbent_weight(r)=weights(r,c);
        out.incumbent_healthy_age_s(r)=weight_records(r,1);
        out.incumbent_healthy_samples(r)=weight_records(r,2);
        out.incumbent_weighted_cost(r)=W(r,c);
        fixed(end+1,:)=[r,c]; %#ok<AGROW>
    end
end
M=solve_cost(W,g,ids,o.gate_threshold_6d+1);
% 第二次求解仅构造保留旧配对的比较基准，不限制主提议M。
B=fixed; free=W;
free(fixed(:,1),:)=Inf; free(:,fixed(:,2))=Inf;
B=[B;solve_cost(free,g,ids,o.gate_threshold_6d+1)];
out.original_assignments=M;
groups=build_groups(db,old,g,ids,B,M,W,eligible,p,o,st.groups);
out.original_groups=groups;
if guarded
    [M,groups,attempts,resolves,fallback]=protected_resolve(db,old,g,ids,B,M,W, ...
        eligible,p,o,st.groups,groups);
    out.guard_attempts=attempts;out.resolve_count=resolves;out.fallback_used=fallback;
end
out.assignments=M; out.weighted_cost=W; out.baseline=B;
out.proposal_cost=nan(numel(g),1);
for j=1:size(M,1), out.proposal_cost(M(j,1))=W(M(j,1),M(j,2)); end
out.incumbent_pairs=[[db(old).station_track_id]',[db(old).blind_track_id]'];

% 新候选建立窗口只用于未确认关系。正式关系不会因竞争失利被M/N抢先打破。
for j=1:size(M,1)
    r=M(j,1); c=M(j,2);
    k=find_entry(db,p.station_id,g(r),ids(c));
    if isempty(k)
        db(end+1)=new_entry(p.station_id,g(r),ids(c),o.window_n,p.arrival_time,p.sample_time); %#ok<AGROW>
    end
end
for k=find([db.station_id]==p.station_id & ~[db.confirmed])
    r=find(g==db(k).station_track_id,1);
    if isempty(r), continue; end
    c=find(ids==db(k).blind_track_id,1);
    hit=~isempty(c)&&any(M(:,1)==r&M(:,2)==c);
    db(k).window(db(k).window_ptr)=hit;
    db(k).window_ptr=mod(db(k).window_ptr,o.window_n)+1;
    db(k).last_update_time=p.arrival_time;
    if hit
        db(k).last_sample_time=p.sample_time;
        db(k).association_count=db(k).association_count+1;
        db(k).health_state='tentative';
        db(k).last_validation_d2=D(r,c); db(k).last_position_gap_m=p.position_gap_m(r,c);
        db(k).last_validation_time=p.arrival_time; db(k).last_valid_time=p.arrival_time;
    end
end
for k=old
    r=find(g==db(k).station_track_id,1); c=find(ids==db(k).blind_track_id,1);
    if ~isempty(r)&&~isempty(c)&&any(M(:,1)==r&M(:,2)==c)
        db(k).association_count=db(k).association_count+1;
    end
end

% 所有组在同一旧账本上计算；先在副本上完成全部事务，再校验并发布。
next=db;
for j=1:numel(groups)
    if ~strcmp(groups(j).action,'commit'), continue; end
    members=groups(j).release_indices;
    reason='competitive_switch';
    if strcmp(groups(j).kind,'same_blind_replacement')
        reason='same_blind_replacement';
        out.replacement_count=out.replacement_count+1;
        out.released_member_count=out.released_member_count+numel(members);
    end
    for k=members
        % 保护模式中，连通闭包内未实际改变的边保留原版本及健康历史。
        if guarded&&ismember([next(k).station_track_id,next(k).blind_track_id],groups(j).new_pairs,'rows')
            continue;
        end
        [next(k),state]=break_entry(next(k),state,p.arrival_time,reason);
    end
    pairs=groups(j).commit_pairs;
    for a=1:size(pairs,1)
        k=find_entry(next,p.station_id,pairs(a,1),pairs(a,2));
        assert(~isempty(k),'BlindAssociation:MissingCandidate','切换候选账本缺失。');
        if ~guarded||~next(k).confirmed
            [next(k),state]=confirm_entry(next(k),state,reason);
        end
    end
    out.switch_count=out.switch_count+1;
    out.switch_relation_count=out.switch_relation_count+size(pairs,1);
end
% 空闲端点首次建立；已被确认关系占用的候选不能凭2/3抢占。
for j=1:size(M,1)
    r=M(j,1); c=M(j,2); k=find_entry(next,p.station_id,g(r),ids(c));
    if next(k).confirmed || sum(next(k).window)<o.window_m, continue; end
    locked=false;
    for z=1:numel(groups)
        locked=locked || (~strcmp(groups(z).action,'commit') && ...
            any(groups(z).locked_ground_ids==g(r)));
    end
    if locked, continue; end
    busy=([next.station_id]==p.station_id)&[next.confirmed]& ...
        ([next.station_track_id]==g(r)|[next.blind_track_id]==ids(c));
    if ~any(busy)
        [next(k),state]=confirm_entry(next(k),state,'initial_mn');
    end
end
assert_unique(next,p.station_id); db=next;
[~,state.weight_history]=blind_association_incumbent_weights(db,state.weight_history,p,o,true);
out.establishment_reasons=explain_establishment(db,g,ids,M,eligible,groups,p,o);
for k=find([db.station_id]==p.station_id&[db.confirmed])
    r=find(g==db(k).station_track_id,1); c=find(ids==db(k).blind_track_id,1);
    if ~isempty(r)&&(isempty(c)||~any(M(:,1)==r&M(:,2)==c)), out.held_count=out.held_count+1; end
end
% 没有再次出现或不可比较的旧组不保留票数；诊断仍记录其取消原因。
for j=1:numel(st.groups)
    if ~any(strcmp({groups.key},st.groups(j).key))
        cancelled=st.groups(j); cancelled.action='cancelled'; cancelled.reason='proposal_changed_or_missing';
        cancelled.streak=0; groups(end+1)=cancelled; %#ok<AGROW>
    end
end
out.groups=groups;
st.sequence=p.packet_sequence; st.sample_time=p.sample_time;
st.groups=groups(strcmp({groups.action},'pending'));
state.stations(s)=st;
db=db(:);
end

function pairs = solve_cost(W,g,p,u)
% SOLVE_COST 以身份规范排序求解，避免数组排列改变等价配对。
% 输入W无量纲矩阵、g/p身份、未匹配端点代价u；输出原矩阵行列索引。
% 空行列返回空匹配；Inf为禁止边，NaN不得进入本函数。
pairs=zeros(0,2);
if isempty(W), return; end
[~,r]=sort(g); [~,c]=sort(p);
z=matchpairs(W(r,c),u);
if ~isempty(z), pairs=[r(z(:,1)),c(z(:,2))]; end
end

function groups = build_groups(db,old,g,ids,B,M,W,eligible,p,o,previous)
% BUILD_GROUPS 按基准/提议及正式占用的连通组计算成本与连续签名。
% 输入均为本包不可变证据；输出组诊断，金额为加权无量纲代价，时间单位s。
% 缺成员/软异常旧占用仍加入图，阻止候选绕过其占用；不读取真值。
% 简单同盲区航迹替换用站/盲区航迹/旧版本/新成员作为证据身份；其他首次候选变化
% 不增加或清空其票数。提交集合与整组分配提议分离，避免越过首次M/N。
groups=empty_groups();
allg=unique([g;reshape([db(old).station_track_id],[],1)]);
allp=unique([ids;reshape([db(old).blind_track_id],[],1)]);
ng=numel(allg); nn=ng+numel(allp);
adj=false(nn,nn);
for pairs={B,M}
    a=pairs{1};
    for j=1:size(a,1)
        r=find(allg==g(a(j,1)),1); c=ng+find(allp==ids(a(j,2)),1);
        adj(r,c)=1; adj(c,r)=1;
    end
end
for k=old
    r=find(allg==db(k).station_track_id,1); c=ng+find(allp==db(k).blind_track_id,1);
    adj(r,c)=1; adj(c,r)=1;
end
seen=false(1,nn);
for start=1:nn
    if seen(start)||~any(adj(start,:)), continue; end
    nodes=start; seen(start)=true; cursor=1;
    while cursor<=numel(nodes)
        neighbors=find(adj(nodes(cursor),:)); fresh=neighbors(~seen(neighbors));
        seen(fresh)=true; nodes=[nodes,fresh]; cursor=cursor+1; %#ok<AGROW>
    end
    gs=allg(nodes(nodes<=ng)); ps=allp(nodes(nodes>ng)-ng);
    oi=old(ismember([db(old).station_track_id],gs)|ismember([db(old).blind_track_id],ps));
    if isempty(oi), continue; end
    rows=find(ismember(g,gs)); cols=find(ismember(ids,ps));
    mp=M(ismember(M(:,1),rows),:); bp=B(ismember(B(:,1),rows),:);
    oldpairs=sortrows([[db(oi).station_track_id]',[db(oi).blind_track_id]']);
    newpairs=sortrows([g(mp(:,1)),ids(mp(:,2))]);
    if all(ismember(oldpairs,newpairs,'rows')), continue; end
    q=group_template(); q.old_indices=oi; q.old_pairs=oldpairs; q.new_pairs=newpairs;
    q.release_indices=oi;q.commit_pairs=newpairs;q.locked_ground_ids=newpairs(:,1);
    q.required_count=o.switch_confirm_count;
    q.component_ground_ids=gs(:)';q.component_blind_track_ids=ps(:)';
    oldversion=sortrows([[db(oi).station_track_id]',[db(oi).blind_track_id]',[db(oi).relation_epoch]']);
    q.key=sprintf('S%g|O%s|N%s|G%s|P%s',p.station_id, ...
        mat2str(oldversion),mat2str(newpairs),mat2str(sort(gs(:)')),mat2str(sort(ps(:)')));
    comparable=true;
    for k=oi
        r=find(g==db(k).station_track_id,1); c=find(ids==db(k).blind_track_id,1);
        comparable=comparable&&~isempty(r)&&~isempty(c);
        if comparable, comparable=eligible(r,c)&&strcmp(db(k).health_state,'confirmed'); end
    end
    if ~comparable
        q.action='blocked'; q.reason='incumbent_unavailable_or_suspect';
    else
        count=numel(rows)+numel(cols); u=o.gate_threshold_6d+1;
        q.old_cost=assignment_cost(W,bp,count,u);
        q.new_cost=assignment_cost(W,mp,count,u);
        q.cost_gain=q.old_cost-q.new_cost;
        tol=1e-9*max([1,abs(q.old_cost),abs(q.new_cost)]);
        allow=true;
        if strcmp(o.assignment_mode,'guarded_competition')
            [q,allow]=audit_replacement(q,db,g,ids,W,p,o);
        end
        if q.cost_gain>tol&&allow
            q.streak=1; k=find(strcmp({previous.key},q.key),1);
            if ~isempty(k), q.streak=previous(k).streak+1; end
            q.action='pending'; q.reason='persistent_advantage';
            if q.streak>=q.required_count, q.action='commit'; end
        elseif ~allow
            q.action='blocked';
        else
            q.action='cancelled'; q.reason='no_strict_cost_gain';
            q.protected_old_indices=oi;
        end
    end
    if ~comparable,q.protected_old_indices=oi;end
    groups(end+1)=q; %#ok<AGROW>
end
end

function value = assignment_cost(W,pairs,n,u)
% ASSIGNMENT_COST 使用matchpairs的未匹配行列分别计费口径。
% 输入W、匹配索引、组端点总数n和端点代价u；输出无量纲总代价，空匹配合法。
value=u*(n-2*size(pairs,1));
if ~isempty(pairs), value=value+sum(W(sub2ind(size(W),pairs(:,1),pairs(:,2)))); end
end

function [entry,state] = break_entry(entry,state,t,reason)
% BREAK_ENTRY 解除单条正式关系并作废其版本，供外层事务统一发布。
% 输入条目、版本状态、到达时刻s和原因；输出副本，不操作其他关系。
% 竞争换配和同盲区航迹替换均清空旧窗口/作废版本，但不计为健康异常解除。
entry.confirmed=false; entry.window(:)=false; entry.window_ptr=1;
entry.health_state='broken'; entry.last_break_time=t; entry.last_break_reason=reason;
entry.direct_break_count=entry.direct_break_count+ ...
    ~any(strcmp(reason,{'competitive_switch','same_blind_replacement'}));
entry.last_update_time=t; entry.relation_epoch=state.next_epoch;
state.next_epoch=state.next_epoch+1;
end

function [entry,state] = confirm_entry(entry,state,reason)
% CONFIRM_ENTRY 根据已验证的建立或切换证据发布确认，不伪造窗口票数。
% 输入条目、版本状态和确认原因；输出确认条目，窗口保留真实候选历史。
entry.confirmed=true; entry.health_state='confirmed'; entry.confirmation_reason=reason;
entry.consecutive_validation_failures=0; entry.relation_epoch=state.next_epoch;
state.next_epoch=state.next_epoch+1;
end

function k = find_entry(db,s,g,p)
% FIND_ENTRY 按站号、站内批号、盲区航迹三元身份查找，未找到返回空。
% 输入账本和三个正身份，无单位；输出唯一索引，不使用真值或数组序号。
k=find([db.station_id]==s&[db.station_track_id]==g&[db.blind_track_id]==p,1);
end

function assert_unique(db,s)
% ASSERT_UNIQUE 检查某站正式配对不变量，非法状态直接报错而不静默改配。
% 输入账本和站号；无输出；不同站共用同一盲区航迹不属于冲突。
a=db([db.station_id]==s&[db.confirmed]);
assert(numel(unique([a.station_track_id]))==numel(a)&& ...
    numel(unique([a.blind_track_id]))==numel(a),'BlindAssociation:DuplicateOwnership','同站确认关系重复占用。');
end

function q = group_template()
% GROUP_TEMPLATE 创建固定字段的组诊断，成本默认NaN表示尚不可比较。
% 无输入；输出身份签名、索引、真实配对、连续次数、结果和成本，时间由包记录。
% new_pairs是整组提议；commit_pairs/release_indices仅为本次事务的实际改动。
% replacement_*明确被释放成员、接替成员及盲区航迹，NaN表示非简单替换。
q=struct('key','','old_indices',[],'old_pairs',zeros(0,2),'new_pairs',zeros(0,2),'streak',0, ...
    'action','','reason','','old_cost',NaN,'new_cost',NaN,'cost_gain',NaN, ...
    'changed_old_pairs',zeros(0,2),'old_pair_costs',[],'new_pair_costs',[], ...
    'incumbent_gain',NaN,'required_gain',NaN,'local_losses',[], ...
    'local_loss_budgets',[],'protected_old_indices',[], ...
    'component_ground_ids',[],'component_blind_track_ids',[], ...
    'kind','exchange','required_count',0,'release_indices',[], ...
    'commit_pairs',zeros(0,2),'locked_ground_ids',[], ...
    'replacement_blind_track_id',NaN,'replacement_old_ground_id',NaN, ...
    'replacement_new_ground_id',NaN,'replacement_old_cost',NaN, ...
    'replacement_new_cost',NaN,'replacement_gain',NaN);
end

function groups = empty_groups()
% EMPTY_GROUPS 返回类型稳定空组数组，避免分站状态赋值的字段不一致。
% 无输入；输出0×1组struct，不分配候选证据。
groups=repmat(group_template(),0,1);
end

function e = new_entry(s,g,p,n,t,ts)
% NEW_ENTRY 创建与正式模板一致的关系条目，初始窗口为n个未命中。
% 输入复合身份、窗口长度、到达/采样时刻s；输出未确认条目，无真值字段。
e=struct('station_id',s,'station_track_id',g,'blind_track_id',p, ...
    'window',false(1,n),'window_ptr',1,'confirmed',false, ...
    'last_update_time',t,'last_sample_time',ts,'association_count',0, ...
    'health_state','tentative','consecutive_validation_failures',0, ...
    'last_validation_time',NaN,'last_valid_time',NaN,'last_validation_d2',NaN, ...
    'last_position_gap_m',NaN,'last_break_time',NaN,'last_break_reason','', ...
    'direct_break_count',0,'relation_epoch',0,'confirmation_reason','');
end


function [q,allow]=audit_replacement(q,db,g,ids,W,p,o)
% AUDIT_REPLACEMENT 用本包同一成本体系检查拆除旧边的收益和逐边损失。
% 输入组q、只读账本/身份/无量纲加权矩阵W、站报文p及归一化配置；输出
% 补充诊断的q和是否允许累计证据。旧成员退出仅能走单盲区航迹替换专门审核；
% 多旧关系释放或已有确认成员抢占不放行；真值不参与。
% 收益门槛按旧成本比例封顶，避免绝对门槛使低成本区间理论上永久不可切换。
% 本函数不改账本，不求解，不累计报文次数；局部预算允许有界的小幅牺牲。
allow=true;changed=[];dropped=[];co=[];cn=[];
for k=q.old_indices
    oldpair=[db(k).station_track_id,db(k).blind_track_id];
    j=find(q.new_pairs(:,1)==oldpair(1),1);
    if ~isempty(j)&&q.new_pairs(j,2)==oldpair(2),continue;end
    changed(end+1)=k; %#ok<AGROW>
    r=find(g==oldpair(1),1);c=find(ids==oldpair(2),1);
    co(end+1)=W(r,c); %#ok<AGROW>
    if isempty(j)
        cn(end+1)=Inf;dropped(end+1)=k; %#ok<AGROW>
    else
        c=find(ids==q.new_pairs(j,2),1);cn(end+1)=W(r,c); %#ok<AGROW>
    end
end
q.changed_old_pairs=[[db(changed).station_track_id]',[db(changed).blind_track_id]'];
q.old_pair_costs=co;q.new_pair_costs=cn;
q.local_losses=max(0,cn-co);q.local_loss_budgets=o.switch_local_loss_abs+o.switch_local_loss_rel*co;
S=sum(co);q.incumbent_gain=sum(co-cn);
q.required_gain=min(max(numel(changed)*o.switch_min_gain_abs,o.switch_min_gain_rel*S), ...
    o.switch_gain_cap_ratio*S);
tol=1e-9*max([1,abs(S),abs(sum(cn(isfinite(cn))))]);
if ~isempty(dropped)&&o.same_blind_replacement_enabled
    [q,allow]=audit_same_blind_replacement(q,db,g,ids,W,p,o,changed,dropped);
    return;
end
if ~isempty(dropped)
    allow=false;q.reason='protected_old_member_drop';q.protected_old_indices=dropped;
elseif any(q.local_losses>q.local_loss_budgets+tol)
    allow=false;q.reason='protected_local_loss';
    q.protected_old_indices=changed(q.local_losses>q.local_loss_budgets+tol);
elseif q.incumbent_gain<=q.required_gain+tol
    allow=false;q.reason='insufficient_incumbent_gain';q.protected_old_indices=changed;
end
end

function [q,allow]=audit_same_blind_replacement(q,db,g,ids,W,p,o,changed,dropped)
% AUDIT_SAME_BLIND_REPLACEMENT 审核未确认新成员对同一盲区航迹的有限替换。
% 输入为整组提议、只读账本/身份/加权代价、本站报文、选项及变更旧关系索引；
% 输出是否允许累计证据和完整替换诊断。代价无量纲，身份为站内批号/盲区航迹号。
% 仅允许一条健康旧关系退出、同盲区航迹由本站未确认成员接替；上游已检查所有
% 旧关系健康及门限。其余旧关系必须不变，复杂组保持拒绝；不使用真值。
% 比较同一盲区航迹的新旧代价，沿用旧权重和收益封顶；旧成员无去向不再记Inf。
% 本函数不改账本、不累计票数；只限定提交范围。首次新候选仍自行经过M/N。
allow=false;q.protected_old_indices=dropped;
q.reason='replacement_complex_group';
if numel(changed)~=1||numel(dropped)~=1,return;end
k=dropped(1);e=db(k);pid=e.blind_track_id;
j=find(q.new_pairs(:,2)==pid);
if ~isscalar(j),q.reason='replacement_no_successor';return;end
challenger=q.new_pairs(j,1);
if any([db.station_id]==p.station_id&[db.station_track_id]==challenger&[db.confirmed])
    q.reason='replacement_challenger_occupied';return;
end
r=find(g==e.station_track_id,1);c=find(ids==pid,1);nr=find(g==challenger,1);
co=W(r,c);cn=W(nr,c);
q.kind='same_blind_replacement';
q.replacement_blind_track_id=pid;q.replacement_old_ground_id=e.station_track_id;
q.replacement_new_ground_id=challenger;q.replacement_old_cost=co;
q.replacement_new_cost=cn;q.replacement_gain=co-cn;
q.old_pair_costs=co;q.new_pair_costs=cn;q.incumbent_gain=co-cn;
q.local_losses=max(0,cn-co);q.local_loss_budgets=0;
q.required_gain=min(max(o.switch_min_gain_abs,o.switch_min_gain_rel*co), ...
    o.switch_gain_cap_ratio*co);
q.required_count=o.replacement_confirm_count;
q.release_indices=k;q.commit_pairs=[challenger pid];
q.locked_ground_ids=[e.station_track_id;challenger];
q.key=sprintf('R|S%g|P%g|G%g|E%g|N%g',p.station_id,pid, ...
    e.station_track_id,e.relation_epoch,challenger);
tol=1e-9*max([1,abs(co),abs(cn)]);
if ~isfinite(co)||~isfinite(cn)||q.replacement_gain<=q.required_gain+tol
    q.reason='insufficient_replacement_gain';return;
end
allow=true;q.protected_old_indices=[];
end

function [M,groups,attempts,count,fallback]=protected_resolve(db,old,g,ids,B,M,W,eligible,p,o,previous,groups)
% PROTECTED_RESOLVE 在不合格提议后临时保留受保护边并有限次求解剩余端点。
% 输入不可变账本、基准B、初提议M及本包证据；输出最终提议/组、每轮审核记录、
% 额外求解次数和回退标记。身份无单位，W无量纲，时间来自p（s）。
% 保留集合在本包内单调增加；下一包从全矩阵重新竞争。每轮均对上一包的
% previous累计，故一次报文最多增加一票。达到上限时整组件回退，绝不拼接半组。
attempts=struct('iteration',{},'assignments',{},'groups',{},'retained_pairs',{});
retained=[];count=0;fallback=false;
while true
    pairs=[[db(retained).station_track_id]',[db(retained).blind_track_id]'];
    attempts(end+1)=struct('iteration',count,'assignments',M,'groups',groups, ...
        'retained_pairs',pairs); %#ok<AGROW>
    bad=find(~ismember({groups.action},{'pending','commit'}));
    if isempty(bad),return;end
    if count>=o.switch_resolve_max_iterations
        fallback=true;
        % B和M共同构造的连通分量互不占用；坏分量整个回到保留旧边的基准。
        for j=bad
            q=groups(j);grounds=q.component_ground_ids;
            rows=find(ismember(g,grounds));
            M(ismember(M(:,1),rows),:)=[];
            M=[M;B(ismember(B(:,1),rows),:)]; %#ok<AGROW>
        end
        M=sortrows(unique(M,'rows'));
        groups=build_groups(db,old,g,ids,B,M,W,eligible,p,o,previous);
        return;
    end
    for j=bad
        q=groups(j);protect=q.protected_old_indices;
        if isempty(protect),protect=q.old_indices;end
        retained=unique([retained(:);protect(:)])';
    end
    free=W;fixed=zeros(0,2);
    for k=retained
        r=find(g==db(k).station_track_id,1);c=find(ids==db(k).blind_track_id,1);
        % 缺报/软异常仍占用其可见端点，不能把不健康边伪造成门内候选。
        if ~isempty(r),free(r,:)=Inf;end
        if ~isempty(c),free(:,c)=Inf;end
        if ~isempty(r)&&~isempty(c)&&eligible(r,c)&&strcmp(db(k).health_state,'confirmed')
            fixed(end+1,:)=[r,c]; %#ok<AGROW>
        end
    end
    M=[fixed;solve_cost(free,g,ids,o.gate_threshold_6d+1)];
    count=count+1;
    groups=build_groups(db,old,g,ids,B,M,W,eligible,p,o,previous);
end
end

function reasons=explain_establishment(db,g,ids,M,eligible,groups,p,o)
% EXPLAIN_ESTABLISHMENT 逐报文地面成员解释最终未建立原因，供离线定位首次等待。
% 输入提交后账本及最终方案；输出与g等长cellstr，不读取真值、不改变决策。
% 已有确认（包括软异常宽限）标confirmed；其余区分门限、选择、保护、占用和M/N。
reasons=repmat({'not_selected'},numel(g),1);
for r=1:numel(g)
    current=db([db.station_id]==p.station_id&[db.station_track_id]==g(r)&[db.confirmed]);
    if ~isempty(current),reasons{r}='confirmed';continue;end
    released=any(arrayfun(@(q) strcmp(q.kind,'same_blind_replacement')&& ...
        strcmp(q.action,'commit')&&q.replacement_old_ground_id==g(r),groups));
    if released,reasons{r}='released_by_same_blind_replacement';continue;end
    if ~any(eligible(r,:)),reasons{r}='no_gated_candidate';continue;end
    j=find(M(:,1)==r,1);
    if isempty(j),continue;end
    blocked=false;
    for z=1:numel(groups)
        if ~strcmp(groups(z).action,'commit')&&any(groups(z).new_pairs(:,1)==g(r))
            reasons{r}=['switch_' groups(z).reason];blocked=true;break;
        end
    end
    if blocked,continue;end
    pid=ids(M(j,2));
    occupied=([db.station_id]==p.station_id)&[db.confirmed]& ...
        ([db.station_track_id]==g(r)|[db.blind_track_id]==pid);
    if any(occupied),reasons{r}='endpoint_occupied';continue;end
    k=find_entry(db,p.station_id,g(r),pid);
    if isempty(k)||sum(db(k).window)<o.window_m
        reasons{r}='initial_window_pending';
    else
        reasons{r}='not_committed';
    end
end
end

function signature=policy_signature(o)
% POLICY_SIGNATURE 固定运行内的策略语义，防止旧候选票数跨配置复用。
% 输入已归一化选项，输出稳定字符签名；只包括决策字段，无诊断/真值数据。
% 单位沿用配置（时间s、距离m、无量纲成本）；新运行必须清空state。
names={'assignment_mode','confirmed_cost_weight','switch_confirm_count', ...
    'gate_threshold_6d','switch_max_sample_gap_factor','confirmed_weight_mode', ...
    'confirmed_weight_floor','confirmed_weight_time_s','confirmed_weight_min_samples', ...
    'switch_min_gain_abs','switch_min_gain_rel','switch_gain_cap_ratio', ...
    'switch_local_loss_abs','switch_local_loss_rel','switch_resolve_max_iterations', ...
    'same_blind_replacement_enabled','replacement_confirm_count', ...
    'window_m','window_n','timeout_s','direct_soft_failure_limit', ...
    'direct_hard_break_gate_6d','direct_hard_break_position_m'};
q=struct();
for k=1:numel(names),if isfield(o,names{k}),q.(names{k})=o.(names{k});end,end
signature=jsonencode(q);
end
