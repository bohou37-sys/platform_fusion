function [platform_tracks, diagnostics] = ...
        apply_platform_owned_blind_contributions(platform_tracks, blind_tracks)
% APPLY_PLATFORM_OWNED_BLIND_CONTRIBUTIONS 将被接管盲区航迹的来源投影到平台。
%
% =========================================================================
% 一、职责
% =========================================================================
% 阶段F在某条blind_track通过双账本确认归属platform_track后，停止单独发布
% 盲区航迹，但仍需把该盲区航迹的全部“活动确认成员”提供给综合识别。本函数
% 在阶段D直接平台贡献已经重建完成之后，追加盲区传递贡献：
%
%   blind_track.datalink_attribute_reports
%       -> platform_track.datalink_attribute_reports
%       -> platform_track.sensor_batch_bindings
%       -> platform_track.contributing_sources
%
% =========================================================================
% 二、输入
% =========================================================================
%   platform_tracks - 当前平台航迹数组。调用前应已经执行阶段D的直接确认贡献
%                     投影；平台状态、协方差和机载属性由平台模块拥有；
%   blind_tracks    - 盲区体系航迹库。只处理platform_owned=true且platform_id
%                     指向当前平台航迹的记录；只读取其活动确认原始报告。
%
% =========================================================================
% 三、输出
% =========================================================================
%   platform_tracks - 追加间接地面贡献后的平台航迹。函数绝不修改id、time、
%                     pos_ecef、vel_ecef、cov、status、source和sensor_attrs；
%   diagnostics     - 每条已接管盲区航迹一条投影摘要，记录追加、复合身份
%                     去重、同站冲突和所有者平台缺失的数量/站号。
%
% =========================================================================
% 四、冲突与去重规则
% =========================================================================
%   1. 身份去重键始终是(station_id, station_track_id)；
%   2. 同一复合成员已由阶段D直接发布时，不重复追加；
%   3. 同一platform_id若已经直接发布同站另一批号，则直接确认关系优先，
%      盲区传递来源被跳过并记录冲突；
%   4. 不使用source字符串、sensor_id或target_id_true判定目标身份；
%   5. RCS、类型码、IFF码和型号原样复制，不投票、不平均、不补空。
%
% =========================================================================
% 五、阶段边界
% =========================================================================
% 本函数不决定platform_owned，不执行关联、滤波或所有权释放，不从平台状态
% 反向更新盲区航迹。所有权权威来自update_platform_blind_handover。

% 既有run_system_fusion调用方允许用普通数值[]表达“本步没有平台航迹”。
% 空输入没有可解释的业务字段，可安全直接返回；只有非空输入才强制struct，
% 从而同时保持旧接口兼容和正式数据的严格schema校验。
if (~isempty(platform_tracks) && ~isstruct(platform_tracks)) || ...
        (~isempty(blind_tracks) && ~isstruct(blind_tracks))
    error('apply_platform_owned_blind_contributions:InvalidInputType', ...
        '非空platform_tracks和blind_tracks必须是struct数组。');
end
diagnostics = repmat(projection_diagnostic_template(), 0, 1);
if isempty(platform_tracks) || isempty(blind_tracks)
    return;
end
required_blind = {'id', 'platform_owned', 'platform_id', ...
    'datalink_attribute_reports'};
if ~all(isfield(blind_tracks, required_blind))
    error('apply_platform_owned_blind_contributions:InvalidBlindTracks', ...
        'blind_tracks缺少阶段F所有权或逐站原始报告字段。');
end
% 先对整个平台数组统一补齐贡献字段，再进入逐盲区航迹投影。这样即使独立
% 单元测试或旧调用方提供的platform_tracks尚无阶段D新增字段，也不会发生
% “向结构体数组元素赋入不同字段集合”的MATLAB结构不相容错误。
platform_tracks = ensure_platform_contribution_fields(platform_tracks);

