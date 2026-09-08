function test_system_tracks_analyze_classification()
% TEST_SYSTEM_TRACKS_ANALYZE_CLASSIFICATION 验证体系输出全集二分、统一页和复选。
%
% 测试职责：
%   构造4个1 Hz空间/诊断快照，其中P10在t=1、2、4具有确认平台关联、t=3
%   失去确认，P11始终未确认，B20000在t=2、3作为实际盲区输出。验证脚本
%   只依据is_blind_output将三条体系ID完整二分为平台/盲区，在一个三维页面
%   同时绘制两类；确认关联仅形成平台诊断计数，不再过滤P10或P11样本。
%   P10在t=3由T1切换到T3，用于验证平台航迹下级真值分段的颜色、段首标注、
%   统一色/分段色互斥和关闭航迹后保留分段模式。
%
% 输入/输出、单位与副作用：
%   无输入、无返回值；合成位置为ENU m后转换到ECEF m，时间s。全部MAT文件
%   写入系统临时目录，onCleanup关闭本测试图窗并删除临时目录；不读取或修改
%   项目results，不调用仿真、平台关联、盲区聚类或体系融合算法。
test_file_directory = fileparts(mfilename('fullpath'));
project_root = fileparts(fileparts(test_file_directory));
if ~isfile(fullfile(project_root, 'System_tracks_analyze.m'))
    display_script_path = which('System_tracks_analyze');
    if isempty(display_script_path)
        error('test_system_tracks_analyze_classification:MissingDisplayScript', ...
            'MATLAB路径中没有System_tracks_analyze.m。');
    end
    project_root = fileparts(display_script_path);
end
addpath(genpath(project_root), '-begin');

original_directory = pwd;
test_directory = tempname;
mkdir(test_directory);
cleanup = onCleanup(@() cleanup_system_track_analysis_test( ...
    original_directory, test_directory)); %#ok<NASGU>
cd(test_directory);

