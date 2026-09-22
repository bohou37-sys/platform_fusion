function detail = query_t2ta_diagnostic_event(model, index, context_s)
% QUERY_T2TA_DIAGNOSTIC_EVENT 查询一次判决的事实、候选参考及局部时间上下文。
% 输入：只读model、规范事件下标index、前后上下文秒数(默认10，必须正有限)。
% 输出：detail含事件、候选对照、事实文字、同批号局部曲线，ECEF单位m。
% 原始d2仅属于当帧platform_id；生效平台不同或未分配时绝不移植该代价。
% 同包竞争仅陈述最终分配，不推断抢占顺序。空间快照参考不等同在线候选状态。
if nargin<3, context_s=10; end
validateattributes(index,{'numeric'},{'scalar','integer','>=',1,'<=',numel(model.events)});
validateattributes(context_s,{'numeric'},{'scalar','finite','positive'});
e=model.events(index); peers=model.events(model.sample_groups{e.sample_group});
if ~isfinite(e.sample_time), peers=model.events([]); end
expected_ids=[];
if e.expected_platform_id>0, expected_ids=e.expected_platform_id; end
% 同真值备选取所有同采样时刻的可证实标签，绝不把不同时间的标签串成候选。
for k=1:numel(model.platforms)
    p=model.platforms(k); j=find(abs(p.time-e.sample_time)<1e-6,1);
    if ~isempty(j) && e.true_id>0 && p.truth(j)==e.true_id, expected_ids(end+1)=p.id; end %#ok<AGROW>
end
for k=1:numel(peers)
    if peers(k).true_id==e.true_id && peers(k).expected_platform_id>0
        expected_ids(end+1)=peers(k).expected_platform_id; %#ok<AGROW>
    end
end
expected_ids=unique(expected_ids);
ids=unique([e.platform_id e.relation_id expected_ids]); ids=ids(isfinite(ids)&ids>0);
candidate_base=struct('id',NaN,'role','','truth',NaN,'pos',nan(1,3), ...
    'vel',nan(1,3),'observation_time',NaN,'source','','exact',false, ...
    'position_gap',NaN,'velocity_gap',NaN,'d2',NaN,'occupants','', ...
    'reference_expected',false);
candidates=repmat(candidate_base,numel(ids),1);
for k=1:numel(ids)
    p=candidate_base; p.id=ids(k); p.reference_expected=ismember(p.id,expected_ids);
    role_names={'生效关联','当帧分配','同真值候选'};
    roles=role_names([e.effective_association_confirmed && p.id==e.relation_id, ...
        p.id==e.platform_id, p.reference_expected]);
    p.role=strjoin(roles,' / ');
    [p.pos,p.vel,p.truth,p.observation_time,p.exact,p.source]=platform_at(model,p.id,e.sample_time);
    if p.id==e.platform_id
        p.d2=e.d2; p.truth=e.platform_true_id;
        if all(isfinite(e.platform_assoc_pos_ecef)) && isfinite(e.sample_time)
            p.pos=e.platform_assoc_pos_ecef; p.vel=e.platform_assoc_vel_ecef;
            p.observation_time=e.sample_time; p.exact=true; p.source='本次判决使用的状态';
        end
    end
    if e.effective_association_confirmed && p.id==e.relation_id
        p.truth=e.effective_platform_true_id;
        [ep,ev,et]=t2ta_effective_platform_state(e);
        if all(isfinite(ep)) && abs(et-e.sample_time)<1e-6
            p.pos=ep; p.vel=ev; p.observation_time=et; p.exact=true;
            p.source='正式生效关系的历史状态';
        end
    end
    % 缺采样时间时绝不将到达时间当作物理时间，用未知位置阻止伪精确误差。
    if ~isfinite(e.sample_time), p.pos=nan(1,3); p.vel=nan(1,3); end
    p.position_gap=norm(e.ground_pos_ecef-p.pos);
    p.velocity_gap=norm(e.ground_vel_ecef-p.vel);
    occupants={};
    if isfinite(e.packet_sequence)
        for j=1:numel(peers)
            q=peers(j);
            if q.station_id==e.station_id && q.packet_sequence==e.packet_sequence && ...
                    abs(q.arrival_time-e.arrival_time)<1e-6 && q.platform_id==p.id && ...
                    q.station_track_id~=e.station_track_id
                occupants{end+1}=sprintf('批%g / T%g (%s)',q.station_track_id,q.true_id,method_text(q.assignment_method)); %#ok<AGROW>
            end
        end
    end
    p.occupants=strjoin(occupants,'；');
    if isempty(p.occupants), p.occupants='未见其他批号分配记录'; end
    candidates(k)=p;
