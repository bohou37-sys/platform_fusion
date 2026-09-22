function model = build_t2ta_diagnostic_model(logs, meta, spatial, truth)
% BUILD_T2TA_DIAGNOSTIC_MODEL 建立只读、按异常事件索引的T2TA诊断模型。
% 输入：logs为微观事件struct数组；meta为同文件元数据；spatial为可空空间
% 日志struct；truth为可空ground_truth。时间s，ECEF位置m，速度m/s。
% 输出：model包含规范事件、连续异常段、复合批号索引、平台观察和真值缓存。
% 不读取在线配置，不重跑分配，不写日志。缺失真值/采样时间保留未知；同一
% 平台同一时刻冲突的观察不武断合并。异常段按身份、类别、真值标签及缺包拆分。
if nargin < 2 || isempty(meta), meta = struct(); end
if nargin < 3 || isempty(spatial), spatial = struct(); end
if nargin < 4 || isempty(truth), truth = struct(); end
if ~isstruct(logs), error('T2TADiagnose:InvalidLogs', '微观日志必须是结构数组。'); end
base = struct('arrival_time', NaN, 'sample_time', NaN, 'packet_sequence', NaN, ...
    'station_id', 1, 'station_track_id', NaN, 'true_id', NaN, ...
    'platform_id', NaN, 'platform_true_id', NaN, 'effective_platform_id', NaN, ...
    'effective_platform_true_id', NaN, 'effective_association_confirmed', false, ...
    'effective_platform_assoc_pos_ecef', nan(1,3), 'effective_platform_assoc_vel_ecef', nan(1,3), ...
    'effective_platform_state_time', NaN, 'switch_action', '', 'switch_streak', 0, 'switch_reason', '', ...
    'expected_platform_present', NaN, 'expected_platform_id', NaN, ...
    'd2', NaN, 'window_hits', NaN, 'window_str', '', 'status', '', ...
    'assignment_method', '', 'decision_outcome', '', 'relation_health_state', '', ...
    'direct_validation_failures', NaN, 'last_direct_validation_d2', NaN, ...
    'last_direct_position_gap_m', NaN, 'direct_break_reason', '', ...
    'direct_break_count', NaN, 'ground_pos_ecef', nan(1,3), ...
    'ground_vel_ecef', nan(1,3), 'platform_assoc_pos_ecef', nan(1,3), ...
    'platform_assoc_vel_ecef', nan(1,3), 'platform_state_time', NaN, ...
    'relation_id', NaN, 'relation_truth', NaN, 'raw_index', NaN, ...
    'outcome', '', 'lane', NaN, 'sample_group', NaN);
events = repmat(base, numel(logs), 1);
fields = fieldnames(base);
for k = 1:numel(logs)
    e = base; raw = logs(k); e.raw_index = k;
    for f = 1:numel(fields)
        name = fields{f};
        if isfield(raw, name) && ~isempty(raw.(name)), e.(name) = raw.(name); end
    end
    if ~isfield(raw, 'arrival_time') && isfield(raw, 'time'), e.arrival_time = raw.time; end
    if ~isfield(raw, 'station_track_id') && isfield(raw, 'ground_id')
        e.station_track_id = raw.ground_id;
    end
    % 旧日志仅在缺少正式生效字段时兼容；显式false/未知真值不得被候选覆盖。
    if ~isfield(raw, 'effective_association_confirmed') && isfield(raw, 'association_confirmed')
        e.effective_association_confirmed = isequal(raw.association_confirmed, true) || isequal(raw.association_confirmed, 1);
        if e.effective_association_confirmed
            e.effective_platform_id = e.platform_id;
            e.effective_platform_true_id = e.platform_true_id;
        end
    end
    [e.effective_platform_assoc_pos_ecef,e.effective_platform_assoc_vel_ecef,e.effective_platform_state_time]=t2ta_effective_platform_state(raw);
    e.ground_pos_ecef = vector3(e.ground_pos_ecef);
    e.effective_association_confirmed = isequal(e.effective_association_confirmed,true) || ...
        isequal(e.effective_association_confirmed,1);
    e.ground_vel_ecef = vector3(e.ground_vel_ecef);
    e.platform_assoc_pos_ecef = vector3(e.platform_assoc_pos_ecef);
    e.platform_assoc_vel_ecef = vector3(e.platform_assoc_vel_ecef);
    e.relation_id = e.platform_id; e.relation_truth = e.platform_true_id;
    if e.effective_association_confirmed
        e.relation_id = e.effective_platform_id;
        e.relation_truth = e.effective_platform_true_id;
    end
    e.outcome = classify_event(e);
    events(k) = e;
