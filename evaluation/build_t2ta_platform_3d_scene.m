function scene = build_t2ta_platform_3d_scene(platform, logs, spatial, meta)
% BUILD_T2TA_PLATFORM_3D_SCENE 将一个平台的二维确认记录构建为只读三维场景。
% 输入平台时间轴struct、原始微观logs、空间spatial及周期meta；不运行融合。
% 输出scene含平台/分站批号/相关真实航迹/错联段/载机/雷达背景，ENU单位m、
% 时间s。record_indices直接复用总览归属，禁止按真值目标扩展实际关联集合。
% references独立保存同站同报文、与采样历史平台真值相同的对照；不要求该
% 数据链记录已确认，不将它计入实际关联。缺记录/未知/缺位置另存诊断。
% 所有位置采用采样/状态时刻；错联两端优先同刻关联历史位置，再取精确同刻
% 平台快照，缺失不插值、不拿候选平台或到达时刻位置替代。缺参考点报错。
% 真值及背景均读取已载入空间快照，不要求额外完整仿真文件，空层保留为空。
if nargin<4, meta=struct(); end
if ~isfield(spatial,'static') || ~isfield(spatial.static,'ref_lla') || ...
        ~isnumeric(spatial.static.ref_lla) || numel(spatial.static.ref_lla)~=3 || ...
        any(~isfinite(spatial.static.ref_lla))
    error('T2TA:Missing3DReference','空间日志缺少有效参考经纬高，无法生成三维坐标。');
end
ref=double(reshape(spatial.static.ref_lla,1,3));
snapshots=spatial.snapshots;
step=read_number(meta,'result_save_interval_s',1); if step<=0, step=1; end
track=snapshot_track(snapshots,'platform_tracks',platform.id,ref,step);
track.truth=nan(size(track.times));
for k=1:numel(platform.life)
    seg=platform.life(k);
    mask=track.times>=seg.start_time-1e-6 & track.times<=seg.end_time+1e-6;
    track.truth(mask)=seg.truth_id;
end
scene=struct('platform_id',platform.id,'platform',track,'grounds',struct([]), ...
    'truths',struct([]),'wrong',struct([]),'ownship',empty_track(), ...
    'radars',struct([]),'confirmed_count',0,'wrong_count',0,'missing_ground_count',0, ...
    'missing_endpoint_count',0,'ref_lla',ref);
ground_template=struct('station_id',0,'batch_id',0,'color',[0 0 0], ...
    'parts',struct([]),'full',empty_track(),'record_indices',[]);
wrong_template=struct('station_id',0,'batch_id',0,'truth_id',NaN,'platform_truth_id',NaN, ...
    'sample_start',NaN,'sample_end',NaN,'arrival_start',NaN,'arrival_end',NaN, ...
    'record_indices',[],'times',[],'ground_enu',zeros(0,3),'platform_enu',zeros(0,3));
grounds=repmat(ground_template,0,1); wrong=repmat(wrong_template,0,1);
related=track.truth(isfinite(track.truth)&track.truth>0)';
station_values=arrayfun(@(e)read_number(e,'station_id',NaN),logs);
batch_values=arrayfun(@(e)read_number(e,'station_track_id',read_number(e,'ground_id',NaN)),logs);
for si=1:numel(platform.stations)
    station=platform.stations(si); segments=station.segments;
    [~,order]=sort([segments.arrival_start]); batches=unique([segments(order).batch_id],'stable');
    palette=lines(7); base=1+mod(station.id-1,7);
    palette=palette([base,setdiff(1:7,base,'stable')],:);
    for bi=1:numel(batches)
        g=ground_template; g.station_id=station.id; g.batch_id=batches(bi);
        if bi<=7, g.color=palette(bi,:); else, g.color=hsv2rgb([mod(.58+(bi-8)*.61803398875,1),.65,.78]); end
        full_indices=find(station_values==station.id & batch_values==g.batch_id);
        cadence=station_step(meta,station.id,logs(full_indices));
        g.full=event_track(logs,full_indices,ref,cadence);
        for ri=find([segments.batch_id]==g.batch_id)
            seg=segments(ri); ids=seg.record_indices;
            part=event_track(logs,ids,ref,cadence);
            if isempty(g.parts), g.parts=part; else, g.parts(end+1)=part; end
            g.record_indices=[g.record_indices ids];
            scene.confirmed_count=scene.confirmed_count+numel(ids);
            scene.missing_ground_count=scene.missing_ground_count+sum(~all(isfinite(part.enu),2)|~isfinite(part.times));
            if isfinite(seg.truth_id)&&seg.truth_id>0, related(end+1)=seg.truth_id; end %#ok<AGROW>
            for wi=1:numel(seg.truth_runs)
                run=seg.truth_runs(wi); if ~strcmp(run.outcome,'wrong'), continue; end
                w=wrong_template; w.station_id=station.id; w.batch_id=g.batch_id;
                w.truth_id=seg.truth_id; w.platform_truth_id=run.platform_truth_id;
                w.sample_start=run.sample_start; w.sample_end=run.sample_end;
                w.arrival_start=run.arrival_start; w.arrival_end=run.arrival_end;
                w.record_indices=run.record_indices;
                wt=event_track(logs,w.record_indices,ref,cadence);
                w.times=wt.times; w.ground_enu=wt.enu; w.platform_enu=nan(size(wt.enu));
                for j=1:numel(wt.record_indices)
                    e=logs(wt.record_indices(j)); t=wt.times(j);
                    [pos,~,effective_time]=t2ta_effective_platform_state(e);
                    eid=read_number(e,'effective_platform_id',read_number(e,'platform_id',NaN));
                    if eid==platform.id && ...
                            abs(effective_time-t)<=1e-6 && all(isfinite(pos))
                        w.platform_enu(j,:)=to_enu(pos,ref);
                    else
                        match=find(abs(track.times-t)<=1e-6);
                        if isscalar(match), w.platform_enu(j,:)=track.enu(match,:); end
                    end
                end
                scene.wrong_count=scene.wrong_count+numel(run.record_indices);
                scene.missing_endpoint_count=scene.missing_endpoint_count+ ...
                    sum(~all(isfinite(w.platform_enu),2)|~all(isfinite(w.ground_enu),2));
                wrong(end+1,1)=w; %#ok<AGROW>
            end
        end
        grounds(end+1,1)=g; %#ok<AGROW>
    end
