function fig = System_tracks_analyze(spatial_log_file_path, diagnostic_log_file_path)
% SYSTEM_TRACKS_ANALYZE 在统一页面离线展示平台航迹与盲区航迹。
%
% 职责：
%   读取体系级三维空间快照和状态诊断快照，严格按照体系输出ID重构航迹；
%   在同一三维坐标轴中展示全部平台来源体系航迹与实际盲区体系航迹，并提供
%   两类父复选框、逐航迹子复选、平台航迹真值分段下级复选、真值参考、
%   诊断摘要和三维取景。
%
% 输入：
%   spatial_log_file_path    - 可选，t2tf_3d_spatial_log.mat绝对或相对路径。
%                              省略时读取本脚本所在项目的results目录。
%   diagnostic_log_file_path - 可选，t2tf_state_diagnostics_log.mat路径。省略时
%                              读取空间日志同目录下的同名文件。
%
% 输出：
%   fig - 创建的uifigure句柄。调用方不接收输出时仍正常显示窗口。
%
% 单位、默认和异常行为：
%   位置由ECEF米转换为固定参考点下的ENU米，速度为m/s，时间为s。
%   is_blind_output=false进入“平台航迹”，true进入“盲区航迹”，二者构成有效
%   system_tracks全集。confirmed平台关联只作为平台航迹诊断属性，不再过滤
%   样本。日志缺失、schema不完整或无可展示航迹时显式报错，不按ID阈值猜测。
%
% 阶段边界：
%   本函数只读取离线结果并创建图形，不修改MAT文件，不调用或改变体系关联、
%   盲区聚类、平台融合、站级滤波及仿真算法。target_id_true只用于离线标注。
project_root = fileparts(mfilename('fullpath'));
addpath(genpath(project_root), '-begin');
if nargin < 1 || isempty(spatial_log_file_path)
    spatial_log_file_path = fullfile(project_root, 'results', ...
        't2tf_3d_spatial_log.mat');
end
if nargin < 2 || isempty(diagnostic_log_file_path)
    diagnostic_log_file_path = fullfile(fileparts(spatial_log_file_path), ...
        't2tf_state_diagnostics_log.mat');
end

[spatial_log, diagnostic_logs] = load_system_track_analysis_inputs( ...
    spatial_log_file_path, diagnostic_log_file_path);
[track_db, truth_db, radar_db, summary, snapshot_gap_s] = ...
    build_system_track_analysis_database(spatial_log, diagnostic_logs);
if isempty(track_db)
    error('T2TF:SystemTrackAnalysisEmpty', ...
        '离线日志中没有具有有效位置的“平台航迹”或“盲区航迹”。');
end
fig = create_system_track_analysis_figure(track_db, truth_db, radar_db, ...
    summary, snapshot_gap_s);
end

function [spatial_log, diagnostic_logs] = load_system_track_analysis_inputs( ...
        spatial_log_file_path, diagnostic_log_file_path)
% LOAD_SYSTEM_TRACK_ANALYSIS_INPUTS 读取并验证体系空间日志与状态诊断日志。
%
% 输入：
%   spatial_log_file_path/diagnostic_log_file_path - 两个MAT文件路径；分别应
%   保存t2tf_3d_spatial_log标量struct和t2tf_state_diagnostic_logs结构数组。
%
% 输出：
%   spatial_log    - 含static和snapshots的空间日志；
%   diagnostic_logs - 含current_time、platform_associations、blind_tracks等
%                     字段的诊断快照数组。
%
% 默认/异常与阶段约束：
%   字符串标量会转为char。任一文件不存在、变量名错误或关键字段缺失时显式
%   报错；本函数只执行选择性load，不改写文件，也不根据其他日志推测分类。
spatial_log_file_path = normalize_system_track_path(spatial_log_file_path);
diagnostic_log_file_path = normalize_system_track_path(diagnostic_log_file_path);
if ~exist(spatial_log_file_path, 'file')
    error('T2TF:SystemSpatialLogMissing', ...
        '未找到体系空间日志：%s。', spatial_log_file_path);
end
if ~exist(diagnostic_log_file_path, 'file')
    error('T2TF:SystemDiagnosticLogMissing', ...
        '未找到体系状态诊断日志：%s。', diagnostic_log_file_path);
end

spatial_data = load(spatial_log_file_path, 't2tf_3d_spatial_log');
if ~isfield(spatial_data, 't2tf_3d_spatial_log') || ...
        ~isstruct(spatial_data.t2tf_3d_spatial_log) || ...
        ~isscalar(spatial_data.t2tf_3d_spatial_log)
    error('T2TF:SystemSpatialLogInvalid', ...
        '空间日志缺少标量struct变量t2tf_3d_spatial_log。');
end
spatial_log = spatial_data.t2tf_3d_spatial_log;
if ~isfield(spatial_log, 'static') || ~isfield(spatial_log, 'snapshots') || ...
        ~isstruct(spatial_log.static) || ~isstruct(spatial_log.snapshots) || ...
        ~isfield(spatial_log.static, 'ref_lla')
    error('T2TF:SystemSpatialSchemaInvalid', ...
        '空间日志必须包含static.ref_lla和struct snapshots。');
end

diagnostic_data = load(diagnostic_log_file_path, ...
    't2tf_state_diagnostic_logs');
if ~isfield(diagnostic_data, 't2tf_state_diagnostic_logs') || ...
        ~isstruct(diagnostic_data.t2tf_state_diagnostic_logs)
    error('T2TF:SystemDiagnosticLogInvalid', ...
        '诊断日志缺少struct变量t2tf_state_diagnostic_logs。');
end
diagnostic_logs = diagnostic_data.t2tf_state_diagnostic_logs;
required_fields = {'current_time', 'platform_associations', 'blind_tracks'};
for field_index = 1:numel(required_fields)
    if isempty(diagnostic_logs) || ...
            ~isfield(diagnostic_logs, required_fields{field_index})
        error('T2TF:SystemDiagnosticSchemaInvalid', ...
            '诊断日志缺少字段%s。', required_fields{field_index});
    end
end
end

function path_value = normalize_system_track_path(path_value)
% NORMALIZE_SYSTEM_TRACK_PATH 将文件路径规范化为MATLAB char行向量。
%
% 输入：path_value为char或字符串标量。输出为char路径；其他类型或非标量
% 字符串会显式报错。函数不检查文件存在性、不展开通配符，也不修改路径内容。
if isstring(path_value) && isscalar(path_value)
    path_value = char(path_value);
end
if ~ischar(path_value) || isempty(path_value)
    error('T2TF:SystemTrackPathInvalid', '日志路径必须是非空char或字符串标量。');
end
end

function [track_db, truth_db, radar_db, summary, snapshot_gap_s] = ...
        build_system_track_analysis_database(spatial_log, diagnostic_logs)
% BUILD_SYSTEM_TRACK_ANALYSIS_DATABASE 按体系ID建立穷尽分类的离线航迹库。
%
% 输入：
%   spatial_log     - 空间快照，位置字段单位ECEF m；
%   diagnostic_logs - 算法状态快照，current_time单位s。
%
% 输出：
%   track_db       - 每项对应一个体系ID，含类别、ENU历史、速度、真值标签、
%                    平台关联支持或盲区主成员诊断；
%   truth_db       - 按物理目标ID组织的ENU真值参考轨迹；
%   radar_db       - 静态雷达站ID与ENU位置；
%   summary        - 快照数、平台/盲区航迹与样本数、确认支持样本子统计；
%   snapshot_gap_s - 绘图连续段允许的最大相邻时间间隔，单位s。
%
% 分类与异常约束：
%   每个具有有效位置的system_track都只按is_blind_output二分：false为平台
%   航迹，true为盲区航迹。平台确认关联仅写入逐样本诊断，不过滤平台输出；
%   时间按数值匹配而非数组下标匹配，可处理空间日志多出的初始快照。
snapshots = spatial_log.snapshots;
ref_lla = double(reshape(spatial_log.static.ref_lla(1:3), 1, 3));
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
snapshot_times = system_snapshot_times(snapshots);
snapshot_gap_s = infer_system_snapshot_gap(snapshot_times);
diagnostic_times = double([diagnostic_logs.current_time]);

track_template = struct('key', '', 'id', NaN, 'category', '', ...
    'times', zeros(1, 0), 'enu', zeros(3, 0), ...
    'vel_ecef', zeros(3, 0), 'truth_ids_by_sample', zeros(1, 0), ...
    'sources', {cell(1, 0)}, 'support_labels', {cell(1, 0)}, ...
    'blind_statuses', {cell(1, 0)}, 'blind_primary_labels', {cell(1, 0)}, ...
    'blind_member_counts', zeros(1, 0), ...
    'blind_owned_flags', false(1, 0), 'truth_ids', zeros(1, 0), ...
    'segment_count', 0, 'gap_count', 0, 'max_step_m', NaN, ...
    'max_velocity_change_mps', NaN, 'truth_switch_count', 0);
track_db = repmat(track_template, 0, 1);
track_index_by_key = containers.Map('KeyType', 'char', 'ValueType', 'double');
summary = struct('spatial_snapshot_count', numel(snapshots), ...
    'diagnostic_snapshot_count', numel(diagnostic_logs), ...
    'platform_sample_count', 0, 'blind_sample_count', 0, ...
    'confirmed_platform_sample_count', 0, 'invalid_sample_count', 0, ...
    'platform_track_count', 0, 'blind_track_count', 0, ...
    'total_track_count', 0, 'total_sample_count', 0);

