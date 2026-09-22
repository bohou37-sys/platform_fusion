function model = build_t2ta_platform_timeline(logs, snapshots, meta)
% BUILD_T2TA_PLATFORM_TIMELINE 构建以平台编号为索引的只读生存/关联时间轴。
% 输入：logs为逐报文目标判决结构数组，snapshots为空间快照数组，meta为可选
% 日志元数据；时间统一为秒，编号为正整数。空输入产生空模型，不调用在线算法。
% 输出：model.platforms含平台生存真值段和各雷达站关联段；关联段保留采样与
% 到达两套端点。平台身份不因真值变化而分裂，同站不同批号共享station分组。
% 关联段truth_runs记录按采样历史真值比较的正确/错联/未知子区间，仅用于标记。
% 各段record_indices保存原日志下标，供三维视图复用完全相同的判决集合。
% 边界：仅确认生效关系进入子条；未知真值不补猜，缺包/未确认/换平台均断段。
% 主条真值依次采用同刻平台标签、经身份/时空校验的体系输出副本、微观探针。
% 显式未知保留，不向首尾外推；快照不存在的平台仅显示微观观测点。
if nargin<3 || isempty(meta), meta=struct(); end
events=normalize_events(logs);
[presence,probes,snapshot_times]=collect_platform_evidence(snapshots,events);
life_template=struct('start_time',0,'end_time',0,'truth_id',NaN,'point_count',0,'source','');
relation_template=struct('batch_id',0,'truth_id',NaN,'sample_start',NaN, ...
    'sample_end',NaN,'arrival_start',NaN,'arrival_end',NaN,'count',0, ...
    'record_indices',[],'truth_runs',struct([]));
station_template=struct('id',0,'segments',repmat(relation_template,0,1));
platform_template=struct('id',0,'life',repmat(life_template,0,1), ...
    'stations',repmat(station_template,0,1),'snapshot_count',0);