end
ids=model.lanes{e.lane}; times=[model.events(ids).arrival_time];
ids=ids(times>=e.arrival_time-context_s & times<=e.arrival_time+context_s);
series=make_series(model,ids,e,candidates);
notes=event_notes(e,candidates,model.meta);
detail=struct('event',e,'index',index,'indices',ids,'candidates',candidates, ...
    'expected_ids',expected_ids,'series',series,'notes',{notes});
end

function [pos,vel,tid,time,exact,source] = platform_at(model,id,t)
% PLATFORM_AT 读取同采样时刻观察，找不到时提供有明确时差的邻近快照参考。
% 输入平台ID、采样时刻s；输出ECEF位置m/速度m/s/评估标签及来源。禁止外推，
% 最近观察超半个保存周期或时间未知时返回NaN；偏时参考不带出旧真值身份。
pos=nan(1,3); vel=pos; tid=NaN; time=NaN; exact=false; source='缺少该时刻状态';
if ~isfinite(t), source='缺少采样时间'; return; end
k=find([model.platforms.id]==id,1); if isempty(k), return; end
p=model.platforms(k); [gap,j]=min(abs(p.time-t));
if isempty(j) || gap>p.tolerance, return; end
pos=p.pos(j,:); vel=p.vel(j,:); time=p.time(j); exact=gap<1e-6 && p.exact(j);
if gap<1e-6, tid=p.truth(j); end
if exact
    source='同采样时刻其他判决记录';
elseif gap<1e-6
    source='同时间空间快照参考';
else
    source=sprintf('邻近观察参考，时差%+.3fs',time-t);
end
if any(~isfinite(pos)), source='位置缺失或同刻记录冲突'; exact=false; end
end

function xyz = truth_at(model,id,times)
% TRUTH_AT 按给定物理采样时间插值仿真真值，输出N×3 ECEF(m)。
% 输入模型、真值ID、秒数组；单点只允许同刻查询，范围外及缺文件返回NaN。
times=times(:); xyz=nan(numel(times),3); k=find([model.truth.id]==id,1);
if isempty(k), return; end
p=model.truth(k);
if numel(p.time)>=2, xyz=interp1(p.time,p.pos,times,'linear',NaN);
elseif isscalar(p.time), xyz(abs(times-p.time)<1e-6,:)=repmat(p.pos,sum(abs(times-p.time)<1e-6),1); end
end

function s = make_series(model,indices,anchor,candidates)
% MAKE_SERIES 构建局部同批号曲线，平台按固定ID分别绘制，不拼接不同P号。
% 输入局部事件下标、当前事件和候选；输出采样时间与误差曲线。全部空间偏差
% 相对当前研究目标的真值，绝不当作其他平台自身目标的跟踪RMSE。
events=model.events(indices); n=numel(events); times=[events.sample_time]';
truth=truth_at(model,anchor.true_id,times);
ground=reshape([events.ground_pos_ecef],3,[])'; ground(~isfinite(times),:)=NaN;
row=struct('id',NaN,'label','','pos',nan(n,3),'truth',nan(n,1),'exact',false(n,1), ...
    'error',nan(n,1),'color',[0 0 0]);