for snapshot_index = 1:numel(snapshots)
    snapshot = snapshots(snapshot_index);
    if ~isfield(snapshot, 'system_tracks') || isempty(snapshot.system_tracks)
        continue;
    end
    sample_time = system_safe_scalar(snapshot, 'time', NaN);
    diagnostic_index = nearest_system_diagnostic_index( ...
        sample_time, diagnostic_times);
    for system_index = 1:numel(snapshot.system_tracks)
        system_track = snapshot.system_tracks(system_index);
        system_id = system_safe_scalar(system_track, 'id', NaN);
        pos_ecef = system_vector3(system_track, 'pos_ecef');
        if ~isfinite(sample_time) || ~isfinite(system_id) || ...
                any(~isfinite(pos_ecef))
            summary.invalid_sample_count = summary.invalid_sample_count + 1;
            continue;
        end
        if ~isfield(system_track, 'is_blind_output')
            error('T2TF:SystemTrackBlindFlagMissing', ...
                't=%.3f s的体系航迹%g缺少is_blind_output，无法穷尽二分类。', ...
                sample_time, system_id);
        end
        blind_flag_value = system_safe_scalar( ...
            system_track, 'is_blind_output', NaN);
        if ~isfinite(blind_flag_value)
            error('T2TF:SystemTrackBlindFlagInvalid', ...
                't=%.3f s的体系航迹%g具有非法is_blind_output。', ...
                sample_time, system_id);
        end
        is_blind = isfinite(blind_flag_value) && blind_flag_value ~= 0;
        if is_blind
            category = 'blind';
            summary.blind_sample_count = summary.blind_sample_count + 1;
            support_label = '';
        else
            support_label = platform_support_label( ...
                diagnostic_logs, diagnostic_index, system_id);
            category = 'platform';
            summary.platform_sample_count = ...
                summary.platform_sample_count + 1;
            if ~isempty(support_label)
                summary.confirmed_platform_sample_count = ...
                    summary.confirmed_platform_sample_count + 1;
            end
        end

        key = sprintf('%s:%0.15g', category, system_id);
        if isKey(track_index_by_key, key)
            track_index = track_index_by_key(key);
        else
            track_db(end + 1, 1) = track_template; %#ok<AGROW>
            track_index = numel(track_db);
            track_index_by_key(key) = track_index;
            track_db(track_index).key = key;
            track_db(track_index).id = system_id;
            track_db(track_index).category = category;
        end

        enu = system_ecef_to_enu(pos_ecef, ref_ecef, ref_lla);
        track_db(track_index).times(end + 1) = sample_time;
        track_db(track_index).enu(:, end + 1) = enu(:);
        track_db(track_index).vel_ecef(:, end + 1) = ...
            system_vector3(system_track, 'vel_ecef');
        track_db(track_index).truth_ids_by_sample(end + 1) = ...
            system_safe_scalar(system_track, 'target_id_true', NaN);
        track_db(track_index).sources{end + 1} = ...
            system_safe_text(system_track, 'source', '未知');
        track_db(track_index).support_labels{end + 1} = support_label;

        if is_blind
            [blind_status, primary_label, member_count, owned_flag] = ...
                blind_track_diagnostic_values(diagnostic_logs, ...
                diagnostic_index, system_id);
        else
            blind_status = '';
            primary_label = '';
            member_count = NaN;
            owned_flag = false;
        end
        track_db(track_index).blind_statuses{end + 1} = blind_status;
        track_db(track_index).blind_primary_labels{end + 1} = primary_label;
        track_db(track_index).blind_member_counts(end + 1) = member_count;
        track_db(track_index).blind_owned_flags(end + 1) = owned_flag;
    end
end

for track_index = 1:numel(track_db)
    track_db(track_index) = finalize_system_track_entry( ...
        track_db(track_index), snapshot_gap_s);
end
track_db = sort_system_track_entries(track_db);
summary.platform_track_count = sum(strcmp({track_db.category}, 'platform'));
summary.blind_track_count = sum(strcmp({track_db.category}, 'blind'));
summary.total_track_count = numel(track_db);
summary.total_sample_count = summary.platform_sample_count + ...
    summary.blind_sample_count;
truth_db = build_system_truth_database(snapshots, ref_ecef, ref_lla, ...
    snapshot_gap_s);
radar_db = build_system_radar_database(spatial_log.static, ...
    ref_ecef, ref_lla);
end

function times = system_snapshot_times(snapshots)
% SYSTEM_SNAPSHOT_TIMES 提取空间快照时间并以NaN表示损坏项。
%
% 输入snapshots为结构数组；输出等长double行向量，单位s。缺少time、非数值
% 或非有限标量时返回NaN。本函数只做schema容错，不重排或补造快照。
times = NaN(1, numel(snapshots));
for index = 1:numel(snapshots)
    times(index) = system_safe_scalar(snapshots(index), 'time', NaN);
end
end

function gap_s = infer_system_snapshot_gap(snapshot_times)
% INFER_SYSTEM_SNAPSHOT_GAP 推断离线折线允许的最大连续快照间隔。
%
% 输入为单位s的空间快照时间；输出gap_s单位s。采用有效正间隔中位数的1.5倍，
% 且不小于1.25 s；数据不足时默认1.5 s。该阈值只控制绘图断线，不改变样本。
valid_times = sort(unique(snapshot_times(isfinite(snapshot_times))));
intervals = diff(valid_times);
intervals = intervals(intervals > 1e-6);
if isempty(intervals)
    gap_s = 1.5;
else
    gap_s = max(1.25, 1.5 * median(intervals));
end
end

function index = nearest_system_diagnostic_index(sample_time, diagnostic_times)
% NEAREST_SYSTEM_DIAGNOSTIC_INDEX 按时间而非数组下标匹配诊断快照。
%
% 输入sample_time和diagnostic_times均为s；输出最近诊断下标。仅当误差不超过
% 0.05 s时有效，否则返回空。该严格容差避免把0.02 s初始空间帧误配到1 s。
index = [];
if ~isfinite(sample_time) || isempty(diagnostic_times)
    return;
end
[distance, candidate] = min(abs(diagnostic_times - sample_time));
if isfinite(distance) && distance <= 0.05
    index = candidate;
end
end

function label = platform_support_label(diagnostic_logs, diagnostic_index, platform_id)
% PLATFORM_SUPPORT_LABEL 汇总同一时刻确认支持某平台航迹的站级复合批号。
%
% 输入诊断数组、可空诊断下标和平台ID；输出如“GR1/批号3，GR2/批号5”的
% 文本。没有同时间confirmed=true匹配时返回空；该结果只作诊断，不影响
% 非盲区样本归入平台航迹，也不会反向改变在线关联融合结果。
label = '';
if isempty(diagnostic_index)
    return;
end
associations = diagnostic_logs(diagnostic_index).platform_associations;
labels = cell(1, 0);
for association_index = 1:numel(associations)
    association = associations(association_index);
    confirmed_value = system_safe_scalar(association, 'confirmed', 0);
    confirmed = isfinite(confirmed_value) && confirmed_value ~= 0;
    candidate_id = system_safe_scalar(association, 'platform_id', NaN);
    if ~confirmed || ~isequal(candidate_id, platform_id)
        continue;
    end
    station_id = system_safe_scalar(association, 'station_id', NaN);
    station_track_id = system_safe_scalar(association, 'station_track_id', NaN);
    if isfinite(station_id) && isfinite(station_track_id)
        labels{end + 1} = sprintf('GR%d/批号%d', ...
            round(station_id), round(station_track_id)); %#ok<AGROW>
    end
end
if ~isempty(labels)
    label = strjoin(unique(labels, 'stable'), '，');
end
end

function [status, primary_label, member_count, owned_flag] = ...
        blind_track_diagnostic_values(diagnostic_logs, diagnostic_index, blind_id)
% BLIND_TRACK_DIAGNOSTIC_VALUES 读取实际盲区输出对应的内部状态摘要。
%
% 输入诊断数组、可空下标和blind_id；输出状态文本、主成员“GR/批号”文本、
% 确认成员数及platform_owned标志。找不到同ID诊断时返回空/NaN/false，仍保留
% 空间日志中已经实际发布的盲区样本，不以诊断缺项否定真实输出。
status = '';
primary_label = '';
member_count = NaN;
owned_flag = false;
if isempty(diagnostic_index)
    return;
end
blind_tracks = diagnostic_logs(diagnostic_index).blind_tracks;
for blind_index = 1:numel(blind_tracks)
    item = blind_tracks(blind_index);
    if ~isequal(system_safe_scalar(item, 'blind_track_id', NaN), blind_id)
        continue;
    end
    status = system_safe_text(item, 'status', '未知');
    member_count = system_safe_scalar(item, 'confirmed_member_count', NaN);
    owned_value = system_safe_scalar(item, 'platform_owned', 0);
    owned_flag = isfinite(owned_value) && owned_value ~= 0;
    station_id = system_safe_scalar(item, 'primary_station_id', NaN);
    station_track_id = system_safe_scalar(item, ...
        'primary_station_track_id', NaN);
    if isfinite(station_id) && isfinite(station_track_id)
        primary_label = sprintf('GR%d/批号%d', ...
            round(station_id), round(station_track_id));
    end
    return;
