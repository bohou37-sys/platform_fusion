function [blind_tracks, diagnostics] = update_platform_blind_handover( ...
        blind_tracks, blind_association_db, platform_association_db, current_time)
% UPDATE_PLATFORM_BLIND_HANDOVER 结算平台航迹对盲区体系航迹的正式所有权。
%
% =========================================================================
% 一、职责
% =========================================================================
% 本函数是多雷达站、多数据链重构阶段F的所有权状态机。它不重新计算运动
% 关联，而是连接两份已经完成M/N确认的账本：
%
%   blind_link_assoc_db:
%       (station_id, station_track_id) -> blind_track_id
%
%   platform_link_assoc_db:
%       (station_id, station_track_id) -> platform_id
%
% 当且仅当同一个复合数据链成员在两份账本中均confirmed=true时，该成员才
% 构成一条“盲区航迹由平台航迹接管”的正式支持证据。候选平台假设、来源
% 字符串相等、数值批号相等或target_id_true相等均不能触发移交。
%
% =========================================================================
% 二、输入
% =========================================================================
%   blind_tracks           - N×1盲区体系航迹库。每条航迹至少包含id、
%                            platform_owned和platform_id；阶段F新增字段缺失时
%                            本函数会按向后兼容默认值补齐；
%   blind_association_db   - 数据链成员—盲区航迹账本。必需字段：
%                            station_id、station_track_id、blind_track_id、
%                            confirmed；
%   platform_association_db- 数据链成员—平台航迹账本。必需字段：
%                            station_id、station_track_id、platform_id、
%                            confirmed；调用方应先清理不存在平台和超时条目；
%   current_time           - 当前体系融合处理时刻，单位s，必须是有限标量。
%
% =========================================================================
% 三、输出
% =========================================================================
%   blind_tracks - 更新所有权后的盲区航迹库。运动状态、协方差、成员、最佳
%                  来源和属性完全不在本函数修改；
%   diagnostics  - N×1轻量诊断，每条记录包含盲区ID、最终所有权、所有提供
%                  支持的平台ID、支持复合成员、本步事件和冲突标志。诊断只
%                  用于测试与离线分析，不参与后续在线决策。
%
% =========================================================================
% 四、正式状态机
% =========================================================================
%   1. 无确认平台支持：若此前由平台接管，则立即释放并恢复blind所有权；
%   2. 只有一个受支持平台：新接管、维持原接管或从已失去支持的旧平台改接；
%   3. 多个平台同时受支持：
%      - 当前所有者仍在支持集合中：保持当前所有者，不因冲突抖动切换；
%      - 当前无所有者或旧所有者已无支持：保守保持/恢复blind所有权；
%   4. 所有权变化只控制对外发布和贡献投影，不删除blind_track_id。
%
% 冲突策略刻意采用“关联正确性优先”：在证据互相矛盾时允许短期显示多个
% 候选，也不按较小平台ID、真值或最近时刻强行合并两个可能不同的目标。
%
% =========================================================================
% 五、阶段边界
% =========================================================================
% 本函数不修改platform_tracks，不把平台状态写入盲区航迹，不执行CI，不处理
% 属性，不保存文件。盲区影子状态由update_blind_track_bank继续维护；平台
% 继承盲区来源由apply_platform_owned_blind_contributions负责。

validate_handover_inputs( ...
    blind_tracks, blind_association_db, platform_association_db, current_time);
blind_tracks = ensure_handover_fields(blind_tracks);
diagnostics = repmat(handover_diagnostic_template(), numel(blind_tracks), 1);

