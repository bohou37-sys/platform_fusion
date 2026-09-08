function report = analyze_blind_algorithm_diagnostics(log_path, top_n)
% ANALYZE_BLIND_ALGORITHM_DIAGNOSTICS 离线分析盲区航迹乱线的算法内因。
%
% =========================================================================
% 一、函数职责
% =========================================================================
% 读取run_system_fusion旁路保存的t2tf_blind_algorithm_diagnostic_log.mat，
% 把“数据链成员→候选代价→既有航迹分配/新生聚类→主来源状态覆盖→平台
% 所有权→盲区发布”整理为可检索表格。函数重点回答：
%   1. 大幅状态跃迁是否由主来源切换引起；
%   2. 同一复合批号是否在未换主来源时改变了仿真真值身份；
%   3. 是否选择了与既有盲区航迹真值不一致的候选；
%   4. 新生完整一致性簇或已确认成员是否混入多个物理目标；
%   5. 确认直分配是否在高残差下仍被维持；
%   6. 平台接管/释放和盲区发布可见性是否反复切换。
%
% =========================================================================
% 二、输入
% =========================================================================
%   log_path - 可选，盲区算法诊断MAT文件或包含该文件的results目录。
%              省略时读取本脚本同级results目录。
%   top_n    - 可选，命令行展示的最严重记录数，默认20；返回报告始终保留
%              全部记录，不因top_n截断。
%
% =========================================================================
% 三、输出
% =========================================================================
%   report - 标量struct：
%       .log_path                  实际读取的绝对文件路径；
%       .meta                      日志元数据；
%       .summary                   基础计数和极值摘要；
%       .state_transitions         全部盲区状态跃迁，按位置跳变量降序；
%       .same_primary_truth_changes 主来源复合批号未变但真值探针变化；
%       .wrong_truth_selections    正式选择且成员/航迹真值不一致的候选；
%       .mixed_truth_newborns      混合多个真值的新生盲区簇；
%       .mixed_truth_tracks        更新后确认成员含多个真值的盲区航迹；
%       .direct_revalidations      确认直分配复核事件，按d2降序；
%       .ownership_events          平台—盲区所有权事件；
%       .publication_changes       逐事件盲区发布可见性变化。
%
% =========================================================================
% 四、单位、真值与副作用边界
% =========================================================================
% 时间为s，位置/速度差为m和m/s，d2为6维马氏距离统计量。target_id_true
% 只用于仿真离线归因，不能解释为在线算法输入。函数仅读取MAT文件和打印
% 摘要，不修改算法、日志、GUI、参数、随机数状态或persistent在线状态。

if nargin < 1 || isempty(log_path)
    script_dir = fileparts(mfilename('fullpath'));
    log_path = fullfile(script_dir, 'results', ...
        't2tf_blind_algorithm_diagnostic_log.mat');
elseif isfolder(log_path)
    log_path = fullfile(log_path, ...
        't2tf_blind_algorithm_diagnostic_log.mat');
end
if nargin < 2 || isempty(top_n)
    top_n = 20;
end
validateattributes(top_n, {'numeric'}, ...
    {'scalar', 'integer', 'positive', 'finite'}, mfilename, 'top_n');
if ~isfile(log_path)
    error('analyze_blind_algorithm_diagnostics:LogNotFound', ...
        '未找到盲区算法诊断日志：%s', log_path);
end

loaded = load(log_path);
if ~isfield(loaded, 't2tf_blind_algorithm_logs')
    error('analyze_blind_algorithm_diagnostics:MissingLogVariable', ...
        '文件缺少变量t2tf_blind_algorithm_logs：%s', log_path);
end
frames = loaded.t2tf_blind_algorithm_logs;
if isfield(loaded, 't2tf_blind_algorithm_log_meta')
    meta = loaded.t2tf_blind_algorithm_log_meta;
else
    meta = struct();
end

state_rows = cell(0, 17);
same_primary_rows = cell(0, 17);
wrong_selection_rows = cell(0, 11);
mixed_newborn_rows = cell(0, 10);
mixed_track_rows = cell(0, 7);
revalidation_rows = cell(0, 12);
ownership_rows = cell(0, 9);
publication_rows = cell(0, 5);
previous_publication_ids = zeros(1, 0);