ids=unique([presence(:,1);probes(:,1);[events([events.confirmed]).platform_id]']);
ids=ids(isfinite(ids)&ids>0);
platforms=repmat(platform_template,numel(ids),1);
cadence=nominal_interval(snapshot_times,scalar_field(meta,'result_save_interval_s',NaN));
for k=1:numel(ids)
    pid=ids(k); platforms(k).id=pid;
    rows=presence(presence(:,1)==pid,:);
    evidence=resolve_probes(probes(probes(:,1)==pid,:));
    if isempty(rows)
        % 微观日志能够证明某时刻出现过该平台，却不能证明两点之间一直存活。
        times=evidence(:,1); labels=evidence(:,2); breaks=true(numel(times),1);
        source='仅微观观测点，未记录空间寿命';
    else
        [times,unique_index]=unique(rows(:,2),'sorted'); rows=rows(unique_index,:);
        labels=NaN(size(times));
        for j=1:numel(times)
            matches=find(abs(evidence(:,1)-times(j))<=1e-6);
            if isscalar(matches), labels(j)=evidence(matches,2); end
        end
        breaks=[true;diff(rows(:,3))>1 | diff(times)>1.5*cadence+1e-6];
        source='空间快照；真值取同刻平台标签、体系输出副本或微观日志';
        platforms(k).snapshot_count=numel(times);
    end
    platforms(k).life=life_segments(times,labels,breaks,source,life_template);
end
% 先按站/批号索引完整事件流，未确认与换平台记录不可提前丢掉，否则会跨断点连线。
if ~isempty(events)
    keys=[[events.station_id]' [events.batch_id]'];
    [pairs,~,group]=unique(keys,'rows','sorted');
    for lane=1:size(pairs,1)
        selected=events(group==lane);
        [~,order]=sortrows([[selected.arrival_time]' [selected.raw_index]'],[1 2]);
        selected=selected(order);
        step=station_interval(meta,pairs(lane,1),[selected.sample_time]);
        start_index=0;
        for j=1:numel(selected)+1
            valid=j<=numel(selected) && selected(j).confirmed;
            continuous=false;
            if valid && start_index>0
                continuous=can_join(selected(j-1),selected(j),step);
            end
            if start_index>0 && ~continuous
                run=selected(start_index:j-1);
                segment=relation_template;
                segment.batch_id=run(1).batch_id; segment.truth_id=run(1).true_id;
                segment.sample_start=run(1).sample_time; segment.sample_end=run(end).sample_time;
                segment.arrival_start=run(1).arrival_time; segment.arrival_end=run(end).arrival_time;
                segment.count=numel(run);
                segment.record_indices=[run.raw_index];
                % 关系未断、仅真值标签改变时，共用下一报文的状态边界，避免画出假断联。
                if valid && relation_continues(selected(j-1),selected(j),step)
                    segment.sample_end=selected(j).sample_time;
                    segment.arrival_end=selected(j).arrival_time;
                end
                segment.truth_runs=association_truth_runs(run,segment);
                pi=find(ids==run(1).platform_id,1);
                si=find([platforms(pi).stations.id]==run(1).station_id,1);
                if isempty(si)
                    si=numel(platforms(pi).stations)+1;
                    platforms(pi).stations(si)=station_template;
                    platforms(pi).stations(si).id=run(1).station_id;
                end
                platforms(pi).stations(si).segments(end+1,1)=segment;
                start_index=0;
            end
            if valid && start_index==0, start_index=j; end
        end
    end
end
for k=1:numel(platforms)
    [~,order]=sort([platforms(k).stations.id]);
    platforms(k).stations=platforms(k).stations(order);
end
all_times=[snapshot_times(:);[events.arrival_time]';[events.sample_time]'];
all_times=all_times(isfinite(all_times));
if isempty(all_times), limits=[0 1]; else, limits=[min(all_times) max(all_times)]; end
if limits(2)<=limits(1), limits(2)=limits(1)+1; end
model=struct('platforms',platforms,'time_limits',limits,'event_count',numel(events), ...
    'confirmed_count',sum([events.confirmed]),'snapshot_interval',cadence, ...
    'missing_sample_count',sum(~isfinite([events.sample_time])), ...
    'truth_probe_count',size(probes,1));
end

function events = normalize_events(logs)
% NORMALIZE_EVENTS 提取展示所需身份与时间字段，兼容旧字段但不覆盖显式未知。
% 输入原始结构数组；输出固定字段事件数组。缺到达时间/复合身份的行被跳过，
% 缺采样时间保留NaN。有效确认字段优先，真值只作展示不参与关联判定。
template=struct('raw_index',0,'station_id',0,'batch_id',0,'arrival_time',NaN, ...
    'sample_time',NaN,'packet_sequence',NaN,'true_id',NaN,'platform_id',NaN, ...
    'confirmed',false,'candidate_id',NaN,'candidate_truth',NaN, ...
    'effective_truth',NaN,'state_time',NaN);
events=repmat(template,numel(logs),1); count=0;
for k=1:numel(logs)
    r=logs(k); e=template; e.raw_index=k;
    e.station_id=scalar_field(r,'station_id',NaN);
    e.batch_id=scalar_field(r,'station_track_id',scalar_field(r,'ground_id',NaN));
    e.arrival_time=scalar_field(r,'arrival_time',scalar_field(r,'time',NaN));
    if ~positive_id(e.station_id) || ~positive_id(e.batch_id) || ~isfinite(e.arrival_time), continue; end
    e.sample_time=scalar_field(r,'sample_time',NaN);
    e.packet_sequence=scalar_field(r,'packet_sequence',NaN);
    e.true_id=truth_field(r,'true_id');
    e.candidate_id=scalar_field(r,'platform_id',NaN);
    e.candidate_truth=truth_field(r,'platform_true_id');
    e.state_time=scalar_field(r,'effective_platform_state_time', ...
        scalar_field(r,'platform_state_time',e.sample_time));
    e.platform_id=scalar_field(r,'effective_platform_id',e.candidate_id);
    e.effective_truth=truth_field(r,'effective_platform_true_id');
    if ~isfield(r,'effective_platform_true_id') && e.platform_id==e.candidate_id
        e.effective_truth=e.candidate_truth;
    end
    flag=scalar_field(r,'effective_association_confirmed', ...
        scalar_field(r,'association_confirmed',0));
    e.confirmed=isfinite(flag) && flag==1 && positive_id(e.platform_id);
    count=count+1; events(count)=e;
end
events=events(1:count);
end

function [presence,probes,times] = collect_platform_evidence(snapshots,events)
% COLLECT_PLATFORM_EVIDENCE 独立收集平台存在性和平台侧真值，避免借用地面真值。
% 输入空间快照/规范事件；输出presence=[P,time,全局快照序号]与
% probes=[P,time,T,优先级]，时间秒；平台快照真值优先级3、同刻体系输出中的
% 平台副本2、微观探针1。体系副本先核对唯一编号、非盲区标记、状态时间和位置，
% 不能创建额外平台生存记录；空/缺字段快照保持兼容。显式未知也保留为证据，
% 不用较低优先级标签填补；生效平台不同于候选时不借用候选平台状态。
presence=zeros(0,3); probes=zeros(0,4); times=zeros(0,1);
if ~isempty(snapshots)
    raw=arrayfun(@(x)scalar_field(x,'time',NaN),snapshots);
    times=unique(raw(isfinite(raw)),'sorted'); times=times(:);
    for k=1:numel(snapshots)
        t=raw(k); if ~isfinite(t) || ~isfield(snapshots(k),'platform_tracks'), continue; end
        tracks=snapshots(k).platform_tracks;
        if ~isstruct(tracks), continue; end
        si=find(times==t,1);
        for j=1:numel(tracks)
            pid=scalar_field(tracks(j),'id',NaN); if ~positive_id(pid), continue; end
            presence(end+1,:)=[pid t si]; %#ok<AGROW>
            if isfield(tracks(j),'target_id_true')
                probes(end+1,:)=[pid t truth_field(tracks(j),'target_id_true') 3]; %#ok<AGROW>
            end
        end
        probes=[probes;system_platform_truth_probes(snapshots(k),tracks,t)]; %#ok<AGROW>
    end
end
for k=1:numel(events)
    e=events(k);
    if positive_id(e.candidate_id) && isfinite(e.state_time)
        probes(end+1,:)=[e.candidate_id e.state_time e.candidate_truth 1]; %#ok<AGROW>
    end
    if e.confirmed
        t=e.sample_time; if e.platform_id==e.candidate_id, t=e.state_time; end
        if isfinite(t)
            probes(end+1,:)=[e.platform_id t e.effective_truth 1]; %#ok<AGROW>
        end
    end
end
end

function probes = system_platform_truth_probes(snapshot,platform_tracks,time)
% SYSTEM_PLATFORM_TRUTH_PROBES 从同刻体系输出中提取已验证的平台真值副本。
% 输入：snapshot为空间快照，platform_tracks为该快照的平台存在性数组，time为
% 快照时刻(s)。输出N×4数值矩阵[P,time,T,2]，T为正整数编号或显式未知NaN。
% 仅接受两边都唯一的同编号航迹、显式is_blind_output=false、状态时间误差
% <=1e-6s、ECEF位置差<=1e-6m；这些字段应是原平台的直接副本，不做最近邻
% 或几何重关联。字段缺失/重复身份/时空不一致时跳过，允许调用方使用微观证据；
% 合法副本的未知标签仍输出NaN，防止低优先级证据把显式未知覆盖为已知。
% 空输入返回0×4，不增加生存记录、不读其他文件、不修改在线数据。
probes=zeros(0,4);
if ~isfield(snapshot,'system_tracks') || ~isstruct(snapshot.system_tracks) || ...
        isempty(snapshot.system_tracks) || isempty(platform_tracks)
    return;
end
system_tracks=snapshot.system_tracks;
system_ids=arrayfun(@(x)scalar_field(x,'id',NaN),system_tracks);
platform_ids=arrayfun(@(x)scalar_field(x,'id',NaN),platform_tracks);
for k=1:numel(system_tracks)
    pid=system_ids(k);
    if ~positive_id(pid) || sum(system_ids==pid)~=1, continue; end
    match=find(platform_ids==pid);
    if ~isscalar(match), continue; end
    track=system_tracks(k); platform=platform_tracks(match);
    if scalar_field(track,'is_blind_output',NaN)~=0 || ...
            ~isfield(track,'target_id_true')
        continue;
    end
    state_time=scalar_field(track,'time',NaN);
    if ~isfinite(state_time) || abs(state_time-time)>1e-6, continue; end
    if ~isfield(track,'pos_ecef') || ~isfield(platform,'pos_ecef'), continue; end
    a=track.pos_ecef; b=platform.pos_ecef;
    if ~isnumeric(a) || ~isnumeric(b) || numel(a)~=3 || numel(b)~=3 || ...
            ~isreal(a) || ~isreal(b) || any(~isfinite(a(:))) || any(~isfinite(b(:)))
        continue;
    end
    if norm(double(a(:))-double(b(:)))>1e-6, continue; end
    probes(end+1,:)=[pid time truth_field(track,'target_id_true') 2]; %#ok<AGROW>
end
end

function evidence = resolve_probes(probes)
% RESOLVE_PROBES 按平台的同刻、同优先级探针消解真值冲突。
% 输入单个平台的[P,time,T,priority]；输出[time,T]，秒。最高优先级证据
% 只要包含未知或不一致标签就返回NaN，不投票、不向附近时刻外推。
evidence=zeros(0,2); if isempty(probes), return; end
[times,~,group]=unique(round(probes(:,2)*1e6)/1e6,'sorted');
evidence=[times NaN(size(times))];
for k=1:numel(times)
    rows=probes(group==k,:); top=rows(rows(:,4)==max(rows(:,4)),3);
    if all(isfinite(top)) && isscalar(unique(top)), evidence(k,2)=top(1); end
end
end

function segments = life_segments(times,labels,breaks,source,template)
% LIFE_SEGMENTS 将快照生存时间按真值变化和存在性断点压缩为状态段。
% 输入严格升序时间(s)、同长真值/断点、来源；输出状态段数组。相邻完整快照
% 的状态保持到下一快照边界；消失/缺帧不延长，孤立快照保留零长度观测点。
segments=repmat(template,0,1); if isempty(times), return; end
first=1;
for k=2:numel(times)+1
    change=k>numel(times) || breaks(k) || ~isequaln(labels(k),labels(k-1));
    if ~change, continue; end
    s=template; s.start_time=times(first); s.end_time=times(k-1);
    if k<=numel(times) && ~breaks(k), s.end_time=times(k); end
    s.truth_id=labels(first); s.point_count=k-first; s.source=source;
    segments(end+1,1)=s; %#ok<AGROW>
    first=k;
end
end

function value = can_join(a,b,step)
% CAN_JOIN 判定同批号相邻确认事件是否可连线；输入事件和标称周期(s)。
% 输出逻辑值。平台/时间连续且真值相同才压缩成同一段；仅真值变化则相邻分色。
value=relation_continues(a,b,step) && isequaln(a.true_id,b.true_id);
end

function parts = association_truth_runs(events,segment)
% ASSOCIATION_TRUTH_RUNS 将一段连续确认关系细分为离线真值比较状态区间。
% 输入：规范化确认事件数组events、已生成的父关联段segment；时间单位s。
% 输出：parts保留采样/到达端点、历史生效平台真值、outcome及事件数。比较的是
% 本次关联采样历史中的effective_truth与数据链true_id，不使用到达时刻的平台
% 主条、不以单帧候选代替生效平台。旧字段回退由normalize_events统一处理。
% 缺采样时间或任一真值无效时为unknown；未知不计为wrong。状态/平台真值切换
% 时前段保持至下一确认事件边界；末段截止父段实际端点，断联/缺包不跨越。
% 孤立确认事件保留零时长观测点，不外推、不改变父段/判决数量，空输入返回空。
% record_indices保存本子段原始事件下标，使三维错联端点与二维状态一致。
template=struct('sample_start',NaN,'sample_end',NaN,'arrival_start',NaN, ...
    'arrival_end',NaN,'platform_truth_id',NaN,'outcome','unknown','count',0,'record_indices',[]);
parts=repmat(template,0,1);
if isempty(events), return; end
codes=zeros(1,numel(events)); truth=[events.effective_truth];
for k=1:numel(events)
    e=events(k);
    if isfinite(e.sample_time) && positive_id(e.true_id) && positive_id(e.effective_truth)
        codes(k)=1+(e.true_id~=e.effective_truth); % 0未知、1正确、2错联。
    end
end
first=1; names={'unknown','correct','wrong'};
for k=2:numel(events)+1
    change=k>numel(events) || codes(k)~=codes(k-1) || ~isequaln(truth(k),truth(k-1));
    if ~change, continue; end
    part=template; part.sample_start=events(first).sample_time;
    part.arrival_start=events(first).arrival_time; part.count=k-first;
    part.record_indices=[events(first:k-1).raw_index];
    part.platform_truth_id=truth(first); part.outcome=names{codes(first)+1};
    if k<=numel(events)
        part.sample_end=events(k).sample_time; part.arrival_end=events(k).arrival_time;
    else
        part.sample_end=segment.sample_end; part.arrival_end=segment.arrival_end;
    end
    parts(end+1,1)=part; %#ok<AGROW>
    first=k;
end
end

function value = relation_continues(a,b,step)
% RELATION_CONTINUES 判断同批号的已确认平台关系是否有连续报文证据。
% 输入前后事件、周期(s)，输出逻辑值；真值标签变化不等于解除关系。
% 两种时间须递增、已知包序号须连续；缺采样时间仅按到达连续性判定。
value=a.confirmed && b.confirmed && a.platform_id==b.platform_id && ...
    b.arrival_time>a.arrival_time && ...
    b.arrival_time-a.arrival_time<=1.5*step+1e-6;
if isfinite(a.sample_time) && isfinite(b.sample_time)
    value=value && b.sample_time>a.sample_time && b.sample_time-a.sample_time<=1.5*step+1e-6;
elseif xor(isfinite(a.sample_time),isfinite(b.sample_time))
    value=false;
end
if isfinite(a.packet_sequence) && isfinite(b.packet_sequence)
    value=value && b.packet_sequence==a.packet_sequence+1;
end
end

function step = station_interval(meta,station_id,times)
% STATION_INTERVAL 查站级报文周期；输入元数据、站号、秒序列，输出正周期(s)。
% 优先站级设置，再用全局设置，最后按有效时间中位间隔估计，空集默认1秒。
step=scalar_field(meta,'datalink_interval_s',NaN);
if isfield(meta,'station_ids') && isfield(meta,'station_datalink_interval_s')
    i=find(meta.station_ids==station_id,1);
    if ~isempty(i) && numel(meta.station_datalink_interval_s)>=i
        step=meta.station_datalink_interval_s(i);
    end
end
step=nominal_interval(times,step);
end

function step = nominal_interval(times,preferred)
% NOMINAL_INTERVAL 返回正有限周期(s)；优先有效preferred，缺失时估计中位差。
% 输入时间向量可无序/含NaN；不足两点默认1秒，不据此推断缺失日志真实状态。
step=preferred;
if ~isscalar(step) || ~isfinite(step) || step<=0
    delta=diff(unique(times(isfinite(times))));
    if isempty(delta), step=1; else, step=median(delta); end
end
end

function value = scalar_field(item,name,fallback)
% SCALAR_FIELD 读取有限或NaN数值标量；缺字段/非标量返回fallback，不改源结构。
% 输入结构、字段名和默认值；输出double标量，单位由调用方字段定义。
value=fallback;
if isfield(item,name) && (isnumeric(item.(name)) || islogical(item.(name))) && isscalar(item.(name))
    value=double(item.(name));
end
end

function value = truth_field(item,name)
% TRUTH_FIELD 将正整数真值编号转为标量；0、负数、非整数及缺失统一NaN。
% 输入结构和字段名；输出无单位编号，未知不从其他航迹或最终标签补齐。
value=scalar_field(item,name,NaN); if ~positive_id(value), value=NaN; end
end

function yes = positive_id(value)
% POSITIVE_ID 检查标量是否为有限正整数编号；无单位，无外部副作用。
yes=isscalar(value) && isfinite(value) && value>0 && value==fix(value);
end