ref_lla = [39, 116, 0];
ref_ecef = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
rotation = ecef_to_enu_rotation(ref_lla);
to_ecef = @(enu) ref_ecef + (rotation' * double(enu(:)))';
radars = struct('id', 1, 'pos_ecef', to_ecef([0, 0, 50]));

system_template = struct('id', 1, 'time', 1, ...
    'pos_ecef', zeros(1, 3), 'vel_ecef', [100, 0, 0], ...
    'status', 'confirmed', 'source', 'ground_datalink_fusion', ...
    'is_blind_output', false, 'target_id_true', 1);
true_template = struct('id', 1, 'pos_ecef', zeros(1, 3));
snapshot_template = struct('time', 1, 'ownship_pos_ecef', ref_ecef, ...
    'true_targets', true_template, 'platform_tracks', struct([]), ...
    'system_tracks', system_template, 'ground_tracks', struct([]));
snapshots = repmat(snapshot_template, 1, 4);
for frame_index = 1:4
    platform_track = system_template;
    platform_track.id = 10;
    platform_track.time = frame_index;
    platform_track.pos_ecef = to_ecef([100 * frame_index, 0, 8000]);
    if frame_index <= 2
        platform_track.target_id_true = 1;
    else
        platform_track.target_id_true = 3;
    end

    excluded_track = system_template;
    excluded_track.id = 11;
    excluded_track.time = frame_index;
    excluded_track.pos_ecef = to_ecef([100 * frame_index, 500, 8100]);
    excluded_track.target_id_true = 1;

    tracks = [platform_track, excluded_track];
    if frame_index == 2 || frame_index == 3
        blind_track = system_template;
        blind_track.id = 20000;
        blind_track.time = frame_index;
        blind_track.pos_ecef = to_ecef([0, 80 * frame_index, 9000]);
        blind_track.vel_ecef = [0, 80, 0];
        blind_track.is_blind_output = true;
        blind_track.target_id_true = 2;
        tracks(end + 1) = blind_track; %#ok<AGROW>
    end

    truth1 = true_template;
    truth1.id = 1;
    truth1.pos_ecef = to_ecef([100 * frame_index, 0, 8000]);
    truth2 = true_template;
    truth2.id = 2;
    truth2.pos_ecef = to_ecef([0, 80 * frame_index, 9000]);
    truth3 = true_template;
    truth3.id = 3;
    truth3.pos_ecef = to_ecef([100 * frame_index, 0, 8000]);
    snapshots(frame_index).time = frame_index;
    snapshots(frame_index).true_targets = [truth1, truth2, truth3];
    snapshots(frame_index).system_tracks = tracks;
end
t2tf_3d_spatial_log = struct('static', ...
    struct('ref_lla', ref_lla, 'radars', radars), ...
    'snapshots', snapshots); %#ok<NASGU>
spatial_file = fullfile(test_directory, 't2tf_3d_spatial_log.mat');
save(spatial_file, 't2tf_3d_spatial_log');

association_template = struct('station_id', 1, 'station_track_id', 1, ...
    'platform_id', 10, 'confirmed', true);
blind_template = struct('blind_track_id', 20000, ...
    'status', 'confirmed', 'confirmed_member_count', 2, ...
    'primary_station_id', 2, 'primary_station_track_id', 7, ...
    'platform_owned', false, 'ownership_status', 'blind');
diagnostic_template = struct('current_time', 1, ...
    'platform_associations', association_template, ...
    'blind_tracks', repmat(blind_template, 0, 1));
t2tf_state_diagnostic_logs = repmat(diagnostic_template, 1, 4); %#ok<NASGU>
for frame_index = 1:4
    confirmed_association = association_template;
    confirmed_association.confirmed = frame_index ~= 3;
    excluded_association = association_template;
    excluded_association.platform_id = 11;
    excluded_association.station_track_id = 2;
    excluded_association.confirmed = false;
    t2tf_state_diagnostic_logs(frame_index).current_time = frame_index;
    t2tf_state_diagnostic_logs(frame_index).platform_associations = ...
        [confirmed_association; excluded_association];
    if frame_index == 2 || frame_index == 3
        t2tf_state_diagnostic_logs(frame_index).blind_tracks = blind_template;
    else
        t2tf_state_diagnostic_logs(frame_index).blind_tracks = ...
            repmat(blind_template, 0, 1);
    end
end
diagnostic_file = fullfile(test_directory, ...
    't2tf_state_diagnostics_log.mat');
save(diagnostic_file, 't2tf_state_diagnostic_logs');

fig = System_tracks_analyze(spatial_file, diagnostic_file);
drawnow;
assert(isgraphics(fig) && strcmp(fig.Tag, 'SystemTracksFigure'), ...
    '体系级离线展示窗口没有正常创建。');
tabs = findall(fig, 'Type', 'uitab');
assert(isempty(tabs), '统一展示版本不应再创建三个分类页签。');
children = findall(fig, 'Tag', 'SystemTrackChild');
assert(numel(children) == 3, ...
    '平台/盲区全集二分后必须保留P10、P11和B20000三个体系ID子项。');
child_ids = arrayfun(@(item) item.UserData.id, children);
assert(isequal(sort(child_ids(:))', [10, 11, 20000]), ...
    '无确认支持的P11仍必须作为非盲区平台航迹进入复选列表。');

ax = findall(fig, 'Tag', 'SystemTrackAxes');
assert(isscalar(ax), '统一页面必须只创建一个体系航迹三维坐标轴。');
platform_lines = findall(ax, 'Tag', 'SystemPlatformTrack');
blind_lines = findall(ax, 'Tag', 'SystemBlindOutputTrack');
assert(numel(platform_lines) == 2 && isscalar(blind_lines), ...
    '统一页面必须同时具有两条平台航迹和一条盲区航迹。');
platform_ids = arrayfun(@(item) item.UserData.id, platform_lines);
p10_line = platform_lines(platform_ids == 10);
p11_line = platform_lines(platform_ids == 11);
assert(isscalar(p10_line) && sum(isfinite(p10_line.XData)) == 4 && ...
    ~any(isnan(p10_line.XData)), ...
    'P10的四个实际平台输出样本必须完整保留，确认空档不得造成断线。');
assert(isscalar(p11_line) && sum(isfinite(p11_line.XData)) == 4 && ...
    ~any(isnan(p11_line.XData)), ...
    '从未获得确认支持的P11也必须完整显示四个实际平台输出样本。');

segment_boxes = findall(fig, 'Tag', ...
    'SystemPlatformTruthSegmentsChild');
assert(numel(segment_boxes) == 2, ...
    '只有P10和P11两条平台航迹应建立“分段展示真值”下级项。');
segment_box_ids = arrayfun(@(item) item.UserData.id, segment_boxes);
p10_segment_box = segment_boxes(segment_box_ids == 10);
assert(isscalar(p10_segment_box) && ~logical(p10_segment_box.Value), ...
    'P10真值分段下级项必须存在且默认不勾选。');
segment_lines = findall(ax, 'Tag', 'SystemPlatformTruthSegment');
segment_track_ids = arrayfun(@(item) item.UserData.id, segment_lines);
p10_segments = segment_lines(segment_track_ids == 10);
p10_segment_truth_ids = arrayfun(@(item) item.UserData.truth_id, p10_segments);
assert(numel(p10_segments) == 2 && ...
    isequal(sort(p10_segment_truth_ids(:))', [1, 3]) && ...
    all(strcmp({p10_segments.Visible}, 'off')), ...
    'P10必须预创建默认隐藏的T1、T3两个真值连续段。');
p10_segment_box.Value = true;
callback = p10_segment_box.ValueChangedFcn;
callback(p10_segment_box, struct());
drawnow;
assert(strcmp(p10_line.Visible, 'off') && ...
    all(strcmp({p10_segments.Visible}, 'on')), ...
    '勾选P10真值分段后必须隐藏统一色航迹并显示两条分段色航迹。');
p10_segment_labels = findall(ax, 'Tag', ...
    'SystemPlatformTruthSegmentStartLabel');
label_track_ids = arrayfun(@(item) item.UserData.id, p10_segment_labels);
p10_segment_labels = p10_segment_labels(label_track_ids == 10);
p10_label_text = string({p10_segment_labels.String});
assert(any(contains(p10_label_text, 'P10→T1')) && ...
    any(contains(p10_label_text, 'P10→T3')) && ...
    all(strcmp({p10_segment_labels.Visible}, 'on')), ...
    'P10两个真值段必须分别在段首标注P10→T1和P10→T3。');
p10_child = children(child_ids == 10);
p10_child.Value = false;
callback = p10_child.ValueChangedFcn;
callback(p10_child, struct());
drawnow;
assert(all(strcmp({p10_segments.Visible}, 'off')) && ...
    logical(p10_segment_box.Value), ...
    '关闭P10时应隐藏分段图元，但必须保留用户选择的分段模式。');
p10_child.Value = true;
callback(p10_child, struct());
drawnow;
assert(strcmp(p10_line.Visible, 'off') && ...
    all(strcmp({p10_segments.Visible}, 'on')), ...
    '重新打开P10时必须恢复其既有真值分段显示模式。');
blind_line = blind_lines(1);
assert(sum(isfinite(blind_line.XData)) == 2 && ...
    ~any(isnan(blind_line.XData)), ...
    'B20000的t=2、3实际连续输出应保持为同一连续段。');

platform_label = findall(fig, 'Tag', 'SystemSummaryPlatform');
blind_label = findall(fig, 'Tag', 'SystemSummaryBlind');
total_label = findall(fig, 'Tag', 'SystemSummaryTotal');
assert(isscalar(platform_label) && ...
    strcmp(platform_label.Text, '2 条 / 8 点（确认支持3点）'), ...
    '平台摘要必须统计全部8点，并把其中3个确认支持点仅作为子指标。');
assert(isscalar(blind_label) && strcmp(blind_label.Text, '1 条 / 2 点') && ...
    isscalar(total_label) && strcmp(total_label.Text, '3 条 / 10 点'), ...
    '盲区与总量摘要必须覆盖所有实际体系输出。');
assert(isempty(findall(fig, 'Tag', 'SystemSummaryExcluded')), ...
    '全集二分版本不应再显示“未确认平台输出（不纳入）”。');
visible_truth = findall(ax, 'Tag', 'SystemTruthTrack', 'Visible', 'on');
visible_truth_ids = arrayfun(@(item) item.UserData, visible_truth);
assert(isequal(sort(visible_truth_ids(:))', [1, 2, 3]), ...
    ['默认首个平台航迹与首条盲区航迹必须在统一页联动显示P10涉及的' ...
    'T1/T3以及盲区航迹涉及的T2真值。']);

blind_parent = findall(fig, 'Tag', 'SystemBlindParent');
blind_parent.Value = false;
callback = blind_parent.ValueChangedFcn;
callback(blind_parent, struct());
drawnow;
remaining_truth = findall(ax, 'Tag', 'SystemTruthTrack', 'Visible', 'on');
remaining_truth_ids = arrayfun(@(item) item.UserData, remaining_truth);
assert(strcmp(blind_line.Visible, 'off') && ...
    isequal(sort(remaining_truth_ids(:))', [1, 3]), ...
    ['关闭盲区父项必须隐藏盲区航迹及T2真值，同时保留平台P10涉及的' ...
    'T1和T3。']);

detail_text = findall(fig, 'Tag', 'SystemTrackDetailText');
assert(isscalar(detail_text) && any(contains(string(detail_text.Value), 'P10')) && ...
    any(contains(string(detail_text.Value), '确认关联样本：3 / 4')), ...
    '默认详情区必须展示平台航迹P10及其3/4确认支持诊断。');
fprintf('TEST_SYSTEM_TRACKS_ANALYZE_CLASSIFICATION_OK\n');
end

function cleanup_system_track_analysis_test(original_directory, test_directory)
% CLEANUP_SYSTEM_TRACK_ANALYSIS_TEST 清理分类测试创建的图窗和临时文件。
%
% 输入原工作目录与本测试明确创建的临时目录；无输出。只关闭具有新分析窗口
% 名称的图窗并递归删除该临时目录，不触碰项目目录、results或用户数据。
figures = findall(groot, 'Type', 'figure', ...
    'Name', '体系级航迹离线展示（平台 / 盲区）');
if ~isempty(figures)
    close(figures);
end
cd(original_directory);
if isfolder(test_directory)
    rmdir(test_directory, 's');
end
end
