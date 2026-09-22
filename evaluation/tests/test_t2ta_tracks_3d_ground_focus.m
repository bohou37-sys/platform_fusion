function test_t2ta_tracks_3d_ground_focus()
% TEST_T2TA_TRACKS_3D_GROUND_FOCUS 验证三级目录、配色、取景与起点投影排布。
%
% 职责：构造GR1/批号2、GR1/批号7、GR4/批号2及无有效航迹的GR8，覆盖同站
% 多批号、跨站同号、同批号真值变化、无效位置和稀疏站号。通过正式UI回调
% 检查独立显隐、向上汇总、颜色稳定、图例/起点身份；使用远处载机和雷达验证
% 聚焦只包含可见航迹，空选择不改范围，单点及平台分段仍能聚焦，全局恢复。
% 输入/输出：无；失败assert，成功打印完成标志。坐标为ECEF/ENU m，时间s，
% 仅在临时目录保存合成日志，退出时清理自身图窗和临时文件，不运行在线算法。
root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
if ~isfile(fullfile(root, 'T2TA_tracks_analyze.m'))
    root = fileparts(which('T2TA_tracks_analyze'));
end
addpath(genpath(root), '-begin');
work = tempname; mkdir(work);
previous_figures = findall(groot, 'Type', 'figure');
cleanup = onCleanup(@() cleanup_ground_focus(work, previous_figures));
ref_lla = [39 116 0];
ref = wgs84_to_ecef(ref_lla(1), ref_lla(2), ref_lla(3));
target_info = [struct('id', 2), struct('id', 9)];
target_traj(1) = struct('time', 1:3, 'pos_ecef', ...
    (ref + [100 20 8000; 200 20 8000; 300 20 8000])');
target_traj(2) = struct('time', 1:3, 'pos_ecef', ...
    (ref + [6000 40 9000; 6100 40 9000; 6200 40 9000])');
ground_truth = struct('target_info', target_info, 'target_traj', target_traj);
radars = [struct('id', 1, 'pos_lla', [39.5 116.5 50]), ...
    struct('id', 4, 'pos_lla', [38.5 115.5 50]), ...
    struct('id', 8, 'pos_lla', [39.2 115.8 50])];
sim_config = struct('ref_lla', ref_lla, 't_total', 3, 'ground_radars', radars);
lite_results = struct('ground_truth', ground_truth, 'sim_config', sim_config);
save(fullfile(work, 'sim_results_lite.mat'), 'lite_results');
base = struct('time', 1, 'arrival_time', 1, 'sample_time', 1, ...
    'packet_sequence', 1, 'station_id', 1, 'ground_id', 2, ...
    'station_track_id', 2, 'true_id', 2, 'platform_id', 2, ...
    'platform_true_id', 2, 'effective_platform_id', 2, ...
    'effective_platform_true_id', 2, 'effective_association_confirmed', true, ...
    'association_confirmed', true, 'expected_platform_present', true, ...
    'association_stage', 'platform', 'assignment_method', 'hungarian', ...
    'decision_outcome', 'confirmed_correct', 'status', 'correct', ...
    'd2', 1, 'window_hits', 2, 'window_str', '[1 1 0]', ...
    'ground_pos_ecef', ref, 'platform_assoc_pos_ecef', ref, ...
    'platform_assoc_vel_ecef', [100 0 0], 'platform_state_time', 1);
t2tf_micro_logs = repmat(base, 1, 10);
pairs = [1 2; 1 7; 4 2];
for pair_index = 1:3
    for time = 1:3
        index = (pair_index - 1) * 3 + time;
        item = base;
        item.station_id = pairs(pair_index, 1);
        item.station_track_id = pairs(pair_index, 2); item.ground_id = item.station_track_id;
        item.time = time; item.arrival_time = time; item.sample_time = time;
        item.packet_sequence = time; item.platform_state_time = time;
        item.ground_pos_ecef = ref + [(pair_index - 1)*6000 + time*100, 20, 8000];
        if pair_index == 1 && time == 2
            item.true_id = 9; item.platform_id = 9; item.platform_true_id = 9;
            item.effective_platform_id = 9; item.effective_platform_true_id = 9;
        end
        item.platform_assoc_pos_ecef = item.ground_pos_ecef;
        t2tf_micro_logs(index) = item;
    end
end
t2tf_micro_logs(10) = base;
t2tf_micro_logs(10).station_id = 4;
t2tf_micro_logs(10).station_track_id = 8;
t2tf_micro_logs(10).ground_id = 8;
t2tf_micro_logs(10).ground_pos_ecef = [NaN NaN NaN];
t2tf_micro_log_meta = struct('schema_version', 3, 'station_ids', [1 4 8], ...
    'station_datalink_interval_s', [1 1 1], 'window_m', 2, 'window_n', 3);
micro_file = fullfile(work, 't2tf_micro_log.mat');
save(micro_file, 't2tf_micro_logs', 't2tf_micro_log_meta');
platform = struct('id', 2, 'pos_ecef', ref, 'vel_ecef', [100 0 0], 'target_id_true', 2);
snapshots = repmat(struct('time', 1, 'platform_tracks', platform, ...
    'ownship_pos_ecef', ref + [-60000 0 7000]), 1, 3);
for time = 1:3
    platform.pos_ecef = ref + [100*time 0 8000];
    snapshots(time).time = time;
    snapshots(time).platform_tracks = platform;
    if time == 2
        p9 = platform; p9.id = 9; p9.target_id_true = 9;
        p9.pos_ecef = ref + [6100 40 9000];
        snapshots(time).platform_tracks = [platform p9];
    end
end
t2tf_3d_spatial_log = struct('snapshots', snapshots);
save(fullfile(work, 't2tf_3d_spatial_log.mat'), 't2tf_3d_spatial_log');
T2TA_tracks_analyze(micro_file); drawnow;
main = findall(groot, 'Type', 'figure', 'Name', '体系级航迹关联结果分析');
table = findall(main, 'Tag', 'T2TATargetSelectionTable');
for index = 1:size(table.Data, 1), table.Data{index, 1} = true; end
button = findall(main, 'Type', 'uibutton', 'Text', '展示三维航迹');
button.ButtonPushedFcn(button, struct()); drawnow;
viewer = findall(groot, 'Type', 'figure', 'Name', 'T2TA三维诊断（2个目标）');
assert(isscalar(viewer));
verify_ground_focus_petal_layout(viewer);
parent = findall(viewer, 'Tag', 'T2TA3DGroundParent');
stations = findall(viewer, 'Tag', 'T2TA3DGroundStation');
leaves = findall(viewer, 'Tag', 'T2TA3DGroundChild');
assert(isscalar(parent) && numel(stations) == 3 && numel(leaves) == 3, ...
    '三级目录必须按复合批号计数，忽略无有效位置的批号，不按真值拆叶项。');
s1 = stations(arrayfun(@(h) h.UserData.station_id == 1, stations));
s8 = stations(arrayfun(@(h) h.UserData.station_id == 8, stations));
a = ground_focus_leaf(leaves, 1, 2); b = ground_focus_leaf(leaves, 1, 7);
c = ground_focus_leaf(leaves, 4, 2);
assert(parent.Layout.Column(1) == 1 && s1.Layout.Column(1) == 2 && ...
    a.Layout.Column == 3 && strcmp(s8.Enable, 'off') && ~s8.Value);
assert(norm(a.FontColor-b.FontColor)>0.3 && norm(a.FontColor-c.FontColor)>0.3, ...
    '同站不同批号及跨站同号需要不同颜色。');
lines = findall(viewer, 'Tag', 'T2TA3DGroundTrack');
alines = lines(arrayfun(@(h) h.UserData.station_id == 1 && ...
    h.UserData.station_track_id == 2, lines));
assert(numel(alines) == 2 && all(arrayfun(@(h) isequal(h.Color,a.FontColor),alines)));
assert(sum(arrayfun(@(h) strcmp(h.HandleVisibility,'on'),alines)) == 1, ...
    '同批号真值段共用颜色，图例只能出现一次。');
starts = findall(viewer, 'Tag', 'T2TA3DGroundStartLabel');
assert(any(strcmp({starts.String}, a.Text)), '起点标签应明确站号和批号。');
toggle_ground_focus_box(a, false);
assert(all(arrayfun(@(h) strcmp(h.Visible,'off'),alines)) && s1.Value && parent.Value);
toggle_ground_focus_box(b, false); assert(~s1.Value && c.Value && parent.Value);
toggle_ground_focus_box(c, false); assert(~parent.Value);
toggle_ground_focus_box(s1, true); assert(a.Value && b.Value && ~c.Value && parent.Value);
toggle_ground_focus_box(parent, true); assert(all([leaves.Value]) && ~s8.Value);
saved_color = a.FontColor;
toggle_ground_focus_box(parent, false); toggle_ground_focus_box(a, true);
assert(isequal(a.FontColor,saved_color) && ~b.Value && ~c.Value);
toggle_ground_focus_box(findall(viewer,'Tag','T2TA3DTruthParent'),false);
toggle_ground_focus_box(findall(viewer,'Tag','T2TA3DPlatformParent'),false);
focus = findall(viewer, 'Tag', 'T2TA3DFocusView');
global_view = findall(viewer, 'Tag', 'T2TA3DGlobalView');
ax = findall(viewer, 'Tag', 'T2TA3DDiagnosticAxis');
global_limits = [ax.XLim;ax.YLim;ax.ZLim];
original_data = arrayfun(@(h) {h.XData,h.YData,h.ZData}, lines, 'UniformOutput', false);
view(ax,[27 19]); camzoom(ax,2); angle=ax.View;
focus.ButtonPushedFcn(focus,struct()); drawnow;
focus_limits = [ax.XLim;ax.YLim;ax.ZLim];
assert(all(diff(focus_limits,1,2)<diff(global_limits,1,2)) && norm(ax.View-angle)<1e-8, ...
    '聚焦应排除远处背景与隐藏航迹，并保留角度。');
for index=1:numel(alines)
    xyz=[alines(index).XData(:),alines(index).YData(:),alines(index).ZData(:)];
    xyz=xyz(all(isfinite(xyz),2),:);
    assert(all(all(xyz>=focus_limits(:,1)' & xyz<=focus_limits(:,2)')), ...
        '所选航迹全部有效坐标必须落在聚焦范围内。');
end
for repeat=1:2
    global_view.ButtonPushedFcn(global_view,struct()); drawnow;
    assert(max(abs([ax.XLim;ax.YLim;ax.ZLim]-global_limits),[],'all')<1e-7);
    focus.ButtonPushedFcn(focus,struct()); drawnow;
    assert(max(abs([ax.XLim;ax.YLim;ax.ZLim]-focus_limits),[],'all')<1e-7);
end
assert(a.Value && ~b.Value && ~c.Value && norm(ax.View-angle)<1e-8);
assert(isequaln(original_data,arrayfun(@(h) {h.XData,h.YData,h.ZData}, ...
    lines,'UniformOutput',false)), '取景不能改写轨迹坐标。');
toggle_ground_focus_box(parent,false);
pchildren=findall(viewer,'Tag','T2TA3DPlatformChild');
p9=pchildren(arrayfun(@(h) h.UserData.track_id==9,pchildren));
toggle_ground_focus_box(p9,true);
segments=findall(viewer,'Tag','T2TA3DPlatformTruthSegmentsChild');
seg9=segments(arrayfun(@(h) h.UserData.track_id==9,segments));
toggle_ground_focus_box(seg9,true);
focus.ButtonPushedFcn(focus,struct()); drawnow;
single_limits=[ax.XLim;ax.YLim;ax.ZLim];
assert(all(isfinite(single_limits),'all') && all(diff(single_limits,1,2)>0), ...
    '单点真值分段模式必须可聚焦，不能读到隐藏的原平台线。');
toggle_ground_focus_box(p9,false);
focus.ButtonPushedFcn(focus,struct()); drawnow;
assert(isequal([ax.XLim;ax.YLim;ax.ZLim],single_limits), ...
    '空选择只提示，不得改变视图或把背景当作所选航迹。');
fprintf('TEST_T2TA_TRACKS_3D_GROUND_FOCUS_OK\n');
clock = getappdata(ax, 'T2TA3DLabelTimer');
delete(viewer);
assert(~isvalid(clock), '关闭三维窗口必须释放专属排版计时器。');
end

function verify_ground_focus_petal_layout(viewer)
% VERIFY_GROUND_FOCUS_PETAL_LAYOUT 验证投影避让、显隐合并刷新和锚点坐标稳定。
% 输入本测试三维窗口，无输出；用真实UI视角属性触发监听，等待0.5 s完成合并。
% 坐标单位m、投影误差px。隐藏文字不得参与排布，原始数据点及轴界限不得改变；
% 检查实际文字中心落在预定屏幕框内，重访同一视图确定，计时器空闲时停止。
ax = findall(viewer, 'Tag', 'T2TA3DDiagnosticAxis');
labels = getappdata(ax, 'T2TA3DStartLabels');
limits = [ax.XLim; ax.YLim; ax.ZLim];
lines = findall(ax, 'Type', 'line');
lines = lines(endsWith(string({lines.Tag}), 'Start'));
points = arrayfun(@(h) {h.XData,h.YData,h.ZData}, lines, 'UniformOutput', false);
original_view = ax.View;
for angle = [25 20; 130 50; original_view]'
    view(ax, angle'); pause(0.5); drawnow;
    assert(isequal([ax.XLim;ax.YLim;ax.ZLim], limits));
    assert(isequaln(points, arrayfun(@(h) {h.XData,h.YData,h.ZData}, ...
        lines, 'UniformOutput', false)), '排布不能移动起点符号。');
    for index = 1:numel(labels)
        item = labels(index);
        if ~strcmp(item.Visible, 'on') || ~isappdata(item, 'T2TA3DLabelScreenBox'), continue; end
        rectangle = getappdata(item, 'T2TA3DLabelScreenBox');
        item.Units = 'pixels'; position = item.Position(1:2); item.Units = 'data';
        assert(norm(position - rectangle(1:2) - rectangle(3:4)/2) < 1e-5, ...
            '换视角后文字必须按真实屏幕投影重新散开。');
        leader = getappdata(item, 'T2TA3DStartLeaderHandle');
        anchor = getappdata(item, 'T2TA3DStartAnchorENU');
        assert(isequal([leader.XData(1),leader.YData(1),leader.ZData(1)],anchor));
    end
end
clock = getappdata(ax, 'T2TA3DLabelTimer');
assert(strcmp(clock.Running, 'off'), '静止后不应持续运行排版计时器。');
end

function leaf = ground_focus_leaf(boxes, station_id, track_id)
% GROUND_FOCUS_LEAF 按无单位站号和批号提取唯一叶框；缺失或重复时assert失败。
leaf=boxes(arrayfun(@(h) h.UserData.station_id==station_id && ...
    h.UserData.station_track_id==track_id,boxes));
assert(isscalar(leaf));
end

function toggle_ground_focus_box(box, value)
% TOGGLE_GROUND_FOCUS_BOX 设置一个复选框并调用正式回调；不涉及任何数据修改。
box.Value=value; box.ValueChangedFcn(box,struct()); drawnow;
end

function cleanup_ground_focus(work, previous_figures)
% CLEANUP_GROUND_FOCUS 关闭本测试新增窗口并清理自身临时目录；已有窗口保留。
% 输入work是本测试由tempname创建的绝对路径，previous_figures是执行前句柄。
% 无输出；仅在目录仍位于系统临时根下时递归清理，不访问项目结果或用户文件。
figures=setdiff(findall(groot,'Type','figure'),previous_figures);
delete(figures);
if isfolder(work) && startsWith(lower(work),lower(tempdir))
    rmdir(work,'s');
end
end