end
scene.grounds=grounds; scene.wrong=wrong;
[scene.references,scene.reference_status]=build_references(platform,logs,station_values,batch_values,ref,meta);
truths=struct('id',{},'track',{});
for id=unique(related)
    t=snapshot_track(snapshots,'true_targets',id,ref,step);
    if ~any(all(isfinite(t.enu),2)), continue; end
    truths(end+1)=struct('id',id,'track',t); %#ok<AGROW>
end
scene.truths=truths;
scene.ownship=snapshot_track(snapshots,'ownship_pos_ecef',NaN,ref,step);
radars=struct('id',{},'enu',{});
if isfield(spatial.static,'radars')
    for k=1:numel(spatial.static.radars)
        r=spatial.static.radars(k); pos=read_position(r,'pos_ecef');
        id=read_number(r,'id',NaN);
        if ~isfinite(id)||~all(isfinite(pos)), continue; end
        radars(end+1)=struct('id',id,'enu',to_enu(pos,ref)); %#ok<AGROW>
    end
end
scene.radars=radars;
end

function [references,statuses] = build_references(platform,logs,stations,batches,ref,meta)
% BUILD_REFERENCES 为确认判决补充同站同报文的同真值数据链对照，独立于关联结果。
% 输入平台模型、原日志/站/批向量、参考LLA(deg/deg/m)和周期meta，输出对照数组
% (ENU m、时间s、原记录下标)及每站诊断。平台真值取truth_runs的采样历史标签，
% 与二维错联比较一致；未知不借最终标签/其他平台填补。采样时间误差<=1e-6s，
% 包号都有效时须相等；旧日志缺包号时须到达时间也一致，禁止跨报文借用。
% 对照不以确认/门限状态筛选，允许它被拒绝、待确认或关联到另一平台；已在
% 当前平台实际关联中的相同原记录不重复绘制。批号/真值分别分组，缺包断线；
% 多个同真值批号全部保留，不按距离挑一个。找不到记录与找到但缺坐标分开记录。
template=struct('station_id',0,'batch_id',0,'truth_id',NaN,'color',[0 .5 .34], ...
    'track',empty_track(),'record_indices',[]);
references=repmat(template,0,1);
statuses=struct('station_id',{},'query_count',{},'missing_times',{},'unknown_count',{}, ...
    'missing_time_count',{},'invalid_position_count',{},'already_shown_count',{});
