function system_tracks = assemble_blind_system_tracks( ...
    blind_tracks, blind_association_db, platform_association_db, current_time, suppress_conflict)
% ASSEMBLE_BLIND_SYSTEM_TRACKS 从权威盲区体系航迹库构造唯一对外输出。
%
% =========================================================================
% 一、职责
% =========================================================================
% 阶段E以前，run_system_fusion直接遍历rx_link_tracks，每个雷达站成员各输出
% 一条盲区航迹，导致同一真实目标产生多重显示。本函数只遍历已经跨站去重的
% blind_tracks，每个blind_track_id最多构造一条system_track，实现正式的
% “盲区体系航迹库是唯一输出权威源”。
%
% =========================================================================
% 二、输入
% =========================================================================
%   blind_tracks           - update_blind_track_bank维护的盲区体系航迹库；
%   blind_association_db   - 数据链成员—盲区体系航迹归属账本；
%   platform_association_db- 平台关联账本。阶段F为保持公开函数签名以及既有
%                            测试/调用代码兼容而保留该输入，但它不再直接控制
%                            输出抑制；权威来自platform_owned与ownership_status；
%   current_time           - 当前体系融合输出时刻，单位s。
%   suppress_conflict      - 可选逻辑标量，默认true；冲突时仅隐藏输出，不改内部库。
%
% =========================================================================
% 三、输出字段语义
% =========================================================================
%   system_tracks - N×1、12字段结构体数组：
%       id/time/pos_ecef/vel_ecef/cov/status/source/
%       contributing_sources/sensor_attrs/sensor_batch_bindings/
%       datalink_attribute_reports/target_id_true。
%
%   .id                    使用独立20000+盲区体系ID；
%   .source                固定为'ground_datalink_fusion'；
%   .pos_ecef/.vel_ecef/cov完整采用最佳来源的当前时刻预测状态，不执行CI；
%   .contributing_sources  列出全部活动确认数据链成员；
%   .sensor_batch_bindings 地面sensor_id=6+station_id，批号为station_track_id；
%   .datalink_attribute_reports逐站原样列举属性，不投票、不平均、不补值；
%   .sensor_attrs          输出字段完整的空模板，不再把地面属性缝入聚合结构；
%   .target_id_true        只作离线评估探针，已在在线决策完成后由主来源复制。
%
% =========================================================================
% 四、状态与阶段边界
% =========================================================================
% tentative航迹只在内部积累M/N，不对外输出；confirmed和短时coasting可以
% 输出。阶段F只在正式双账本确认后把platform_owned置true，因此平台侧尚处于
% 单帧候选或M/N未确认时，盲区航迹仍正常发布；接管期间只是隐藏输出，内部
% blind_track_id、成员、运动状态和属性仍继续影子维护。平台确认支持消失后，
% 所有权状态机把platform_owned恢复false，本函数将在同一步以原ID重新发布。
% ownership_status='conflict'且抑制开启时暂停独立输出；冲突解除后仍按原ID和
% 生命周期规则决定发布，不强行选择平台所有者，也不复活已删除航迹。
% 函数不读取rx_link_tracks、雷达站坐标或原始量测，不修改输入库，不保存文件。

if nargin<5,suppress_conflict=true;end
assert(islogical(suppress_conflict)&&isscalar(suppress_conflict), ...
    'BlindAssociation:InvalidSuppression','冲突输出抑制必须为逻辑标量。');
if ~isstruct(blind_tracks) || ~isstruct(blind_association_db) || ...
        ~isstruct(platform_association_db)
    error('assemble_blind_system_tracks:InvalidInputType', ...
        '盲区航迹库及两类关联账本必须是struct数组。');
end
if ~isnumeric(current_time) || ~isscalar(current_time) || ...
        ~isfinite(current_time)
    error('assemble_blind_system_tracks:InvalidCurrentTime', ...
        'current_time必须是有限标量秒值。');
end

template = empty_system_track_template();
system_tracks = repmat(template, 0, 1);
if isempty(blind_tracks)
    return;
end

% ID升序使输出在成员加入、退出或来源切换时保持确定性，避免结构体库内部
% 删除压缩造成下游数组顺序随机变化。
[~, order] = sort([blind_tracks.id]);
for ordered_index = order
    track = blind_tracks(ordered_index);
    if ~any(strcmp(track.status, {'confirmed', 'coasting'}))
        continue;
    end
    if isfield(track, 'platform_owned') && logical(track.platform_owned)
        continue;
    end
    if suppress_conflict && isfield(track,'ownership_status') && ...
            strcmp(track.ownership_status,'conflict')
        continue;
    end
    if numel(track.state) ~= 6 || ~all(isfinite(track.state(:))) || ...
            ~isequal(size(track.cov), [6, 6]) || ...
            ~all(isfinite(track.cov(:)))
        continue;
    end

    output = template;
    output.id = track.id;
    output.time = current_time;
    output.pos_ecef = track.state(1:3)';
    output.vel_ecef = track.state(4:6)';
    output.cov = track.cov;
    output.status = track.status;
    output.source = 'ground_datalink_fusion';
    output.contributing_sources = normalize_sources( ...
        track.contributing_sources);
    output.sensor_attrs = empty_sensor_attrs_template();
    output.sensor_batch_bindings = bindings_from_reports( ...
        track.datalink_attribute_reports);
    output.datalink_attribute_reports = track.datalink_attribute_reports;
    output.target_id_true = track.target_id_true;
    system_tracks(end + 1, 1) = output; %#ok<AGROW>