end
end

function entry = finalize_system_track_entry(entry, snapshot_gap_s)
% FINALIZE_SYSTEM_TRACK_ENTRY 排序单条体系航迹并计算离线诊断指标。
%
% 输入entry为逐快照追加的体系航迹，snapshot_gap_s单位s；输出同一结构，已按
% 时间升序去除重复时刻并填充真值集合、连续段数、间断数、最大相邻位移(m)、
% 最大相邻速度矢量变化(m/s)和连续段内真值切换数。仅统计，不平滑或改点。
[sorted_times, order] = sort(entry.times);
[~, unique_positions] = unique(sorted_times, 'stable');
order = order(unique_positions);
entry.times = entry.times(order);
entry.enu = entry.enu(:, order);
entry.vel_ecef = entry.vel_ecef(:, order);
entry.truth_ids_by_sample = entry.truth_ids_by_sample(order);
entry.sources = entry.sources(order);
entry.support_labels = entry.support_labels(order);
entry.blind_statuses = entry.blind_statuses(order);
entry.blind_primary_labels = entry.blind_primary_labels(order);
entry.blind_member_counts = entry.blind_member_counts(order);
entry.blind_owned_flags = entry.blind_owned_flags(order);
valid_truth = entry.truth_ids_by_sample(isfinite(entry.truth_ids_by_sample) & ...
    entry.truth_ids_by_sample > 0);
entry.truth_ids = unique(valid_truth, 'stable');

if isempty(entry.times)
    return;
end
is_continuous = diff(entry.times) <= snapshot_gap_s;
entry.gap_count = sum(~is_continuous);
entry.segment_count = entry.gap_count + 1;
position_steps = sqrt(sum(diff(entry.enu, 1, 2).^2, 1));
position_steps = position_steps(is_continuous & isfinite(position_steps));
if ~isempty(position_steps)
    entry.max_step_m = max(position_steps);
end
velocity_steps = sqrt(sum(diff(entry.vel_ecef, 1, 2).^2, 1));
velocity_steps = velocity_steps(is_continuous & isfinite(velocity_steps));
if ~isempty(velocity_steps)
    entry.max_velocity_change_mps = max(velocity_steps);
end
truth_pair_valid = isfinite(entry.truth_ids_by_sample(1:end - 1)) & ...
    isfinite(entry.truth_ids_by_sample(2:end));
truth_changed = entry.truth_ids_by_sample(1:end - 1) ~= ...
    entry.truth_ids_by_sample(2:end);
entry.truth_switch_count = sum(is_continuous & truth_pair_valid & truth_changed);
end

function entries = sort_system_track_entries(entries)
% SORT_SYSTEM_TRACK_ENTRIES 按类别和体系ID生成稳定的复选框顺序。
%
% 输入/输出均为track_db结构数组。平台确认输出排在盲区输出之前，各类别内部
% 按数值ID升序；空输入原样返回。排序只影响展示顺序，不改变身份和轨迹内容。
if isempty(entries)
    return;
end
is_blind = strcmp({entries.category}, 'blind');
platform_indices = find(~is_blind);
blind_indices = find(is_blind);
[~, platform_order] = sort([entries(platform_indices).id]);
[~, blind_order] = sort([entries(blind_indices).id]);
entries = entries([platform_indices(platform_order), blind_indices(blind_order)]);
entries = entries(:);
end

function truth_db = build_system_truth_database( ...
        snapshots, ref_ecef, ref_lla, snapshot_gap_s)
% BUILD_SYSTEM_TRUTH_DATABASE 按物理目标ID重构同批空间快照中的真值参考。
%
% 输入空间快照和ECEF→ENU参考，位置单位m；输出含id、times、enu和断线阈值
% 的结构数组。真值只用于离线参照，不参与体系输出分类、重组或异常修正。
template = struct('id', NaN, 'times', zeros(1, 0), ...
    'enu', zeros(3, 0), 'snapshot_gap_s', snapshot_gap_s);
truth_db = repmat(template, 0, 1);
index_by_id = containers.Map('KeyType', 'char', 'ValueType', 'double');
for snapshot_index = 1:numel(snapshots)
    snapshot = snapshots(snapshot_index);
    if ~isfield(snapshot, 'true_targets') || isempty(snapshot.true_targets)
        continue;
    end
    sample_time = system_safe_scalar(snapshot, 'time', NaN);
    for target_index = 1:numel(snapshot.true_targets)
        target = snapshot.true_targets(target_index);
        target_id = system_safe_scalar(target, 'id', NaN);
        pos_ecef = system_vector3(target, 'pos_ecef');
        if ~isfinite(sample_time) || ~isfinite(target_id) || ...
                any(~isfinite(pos_ecef))
            continue;
        end
        key = sprintf('%0.15g', target_id);
        if isKey(index_by_id, key)
            index = index_by_id(key);
        else
            truth_db(end + 1, 1) = template; %#ok<AGROW>
            index = numel(truth_db);
            index_by_id(key) = index;
            truth_db(index).id = target_id;
        end
        truth_db(index).times(end + 1) = sample_time;
        truth_db(index).enu(:, end + 1) = ...
            system_ecef_to_enu(pos_ecef, ref_ecef, ref_lla)';
    end
end
if ~isempty(truth_db)
    [~, order] = sort([truth_db.id]);
    truth_db = truth_db(order);
end
end

function radar_db = build_system_radar_database(static_data, ref_ecef, ref_lla)
% BUILD_SYSTEM_RADAR_DATABASE 转换空间日志中的静态雷达站位置。
%
% 输入static_data及ECEF→ENU参考；输出含id和enu(m)的结构数组。缺少radars或
% 单站坐标损坏时跳过该站并允许主分析继续，雷达站位置仅为可选显示背景。
template = struct('id', NaN, 'enu', NaN(1, 3));
radar_db = repmat(template, 0, 1);
if ~isfield(static_data, 'radars') || isempty(static_data.radars)
    return;
end
for radar_index = 1:numel(static_data.radars)
    radar = static_data.radars(radar_index);
    radar_id = system_safe_scalar(radar, 'id', radar_index);
    pos_ecef = system_vector3(radar, 'pos_ecef');
    if any(~isfinite(pos_ecef))
        continue;
    end
    radar_db(end + 1, 1) = struct('id', radar_id, ...
        'enu', system_ecef_to_enu(pos_ecef, ref_ecef, ref_lla)); %#ok<AGROW>
end
end

function fig = create_system_track_analysis_figure( ...
        track_db, truth_db, radar_db, summary, snapshot_gap_s)
% CREATE_SYSTEM_TRACK_ANALYSIS_FIGURE 创建统一三维页面、复选树和诊断详情区。
%
% 输入为预构建航迹/真值/雷达数据库、统计摘要和断线阈值(s)；输出uifigure。
% 平台和盲区航迹绘制在同一坐标轴，默认各显示第一条；真值仅随当前可见航迹
% 联动，雷达站默认隐藏。交互只切换图元Visible或重算范围，不修改数据。
fig = uifigure('Name', '体系级航迹离线展示（平台 / 盲区）', ...
    'Position', [40, 40, 1520, 900], 'Color', 'w', ...
    'Visible', 'off', 'Tag', 'SystemTracksFigure');
main = uigridlayout(fig, [3, 2], ...
    'RowHeight', {78, '1x', 165}, 'ColumnWidth', {'1x', 350}, ...
    'Padding', [10 10 10 10], 'RowSpacing', 8, 'ColumnSpacing', 8);

summary_panel = uipanel(main, 'Title', '离线分类统计', ...
    'FontWeight', 'bold', 'BackgroundColor', [0.96 0.98 1]);
summary_panel.Layout.Row = 1;
summary_panel.Layout.Column = [1 2];
summary_grid = uigridlayout(summary_panel, [1, 4], ...
    'ColumnWidth', {'1x', '1x', '1x', '1.2x'}, 'Padding', [8 5 8 5]);
create_system_summary_label(summary_grid, 1, '空间 / 诊断快照', ...
    sprintf('%d / %d', summary.spatial_snapshot_count, ...
    summary.diagnostic_snapshot_count), 'SystemSummarySnapshots');
create_system_summary_label(summary_grid, 2, '平台航迹', ...
    sprintf('%d 条 / %d 点（确认支持%d点）', summary.platform_track_count, ...
    summary.platform_sample_count, summary.confirmed_platform_sample_count), ...
    'SystemSummaryPlatform');
create_system_summary_label(summary_grid, 3, '盲区航迹', ...
    sprintf('%d 条 / %d 点', summary.blind_track_count, ...
    summary.blind_sample_count), 'SystemSummaryBlind');
create_system_summary_label(summary_grid, 4, '全部体系输出', ...
    sprintf('%d 条 / %d 点', summary.total_track_count, ...
    summary.total_sample_count), 'SystemSummaryTotal');

plot_panel = uipanel(main, 'BorderType', 'none', ...
    'BackgroundColor', 'w', 'Tag', 'SystemTrackPlotPanel');