platforms=repmat(row,numel(candidates),1);
for k=1:numel(candidates)
    p=row; p.id=candidates(k).id; p.label=sprintf('P%g',p.id);
    if candidates(k).reference_expected, p.color=[0.08 0.55 0.20]; else, p.color=[0.82 0.18 0.22]; end
    if k>2, colors=lines(numel(candidates)); p.color=colors(k,:); end
    for j=1:n
        [p.pos(j,:),~,p.truth(j),~,p.exact(j)]=platform_at(model,p.id,times(j));
    end
    p.error=vecnorm(p.pos-truth,2,2); platforms(k)=p;
end
% 本地ENU仅旋转坐标，不拉伸不同方向的米。原点固定在当前目标当前真值。
origin=truth_at(model,anchor.true_id,anchor.sample_time);
if any(~isfinite(origin)), origin=anchor.ground_pos_ecef; end
if any(~isfinite(origin)), origin=[0 0 0]; end
% WGS-84 Bowring纬度用于局部ENU旋转，避免把地心纬度当大地纬度。
lon=atan2(origin(2),origin(1)); a=6378137; b=6356752.314245;
rho=hypot(origin(1),origin(2)); theta=atan2(origin(3)*a,rho*b);
lat=atan2(origin(3)+(a*a-b*b)/b*sin(theta)^3, rho-(a*a-b*b)/a*cos(theta)^3);
rotation=[-sin(lon) cos(lon) 0; -sin(lat)*cos(lon) -sin(lat)*sin(lon) cos(lat); ...
    cos(lat)*cos(lon) cos(lat)*sin(lon) sin(lat)];
aux_ids=unique([candidates.truth]); aux_ids=aux_ids(isfinite(aux_ids)&aux_ids>0&aux_ids~=anchor.true_id);
aux=repmat(struct('id',NaN,'pos',nan(n,3)),numel(aux_ids),1);
for k=1:numel(aux_ids), aux(k).id=aux_ids(k); aux(k).pos=truth_at(model,aux_ids(k),times); end
s=struct('sample_time',times,'arrival_time',[events.arrival_time]', ...
    'event_clock',[[events.arrival_time]' [events.packet_sequence]'], ...
    'truth_pos',truth,'ground_pos',ground,'platforms',platforms, ...
    'ground_error',vecnorm(ground-truth,2,2),'origin',origin,'rotation',rotation,'aux_truth',aux, ...
    'target_id',anchor.true_id,'current_row',find(indices==anchor_index(model,anchor),1));
end

function index = anchor_index(model,event)
% ANCHOR_INDEX 将原始事件序号映射回排序后的下标，仅用于当前游标定位。
% 输入模型与事件；输出唯一索引，不按四舍五入时间猜测报文身份。
index=find([model.events.raw_index]==event.raw_index,1);
end

function notes = event_notes(e,candidates,meta)
% EVENT_NOTES 生成人可读的事实和证据边界，不将症状自动命名为根因。
% 输入当前事件、候选参考、原日志元数据；输出逐段文字，不读取现行算法常量。
notes={sprintf('当前对象：GR%g / 批号%g / 数据链目标T%g。',e.station_id,e.station_track_id,e.true_id), ...
    sprintf('到达时间 %.3f s；采样时间 %.3f s；记录时延 %.3f s。',e.arrival_time,e.sample_time,e.arrival_time-e.sample_time), ...
    sprintf('当帧候选 %s（标签%s）；生效关系 %s（标签%s）。',identity_text(e.platform_id,'P'), ...
    identity_text(e.platform_true_id,'T'),identity_text(e.effective_platform_id,'P'),identity_text(e.effective_platform_true_id,'T')), ...
    sprintf('判决：%s；分配方式：%s。',outcome_text(e.outcome),method_text(e.assignment_method))};
if isequal(e.expected_platform_present,1) || isequal(e.expected_platform_present,true)
    notes{end+1}='【日志事实】算法记录当时存在同真值平台航迹；这里不能将错联解释为“平台库里没有对应目标”。';
elseif isequal(e.expected_platform_present,0) || isequal(e.expected_platform_present,false)
    notes{end+1}='【日志事实】算法记录当时没有同真值平台航迹；“正确候选缺失”与“存在候选但选错”需要区分。';
