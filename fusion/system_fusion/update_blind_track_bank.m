function [blind_tracks, association_db, rx_tracks, next_blind_id, step_diagnostics, competition_state] = ...
    update_blind_track_bank(blind_tracks, association_db, rx_tracks, ...
    platform_association_db, next_blind_id, current_time, options, competition_state, station_reports)
% UPDATE_BLIND_TRACK_BANK 更新多数据链共享的唯一盲区体系航迹库。
%
% =========================================================================
% 一、函数职责
% =========================================================================
% 本函数是多雷达站、多数据链正式版阶段E的核心状态更新器。它把接收端
% rx_tracks中的站级数据链成员按复合身份(station_id, station_track_id)
% 关联到blind_tracks，并维护独立的association_db M/N归属账本。最终目标是：
%
%   1. 同一物理盲区目标被多个雷达站报告时，只维护一个blind_track_id；
%   2. 每个雷达站内部保持一对一，不同雷达站允许多对一归属同一盲区ID；
%   3. 所有雷达站基于同一份冻结预测快照关联，消除站处理顺序依赖；
%   4. 既有盲区航迹先关联，全部未匹配新成员再执行跨站完整一致性聚类；
%   5. 盲区运动状态不执行CI、卡尔曼跨站更新或加权平均，只采用一个最佳来源；
%   6. 最佳来源只使用数据链可见的采样时间、接收连续性和身份信息，不读取
%      雷达站位置、原始量测、仿真真值或任何未随数据链发布的质量字段。
%
% =========================================================================
% 二、输入
% =========================================================================
%   blind_tracks            - N×1盲区体系航迹库。每条记录使用独立20000+
%                             体系ID，并保存状态、成员和最佳来源滞回状态；
%   association_db          - K×1数据链成员—盲区体系航迹账本。唯一假设键为
%                             (station_id, station_track_id, blind_track_id)；
%   rx_tracks               - R×1正式数据链接收缓存。每条记录是一个复合身份
%                             成员，位置m、速度m/s、协方差6×6、时间s；
%   platform_association_db - 平台关联账本。阶段F起，未确认平台候选不阻断
%                             盲区更新；平台已确认成员只有在已有确认盲区历史时
%                             才可继续作为影子维护证据，不能新建额外盲区ID；
%   next_blind_id           - 下一个可分配盲区体系ID，正整数，默认从20000开始；
%   current_time            - 当前体系融合处理时刻，单位s；
%   options                 - init_system_fusion_state归一化后的options，至少含：
%       .blind_assoc.window_m/window_n
%       .blind_assoc.gate_threshold_6d
%       .blind_assoc.member_timeout_s
%       .blind_assoc.track_delete_timeout_s
%       .blind_assoc.direct_recheck_gate_6d
%       .blind_assoc.direct_hard_break_gate_6d
%       .blind_assoc.direct_hard_break_position_m
%       .blind_assoc.direct_soft_failure_limit
%       .blind_state.switch_confirm_count
%       .blind_state.switch_score_margin
%
% =========================================================================
% 三、输出
% =========================================================================
%   blind_tracks    - 已完成关联、聚类、最佳来源、成员同步和生命周期处理的库；
%   association_db  - 已更新M/N窗口、确认状态、冲突降级和超时清理的账本；
%   rx_tracks       - 原接收缓存，唯一允许修改的业务字段是blind_track_id镜像；
%   next_blind_id   - 为新生完整一致性簇分配ID后的下一可用值；
%   step_diagnostics- 当前步盲区关联只读摘要，供第三输出和自动化测试使用。
%
% =========================================================================
% 四、时间与更新语义
% =========================================================================
% 本函数可以在50 Hz仿真主循环中每步调用，但M/N窗口只能由“本步新收到的
% 数据链报文”推进。判断依据是rx_track.last_rx_time与current_time相等；
% 缓存中仍有效但本步没有新报文的成员只参与最佳来源保持和生命周期，不会
% 每个0.02s重复推入true。所有候选状态及盲区航迹都按CV模型外推到
% current_time形成冻结快照；关联阶段不修改该快照，全部站分配结束后才统一
% 写回正式数据库。
%
% =========================================================================
% 五、异常与阶段边界
% =========================================================================
% 非法时间、ID池或缺失配置会直接报错，避免产生不可恢复的匿名体系航迹。
% target_id_true只在最佳来源已经由在线字段确定后复制到离线评估副本，绝不
% 参与代价、聚类、确认或来源选择。platform_owned及恢复由阶段F独立结算器
% update_platform_blind_handover负责；本函数只维持被接管航迹的内部影子状态，
% 不负责磁盘保存，也不修改平台航迹运动状态。

% 新接口必须保存第6输出competition_state并在下一步作为第8输入传回；
% 第9输入为本步每站最新报文头（含空心跳），时间s、序号严格递增。
% 旧7输入调用保留legacy_direct行为，不能无状态地启用持续证据。
% 不改变新生完整一致性聚类和最佳来源算法；新模式只结算已存在盲区的归属。
use_competition = nargin >= 8 && ~strcmp(options.blind_assoc.assignment_mode,'legacy_direct');
if nargin < 8, competition_state=struct(); end
if nargin < 9, station_reports=struct([]); end
if nargin>=8 && isfield(competition_state,'bank_assignment_mode')
    assert(strcmp(competition_state.bank_assignment_mode,options.blind_assoc.assignment_mode), ...
        'BlindAssociation:CompetitionPolicyChanged','更改盲区关联模式必须重置运行状态。');
end
if use_competition
    assert(nargout>=6,'BlindAssociation:MissingRuntimeOutput', ...
        '盲区竞争模式必须保存第6输出，禁止丢弃连续证据运行态。');
end
validate_blind_inputs(blind_tracks, association_db, rx_tracks, ...
    next_blind_id, current_time, options);
association_db = ensure_blind_association_health_fields(association_db);

blind_options = options.blind_assoc;
state_options = options.blind_state;
gate_threshold = blind_options.gate_threshold_6d;
window_m = blind_options.window_m;
window_n = blind_options.window_n;
member_timeout = blind_options.member_timeout_s;
track_delete_timeout = blind_options.track_delete_timeout_s;

% 只有本步真正新收到的成员才推进关联滑窗。先按复合身份和站号稳定排序，
% 保证上游结构体数组排列变化不会改变新生ID分配或平局结果。
fresh_indices = fresh_blind_rx_indices( ...
    rx_tracks, platform_association_db, association_db, blind_tracks, ...
    current_time);
fresh_members = make_predicted_members( ...
    rx_tracks, fresh_indices, current_time);

% 冻结预测库是本步所有雷达站共同读取的只读基准。后续各站关联循环只保存
% 分配结果，绝不在循环中用某一站报告提前改写blind_tracks。
frozen_tracks = make_frozen_blind_predictions(blind_tracks, current_time);
competition_diagnostics = struct([]);
if use_competition
    [association_db, competition_state, assignments, matched_member_mask, ...
        fresh_members, competition_diagnostics, direct_revalidation_summary] = ...
        compete_blind_members(fresh_members, frozen_tracks, association_db, ...
        competition_state, station_reports, current_time, options);
    % 已有平台确认支持的影子成员即使被释放也不能另建独立盲区重影。
    for k=1:numel(fresh_members)
        if has_confirmed_platform_member(platform_association_db, ...
                fresh_members(k).station_id, fresh_members(k).station_track_id)
            matched_member_mask(k)=true;
        end
    end
else
    [association_db, direct_revalidation_summary] = ...
        revalidate_confirmed_blind_associations(association_db, ...
        fresh_members, frozen_tracks, current_time, blind_options);
    [assignments, matched_member_mask] = associate_members_by_station( ...
        fresh_members, frozen_tracks, association_db, gate_threshold);
end
candidate_pairs = struct([]);
if ~use_competition || ~strcmp(blind_options.diagnostic_level,'summary')
    candidate_pairs = build_blind_candidate_diagnostics( ...
        fresh_members, frozen_tracks, association_db, assignments, gate_threshold);
end

% 对不能归属任何既有盲区航迹的新成员执行跨站完整一致性聚类。同一簇内
% 每站最多一个成员，且任意两个成员都必须通过6维一致性门限，避免链式误合并。
unmatched_indices = find(~matched_member_mask);
[new_clusters, cluster_count] = cluster_new_blind_members( ...
    fresh_members, unmatched_indices, gate_threshold);
newborn_cluster_diagnostics = repmat( ...
    blind_newborn_cluster_diagnostic_template(), numel(new_clusters), 1);
newborn_track_count = 0;
for cluster_index = 1:numel(new_clusters)
    member_indices = new_clusters{cluster_index};
    if isempty(member_indices)
        continue;
    end
    new_track = create_tentative_blind_track( ...
        next_blind_id, fresh_members(member_indices), current_time, ...
        member_timeout);
    blind_tracks(end + 1, 1) = new_track; %#ok<AGROW>
    newborn_track_count = newborn_track_count + 1;
    created_id = next_blind_id;
    next_blind_id = next_blind_id + 1;
    newborn_cluster_diagnostics(cluster_index) = ...
        build_blind_newborn_cluster_diagnostic( ...
        cluster_index, created_id, fresh_members, member_indices);

    for local_index = member_indices(:)'
        assignment = blind_assignment_template();
        assignment.station_id = fresh_members(local_index).station_id;
        assignment.station_track_id = ...
            fresh_members(local_index).station_track_id;
        assignment.blind_track_id = created_id;
        assignment.assignment_method = 'newborn_cluster';
        assignment.d2 = 0;
        assignments(end + 1, 1) = assignment; %#ok<AGROW>
    end
end

% 统一结算全部站的分配结果。到此刻冻结预测仍未被任何站修改，因此结果只
% 取决于输入状态和确定性平局规则，不取决于GR1/GR2/GR3/GR4处理先后。
if use_competition
    % 既有关系已经由竞争状态机结算。仅新生簇推首次M/N，防止同包重复投票。
    newborn = assignments(strcmp({assignments.assignment_method},'newborn_cluster'));
    [blind_tracks, association_db] = settle_blind_assignments( ...
        blind_tracks, association_db, newborn, fresh_members, ...
        current_time, window_m, window_n);
    for k=1:numel(assignments)
        index=find([blind_tracks.id]==assignments(k).blind_track_id,1);
        if ~isempty(index), blind_tracks(index).last_update_time=current_time; end
    end
else
    [blind_tracks, association_db] = settle_blind_assignments( ...
        blind_tracks, association_db, assignments, fresh_members, ...
        current_time, window_m, window_n);
    association_db = penalize_unmaintained_blind_hypotheses( ...
        association_db, assignments, fresh_members, current_time, ...
        window_m, window_n);
end

% 先清理失效账本，再从确认账本重建成员列表。账本超时与体系航迹删除超时
% 分开：成员可在5s后退出，体系ID仍可滑行保留到10s，支持短时断链恢复。
association_db = cleanup_blind_association_db( ...
    association_db, blind_tracks, current_time, member_timeout);
blind_tracks = refresh_blind_tracks( ...
    blind_tracks, association_db, rx_tracks, current_time, ...
    member_timeout, state_options);
[blind_tracks, deleted_ids] = delete_expired_blind_tracks( ...
    blind_tracks, current_time, track_delete_timeout);
association_db = remove_deleted_blind_associations( ...
    association_db, deleted_ids);

% 只读比较冻结预测与本步最终盲区状态，记录主来源覆盖、真值探针变化、成员
% 一致性和状态跃迁。该观察器只构造值副本，不回写blind_tracks或association_db。
track_transitions = build_blind_track_transition_diagnostics( ...
    frozen_tracks, blind_tracks, association_db, rx_tracks, current_time, ...
    member_timeout, deleted_ids);