for frame_index = 1:numel(frames)
    frame = frames(frame_index);
    event_time = field_or_default(frame, 'event_time', NaN);

    transitions = struct_array_field(frame, 'track_transitions');
    for transition_index = 1:numel(transitions)
        transition = transitions(transition_index);
        row = transition_row(event_time, transition);
        state_rows(end + 1, :) = row; %#ok<AGROW>
        if logical(field_or_default(transition, 'truth_changed', false)) && ...
                ~logical(field_or_default(transition, 'primary_changed', false))
            same_primary_rows(end + 1, :) = row; %#ok<AGROW>
        end
        if logical(field_or_default(transition, 'mixed_member_truth', false))
            mixed_track_rows(end + 1, :) = {event_time, ... %#ok<AGROW>
                field_or_default(transition, 'blind_track_id', 0), ...
                field_or_default(transition, 'action', ''), ...
                numeric_row(field_or_default(transition, ...
                    'member_station_ids', zeros(1, 0))), ...
                numeric_row(field_or_default(transition, ...
                    'member_station_track_ids', zeros(1, 0))), ...
                numeric_row(field_or_default(transition, ...
                    'member_target_ids_true', zeros(1, 0))), ...
                field_or_default(transition, ...
                    'state_update_position_gap_m', NaN)};
        end
    end

    candidates = struct_array_field(frame, 'candidate_pairs');
    for candidate_index = 1:numel(candidates)
        candidate = candidates(candidate_index);
        member_truth = field_or_default(candidate, 'member_target_id_true', -1);
        blind_truth = field_or_default(candidate, 'blind_target_id_true', -1);
        is_wrong = logical(field_or_default(candidate, 'selected', false)) && ...
            member_truth > 0 && blind_truth > 0 && member_truth ~= blind_truth;
        if is_wrong
            wrong_selection_rows(end + 1, :) = {event_time, ... %#ok<AGROW>
                field_or_default(candidate, 'station_id', 0), ...
                field_or_default(candidate, 'station_track_id', 0), ...
                member_truth, field_or_default(candidate, 'blind_track_id', 0), ...
                blind_truth, field_or_default(candidate, 'd2', Inf), ...
                field_or_default(candidate, 'position_gap_m', Inf), ...
                field_or_default(candidate, 'velocity_gap_mps', Inf), ...
                field_or_default(candidate, 'rank_for_member', 0), ...
                field_or_default(candidate, 'assignment_method', '')};
        end
    end

    newborns = struct_array_field(frame, 'newborn_clusters');
    for newborn_index = 1:numel(newborns)
        newborn = newborns(newborn_index);
        if ~logical(field_or_default(newborn, 'mixed_target_truth', false))
            continue;
        end
        mixed_newborn_rows(end + 1, :) = {event_time, ... %#ok<AGROW>
            field_or_default(newborn, 'blind_track_id', 0), ...
            numeric_row(field_or_default(newborn, ...
                'station_ids', zeros(1, 0))), ...
            numeric_row(field_or_default(newborn, ...
                'station_track_ids', zeros(1, 0))), ...
            numeric_row(field_or_default(newborn, ...
                'target_ids_true', zeros(1, 0))), ...
            field_or_default(newborn, 'max_pairwise_d2', NaN), ...
            field_or_default(newborn, 'max_pairwise_position_gap_m', NaN), ...
            field_or_default(newborn, 'max_pairwise_velocity_gap_mps', NaN), ...
            field_or_default(newborn, 'pairwise_d2', zeros(0)), ...
            field_or_default(newborn, ...
                'pairwise_position_gap_m', zeros(0))};
    end

    direct_summary = field_or_default(frame, 'direct_revalidation', struct());
    direct_events = struct_array_field(direct_summary, 'events');
    for event_index = 1:numel(direct_events)
        event = direct_events(event_index);
        revalidation_rows(end + 1, :) = {event_time, ... %#ok<AGROW>
            field_or_default(event, 'station_id', 0), ...
            field_or_default(event, 'station_track_id', 0), ...
            field_or_default(event, 'blind_track_id', 0), ...
            field_or_default(event, 'previous_health_state', ''), ...
            field_or_default(event, 'new_health_state', ''), ...
            field_or_default(event, 'd2', Inf), ...
            field_or_default(event, 'position_gap_m', Inf), ...
            field_or_default(event, 'consecutive_validation_failures', 0), ...
            field_or_default(event, 'action', ''), ...
            field_or_default(event, 'break_reason', ''), ...
            any(strcmp(field_or_default(event, 'action', ''), ...
                {'maintained', 'suspect'}))};
    end

    ownership = struct_array_field(frame, 'ownership');
    for ownership_index = 1:numel(ownership)
        item = ownership(ownership_index);
        event_name = field_or_default(item, 'event', 'none');
        if any(strcmp(event_name, {'none', 'maintained_platform'}))
            continue;
        end
        ownership_rows(end + 1, :) = {event_time, ... %#ok<AGROW>
            field_or_default(item, 'blind_track_id', 0), ...
            logical(field_or_default(item, 'platform_owned', false)), ...
            field_or_default(item, 'platform_id', NaN), ...
            field_or_default(item, 'ownership_status', ''), event_name, ...
            numeric_row(field_or_default(item, ...
                'supported_platform_ids', zeros(1, 0))), ...
            field_or_default(item, 'support_count', 0), ...
            logical(field_or_default(item, 'conflict', false))};
    end

    published = struct_array_field(frame, 'published_blind_tracks');
    current_publication_ids = zeros(1, numel(published));
    if ~isempty(published)
        current_publication_ids = [published.blind_track_id];
    end
    appeared_ids = setdiff(current_publication_ids, previous_publication_ids);
    hidden_ids = setdiff(previous_publication_ids, current_publication_ids);
    for id_index = 1:numel(appeared_ids)
        publication_rows(end + 1, :) = {event_time, ... %#ok<AGROW>
            appeared_ids(id_index), 'appeared', true, frame_index};
    end
    for id_index = 1:numel(hidden_ids)
        publication_rows(end + 1, :) = {event_time, ... %#ok<AGROW>
            hidden_ids(id_index), 'hidden_or_deleted', false, frame_index};
    end
    previous_publication_ids = current_publication_ids;