end
end

function sources = normalize_sources(incoming)
% NORMALIZE_SOURCES 将盲区贡献来源规范为稳定cell列向量。
%
% 输入可为空、char、string或cell；输出cell列向量。阶段E正常路径已经按站
% 排序，本函数只处理形状和类型，不解析来源字符串、不推断站号。
if isempty(incoming)
    sources = cell(0, 1);
elseif ischar(incoming)
    sources = {incoming};
elseif isstring(incoming)
    sources = cellstr(incoming(:));
elseif iscell(incoming)
    sources = incoming(:);
else
    error('assemble_blind_system_tracks:InvalidContributingSources', ...
        '盲区contributing_sources必须是char、string或cell。');
end
end

function bindings = bindings_from_reports(reports)
% BINDINGS_FROM_REPORTS 将逐站确认属性报告映射为地面传感器批号绑定。
%
% 输入datalink_attribute_reports；输出0×1或N×1绑定数组。每个站k映射为
% sensor_id=6+k、sensor_name='groundk'，sensor_batch_id严格使用目标在
% 本站航迹库/数据链中的station_track_id。association_count及最近采样时刻
% 从同一确认归属报告复制，不使用原始local_track_id。盲区航迹尚未归属
% 平台融合航迹，因此platform_fusion_batch_id固定为0。
bindings = empty_sensor_bindings();
if isempty(reports)
    return;
end
for report_index = 1:numel(reports)
    report = reports(report_index);
    binding = struct( ...
        'sensor_id', 6 + report.station_id, ...
        'sensor_name', sprintf('ground%d', round(report.station_id)), ...
        'sensor_batch_id', report.station_track_id, ...
        'platform_fusion_batch_id', 0, ...
        'last_association_time', report.sample_time, ...
        'association_count', report.association_count);
    bindings(end + 1, 1) = binding; %#ok<AGROW>
end
if ~isempty(bindings)
    identity = [[bindings.sensor_id]', [bindings.sensor_batch_id]'];
    [~, order] = sortrows(identity, [1, 2]);
    bindings = bindings(order);
end
end

function track = empty_system_track_template()
% EMPTY_SYSTEM_TRACK_TEMPLATE 创建与run_system_fusion白名单一致的单条模板。
%
% 输出1×1十二字段结构体。所有盲区输出通过该模板构造，禁止暴露members、
% primary_*或内部窗口等管理字段，保持平台和盲区system_tracks可安全纵向拼接。
track = struct('id', [], 'time', [], 'pos_ecef', [], ...
    'vel_ecef', [], 'cov', [], 'status', [], 'source', [], ...
    'contributing_sources', [], 'sensor_attrs', [], ...
    'sensor_batch_bindings', empty_sensor_bindings(), ...
    'datalink_attribute_reports', empty_attribute_reports(), ...
    'target_id_true', []);
end

function bindings = empty_sensor_bindings()
% EMPTY_SENSOR_BINDINGS 创建字段稳定的0×1地面/机载通用绑定空数组。
%
% 输出字段与平台级sensor_batch_bindings完全一致，确保空盲区来源也不会造成
% system_tracks结构字段或类型变化。
bindings = repmat(struct('sensor_id', 0, 'sensor_name', '', ...
    'sensor_batch_id', 0, 'platform_fusion_batch_id', 0, ...
    'last_association_time', NaN, ...
    'association_count', 0), 0, 1);
end

function reports = empty_attribute_reports()
% EMPTY_ATTRIBUTE_REPORTS 创建字段稳定的0×1逐站原始属性报告数组。
%
% 输出schema与阶段D平台属性报告相同；阶段E不在本函数中解释任何属性值。
reports = repmat(struct('station_id', 0, 'station_name', '', ...
    'station_track_id', 0, 'source', '', 'sample_time', NaN, ...
    'last_rx_time', NaN, 'association_count', 0, 'rcs', -1, ...
    'type_code', -1, 'friendfoe', -1, 'military', -1), 0, 1);
end

function attrs = empty_sensor_attrs_template()
% EMPTY_SENSOR_ATTRS_TEMPLATE 创建不承载地面属性结论的标准聚合属性空结构。
%
% 输出字段与现有system_tracks.sensor_attrs接口一致。盲区多站RCS、类型、
% 敌我分类和军民属性只发布到datalink_attribute_reports，本模板不进行
% 补空、投票或覆盖。这里保留的机载iff_code属于平台聚合接口，不等同于
% 地面数据链friendfoe，也不应由任何单个地面站覆盖。
attrs = struct( ...
    'radar_info', struct('rcs_meas', -1, 'rcs_confidence', 0, ...
        'target_type_code', -1, 'type_confidence', 0), ...
    'eoir_info', struct('target_type_code', -1, ...
        'type_confidence', 0, 'model_name', ''), ...
    'esm_info', struct('target_type_code', -1, ...
        'type_confidence', 0, 'emitter_type', -1, ...
        'emitter_confidence', 0, 'emitter_id', -1, 'model_name', ''), ...
    'adi_info', struct('altitude_m', -1, 'vertical_rate_ms', -1, ...
        'valid', false), ...
    'tcas_info', struct('altitude_m', -1, 'vertical_rate_ms', -1, ...
        'threat_level', -1, 'valid', false), ...
    'adsb_info', struct('callsign', '', 'aircraft_type', '', ...
        'flight_number', '', 'squawk', '', 'valid', false), ...
    'iff_code', -1);
end