for blind_index = 1:numel(blind_tracks)
    blind_track = blind_tracks(blind_index);
    if ~logical(blind_track.platform_owned) || ...
            ~isfinite(blind_track.platform_id)
        continue;
    end
    diagnostic = projection_diagnostic_template();
    diagnostic.blind_track_id = blind_track.id;
    diagnostic.platform_id = blind_track.platform_id;

    platform_index = find([platform_tracks.id] == blind_track.platform_id, ...
        1, 'first');
    if isempty(platform_index)
        diagnostic.owner_missing = true;
        diagnostics(end + 1, 1) = diagnostic; %#ok<AGROW>
        continue;
    end

    reports = blind_track.datalink_attribute_reports;
    if isempty(reports)
        diagnostics(end + 1, 1) = diagnostic; %#ok<AGROW>
        continue;
    end
    validate_blind_reports(reports);
    identity = [[reports.station_id]', [reports.station_track_id]'];
    [~, report_order] = sortrows(identity, [1, 2]);
    reports = reports(report_order);

    for report_index = 1:numel(reports)
        report = reports(report_index);
        existing_reports = ...
            platform_tracks(platform_index).datalink_attribute_reports;
        if isempty(existing_reports)
            same_station = false(1, 0);
        else
            same_station = [existing_reports.station_id] == report.station_id;
        end

        if any(same_station)
            station_reports = existing_reports(same_station);
            exact_member = any([station_reports.station_track_id] == ...
                report.station_track_id);
            if exact_member
                diagnostic.duplicate_count = diagnostic.duplicate_count + 1;
            else
                diagnostic.conflict_count = diagnostic.conflict_count + 1;
                diagnostic.conflict_station_ids(end + 1) = ...
                    report.station_id;
            end
            % 无论是同成员去重还是同站冲突，阶段D直接平台报告均优先，不覆盖
            % 其采样时刻、关联次数或原始属性。
            continue;
        end

        platform_tracks(platform_index).datalink_attribute_reports( ...
            end + 1, 1) = report;
        binding = binding_from_report(report, blind_track.platform_id);
        platform_tracks(platform_index).sensor_batch_bindings( ...
            end + 1, 1) = binding;
        sources = platform_tracks(platform_index).contributing_sources;
        if ~any(strcmp(sources, report.source))
            sources{end + 1, 1} = report.source; %#ok<AGROW>
            platform_tracks(platform_index).contributing_sources = sources;
        end
        diagnostic.appended_count = diagnostic.appended_count + 1;
    end

    platform_tracks(platform_index) = sort_platform_contributions( ...
        platform_tracks(platform_index));
    diagnostic.conflict_station_ids = unique( ...
        diagnostic.conflict_station_ids, 'sorted');
    diagnostics(end + 1, 1) = diagnostic; %#ok<AGROW>
end
end

function tracks = ensure_platform_contribution_fields(tracks)
% ENSURE_PLATFORM_CONTRIBUTION_FIELDS 规范化全部平台航迹的三个可追加贡献字段。
%
% 输入/输出为同一个平台航迹struct数组。函数逐元素补齐类型稳定空值，同时
% 确保整组结构具有相同字段集合；已有字段必须符合正式schema。函数不触碰
% 任何运动状态、平台属性或身份字段。
if isempty(tracks)
    return;
end
for track_index = 1:numel(tracks)
    if ~isfield(tracks, 'datalink_attribute_reports') || ...
            isempty(tracks(track_index).datalink_attribute_reports)
        tracks(track_index).datalink_attribute_reports = ...
            empty_attribute_reports();
    end
    if ~isfield(tracks, 'sensor_batch_bindings') || ...
            isempty(tracks(track_index).sensor_batch_bindings)
        tracks(track_index).sensor_batch_bindings = empty_sensor_bindings();
    end
    if ~isfield(tracks, 'contributing_sources') || ...
            isempty(tracks(track_index).contributing_sources)
        if isfield(tracks, 'source') && ~isempty(tracks(track_index).source)
            tracks(track_index).contributing_sources = ...
                {char(string(tracks(track_index).source))};
        else
            tracks(track_index).contributing_sources = cell(0, 1);
        end
    elseif ischar(tracks(track_index).contributing_sources)
        tracks(track_index).contributing_sources = ...
            cellstr(tracks(track_index).contributing_sources);
    elseif isstring(tracks(track_index).contributing_sources)
        tracks(track_index).contributing_sources = ...
            cellstr(tracks(track_index).contributing_sources(:));
    elseif iscell(tracks(track_index).contributing_sources)
        tracks(track_index).contributing_sources = ...
            tracks(track_index).contributing_sources(:);
    else
        error('apply_platform_owned_blind_contributions:InvalidSources', ...
            '平台contributing_sources无法解释为字符串列表。');
    end
end
end

