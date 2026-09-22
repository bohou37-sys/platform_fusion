function state = prune_blind_competition_state(state, db)
% PRUNE_BLIND_COMPETITION_STATE 在盲区删除/成员超时后清理失效关系的保护历史。
% 输入纯struct运行态及清理后的权威账本；输出只保留现存确认版本的健康历史。
% 时间字段单位s；无状态/空库合法。候选组中任一旧确认版本失效时取消该组，
% 防止已删除ID或旧批号重建继承票数；不改变账本、站报文序号和全局版本计数。
if ~isfield(state,'stations'),return;end
active=db([db.confirmed]);
if isfield(state,'weight_history')&&~isempty(state.weight_history)
    keep=false(size(state.weight_history));
    for k=1:numel(keep)
        h=state.weight_history(k);
        keep(k)=any([active.station_id]==h.station_id & [active.station_track_id]==h.ground_id & ...
            [active.blind_track_id]==h.blind_track_id & [active.relation_epoch]==h.epoch);
    end
    state.weight_history=state.weight_history(keep);
end
for s=1:numel(state.stations)
    groups=state.stations(s).groups;keep=true(size(groups));
    a=active([active.station_id]==state.stations(s).id);
    pairs=[[a.station_track_id]',[a.blind_track_id]'];
    for k=1:numel(groups),keep(k)=all(ismember(groups(k).old_pairs,pairs,'rows'));end
    state.stations(s).groups=groups(keep);
end
end