end

state_names = {'EventTime', 'BlindTrackId', 'Action', 'PositionJumpM', ...
    'VelocityJumpMps', 'SourceD2', 'SourcePositionGapM', ...
    'PrimaryStationBefore', 'PrimaryTrackBefore', 'PrimaryStationAfter', ...
    'PrimaryTrackAfter', 'TruthBefore', 'TruthAfter', 'PrimaryChanged', ...
    'TruthChanged', 'MixedMemberTruth', 'StatusTransition'};
state_table = rows_to_table(state_rows, state_names);
same_primary_table = rows_to_table(same_primary_rows, state_names);
wrong_table = rows_to_table(wrong_selection_rows, ...
    {'EventTime', 'StationId', 'StationTrackId', 'MemberTruth', ...
     'BlindTrackId', 'BlindTruth', 'D2', 'PositionGapM', ...
     'VelocityGapMps', 'CandidateRank', 'AssignmentMethod'});
newborn_table = rows_to_table(mixed_newborn_rows, ...
    {'EventTime', 'BlindTrackId', 'StationIds', 'StationTrackIds', ...
     'TruthIds', 'MaxPairwiseD2', 'MaxPositionGapM', ...
     'MaxVelocityGapMps', 'PairwiseD2', 'PairwisePositionGapM'});
mixed_track_table = rows_to_table(mixed_track_rows, ...
    {'EventTime', 'BlindTrackId', 'Action', 'StationIds', ...
     'StationTrackIds', 'TruthIds', 'PositionJumpM'});
revalidation_table = rows_to_table(revalidation_rows, ...
    {'EventTime', 'StationId', 'StationTrackId', 'BlindTrackId', ...
     'PreviousHealth', 'NewHealth', 'D2', 'PositionGapM', ...
     'ConsecutiveFailures', 'Action', 'BreakReason', 'StillBound'});
ownership_table = rows_to_table(ownership_rows, ...
    {'EventTime', 'BlindTrackId', 'PlatformOwned', 'PlatformId', ...
     'OwnershipStatus', 'Event', 'SupportedPlatformIds', ...
     'SupportCount', 'Conflict'});
publication_table = rows_to_table(publication_rows, ...
    {'EventTime', 'BlindTrackId', 'Event', 'PublishedAfter', 'FrameIndex'});

state_table = sort_table_if_present(state_table, 'PositionJumpM', 'descend');
same_primary_table = sort_table_if_present( ...
    same_primary_table, 'PositionJumpM', 'descend');