else
    notes{end+1}='【证据缺失】日志没有可靠的平台同真值存在性记录。';
end
if strcmp(e.assignment_method,'confirmed_direct')
    notes{end+1}='【日志事实】本帧沿用确认关系。应向前查首次选中和确认时刻，再检查复核与解除过程。';
elseif strcmp(e.assignment_method,'hungarian')
    notes{end+1}='【日志事实】本帧经过剩余目标的全局分配；位置最近不能单独解释分配结果。';
elseif strcmp(e.assignment_method,'unassigned')
    notes{end+1}=sprintf('【日志事实】本帧未分配。记录d²=%g是门限筛选后的最小代价，不属于表中某个已知候选；不能直接称为“门限拒绝”。',e.d2);
end
if isfield(meta,'window_m') && isfield(meta,'window_n')
    notes{end+1}=sprintf('确认窗口：%g/%g；当前命中%g；窗口记录：%s。确认的是编号关系的持续性，不是目标真值正确性。',meta.window_m,meta.window_n,e.window_hits,e.window_str);
else
    notes{end+1}=sprintf('当前命中%g；窗口记录：%s；本次日志未保存完整窗口参数。',e.window_hits,e.window_str);
end
notes{end+1}=sprintf('复核状态：%s；连续异常%g；最近复核d²=%g；最近位置差=%g m；累计解除%g；最近解除原因：%s。', ...
    e.relation_health_state,e.direct_validation_failures,e.last_direct_validation_d2, ...
    e.last_direct_position_gap_m,e.direct_break_count,e.direct_break_reason);
notes{end+1}='【证据边界】最近复核/解除字段属于关系账本的记录，非零累计或非空原因不表示本帧刚刚解除。';
notes{end+1}='【证据缺失】微观日志未保存完整候选代价矩阵、全部候选协方差、分配竞争顺序及逐次量测归属，无法据此断言平台抖动或数据链抖动导致错联。';
notes{end+1}='候选表只包含日志能够识别的相关平台；不是完整在线候选库。原始d²仅填入当帧分配对象，其余空缺不靠空间距离补算。';
if any(~[candidates.exact])
    notes{end+1}='空间快照/邻近观察仅供几何参考；来源列列出时差，不能用于精确复现在线门限和代价。';
end
notes{end+1}='误差图统一相对当前数据链目标的仿真真值：错误平台相对这个目标的偏差，并不等于它相对自身目标的跟踪误差。';
notes{end+1}='平台T标签是离线评估身份，可能由累计量测投票生成；标签变化不能单独证明某一帧开始串轨。日志未保存生成代码版本时，需另行核对版本。';
notes=strrep(notes,'NaN','未记录');
end

function value = identity_text(value,prefix)
% IDENTITY_TEXT 格式化日志中的有效编号，缺失或负编号明确为无/未知。
% 输入数值和P/T前缀；输出中文证据句中的身份文本，不修改原始数值。
if isfinite(value) && value>0, value=sprintf('%s%g',prefix,value); else, value='无/未知'; end
end

function text = method_text(method)
% METHOD_TEXT 将已知分配方式翻译为界面说明；未知值保留未知，不猜原因。
% 输入代码字符串，输出中文字符；不改变计算流程。
switch char(method)
    case 'hungarian', text='本帧全局分配';
    case 'confirmed_direct', text='沿用确认关系';
    case 'unassigned', text='本帧未分配';
    otherwise, text='未记录';
end
end

function text = outcome_text(outcome)
% OUTCOME_TEXT 翻译互斥判决类别；确认未知单列，不把它显示成确认正确。
% 输入类别代码，输出中文标签，未知返回不可评价。
codes={'confirmed_correct','confirmed_wrong','confirmed_unknown','establishing_correct', ...
    'establishing_wrong','rejected_expected','correct_rejection'};
labels={'确认正确','确认错联','确认但真值未知','待确认正确','待确认错联','漏关联','正确拒绝'};
k=find(strcmp(codes,outcome),1); if isempty(k), text='不可评价'; else, text=labels{k}; end
end