plot_panel.Layout.Row = 2;
plot_panel.Layout.Column = 1;
ax = create_system_track_axes(plot_panel, ...
    '体系级航迹（平台航迹与盲区航迹）', 'SystemTrackAxes');

detail_panel = uipanel(main, 'Title', '当前体系航迹诊断摘要', ...
    'FontWeight', 'bold', 'BackgroundColor', [0.98 0.98 0.98]);
detail_panel.Layout.Row = 3;
detail_panel.Layout.Column = 1;
detail_layout = uigridlayout(detail_panel, [1, 1], 'Padding', [6 6 6 6]);
detail_text = uitextarea(detail_layout, 'Editable', 'off', ...
    'FontName', 'Microsoft YaHei UI', 'FontSize', 11, ...
    'Tag', 'SystemTrackDetailText');

control_panel = uipanel(main, 'Title', '体系航迹筛选', ...
    'FontWeight', 'bold', 'BackgroundColor', [0.98 0.98 0.98]);
control_panel.Layout.Row = [2 3];
control_panel.Layout.Column = 2;
platform_indices = find(strcmp({track_db.category}, 'platform'));
blind_indices = find(strcmp({track_db.category}, 'blind'));
control_rows = 8 + numel(track_db) + numel(platform_indices);
row_heights = repmat({26}, 1, control_rows);
row_heights{end} = 105;
controls = uigridlayout(control_panel, [control_rows, 3], ...
    'ColumnWidth', {18, 18, '1x'}, 'RowHeight', row_heights, ...
    'Padding', [7 7 7 7], 'RowSpacing', 2, 'ColumnSpacing', 2, ...
    'Scrollable', 'on', 'Tag', 'SystemTrackControls');

truth_groups = create_system_truth_graphics(ax, truth_db);
radar_handles = create_system_radar_graphics(ax, radar_db);
graphic_groups = create_system_track_graphics( ...
    ax, track_db, snapshot_gap_s, detail_text);

control_row = 1;
focus_button = uibutton(controls, 'Text', '聚焦当前可见航迹', ...
    'FontWeight', 'bold', 'Tag', 'SystemFocusVisibleButton');
focus_button.Layout.Row = control_row;
focus_button.Layout.Column = [1 3];
control_row = control_row + 1;
global_button = uibutton(controls, 'Text', '显示全局范围', ...
    'Tag', 'SystemFullViewButton');
global_button.Layout.Row = control_row;
global_button.Layout.Column = [1 3];
control_row = control_row + 1;
clear_button = uibutton(controls, 'Text', '全部关闭', ...
    'Tag', 'SystemClearSelectionButton');
clear_button.Layout.Row = control_row;
clear_button.Layout.Column = [1 3];

control_row = control_row + 1;
platform_parent = uicheckbox(controls, ...
    'Text', sprintf('平台航迹（%d条）', numel(platform_indices)), ...
    'Value', ~isempty(platform_indices), 'FontWeight', 'bold', ...
    'FontColor', [0.05 0.35 0.72], 'Tag', 'SystemPlatformParent');
platform_parent.Layout.Row = control_row;
platform_parent.Layout.Column = [1 3];
if isempty(platform_indices), platform_parent.Enable = 'off'; end

child_boxes = gobjects(numel(track_db), 1);
truth_segment_boxes = gobjects(numel(track_db), 1);
for entry_index = 1:numel(track_db)
    if ~isempty(blind_indices) && entry_index == blind_indices(1)
        control_row = control_row + 1;
        blind_parent = uicheckbox(controls, ...
            'Text', sprintf('盲区航迹（%d条）', numel(blind_indices)), ...
            'Value', true, 'FontWeight', 'bold', ...
            'FontColor', [0.63 0.05 0.78], 'Tag', 'SystemBlindParent');
        blind_parent.Layout.Row = control_row;
        blind_parent.Layout.Column = [1 3];
    end
    control_row = control_row + 1;
    branch = uilabel(controls, 'Text', '└', ...
        'HorizontalAlignment', 'right', 'FontColor', [0.5 0.5 0.5]);
    branch.Layout.Row = control_row;
    branch.Layout.Column = 1;
    is_first_platform = ~isempty(platform_indices) && ...
        entry_index == platform_indices(1);
    is_first_blind = ~isempty(blind_indices) && ...
        entry_index == blind_indices(1);
    default_visible = is_first_platform || is_first_blind;
    child_boxes(entry_index) = uicheckbox(controls, ...
        'Text', system_track_checkbox_text(track_db(entry_index)), ...
        'Value', default_visible, ...
        'FontColor', graphic_groups(entry_index).color, ...
        'Tag', 'SystemTrackChild', ...
        'UserData', struct('category', track_db(entry_index).category, ...
        'id', track_db(entry_index).id));
    child_boxes(entry_index).Layout.Row = control_row;
    child_boxes(entry_index).Layout.Column = [2 3];
    if strcmp(track_db(entry_index).category, 'platform')
        control_row = control_row + 1;
        nested_branch = uilabel(controls, 'Text', '└', ...
            'HorizontalAlignment', 'right', ...
            'FontColor', [0.62 0.62 0.62]);
        nested_branch.Layout.Row = control_row;
        nested_branch.Layout.Column = 2;
        truth_segment_boxes(entry_index) = uicheckbox(controls, ...
            'Text', '分段展示真值', ...
            'Tooltip', ['按体系输出逐帧保存的真值分段着色，并在每段起点' ...
            '标注P批号→T编号。'], ...
            'Value', false, 'FontColor', [0.20 0.35 0.50], ...
            'Tag', 'SystemPlatformTruthSegmentsChild', ...
            'UserData', struct('category', 'platform', ...
            'id', track_db(entry_index).id, ...
            'truth_ids', track_db(entry_index).truth_ids));
        truth_segment_boxes(entry_index).Layout.Row = control_row;
        truth_segment_boxes(entry_index).Layout.Column = 3;
        if isempty(graphic_groups(entry_index).truth_segment_handles)
            truth_segment_boxes(entry_index).Enable = 'off';
            truth_segment_boxes(entry_index).Tooltip = ...
                '没有可用的逐帧真值序列，无法进行真值分段展示。';
        end
    end
    apply_system_track_display_mode(default_visible, false, ...
        graphic_groups(entry_index));
end
if isempty(blind_indices)
    control_row = control_row + 1;
    blind_parent = uicheckbox(controls, ...
        'Text', '盲区航迹（0条）', 'Value', false, ...
        'Enable', 'off', 'FontWeight', 'bold', ...
        'FontColor', [0.63 0.05 0.78], 'Tag', 'SystemBlindParent');
    blind_parent.Layout.Row = control_row;
    blind_parent.Layout.Column = [1 3];
end

control_row = control_row + 1;
truth_box = uicheckbox(controls, 'Text', '显示所选航迹对应的物理真值', ...
    'Value', true, 'Tag', 'SystemTruthToggle');
truth_box.Layout.Row = control_row;
truth_box.Layout.Column = [1 3];
control_row = control_row + 1;
radar_box = uicheckbox(controls, 'Text', '显示雷达站位置', ...
    'Value', false, 'Tag', 'SystemRadarToggle');
radar_box.Layout.Row = control_row;
radar_box.Layout.Column = [1 3];
control_row = control_row + 1;
description = uilabel(controls, 'WordWrap', 'on', ...
    'Text', ['实线为平台航迹，虚线为盲区航迹，两类共同构成体系输出全集。' ...
    '平台航迹下级“分段展示真值”只切换离线显示颜色，并在段首标注P→T。' ...
    '平台航迹是否具有确认数据链关联仅在详情中说明，不影响类别。航迹始终' ...
    '按体系ID组织，输出缺失或ID消失期间不跨空档连线。'], ...
    'FontColor', [0.32 0.32 0.32]);
description.Layout.Row = control_row;
description.Layout.Column = [1 3];

% 全部控件创建后再绑定回调，确保回调取得的是完整兄弟复选框集合。
platform_parent.ValueChangedFcn = @(src, event) ...
    set_system_category_children(src, platform_indices, child_boxes, ...
    truth_segment_boxes, graphic_groups, truth_box, truth_groups, track_db);
blind_parent.ValueChangedFcn = @(src, event) ...
    set_system_category_children(src, blind_indices, child_boxes, ...
    truth_segment_boxes, graphic_groups, truth_box, truth_groups, track_db);
for entry_index = 1:numel(track_db)
    if strcmp(track_db(entry_index).category, 'platform')
        parent_box = platform_parent;
        sibling_indices = platform_indices;
    else
        parent_box = blind_parent;
        sibling_indices = blind_indices;
    end
    child_boxes(entry_index).ValueChangedFcn = @(src, event) ...
        set_system_track_child(src, entry_index, graphic_groups, ...
        track_db, detail_text, parent_box, sibling_indices, child_boxes, ...
        truth_segment_boxes, truth_box, truth_groups);
    if strcmp(track_db(entry_index).category, 'platform')
        track_box = child_boxes(entry_index);
        segment_group = graphic_groups(entry_index);
        truth_segment_boxes(entry_index).ValueChangedFcn = @(src, event) ...
            set_system_platform_truth_segment_mode( ...
            src, track_box, segment_group);
    end
end
truth_box.ValueChangedFcn = @(src, event) refresh_system_truth_visibility( ...
    src, truth_groups, child_boxes, track_db);