for track_index = 1:numel(blind_tracks)
    track = blind_tracks(track_index);
    support = confirmed_platform_support_for_blind_track( ...
        track.id, blind_association_db, platform_association_db);
    if isempty(support)
        supported_platform_ids = zeros(1, 0);
    else
        supported_platform_ids = unique([support.platform_id], 'sorted');
    end

    was_owned = logical(track.platform_owned);
    old_platform_id = track.platform_id;
    event = 'none';

    if isempty(supported_platform_ids)
        if was_owned
            track.platform_owned = false;
            track.platform_id = NaN;
            track.platform_owned_since_time = NaN;
            track.recovery_count = track.recovery_count + 1;
            event = 'released_to_blind';
        end
        track.ownership_status = 'blind';

    elseif isscalar(supported_platform_ids)
        supported_id = supported_platform_ids(1);
        if ~was_owned
            track.platform_owned = true;
            track.platform_id = supported_id;
            track.platform_owned_since_time = current_time;
            track.handover_count = track.handover_count + 1;
            event = 'acquired_by_platform';
        elseif old_platform_id ~= supported_id
            % 旧平台已不在当前支持集合中，而另一平台已经获得唯一的双账本
            % 确认，因此允许在同一步完成确定性改接；blind_track_id保持不变。
            track.platform_id = supported_id;
            track.platform_owned_since_time = current_time;
            track.handover_count = track.handover_count + 1;
            event = 'reassigned_platform';
        else
            event = 'maintained_platform';
        end
        track.platform_owned = true;
        track.ownership_status = 'platform';
        track.last_platform_support_time = current_time;

    else
        current_still_supported = was_owned && isfinite(old_platform_id) && ...
            any(supported_platform_ids == old_platform_id);
        if current_still_supported
            % 多平台冲突不能覆盖一个仍有正式证据支持的当前所有者。保持输出
            % 抑制关系，同时将ownership_status标为conflict供诊断和阶段G统计。
            track.platform_owned = true;
            track.platform_id = old_platform_id;
            track.ownership_status = 'conflict';
            track.last_platform_support_time = current_time;
            event = 'conflict_hold_owner';
        else
            if was_owned
                track.recovery_count = track.recovery_count + 1;
                event = 'conflict_release_owner';
            else
                event = 'conflict_no_handover';
            end
            track.platform_owned = false;
            track.platform_id = NaN;
            track.platform_owned_since_time = NaN;
            track.ownership_status = 'conflict';
        end
    end

    blind_tracks(track_index) = track;
    diagnostics(track_index) = make_handover_diagnostic( ...
        track, supported_platform_ids, support, event, current_time);
end
end

function validate_handover_inputs(blind_tracks, blind_db, platform_db, current_time)
% VALIDATE_HANDOVER_INPUTS 校验阶段F所有权结算的顶层结构和关键字段。
%
% 输入为主函数四个同名参数；输出为空。struct数组允许为空，current_time单位
% 为s。字段缺失属于内部schema不一致，直接抛出稳定异常；本函数不根据来源
% 字符串或真值猜测缺失身份，也不修改输入。
if ~isstruct(blind_tracks) || ~isstruct(blind_db) || ~isstruct(platform_db)
    error('update_platform_blind_handover:InvalidInputType', ...
        'blind_tracks、blind_association_db和platform_association_db必须是struct数组。');
end
if ~isnumeric(current_time) || ~isscalar(current_time) || ...
        ~isfinite(current_time)
    error('update_platform_blind_handover:InvalidCurrentTime', ...
        'current_time必须是有限标量秒值。');
end
if ~isempty(blind_tracks) && ~isfield(blind_tracks, 'id')
    error('update_platform_blind_handover:InvalidBlindTracks', ...
        'blind_tracks缺少盲区体系航迹id。');
end
required_blind = {'station_id', 'station_track_id', ...
    'blind_track_id', 'confirmed'};
required_platform = {'station_id', 'station_track_id', ...
    'platform_id', 'confirmed'};
if ~isempty(blind_db) && ~all(isfield(blind_db, required_blind))
    error('update_platform_blind_handover:InvalidBlindLedger', ...
        'blind_association_db缺少阶段F必需复合身份或确认字段。');
end
if ~isempty(platform_db) && ~all(isfield(platform_db, required_platform))
    error('update_platform_blind_handover:InvalidPlatformLedger', ...
        'platform_association_db缺少阶段F必需复合身份或确认字段。');
end
end

function tracks = ensure_handover_fields(tracks)
% ENSURE_HANDOVER_FIELDS 为旧状态补齐阶段F所有权字段并规范化空值。
%
% 输入/输出均为盲区航迹struct数组。该迁移只添加所有权元数据，不改变ID、
% 状态、协方差或成员。正式由init_system_fusion_state创建的新状态已包含全部
% 字段；兼容逻辑用于热加载旧persistent状态和独立单元测试夹具。
if isempty(tracks)
    return;
end
if ~isfield(tracks, 'platform_owned')
    [tracks.platform_owned] = deal(false);
end
if ~isfield(tracks, 'platform_id')
    [tracks.platform_id] = deal(NaN);
end
if ~isfield(tracks, 'platform_owned_since_time')
    [tracks.platform_owned_since_time] = deal(NaN);
end
if ~isfield(tracks, 'last_platform_support_time')
    [tracks.last_platform_support_time] = deal(NaN);
end
if ~isfield(tracks, 'handover_count')
    [tracks.handover_count] = deal(0);
end
if ~isfield(tracks, 'recovery_count')
    [tracks.recovery_count] = deal(0);
end
if ~isfield(tracks, 'ownership_status')
    [tracks.ownership_status] = deal('blind');
