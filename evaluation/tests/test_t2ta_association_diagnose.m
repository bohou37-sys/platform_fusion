function test_t2ta_association_diagnose()
% TEST_T2TA_ASSOCIATION_DIAGNOSE 验证事件诊断口径、缺失证据与界面联动。
% 输入/输出：无；合成延迟8秒、多正确候选、跨站同批号、确认保留及未分配案例。
% 所有写入仅在专用临时目录，退出清理自身图窗和临时目录，不调用融合算法。
% 覆盖采样时间对齐、生效/候选分离、未知真值、异常断段与空筛选清空。
work=tempname; mkdir(work);
previous_figures=findall(groot,'Type','figure');
clean=onCleanup(@()cleanup_test(work,previous_figures));
[logs,meta,spatial,truth]=fixture();
model=build_t2ta_diagnostic_model(logs,meta,spatial,truth);
ix=find_event(model,2,10,2); d=query_t2ta_diagnostic_event(model,ix,10);
assert(all(ismember([7 8],d.expected_ids)),'所有已记录同真值平台都应进入对照。');
p7=d.candidates([d.candidates.id]==7); p21=d.candidates([d.candidates.id]==21);
assert(isnan(p7.d2) && p21.d2==83,'未选中候选不能借用实际对象的代价。');
assert(contains(p7.occupants,'批12'),'同包其他目标的分配应可追查。');
assert(all(abs(d.series.ground_error)<1e-8),'误差必须按采样时刻而非到达时刻计算。');
assert(d.event.arrival_time-d.event.sample_time==8);
assert(any(strcmp({model.episodes.outcome},'establishing_wrong')));
segments=model.episodes([model.episodes.station_id]==2 & [model.episodes.batch_id]==10);
assert(any(arrayfun(@(x)numel(x.indices)==2 && strcmp(x.outcome,'confirmed_wrong'),segments)), ...
    '同身份连续确认错误应该成段；候选/确认阶段和真值变化需要拆段。');
ix=find_event(model,2,10,6); d=query_t2ta_diagnostic_event(model,ix,10);
assert(d.event.relation_id==21 && d.event.platform_id==7);
assert(d.candidates([d.candidates.id]==7).d2==9 && isnan(d.candidates([d.candidates.id]==21).d2), ...
    '生效平台不同于当帧候选时，不能移植d²。');
ix=find_event(model,2,10,5); d=query_t2ta_diagnostic_event(model,ix,10);
assert(all(isnan([d.candidates.d2])) && contains(strjoin(d.notes),'最小代价'), ...
    '未分配最小门内代价不应分给某一个候选。');
assert(strcmp(model.events(find_event(model,2,10,7)).outcome,'confirmed_unknown'));
missing=rmfield(logs,{'sample_time','expected_platform_present','expected_platform_id','decision_outcome'});
m=build_t2ta_diagnostic_model(missing,meta,struct(),struct());
d=query_t2ta_diagnostic_event(m,find_event(m,2,10,2),5);
assert(all(isnan(d.series.ground_error)) && all(isnan(vertcat(d.candidates.pos)),'all'), ...
    '缺采样时间不得用到达时间伪造几何证据。');
assert(strcmp(m.events(find_event(m,2,10,5)).outcome,'unevaluable'), ...
    '缺平台存在性不能把未分配解释为正确拒绝。');
unknown=logs(7); unknown.decision_outcome=''; unknown.platform_true_id=11;
unknown.effective_platform_true_id=NaN; unknown.effective_association_confirmed=true;
m=build_t2ta_diagnostic_model(unknown,meta,struct(),struct());
assert(strcmp(m.events.outcome,'confirmed_unknown'),'不能用候选真值补生效关系未知真值。');
gap_logs=[logs(3),logs(4)]; gap_logs(2).packet_sequence=5;
m=build_t2ta_diagnostic_model(gap_logs,meta,struct(),struct());
assert(numel(m.episodes)==2,'报文序号有缺口时不能拼成连续错误段。');
% 平台快照参考不能冒充在线精确状态；同刻多个微观位置冲突也不能武断选一个。
q=logs(2); q.platform_id=99; q.effective_platform_id=-1;
m=build_t2ta_diagnostic_model(q,meta,spatial,truth);
d=query_t2ta_diagnostic_event(m,1,10); p=d.candidates([d.candidates.id]==8);
assert(~p.exact && contains(p.source,'快照'));
q2=q; q2.station_id=8; q2.platform_assoc_pos_ecef=q.platform_assoc_pos_ecef+[100 0 0];
m=build_t2ta_diagnostic_model([q q2],meta,spatial,truth);
p=m.platforms([m.platforms.id]==99); assert(all(isnan(p.pos),'all'));