radar_box.ValueChangedFcn = @(src, event) ...
    set_system_graphics_visible(radar_handles, logical(src.Value));
clear_button.ButtonPushedFcn = @(src, event) clear_system_track_selection( ...
    child_boxes, [platform_parent, blind_parent], graphic_groups, ...
    truth_segment_boxes, truth_box, truth_groups, track_db);
focus_button.ButtonPushedFcn = @(src, event) ...
    fit_system_track_view(ax, false);
global_button.ButtonPushedFcn = @(src, event) ...
    fit_system_track_view(ax, true);

refresh_system_truth_visibility(truth_box, truth_groups, child_boxes, track_db);
if ~isempty(platform_indices)
    detail_text.Value = system_track_detail_lines(track_db(platform_indices(1)));
elseif ~isempty(blind_indices)
    detail_text.Value = system_track_detail_lines(track_db(blind_indices(1)));
else
    detail_text.Value = {'没有可展示体系航迹。'};
end
fig.Visible = 'on';
drawnow;
fit_system_track_view(ax, false);
end

function create_system_summary_label(parent, column, title_text, value_text, tag)
% CREATE_SYSTEM_SUMMARY_LABEL 在顶部统计区创建两行文本卡片。
%
% 输入父栅格、列号、标题、值文本和稳定Tag；无输出。所有内容只读，数值来自
% 已完成的离线分类，不触发重新计算。异常空文本按MATLAB默认空标签显示。
card = uipanel(parent, 'BackgroundColor', [0.88 0.93 0.99]);
card.Layout.Column = column;
grid = uigridlayout(card, [2, 1], 'RowHeight', {'1x', '1x'}, ...
    'Padding', [2 2 2 2], 'RowSpacing', 0);
title_label = uilabel(grid, 'Text', title_text, ...
    'HorizontalAlignment', 'center', 'FontWeight', 'bold');
title_label.Layout.Row = 1;
value_label = uilabel(grid, 'Text', value_text, ...
    'HorizontalAlignment', 'center', 'FontSize', 14, ...
    'FontWeight', 'bold', 'Tag', tag);
value_label.Layout.Row = 2;
end

function ax = create_system_track_axes(parent, title_text, tag)
% CREATE_SYSTEM_TRACK_AXES 创建统一样式的体系航迹三维UIAxes。
%
% 输入父容器、标题和Tag；输出UIAxes。坐标为ENU米，固定绘图区比例增强高度
% 可读性，不使用axis equal改变取景；函数只设置显示属性，不创建数据图元。
layout = uigridlayout(parent, [1, 1], 'Padding', [4 4 4 4]);
ax = uiaxes(layout, 'Tag', tag);
hold(ax, 'on');
grid(ax, 'on');
view(ax, 3);
pbaspect(ax, [1.65, 1, 0.78]);
xlabel(ax, '东向 East（m）', 'FontWeight', 'bold');
ylabel(ax, '北向 North（m）', 'FontWeight', 'bold');
zlabel(ax, '高度 Up（m）', 'FontWeight', 'bold');
title(ax, title_text, 'FontWeight', 'bold');
end

function truth_groups = create_system_truth_graphics(ax, truth_db)
% CREATE_SYSTEM_TRUTH_GRAPHICS 在统一页面预创建按真值ID分组的参考折线。
%
% 输入统一UIAxes和truth_db；输出含target_id及图元句柄的结构数组。所有真值
% 初始隐藏，随后只随已勾选体系航迹的离线真值标签显示；不参与分类。
template = struct('target_id', NaN, 'handles', gobjects(1, 1));
truth_groups = repmat(template, numel(truth_db), 1);
colors = lines(max(1, numel(truth_db)));
for truth_index = 1:numel(truth_db)
    truth = truth_db(truth_index);
    [east, north, up] = segmented_system_xyz( ...
        truth.times, truth.enu, truth.snapshot_gap_s);
    truth_groups(truth_index).target_id = truth.id;
    truth_groups(truth_index).handles = plot3(ax, east, north, up, '--', ...
        'Color', 0.55 * colors(truth_index, :) + 0.25, ...
        'LineWidth', 1.4, 'Visible', 'off', ...
        'HandleVisibility', 'off', 'Tag', 'SystemTruthTrack', ...
        'UserData', truth.id);
end
end

function handles = create_system_radar_graphics(ax, radar_db)
% CREATE_SYSTEM_RADAR_GRAPHICS 在统一页面预创建可选雷达站位置标记。
%
% 输入统一UIAxes和radar_db；输出全部三角形及文字句柄的一维图形数组。坐标
% 单位m，初始隐藏；雷达站只作背景，不参与聚焦模式的范围计算或体系分类。
handles = gobjects(0, 1);
colors = lines(max(1, numel(radar_db)));
for radar_index = 1:numel(radar_db)
    radar = radar_db(radar_index);
    marker = plot3(ax, radar.enu(1), radar.enu(2), ...
        radar.enu(3), '^', 'MarkerSize', 11, ...
        'MarkerFaceColor', colors(radar_index, :), ...
        'MarkerEdgeColor', [0.15 0.15 0.15], 'Visible', 'off', ...
        'HandleVisibility', 'off', 'Tag', 'SystemRadarPosition', ...
        'UserData', radar.id);
    label = text(ax, radar.enu(1), radar.enu(2), ...
        radar.enu(3), sprintf('  GR%d', round(radar.id)), ...
        'Color', colors(radar_index, :), 'FontWeight', 'bold', ...
        'Visible', 'off', 'HandleVisibility', 'off', ...
        'Tag', 'SystemRadarLabel', 'UserData', radar.id);
    handles(end + 1, 1) = marker; %#ok<AGROW>
    handles(end + 1, 1) = label; %#ok<AGROW>
end
end

function groups = create_system_track_graphics( ...
        ax, track_db, snapshot_gap_s, detail_text)
% CREATE_SYSTEM_TRACK_GRAPHICS 为每条体系ID在统一页面预创建图元。
%
% 输入统一UIAxes、航迹库、断线阈值(s)和详情文本框；输出每项含颜色与全部
% 图元句柄的结构数组。平台另含按逐帧target_id_true建立且初始隐藏的真值
% 分段图元，盲区不建立该诊断层。平台用实线，盲区用虚线；每条统一色航迹
% 只标整体首点，跨空档处插NaN，不补点。点击任一折线会显示该体系ID摘要。
template = struct('handles', gobjects(0, 1), 'color', [0 0 0], ...
    'truth_segment_handles', gobjects(0, 1));
groups = repmat(template, numel(track_db), 1);
platform_indices = find(strcmp({track_db.category}, 'platform'));
blind_indices = find(strcmp({track_db.category}, 'blind'));
platform_colors = system_track_palette(numel(platform_indices), 0.56);
blind_colors = system_track_palette(numel(blind_indices), 0.82);
for entry_index = 1:numel(track_db)
    entry = track_db(entry_index);
    if strcmp(entry.category, 'platform')
        color_index = find(platform_indices == entry_index, 1);
        color = platform_colors(color_index, :);
        line_style = '-';
        line_tag = 'SystemPlatformTrack';
        prefix = 'P';
    else
        color_index = find(blind_indices == entry_index, 1);
        color = blind_colors(color_index, :);
        line_style = '--';
        line_tag = 'SystemBlindOutputTrack';
        prefix = 'B';
    end
    identity = struct('category', entry.category, 'id', entry.id);
    groups(entry_index).handles = plot_system_track_entry(ax, entry, color, ...
        line_style, line_tag, prefix, snapshot_gap_s, identity);
    groups(entry_index).color = color;
    if strcmp(entry.category, 'platform')
        groups(entry_index).truth_segment_handles = ...
            draw_system_platform_truth_segments( ...
            ax, entry, snapshot_gap_s);
    end
    interactive_handles = [groups(entry_index).handles(:); ...
        groups(entry_index).truth_segment_handles(:)];
    for handle_index = 1:numel(interactive_handles)
        handle = interactive_handles(handle_index);
        if isgraphics(handle) && isprop(handle, 'ButtonDownFcn')
            handle.ButtonDownFcn = @(src, event) ...
                set_system_track_detail(detail_text, entry);
        end
    end
end
end

function handles = plot_system_track_entry(ax, entry, color, line_style, ...
        line_tag, prefix, snapshot_gap_s, identity)
% PLOT_SYSTEM_TRACK_ENTRY 在单个UIAxes中绘制一条体系航迹及整体起点标签。
%
% 输入航迹、RGB、线型、Tag、P/B前缀、断线阈值(s)和身份struct；输出折线、
% 起点圆圈和文字三个句柄。初始隐藏，空档只插NaN；不按真值重新分组。
[east, north, up] = segmented_system_xyz( ...
    entry.times, entry.enu, snapshot_gap_s);
track_line = plot3(ax, east, north, up, '.-', ...
    'LineStyle', line_style, 'Color', color, 'LineWidth', 2.2, ...
    'MarkerSize', 7, 'Visible', 'off', 'HandleVisibility', 'off', ...
    'Tag', line_tag, 'UserData', identity);