% blind_track_id只是接收缓存中的可读镜像；每步从权威账本重建，避免冲突
% 降级或航迹删除后残留错误ID。候选和确认关系都可提供镜像，但确认关系优先。
rx_tracks = refresh_rx_blind_id_mirrors( ...
    rx_tracks, association_db, blind_tracks);

step_diagnostics = build_blind_step_diagnostics( ...
    current_time, fresh_members, assignments, cluster_count, ...
    newborn_track_count, deleted_ids, direct_revalidation_summary, ...
    frozen_tracks, candidate_pairs, newborn_cluster_diagnostics, ...
    track_transitions);
step_diagnostics.competition = competition_diagnostics;
if use_competition
    competition_state = prune_blind_competition_state(competition_state, association_db);
end
if nargin>=8,competition_state.bank_assignment_mode=options.blind_assoc.assignment_mode;end
end

function validate_blind_inputs(blind_tracks, association_db, rx_tracks, ...
        next_blind_id, current_time, options)
% VALIDATE_BLIND_INPUTS 校验阶段E盲区状态更新所需的顶层数据契约。
%
% 输入：见主函数同名参数。struct数组允许为空；时间单位为s，ID为正整数。
% 输出：无。全部合法时静默返回；非法时抛出带稳定标识的异常。
%
% 约束：本函数只检查结构和关键标量，不修改或补写状态。options应已由
% init_system_fusion_state归一化，因此字段缺失说明调用链内部版本不一致，
% 不能在这里静默使用另一套默认值。
if ~isstruct(blind_tracks) || ~isstruct(association_db) || ~isstruct(rx_tracks)
    error('update_blind_track_bank:InvalidStateType', ...
        'blind_tracks、association_db和rx_tracks必须是struct数组。');
end
if ~isnumeric(next_blind_id) || ~isscalar(next_blind_id) || ...
        ~isfinite(next_blind_id) || next_blind_id < 1 || ...
        abs(next_blind_id - round(next_blind_id)) > 1e-9
    error('update_blind_track_bank:InvalidNextBlindId', ...
        'next_blind_id必须是有限正整数。');
end
if ~isnumeric(current_time) || ~isscalar(current_time) || ...
        ~isfinite(current_time)
    error('update_blind_track_bank:InvalidCurrentTime', ...
        'current_time必须是有限标量秒值。');
end
if ~isstruct(options) || ~isfield(options, 'blind_assoc') || ...
        ~isfield(options, 'blind_state')
    error('update_blind_track_bank:InvalidOptions', ...
        'options缺少blind_assoc或blind_state正式配置。');
end
required_assoc = {'window_m', 'window_n', 'gate_threshold_6d', ...
    'member_timeout_s', 'track_delete_timeout_s', ...
    'direct_recheck_gate_6d', 'direct_hard_break_gate_6d', ...
    'direct_hard_break_position_m', 'direct_soft_failure_limit'};
required_state = {'switch_confirm_count', 'switch_score_margin'};
if ~all(isfield(options.blind_assoc, required_assoc)) || ...
        ~all(isfield(options.blind_state, required_state))
    error('update_blind_track_bank:IncompleteOptions', ...
        '阶段E盲区关联或最佳来源配置字段不完整。');
end
end

function association_db = ensure_blind_association_health_fields(association_db)
% ENSURE_BLIND_ASSOCIATION_HEALTH_FIELDS 补齐盲区确认直分配健康状态字段。
%
% 输入：
%   association_db - 盲区成员归属账本，允许为空，也允许来自schema v4、尚未
%                    携带确认直分配复核字段的旧运行态。
%
% 输出：
%   association_db - 字段顺序与当前正式模板一致的账本；已有M/N窗口、确认位、
%                    计数和时间保持不变，只为缺失字段赋兼容初值。
%
% 兼容规则：
%   - 旧confirmed关系初始化为health_state='confirmed'，并把最近成功更新时间
%     作为last_valid_time；旧候选初始化为tentative；
%   - 空旧模板直接替换成当前0×1模板，防止后续追加新条目时出现MATLAB结构体
%     字段不一致；
%   - 缺失关系版本/确认原因补0和空字符；旧在线运行需reset，兼容补齐仅用于
%     旧直分配调用或离线测试。本函数不执行复核、不改变confirmed和M/N窗口。
if isempty(association_db)
    association_db = repmat(blind_association_entry_template(0), 0, 1);
    return;
end

if ~isfield(association_db,'relation_epoch'),[association_db.relation_epoch]=deal(0);end
if ~isfield(association_db,'confirmation_reason'),[association_db.confirmation_reason]=deal('');end
if ~isfield(association_db, 'health_state')
    [association_db.health_state] = deal('tentative');
end
if ~isfield(association_db, 'consecutive_validation_failures')
    [association_db.consecutive_validation_failures] = deal(0);
end
if ~isfield(association_db, 'last_validation_time')
    [association_db.last_validation_time] = deal(NaN);
end
if ~isfield(association_db, 'last_valid_time')
    [association_db.last_valid_time] = deal(NaN);
end
if ~isfield(association_db, 'last_validation_d2')
    [association_db.last_validation_d2] = deal(NaN);
end
if ~isfield(association_db, 'last_position_gap_m')
    [association_db.last_position_gap_m] = deal(NaN);
end
if ~isfield(association_db, 'last_break_time')
    [association_db.last_break_time] = deal(NaN);
end
if ~isfield(association_db, 'last_break_reason')
    [association_db.last_break_reason] = deal('');
end
if ~isfield(association_db, 'direct_break_count')
    [association_db.direct_break_count] = deal(0);
end

for entry_index = 1:numel(association_db)
    if isempty(association_db(entry_index).health_state)
        association_db(entry_index).health_state = 'tentative';
    end
    if association_db(entry_index).confirmed && ...
            strcmp(association_db(entry_index).health_state, 'tentative')
        association_db(entry_index).health_state = 'confirmed';
        if ~isfinite(association_db(entry_index).last_valid_time)
            association_db(entry_index).last_valid_time = ...
                association_db(entry_index).last_update_time;
        end
    end
end
end

function indices = fresh_blind_rx_indices( ...
        rx_tracks, platform_db, blind_db, blind_tracks, current_time)
% FRESH_BLIND_RX_INDICES 选择本步可推进盲区新生或影子维护的接收成员。
%
% 输入：
%   rx_tracks    - 正式接收缓存；last_rx_time单位s；
%   platform_db  - 平台关联账本，允许为空，候选和确认必须严格区分；
%   blind_db     - 盲区成员归属账本；
%   blind_tracks - 当前盲区体系航迹库；
%   current_time - 当前处理时刻(s)。
% 输出：
%   indices      - rx_tracks中的稳定列下标向量。
%
% 时间判据：upsert接收缓存时把last_rx_time精确写为current_time。这里仍使用
% 与数值尺度相关的小容差吸收浮点表示误差，但不会把上一仿真步的缓存误判为
% 新报文。
%
% 阶段F平台边界：
%   1. 只有平台候选、confirmed=false：成员继续正常盲区关联，避免第一次入门
%      就破坏盲区航迹；
%   2. 平台confirmed=true且成员已有confirmed盲区历史：允许进入本步更新，
%      依靠确认直分配继续维护原blind_track_id的影子状态；
%   3. 平台confirmed=true但从未确认属于任何现存盲区航迹：排除该成员，禁止
%      为已经由平台稳定解释的目标再新建20000+盲区ID。
indices = zeros(1, 0);
if isempty(rx_tracks)
    return;
end
tolerance = max(1e-9, 8 * eps(max(1, abs(current_time))));
for rx_index = 1:numel(rx_tracks)
    item = rx_tracks(rx_index);
    if ~isfield(item, 'last_rx_time') || ...
            ~isfinite(item.last_rx_time) || ...
            abs(item.last_rx_time - current_time) > tolerance
        continue;
    end
    platform_confirmed = has_confirmed_platform_member(platform_db, ...
        item.station_id, item.station_track_id);
    blind_history_confirmed = has_confirmed_blind_history( ...
        blind_db, blind_tracks, item.station_id, item.station_track_id);
    if platform_confirmed && ~blind_history_confirmed
        continue;
    end
    indices(end + 1) = rx_index; %#ok<AGROW>
end
if isempty(indices)
    return;