for si=1:numel(platform.stations)
    station=platform.stations(si); segs=station.segments;
    actual=[segs.record_indices]; queries=[]; expected=[];
    for ri=1:numel(segs)
        for ti=1:numel(segs(ri).truth_runs)
            run=segs(ri).truth_runs(ti);
            queries=[queries run.record_indices]; %#ok<AGROW>
            expected=[expected repmat(run.platform_truth_id,size(run.record_indices))]; %#ok<AGROW>
        end
    end
    [queries,unique_at]=unique(queries,'stable'); expected=expected(unique_at);
    pool=find(stations==station.id & isfinite(batches) & batches>0 & batches==fix(batches));
    times=arrayfun(@(e)read_number(e,'sample_time',NaN),logs(pool));
    seq=arrayfun(@(e)read_number(e,'packet_sequence',NaN),logs(pool));
    arrivals=arrayfun(@(e)read_number(e,'arrival_time',read_number(e,'time',NaN)),logs(pool));
    truths=arrayfun(@(e)read_number(e,'true_id',NaN),logs(pool));
    status=struct('station_id',station.id,'query_count',numel(queries),'missing_times',[], ...
        'unknown_count',0,'missing_time_count',0,'invalid_position_count',0,'already_shown_count',0);
    selected=[];
    for qi=1:numel(queries)
        e=logs(queries(qi)); truth=expected(qi); time=read_number(e,'sample_time',NaN);
        if ~isfinite(truth)||truth<=0
            status.unknown_count=status.unknown_count+1; continue;
        end
        if ~isfinite(time), status.missing_time_count=status.missing_time_count+1; continue; end
        sequence=read_number(e,'packet_sequence',NaN);
        arrival=read_number(e,'arrival_time',read_number(e,'time',NaN));
        both_seq=isfinite(seq)&isfinite(sequence);
        same_packet=(both_seq & seq==sequence) | (~both_seq & abs(arrivals-arrival)<=1e-6);
        matches=pool(abs(times-time)<=1e-6 & truths==truth & same_packet);
        if isempty(matches)
            status.missing_times(end+1)=time; continue;
        end
        status.already_shown_count=status.already_shown_count+sum(ismember(matches,actual));
        selected=[selected;setdiff(matches(:),actual(:),'stable')]; %#ok<AGROW>
    end
    selected=unique(selected,'stable');
    if ~isempty(selected)
        batch_keys=batches(selected); truth_keys=arrayfun(@(e)read_number(e,'true_id',NaN),logs(selected));
        keys=[batch_keys(:),truth_keys(:)];
        [pairs,~,group]=unique(keys,'rows','sorted');
        for gi=1:size(pairs,1)
            item=template; item.station_id=station.id; item.batch_id=pairs(gi,1); item.truth_id=pairs(gi,2);
            ids=selected(group==gi); full=pool(batches(pool)==item.batch_id);
            step=station_step(meta,station.id,logs(full));
            item.track=event_track(logs,ids,ref,step); item.record_indices=ids(:)';
            status.invalid_position_count=status.invalid_position_count+sum(~all(isfinite(item.track.enu),2));
            references(end+1,1)=item; %#ok<AGROW>
        end
    end
    statuses(end+1)=status; %#ok<AGROW>
end
end

function track = empty_track()
% EMPTY_TRACK 创建统一空航迹结构；无输入，输出零行ENU(m)/秒/真值/原记录索引。
% break_before明确每个连续段起点，空层可供UI禁用对应开关，不产生虚构点。
track=struct('times',zeros(0,1),'enu',zeros(0,3),'truth',zeros(0,1), ...
    'break_before',false(0,1),'record_indices',zeros(0,1));
end

function track = snapshot_track(snapshots,field,id,ref,step)
% SNAPSHOT_TRACK 读取指定平台/真实目标/载机的逐快照位置，不跨缺席或坏点连接。
% 输入快照、字段、身份、参考LLA(deg/deg/m)、周期(s)，输出统一track结构。
% 平台/目标须唯一ID匹配；重复时刻全部排除，缺席插入断点，非法位置保留NaN。
% 仅为已保存的真实观测；不按附近位置猜身份，不插值填补空间日志。
track=empty_track(); source=[];
for k=1:numel(snapshots)
    snap=snapshots(k); time=read_number(snap,'time',NaN);
    if ~isfinite(time)||~isfield(snap,field), continue; end
    if strcmp(field,'ownship_pos_ecef')
        pos=read_position(snap,field);
    else
        items=snap.(field); if ~isstruct(items)||isempty(items)||~isfield(items,'id'), continue; end
        match=find([items.id]==id); if ~isscalar(match), continue; end
        pos=read_position(items(match),'pos_ecef');
    end
    track.times(end+1,1)=time;
    track.enu(end+1,:)=to_enu(pos,ref); source(end+1,1)=k; %#ok<AGROW>
end
[track.times,order]=sort(track.times); track.enu=track.enu(order,:); source=source(order);
duplicate=[false;diff(track.times)==0]|[diff(track.times)==0;false];
if isempty(track.times), duplicate=false(0,1); end
track.enu(duplicate,:)=NaN;
track.truth=nan(size(track.times)); track.record_indices=source;
if ~isempty(source)
    track.break_before=[true;diff(source)~=1|diff(track.times)>1.5*step+1e-6|diff(track.times)<=0];
end
end

