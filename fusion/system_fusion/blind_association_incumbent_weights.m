function [weights,history,records] = blind_association_incumbent_weights(db,history,p,o,after)
% BLIND_ASSOCIATION_INCUMBENT_WEIGHTS 计算当前确认关系的有限健康时长保护权重。
% 输入db为正式账本、history为本函数上次返回的纯struct、p为当前独立报文，
% o为归一化选项，after=true表示提交后登记新版本；输出weights与p.d2同尺寸，
% records每地面行记录[健康时长s,连续健康样本数]。D为无量纲距离平方、位置m。
% fixed模式使用原常数且不保存历史；age模式在[min_weight,1]内随健康时长下降。
% 不足规定样本取1；缺成员、失效、软异常及采样/包序号缺口重置健康时长。
% 只用截至当前包的证据。历史按站/批号/盲区航迹/关系版本索引并清理过期版本，
% 不读取真值、来源标签或未来数据；after不能给同一报文重复增加健康样本。
weights=ones(size(p.d2));records=nan(numel(p.ground_ids),2);records(:,2)=0;
mode='fixed';if isfield(o,'confirmed_weight_mode'),mode=o.confirmed_weight_mode;end
if strcmp(mode,'fixed')
    history=struct([]);
    for k=find([db.station_id]==p.station_id&[db.confirmed])
        r=find(p.ground_ids==db(k).station_track_id,1);c=find(p.blind_track_ids==db(k).blind_track_id,1);
        if ~isempty(r)&&~isempty(c),weights(r,c)=o.confirmed_cost_weight;end
    end
    return;
end
active=db([db.confirmed]);
if ~isempty(history)
    keep=false(size(history));
    for j=1:numel(history)
        h=history(j);
        keep(j)=any([active.station_id]==h.station_id&[active.station_track_id]==h.ground_id& ...
            [active.blind_track_id]==h.blind_track_id&[active.relation_epoch]==h.epoch);
    end
    history=history(keep);
end
for k=find([db.station_id]==p.station_id&[db.confirmed])
    e=db(k);r=find(p.ground_ids==e.station_track_id,1);c=find(p.blind_track_ids==e.blind_track_id,1);
    if isempty(history)
        j=[];
    else
        j=find([history.station_id]==e.station_id&[history.ground_id]==e.station_track_id& ...
            [history.blind_track_id]==e.blind_track_id&[history.epoch]==e.relation_epoch,1);
    end
    if isempty(j)
        h=struct('station_id',e.station_id,'ground_id',e.station_track_id,'blind_track_id',e.blind_track_id, ...
            'epoch',e.relation_epoch,'healthy_start',p.sample_time,'last_time',-Inf, ...
            'last_sequence',-1,'samples',0);
        if isempty(history),history=h;else,history(end+1)=h;end %#ok<AGROW>
        j=numel(history);
    end
    h=history(j);valid=false;
    if ~isempty(r)&&~isempty(c)
        d=p.d2(r,c);gap=p.position_gap_m(r,c);
        valid=isfinite(d)&&d>=-1e-10&&d<=o.gate_threshold_6d&&isfinite(gap)&& ...
            gap<=o.direct_hard_break_position_m&&ismember(e.blind_track_id,p.alive_blind_track_ids)&& ...
            strcmp(e.health_state,'confirmed');
    end
    fresh=p.sample_time>h.last_time&&p.packet_sequence>h.last_sequence;
    if fresh
        continuous=p.packet_sequence==h.last_sequence+1&& ...
            p.sample_time-h.last_time<=o.switch_max_sample_gap_factor*p.station_interval_s+1e-8;
        if ~continuous||~valid,h.samples=0;h.healthy_start=p.sample_time;end
        if valid
            % 异常后的首个健康报文重新起算，不能把缺证据间隔计为稳定时长。
            if h.samples==0,h.healthy_start=p.sample_time;end
            h.samples=h.samples+1;
        end
        h.last_time=p.sample_time;h.last_sequence=p.packet_sequence;
    elseif ~valid
        h.samples=0;h.healthy_start=p.sample_time;
    end
    history(j)=h;
    if isempty(r)||isempty(c)||after,continue;end
    age=max(0,p.sample_time-h.healthy_start);records(r,:)=[age,h.samples];
    if valid&&h.samples>=o.confirmed_weight_min_samples
        weights(r,c)=1-(1-o.confirmed_weight_floor)*min(age/o.confirmed_weight_time_s,1);
    end
end
end