wrong_table = sort_table_if_present(wrong_table, 'PositionGapM', 'descend');
newborn_table = sort_table_if_present(newborn_table, ...
    'MaxPositionGapM', 'descend');
mixed_track_table = sort_table_if_present(mixed_track_table, ...
    'PositionJumpM', 'descend');
revalidation_table = sort_table_if_present( ...
    revalidation_table, 'D2', 'descend');
ownership_table = sort_table_if_present(ownership_table, 'EventTime', 'ascend');
publication_table = sort_table_if_present( ...
    publication_table, 'EventTime', 'ascend');

position_jumps = numeric_table_column(state_table, 'PositionJumpM');
source_d2 = numeric_table_column(state_table, 'SourceD2');
summary = struct( ...
    'frame_count', numel(frames), ...
    'transition_count', height(state_table), ...
    'maximum_position_jump_m', finite_max(position_jumps), ...
    'median_position_jump_m', finite_median(position_jumps), ...
    'maximum_source_to_prediction_d2', finite_max(source_d2), ...
    'primary_switch_count', count_true_column(state_table, 'PrimaryChanged'), ...
    'same_primary_truth_change_count', height(same_primary_table), ...
    'wrong_truth_selection_count', height(wrong_table), ...
    'mixed_truth_newborn_count', height(newborn_table), ...
    'mixed_truth_track_count', height(mixed_track_table), ...
    'direct_revalidation_count', height(revalidation_table), ...
    'ownership_event_count', height(ownership_table), ...
    'publication_change_count', height(publication_table));

report = struct('log_path', log_path, 'meta', meta, 'summary', summary, ...
    'state_transitions', state_table, ...
    'same_primary_truth_changes', same_primary_table, ...
    'wrong_truth_selections', wrong_table, ...
    'mixed_truth_newborns', newborn_table, ...
    'mixed_truth_tracks', mixed_track_table, ...
    'direct_revalidations', revalidation_table, ...
    'ownership_events', ownership_table, ...
    'publication_changes', publication_table);

print_blind_diagnostic_summary(report, top_n);
end

function row = transition_row(event_time, transition)
% TRANSITION_ROW 把单条状态跃迁结构转换为固定17列离线表记录。
%
% 输入事件时间(s)和跃迁struct；输出1×17 cell。缺失字段填入NaN、false或
% 空字符，兼容日志schema后续增加字段，不回写输入。
status_transition = sprintf('%s -> %s', ...
    field_or_default(transition, 'status_before', ''), ...
    field_or_default(transition, 'status_after', ''));
row = {event_time, field_or_default(transition, 'blind_track_id', 0), ...
    field_or_default(transition, 'action', ''), ...
    field_or_default(transition, 'state_update_position_gap_m', NaN), ...
    field_or_default(transition, 'state_update_velocity_gap_mps', NaN), ...
    field_or_default(transition, 'source_to_prediction_d2', NaN), ...
    field_or_default(transition, 'source_to_prediction_position_gap_m', NaN), ...
    field_or_default(transition, 'primary_station_id_before', NaN), ...
    field_or_default(transition, 'primary_station_track_id_before', NaN), ...
    field_or_default(transition, 'primary_station_id_after', NaN), ...
    field_or_default(transition, 'primary_station_track_id_after', NaN), ...
    field_or_default(transition, 'target_id_true_before', -1), ...
    field_or_default(transition, 'target_id_true_after', -1), ...
    logical(field_or_default(transition, 'primary_changed', false)), ...
    logical(field_or_default(transition, 'truth_changed', false)), ...
    logical(field_or_default(transition, 'mixed_member_truth', false)), ...
    status_transition};
end

function value = field_or_default(item, field_name, default_value)
% FIELD_OR_DEFAULT 安全读取标量struct字段；缺失或空值时返回给定默认值。
%
% 该兼容辅助函数只读输入，不对NaN作额外解释。
value = default_value;
if isstruct(item) && isscalar(item) && isfield(item, field_name) && ...
        ~isempty(item.(field_name))
    value = item.(field_name);
end
end

function values = struct_array_field(item, field_name)
% STRUCT_ARRAY_FIELD 安全取得嵌套struct数组，非struct内容统一视为空数组。
%
% 输入父struct和字段名；输出struct数组。用于兼容没有某类事件的空日志帧。
values = struct([]);
if isstruct(item) && isscalar(item) && isfield(item, field_name) && ...
        isstruct(item.(field_name))
    values = item.(field_name);