function track = event_track(logs,indices,ref,step)
% EVENT_TRACK 从原始报文事件提取数据链采样位置，不借平台位置重建地面航迹。
% 输入logs、原下标、参考LLA、周期(s)，输出按采样排序的ENU(m)及原下标。
% 非法位置/时间保留断点；重复时刻只有位置、真值和包号一致才去重，否则全组
% 标为无效，避免任挑一个位置。包号缺口、真值变化及超周期处明确断开。
track=empty_track(); if isempty(indices), return; end
indices=indices(:); n=numel(indices); times=nan(n,1); pos=nan(n,3); truth=nan(n,1); seq=nan(n,1);
for k=1:n
    e=logs(indices(k)); times(k)=read_number(e,'sample_time',NaN);
    pos(k,:)=read_position(e,'ground_pos_ecef'); truth(k)=read_number(e,'true_id',NaN);
    seq(k)=read_number(e,'packet_sequence',NaN);
end
[times,order]=sort(times); pos=pos(order,:); truth=truth(order); seq=seq(order); indices=indices(order);
keep=true(n,1);
for k=2:n
    if ~isfinite(times(k))||times(k)~=times(k-1), continue; end
    same=find(times==times(k));
    if isequaln(pos(same,:),repmat(pos(same(1),:),numel(same),1)) && ...
            isequaln(truth(same),repmat(truth(same(1)),numel(same),1)) && ...
            isequaln(seq(same),repmat(seq(same(1)),numel(same),1))
        keep(same(2:end))=false;
    else
        pos(same,:)=NaN;
    end
end
track.times=times(keep); track.enu=to_enu(pos(keep,:),ref);
track.truth=truth(keep); track.record_indices=indices(keep); seq=seq(keep);
track.enu(~isfinite(track.times),:)=NaN;
changed=arrayfun(@(k)~isequaln(track.truth(k),track.truth(k-1)),(2:numel(track.times))');
track.break_before=[true;diff(track.times)>1.5*step+1e-6|diff(track.times)<=0|changed| ...
    (isfinite(seq(2:end))&isfinite(seq(1:end-1))&diff(seq)~=1)];
end

function step = station_step(meta,id,logs)
% STATION_STEP 读取站级发送周期(s)，无配置时按有效采样差中位数，空集默认1秒。
% 输入meta、站ID和该批全部事件，输出有限正数；仅用于断线，不补造报文。
step=read_number(meta,'datalink_interval_s',NaN);
if isfield(meta,'station_ids')&&isfield(meta,'station_datalink_interval_s')
    match=find(meta.station_ids==id,1);
    if ~isempty(match)&&numel(meta.station_datalink_interval_s)>=match
        step=meta.station_datalink_interval_s(match);
    end
end
if ~isfinite(step)||step<=0
    times=arrayfun(@(e)read_number(e,'sample_time',NaN),logs);
    delta=diff(unique(times(isfinite(times))));
    if isempty(delta), step=1; else, step=median(delta); end
end
end

function value = read_number(s,field,fallback)
% READ_NUMBER 读取数值/逻辑标量，无效类型/缺字段返回fallback；保留NaN未知语义。
% 输入struct、字段和默认值，输出double标量；单位由字段决定，无外部副作用。
value=fallback;
if isfield(s,field)&&(isnumeric(s.(field))||islogical(s.(field)))&&isscalar(s.(field))
    value=double(s.(field));
end
end

function pos = read_position(s,field)
% READ_POSITION 读取1×3 ECEF(m)，缺失、非法尺寸或非有限值输出全NaN，不补猜。
% 输入单struct与位置字段名，输出行向量，统一列/行存储以保证坐标变换一致。
pos=nan(1,3);
if isfield(s,field)&&isnumeric(s.(field))&&numel(s.(field))==3&&all(isfinite(s.(field)))
    pos=double(reshape(s.(field),1,3));
end
end

function enu = to_enu(ecef,ref)
% TO_ENU 向量化WGS-84 ECEF到参考点局部ENU转换，不依赖当前MATLAB搜索路径。
% 输入N×3 ECEF(m)、LLA[纬度deg,经度deg,高度m]；输出N×3 ENU(m)，空集/NaN保留。
% 使用WGS-84长半轴6378137m及扁率1/298.257223563，与仿真坐标约定一致。
lat=deg2rad(ref(1)); lon=deg2rad(ref(2)); f=1/298.257223563; e2=f*(2-f);
v=6378137/sqrt(1-e2*sin(lat)^2);
origin=[(v+ref(3))*cos(lat)*cos(lon),(v+ref(3))*cos(lat)*sin(lon),(v*(1-e2)+ref(3))*sin(lat)];
rotation=[-sin(lon),cos(lon),0;-sin(lat)*cos(lon),-sin(lat)*sin(lon),cos(lat); ...
    cos(lat)*cos(lon),cos(lat)*sin(lon),sin(lat)];
enu=(ecef-origin)*rotation';
end
