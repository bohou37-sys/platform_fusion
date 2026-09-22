function test_t2ta_platform_reference_tracks()
% TEST_T2TA_PLATFORM_REFERENCE_TRACKS 验证同站同采样报文的应关联对照及其独立显示。
% 无输入/输出；确定性ECEF(m)/时间(s)夹具不启动仿真、不写正式文件。
% 覆盖真值切换/未知、对照被拒绝或关联其他平台、同真值多批、跨站/跨包排除、
% 实际关联去重、缺记录/缺坐标区别、数据链默认隐藏、手动图层筛选及取景；
% 通过正式总览按钮打开三维，不绕过窗口默认初始化。
% 失败时assert报错；onCleanup只清理本测试自建窗口和临时文件，不修改仿真结果。
[logs,spatial,meta]=reference_fixture();
model=build_t2ta_platform_timeline(logs,spatial.snapshots,meta);
platform=model.platforms([model.platforms.id]==7);
scene=build_t2ta_platform_3d_scene(platform,logs,spatial,meta);
assert(scene.confirmed_count==9 && scene.wrong_count==7,'对照不能计入实际确认/错联统计。');
r=scene.references;
assert(isequal([[r.station_id]' [r.batch_id]' [r.truth_id]'],[2 10 11;2 10 12;2 14 12]));
assert(isequal(r(1).track.times',[1 2]),'已正确关联3s、未确认4s均不能作为新增对照。');
assert(isequal(r(2).track.times',[5 6 10]),'平台切换T12后不能继续拿旧T11或跨包目标作对照。');
assert(isequal(r(3).track.times',5),'同真值多个批号全部保留，不按距离挑选。');
assert(all(isnan(r(2).track.enu(2,:))) && r(2).track.break_before(3));
assert(isempty(intersect([r.record_indices],[scene.grounds.record_indices])),'实际关联原记录不重复绘制。');
status=scene.reference_status;
assert(isequal(status.missing_times,[7 9]) && status.unknown_count==1 && status.invalid_position_count==1);
% 查询采样时间缺失时不借到达时间，显式未知不被主条的已知真值覆盖。
no_time=logs; no_time(1).sample_time=NaN;
nm=build_t2ta_platform_timeline(no_time,spatial.snapshots,meta);
ns=build_t2ta_platform_3d_scene(nm.platforms([nm.platforms.id]==7),no_time,spatial,meta);
assert(ns.reference_status.missing_time_count==1 && ~any(ns.references(1).track.times==1));
% 缺包号的旧日志以采样+到达时间限定报文；到达不同的同真值记录不可混入。
assert(~any([r.batch_id]==15) && all([r.station_id]==2));
row_scene=build_t2ta_platform_3d_scene(platform,logs',spatial,meta);
assert(isequaln(row_scene,scene),'日志行/列存储不能改变对照筛选。');
previous=findall(groot,'Type','figure'); folder=tempname; mkdir(folder);
cleanup=onCleanup(@()cleanup_fixture(folder,previous));
% 在原始日志中构造整条对照缺坐标，覆盖正常加载、构建和展示全路径。
bad_logs=logs;
for k=r(1).record_indices, bad_logs(k).ground_pos_ecef=[NaN NaN NaN]; end
[empty_parent,empty_fig]=open_fixture_viewer(folder,bad_logs,spatial,meta);
empty_refs=getappdata(empty_fig,'PT3DReferenceBoxes'); assert(strcmp(empty_refs(1).Enable,'off') && ~empty_refs(1).Value);
empty_root=findall(empty_fig,'Tag','PT3DGroundRoot'); empty_root.Value=true; empty_root.ValueChangedFcn(empty_root,[]);
assert(~empty_refs(1).Value,'无坐标对照不可被父项重新勾选。');
delete(empty_fig); delete(empty_parent);
[parent,f]=open_fixture_viewer(folder,logs,spatial,meta); %#ok<ASGLU>
% 主题初始化可改变lines配色；原记录与空间数据必须仍完全相同。
actual_scene=getappdata(f,'PT3DScene'); expected_scene=scene;
actual_scene.grounds=rmfield(actual_scene.grounds,'color');
expected_scene.grounds=rmfield(expected_scene.grounds,'color');
assert(isequaln(actual_scene,expected_scene));
drawnow; ax=findall(f,'Tag','PT3DAxes'); before=numel(ax.Children);
refs=getappdata(f,'PT3DReferenceBoxes'); actual=getappdata(f,'PT3DGroundBoxes');
assert(numel(refs)==3 && ~any([refs.Value]) && ~any([actual.Value]));
lines=findall(ax,'Tag','PT3DReference'); assert(all(strcmp({lines.Visible},'off')));
root=findall(f,'Tag','PT3DGroundRoot'); assert(~root.Value);
root.Value=true; root.ValueChangedFcn(root,[]);
assert(all([refs.Value]) && all(strcmp({lines.Visible},'on')));
assert(all(strcmp({lines.LineStyle},'-')) && all(strcmp({lines.Marker},'diamond')));
for k=1:numel(actual), actual(k).Value=false; actual(k).ValueChangedFcn(actual(k),[]); end
assert(all(strcmp({lines.Visible},'on')),'隐藏实际关联不能连带隐藏应关联对照。');
station=findall(f,'Tag','PT3DStation'); assert(station.Value);
root=findall(f,'Tag','PT3DGroundRoot'); root.Value=false; root.ValueChangedFcn(root,[]);
assert(all(strcmp({lines.Visible},'off')) && ~any([refs.Value]));
refs(1).Value=true; refs(1).ValueChangedFcn(refs(1),[]);
assert(root.Value && station.Value && ~any([actual.Value]));
assert(sum(strcmp({lines.Visible},'on'))==1);
station.Value=true; station.ValueChangedFcn(station,[]);
assert(all([refs.Value]) && all([actual.Value]) && numel(ax.Children)==before);
notice=findall(f,'Tag','PT3DReferenceStatus'); assert(contains(notice.Text,'2次同报文'));
focus=findall(f,'Tag','PT3DFocus'); focus.ButtonPushedFcn(focus,[]);
point=r(3).track.enu(1,:); assert(point(1)>=ax.XLim(1)&&point(1)<=ax.XLim(2));
fprintf('PASS: same-packet truth counterpart, missing evidence and independent reference layers\n');
end

function [logs,spatial,meta] = reference_fixture()
% REFERENCE_FIXTURE 构造P7由T11切至T12、8秒延迟、多批号对照与一个真值未知点。
% 无输入，输出日志/空间/meta；参考点赤道，位置m，10次报文按原数据独立记录。
% 3s正确关联、4s未确认；6s对照坏点、7s对照在另一包、9s缺对照、8s真值未知。
snaps=repmat(struct('time',0,'platform_tracks',struct([]),'true_targets',struct([])),11,1);
for t=1:11
    truth=11+(t>=5); if t==8, truth=NaN; end
    ps=struct('id',7,'pos_ecef',[6379137 t*100 t*200],'target_id_true',truth);
    snaps(t)=struct('time',t,'platform_tracks',ps,'true_targets',struct([]));
end
spatial=struct('static',struct('ref_lla',[0 0 0]),'snapshots',snaps);
logs=repmat(reference_event(2,13,1,14,7,11,true),0,1);
for t=1:10
    truth=11+(t>=5); if t==8, truth=NaN; end
    e=reference_event(2,13,t,14,7,truth,~ismember(t,[3 4]));
    if t==5, e.platform_id=99; e.platform_true_id=14; end
    logs(end+1,1)=e; %#ok<AGROW>
end
for t=1:11
    if t==9, continue; end
    truth=11+(t>=5);
    e=reference_event(2,10,t,truth,99,truth,false);
    if t==3, e.effective_platform_id=7; e.platform_id=7; e.effective_association_confirmed=true; end
    if t==6, e.ground_pos_ecef=[NaN NaN NaN]; end
    if t==7, e.packet_sequence=99; end
    if t==10, e.packet_sequence=NaN; end
    logs(end+1,1)=e; %#ok<AGROW>
end
logs(end+1,1)=reference_event(1,10,1,11,99,11,true); % 跨站不可借用。
logs(end+1,1)=reference_event(2,12,5,11,99,11,true); % 平台切换后旧真值排除。
logs(end+1,1)=reference_event(2,14,5,12,99,12,true); % 同真值多批且关联其他平台仍作对照。
e=reference_event(2,15,10,12,99,12,true); e.packet_sequence=NaN; e.arrival_time=19;
logs(end+1,1)=e;
meta=struct('datalink_interval_s',1,'result_save_interval_s',1);
end

function e = reference_event(station,batch,time,truth,pid,ptruth,confirmed)
% REFERENCE_EVENT 创建完整的单条采样事件，输入站/批/T/P编号及秒时间/确认标志。
% 输出原日志struct，ECEF m；统一8s传输延迟，位置按批号区分，不产生随机量。
e=struct('station_id',station,'station_track_id',batch,'sample_time',time,'arrival_time',time+8, ...
    'packet_sequence',time,'true_id',truth,'effective_platform_id',pid,'effective_platform_true_id',ptruth, ...
    'effective_association_confirmed',confirmed,'platform_id',pid,'platform_true_id',ptruth, ...
    'platform_state_time',time,'ground_pos_ecef',[6379137+batch time*100+batch*20 time*200], ...
    'platform_assoc_pos_ecef',[6379137 time*100 time*200]);
end

function [parent,fig] = open_fixture_viewer(folder,logs,spatial,meta)
% OPEN_FIXTURE_VIEWER 将确定性夹具写入测试临时目录，再通过总览按钮打开P7三维。
% 输入临时目录及日志/空间/meta结构；时间s、ECEF位置m，输出父/子窗口句柄。
% 两窗口均不可见；每次重建父窗口避免前一夹具缓存。缺文件/平台或构建异常向外抛出。
% 仅测试使用，调用方负责onCleanup；不绕过正式读取和按钮流程，不写项目results。
t2tf_micro_logs=logs; t2tf_micro_log_meta=meta; t2tf_3d_spatial_log=spatial;
save(fullfile(folder,'t2tf_micro_log.mat'),'t2tf_micro_logs','t2tf_micro_log_meta');
save(fullfile(folder,'t2tf_3d_spatial_log.mat'),'t2tf_3d_spatial_log');
parent=T2TA_platform_tracks_analyze(folder,struct('visible','off')); drawnow;
selector=findall(parent,'Tag','PTPlatformSelector'); selector.Value='P7';
button=findall(parent,'Tag','PT3DOpen'); button.ButtonPushedFcn(button,[]);
fig=getappdata(parent,'PTLast3DViewer');
end

function cleanup_fixture(folder,previous)
% CLEANUP_FIXTURE 清理本测试窗口/计时器和临时MAT文件，失败时由onCleanup保证执行。
% 输入临时目录及测试前窗口集合，无输出、无物理单位；已删除对象安全跳过。
% 先验证目录位于系统tempdir再递归清理；验证失败报错，不删除用户窗口和项目文件。
current=findall(groot,'Type','figure');
for f=current', if ~any(f==previous), delete(f); end, end
if isfolder(folder)
    [~,resolved]=fileattrib(folder); [~,temp_root]=fileattrib(tempdir);
    assert(startsWith(resolved.Name,[strip(temp_root.Name,'right',filesep) filesep],'IgnoreCase',true));
    rmdir(resolved.Name,'s');
end
end