end
if ~isempty(events)
    [~, order] = sortrows([[events.arrival_time]' [events.station_id]' ...
        [events.station_track_id]' [events.raw_index]']);
    events = events(order);
    [lane_keys, ~, lane_id] = unique([[events.station_id]' [events.station_track_id]'], 'rows');
    [sample_times, ~, sample_id] = unique([events.sample_time]');
else
    lane_keys = zeros(0,2); lane_id = []; sample_times = []; sample_id = [];
end
lanes = cell(size(lane_keys,1),1); samples = cell(numel(sample_times),1);
for k = 1:numel(events), events(k).lane = lane_id(k); events(k).sample_group = sample_id(k); end
for k = 1:numel(lanes), lanes{k} = find(lane_id == k); end
for k = 1:numel(samples), samples{k} = find(sample_id == k); end
episode_base = struct('indices', [], 'station_id', NaN, 'batch_id', NaN, ...
    'true_id', NaN, 'platform_id', NaN, 'platform_truth', NaN, ...
    'outcome', '', 'start_time', NaN, 'end_time', NaN, 'lane', NaN);
episodes = repmat(episode_base,0,1);
for lane = 1:numel(lanes)
    ids = lanes{lane}; current = 0; previous = NaN;
    interval = station_interval(meta, lane_keys(lane,1));
    for row = 1:numel(ids)
        k = ids(row); e = events(k);
        if ~ismember(e.outcome, {'confirmed_wrong','establishing_wrong','rejected_expected'})
            current = 0; previous = k; continue;
        end
        continuing = current > 0;
        if continuing
            p = events(previous);
            continuing = strcmp(p.outcome,e.outcome) && isequaln(p.true_id,e.true_id) && ...
                isequaln(p.relation_id,e.relation_id) && isequaln(p.relation_truth,e.relation_truth) && ...
                e.arrival_time > p.arrival_time && e.arrival_time-p.arrival_time <= 1.5*interval;
            if isfinite(e.packet_sequence) && isfinite(p.packet_sequence)
                continuing = continuing && e.packet_sequence == p.packet_sequence+1;
            end
        end
        if ~continuing
            segment = episode_base; segment.indices = k;
            segment.station_id = e.station_id; segment.batch_id = e.station_track_id;
            segment.true_id = e.true_id; segment.platform_id = e.relation_id;
            segment.platform_truth = e.relation_truth; segment.outcome = e.outcome;
            segment.start_time = e.arrival_time; segment.end_time = e.arrival_time; segment.lane = lane;
            episodes(end+1,1) = segment; %#ok<AGROW>
            current = numel(episodes);
        else
            episodes(current).indices(end+1) = k;
            episodes(current).end_time = e.arrival_time;
        end
        previous = k;
    end
end
if ~isempty(episodes)
    [~, order] = sortrows([[episodes.start_time]' [episodes.station_id]' [episodes.batch_id]']);
    episodes = episodes(order);
end
platforms = platform_observations(events, spatial);
truth_tracks = truth_observations(truth);
model = struct('events', events, 'meta', meta, 'lanes', {lanes}, ...
    'lane_keys', lane_keys, 'sample_groups', {samples}, 'episodes', episodes, ...
    'platforms', platforms, 'truth', truth_tracks, 'spatial_available', ...
    isfield(spatial,'snapshots') && ~isempty(spatial.snapshots));
end

function value = vector3(value)
% VECTOR3 规范单个三维数值为1×3行向量；非法形状保留为NaN，不补零。
% 输入可为空；输出单位继承输入的m或m/s，只用于离线数据防护。
if isnumeric(value) && numel(value)==3, value = double(value(:)'); else, value = nan(1,3); end
end

function outcome = classify_event(e)
% CLASSIFY_EVENT 依据生效关系优先的真值语义分类，已知原始类别优先保留。
% 输入规范事件；输出类别字符。真值缺失、存在性缺失不能被解释为正确或拒绝。
valid = {'confirmed_correct','confirmed_wrong','confirmed_unknown','establishing_correct', ...
    'establishing_wrong','rejected_expected','correct_rejection','unevaluable'};
outcome = char(e.decision_outcome);
if ismember(outcome,valid), return; end
outcome = 'unevaluable';
if e.effective_association_confirmed
    outcome = 'confirmed_unknown';
    if e.true_id>0 && e.effective_platform_true_id>0
        if e.true_id==e.effective_platform_true_id, outcome='confirmed_correct'; else, outcome='confirmed_wrong'; end
    end
elseif e.platform_id>0 && e.true_id>0 && e.platform_true_id>0
    if e.true_id==e.platform_true_id, outcome='establishing_correct'; else, outcome='establishing_wrong'; end
elseif strcmp(e.status,'rejected')
    if isequal(e.expected_platform_present,true) || isequal(e.expected_platform_present,1)
        outcome='rejected_expected';
    elseif isequal(e.expected_platform_present,false) || isequal(e.expected_platform_present,0)
        outcome='correct_rejection';
    end
end
end

function interval = station_interval(meta, station)
% STATION_INTERVAL 从本次日志取站级报文周期(s)，缺失时回退1s用于分段。
% 输入元数据和实际站号；不按页序号推断，不修改任何事件或统计类别。
interval = 1;
if isfield(meta,'datalink_interval_s') && isscalar(meta.datalink_interval_s) && meta.datalink_interval_s>0
    interval = meta.datalink_interval_s;
end
if isfield(meta,'station_ids') && isfield(meta,'station_datalink_interval_s')
    k = find(meta.station_ids==station,1);
    if ~isempty(k) && k<=numel(meta.station_datalink_interval_s) && meta.station_datalink_interval_s(k)>0
        interval = meta.station_datalink_interval_s(k);
    end
end
end

function tracks = platform_observations(events, spatial)
% PLATFORM_OBSERVATIONS 缓存平台位置/速度/标签的有来源观察，不假造在线候选库。
% 输入微观事件与可空空间快照；输出每平台的时间、ECEF状态、真值和精确性。
% 同时刻优先关联使用的位置；标签独立合并，冲突记NaN。快照不外推到报文时刻。
% 来源等级2为微观判决位置，1为空间快照；任何一层都不等于完整候选代价矩阵。
rows = zeros(0,11);
for k=1:numel(events)
    e=events(k);
    if ~isfinite(e.sample_time), continue; end
    if e.platform_id>0
        rows(end+1,:)=[e.platform_id e.sample_time e.platform_assoc_pos_ecef ...
            e.platform_assoc_vel_ecef e.platform_true_id 2 1]; %#ok<AGROW>
    end
    if e.effective_association_confirmed && e.effective_platform_id>0 && e.effective_platform_id~=e.platform_id
        rows(end+1,:)=[e.effective_platform_id e.sample_time e.effective_platform_assoc_pos_ecef e.effective_platform_assoc_vel_ecef e.effective_platform_true_id 2 0]; %#ok<AGROW>
    end
end
snapshot_times=[];
if isfield(spatial,'snapshots')
    for k=1:numel(spatial.snapshots)
        s=spatial.snapshots(k);
        if ~isfield(s,'time') || ~isfinite(s.time) || ~isfield(s,'platform_tracks'), continue; end
        snapshot_times(end+1)=s.time; %#ok<AGROW>
        for j=1:numel(s.platform_tracks)
            p=s.platform_tracks(j);
            if ~isfield(p,'id') || ~isfield(p,'pos_ecef'), continue; end
            v=nan(1,3); tid=NaN;
            if isfield(p,'vel_ecef'), v=vector3(p.vel_ecef); end
            if isfield(p,'target_id_true'), tid=p.target_id_true; end
            rows(end+1,:)=[p.id s.time vector3(p.pos_ecef) v tid 1 0]; %#ok<AGROW>
        end
    end
end
step=1; dt=diff(unique(snapshot_times));
if ~isempty(dt), step=median(dt); end
template=struct('id',NaN,'time',[],'pos',zeros(0,3),'vel',zeros(0,3), ...
    'truth',[],'exact',[],'tolerance',max(1e-6,0.51*step),'gap',1.5*step);
ids=unique(rows(:,1)); tracks=repmat(template,numel(ids),1);
for k=1:numel(ids)
    r=rows(rows(:,1)==ids(k),:); times=unique(r(:,2)); p=template; p.id=ids(k);
    p.time=times; p.pos=nan(numel(times),3); p.vel=p.pos; p.truth=nan(numel(times),1); p.exact=false(numel(times),1);
    for j=1:numel(times)
        a=r(r(:,2)==times(j),:); good=all(isfinite(a(:,3:5)),2);
        if any(good)
            best=max(a(good,10)); b=a(good & a(:,10)==best,:);
            if all(vecnorm(b(:,3:5)-b(1,3:5),2,2)<1e-3)
                p.pos(j,:)=b(1,3:5); p.vel(j,:)=b(1,6:8); p.exact(j)=best==2;
            end
        end
        tids=unique(a(isfinite(a(:,9)) & a(:,9)>0,9));
        if isscalar(tids), p.truth(j)=tids; end
    end
    tracks(k)=p;
end
end

function tracks = truth_observations(truth)
% TRUTH_OBSERVATIONS 缓存仿真真值，保留原采样时刻供查询插值，禁止范围外外推。
% 输入ground_truth；输出按target_info.id标识的N×3 ECEF(m)轨迹。无真值返回空。
template=struct('id',NaN,'time',[],'pos',zeros(0,3)); tracks=repmat(template,0,1);
if ~isfield(truth,'target_info') || ~isfield(truth,'target_traj'), return; end
for k=1:min(numel(truth.target_info),numel(truth.target_traj))
    p=truth.target_traj(k);
    if ~isfield(p,'time') || ~isfield(p,'pos_ecef'), continue; end
    xyz=p.pos_ecef; if size(xyz,1)==3, xyz=xyz'; end
    if size(xyz,2)~=3, continue; end
    n=min(numel(p.time),size(xyz,1)); t=p.time(1:n); xyz=xyz(1:n,:);
    valid=isfinite(t(:)) & all(isfinite(xyz),2); t=t(valid); xyz=xyz(valid,:);
    [t,order]=unique(t(:)); xyz=xyz(order,:);
    q=template; q.id=truth.target_info(k).id; q.time=t; q.pos=xyz;
    tracks(end+1,1)=q; %#ok<AGROW>
end
end