end
identity = [[rx_tracks(indices).station_id]', ...
    [rx_tracks(indices).station_track_id]'];
[~, order] = sortrows(identity, [1, 2]);
indices = indices(order);
end

function tf = has_confirmed_platform_member( ...
        platform_db, station_id, station_track_id)
% HAS_CONFIRMED_PLATFORM_MEMBER 判断复合成员是否已有正式平台确认归属。
%
% 输入平台账本及复合身份；输出逻辑标量。账本为空或只有未确认候选时返回
% false。阶段F只允许confirmed平台关系阻止“无盲区历史的新生”，候选关系
% 不再承担输出所有权。
tf = false;
if isempty(platform_db) || ...
        ~all(isfield(platform_db, ...
        {'station_id', 'station_track_id', 'confirmed'}))
    return;
end
tf = any([platform_db.station_id] == station_id & ...
    [platform_db.station_track_id] == station_track_id & ...
    [platform_db.confirmed]);
end

function tf = has_confirmed_blind_history( ...
        blind_db, blind_tracks, station_id, station_track_id)
% HAS_CONFIRMED_BLIND_HISTORY 判断平台确认成员能否继续维护既有盲区影子航迹。
%
% 输入盲区账本、盲区库及成员复合身份；输出逻辑标量。必须同时存在
% confirmed盲区账本条目和其引用的现存blind_track_id。这样平台已确认成员
% 只能回写原有盲区影子，不能因历史右端已删除而创建新的盲区航迹。
tf = false;
if isempty(blind_db) || isempty(blind_tracks) || ...
        ~all(isfield(blind_db, {'station_id', 'station_track_id', ...
        'blind_track_id', 'confirmed'}))
    return;
end
indices = find([blind_db.station_id] == station_id & ...
    [blind_db.station_track_id] == station_track_id & ...
    [blind_db.confirmed]);
if isempty(indices)
    return;
end
tf = any(ismember([blind_db(indices).blind_track_id], [blind_tracks.id]));
end

function members = make_predicted_members(rx_tracks, indices, association_time)
% MAKE_PREDICTED_MEMBERS 将本步新收到成员统一外推到冻结关联时刻。
%
% 输入：rx_tracks、所选下标和association_time(s)。输出结构数组包含原缓存
% 下标、复合身份、6维预测状态及6×6预测协方差。CV外推只做时间对齐，不是
% 跨站状态融合；协方差使用F*P*F'传播，不混入其他雷达站信息。
% packet_sequence复制接收缓存的实际报文序号；缺失时为0，竞争接口拒绝使用。
template = struct('rx_index', 0, 'station_id', 0, ...
    'station_track_id', 0, 'sample_time', NaN, 'last_rx_time', NaN, ...
    'packet_sequence', 0, ...
    'state', nan(6, 1), 'cov', nan(6), 'source', '', ...
    'target_id_true', -1);
members = repmat(template, numel(indices), 1);
for member_index = 1:numel(indices)
    rx_index = indices(member_index);
    rx = rx_tracks(rx_index);
    [state, covariance] = predict_rx_to_time(rx, association_time);
    members(member_index).rx_index = rx_index;
    members(member_index).station_id = rx.station_id;
    members(member_index).station_track_id = rx.station_track_id;
    members(member_index).sample_time = rx.sample_time;
    if isfield(rx,'last_sequence_number')
        members(member_index).packet_sequence = rx.last_sequence_number;
    end
    members(member_index).last_rx_time = rx.last_rx_time;
    members(member_index).state = state;
    members(member_index).cov = covariance;
    members(member_index).source = rx.source;
    members(member_index).target_id_true = rx.target_id_true;
end
end

function predictions = make_frozen_blind_predictions(blind_tracks, association_time)
% MAKE_FROZEN_BLIND_PREDICTIONS 构造本步所有站共享的只读盲区预测快照。
%
% 输入blind_tracks和统一关联时刻(s)；输出每条blind_track_id对应的6维CV
% 预测状态及协方差。函数不修改正式blind_tracks，确保先处理某站不会改变
% 后续站的关联基准。非法状态保留NaN，代价函数会把相应组合视为不可关联。
template = struct('blind_track_id', 0, 'state', nan(6, 1), 'cov', nan(6), ...
    'status', '', 'primary_station_id', NaN, ...
    'primary_station_track_id', NaN, 'target_id_true', -1, ...
    'platform_owned', false, 'platform_id', NaN);
predictions = repmat(template, numel(blind_tracks), 1);
for track_index = 1:numel(blind_tracks)
    predictions(track_index).blind_track_id = blind_tracks(track_index).id;
    [predictions(track_index).state, predictions(track_index).cov] = ...
        predict_state_to_time(blind_tracks(track_index).state, ...
        blind_tracks(track_index).cov, blind_tracks(track_index).time, ...
        association_time);
    predictions(track_index).status = blind_tracks(track_index).status;
    predictions(track_index).primary_station_id = ...
        blind_tracks(track_index).primary_station_id;
    predictions(track_index).primary_station_track_id = ...
        blind_tracks(track_index).primary_station_track_id;
    predictions(track_index).target_id_true = ...
        blind_tracks(track_index).target_id_true;
    predictions(track_index).platform_owned = ...
        logical(blind_tracks(track_index).platform_owned);
    predictions(track_index).platform_id = blind_tracks(track_index).platform_id;
end
end

function [association_db, summary] = ...
        revalidate_confirmed_blind_associations(association_db, members, ...
        frozen_tracks, current_time, options)
% REVALIDATE_CONFIRMED_BLIND_ASSOCIATIONS 复核并打破异常盲区确认直分配。
%
% 职责：
%   在confirmed盲区关系进入强制分配列表之前，只对本步确有新报文且右端
%   盲区航迹仍存在的三元关系执行持续复核。健康关系继续直分配；第一次软
%   异常进入suspect并容忍一份报文；连续软异常或任一硬异常在当前步分配前
%   解除确认、清空M/N窗口，使成员立即重新参加普通分配或新生聚类。
%
% 输入：
%   association_db - 盲区成员归属账本；唯一键为(station_id,
%                    station_track_id, blind_track_id)；
%   members        - 本步新到达并统一外推到current_time的地面成员；
%   frozen_tracks  - 使用上一正式盲区状态外推得到的只读预测库；
%   current_time   - 当前体系处理时刻，单位s；
%   options        - 已归一化blind_assoc配置，包含软/硬6维门限、硬位置门限
%                    和连续软异常次数。
%
% 输出：
%   association_db - 已更新健康状态及必要降级的账本；
%   summary        - 本步checked/suspect/break统计和逐关系轻量事件。
%
% 阶段边界：
%   - 使用冻结的“上一盲区状态预测”，而不是先用当前成员改写航迹后再比较，
%     防止同一报文自己证明自己一致；
%   - 本阶段不改变首次gate_threshold_6d、M/N、新生聚类、最佳/次优选择、
%     多站一致性或主来源策略；
%   - 没有新报文或右端已删除时不猜测异常，继续交给既有超时生命周期处理；
%   - 在线决策不读取target_id_true。
summary = struct('checked_count', 0, 'suspect_count', 0, ...
    'break_count', 0, 'hard_break_count', 0, ...
    'soft_break_count', 0, ...
    'events', repmat(blind_revalidation_event_template(), 0, 1));
if isempty(association_db) || isempty(members) || isempty(frozen_tracks)
    return;
end

confirmed_indices = find([association_db.confirmed]);
for entry_index = confirmed_indices
    entry = association_db(entry_index);
    member_index = find_member_index(members, ...
        entry.station_id, entry.station_track_id);
    track_index = find([frozen_tracks.blind_track_id] == ...
        entry.blind_track_id, 1, 'first');
    if isempty(member_index) || isempty(track_index)
        continue;
    end

    member = members(member_index);
    track = frozen_tracks(track_index);
    d2 = association_distance(member.state, member.cov, ...
        track.state, track.cov);
    if numel(member.state) >= 3 && numel(track.state) >= 3
        position_gap_m = norm(member.state(1:3) - track.state(1:3));
    else
        position_gap_m = Inf;
    end

    event = blind_revalidation_event_template();
    event.station_id = entry.station_id;
    event.station_track_id = entry.station_track_id;
    event.blind_track_id = entry.blind_track_id;
    event.previous_health_state = entry.health_state;
    event.d2 = d2;
    event.position_gap_m = position_gap_m;

    summary.checked_count = summary.checked_count + 1;
    association_db(entry_index).last_validation_time = current_time;
    association_db(entry_index).last_validation_d2 = d2;
    association_db(entry_index).last_position_gap_m = position_gap_m;

    hard_failure = ~isfinite(d2) || ~isfinite(position_gap_m) || ...
        d2 > options.direct_hard_break_gate_6d || ...
        position_gap_m > options.direct_hard_break_position_m;
    if hard_failure
        association_db(entry_index).consecutive_validation_failures = ...
            association_db(entry_index).consecutive_validation_failures + 1;
        if ~isfinite(d2) || ~isfinite(position_gap_m)
            reason = 'nonfinite_revalidation';
        elseif position_gap_m > options.direct_hard_break_position_m
            reason = 'position_hard_limit';
        else
            reason = 'mahalanobis_hard_limit';
        end
        association_db = break_confirmed_blind_relation( ...
            association_db, entry_index, current_time, reason);
        summary.break_count = summary.break_count + 1;
        summary.hard_break_count = summary.hard_break_count + 1;
        event.action = 'broken';
        event.break_reason = reason;
        event.new_health_state = 'broken';
        event.consecutive_validation_failures = ...
            association_db(entry_index).consecutive_validation_failures;
        summary.events(end + 1, 1) = event; %#ok<AGROW>
        continue;
    end

    if d2 <= options.direct_recheck_gate_6d
        association_db(entry_index).health_state = 'confirmed';
        association_db(entry_index).consecutive_validation_failures = 0;
        association_db(entry_index).last_valid_time = current_time;
        event.action = 'maintained';
        event.new_health_state = 'confirmed';
        event.consecutive_validation_failures = 0;
        summary.events(end + 1, 1) = event; %#ok<AGROW>
        continue;
    end

    association_db(entry_index).consecutive_validation_failures = ...
        association_db(entry_index).consecutive_validation_failures + 1;
    if association_db(entry_index).consecutive_validation_failures >= ...
            options.direct_soft_failure_limit
        reason = 'soft_gate_consecutive';
        association_db = break_confirmed_blind_relation( ...
            association_db, entry_index, current_time, reason);
        summary.break_count = summary.break_count + 1;
        summary.soft_break_count = summary.soft_break_count + 1;
        event.action = 'broken';
        event.break_reason = reason;
        event.new_health_state = 'broken';
    else
        association_db(entry_index).health_state = 'suspect';
        summary.suspect_count = summary.suspect_count + 1;
        event.action = 'suspect';
        event.new_health_state = 'suspect';
    end
    event.consecutive_validation_failures = ...
        association_db(entry_index).consecutive_validation_failures;
    summary.events(end + 1, 1) = event; %#ok<AGROW>
end
end

function association_db = break_confirmed_blind_relation( ...
        association_db, entry_index, current_time, reason)
% BREAK_CONFIRMED_BLIND_RELATION 原子化解除一条异常盲区确认关系。
%
% 输入盲区账本、待解除条目下标、当前时刻(s)和稳定原因码；输出仅该三元关系
% 被置为broken、confirmed=false且原M/N窗口清空的账本。条目本身保留，供
% 1 Hz状态诊断解释历史；同一组合日后若重新进入门限，必须重新累计M/N。
%
% 本函数不删除盲区体系航迹、不修改其他站成员、不切换主来源，也不执行
% 航迹拆分；这些行为分别属于既有生命周期和后续升级阶段。
if isempty(association_db) || ~isscalar(entry_index) || ...
        entry_index < 1 || entry_index > numel(association_db) || ...
        entry_index ~= round(entry_index)
    error('update_blind_track_bank:InvalidDirectBreakEntryIndex', ...
        '盲区确认直分配打破函数收到非法账本下标。');
end
if ~(ischar(reason) && ~isempty(reason))
    error('update_blind_track_bank:InvalidDirectBreakReason', ...
        '盲区确认直分配打破原因必须是非空字符向量。');
end
association_db(entry_index).confirmed = false;
association_db(entry_index).window(:) = false;
association_db(entry_index).window_ptr = 1;
association_db(entry_index).health_state = 'broken';
association_db(entry_index).last_update_time = current_time;
association_db(entry_index).last_break_time = current_time;
association_db(entry_index).last_break_reason = reason;
association_db(entry_index).direct_break_count = ...
    association_db(entry_index).direct_break_count + 1;
end

function [assignments, matched_mask] = associate_members_by_station( ...
        members, frozen_tracks, association_db, gate_threshold)
% ASSOCIATE_MEMBERS_BY_STATION 对各雷达站分别执行确认直分配和Hungarian。
%
% 输入：统一时刻成员、冻结盲区预测库、历史归属账本和6维门限。
% 输出：分配结构数组及与members同长的匹配掩码。
%
% 多站约束：每个站独立建立代价矩阵，因此同一冻结盲区航迹可以分别被多个
% 不同站选中；每个单站矩阵内部仍是一对一。同站确认直分配先锁定行列，
% 剩余行列才进入matchpairs。所有站循环只写assignments，不修改冻结库。
assignments = repmat(blind_assignment_template(), 0, 1);
matched_mask = false(numel(members), 1);
if isempty(members) || isempty(frozen_tracks)
    return;
end
station_ids = unique([members.station_id], 'sorted');
for station_id = station_ids
    member_indices = find([members.station_id] == station_id);
    cost = inf(numel(member_indices), numel(frozen_tracks));
    for local_member = 1:numel(member_indices)
        member = members(member_indices(local_member));
        for track_index = 1:numel(frozen_tracks)
            cost(local_member, track_index) = association_distance( ...
                member.state, member.cov, frozen_tracks(track_index).state, ...
                frozen_tracks(track_index).cov);
        end
    end

    forced = confirmed_blind_assignments(association_db, ...
        members(member_indices), frozen_tracks);
    solver_cost = cost;
    if ~isempty(forced)
        solver_cost(forced(:, 1), :) = inf;
        solver_cost(:, forced(:, 2)) = inf;
    end
    if isempty(solver_cost) || ~any(isfinite(solver_cost(:)))
        solved = zeros(0, 2);
    else
        [solved, ~, ~] = matchpairs(solver_cost, gate_threshold + 1);
        if ~isempty(solved)
            accepted = false(size(solved, 1), 1);
            for pair_index = 1:size(solved, 1)
                accepted(pair_index) = ...
                    solver_cost(solved(pair_index, 1), solved(pair_index, 2)) ...
                    <= gate_threshold;
            end
            solved = solved(accepted, :);
        end
    end

    local_pairs = [forced; solved];
    methods = [repmat({'confirmed_direct'}, size(forced, 1), 1); ...
        repmat({'hungarian'}, size(solved, 1), 1)];
    for pair_index = 1:size(local_pairs, 1)
        global_member_index = member_indices(local_pairs(pair_index, 1));
        track_index = local_pairs(pair_index, 2);
        assignment = blind_assignment_template();
        assignment.station_id = members(global_member_index).station_id;
        assignment.station_track_id = ...
            members(global_member_index).station_track_id;
        assignment.blind_track_id = frozen_tracks(track_index).blind_track_id;
        assignment.assignment_method = methods{pair_index};
        assignment.d2 = cost(local_pairs(pair_index, 1), track_index);
        assignments(end + 1, 1) = assignment; %#ok<AGROW>
        matched_mask(global_member_index) = true;
    end
end
end

function assignments = confirmed_blind_assignments(association_db, members, tracks)
% CONFIRMED_BLIND_ASSIGNMENTS 将有效确认归属转换为当前单站矩阵直分配。
%
% 输入：盲区归属账本、当前一个站的成员数组和冻结盲区航迹数组。
% 输出：K×2下标矩阵[成员行,盲区航迹列]。
%
% 只有confirmed=true且两个端点本步都存在的关系才能直分配。异常历史冲突
% 按last_update_time从新到旧选择，并用行列占用保持本矩阵一对一。其他站在
% 独立调用中可以合法选择相同blind_track_id。
assignments = zeros(0, 2);
if isempty(association_db) || isempty(members) || isempty(tracks)
    return;
end
indices = find([association_db.confirmed]);
if isempty(indices)
    return;
end
[~, order] = sort([association_db(indices).last_update_time], 'descend');
indices = indices(order);
member_claimed = false(1, numel(members));
track_claimed = false(1, numel(tracks));
for entry_index = indices
    member_index = find([members.station_id] == ...
        association_db(entry_index).station_id & ...
        [members.station_track_id] == ...
        association_db(entry_index).station_track_id, 1, 'first');
    track_index = find([tracks.blind_track_id] == ...
        association_db(entry_index).blind_track_id, 1, 'first');
    if isempty(member_index) || isempty(track_index) || ...
            member_claimed(member_index) || track_claimed(track_index)
        continue;
    end
    assignments(end + 1, :) = [member_index, track_index]; %#ok<AGROW>
    member_claimed(member_index) = true;
    track_claimed(track_index) = true;
end
end

function [clusters, cluster_count] = cluster_new_blind_members( ...
        members, unmatched_indices, gate_threshold)
% CLUSTER_NEW_BLIND_MEMBERS 对未匹配成员执行确定性的跨站完整一致性聚类。
%
% 输入：全部本步成员、未匹配下标和6维门限。输出cell数组，每个元素保存
% 一个新生簇在members中的下标；cluster_count与非空簇数一致。
%
% 算法：以(station_id,station_track_id)稳定顺序取种子，对尚未使用的其他站
% 候选逐站选择与当前簇全部成员兼容且总距离最小者。每次加入前检查所有
% 两两组合，禁止A-B、B-C兼容而A-C不兼容的链式三目标合并。算法不使用
% source字符串或target_id_true，同站成员永远不能进入同一簇。
clusters = cell(0, 1);
if isempty(unmatched_indices)
    cluster_count = 0;
    return;
end
identity = [[members(unmatched_indices).station_id]', ...
    [members(unmatched_indices).station_track_id]'];
[~, order] = sortrows(identity, [1, 2]);
ordered = unmatched_indices(order);
available = true(size(ordered));
ordered_station_ids = [members(ordered).station_id]';

while any(available)
    seed_position = find(available, 1, 'first');
    cluster = ordered(seed_position);
    available(seed_position) = false;
    candidate_stations = unique(ordered_station_ids(available), 'sorted');
    for station_id = candidate_stations(:)'
        positions = find(available & ordered_station_ids == station_id);
        best_position = [];
        best_cost = Inf;
        for position = positions(:)'
            candidate_index = ordered(position);
            [compatible, total_cost] = member_compatible_with_cluster( ...
                members, candidate_index, cluster, gate_threshold);
            if compatible && (total_cost < best_cost - 1e-12 || ...
                    (abs(total_cost - best_cost) <= 1e-12 && ...
                    members(candidate_index).station_track_id < ...
                    members(ordered(best_position_or_self( ...
                    best_position, position))).station_track_id))
                best_position = position;
                best_cost = total_cost;
            end
        end
        if ~isempty(best_position)
            cluster(end + 1) = ordered(best_position); %#ok<AGROW>
            available(best_position) = false;
        end
    end
    clusters{end + 1, 1} = cluster; %#ok<AGROW>
end
cluster_count = numel(clusters);
end

function position = best_position_or_self(best_position, fallback_position)
% BEST_POSITION_OR_SELF 为聚类平局比较返回已选位置或安全回退位置。
%
% 输入两个正整数位置，其中best_position允许为空；输出非空位置。该小函数
% 只避免MATLAB在短路表达式的后半段对空下标求值，不参与任何关联评分。
if isempty(best_position)
    position = fallback_position;
else
    position = best_position;
end
end

function [compatible, total_cost] = member_compatible_with_cluster( ...
        members, candidate_index, cluster_indices, gate_threshold)
% MEMBER_COMPATIBLE_WITH_CLUSTER 执行新生簇完整两两一致性检查。
%
% 输入候选成员、现有簇和6维门限；输出逻辑兼容标志及候选到簇内全部成员的
% 马氏距离和。任一成员同站或任一距离超门限即拒绝，确保一个簇每站最多一条
% 航迹并阻断链式误合并。
compatible = true;
total_cost = 0;
candidate = members(candidate_index);
for member_index = cluster_indices(:)'
    existing = members(member_index);
    if candidate.station_id == existing.station_id
        compatible = false;
        total_cost = Inf;
        return;
    end
    d2 = association_distance(candidate.state, candidate.cov, ...
        existing.state, existing.cov);
    if ~isfinite(d2) || d2 > gate_threshold
        compatible = false;
        total_cost = Inf;
        return;
    end
    total_cost = total_cost + d2;
end
end

function track = create_tentative_blind_track( ...
        blind_id, members, current_time, member_timeout)
% CREATE_TENTATIVE_BLIND_TRACK 为一个完整一致性新生簇建立唯一体系ID。
%
% 输入：待分配ID、同簇预测成员、当前时刻(s)和成员超时(s)。输出字段完整的
% 1×1盲区航迹。初始主来源只按归一化状态年龄、站号、本站批号确定，不使用
% 雷达站位置或真值。航迹先进入tentative，待成员M/N确认后才正式输出。
scores = zeros(numel(members), 1);
identity = zeros(numel(members), 2);
for index = 1:numel(members)
    scores(index) = normalized_member_age( ...
        members(index).sample_time, current_time, member_timeout);
    identity(index, :) = [members(index).station_id, ...
        members(index).station_track_id];
end
[~, order] = sortrows([scores, identity], [1, 2, 3]);
primary = members(order(1));
track = blind_track_template();
track.id = blind_id;
track.time = current_time;
track.state = primary.state;
track.cov = primary.cov;
track.status = 'tentative';
track.primary_station_id = primary.station_id;
track.primary_station_track_id = primary.station_track_id;
track.primary_since_time = current_time;
track.primary_score = scores(order(1));
track.last_update_time = current_time;
track.target_id_true = primary.target_id_true;
end

function [blind_tracks, association_db] = settle_blind_assignments( ...
        blind_tracks, association_db, assignments, members, current_time, ...
        window_m, window_n)
% SETTLE_BLIND_ASSIGNMENTS 将全部站分配统一写入M/N账本和盲区航迹时间状态。
%
% 输入：正式盲区库/账本、本步分配、统一预测成员、当前时刻(s)及M/N参数。
% 输出：更新后的库和账本。
%
% 每个分配只推入一次true。达到M/N后立即清空同站互斥假设，强制同一成员
% 最多归属一个盲区ID、同一盲区ID对同一站最多接收一个成员。不同站指向同一
% blind_track_id不是冲突。association_count只累计真实新报文分配次数。
for assignment_index = 1:numel(assignments)
    assignment = assignments(assignment_index);
    member_index = find_member_index(members, ...
        assignment.station_id, assignment.station_track_id);
    if isempty(member_index)
        error('update_blind_track_bank:MissingAssignedMember', ...
            '盲区分配引用了本步成员列表中不存在的复合身份。');
    end
    association_db = find_or_create_blind_association( ...
        association_db, assignment, current_time, ...
        members(member_index).sample_time, window_n);
    entry_index = find_blind_association_index(association_db, ...
        assignment.station_id, assignment.station_track_id, ...
        assignment.blind_track_id);
    was_confirmed = logical(association_db(entry_index).confirmed);
    if ~was_confirmed && ...
            strcmp(association_db(entry_index).health_state, 'broken')
        % 打破后的同一份报文可以重新进入普通分配，但它只是新一轮M/N的
        % 第一份证据，不能继续显示为已确认或永久broken。
        association_db(entry_index).health_state = 'tentative';
    end
    association_db(entry_index).last_update_time = current_time;
    association_db(entry_index).last_sample_time = ...
        members(member_index).sample_time;
    association_db(entry_index).association_count = ...
        association_db(entry_index).association_count + 1;
    pointer = association_db(entry_index).window_ptr;
    association_db(entry_index).window(pointer) = true;
    association_db(entry_index).window_ptr = ...
        mod(pointer, window_n) + 1;
    if sum(association_db(entry_index).window) >= window_m
        association_db(entry_index).confirmed = true;
        if ~was_confirmed
            association_db(entry_index).health_state = 'confirmed';
            association_db(entry_index).consecutive_validation_failures = 0;
            association_db(entry_index).last_valid_time = current_time;
        end
        association_db = demote_conflicting_blind_associations( ...
            association_db, entry_index, current_time);
    end
    track_index = find([blind_tracks.id] == assignment.blind_track_id, 1);
    if isempty(track_index)
        error('update_blind_track_bank:MissingAssignedBlindTrack', ...
            '盲区分配引用了blind_tracks中不存在的体系ID。');
    end
    blind_tracks(track_index).last_update_time = current_time;
end
end

function association_db = penalize_unmaintained_blind_hypotheses( ...
        association_db, assignments, members, current_time, window_m, window_n)
% PENALIZE_UNMAINTAINED_BLIND_HYPOTHESES 对本步出现但未维持的旧归属推false。
%
% 输入正式账本、本步最终分配、本步新成员、当前时刻(s)及M/N参数；输出更新
% 账本。只惩罚成员实际出现在本步报文中的假设，成员完全缺报时冻结窗口并由
% member_timeout处理，不能把通信缺报直接当成关联错误。
for entry_index = 1:numel(association_db)
    entry = association_db(entry_index);
    member_present = ~isempty(find_member_index( ...
        members, entry.station_id, entry.station_track_id));
    if ~member_present
        continue;
    end
    pair_matched = false;
    for assignment_index = 1:numel(assignments)
        assignment = assignments(assignment_index);
        if assignment.station_id == entry.station_id && ...
                assignment.station_track_id == entry.station_track_id && ...
                assignment.blind_track_id == entry.blind_track_id
            pair_matched = true;
            break;
        end
    end
    if pair_matched
        continue;
    end
    association_db(entry_index).last_update_time = current_time;
    pointer = association_db(entry_index).window_ptr;
    association_db(entry_index).window(pointer) = false;
    association_db(entry_index).window_ptr = mod(pointer, window_n) + 1;
    if sum(association_db(entry_index).window) < window_m
        association_db(entry_index).confirmed = false;
        if ~strcmp(association_db(entry_index).health_state, 'broken')
            association_db(entry_index).health_state = 'tentative';
            association_db(entry_index).consecutive_validation_failures = 0;
        end
    end
end
end

function association_db = find_or_create_blind_association( ...
        association_db, assignment, current_time, sample_time, window_n)
% FIND_OR_CREATE_BLIND_ASSOCIATION 查找或创建复合成员—盲区体系归属假设。
%
% 输入账本、分配结构、处理/采样时刻(s)和窗口长度N；输出字段顺序稳定的
% 账本。唯一键必须包含station_id、station_track_id和blind_track_id。
if ~isempty(find_blind_association_index(association_db, ...
        assignment.station_id, assignment.station_track_id, ...
        assignment.blind_track_id))
    return;
end
entry = blind_association_entry_template(window_n);
entry.station_id = assignment.station_id;
entry.station_track_id = assignment.station_track_id;
entry.blind_track_id = assignment.blind_track_id;
entry.last_update_time = current_time;
entry.last_sample_time = sample_time;
if isempty(association_db)
    association_db = entry;
else
    association_db(end + 1, 1) = entry;
end
end

function association_db = demote_conflicting_blind_associations( ...
        association_db, winner_index, current_time)
% DEMOTE_CONFLICTING_BLIND_ASSOCIATIONS 强制盲区归属“同站一对一”不变式。
%
% 胜者为本次更新后满足M/N的条目。对同一站，以下任一关系不可共存：
%   1. 同一station_track_id指向不同blind_track_id；
%   2. 不同station_track_id占用同一blind_track_id。
% 冲突失败者取消确认并清空整个窗口，必须重新积累证据。不同站归属同一盲区
% ID是阶段E正式多对一语义，绝不降级。
winner = association_db(winner_index);
for entry_index = 1:numel(association_db)
    if entry_index == winner_index || ...
            association_db(entry_index).station_id ~= winner.station_id
        continue;
    end
    same_member = association_db(entry_index).station_track_id == ...
        winner.station_track_id;
    same_track = association_db(entry_index).blind_track_id == ...
        winner.blind_track_id;
    if ~same_member && ~same_track
        continue;
    end
    association_db(entry_index).confirmed = false;
    association_db(entry_index).window(:) = false;
    association_db(entry_index).window_ptr = 1;
    association_db(entry_index).last_update_time = current_time;
    association_db(entry_index).health_state = 'tentative';
    association_db(entry_index).consecutive_validation_failures = 0;
end
end

function association_db = cleanup_blind_association_db( ...
        association_db, blind_tracks, current_time, timeout)
% CLEANUP_BLIND_ASSOCIATION_DB 删除无右端航迹或超过成员超时的盲区归属假设。
%
% 输入账本、当前盲区库、处理时刻(s)和成员超时(s)；输出清理后账本。平台
% 账本与本账本相互独立，本函数不因平台关联状态删除盲区内部历史。
if isempty(association_db)
    return;
end
alive_ids = [blind_tracks.id];
delete_mask = false(1, numel(association_db));
for entry_index = 1:numel(association_db)
    entry = association_db(entry_index);
    delete_mask(entry_index) = ~ismember(entry.blind_track_id, alive_ids) || ...
        ~isfinite(entry.last_update_time) || ...
        (current_time - entry.last_update_time) > timeout;
end
association_db(delete_mask) = [];
end

function blind_tracks = refresh_blind_tracks(blind_tracks, association_db, ...
        rx_tracks, current_time, member_timeout, state_options)
% REFRESH_BLIND_TRACKS 从有效归属账本重建成员、原始报告、状态和最佳来源。
%
% 输入正式盲区库/账本/接收缓存、当前时刻(s)、成员超时(s)和来源切换配置；
% 输出更新后的盲区库。members及对外贡献只包含confirmed且未超时的归属；
% tentative航迹可用仍有窗口命中的候选成员维持预测，避免确认前状态冻结。
% 阶段F平台接管只控制对外所有权，不再从这里删除平台关联成员，因此被接管
% 航迹可持续维护影子状态。属性按站原样列举，不投票、不平均。
for track_index = 1:numel(blind_tracks)
    track_id = blind_tracks(track_index).id;
    confirmed_entries = active_entries_for_track(association_db, rx_tracks, ...
        track_id, current_time, member_timeout, true);
    candidate_entries = active_entries_for_track(association_db, rx_tracks, ...
        track_id, current_time, member_timeout, false);

    blind_tracks(track_index).members = make_confirmed_members( ...
        confirmed_entries, rx_tracks);
    [sources, reports] = make_blind_sources_and_reports( ...
        confirmed_entries, rx_tracks);
    blind_tracks(track_index).contributing_sources = sources;
    blind_tracks(track_index).datalink_attribute_reports = reports;

    if ~isempty(confirmed_entries)
        blind_tracks(track_index).status = 'confirmed';
        blind_tracks(track_index).ever_confirmed = true;
        source_entries = confirmed_entries;
    else
        if blind_tracks(track_index).ever_confirmed
            blind_tracks(track_index).status = 'coasting';
        else
            blind_tracks(track_index).status = 'tentative';
        end
        source_entries = candidate_entries;
    end

    if isempty(source_entries)
        [blind_tracks(track_index).state, blind_tracks(track_index).cov] = ...
            predict_state_to_time(blind_tracks(track_index).state, ...
            blind_tracks(track_index).cov, blind_tracks(track_index).time, ...
            current_time);
        blind_tracks(track_index).time = current_time;
        blind_tracks(track_index).primary_score = Inf;
        reset = reset_primary_candidate(blind_tracks(track_index));
        blind_tracks(track_index) = reset;
        continue;
    end

    blind_tracks(track_index) = select_and_apply_primary_source( ...
        blind_tracks(track_index), source_entries, rx_tracks, ...
        current_time, member_timeout, state_options);
end
end

function entries = active_entries_for_track(association_db, rx_tracks, ...
        blind_track_id, current_time, timeout, confirmed_only)
% ACTIVE_ENTRIES_FOR_TRACK 选择某盲区ID当前有效的确认或候选归属条目。
%
% confirmed_only=true时仅返回confirmed贡献；false时还允许窗口内至少一个true
% 的候选，用于tentative轨迹预测。成员必须仍在接收缓存且未超时；阶段F中
% 平台所有权不删除盲区内部成员，接管期间继续维护影子状态。结果按站号、
% 本站批号稳定排序。
entries = association_db([]);
for entry_index = 1:numel(association_db)
    entry = association_db(entry_index);
    if entry.blind_track_id ~= blind_track_id
        continue;
    end
    if confirmed_only
        if ~entry.confirmed
            continue;
        end
    elseif ~entry.confirmed && sum(entry.window) == 0
        continue;
    end
    rx_index = find_rx_index(rx_tracks, entry.station_id, entry.station_track_id);
    if isempty(rx_index) || ...
            (current_time - rx_tracks(rx_index).last_rx_time) > timeout
        continue;
    end
    entries(end + 1, 1) = entry; %#ok<AGROW>
end
if isempty(entries)
    return;
end
identity = [[entries.station_id]', [entries.station_track_id]'];
[~, order] = sortrows(identity, [1, 2]);
entries = entries(order);
end

function members = make_confirmed_members(entries, rx_tracks)
% MAKE_CONFIRMED_MEMBERS 把确认归属条目转换为轻量盲区成员列表。
%
% 输入确认账本切片和接收缓存；输出station_id、station_track_id及双时间戳。
% 完整运动状态和属性仍只保存在rx_tracks，避免在两个数据库复制并产生双源。
members = repmat(struct('station_id', 0, 'station_track_id', 0, ...
    'last_sample_time', NaN, 'last_rx_time', NaN), 0, 1);
for entry_index = 1:numel(entries)
    entry = entries(entry_index);
    rx_index = find_rx_index(rx_tracks, entry.station_id, entry.station_track_id);
    if isempty(rx_index)
        continue;
    end
    member = struct('station_id', entry.station_id, ...
        'station_track_id', entry.station_track_id, ...
        'last_sample_time', rx_tracks(rx_index).sample_time, ...
        'last_rx_time', rx_tracks(rx_index).last_rx_time);
    members(end + 1, 1) = member; %#ok<AGROW>
end
end

function [sources, reports] = make_blind_sources_and_reports(entries, rx_tracks)
% MAKE_BLIND_SOURCES_AND_REPORTS 构造稳定排序的盲区多站来源和原始属性列表。
%
% 输入确认归属条目及接收缓存；输出cell列向量sources和字段稳定的报告数组。
% 每站数值原样复制，不做属性投票、平均、补空或最佳来源筛选。
sources = cell(0, 1);
reports = empty_attribute_reports();
for entry_index = 1:numel(entries)
    entry = entries(entry_index);
    rx_index = find_rx_index(rx_tracks, entry.station_id, entry.station_track_id);
    if isempty(rx_index)
        continue;
    end
    rx = rx_tracks(rx_index);
    sources{end + 1, 1} = rx.source; %#ok<AGROW>
    report = attribute_report_template();
    report.station_id = entry.station_id;
    report.station_name = sprintf('ground%d', round(entry.station_id));
    report.station_track_id = entry.station_track_id;
    report.source = rx.source;
    report.sample_time = rx.sample_time;
    report.last_rx_time = rx.last_rx_time;
    report.association_count = entry.association_count;
    report.rcs = rx.rcs;
    report.type_code = rx.type_code;
    report.friendfoe = rx.friendfoe;
    report.military = rx.military;
    reports(end + 1, 1) = report; %#ok<AGROW>
end
end

function track = select_and_apply_primary_source(track, entries, rx_tracks, ...
        current_time, member_timeout, state_options)
% SELECT_AND_APPLY_PRIMARY_SOURCE 选择并应用仅依赖数据链可见信息的最佳来源。
%
% 输入盲区航迹、可用归属条目、接收缓存、当前时刻(s)、超时(s)和滞回配置；
% 输出更新航迹。评分仅为归一化物理状态年龄：
%   score=max(0,current_time-sample_time)/member_timeout。
% 当前主来源仍有效时，候选需至少改善switch_score_margin并在
% switch_confirm_count份“新到达的数据链证据”上连续满足条件才切换；50 Hz主循环
% 对同一份缓存报文的重复刷新不计作新的优胜证据。当前来源失效时立即选择最优
% 候选。完全平局按station_id、station_track_id确定，不读取雷达站位置或
% target_id_true。
candidate_count = numel(entries);
scores = zeros(candidate_count, 1);
identity = zeros(candidate_count, 2);
rx_indices = zeros(candidate_count, 1);
for candidate_index = 1:candidate_count
    entry = entries(candidate_index);
    rx_indices(candidate_index) = find_rx_index( ...
        rx_tracks, entry.station_id, entry.station_track_id);
    rx = rx_tracks(rx_indices(candidate_index));
    scores(candidate_index) = normalized_member_age( ...
        rx.sample_time, current_time, member_timeout);
    identity(candidate_index, :) = ...
        [entry.station_id, entry.station_track_id];
end
[~, order] = sortrows([scores, identity], [1, 2, 3]);
best_index = order(1);
current_index = find(identity(:, 1) == track.primary_station_id & ...
    identity(:, 2) == track.primary_station_track_id, 1, 'first');

if isempty(current_index)
    track = commit_primary_switch(track, entries(best_index), current_time);
    selected_index = best_index;
else
    selected_index = current_index;
    if best_index == current_index
        track = reset_primary_candidate(track);
    elseif scores(best_index) <= ...
            scores(current_index) - state_options.switch_score_margin
        best_entry = entries(best_index);
        best_rx = rx_tracks(rx_indices(best_index));
        best_has_new_evidence = abs(best_rx.last_rx_time - current_time) <= ...
            max(1e-9, 10 * eps(max(1, abs(current_time))));

        % 滞回计数必须按“新报文”而不是按主循环调用次数推进。否则在50 Hz仿真
        % 中，一份刚到达的1 Hz数据链报文会在0.02 s后被重复计算第二次，从而把
        % “连续两包优胜”错误解释成“同一包被处理两帧”。没有新报文时保留既有
        % 候选及其计数，既不虚增，也不把已经取得的一次真实证据无故清零。
        if best_has_new_evidence
            same_pending = track.candidate_primary_station_id == ...
                best_entry.station_id && ...
                track.candidate_primary_station_track_id == ...
                best_entry.station_track_id;
            if same_pending
                track.candidate_primary_count = ...
                    track.candidate_primary_count + 1;
            else
                track.candidate_primary_station_id = best_entry.station_id;
                track.candidate_primary_station_track_id = ...
                    best_entry.station_track_id;
                track.candidate_primary_count = 1;
            end
            if track.candidate_primary_count >= ...
                    state_options.switch_confirm_count
                track = commit_primary_switch(track, best_entry, current_time);
                selected_index = best_index;
            end
        end
    else
        track = reset_primary_candidate(track);
    end
end

selected_rx = rx_tracks(rx_indices(selected_index));
[track.state, track.cov] = predict_rx_to_time(selected_rx, current_time);
track.time = current_time;
track.primary_score = scores(selected_index);
% 真值只在来源已由在线信息选定之后复制，供离线评估；不反馈任何决策。
track.target_id_true = selected_rx.target_id_true;
end

function track = commit_primary_switch(track, entry, current_time)
% COMMIT_PRIMARY_SWITCH 正式提交最佳来源初始化或滞回切换。
%
% 输入盲区航迹、目标归属条目和处理时刻(s)；输出更新航迹。初次建立主来源
% 不计入切换次数，已有有效主来源改为另一复合身份时才累计primary_switch_count。
% 兼容边界：平台确认关系被主动打破后，历史影子盲区航迹可能携带旧版本留下的
% 空主来源字段。只有两个标识均为有限数值标量时才解释为已有主来源；空值、
% NaN或非标量均按首次初始化处理，避免空逻辑量进入&&导致运行中断。
had_primary = isnumeric(track.primary_station_id) && ...
    isscalar(track.primary_station_id) && ...
    isfinite(track.primary_station_id) && ...
    isnumeric(track.primary_station_track_id) && ...
    isscalar(track.primary_station_track_id) && ...
    isfinite(track.primary_station_track_id);
changed = ~had_primary || track.primary_station_id ~= entry.station_id || ...
    track.primary_station_track_id ~= entry.station_track_id;
if had_primary && changed
    track.primary_switch_count = track.primary_switch_count + 1;
end
track.primary_station_id = entry.station_id;
track.primary_station_track_id = entry.station_track_id;
track.primary_since_time = current_time;
track = reset_primary_candidate(track);
end

function track = reset_primary_candidate(track)
% RESET_PRIMARY_CANDIDATE 清空尚未达到连续确认次数的来源切换候选。
%
% 输入/输出均为单条盲区航迹。函数不改变当前正式primary身份、切换次数、
% 状态或时间，只复位候选复合身份和累计次数。
track.candidate_primary_station_id = NaN;
track.candidate_primary_station_track_id = NaN;
track.candidate_primary_count = 0;
end

function [blind_tracks, deleted_ids] = delete_expired_blind_tracks( ...
        blind_tracks, current_time, timeout)
% DELETE_EXPIRED_BLIND_TRACKS 删除长期没有任何归属证据的盲区体系航迹。
%
% 输入盲区库、当前时刻(s)和航迹删除超时(s)；输出保留航迹及被删ID列表。
% 航迹的last_update_time由真实分配更新，不会因50 Hz盲推刷新，因此持续断链
% 可以正确累计到删除门限。ID删除后不回收。
deleted_ids = zeros(1, 0);
if isempty(blind_tracks)
    return;
end
delete_mask = false(1, numel(blind_tracks));
for track_index = 1:numel(blind_tracks)
    delete_mask(track_index) = ...
        ~isfinite(blind_tracks(track_index).last_update_time) || ...
        (current_time - blind_tracks(track_index).last_update_time) > timeout;
end
deleted_ids = [blind_tracks(delete_mask).id];
blind_tracks(delete_mask) = [];
end

function association_db = remove_deleted_blind_associations( ...
        association_db, deleted_ids)
% REMOVE_DELETED_BLIND_ASSOCIATIONS 清除右端盲区体系航迹已删除的账本条目。
%
% 输入账本和被删ID向量；输出清理后账本。空输入静默返回。
if isempty(association_db) || isempty(deleted_ids)
    return;
end
association_db(ismember([association_db.blind_track_id], deleted_ids)) = [];
end

function rx_tracks = refresh_rx_blind_id_mirrors(rx_tracks, association_db, blind_tracks)
% REFRESH_RX_BLIND_ID_MIRRORS 从权威账本重建接收缓存中的盲区ID诊断镜像。
%
% 输入接收缓存、归属账本和当前盲区库；输出仅blind_track_id字段更新的缓存。
% 同一成员若异常残留多个候选，按confirmed、窗口命中、更新时间、较小ID排序
% 选择镜像；该选择不改变正式账本，也不参与后续在线归属决策。
if isempty(rx_tracks)
    return;
end
for rx_index = 1:numel(rx_tracks)
    rx_tracks(rx_index).blind_track_id = NaN;
    if isempty(association_db)
        continue;
    end
    indices = find([association_db.station_id] == ...
        rx_tracks(rx_index).station_id & ...
        [association_db.station_track_id] == ...
        rx_tracks(rx_index).station_track_id & ...
        ismember([association_db.blind_track_id], [blind_tracks.id]));
    if isempty(indices)
        continue;
    end
    ranks = zeros(numel(indices), 4);
    for rank_index = 1:numel(indices)
        entry = association_db(indices(rank_index));
        ranks(rank_index, :) = [-double(entry.confirmed), ...
            -sum(entry.window), -entry.last_update_time, entry.blind_track_id];
    end
    [~, order] = sortrows(ranks, [1, 2, 3, 4]);
    rx_tracks(rx_index).blind_track_id = ...
        association_db(indices(order(1))).blind_track_id;
end
end

function pairs = build_blind_candidate_diagnostics( ...
        members, frozen_tracks, association_db, assignments, gate_threshold)
% BUILD_BLIND_CANDIDATE_DIAGNOSTICS 旁路记录盲区成员的全部候选代价。
%
% 输入：
%   members         - 本步新到达并已外推到统一时刻的站级成员；
%   frozen_tracks   - 关联前冻结的盲区预测，状态单位为[m;m/s]；
%   association_db  - 完成直分配复核后的盲区归属账本；
%   assignments     - 正式算法已经给出的本步分配结果；
%   gate_threshold  - 正式6维马氏距离门限，只用于标注within_gate。
%
% 输出：
%   pairs - 成员—候选盲区航迹的笛卡尔积诊断。包含正式算法已经计算所依据的
%           d2、位置/速度差、候选排序、既有确认关系和最终选择，但不修改候选
%           代价、分配结果、账本或航迹。
%
% 诊断边界：
%   target_id_true_match仅为仿真离线探针，在所有在线判决完成后由现有字段比较
%   得出，绝不参与排序或门限判定。空成员或空盲区库返回字段稳定的空数组。
pairs = repmat(blind_candidate_diagnostic_template(), 0, 1);
if isempty(members) || isempty(frozen_tracks)
    return;
end

for member_index = 1:numel(members)
    costs = inf(numel(frozen_tracks), 1);
    position_gaps = inf(numel(frozen_tracks), 1);
    velocity_gaps = inf(numel(frozen_tracks), 1);
    for track_index = 1:numel(frozen_tracks)
        costs(track_index) = association_distance( ...
            members(member_index).state, members(member_index).cov, ...
            frozen_tracks(track_index).state, frozen_tracks(track_index).cov);
        if all(isfinite(members(member_index).state(1:3))) && ...
                all(isfinite(frozen_tracks(track_index).state(1:3)))
            position_gaps(track_index) = norm( ...
                members(member_index).state(1:3) - ...
                frozen_tracks(track_index).state(1:3));
        end
        if all(isfinite(members(member_index).state(4:6))) && ...
                all(isfinite(frozen_tracks(track_index).state(4:6)))
            velocity_gaps(track_index) = norm( ...
                members(member_index).state(4:6) - ...
                frozen_tracks(track_index).state(4:6));
        end
    end
    [~, order] = sortrows([costs, [frozen_tracks.blind_track_id]'], [1, 2]);
    ranks = zeros(numel(frozen_tracks), 1);
    ranks(order) = 1:numel(order);

    for track_index = 1:numel(frozen_tracks)
        pair = blind_candidate_diagnostic_template();
        pair.member_index = member_index;
        pair.frozen_track_index = track_index;
        pair.station_id = members(member_index).station_id;
        pair.station_track_id = members(member_index).station_track_id;
        pair.member_target_id_true = members(member_index).target_id_true;
        pair.blind_track_id = frozen_tracks(track_index).blind_track_id;
        pair.blind_target_id_true = frozen_tracks(track_index).target_id_true;
        pair.d2 = costs(track_index);
        pair.position_gap_m = position_gaps(track_index);
        pair.velocity_gap_mps = velocity_gaps(track_index);
        pair.rank_for_member = ranks(track_index);
        pair.within_gate = isfinite(costs(track_index)) && ...
            costs(track_index) <= gate_threshold;
        pair.target_id_true_match = ...
            members(member_index).target_id_true > 0 && ...
            frozen_tracks(track_index).target_id_true > 0 && ...
            members(member_index).target_id_true == ...
            frozen_tracks(track_index).target_id_true;

        relation_index = find_blind_association_index(association_db, ...
            pair.station_id, pair.station_track_id, pair.blind_track_id);
        if ~isempty(relation_index)
            pair.relation_confirmed = ...
                logical(association_db(relation_index).confirmed);
            pair.relation_health_state = ...
                association_db(relation_index).health_state;
        end

        if ~isempty(assignments)
            assignment_index = find( ...
                [assignments.station_id] == pair.station_id & ...
                [assignments.station_track_id] == pair.station_track_id & ...
                [assignments.blind_track_id] == pair.blind_track_id, ...
                1, 'first');
            if ~isempty(assignment_index)
                pair.selected = true;
                pair.assignment_method = ...
                    assignments(assignment_index).assignment_method;
            end
        end
        pairs(end + 1, 1) = pair; %#ok<AGROW>
    end
end
end

function diagnostic = build_blind_newborn_cluster_diagnostic( ...
        cluster_index, blind_track_id, members, member_indices)
% BUILD_BLIND_NEWBORN_CLUSTER_DIAGNOSTIC 记录一个新生盲区簇的完整成员一致性。
%
% 输入簇序号、已分配blind_track_id、统一时刻成员和簇成员下标；输出只读
% 诊断，包含复合身份、真值探针以及两两6维/位置/速度距离矩阵。矩阵对角线
% 为0；非法组合保留Inf。函数在正式聚类已经完成后调用，不改变聚类成员。
diagnostic = blind_newborn_cluster_diagnostic_template();
diagnostic.cluster_index = cluster_index;
diagnostic.blind_track_id = blind_track_id;
diagnostic.member_indices = reshape(member_indices, 1, []);
if isempty(member_indices)
    return;
end

selected = members(member_indices);
diagnostic.station_ids = [selected.station_id];
diagnostic.station_track_ids = [selected.station_track_id];
diagnostic.target_ids_true = [selected.target_id_true];
member_count = numel(selected);
diagnostic.pairwise_d2 = zeros(member_count);
diagnostic.pairwise_position_gap_m = zeros(member_count);
diagnostic.pairwise_velocity_gap_mps = zeros(member_count);
for first_index = 1:member_count
    for second_index = first_index + 1:member_count
        d2 = association_distance(selected(first_index).state, ...
            selected(first_index).cov, selected(second_index).state, ...
            selected(second_index).cov);
        position_gap = norm(selected(first_index).state(1:3) - ...
            selected(second_index).state(1:3));
        velocity_gap = norm(selected(first_index).state(4:6) - ...
            selected(second_index).state(4:6));
        diagnostic.pairwise_d2(first_index, second_index) = d2;
        diagnostic.pairwise_d2(second_index, first_index) = d2;
        diagnostic.pairwise_position_gap_m(first_index, second_index) = ...
            position_gap;
        diagnostic.pairwise_position_gap_m(second_index, first_index) = ...
            position_gap;
        diagnostic.pairwise_velocity_gap_mps(first_index, second_index) = ...
            velocity_gap;
        diagnostic.pairwise_velocity_gap_mps(second_index, first_index) = ...
            velocity_gap;
    end
end
diagnostic.max_pairwise_d2 = max(diagnostic.pairwise_d2(:));
diagnostic.max_pairwise_position_gap_m = ...
    max(diagnostic.pairwise_position_gap_m(:));
diagnostic.max_pairwise_velocity_gap_mps = ...
    max(diagnostic.pairwise_velocity_gap_mps(:));
valid_truth = diagnostic.target_ids_true(diagnostic.target_ids_true > 0);
diagnostic.mixed_target_truth = numel(unique(valid_truth)) > 1;
end

function transitions = build_blind_track_transition_diagnostics( ...
        frozen_tracks, blind_tracks, association_db, rx_tracks, ...
        current_time, member_timeout, deleted_ids)
% BUILD_BLIND_TRACK_TRANSITION_DIAGNOSTICS 比较盲区更新前预测与更新后正式状态。
%
% 输入关联前冻结预测、更新后盲区库、正式归属账本、接收缓存、当前时刻(s)、
% 成员超时(s)和删除ID；输出逐blind_track_id值语义诊断。每条记录同时保存
% 更新前预测、更新后状态、最终主来源状态、成员复合身份与真值探针，用于定位
% “同一主来源批号换目标”“主来源切换”“状态直接覆盖”和“删除”事件。
%
% 本函数不使用任何诊断值改变在线状态。action只是对既成结果的事后分类；
% mixed_member_truth和truth_changed均为仿真探针，不参与正式关联或生命周期。
transitions = repmat(blind_track_transition_diagnostic_template(), 0, 1);
for track_index = 1:numel(blind_tracks)
    track = blind_tracks(track_index);
    item = blind_track_transition_diagnostic_template();
    item.time = current_time;
    item.blind_track_id = track.id;
    before_index = find([frozen_tracks.blind_track_id] == track.id, 1, 'first');
    item.existed_before = ~isempty(before_index);
    if item.existed_before
        before = frozen_tracks(before_index);
        item.predicted_state_before = before.state;
        item.predicted_cov_before = before.cov;
        item.status_before = before.status;
        item.primary_station_id_before = before.primary_station_id;
        item.primary_station_track_id_before = ...
            before.primary_station_track_id;
        item.target_id_true_before = before.target_id_true;
    end

    item.final_state = track.state;
    item.final_cov = track.cov;
    item.status_after = track.status;
    item.primary_station_id_after = track.primary_station_id;
    item.primary_station_track_id_after = track.primary_station_track_id;
    item.target_id_true_after = track.target_id_true;
    if item.existed_before && all(isfinite(item.predicted_state_before)) && ...
            all(isfinite(item.final_state))
        item.state_update_position_gap_m = norm( ...
            item.final_state(1:3) - item.predicted_state_before(1:3));
        item.state_update_velocity_gap_mps = norm( ...
            item.final_state(4:6) - item.predicted_state_before(4:6));
    end
    % NaN在正式状态中表示“尚无主来源”。诊断比较必须把NaN→NaN视为未切换，
    % 否则候选航迹的纯滑行会被误报为主来源变化；该比较不参与在线来源选择。
    item.primary_changed = item.existed_before && ...
        (~isequaln(item.primary_station_id_before, ...
            item.primary_station_id_after) || ...
        ~isequaln(item.primary_station_track_id_before, ...
            item.primary_station_track_id_after));
    item.truth_changed = item.existed_before && ...
        item.target_id_true_before > 0 && item.target_id_true_after > 0 && ...
        item.target_id_true_before ~= item.target_id_true_after;

    rx_index = find_rx_index(rx_tracks, track.primary_station_id, ...
        track.primary_station_track_id);
    if ~isempty(rx_index)
        [source_state, source_cov] = predict_rx_to_time( ...
            rx_tracks(rx_index), current_time);
        item.selected_source_state = source_state;
        item.selected_source_cov = source_cov;
        item.selected_source_sample_time = rx_tracks(rx_index).sample_time;
        item.selected_source_last_rx_time = rx_tracks(rx_index).last_rx_time;
        item.selected_source_target_id_true = ...
            rx_tracks(rx_index).target_id_true;
        if all(isfinite(source_state)) && ...
                all(isfinite(item.predicted_state_before))
            item.source_to_prediction_d2 = association_distance( ...
                source_state, source_cov, item.predicted_state_before, ...
                item.predicted_cov_before);
            item.source_to_prediction_position_gap_m = norm( ...
                source_state(1:3) - item.predicted_state_before(1:3));
        end
        if all(isfinite(source_state)) && all(isfinite(item.final_state))
            item.final_to_selected_source_position_gap_m = norm( ...
                item.final_state(1:3) - source_state(1:3));
        end
    end

    entries = active_entries_for_track(association_db, rx_tracks, ...
        track.id, current_time, member_timeout, true);
    item.member_station_ids = zeros(1, numel(entries));
    item.member_station_track_ids = zeros(1, numel(entries));
    item.member_target_ids_true = -ones(1, numel(entries));
    for entry_index = 1:numel(entries)
        item.member_station_ids(entry_index) = entries(entry_index).station_id;
        item.member_station_track_ids(entry_index) = ...
            entries(entry_index).station_track_id;
        member_rx_index = find_rx_index(rx_tracks, ...
            entries(entry_index).station_id, entries(entry_index).station_track_id);
        if ~isempty(member_rx_index)
            item.member_target_ids_true(entry_index) = ...
                rx_tracks(member_rx_index).target_id_true;
        end
    end
    valid_truth = item.member_target_ids_true(item.member_target_ids_true > 0);
    item.mixed_member_truth = numel(unique(valid_truth)) > 1;

    if ~item.existed_before
        item.action = 'newborn';
    elseif item.primary_changed
        item.action = 'primary_switch';
    elseif isempty(entries)
        item.action = 'coast';
    else
        item.action = 'source_refresh';
    end
    transitions(end + 1, 1) = item; %#ok<AGROW>
end

for deleted_index = 1:numel(deleted_ids)
    item = blind_track_transition_diagnostic_template();
    item.time = current_time;
    item.blind_track_id = deleted_ids(deleted_index);
    before_index = find([frozen_tracks.blind_track_id] == ...
        deleted_ids(deleted_index), 1, 'first');
    if ~isempty(before_index)
        before = frozen_tracks(before_index);
        item.existed_before = true;
        item.predicted_state_before = before.state;
        item.predicted_cov_before = before.cov;
        item.status_before = before.status;
        item.primary_station_id_before = before.primary_station_id;
        item.primary_station_track_id_before = ...
            before.primary_station_track_id;
        item.target_id_true_before = before.target_id_true;
    end
    item.action = 'deleted';
    transitions(end + 1, 1) = item; %#ok<AGROW>
end
end

function item = blind_candidate_diagnostic_template()
% BLIND_CANDIDATE_DIAGNOSTIC_TEMPLATE 创建成员—盲区候选诊断模板。
%
% 输出字段均为值类型；索引只指向同一step_diagnostics中的fresh_members和
% frozen_tracks。默认数值表示尚无有效候选，不可作为在线分配输入。
item = struct('member_index', 0, 'frozen_track_index', 0, ...
    'station_id', 0, 'station_track_id', 0, ...
    'member_target_id_true', -1, 'blind_track_id', 0, ...
    'blind_target_id_true', -1, 'd2', Inf, ...
    'position_gap_m', Inf, 'velocity_gap_mps', Inf, ...
    'rank_for_member', 0, 'within_gate', false, ...
    'relation_confirmed', false, 'relation_health_state', '', ...
    'selected', false, 'assignment_method', '', ...
    'target_id_true_match', false);
end

function item = blind_newborn_cluster_diagnostic_template()
% BLIND_NEWBORN_CLUSTER_DIAGNOSTIC_TEMPLATE 创建新生完整一致性簇诊断模板。
%
% 输出包含簇成员下标、复合身份、仿真真值探针和两两距离矩阵；空矩阵表示
% 尚无成员。字段只供离线复盘，不参与新生ID或主来源选择。
item = struct('cluster_index', 0, 'blind_track_id', 0, ...
    'member_indices', zeros(1, 0), 'station_ids', zeros(1, 0), ...
    'station_track_ids', zeros(1, 0), ...
    'target_ids_true', zeros(1, 0), 'pairwise_d2', zeros(0), ...
    'pairwise_position_gap_m', zeros(0), ...
    'pairwise_velocity_gap_mps', zeros(0), ...
    'max_pairwise_d2', 0, 'max_pairwise_position_gap_m', 0, ...
    'max_pairwise_velocity_gap_mps', 0, 'mixed_target_truth', false);
end

function item = blind_track_transition_diagnostic_template()
% BLIND_TRACK_TRANSITION_DIAGNOSTIC_TEMPLATE 创建盲区状态跃迁诊断模板。
%
% 输出保存更新前预测、更新后状态、被选来源及成员身份。NaN表示端点不存在
% 或无法计算；所有字段均为旁路副本，不能被在线算法读取。
item = struct('time', NaN, 'blind_track_id', 0, ...
    'existed_before', false, 'action', '', ...
    'predicted_state_before', nan(6, 1), ...
    'predicted_cov_before', nan(6), 'final_state', nan(6, 1), ...
    'final_cov', nan(6), 'status_before', '', 'status_after', '', ...
    'primary_station_id_before', NaN, ...
    'primary_station_track_id_before', NaN, ...
    'primary_station_id_after', NaN, ...
    'primary_station_track_id_after', NaN, ...
    'primary_changed', false, 'target_id_true_before', -1, ...
    'target_id_true_after', -1, 'truth_changed', false, ...
    'state_update_position_gap_m', NaN, ...
    'state_update_velocity_gap_mps', NaN, ...
    'selected_source_state', nan(6, 1), ...
    'selected_source_cov', nan(6), ...
    'selected_source_sample_time', NaN, ...
    'selected_source_last_rx_time', NaN, ...
    'selected_source_target_id_true', -1, ...
    'source_to_prediction_d2', NaN, ...
    'source_to_prediction_position_gap_m', NaN, ...
    'final_to_selected_source_position_gap_m', NaN, ...
    'member_station_ids', zeros(1, 0), ...
    'member_station_track_ids', zeros(1, 0), ...
    'member_target_ids_true', zeros(1, 0), ...
    'mixed_member_truth', false);
end

function diagnostics = build_blind_step_diagnostics(current_time, members, ...
        assignments, cluster_count, newborn_track_count, deleted_ids, ...
        direct_revalidation_summary, frozen_tracks, candidate_pairs, ...
        newborn_clusters, track_transitions)
% BUILD_BLIND_STEP_DIAGNOSTICS 构造当前步盲区处理的只读轻量摘要。
%
% 输入当前时刻、预测成员、分配、聚类/新生计数、删除ID以及确认直分配
% 复核摘要、冻结预测、全部候选、新生簇和状态跃迁；输出struct。所有数组均为
% 值副本，调用方修改它们不会反向影响正式状态。真值探针仅供离线定位错误，
% 不参与任何在线判决；本结构可按新报文事件独立保存，避免1 Hz快照漏掉过程。
diagnostics = struct( ...
    'association_time', current_time, ...
    'fresh_member_count', numel(members), ...
    'assignment_count', numel(assignments), ...
    'newborn_cluster_count', cluster_count, ...
    'newborn_track_count', newborn_track_count, ...
    'deleted_track_ids', deleted_ids, ...
    'fresh_members', members, ...
    'frozen_tracks', frozen_tracks, ...
    'candidate_pairs', candidate_pairs, ...
    'assignments', assignments, ...
    'newborn_clusters', newborn_clusters, ...
    'track_transitions', track_transitions, ...
    'direct_revalidation', direct_revalidation_summary);
end

function event = blind_revalidation_event_template()
% BLIND_REVALIDATION_EVENT_TEMPLATE 创建单条盲区确认关系复核事件模板。
%
% 输出字段均为轻量标量或字符：三元身份、前后健康状态、6维距离、ECEF位置
% 差(m)、连续异常数、动作和打破原因。该事件只服务运行诊断，不携带真值、
% 完整状态或协方差，也不参与后续在线决策。
event = struct('station_id', 0, 'station_track_id', 0, ...
    'blind_track_id', 0, 'previous_health_state', '', ...
    'new_health_state', '', 'd2', Inf, 'position_gap_m', Inf, ...
    'consecutive_validation_failures', 0, 'action', '', ...
    'break_reason', '');
end

function entry = blind_association_entry_template(window_n)
% BLIND_ASSOCIATION_ENTRY_TEMPLATE 创建字段稳定的盲区归属账本条目。
%
% 输入window_n为M/N逻辑窗口长度；允许0，仅用于生成字段正确的空兼容模板。
% 输出含复合成员身份、盲区ID、M/N状态、时间计数及健康字段；
% relation_epoch/confirmation_reason用于隔离新旧竞争证据和解释建立原因。
% 默认条目为tentative，所有诊断时间和距离使用NaN表示尚未发生。
if ~isnumeric(window_n) || ~isscalar(window_n) || ...
        ~isfinite(window_n) || window_n < 0 || window_n ~= round(window_n)
    error('update_blind_track_bank:InvalidBlindWindowLength', ...
        '盲区归属账本窗口长度必须为非负整数。');
end
entry = struct('station_id', 0, 'station_track_id', 0, ...
    'blind_track_id', 0, 'window', false(1, window_n), ...
    'window_ptr', 1, 'confirmed', false, ...
    'last_update_time', NaN, 'last_sample_time', NaN, ...
    'association_count', 0, 'health_state', 'tentative', ...
    'consecutive_validation_failures', 0, ...
    'last_validation_time', NaN, 'last_valid_time', NaN, ...
    'last_validation_d2', NaN, 'last_position_gap_m', NaN, ...
    'last_break_time', NaN, 'last_break_reason', '', ...
    'direct_break_count', 0, 'relation_epoch', 0, 'confirmation_reason', '');
end

function assignment = blind_assignment_template()
% BLIND_ASSIGNMENT_TEMPLATE 返回一条阶段E本步盲区分配诊断模板。
%
% 输出字段含复合成员身份、blind_track_id、分配方法和6维距离。newborn_cluster
% 的d2固定为0，仅表示其通过完整一致性聚类，不与既有盲区航迹比较。
assignment = struct('station_id', 0, 'station_track_id', 0, ...
    'blind_track_id', 0, 'assignment_method', '', 'd2', Inf);
end

function track = blind_track_template()
% BLIND_TRACK_TEMPLATE 创建与初始化器完全一致的单条盲区体系航迹模板。
%
% 输出1×1 struct。该本地模板用于新生航迹，字段顺序必须与
% init_system_fusion_state.empty_blind_tracks_db保持一致，否则向非空结构体
% 数组追加时MATLAB会报“不同结构体之间进行下标赋值”。
track = struct('id', 0, 'time', NaN, 'state', nan(6, 1), ...
    'cov', nan(6), 'status', '', 'source', 'ground_datalink_fusion', ...
    'contributing_sources', {{}}, ...
    'members', repmat(struct('station_id', 0, 'station_track_id', 0, ...
    'last_sample_time', NaN, 'last_rx_time', NaN), 0, 1), ...
    'datalink_attribute_reports', empty_attribute_reports(), ...
    'primary_station_id', NaN, 'primary_station_track_id', NaN, ...
    'primary_since_time', NaN, 'primary_score', Inf, ...
    'candidate_primary_station_id', NaN, ...
    'candidate_primary_station_track_id', NaN, ...
    'candidate_primary_count', 0, 'primary_switch_count', 0, ...
    'ever_confirmed', false, 'last_update_time', NaN, ...
    'platform_owned', false, 'platform_id', NaN, ...
    'platform_owned_since_time', NaN, ...
    'last_platform_support_time', NaN, ...
    'handover_count', 0, 'recovery_count', 0, ...
    'ownership_status', 'blind', 'target_id_true', -1);
end

function reports = empty_attribute_reports()
% EMPTY_ATTRIBUTE_REPORTS 创建字段稳定的0×1逐站原始属性报告数组。
%
% 输出字段与system_tracks.datalink_attribute_reports正式接口一致。空数组仍
% 保留schema，确保没有活动来源时下游无需猜测字段。
reports = repmat(attribute_report_template(), 0, 1);
end

function report = attribute_report_template()
% ATTRIBUTE_REPORT_TEMPLATE 返回一条未经跨站解释的数据链属性报告模板。
%
% 输出包含复合身份、来源、采样/接收时间、归属次数和四类原始属性：RCS、
% 类型、敌我分类和军民属性。缺失数值使用-1；函数不实施投票、平均或补值。
report = struct('station_id', 0, 'station_name', '', ...
    'station_track_id', 0, 'source', '', 'sample_time', NaN, ...
    'last_rx_time', NaN, 'association_count', 0, 'rcs', -1, ...
    'type_code', -1, 'friendfoe', -1, 'military', -1);
end

function index = find_member_index(members, station_id, station_track_id)
% FIND_MEMBER_INDEX 按复合身份查找本步预测成员下标。
%
% 输入成员数组和站号/本站批号；输出首个匹配下标或空。禁止只比较批号。
index = [];
if isempty(members)
    return;
end
index = find([members.station_id] == station_id & ...
    [members.station_track_id] == station_track_id, 1, 'first');
end

function index = find_rx_index(rx_tracks, station_id, station_track_id)
% FIND_RX_INDEX 按复合身份查找正式接收缓存下标。
%
% 输入接收缓存和站号/本站批号；输出首个匹配下标或空。source字符串及真值
% 字段都不是身份依据。
index = [];
if isempty(rx_tracks)
    return;
end
index = find([rx_tracks.station_id] == station_id & ...
    [rx_tracks.station_track_id] == station_track_id, 1, 'first');
end

function index = find_blind_association_index(association_db, ...
        station_id, station_track_id, blind_track_id)
% FIND_BLIND_ASSOCIATION_INDEX 按三元假设键查找盲区归属账本下标。
%
% 输入账本、复合成员身份和盲区ID；输出首个匹配下标或空。三项缺一不可。
index = [];
if isempty(association_db)
    return;
end
index = find([association_db.station_id] == station_id & ...
    [association_db.station_track_id] == station_track_id & ...
    [association_db.blind_track_id] == blind_track_id, 1, 'first');
end

function score = normalized_member_age(sample_time, current_time, timeout)
% NORMALIZED_MEMBER_AGE 计算只依赖数据链时间戳的最佳来源新鲜度评分。
%
% 输入采样/当前时刻和成员超时，单位均为s；输出非负无量纲分数，越小越新。
% 非法采样时间返回Inf。函数不读取雷达站位置、斜距、原始量测或真值。
if ~isfinite(sample_time) || ~isfinite(current_time) || ...
        ~isfinite(timeout) || timeout <= 0
    score = Inf;
    return;
end
score = max(0, current_time - sample_time) / timeout;
end

function [state, covariance] = predict_rx_to_time(rx, target_time)
% PREDICT_RX_TO_TIME 将一条接收成员的6维状态按CV模型外推到目标时刻。
%
% 输入rx.pos_ecef(m)、rx.vel_ecef(m/s)、rx.cov(6×6)、rx.sample_time(s)和
% target_time(s)；输出6×1状态及6×6协方差。这里只做同一来源时间传播，
% 不引入其他站状态，因此不属于跨站状态融合。
state0 = [rx.pos_ecef(:); rx.vel_ecef(:)];
[state, covariance] = predict_state_to_time( ...
    state0, rx.cov, rx.sample_time, target_time);
end

function [state, covariance] = predict_state_to_time( ...
        state0, covariance0, source_time, target_time)
% PREDICT_STATE_TO_TIME 用6维CV模型传播单一来源状态及协方差。
%
% 输入6×1状态[m,m/s]、6×6协方差、源/目标时刻(s)；输出同维状态和协方差。
% 允许向前或向后做线性时间对齐；不添加跨站信息。非法维度返回NaN，交由
% 关联门限拒绝，避免矩阵越界或伪造默认状态。
state = nan(6, 1);
covariance = nan(6);
if ~isnumeric(state0) || numel(state0) ~= 6 || ...
        ~all(isfinite(state0(:))) || ~isnumeric(covariance0) || ...
        ~isequal(size(covariance0), [6, 6]) || ...
        ~all(isfinite(covariance0(:))) || ~isfinite(source_time) || ...
        ~isfinite(target_time)
    return;
end
dt = target_time - source_time;
transition = [eye(3), dt * eye(3); zeros(3), eye(3)];
state = transition * state0(:);
covariance = transition * covariance0 * transition';
covariance = (covariance + covariance') / 2;
end

function d2 = association_distance(state_a, cov_a, state_b, cov_b)
% ASSOCIATION_DISTANCE 计算两个统一时刻6维状态之间的马氏距离平方。
%
% 输入两组6×1状态和6×6协方差；输出非负标量d2，非法或数值不稳定时为Inf。
% 该距离用于既有盲区关联和新生完整一致性检查，不使用属性或真值。
d2 = Inf;
if numel(state_a) ~= 6 || numel(state_b) ~= 6 || ...
        ~isequal(size(cov_a), [6, 6]) || ~isequal(size(cov_b), [6, 6]) || ...
        ~all(isfinite(state_a(:))) || ~all(isfinite(state_b(:))) || ...
        ~all(isfinite(cov_a(:))) || ~all(isfinite(cov_b(:)))
    return;
end
innovation = state_a(:) - state_b(:);
residual_cov = (cov_a + cov_b);
residual_cov = (residual_cov + residual_cov') / 2;
if rcond(residual_cov) < 1e-12
    inverse_cov = pinv(residual_cov);
    d2 = innovation' * inverse_cov * innovation;
else
    d2 = innovation' * (residual_cov \ innovation);
end
if ~isfinite(d2) || d2 < -1e-9
    d2 = Inf;
else
    d2 = max(0, real(d2));
end
end