end
for index = 1:numel(tracks)
    if isempty(tracks(index).platform_owned)
        tracks(index).platform_owned = false;
    end
    if isempty(tracks(index).platform_id)
        tracks(index).platform_id = NaN;
    end
    if isempty(tracks(index).platform_owned_since_time)
        tracks(index).platform_owned_since_time = NaN;
    end
    if isempty(tracks(index).last_platform_support_time)
        tracks(index).last_platform_support_time = NaN;
    end
    if isempty(tracks(index).handover_count)
        tracks(index).handover_count = 0;
    end
    if isempty(tracks(index).recovery_count)
        tracks(index).recovery_count = 0;
    end
    if isempty(tracks(index).ownership_status)
        tracks(index).ownership_status = 'blind';
    end
end
end

function support = confirmed_platform_support_for_blind_track( ...
        blind_track_id, blind_db, platform_db)
% CONFIRMED_PLATFORM_SUPPORT_FOR_BLIND_TRACK 连接两份确认账本生成移交证据。
%
% 输入盲区体系ID及两份账本；输出按platform_id、station_id、station_track_id
% 排序的支持数组。只有完全相同复合成员在两边都confirmed时才生成记录；
% 重复三元组会去重，target_id_true和source不参与连接。
support = repmat(handover_support_template(), 0, 1);
if isempty(blind_db) || isempty(platform_db)
    return;
end
blind_indices = find([blind_db.blind_track_id] == blind_track_id & ...
    [blind_db.confirmed]);
for blind_index = blind_indices
    blind_entry = blind_db(blind_index);
    platform_indices = find([platform_db.confirmed] & ...
        [platform_db.station_id] == blind_entry.station_id & ...
        [platform_db.station_track_id] == blind_entry.station_track_id);
    for platform_index = platform_indices
        platform_entry = platform_db(platform_index);
        already_present = ~isempty(support) && any( ...
            [support.station_id] == blind_entry.station_id & ...
            [support.station_track_id] == blind_entry.station_track_id & ...
            [support.platform_id] == platform_entry.platform_id);
        if already_present
            continue;
        end
        item = handover_support_template();
        item.station_id = blind_entry.station_id;
        item.station_track_id = blind_entry.station_track_id;
        item.platform_id = platform_entry.platform_id;
        support(end + 1, 1) = item; %#ok<AGROW>
    end
end
if isempty(support)
    return;
end
identity = [[support.platform_id]', [support.station_id]', ...
    [support.station_track_id]'];
[~, order] = sortrows(identity, [1, 2, 3]);
support = support(order);
end

function diagnostics = make_handover_diagnostic( ...
        track, platform_ids, support, event, current_time)
% MAKE_HANDOVER_DIAGNOSTIC 构造一条值语义的平台—盲区所有权诊断记录。
%
% 输入最终盲区航迹、受支持平台ID、支持复合成员、本步事件和时刻(s)；输出
% 字段完整的1×1诊断。数组字段均为副本，修改第三输出不会反向改变正式状态。
diagnostics = handover_diagnostic_template();
diagnostics.time = current_time;
diagnostics.blind_track_id = track.id;
diagnostics.platform_owned = logical(track.platform_owned);
diagnostics.platform_id = track.platform_id;
diagnostics.ownership_status = track.ownership_status;
diagnostics.supported_platform_ids = platform_ids;
diagnostics.support_count = numel(support);
diagnostics.supporting_members = support;
diagnostics.conflict = numel(platform_ids) > 1;
diagnostics.event = event;
diagnostics.handover_count = track.handover_count;
diagnostics.recovery_count = track.recovery_count;
end

function item = handover_support_template()
% HANDOVER_SUPPORT_TEMPLATE 返回一条移交支持复合成员的稳定字段模板。
%
% 输出station_id、station_track_id、platform_id均使用数值标量；0仅为空模板
% 哨兵，正式记录来自两份确认账本。
item = struct('station_id', 0, 'station_track_id', 0, 'platform_id', 0);
end

function item = handover_diagnostic_template()
% HANDOVER_DIAGNOSTIC_TEMPLATE 返回阶段F所有权诊断的稳定空模板。
%
% 输出用于预分配和空结果类型保持；supported_platform_ids是数值行向量，
% supporting_members是0×1结构数组，event='none'表示本步无所有权跃迁。
item = struct('time', NaN, 'blind_track_id', 0, ...
    'platform_owned', false, 'platform_id', NaN, ...
    'ownership_status', 'blind', 'supported_platform_ids', zeros(1, 0), ...
    'support_count', 0, ...
    'supporting_members', repmat(handover_support_template(), 0, 1), ...
    'conflict', false, 'event', 'none', ...
    'handover_count', 0, 'recovery_count', 0);
end
