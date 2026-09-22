function [db, runtime, assignments, reserved, members, diagnostics, health] = ...
    compete_blind_members(members, frozen, db, runtime, headers, now, options)
% COMPETE_BLIND_MEMBERS 将冻结盲区快照适配为逐站竞争并区分提议与生效归属。
% 输入members为本步接收成员（状态[m;m/s]、协方差、采样秒值和包序号）；
% frozen为所有站共享的盲区预测；db/runtime为独立账本与历史；headers为本站
% 最新报文头，允许空心跳；now为处理时间s，options为归一化配置。
% 输出db/runtime为提交状态，assignments仅含有效确认或空闲端点首次候选；
% reserved标记不能送入新生聚类的成员；members只返回被接受的新包成员；
% diagnostics按站保留提议、保护原因及成本，health兼容既有只读复核摘要。
% 默认摘要不保存全矩阵；重复/逆序包不投票。缺失成员由心跳打断组证据，
% 不凭空制造失败量测。新生聚类和状态来源刷新由外层统一执行，不读取真值。
o=options.blind_assoc;
assignments=struct('station_id',{},'station_track_id',{},'blind_track_id',{}, ...
    'assignment_method',{},'d2',{});
diagnostics=struct('station_id',{},'sequence',{},'sample_time',{}, ...
    'ground_ids',{},'blind_track_ids',{},'decision',{},'elapsed_s',{});
health=struct('checked_count',0,'suspect_count',0,'break_count',0, ...
    'hard_break_count',0,'soft_break_count',0,'events',struct([]));
if isempty(headers)
    % 独立调用也必须带真实包序号；不以50Hz处理步生成伪报文。
    headers=struct('station_id',{},'packet_sequence',{},'sample_time',{},'station_interval_s',{});
    for sid=reshape(unique([members.station_id]),1,[])
        rows=find([members.station_id]==sid);
        [seq,j]=max([members(rows).packet_sequence]);
        assert(isfinite(seq)&&seq>0,'BlindAssociation:MissingSequence','竞争成员缺少有效包序号。');
        headers(end+1)=struct('station_id',sid,'packet_sequence',seq, ...
            'sample_time',members(rows(j)).sample_time, ...
            'station_interval_s',options.datalink_interval_s); %#ok<AGROW>
    end
end
accepted=false(numel(members),1);reserved=false(numel(members),1);
ids=reshape([frozen.blind_track_id],[],1);
for h=1:numel(headers)
    header=headers(h); sid=header.station_id;
    rows=find([members.station_id]==sid & ...
        [members.packet_sequence]==header.packet_sequence & ...
        abs([members.sample_time]-header.sample_time)<1e-8);
    D=inf(numel(rows),numel(ids));gap=D; timer=tic;
    for r=1:numel(rows)
        a=members(rows(r));
        for c=1:numel(ids)
            b=frozen(c);delta=a.state-b.state;S=a.cov+b.cov;S=(S+S')/2;
            if all(isfinite(delta))&&all(isfinite(S(:)))
                if rcond(S)<1e-12, d=delta'*pinv(S)*delta;else,d=delta'*(S\delta);end
                if isfinite(d)&&d>=-1e-10,D(r,c)=max(0,d);end
                gap(r,c)=norm(delta(1:3));
            end
        end
    end
    p=struct('station_id',sid,'ground_ids',reshape([members(rows).station_track_id],[],1), ...
        'blind_track_ids',ids,'alive_blind_track_ids',ids,'d2',D,'position_gap_m',gap, ...
        'sample_time',header.sample_time,'arrival_time',now, ...
        'packet_sequence',header.packet_sequence,'station_interval_s',header.station_interval_s);
    [db,runtime,out]=update_blind_weighted_association(db,runtime,p,o);
    if out.accepted_packet
        accepted(rows)=true;
        for r=1:numel(rows)
            gid=p.ground_ids(r);effective=find([db.station_id]==sid & ...
                [db.station_track_id]==gid & [db.confirmed],1);
            proposal=find(out.assignments(:,1)==r,1);
            locked=any(arrayfun(@(q) strcmp(q.action,'pending') && ...
                any(q.locked_ground_ids==gid),out.groups));
            reserved(rows(r))=~isempty(effective)||~isempty(proposal)||locked;
            bid=NaN;method='';
            if ~isempty(effective)
                bid=db(effective).blind_track_id;method='confirmed_effective';
            elseif ~isempty(proposal)&&~locked
                candidate=ids(out.assignments(proposal,2));
                busy=any([db.station_id]==sid & [db.blind_track_id]==candidate & [db.confirmed]);
                if ~busy,bid=candidate;method='tentative_candidate';end
            end
            if isfinite(bid)
                c=find(ids==bid,1);
                assignments(end+1,1)=struct('station_id',sid,'station_track_id',gid, ...
                    'blind_track_id',bid,'assignment_method',method,'d2',D(r,c)); %#ok<AGROW>
            end
        end
    end
    names=fieldnames(out.health);
    for j=1:numel(names),health.(names{j})=health.(names{j})+out.health.(names{j});end
    % 完整审核组保留可解释性；全代价矩阵只按需保存。
    if strcmp(o.diagnostic_level,'summary')
        out=rmfield(out,{'weighted_cost','guard_attempts'});
    else
        out.raw_d2=D;out.position_gap_m=gap;
    end
    diagnostics(end+1)=struct('station_id',sid,'sequence',header.packet_sequence, ...
        'sample_time',header.sample_time,'ground_ids',p.ground_ids, ...
        'blind_track_ids',ids,'decision',out,'elapsed_s',toc(timer)); %#ok<AGROW>
end
members=members(accepted);reserved=reserved(accepted);
end