function validate_blind_reports(reports)
% VALIDATE_BLIND_REPORTS 校验盲区确认成员报告可安全投影到平台接口。
%
% 输入为非空报告struct数组；输出为空。字段缺失直接报错，避免只发布批号却
% 丢失原始属性或时间。具体数值缺失继续保留上游-1/NaN哨兵，不在此补值。
required = {'station_id', 'station_name', 'station_track_id', 'source', ...
    'sample_time', 'last_rx_time', 'association_count', 'rcs', ...
    'type_code', 'friendfoe', 'military'};
if ~isstruct(reports) || ~all(isfield(reports, required))
    error('apply_platform_owned_blind_contributions:InvalidReports', ...
        '盲区datalink_attribute_reports与正式逐站属性接口不一致。');
end
end

function binding = binding_from_report(report, platform_fusion_batch_id)
% BINDING_FROM_REPORT 将一份盲区原始报告转换为正式地面传感器批号绑定。
%
% 输入report的站号/批号来自确认盲区成员；输出sensor_id=6+station_id、
% sensor_batch_id=station_track_id。last_association_time采用报告物理采样时刻
% (s)，association_count保留盲区归属累计次数，不恢复local_track_id飞线。
% platform_fusion_batch_id由已经确认的盲区所有者提供，不使用真值推断。
binding = struct( ...
    'sensor_id', 6 + report.station_id, ...
    'sensor_name', sprintf('ground%d', round(report.station_id)), ...
    'sensor_batch_id', report.station_track_id, ...
    'platform_fusion_batch_id', platform_fusion_batch_id, ...
    'last_association_time', report.sample_time, ...
    'association_count', report.association_count);
end

function track = sort_platform_contributions(track)
% SORT_PLATFORM_CONTRIBUTIONS 对平台地面报告、绑定和来源执行确定性排序去重。
%
% 输入/输出均为单条已富化平台航迹。报告按站号/本站批号排序，绑定按
% sensor_id排序；来源保持平台原来源在前、已有/新增数据链来源首次出现顺序，
% 仅删除完全相同字符串。排序不参与关联决策。
reports = track.datalink_attribute_reports;
if ~isempty(reports)
    identity = [[reports.station_id]', [reports.station_track_id]'];
    [~, order] = sortrows(identity, [1, 2]);
    track.datalink_attribute_reports = reports(order);
end
bindings = track.sensor_batch_bindings;
if ~isempty(bindings)
    [~, order] = sort([bindings.sensor_id]);
    track.sensor_batch_bindings = bindings(order(:));
end
sources = track.contributing_sources(:);
unique_sources = cell(0, 1);
for index = 1:numel(sources)
    source = char(string(sources{index}));
    if ~isempty(source) && ~any(strcmp(unique_sources, source))
        unique_sources{end + 1, 1} = source; %#ok<AGROW>
    end
end
track.contributing_sources = unique_sources;
end

function bindings = empty_sensor_bindings()
% EMPTY_SENSOR_BINDINGS 创建正式6字段传感器批号绑定空数组。
%
% 输出为0×1结构数组，字段顺序与system_tracks.sensor_batch_bindings一致。
bindings = repmat(struct('sensor_id', 0, 'sensor_name', '', ...
    'sensor_batch_id', -1, 'platform_fusion_batch_id', 0, ...
    'last_association_time', NaN, ...
    'association_count', 0), 0, 1);
end

function reports = empty_attribute_reports()
% EMPTY_ATTRIBUTE_REPORTS 创建正式11字段逐站原始属性报告空数组。
%
% 输出为0×1结构数组；全部四项识别属性均为数值型，-1只用于预声明
% “发送端未提供”哨兵，不表示真实传感器报告。
reports = repmat(struct('station_id', 0, 'station_name', '', ...
    'station_track_id', 0, 'source', '', 'sample_time', NaN, ...
    'last_rx_time', NaN, 'association_count', 0, 'rcs', -1, ...
    'type_code', -1, 'friendfoe', -1, 'military', -1), 0, 1);
end

function item = projection_diagnostic_template()
% PROJECTION_DIAGNOSTIC_TEMPLATE 返回阶段F平台贡献投影诊断空模板。
%
% 输出字段分别记录接管关系、成功追加数、复合身份重复数、同站冲突数、冲突
% 站号和平台缺失标志。诊断不保存完整报告，控制体量并避免形成状态副本。
item = struct('blind_track_id', 0, 'platform_id', NaN, ...
    'appended_count', 0, 'duplicate_count', 0, 'conflict_count', 0, ...
    'conflict_station_ids', zeros(1, 0), 'owner_missing', false);
end
