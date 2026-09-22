function [state, diagnostic] = observe_blind_output_suppression(state, tracks, blind_db, platform_db, published, now, enabled)
% OBSERVE_BLIND_OUTPUT_SUPPRESSION 只读记录接管冲突隐藏区间及退出原因。
% 输入state为上次观察历史；tracks和双账本均为结算后的值副本；published为
% 实际输出；now单位s，enabled为输出抑制开关。输出state只存观察历史，
% diagnostic含当前隐藏ID、支持平台/成员、进入和退出事件及持续秒数。
% 缺失/删除ID退出记deleted，尚被平台接管记platform_owned，恢复独立输出记
% restored。观察器不改变所有权、关联和生命周期；真值不参与任何判断。
empty_hidden=struct('id',{},'since',{});
if ~isfield(state,'hidden'),state.hidden=empty_hidden;end
diagnostic=struct('enabled',enabled,'suppressed_ids',zeros(1,0), ...
    'support',struct('id',{},'platform_ids',{},'members',{}), ...
    'events',struct('id',{},'event',{},'since',{},'time',{},'duration_s',{},'reason',{}));
current=[];
if enabled && ~isempty(tracks)
    current=[tracks(strcmp({tracks.ownership_status},'conflict')).id];
end
diagnostic.suppressed_ids=current;
next=empty_hidden;
for id=current
    k=find([state.hidden.id]==id,1);since=now;
    if isempty(k)
        diagnostic.events(end+1)=struct('id',id,'event','suppressed','since',now, ...
            'time',now,'duration_s',0,'reason','ownership_conflict');
    else
        since=state.hidden(k).since;
    end
    next(end+1)=struct('id',id,'since',since); %#ok<AGROW>
    a=blind_db([blind_db.blind_track_id]==id & [blind_db.confirmed]);
    pids=[];members=zeros(0,3);
    for j=1:numel(a)
        e=a(j);p=platform_db([platform_db.station_id]==e.station_id & ...
            [platform_db.station_track_id]==e.station_track_id & [platform_db.confirmed]);
        pids=[pids,[p.platform_id]]; %#ok<AGROW>
        for m=1:numel(p),members(end+1,:)=[e.station_id,e.station_track_id,p(m).platform_id];end %#ok<AGROW>
    end
    diagnostic.support(end+1)=struct('id',id,'platform_ids',unique(pids),'members',members); %#ok<AGROW>
end
for k=1:numel(state.hidden)
    old=state.hidden(k);if any(current==old.id),continue;end
    t=find([tracks.id]==old.id,1);reason='not_publishable';
    if any([published.id]==old.id)
        reason='restored';
    elseif isempty(t)
        reason='deleted';
    elseif tracks(t).platform_owned
        reason='platform_owned';
    elseif ~enabled
        reason='suppression_disabled';
    end
    diagnostic.events(end+1)=struct('id',old.id,'event','suppression_ended', ...
        'since',old.since,'time',now,'duration_s',max(0,now-old.since),'reason',reason);
end
state.hidden=next;
end