end
end

function row = numeric_row(value)
% NUMERIC_ROW 把数值ID集合规范为1×N行向量，非法输入返回空行向量。
%
% 输出只用于table单元格中的可读集合，不改变数值精度。
row = zeros(1, 0);
if isnumeric(value)
    row = reshape(value, 1, []);
end
end

function output = rows_to_table(rows, variable_names)
% ROWS_TO_TABLE 把可能为空的cell行集合转换为列名固定的table。
%
% 输入cell矩阵和变量名；输出table。空输入仍保留列，便于脚本化读取报告。
if isempty(rows)
    output = cell2table(cell(0, numel(variable_names)), ...
        'VariableNames', variable_names);
else
    output = cell2table(rows, 'VariableNames', variable_names);
end
end

function output = sort_table_if_present(input, variable_name, direction)
% SORT_TABLE_IF_PRESENT 在列存在且表非空时排序，否则原样返回。
%
% 输入table、列名和ascend/descend；输出排序后的table。
output = input;
if ~isempty(input) && ismember(variable_name, input.Properties.VariableNames)
    output = sortrows(input, variable_name, direction);
end
end

function values = numeric_table_column(input, variable_name)
% NUMERIC_TABLE_COLUMN 安全提取数值表列，缺失或非数值时返回空列。
%
% 输出为double列向量，仅用于摘要极值计算。
values = zeros(0, 1);
if ~isempty(input) && ismember(variable_name, input.Properties.VariableNames)
    candidate = input.(variable_name);
    if isnumeric(candidate)
        values = double(candidate(:));
    end
end
end

function value = finite_max(values)
% FINITE_MAX 返回有限样本最大值；没有有限样本时返回NaN。
%
% 输入数值数组；输出标量。
finite_values = values(isfinite(values));
if isempty(finite_values)
    value = NaN;
else
    value = max(finite_values);
end
end

function value = finite_median(values)
% FINITE_MEDIAN 返回有限样本中位数；没有有限样本时返回NaN。
%
% 输入数值数组；输出标量。
finite_values = values(isfinite(values));
if isempty(finite_values)
    value = NaN;
else
    value = median(finite_values);
end
end

function count = count_true_column(input, variable_name)
% COUNT_TRUE_COLUMN 统计logical/numeric表列中的true数量。
%
% 缺失列或空表返回0；该函数不把NaN解释为true。
count = 0;
if ~isempty(input) && ismember(variable_name, input.Properties.VariableNames)
    values = input.(variable_name);
    if islogical(values) || isnumeric(values)
        count = sum(values == true); %#ok<EQEFF>
    end
end
end

function print_blind_diagnostic_summary(report, top_n)
% PRINT_BLIND_DIAGNOSTIC_SUMMARY 打印诊断总览与最严重状态跃迁。
%
% 输入完整report和展示条数；无输出。只影响命令行文本，不创建或修改GUI。
summary = report.summary;
fprintf('\n=== 盲区算法旁路诊断 ===\n');
fprintf('日志文件：%s\n', report.log_path);
fprintf('事件帧：%d；状态跃迁：%d；主来源切换：%d\n', ...
    summary.frame_count, summary.transition_count, summary.primary_switch_count);
fprintf('最大/中位位置更新跳变：%.3f m / %.3f m\n', ...
    summary.maximum_position_jump_m, summary.median_position_jump_m);
fprintf(['同主来源真值变化：%d；错误真值候选选择：%d；', ...
    '混合真值新生簇：%d；混合真值既有航迹：%d\n'], ...
    summary.same_primary_truth_change_count, ...
    summary.wrong_truth_selection_count, ...
    summary.mixed_truth_newborn_count, summary.mixed_truth_track_count);
fprintf('所有权事件：%d；发布可见性变化：%d\n', ...
    summary.ownership_event_count, summary.publication_change_count);

if isempty(report.state_transitions)
    fprintf('本日志没有状态跃迁记录。\n');
    return;
end
display_count = min(top_n, height(report.state_transitions));
fprintf('\n位置跳变最大的前%d条记录：\n', display_count);
disp(report.state_transitions(1:display_count, ...
    {'EventTime', 'BlindTrackId', 'Action', 'PositionJumpM', ...
     'SourceD2', 'PrimaryChanged', 'TruthChanged', 'MixedMemberTruth'}));
end