first = find(isfinite(east) & isfinite(north) & isfinite(up), 1, 'first');
start_marker = plot3(ax, east(first), north(first), up(first), 'o', ...
    'LineStyle', 'none', 'MarkerFaceColor', 'w', ...
    'MarkerEdgeColor', color, 'LineWidth', 1.4, 'MarkerSize', 8, ...
    'Visible', 'off', 'HandleVisibility', 'off', ...
    'Tag', 'SystemTrackStart', 'UserData', identity);
start_label = text(ax, east(first), north(first), up(first), ...
    sprintf('  %s%d', prefix, round(entry.id)), ...
    'Color', color, 'FontWeight', 'bold', 'BackgroundColor', 'w', ...
    'EdgeColor', color, 'Interpreter', 'none', 'Visible', 'off', ...
    'HandleVisibility', 'off', 'Tag', 'SystemTrackStartLabel', ...
    'UserData', identity);
handles = [track_line; start_marker; start_label];
end

function handles = draw_system_platform_truth_segments( ...
        ax, entry, snapshot_gap_s)
% DRAW_SYSTEM_PLATFORM_TRUTH_SEGMENTS 绘制平台体系航迹的真值着色连续段。
%
% 输入：
%   ax             - 体系级离线展示UIAxes；
%   entry          - 已按时间排序的平台track_db项，位置为3×N ENU(m)，时间s，
%                    truth_ids_by_sample与样本严格同序，未知真值为NaN或非正值；
%   snapshot_gap_s - 允许相邻体系快照连续连接的最大间隔(s)。
%
% 输出：
%   handles - 全部真值分段折线、段首圆圈和段首文字句柄，初始均隐藏；没有
%             任何有效真值探针或输入维度不一致时返回空gobjects。
%
% 分段规则与边界：
%   相邻样本的真值ID变化、已知/未知状态变化或时间间隔超过snapshot_gap_s时
%   开始新段。已知T编号使用由真值ID确定的稳定颜色，未知段使用灰色；单点段
%   以实心圆表示，连续段保持体系平台航迹的实线语义。每段首标注`P批号→T`。
%   本函数只创建离线图元，不修改样本、不插值，也不参与在线关联或融合。
handles = gobjects(0, 1);
if ~strcmp(entry.category, 'platform')
    return;
