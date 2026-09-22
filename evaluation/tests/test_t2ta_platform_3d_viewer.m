function test_t2ta_platform_3d_viewer()
% TEST_T2TA_PLATFORM_3D_VIEWER 验证按平台归属、采样对齐、层级开关及按需三维缓存。
% 无输入/输出；确定性夹具使用ENU对应ECEF(m)、8秒延迟，不运行仿真。
% 覆盖同真值不同平台、同号不同站、候选/生效分离、缺席/未确认断线、错联两端、
% 独立窗口、空关联、默认分段/全部真实航迹、重复真值逐段起点、引线显隐及
% 计时器释放；统一通过正式总览按钮验证局部三维实现。
% 失败时assert报错；onCleanup只清理本测试临时文件和图窗，不修改仿真结果。
[logs,spatial,meta]=fixture();
model=build_t2ta_platform_timeline(logs,spatial.snapshots,meta);
p1=model.platforms([model.platforms.id]==1);
scene=build_t2ta_platform_3d_scene(p1,logs,spatial,meta);
assert(scene.platform_id==1 && numel(scene.grounds)==2);
assert(scene.confirmed_count==6 && scene.wrong_count==2);
assert(isequal([scene.grounds.station_id],[1 2]) && isequal([scene.grounds.batch_id],[5 5]));
assert(isequal(scene.grounds(1).record_indices,[1 2 5 6]),'不得纳入未确认或其他平台的同真值事件。');
assert(numel(scene.grounds(1).parts)==2 && numel(scene.grounds(1).full.times)==6);
assert(~any(scene.platform.times==4) && scene.platform.break_before(scene.platform.times==5));
assert(isequal(scene.platform.truth',[11 11 11 12 12 11 11]));
wrong=scene.wrong(1);
assert(isequal(wrong.times',[5 6]) && wrong.arrival_start==13 && wrong.arrival_end==14);
assert(max(abs(wrong.platform_enu(1,:)-[501 1001 1001]))<1e-6,'候选P99不可冒充生效P1，须读采样5s快照。');
assert(all(isfinite(wrong.platform_enu),'all'));
assert(isequal([scene.truths.id],[11 12 13]));
% 缺同刻端点时不能使用下一帧/到达时刻或错误候选填补。
broken=spatial; broken.snapshots(6).platform_tracks=broken.snapshots(6).platform_tracks(2:end);
missing=build_t2ta_platform_3d_scene(p1,logs,broken,meta);
assert(all(isnan(missing.wrong(1).platform_enu(1,:))) && missing.missing_endpoint_count==1);
unknown=logs; unknown(5).effective_platform_true_id=NaN;
um=build_t2ta_platform_timeline(unknown,spatial.snapshots,meta);
us=build_t2ta_platform_3d_scene(um.platforms(1),unknown,spatial,meta);
assert(us.wrong_count==1,'未知真值不得生成错联关系。');
previous=findall(groot,'Type','figure'); folder=tempname; mkdir(folder);
cleanup=onCleanup(@()cleanup_fixture(folder,previous));
t2tf_micro_logs=logs; t2tf_micro_log_meta=meta; t2tf_3d_spatial_log=spatial;
save(fullfile(folder,'t2tf_micro_log.mat'),'t2tf_micro_logs','t2tf_micro_log_meta');
save(fullfile(folder,'t2tf_3d_spatial_log.mat'),'t2tf_3d_spatial_log');
parent=T2TA_platform_tracks_analyze(folder,struct('visible','off')); drawnow;
selector=findall(parent,'Tag','PTPlatformSelector'); button=findall(parent,'Tag','PT3DOpen');
assert(strcmp(selector.Value,'P1') && getappdata(parent,'PT3DSceneBuildCount')==0);
button.ButtonPushedFcn(button,[]); f=getappdata(parent,'PTLast3DViewer');
actual_scene=getappdata(f,'PT3DScene');
% 首次UI初始化可能切换MATLAB主题的lines配色；数据归属比较排除纯显示RGB。
expected_scene=scene;
actual_scene.grounds=rmfield(actual_scene.grounds,'color');
expected_scene.grounds=rmfield(expected_scene.grounds,'color');
assert(isequaln(actual_scene,expected_scene));
drawnow; pause(.35);
ax=findall(f,'Tag','PT3DAxes'); timer=getappdata(ax,'T2TA3DLabelTimer');
assert(strcmp(findall(ax,'Tag','PT3DPlatform').Visible,'off'));
mode=findall(f,'Tag','PT3DTruthMode'); assert(mode.Value);
assert(findall(f,'Tag','PT3DPlatformRoot').Value && findall(f,'Tag','PT3DPlatformToggle').Value);
parts=findall(ax,'Tag','PT3DPlatformTruth'); assert(all(strcmp({parts.Visible},'on')));
truth=findall(ax,'Tag','PT3DTruth'); assert(all(strcmp({truth.Visible},'on')));
truth_boxes=findall(f,'Tag','PT3DTruthToggle'); assert(all([truth_boxes.Value]));
assert(findall(f,'Tag','PT3DTruthRoot').Value);
% T11→T12→T11必须保留三个起点，标签仅含T编号；引线端点锚定原平台样本。
labels=findall(ax,'Tag','PT3DPlatformTruthStartLabel'); assert(numel(labels)==3);
anchors=cell2mat(arrayfun(@(h)getappdata(h,'T2TA3DStartAnchorENU'),labels,'UniformOutput',false));
[~,order]=sort(anchors(:,1)); labels=labels(order); anchors=anchors(order,:);
assert(isequal({labels.String},{'T11','T12','T11'}));
assert(max(abs(anchors-scene.platform.enu([1 4 6],:)),[],'all')<1e-6);
for k=1:numel(labels)
    lead=getappdata(labels(k),'T2TA3DStartLeaderHandle');
    assert(strcmp(lead.Visible,'on') && strcmp(lead.LineStyle,':'));
    assert(isequal([lead.XData(1) lead.YData(1) lead.ZData(1)],anchors(k,:)));
    assert(isappdata(labels(k),'T2TA3DLabelScreenBox'),'首开即应完成引线文字避让。');
end
assert(isequal(labels(1).Color,labels(3).Color) && ~isequal(labels(1).Color,labels(2).Color));
assert(~findall(f,'Tag','PT3DGroundRoot').Value);
h=findall(ax,'Tag','PT3DGround'); assert(all(strcmp({h.Visible},'off')));
assert(~findall(f,'Tag','PT3DWrongRoot').Value && ~findall(f,'Tag','PT3DOwnshipToggle').Value);
full=findall(ax,'Tag','PT3DFullGround'); assert(all(strcmp({full.Visible},'off')));
ground=getappdata(f,'PT3DGroundBoxes');
ground(1).Value=false; ground(1).ValueChangedFcn(ground(1),[]);
h=findall(ax,'Tag','PT3DGround'); data={h.UserData}; %#ok<NASGU>
before=numel(ax.Children); root=findall(f,'Tag','PT3DGroundRoot');
root.Value=true; root.ValueChangedFcn(root,[]); assert(numel(ax.Children)==before);
fullbox=findall(f,'Tag','PT3DFullToggle'); fullbox(1).Value=true; fullbox(1).ValueChangedFcn(fullbox(1),[]);
assert(any(strcmp({full.Visible},'on')));
mode.Value=false; mode.ValueChangedFcn(mode,[]);
assert(strcmp(findall(ax,'Tag','PT3DPlatform').Visible,'on') && all(strcmp({labels.Visible},'off')));
markers=findall(ax,'Tag','PT3DPlatformTruthStart'); leaders=findall(ax,'Tag','PT3DPlatformTruthStartLeader');
assert(all(strcmp({markers.Visible},'off')) && all(strcmp({leaders.Visible},'off')));
mode.Value=true; mode.ValueChangedFcn(mode,[]);
assert(strcmp(findall(ax,'Tag','PT3DPlatform').Visible,'off'));
parts=findall(ax,'Tag','PT3DPlatformTruth'); assert(all(strcmp({parts.Visible},'on')));
platform_root=findall(f,'Tag','PT3DPlatformRoot'); platform_root.Value=false;
platform_root.ValueChangedFcn(platform_root,[]);
assert(all(strcmp({labels.Visible},'off')) && all(strcmp({leaders.Visible},'off')));
platform_root.Value=true; platform_root.ValueChangedFcn(platform_root,[]);
assert(mode.Value && all(strcmp({labels.Visible},'on')) && all(strcmp({leaders.Visible},'on')));
wr=findall(f,'Tag','PT3DWrongRoot'); wr.Value=true; wr.ValueChangedFcn(wr,[]);
conn=findall(ax,'Tag','PT3DWrongConnector'); assert(strcmp(conn.Visible,'on'));
sample_x=conn.XData; assert(sample_x(2)==501,'连接线须使用同采样时刻平台位置。');
focus=findall(f,'Tag','PT3DFocus'); focus.ButtonPushedFcn(focus,[]); span=diff(ax.XLim);
global_button=findall(f,'Tag','PT3DGlobal'); global_button.ButtonPushedFcn(global_button,[]);
assert(diff(ax.XLim)>span*5,'全局范围应包含远处雷达背景。');
focus.ButtonPushedFcn(focus,[]); assert(strcmp(findall(ax,'Tag','PT3DRadar').Visible,'off'));
delete(f); assert(~isvalid(timer));
% 关闭后经同一父窗口重新打开，继续验证选择、缓存和独立子窗口。
button.ButtonPushedFcn(button,[]); child=getappdata(parent,'PTLast3DViewer');
button.ButtonPushedFcn(button,[]); assert(isequal(child,getappdata(parent,'PTLast3DViewer')));
assert(getappdata(parent,'PT3DSceneBuildCount')==1);
delete(child); button.ButtonPushedFcn(button,[]); assert(getappdata(parent,'PT3DSceneBuildCount')==1);
child=getappdata(parent,'PTLast3DViewer');
segs=findall(parent,'Tag','PTSegment'); choice=segs(arrayfun(@(h)h.UserData.platform_id==2,segs));
choice(1).ButtonDownFcn(choice(1),[]); assert(strcmp(selector.Value,'P2'));
tabs=findall(parent,'Tag','PTPages'); tabs.SelectedTab=tabs.Children(arrayfun(@(h)isequal(h.UserData,2),tabs.Children));
tabs.SelectionChangedFcn(tabs,[]); assert(strcmp(selector.Value,'P4'));
button.ButtonPushedFcn(button,[]); empty_child=getappdata(parent,'PTLast3DViewer');
assert(isempty(getappdata(empty_child,'PT3DScene').grounds),'无关联平台也应打开自身三维轨迹。');
delete(parent); assert(isgraphics(child)&&isgraphics(empty_child)); delete(child); delete(empty_child);
fprintf('PASS: platform 3D scene, alignment, tree, selection and cache regression\n');
end

function [logs,spatial,meta] = fixture()
% FIXTURE 创建同真值平台、跨站同号、8秒延迟、一处缺席及T11→T12→T11回切。
% 无输入；输出原事件/空间结构/周期，位置以赤道参考ENU(m)构造，完全确定。
snaps=repmat(struct('time',0,'platform_tracks',struct([]),'true_targets',struct([]),'ownship_pos_ecef',[]),9,1);
for t=0:8
    ps=struct('id',{},'pos_ecef',{},'target_id_true',{});
    for id=1:7
        if id==1&&(t==0||t==4), continue; end
        truth=11; if id==1&&t>=5&&t<7, truth=12; end
        ps(end+1)=struct('id',id,'pos_ecef',[6378137+1000+id,100*t+id,200*t+id],'target_id_true',truth); %#ok<AGROW>
    end
    ts=struct('id',{11,12,13},'pos_ecef',{[6379137,100*t,200*t],[6379150,100*t+5,200*t],[6379180,100*t+20,200*t]});
    snaps(t+1)=struct('time',t,'platform_tracks',ps,'true_targets',ts,'ownship_pos_ecef',[6378137,5000+t,6000]);
end
spatial=struct('static',struct('ref_lla',[0 0 0],'radars',struct('id',1,'pos_ecef',[6378137,50000,0])),'snapshots',snaps);
event=struct('station_id',1,'station_track_id',5,'sample_time',1,'arrival_time',9,'packet_sequence',1, ...
    'true_id',11,'effective_platform_id',1,'effective_platform_true_id',11,'effective_association_confirmed',true, ...
    'platform_id',1,'platform_true_id',11,'platform_state_time',1,'ground_pos_ecef',[],'platform_assoc_pos_ecef',[]);
logs=repmat(event,8,1);
for k=1:8
    t=k; if k>6, t=k-6; end
    e=event; e.sample_time=t; e.arrival_time=t+8; e.packet_sequence=t; e.platform_state_time=t;
    e.ground_pos_ecef=[6379140,100*t+3,200*t+2]; e.platform_assoc_pos_ecef=[6379138,100*t+1,200*t+1];
    if k==3, e.effective_association_confirmed=false; end
    if k==4, e.platform_id=2; e.effective_platform_id=2; end
    if k==5, e.platform_id=99; e.platform_assoc_pos_ecef=[6378137,99999,99999]; end
    if k>=5&&k<=6, e.true_id=13; e.effective_platform_true_id=12; end
    if k>6, e.station_id=2; end
    logs(k)=e;
end
meta=struct('datalink_interval_s',1,'result_save_interval_s',1);
end

function cleanup_fixture(folder,previous)
% CLEANUP_FIXTURE 清理本测试创建的图窗和系统临时文件，异常退出也由onCleanup调用。
% 输入临时路径/原图窗集合，无输出；先核实路径位于tempdir，禁止删除项目内容。
current=findall(groot,'Type','figure');
for f=current', if ~any(f==previous), delete(f); end, end
if isfolder(folder)
    [~,resolved]=fileattrib(folder); [~,temp_root]=fileattrib(tempdir);
    assert(startsWith(resolved.Name,[strip(temp_root.Name,'right',filesep) filesep],'IgnoreCase',true));
    rmdir(resolved.Name,'s');
end
end
