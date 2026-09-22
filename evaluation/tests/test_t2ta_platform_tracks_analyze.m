function test_t2ta_platform_tracks_analyze()
% TEST_T2TA_PLATFORM_TRACKS_ANALYZE 验证平台索引、真值分段和同站多批号合行。
% 输入/输出：无；失败抛assert。合成秒级日志覆盖生存缺口、未知/冲突真值、
% 生效/候选分离、未确认与缺包断线、8秒时延、重叠关系、空输入和惰性分页。
% 补充无关联平台的体系输出真值、来源优先级，以及盲区/重复身份/时空错位隔离。
% 错联覆盖层校验采样历史生效真值、状态切分、未知排除和缩放后图元复用。
% 仅在专用临时目录生成夹具并清理自己创建的图窗，不改项目结果或在线算法。
[logs,snapshots,meta]=fixture();
test_system_platform_truth(logs(1),meta);
test_wrong_intervals(logs(1),meta);
model=build_t2ta_platform_timeline(logs,snapshots,meta);
p1=model.platforms([model.platforms.id]==1);
assert(isequal([p1.stations.id],[1 2]),'每个平台内必须按站而非批号分组。');
assert(all(ismember([5 8 9],unique([p1.stations(1).segments.batch_id]))));
assert(numel(p1.life)==5 && isequaln([p1.life.truth_id],[11 12 11 NaN 13]));
assert(p1.life(1).start_time==2 && p1.life(1).end_time==5);
assert(p1.life(4).end_time==8 && p1.life(5).start_time==10,'缺席时刻不能连成生存条。');
assert(p1.life(end).end_time==14,'平台寿命不能按最后关联时刻截断。');
p2=model.platforms([model.platforms.id]==2);
assert(p2.life(1).start_time==4 && isscalar(p2.stations));
p7=model.platforms([model.platforms.id]==7); assert(isempty(p7.stations) && ~isempty(p7.life));
gr1=p1.stations(1).segments;
b5=gr1([gr1.batch_id]==5);
assert(numel(b5)==2 && b5(1).sample_start==2 && b5(1).sample_end==3 && b5(2).sample_start==5);
assert(all([gr1.arrival_start]-[gr1.sample_start]==8),'两种时间不能混写。');
b8=gr1([gr1.batch_id]==8);
assert(numel(b8)==4 && b8(1).count==2 && b8(1).sample_end==b8(2).sample_start && b8(2).truth_id==12, ...
    '真值变化和包序号缺口应分别断段。');