t2tf_micro_logs=logs; t2tf_micro_log_meta=meta;
t2tf_3d_spatial_log=spatial; lite_results=struct('ground_truth',truth);
save(fullfile(work,'t2tf_micro_log.mat'),'t2tf_micro_logs','t2tf_micro_log_meta');
save(fullfile(work,'t2tf_3d_spatial_log.mat'),'t2tf_3d_spatial_log');
save(fullfile(work,'sim_results_lite.mat'),'lite_results');
fig=T2TA_association_diagnose(fullfile(work,'t2tf_micro_log.mat'),struct('visible','off'));
drawnow;
station=findall(fig,'Tag','DiagStation'); target=findall(fig,'Tag','DiagTarget');
station.Value='GR2'; station.ValueChangedFcn(station,struct());
target.Value='T11'; target.ValueChangedFcn(target,struct());
d=getappdata(fig,'T2TADiagnosticDetail'); assert(d.event.station_id==2 && d.event.true_id==11);
header=findall(fig,'Tag','DiagHeading'); assert(contains(header.Text,'GR2') && contains(header.Text,'T11'));
button=findall(fig,'Tag','DiagNext'); button.ButtonPushedFcn(button,struct());
d2=getappdata(fig,'T2TADiagnosticDetail'); assert(d2.event.raw_index~=d.event.raw_index);
assert(contains(header.Text,sprintf('采样 %.3f',d2.event.sample_time)));
ax=findall(fig,'Tag','DiagOffset'); curves=findall(ax,'Type','line');
for c=curves'
    x=c.XData(isfinite(c.XData)); y=c.YData(isfinite(c.YData));
    assert(all(x>=ax.XLim(1) & x<=ax.XLim(2)) && all(y>=ax.YLim(1) & y<=ax.YLim(2)), ...
        '等比例水平图不得裁掉候选曲线。');
end
for tag={'DiagError','DiagCost','DiagRelation'}
    ax=findall(fig,'Tag',tag{1});
    assert(isscalar(findall(ax,'Type','constantline')),'切帧不能残留上一时刻的隐藏游标。');
end
context=findall(fig,'Tag','DiagContext'); context.Value=5; context.ValueChangedFcn(context,struct());
slider=findall(fig,'Tag','DiagTime'); slider.ValueChangedFcn(slider,struct('Value',slider.Limits(2)));
assert(~isempty(getappdata(fig,'T2TADiagnosticDetail')));
target.Value='T12'; target.ValueChangedFcn(target,struct());
station.Value='GR4'; station.ValueChangedFcn(station,struct());
assert(isempty(getappdata(fig,'T2TADiagnosticDetail')),'空筛选必须清空上一个目标。');
assert(isempty(findall(fig,'Tag','DiagCandidates').Data));
ax=findall(fig,'Tag','DiagSpace');
assert(isempty(findall(ax,'Type','line')),'空筛选必须连隐藏标记一起清空。');
texts=findall(ax,'Type','text'); assert(all(arrayfun(@(x)isempty(x.String),texts)), ...
    '空筛选必须清空旧标签和标题。');
close(fig);
% 完全无异常的日志也可启动，不制造空对象假事件。
t2tf_micro_logs=logs(1); save(fullfile(work,'t2tf_micro_log.mat'),'t2tf_micro_logs','t2tf_micro_log_meta');
fig=T2TA_association_diagnose(fullfile(work,'t2tf_micro_log.mat'),struct('visible','off')); drawnow;
assert(isempty(getappdata(fig,'T2TADiagnosticDetail')));
close(fig);
t2tf_micro_logs=logs([]); save(fullfile(work,'t2tf_micro_log.mat'),'t2tf_micro_logs','t2tf_micro_log_meta');
fig=T2TA_association_diagnose(fullfile(work,'t2tf_micro_log.mat'),struct('visible','off')); drawnow;
assert(isempty(getappdata(fig,'T2TADiagnosticDetail')),'空日志也不应制造事件。');
fprintf('PASS: event evidence, time alignment, candidate identity, missing data and UI linkage\n');
clear clean;
end

function cleanup_test(work,previous_figures)
% CLEANUP_TEST 关闭本测试创建的图窗并仅删除tempname返回的专用目录。
% 输入测试目录与测试前图窗；失败时同样执行，不影响原有图窗和项目文件。
figures=findall(groot,'Type','figure'); created=figures(~ismember(figures,previous_figures));
delete(created);
if isfolder(work), rmdir(work,'s'); end
end