end
sample_times = double(entry.times(:));
truth_series = double(entry.truth_ids_by_sample(:));
enu = double(entry.enu');
if isempty(sample_times) || size(enu, 1) ~= numel(sample_times) || ...
        numel(truth_series) ~= numel(sample_times) || ...
        ~any(isfinite(truth_series) & truth_series > 0)
    return;
end
if ~isnumeric(snapshot_gap_s) || ~isscalar(snapshot_gap_s) || ...
        ~isfinite(snapshot_gap_s) || snapshot_gap_s <= 0
    snapshot_gap_s = inf;
end

sample_count = numel(sample_times);
break_before = false(sample_count, 1);
break_before(1) = true;
for sample_index = 2:sample_count
    previous_truth = truth_series(sample_index - 1);
    current_truth = truth_series(sample_index);
    same_truth = (isfinite(previous_truth) && previous_truth > 0 && ...
        isfinite(current_truth) && current_truth > 0 && ...
        round(previous_truth) == round(current_truth)) || ...
        ((~isfinite(previous_truth) || previous_truth <= 0) && ...
        (~isfinite(current_truth) || current_truth <= 0));
    break_before(sample_index) = ...
        sample_times(sample_index) - sample_times(sample_index - 1) > ...
        snapshot_gap_s || ~same_truth;
end
segment_starts = find(break_before);
segment_ends = [segment_starts(2:end) - 1; sample_count];
for segment_index = 1:numel(segment_starts)
    indices = segment_starts(segment_index):segment_ends(segment_index);
    truth_id = truth_series(indices(1));
    if isfinite(truth_id) && truth_id > 0
        truth_id = round(truth_id);
        segment_color = resolve_system_truth_identity_color(truth_id);
        truth_text = sprintf('T%d', truth_id);
    else
        truth_id = -1;
        segment_color = [0.45 0.45 0.45];
        truth_text = 'T?';
    end
    identity = struct('category', 'platform', 'id', entry.id, ...
        'truth_id', truth_id, 'segment_index', segment_index, ...
        'start_time', sample_times(indices(1)), ...
        'end_time', sample_times(indices(end)));
    if isscalar(indices)
        segment_line = plot3(ax, enu(indices, 1), enu(indices, 2), ...
            enu(indices, 3), 'o', 'LineStyle', 'none', ...
            'Color', segment_color, 'MarkerFaceColor', segment_color, ...
            'MarkerSize', 6, 'Visible', 'off', ...
            'HandleVisibility', 'off', ...
            'Tag', 'SystemPlatformTruthSegment', 'UserData', identity);
    else
        segment_line = plot3(ax, enu(indices, 1), enu(indices, 2), ...
            enu(indices, 3), '.-', 'Color', segment_color, ...
            'LineWidth', 2.6, 'MarkerSize', 8, 'Visible', 'off', ...
            'HandleVisibility', 'off', ...
            'Tag', 'SystemPlatformTruthSegment', 'UserData', identity);
    end
    start_marker = plot3(ax, enu(indices(1), 1), enu(indices(1), 2), ...
        enu(indices(1), 3), 'o', 'LineStyle', 'none', ...
        'MarkerFaceColor', 'w', 'MarkerEdgeColor', segment_color, ...
        'LineWidth', 1.5, 'MarkerSize', 8, 'Visible', 'off', ...
        'HandleVisibility', 'off', ...
        'Tag', 'SystemPlatformTruthSegmentStart', 'UserData', identity);
    start_label = text(ax, enu(indices(1), 1), enu(indices(1), 2), ...
        enu(indices(1), 3), ...
        sprintf('  P%d→%s', round(entry.id), truth_text), ...
        'Color', segment_color, 'FontWeight', 'bold', ...
        'BackgroundColor', 'w', 'EdgeColor', segment_color, ...
        'Interpreter', 'none', 'Visible', 'off', ...
        'HandleVisibility', 'off', ...
        'Tag', 'SystemPlatformTruthSegmentStartLabel', ...
        'UserData', identity);
    handles = [handles; segment_line; start_marker; start_label]; %#ok<AGROW>
end
end

function color = resolve_system_truth_identity_color(truth_id)
% RESOLVE_SYSTEM_TRUTH_IDENTITY_COLOR 按真值ID生成稳定的高对比分段颜色。
%
% 输入有限正整数truth_id；输出1×3 RGB。采用与T2TA三维分段页相同的黄金
% 分割色相映射，使同一T编号跨平台航迹保持同色，并避开纯红色诊断强调色。
% 非法ID返回中性灰；颜色仅服务离线显示，不编码在线状态或目标属性。
if ~isnumeric(truth_id) || ~isscalar(truth_id) || ...
        ~isfinite(truth_id) || truth_id <= 0
    color = [0.45 0.45 0.45];
    return;
end
golden_ratio_conjugate = (sqrt(5) - 1) / 2;
normalized_hue = mod((round(double(truth_id)) - 1) * ...
    golden_ratio_conjugate, 1);
hue = 0.10 + 0.78 * normalized_hue;
color = hsv2rgb([hue, 0.78, 0.78]);
end

function colors = system_track_palette(count, hue_origin)
% SYSTEM_TRACK_PALETTE 生成类别内稳定且相邻可区分的体系航迹颜色。
%
% 输入count和0~1起始色相；输出count×3 RGB。采用黄金比例色相步进及交替
% 明度，平台/盲区通过不同起始色相与实/虚线共同区分；空类别返回0×3。
if count <= 0
    colors = zeros(0, 3);
    return;
end
indices = (0:count - 1)';
hues = mod(hue_origin + indices * 0.618033988749895, 1);
saturation = 0.72 + 0.16 * mod(indices, 2);
value = 0.76 + 0.18 * mod(floor(indices / 2), 2);
colors = hsv2rgb([hues, saturation, value]);
end

function text_value = system_track_checkbox_text(entry)
% SYSTEM_TRACK_CHECKBOX_TEXT 生成体系ID、真值标签和样本数的紧凑子项文本。
%
% 输入单条track_db；输出char。P表示平台航迹，B表示盲区航迹；
% T列表只作离线提示，真值未知时显示“T?”，不影响复选框对应的体系身份。
if strcmp(entry.category, 'platform')
    prefix = 'P';
else
    prefix = 'B';
end
truth_text = format_system_truth_ids(entry.truth_ids);
text_value = sprintf('%s%d · %s · %d点', prefix, round(entry.id), ...
    truth_text, numel(entry.times));
end

function set_system_category_children(parent_box, indices, child_boxes, ...
        truth_segment_boxes, graphic_groups, truth_box, truth_groups, track_db)
% SET_SYSTEM_CATEGORY_CHILDREN 批量切换一个体系输出类别的全部子航迹。
%
% 输入父复选框、类别下标、全部航迹/分段子框、图元、真值控件和航迹库；
% 无输出。父项状态写入每个航迹子项；平台航迹按各自分段框已有Value恢复
% 统一色或真值分段色，盲区航迹只切换原图元。随后重算真值参考线可见性。
visible = logical(parent_box.Value);
for index = indices(:)'
    child_boxes(index).Value = visible;
    segmented = strcmp(track_db(index).category, 'platform') && ...
        isgraphics(truth_segment_boxes(index)) && ...
        logical(truth_segment_boxes(index).Value);
    apply_system_track_display_mode( ...
        visible, segmented, graphic_groups(index));
end
refresh_system_truth_visibility(truth_box, truth_groups, child_boxes, track_db);
end

function set_system_track_child(child_box, entry_index, graphic_groups, ...
        track_db, detail_text, parent_box, sibling_indices, child_boxes, ...
        truth_segment_boxes, truth_box, truth_groups)
% SET_SYSTEM_TRACK_CHILD 切换单条体系航迹并刷新父项、真值和诊断文本。
%
% 输入当前子框、航迹下标、图元/数据库、详情框、同类父子控件、平台分段框和
% 真值控件；无输出。平台航迹重新打开时按分段框既有Value恢复显示模式；
% 关闭航迹只隐藏图元，仍保留详情、分段选择和预计算数据。
visible = logical(child_box.Value);
segmented = strcmp(track_db(entry_index).category, 'platform') && ...
    isgraphics(truth_segment_boxes(entry_index)) && ...
    logical(truth_segment_boxes(entry_index).Value);
apply_system_track_display_mode( ...
    visible, segmented, graphic_groups(entry_index));
values = false(1, numel(sibling_indices));
for index = 1:numel(sibling_indices)
    values(index) = logical(child_boxes(sibling_indices(index)).Value);
end
parent_box.Value = any(values);
set_system_track_detail(detail_text, track_db(entry_index));
refresh_system_truth_visibility(truth_box, truth_groups, child_boxes, track_db);
end

function clear_system_track_selection(child_boxes, parent_boxes, ...
        graphic_groups, truth_segment_boxes, truth_box, truth_groups, track_db)
% CLEAR_SYSTEM_TRACK_SELECTION 关闭全部体系航迹及联动真值。
%
% 输入全部航迹子框、两个父框、图元、平台分段框和真值状态；无输出。只关闭
% 航迹与两套图层，不重置分段框Value，因此以后重新打开平台航迹时仍恢复
% 用户选定模式；不删除图元、不清空详情，也不改变当前三维相机视角。
for index = 1:numel(child_boxes)
    child_boxes(index).Value = false;
    segmented = isgraphics(truth_segment_boxes(index)) && ...
        logical(truth_segment_boxes(index).Value);
    apply_system_track_display_mode( ...
        false, segmented, graphic_groups(index));
end
for index = 1:numel(parent_boxes)
    parent_boxes(index).Value = false;
end
refresh_system_truth_visibility(truth_box, truth_groups, child_boxes, track_db);
end

function set_system_platform_truth_segment_mode( ...
        segment_box, track_box, graphic_group)
% SET_SYSTEM_PLATFORM_TRUTH_SEGMENT_MODE 切换单条平台航迹的真值分段显示。
%
% 输入分段复选框、所属平台航迹复选框和该航迹两套图元分组；无输出。分段框
% 只在所属平台航迹可见时互斥切换统一批号色和真值分段色，不会自行打开已
% 关闭的航迹，也不修改逐帧真值、坐标、诊断日志或在线融合状态。
apply_system_track_display_mode(logical(track_box.Value), ...
    logical(segment_box.Value), graphic_group);
end

function apply_system_track_display_mode( ...
        track_visible, segmented, graphic_group)
% APPLY_SYSTEM_TRACK_DISPLAY_MODE 互斥显示体系航迹统一色或真值分段图层。
%
% 输入航迹总可见状态、分段模式和含handles/truth_segment_handles的图元分组；
% 无输出。可见且未选分段时显示统一色，可见且选中分段时显示真值色；若分段
% 图元为空则安全回退统一色，避免合法平台航迹因缺少真值探针而消失。函数
% 只更改Visible属性，不删除图元、不改变相机和任何算法数据。
has_segments = isfield(graphic_group, 'truth_segment_handles') && ...
    ~isempty(graphic_group.truth_segment_handles);
use_segments = logical(track_visible) && logical(segmented) && has_segments;
set_system_graphics_visible(graphic_group.handles, ...
    logical(track_visible) && ~use_segments);
if has_segments
    set_system_graphics_visible( ...
        graphic_group.truth_segment_handles, use_segments);
end
end

function refresh_system_truth_visibility(truth_box, truth_groups, ...
        child_boxes, track_db)
% REFRESH_SYSTEM_TRUTH_VISIBILITY 只显示当前已选体系航迹涉及的物理真值。
%
% 输入真值总开关、真值图元组、体系子框和航迹库；无输出。统一页面中，任一
% 已选平台或盲区航迹涉及某真值ID时显示该参考线；target_id_true仅用于联动。
for truth_index = 1:numel(truth_groups)
    set_system_graphics_visible(truth_groups(truth_index).handles, false);
end
if ~logical(truth_box.Value)
    return;
end
for truth_index = 1:numel(truth_groups)
    target_id = truth_groups(truth_index).target_id;
    show_truth = false;
    for entry_index = 1:numel(track_db)
        if ~logical(child_boxes(entry_index).Value) || ...
                ~ismember(target_id, track_db(entry_index).truth_ids)
            continue;
        end
        show_truth = true;
        break;
    end
    set_system_graphics_visible(truth_groups(truth_index).handles, show_truth);
end
end

function set_system_track_detail(detail_text, entry)
% SET_SYSTEM_TRACK_DETAIL 用指定体系航迹刷新只读诊断文本框。
%
% 输入详情文本框和单条track_db；无输出。文本全部来自已有离线样本和诊断
% 元数据，不回算在线判决，也不把真值标签用于更改航迹身份。
detail_text.Value = system_track_detail_lines(entry);
end

function lines_out = system_track_detail_lines(entry)
% SYSTEM_TRACK_DETAIL_LINES 生成人可读的单航迹生命周期与关联诊断摘要。
%
% 输入单条track_db；输出cellstr，每行适配uitextarea。距离m、速度变化m/s、
% 时间s；未知量显示“无/未知”，支持批号和盲区状态列表会去重并限制长度。
if strcmp(entry.category, 'platform')
    type_text = '平台航迹';
    identity_text = sprintf('P%d', round(entry.id));
else
    type_text = '盲区体系实际输出';
    identity_text = sprintf('B%d', round(entry.id));
end
lines_out = {
    sprintf('体系身份：%s    类型：%s', identity_text, type_text), ...
    sprintf('时间范围：%.1f～%.1f s    样本：%d    连续段：%d    间断：%d', ...
    entry.times(1), entry.times(end), numel(entry.times), ...
    entry.segment_count, entry.gap_count), ...
    sprintf('最大连续步长：%s m    最大连续速度矢量变化：%s m/s', ...
    format_system_number(entry.max_step_m, 1), ...
    format_system_number(entry.max_velocity_change_mps, 1)), ...
    sprintf('离线真值标签：%s    连续段内真值切换：%d次    来源：%s', ...
    format_system_truth_ids(entry.truth_ids), entry.truth_switch_count, ...
    compact_system_text_list(entry.sources, 6))};
if strcmp(entry.category, 'platform')
    supports = entry.support_labels(~cellfun(@isempty, entry.support_labels));
    confirmed_count = numel(supports);
    unconfirmed_count = numel(entry.support_labels) - confirmed_count;
    lines_out{end + 1} = sprintf( ...
        '确认关联样本：%d / %d    无确认支持样本：%d', ...
        confirmed_count, numel(entry.support_labels), unconfirmed_count);
    lines_out{end + 1} = sprintf('确认支持过的站级复合批号：%s', ...
        compact_system_text_list(supports, 8));
else
    primary = entry.blind_primary_labels( ...
        ~cellfun(@isempty, entry.blind_primary_labels));
    statuses = entry.blind_statuses(~cellfun(@isempty, entry.blind_statuses));
    finite_members = entry.blind_member_counts(isfinite(entry.blind_member_counts));
    if isempty(finite_members)
        member_text = '未知';
    else
        member_text = sprintf('%g～%g', min(finite_members), max(finite_members));
    end
    lines_out{end + 1} = sprintf( ...
        '盲区主成员：%s    状态：%s    确认成员数范围：%s    平台接管标志样本：%d', ...
        compact_system_text_list(primary, 8), ...
        compact_system_text_list(statuses, 5), member_text, ...
        sum(entry.blind_owned_flags));
end
end

function text_value = format_system_truth_ids(truth_ids)
% FORMAT_SYSTEM_TRUTH_IDS 将离线真值ID集合格式化为紧凑T编号文本。
%
% 输入数值ID向量；输出如“T1、T3”。空或无有限正ID时输出“T?”。仅用于
% 标签和诊断，不补造真值，也不改变体系轨迹分组。
truth_ids = unique(truth_ids(isfinite(truth_ids) & truth_ids > 0), 'stable');
if isempty(truth_ids)
    text_value = 'T?';
    return;
end
items = arrayfun(@(value) sprintf('T%d', round(value)), ...
    truth_ids, 'UniformOutput', false);
text_value = strjoin(items, '、');
end

function text_value = compact_system_text_list(values, max_items)
% COMPACT_SYSTEM_TEXT_LIST 去重并限制诊断文本中的字符串列表长度。
%
% 输入char/string/cellstr集合和最大项数；输出中文顿号连接文本。空集合显示
% “无”；超限时追加“等N项”。函数只压缩展示，不丢弃数据库中的原值。
if ischar(values) || (isstring(values) && isscalar(values))
    values = {char(string(values))};
elseif isstring(values)
    values = cellstr(values);
end
values = values(:)';
values = values(~cellfun(@isempty, values));
values = unique(values, 'stable');
if isempty(values)
    text_value = '无';
    return;
end
shown = values(1:min(max_items, numel(values)));
text_value = strjoin(shown, '、');
if numel(values) > max_items
    text_value = sprintf('%s等%d项', text_value, numel(values));
end
end

function text_value = format_system_number(value, decimals)
% FORMAT_SYSTEM_NUMBER 将有限标量按指定小数位格式化，非法值显示“未知”。
%
% 输入value和非负小数位decimals；输出char。不改变数值、不施加阈值，供诊断
% 文本稳定显示NaN/Inf和正常指标。
if ~isscalar(value) || ~isfinite(value)
    text_value = '未知';
else
    text_value = sprintf(['%0.', num2str(decimals), 'f'], value);
end
end

function fit_system_track_view(ax, include_global_data)
% FIT_SYSTEM_TRACK_VIEW 根据当前可见或全部离线图元重置三维取景。
%
% 输入UIAxes和全局标志。false只使用当前可见体系轨迹及联动真值，不让远端
% 雷达站拉大范围；true使用统一页全部体系轨迹、真值和雷达站。输出无，写入
% ENU坐标范围(m)和相机中心，并解除滚轮造成的手动CameraViewAngle。
if isempty(ax) || ~isgraphics(ax)
    return;
end
track_handles = [findall(ax, 'Tag', 'SystemPlatformTrack'); ...
    findall(ax, 'Tag', 'SystemBlindOutputTrack'); ...
    findall(ax, 'Tag', 'SystemPlatformTruthSegment')];
truth_handles = findall(ax, 'Tag', 'SystemTruthTrack');
radar_handles = findall(ax, 'Tag', 'SystemRadarPosition');
if include_global_data
    data_handles = [track_handles(:); truth_handles(:); radar_handles(:)];
else
    data_handles = [visible_system_graphics(track_handles); ...
        visible_system_graphics(truth_handles)];
end
[east, north, up] = collect_system_graphics_coordinates(data_handles);
if isempty(east)
    return;
end
if include_global_data
    horizontal_fraction = 0.08;
    vertical_fraction = 0.12;
else
    horizontal_fraction = 0.12;
    vertical_fraction = 0.20;
end
east_limits = padded_system_limits(east, horizontal_fraction, 1000);
north_limits = padded_system_limits(north, horizontal_fraction, 1000);
up_limits = padded_system_limits(up, vertical_fraction, 500);
ax.CameraTargetMode = 'auto';
ax.CameraPositionMode = 'auto';
ax.CameraViewAngleMode = 'auto';
ax.XLim = east_limits;
ax.YLim = north_limits;
ax.ZLim = up_limits;
pbaspect(ax, [1.65, 1, 0.78]);
ax.CameraTarget = [mean(east_limits), mean(north_limits), mean(up_limits)];
drawnow limitrate;
end

function handles_out = visible_system_graphics(handles)
% VISIBLE_SYSTEM_GRAPHICS 筛出当前Visible='on'的有效图形句柄。
%
% 输入可空句柄数组；输出保持顺序的列句柄。已删除、非图形或隐藏对象跳过，
% 无有效成员时返回空gobjects，不产生异常。
handles_out = gobjects(0, 1);
for index = 1:numel(handles)
    if isgraphics(handles(index)) && strcmp(handles(index).Visible, 'on')
        handles_out(end + 1, 1) = handles(index); %#ok<AGROW>
    end
end
end

function [east, north, up] = collect_system_graphics_coordinates(handles)
% COLLECT_SYSTEM_GRAPHICS_COORDINATES 汇总三维图元中的有限ENU坐标。
%
% 输入带X/Y/ZData的线或点；输出等长列向量，单位m。NaN断点和Inf被移除，
% 文字等无数据属性的图元安全跳过。
east = zeros(0, 1);
north = zeros(0, 1);
up = zeros(0, 1);
for index = 1:numel(handles)
    handle = handles(index);
    if ~isgraphics(handle) || ~isprop(handle, 'XData') || ...
            ~isprop(handle, 'YData') || ~isprop(handle, 'ZData')
        continue;
    end
    x = double(handle.XData(:));
    y = double(handle.YData(:));
    z = double(handle.ZData(:));
    count = min([numel(x), numel(y), numel(z)]);
    x = x(1:count);
    y = y(1:count);
    z = z(1:count);
    valid = isfinite(x) & isfinite(y) & isfinite(z);
    east = [east; x(valid)]; %#ok<AGROW>
    north = [north; y(valid)]; %#ok<AGROW>
    up = [up; z(valid)]; %#ok<AGROW>
end
end

function limits = padded_system_limits(values, fraction, minimum_padding)
% PADDED_SYSTEM_LIMITS 为一个ENU方向生成带比例和绝对余量的范围。
%
% 输入有限坐标values(m)、每端比例fraction和最小余量(m)；输出[下限 上限]。
% 即使所有点重合也依靠最小余量产生非零范围，不改变原始坐标。
lower = min(values);
upper = max(values);
padding = max((upper - lower) * fraction, minimum_padding);
limits = [lower - padding, upper + padding];
end

function set_system_graphics_visible(handles, visible)
% SET_SYSTEM_GRAPHICS_VISIBLE 批量切换有效体系分析图元的Visible属性。
%
% 输入可空句柄数组和逻辑标量；无输出。无效或已关闭句柄跳过，只改变显示
% 状态，不删除图元、不改数据和不自动调整相机。
if visible
    state = 'on';
else
    state = 'off';
end
for index = 1:numel(handles)
    if isgraphics(handles(index))
        handles(index).Visible = state;
    end
end
end

function [east, north, up] = segmented_system_xyz(times, enu, max_gap_s)
% SEGMENTED_SYSTEM_XYZ 在不连续体系快照之间同步插入三维NaN断点。
%
% 输入时间(s)、3×N ENU(m)和连续阈值(s)；输出三个行向量。数据按时间升序，
% 超阈值前插NaN；不插值、不补点，避免输出消失后再次出现时形成虚假长线。
times = double(times(:)');
if isempty(times)
    east = NaN; north = NaN; up = NaN; return;
end
[times, order] = sort(times);
enu = double(enu(:, order));
breaks = find(diff(times) > max_gap_s);
east = enu(1, :);
north = enu(2, :);
up = enu(3, :);
for index = numel(breaks):-1:1
    insertion = breaks(index) + 1;
    east = [east(1:insertion - 1), NaN, east(insertion:end)]; %#ok<AGROW>
    north = [north(1:insertion - 1), NaN, north(insertion:end)]; %#ok<AGROW>
    up = [up(1:insertion - 1), NaN, up(insertion:end)]; %#ok<AGROW>
end
end

function value = system_safe_scalar(item, field_name, default_value)
% SYSTEM_SAFE_SCALAR 读取结构字段中的首个有限或逻辑数值标量。
%
% 输入struct、字段名和默认值；输出double/逻辑兼容标量。字段缺失、空、非数值
% 或非标量时返回默认值；NaN数值原样返回以便上层明确判无效。
value = default_value;
if ~isstruct(item) || ~isfield(item, field_name)
    return;
end
candidate = item.(field_name);
if (isnumeric(candidate) || islogical(candidate)) && isscalar(candidate)
    value = double(candidate);
end
end

function value = system_safe_text(item, field_name, default_value)
% SYSTEM_SAFE_TEXT 读取结构中的char或字符串标量并转换为char。
%
% 输入struct、字段名和默认char；输出char。空文本或其他类型回退默认值，
% 不执行eval、格式解释或枚举推测。
value = default_value;
if ~isstruct(item) || ~isfield(item, field_name)
    return;
end
candidate = item.(field_name);
if ischar(candidate) && ~isempty(candidate)
    value = candidate;
elseif isstring(candidate) && isscalar(candidate) && strlength(candidate) > 0
    value = char(candidate);
end
end

function vector = system_vector3(item, field_name)
% SYSTEM_VECTOR3 将结构数值字段规范化为3×1 double向量。
%
% 输入struct和字段名；输出前三个数值组成的列向量。缺失、非数值或不足3维时
% 返回全NaN；多余维度被明确忽略，位置单位m、速度单位m/s由调用字段决定。
vector = NaN(3, 1);
if ~isstruct(item) || ~isfield(item, field_name)
    return;
end
candidate = item.(field_name);
if isnumeric(candidate) && numel(candidate) >= 3
    candidate = double(candidate(:));
    vector = candidate(1:3);
end
end

function enu = system_ecef_to_enu(ecef, ref_ecef, ref_lla)
% SYSTEM_ECEF_TO_ENU 将单个ECEF点转换为固定参考点下的ENU坐标。
%
% 输入ecef/ref_ecef单位m，ref_lla为[lat_deg lon_deg alt_m]；输出1×3
% [East North Up]，单位m。复用项目ecef_to_ned，保持与现有离线脚本一致。
ned = ecef_to_ned(double(ecef(:)'), ref_ecef, ref_lla);
enu = [ned(2), ned(1), -ned(3)];
end