% 同刻快照真值优先，候选平台不能冒充最终生效平台。
assert(p1.life(1).truth_id==11);
assert(~any([model.platforms.id]==99 & arrayfun(@(x)~isempty(x.stations),model.platforms)'));
old=rmfield(logs,{'effective_platform_id','effective_platform_true_id','effective_association_confirmed'});
legacy=build_t2ta_platform_timeline(old,snapshots,meta);
assert(legacy.confirmed_count==sum([old.association_confirmed]));
% 旧快照无真值，只允许同刻平台探针；不同站不同真值冲突必须未知。
without=snapshots;
for k=1:numel(without), without(k).platform_tracks=rmfield(without(k).platform_tracks,'target_id_true'); end
q=logs(1); q.sample_time=3; q.platform_state_time=3; q.arrival_time=11;
q.platform_true_id=11; q.effective_platform_true_id=11;
r=q; r.station_id=2; r.platform_true_id=12; r.effective_platform_true_id=12;
unknown=build_t2ta_platform_timeline([q r],without,meta);
up=unknown.platforms([unknown.platforms.id]==1);
assert(all(isnan([up.life.truth_id])),'未知首尾和同刻冲突不得靠前后标签填补。');
known=build_t2ta_platform_timeline(q,without,meta);
kp=known.platforms([known.platforms.id]==1);
assert(isnan(kp.life(1).truth_id) && kp.life(2).truth_id==11 && isnan(kp.life(end).truth_id));
q.effective_association_confirmed=false;
unconfirmed=build_t2ta_platform_timeline(q,without,meta); assert(unconfirmed.confirmed_count==0);
missing=rmfield(logs,'sample_time');
missing_model=build_t2ta_platform_timeline(missing,snapshots,meta);
assert(missing_model.missing_sample_count==numel(logs));
assert(isempty(build_t2ta_platform_timeline(struct([]),struct([]),struct()).platforms));
work=tempname; mkdir(work); previous=findall(groot,'Type','figure');
cleanup=onCleanup(@()cleanup_fixture(work,previous));
t2tf_micro_logs=logs; t2tf_micro_log_meta=meta;
t2tf_3d_spatial_log=struct('snapshots',snapshots);
save(fullfile(work,'t2tf_micro_log.mat'),'t2tf_micro_logs','t2tf_micro_log_meta');
save(fullfile(work,'t2tf_3d_spatial_log.mat'),'t2tf_3d_spatial_log');
fig=T2TA_platform_tracks_analyze(work,struct('visible','off')); drawnow;
assert(isscalar(findall(fig,'Type','axes')),'首次仅绘制一页。');
assert(strcmp(findall(fig,'Tag','PT3DOpen').Enable,'on'));
assert(strcmp(findall(fig,'Tag','PTPlatformSelector').Value,'P1'));
assert(getappdata(fig,'PT3DSceneBuildCount')==0,'主窗口启动不得预建三维场景。');
ax=findall(fig,'Tag','PTAxes1'); names=ax.YTickLabel;
assert(sum(strcmp(names,'    GR1'))==2,'P1和P2各一个GR1行，P1的三批号不能拆为三行。');
handles=findall(ax,'Tag','PTSegment');
associations=handles(arrayfun(@(h)strcmp(h.UserData.kind,'association'),handles));
chosen=associations(arrayfun(@(h)h.UserData.platform_id==1 && h.UserData.station_id==1 && ...
    h.UserData.segment.batch_id==8 && h.UserData.segment.count==2,associations));
assert(isscalar(chosen) && min(chosen.XData)==14 && max(chosen.XData)==16);
bands=findall(ax,'Tag','PTWrongBand');
band=bands(arrayfun(@(h)h.UserData.platform_id==1 && h.UserData.station_id==1 && ...
    h.UserData.batch_id==8 && h.UserData.segment.sample_start==6,bands));
assert(isscalar(band) && min(band.XData)==14 && max(band.XData)==15, ...
    '只给父关联段的实际错联子区间加背景，不能覆盖其后的正确区间。');
assert(find(ax.Children==chosen)<find(ax.Children==band),'航迹线必须位于背景上方。');
band.ButtonDownFcn(band,[]); tip=findall(fig,'Tag','PTTooltip');
assert(contains(tip.Text,'确认错联') && contains(tip.Text,'T13') && contains(tip.Text,'T12'));
other=associations(arrayfun(@(h)h.UserData.platform_id==1 && h.UserData.station_id==1 && ...
    h.UserData.segment.batch_id==9,associations));
assert(abs(mean(other(1).YData)-mean(chosen.YData))>0.05,'同站同时重叠关系不能覆盖。');
chosen.ButtonDownFcn(chosen,[]); tip=findall(fig,'Tag','PTTooltip');
assert(strcmp(tip.Visible,'on') && contains(tip.Text,'批号8') && contains(tip.Text,'采样时间'));
selector=findall(fig,'Tag','PTTimeBasis'); selector.Value='sample'; selector.ValueChangedFcn(selector,[]); drawnow;
handles=findall(ax,'Tag','PTSegment');
chosen=handles(arrayfun(@(h)strcmp(h.UserData.kind,'association') && h.UserData.platform_id==1 && ...
    h.UserData.station_id==1 && h.UserData.segment.batch_id==8 && h.UserData.segment.count==2,handles));
assert(min(chosen.XData)==6 && max(chosen.XData)==8,'切换口径后关联条应准确移动8秒。');
bands=findall(ax,'Tag','PTWrongBand');
band=bands(arrayfun(@(h)h.UserData.platform_id==1 && h.UserData.station_id==1 && ...
    h.UserData.batch_id==8 && h.UserData.segment.sample_start==6,bands));
assert(min(band.XData)==6 && max(band.XData)==7,'错联背景必须与子条一起切换到采样时间。');
object_count=numel(ax.Children);
labels=findall(ax,'Tag','PTSegmentLabel'); hidden_before=sum(strcmp({labels.Visible},'off'));
ax.XLim=[5.5 7.5]; drawnow;
assert(any(strcmp({labels.Visible},'on')) && hidden_before>0,'短段放大后应恢复标签。');
assert(numel(ax.Children)==object_count,'缩放只能更新错联纹理，不应不断增加图元。');
hatches=findall(ax,'Tag','PTWrongHatch');
hatch=hatches(arrayfun(@(h)h.UserData.platform_id==1 && h.UserData.station_id==1 && ...
    h.UserData.batch_id==8 && h.UserData.segment.sample_start==6,hatches));
x=reshape(hatch.XData,3,[]); y=reshape(hatch.YData,3,[]);
assert(all(x(1,:)>=6-1e-9) && all(x(2,:)<=7+1e-9),'斜线必须裁剪在错联框内。');
dx=diff(x(1:2,:),1,1)/diff(ax.XLim)*ax.InnerPosition(3);
dy=abs(diff(y(1:2,:),1,1))/diff(ax.YLim)*ax.InnerPosition(4);
assert(~isempty(dx) && max(abs(dx-dy))<1e-6,'缩放后应保持屏幕45度斜纹。');
reset=findall(fig,'Tag','PTReset'); reset.ButtonPushedFcn(reset,[]); assert(isequal(ax.XLim,model.time_limits));
tabs=findall(fig,'Tag','PTPages'); children=tabs.Children;
page2=children(arrayfun(@(h)isequal(h.UserData,2),children));
tabs.SelectedTab=page2; tabs.SelectionChangedFcn(tabs,[]); drawnow;
assert(strcmp(findall(fig,'Tag','PTPlatformSelector').Value,'P4'),'切页默认选择该页第一条平台。');
assert(numel(findall(fig,'Type','axes'))==2,'进入第二页才创建第二个坐标轴。');
pause(0.3); drawnow;
labels=findall(findall(fig,'Tag','PTAxes2'),'Tag','PTSegmentLabel');
assert(any(strcmp({labels.Visible},'on')),'新页面排版结束后长状态段必须显示真值标签。');
owned_timer=getappdata(fig,'PTLabelTimer');
delete(fig);
assert(~isvalid(owned_timer),'关闭窗口必须释放专属计时器。');
t2tf_micro_logs=struct([]); t2tf_3d_spatial_log.snapshots=struct([]);
save(fullfile(work,'t2tf_micro_log.mat'),'t2tf_micro_logs','t2tf_micro_log_meta');
save(fullfile(work,'t2tf_3d_spatial_log.mat'),'t2tf_3d_spatial_log');
empty_fig=T2TA_platform_tracks_analyze(work,struct('visible','off'));
assert(isgraphics(empty_fig)); delete(empty_fig);
fprintf('PASS: platform timeline model and UI regression\n');
end

function test_wrong_intervals(event,meta)
% TEST_WRONG_INTERVALS 验证确认错联区间按采样历史生效真值准确切分。
% 输入规范事件模板/周期meta，单位s；无输出，失败抛assert。覆盖正确/错误/未知
% 交替、候选与生效平台不同、未确认/缺包断点、零时长错误和缺采样时间。
% 快照含采样与到达时刻不同标签，禁止用当前主条真值或候选真值替代生效真值。
times=[1:9 11 12]; truths=[11 12 NaN 11 12 12 12 12 12 12 12];
events=repmat(event,numel(times),1);
for k=1:numel(times)
    events(k).station_id=1; events(k).station_track_id=5;
    events(k).sample_time=times(k); events(k).platform_state_time=times(k);
    events(k).arrival_time=times(k)+8; events(k).packet_sequence=times(k);
    events(k).platform_id=1; events(k).effective_platform_id=1;
    events(k).true_id=11; events(k).platform_true_id=truths(k);
    events(k).effective_platform_true_id=truths(k);
    events(k).effective_association_confirmed=times(k)~=8;
end
events(end-1).platform_id=99; events(end-1).platform_true_id=11;
events(end).sample_time=NaN;
snapshots=repmat(struct('time',0,'platform_tracks',struct('id',1,'target_id_true',11)),20,1);
for k=1:20
    snapshots(k).time=k;
    match=find(times==k,1);
    if ~isempty(match), snapshots(k).platform_tracks.target_id_true=truths(match); end
end
model=build_t2ta_platform_timeline(events,snapshots,meta);
platform=model.platforms([model.platforms.id]==1); segments=platform.stations(1).segments;
assert(numel(segments)==4,'未确认、缺包和缺采样时间不能连成假连续关系。');
parts=segments(1).truth_runs;
assert(isequal({parts.outcome},{'correct','wrong','unknown','correct','wrong'}));
assert(isequal([parts.sample_start],[1 2 3 4 5]) && isequal([parts.sample_end],[2 3 4 5 7]));
assert(isequal([parts.arrival_start]-[parts.sample_start],8*ones(1,5)));
assert(sum([parts.count])==segments(1).count);
assert(strcmp(segments(2).truth_runs.outcome,'wrong') && ...
    segments(2).truth_runs.sample_start==9 && segments(2).truth_runs.sample_end==9, ...
    '孤立错误不能扩展至下一包或仿真结束。');
assert(strcmp(segments(3).truth_runs.outcome,'wrong') && segments(3).truth_runs.platform_truth_id==12, ...
    '必须比较实际生效平台真值，不能用另一个单帧候选的正确真值。');
assert(strcmp(segments(4).truth_runs.outcome,'unknown'),'缺采样时间不能判定同刻错联。');
end

function test_system_platform_truth(event,meta)
% TEST_SYSTEM_PLATFORM_TRUTH 验证无关联平台也能读取独立保存的真值历史。
% 输入一个事件模板和周期meta，时间s、ECEF位置m；无返回，失败抛assert。
% 合成P16真值切换和P18稳定真值，校验高优先级未知保留、旧日志回退、错误副本
% 隔离，以及补充真值不改变关联子条或填补平台缺席；不调用仿真、不读写文件。
snaps=repmat(struct('time',0,'platform_tracks',struct([]),'system_tracks',struct([])),3,1);
for k=1:3
    pt=struct('id',{16,18},'pos_ecef',{[6371000 16 10],[6371000 18 10]});
    truth=1; if k==2, truth=2; end
    st=struct('id',{16,18,20001},'pos_ecef',{pt(1).pos_ecef,pt(2).pos_ecef,[6371000 99 10]}, ...
        'time',{k-1,k-1,k-1},'is_blind_output',{false,false,true},'target_id_true',{truth,4,99});
    snaps(k)=struct('time',k-1,'platform_tracks',pt,'system_tracks',st);
end
independent=build_t2ta_platform_timeline(struct([]),snaps,meta);
assert(isequal([independent.platforms.id],[16 18]),'盲区输出不能新增平台条目。');
p16=independent.platforms(1); p18=independent.platforms(2);
assert(isequal([p16.life.truth_id],[1 2 1]) && p16.life(1).start_time==0 && p16.life(end).end_time==2, ...
    '无关联事件的平台也应从独立记录恢复首尾和真值切换。');
assert(isscalar(p18.life) && p18.life.truth_id==4 && p18.snapshot_count==3);
assert(isempty(p16.stations) && isempty(p18.stations) && independent.confirmed_count==0);

% 将较低优先级微观证据设为不同真值，确认标签补全不改变原关联数据。
event.platform_id=16; event.effective_platform_id=16;
event.platform_true_id=99; event.effective_platform_true_id=99;
event.true_id=99; event.sample_time=1; event.platform_state_time=1; event.arrival_time=9;
before=build_t2ta_platform_timeline(event,rmfield(snaps,'system_tracks'),meta);
after=build_t2ta_platform_timeline(event,snaps,meta);
assert(isequal([after.platforms(1).life.truth_id],[1 2 1]));
assert(isequaln(before.platforms(1).stations,after.platforms(1).stations) && ...
    before.event_count==after.event_count && before.confirmed_count==after.confirmed_count);
explicit=snaps(2); explicit.platform_tracks(1).target_id_true=7;
explicit.platform_tracks(2).target_id_true=4;
result=build_t2ta_platform_timeline(event,explicit,meta);
assert(result.platforms(1).life.truth_id==7,'平台本身标签应优先于体系副本。');
explicit.platform_tracks(1).target_id_true=0;
result=build_t2ta_platform_timeline(event,explicit,meta);
assert(isnan(result.platforms(1).life.truth_id),'直接记录的显式未知不得用其他标签覆盖。');
explicit=snaps(2); explicit.system_tracks(1).target_id_true=0;
result=build_t2ta_platform_timeline(event,explicit,meta);
assert(isnan(result.platforms(1).life.truth_id),'体系副本显式未知不得由微观已知值覆盖。');

invalid_cases={'blind','time','position','duplicate_system','duplicate_platform', ...
    'missing_time','missing_flag','missing_position','missing_truth'};
for k=1:numel(invalid_cases)
    bad=snaps(2);
    switch invalid_cases{k}
        case 'blind', bad.system_tracks(1).is_blind_output=true;
        case 'time', bad.system_tracks(1).time=0;
        case 'position', bad.system_tracks(1).pos_ecef(1)=6371001;
        case 'duplicate_system', bad.system_tracks(end+1)=bad.system_tracks(1);
        case 'duplicate_platform', bad.platform_tracks(end+1)=bad.platform_tracks(1);
        case 'missing_time', bad.system_tracks=rmfield(bad.system_tracks,'time');
        case 'missing_flag', bad.system_tracks=rmfield(bad.system_tracks,'is_blind_output');
        case 'missing_position', bad.system_tracks=rmfield(bad.system_tracks,'pos_ecef');
        case 'missing_truth', bad.system_tracks=rmfield(bad.system_tracks,'target_id_true');
    end
    rejected=build_t2ta_platform_timeline(struct([]),bad,meta);
    assert(isnan(rejected.platforms(1).life.truth_id), ...
        '无效体系副本不能提供主条真值：%s',invalid_cases{k});
    fallback=build_t2ta_platform_timeline(event,bad,meta);
    assert(fallback.platforms(1).life.truth_id==99, ...
        '无法验证体系副本时应继续兼容同刻微观证据：%s',invalid_cases{k});
end
gap=snaps; gap(2).platform_tracks=gap(2).platform_tracks(2);
result=build_t2ta_platform_timeline(struct([]),gap,meta);
assert(numel(result.platforms(1).life)==2 && ...
    result.platforms(1).life(1).end_time==0 && result.platforms(1).life(2).start_time==2, ...
    '体系输出真值副本不能跨越平台存在性缺口补生存时间。');
end

function [logs,snapshots,meta] = fixture()
% FIXTURE 创建多平台、多批号、8秒延迟的确定性日志，不运行仿真、不使用随机数。
% 无输入；输出秒级微观日志、0～14秒空间快照与1秒周期meta。P1在9秒缺席；
% 批8在6秒有一个确认错联事件，7秒恢复正确，供覆盖层及时间口径回归使用。
snapshots=repmat(struct('time',0,'platform_tracks',struct([])),15,1);
for t=0:14
    tracks=struct('id',{},'target_id_true',{});
    if t>=2 && t~=9
        truth=11; if t>=5 && t<=6, truth=12; elseif t==8, truth=NaN; elseif t>=10, truth=13; end
        tracks(end+1)=struct('id',1,'target_id_true',truth); %#ok<AGROW>
    end
    if t>=4
        for p=2:7, tracks(end+1)=struct('id',p,'target_id_true',20+p); end %#ok<AGROW>
    end
    snapshots(t+1)=struct('time',t,'platform_tracks',tracks);
end
% station,batch,sample,true,effectiveP,confirmed,sequence,candidateP,candidateT
rows=[1 5 2 11 1 1 2 1 11;1 5 3 11 1 1 3 1 11;1 5 4 11 1 0 4 1 11; ...
    1 5 5 12 1 1 5 99 99;1 5 6 12 2 1 6 2 22; ...
    1 8 6 13 1 1 6 1 12;1 8 7 13 1 1 7 1 11;1 8 8 12 1 1 8 1 NaN; ...
    1 8 11 13 1 1 11 1 13;1 8 12 13 1 1 14 1 13; ...
    1 9 6 11 1 1 6 1 12;1 9 7 11 1 1 7 1 11; ...
    2 5 2 11 1 1 2 1 11;2 5 3 11 1 1 3 1 11];
template=struct('station_id',0,'station_track_id',0,'sample_time',0,'arrival_time',0, ...
    'true_id',0,'effective_platform_id',0,'effective_platform_true_id',0, ...
    'effective_association_confirmed',false,'association_confirmed',false, ...
    'packet_sequence',0,'platform_id',0,'platform_true_id',0,'platform_state_time',0);
logs=repmat(template,size(rows,1),1);
for k=1:size(rows,1)
    r=rows(k,:); e=template; e.station_id=r(1); e.station_track_id=r(2);
    e.sample_time=r(3); e.arrival_time=r(3)+8; e.true_id=r(4); e.effective_platform_id=r(5);
    e.effective_platform_true_id=r(4); e.effective_association_confirmed=logical(r(6));
    e.association_confirmed=logical(r(6)); e.packet_sequence=r(7); e.platform_id=r(8);
    e.platform_true_id=r(9); e.platform_state_time=r(3); logs(k)=e;
end
logs(6).effective_platform_true_id=12;
meta=struct('datalink_interval_s',1,'result_save_interval_s',1);
end

function cleanup_fixture(work,previous)
% CLEANUP_FIXTURE 删除本测试创建的图窗和专用临时目录；输入路径与原图窗集合。
% 无输出，不操作用户原有图窗或项目文件；异常退出时同样由onCleanup调用。
current=findall(groot,'Type','figure');
for h=current', if ~any(h==previous), delete(h); end, end
if isfolder(work)
    [~,resolved]=fileattrib(work); [~,temp_root]=fileattrib(tempdir);
    assert(startsWith(resolved.Name,[strip(temp_root.Name,'right',filesep) filesep], ...
        'IgnoreCase',true),'仅允许清理系统临时目录内的专用测试文件夹。');
    rmdir(resolved.Name,'s');
end
end