function index=find_event(model,station,batch,sequence)
% FIND_EVENT 按站/批号/报文序号定位合成事件，避免依赖排序后行号。
% 输入模型及复合身份，输出唯一事件索引；不存在时assert失败。
es=model.events; index=find([es.station_id]==station & [es.station_track_id]==batch & [es.packet_sequence]==sequence,1);
assert(~isempty(index));
end

function [logs,meta,spatial,truth]=fixture()
% FIXTURE 构造具有明确解析真值的异常过程，距离m、时延8s、周期1s。
% 无输入；输出事件、元数据、空间快照和真值。P7/P8均为T11候选，P21错误。
origin=[6378137 0 0]; times=1:20; xyz=origin+[times(:)*10 zeros(20,2)];
truth.target_info=[struct('id',11),struct('id',12),struct('id',15)];
truth.target_traj=repmat(struct('time',times,'pos_ecef',xyz'),1,3);
truth.target_traj(2).pos_ecef=(xyz+[0 1000 0])'; truth.target_traj(3).pos_ecef=(xyz+[0 2000 0])';
base=struct('time',9,'arrival_time',9,'sample_time',1,'packet_sequence',1, ...
    'station_id',2,'station_track_id',10,'ground_id',10,'true_id',11, ...
    'platform_id',7,'platform_true_id',11,'effective_platform_id',-1, ...
    'effective_platform_true_id',-1,'effective_association_confirmed',false, ...
    'expected_platform_present',true,'expected_platform_id',7,'d2',5, ...
    'status','correct','assignment_method','hungarian','decision_outcome','establishing_correct', ...
    'window_hits',1,'ground_pos_ecef',xyz(1,:),'platform_assoc_pos_ecef',xyz(1,:), ...
    'platform_assoc_vel_ecef',[10 0 0]);
logs=repmat(base,1,9);
for k=1:7
    logs(k).arrival_time=k+8; logs(k).time=k+8; logs(k).sample_time=k; logs(k).packet_sequence=k;
    logs(k).ground_pos_ecef=xyz(k,:); logs(k).platform_assoc_pos_ecef=xyz(k,:)+[0 500 0];
    if k>=2
        logs(k).platform_id=21; logs(k).platform_true_id=12; logs(k).d2=83;
        logs(k).status='false_alarm'; logs(k).decision_outcome='establishing_wrong';
    end
    if k>=3
        logs(k).effective_platform_id=21; logs(k).effective_platform_true_id=12;
        logs(k).effective_association_confirmed=true; logs(k).decision_outcome='confirmed_wrong';
        logs(k).assignment_method='confirmed_direct'; logs(k).window_hits=2;
    end
end
logs(1).platform_assoc_pos_ecef=xyz(1,:); logs(2).platform_true_id=15;
logs(5).platform_id=-1; logs(5).platform_true_id=-1; logs(5).effective_platform_id=-1;
logs(5).effective_platform_true_id=-1; logs(5).effective_association_confirmed=false;
logs(5).decision_outcome='rejected_expected'; logs(5).status='rejected'; logs(5).assignment_method='unassigned';
logs(5).d2=3; logs(5).platform_assoc_pos_ecef=nan(1,3);
logs(6).platform_id=7; logs(6).platform_true_id=11; logs(6).d2=9;
logs(6).platform_assoc_pos_ecef=xyz(6,:);
logs(7).effective_platform_true_id=NaN; logs(7).decision_outcome='confirmed_unknown';
logs(8)=logs(2); logs(8).station_track_id=12; logs(8).ground_id=12; logs(8).true_id=12;
logs(8).platform_id=7; logs(8).platform_true_id=11; logs(8).platform_assoc_pos_ecef=xyz(2,:);
logs(8).expected_platform_id=-1; logs(8).expected_platform_present=false;
logs(9)=logs(2); logs(9).station_id=4;
meta=struct('station_ids',[2 4],'station_datalink_interval_s',[1 1],'window_m',2,'window_n',3);
p=struct('id',7,'pos_ecef',origin,'target_id_true',11);
snapshots=repmat(struct('time',1,'platform_tracks',repmat(p,1,3)),1,7);
for k=1:7
    snapshots(k).time=k; ps=repmat(p,1,3);
    ps(1).pos_ecef=xyz(k,:); ps(2).id=8; ps(2).pos_ecef=xyz(k,:)+[0 50 0];
    ps(3).id=21; ps(3).target_id_true=NaN; ps(3).pos_ecef=xyz(k,:)+[0 500 0];
    snapshots(k).platform_tracks=ps;
end
spatial=struct('snapshots',snapshots);
end
