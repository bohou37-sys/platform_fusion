function test_fusion_track_table()
% TEST_FUSION_TRACK_TABLE 验证威胁排序、跨批号域识别配对和显示几何。
% 输入/输出：无；断言失败抛错，成功输出稳定OK标记。
% 单位：合成距离m、速度m/s、角度deg、score无量纲；不使用生产结果或真值。
% 默认/约束：全部数据在内存构造，验证输出不改动输入，覆盖未知、空帧和紧凑历史；
% 仅检验显示侧转换，不运行或修改其他分系统算法，无GUI/磁盘副作用。

    ownship = struct('pos_ecef', wgs84_to_ecef(39, 116, 8000), ...
        'pos_lla', [39, 116, 8000]);
    target_pos = ned_to_ecef([3000, 4000, -1000], ownship.pos_ecef, ownship.pos_lla);
    template = struct('id', 0, 'time', 12.5, 'pos_ecef', target_pos, ...
        'vel_ecef', [100, 0, 0], 'type_code', 1, 'affiliation', 1, ...
        'status', 'confirmed', 'source', 'system');
    tracks = repmat(template, 1, 5);
    ids = [19, 7, 3, 5, 11];
    identity = repmat(struct('id', 0, 'label', '', 'affil', 2, 'conf', 0.75), 1, 5);
    for index = 1:5
        tracks(index).id = ids(index);
        % 正式识别输出可能使用另一批号域；按原始航迹顺序逐条输出。
        identity(index).id = 100 + index;
        identity(index).label = sprintf('识别%d', ids(index));
    end
    threat = struct('id', {11, 3, 19, 7}, 'score', {0, 0.9, 0.5, 0.9}, ...
        'level_label', {'无威胁', '高威胁', '中威胁', '高威胁'});
    original_tracks = tracks;
    [rows, columns] = build_fusion_track_table(tracks, identity, threat, ownship);
    assert(numel(columns) == 16);
    assert(isequal(cell2mat(rows(:, 2))', [3, 7, 19, 11, 5]));
    assert(isequal(cell2mat(rows(1:4, 3))', [0.9, 0.9, 0.5, 0]));
    assert(strcmp(rows{5, 3}, '--'));
    assert(strcmp(rows{1, 5}, '识别3') && strcmp(rows{1, 6}, '我方'));
    assert(abs(rows{1, 7} - sqrt(26)) < 0.001);
    assert(abs(rows{1, 8} - atan2d(4000, 3000)) < 0.01);
    assert(abs(rows{1, 9} - atan2d(1000, 5000)) < 0.01);
    assert(rows{1, 11} == 100);
    assert(isequal(tracks, original_tracks));

    % 低威胁真实0必须排在未知之前，NaN/Inf不得伪装为评估分数。
    threat(1).score = Inf;
    threat(2).score = NaN;
    rows = build_fusion_track_table(tracks, [], threat, ownship);
    assert(rows{1, 2} == 7 && rows{2, 2} == 19);
    assert(all(strcmp(rows(3:end, 3), '--')));
    partial = identity(1);
    partial.id = 7;
    partial.label = '精确匹配';
    rows = build_fusion_track_table(tracks, partial, [], ownship);
    assert(strcmp(rows{cell2mat(rows(:, 2)) == 7, 5}, '精确匹配'));
    tracks(3).status = 'deleted';
    rows = build_fusion_track_table(tracks, identity, [], struct());
    assert(size(rows, 1) == 4 && ~any(cell2mat(rows(:, 2)) == 3));
    assert(all(strcmp(rows(:, 7), '--')));
    assert(strcmp(rows{1, 5}, '识别5'));

    [empty_rows, empty_columns] = build_fusion_track_table([], [], [], struct());
    assert(isequal(size(empty_rows), [0, 16]) && isequal(columns, empty_columns));
    [history_tracks, ~, history_identity, history_threat] = ...
        compact_runtime_history_frame(original_tracks, [], identity, threat, struct());
    history_rows = build_fusion_track_table(history_tracks, history_identity, history_threat, ownship);
    current_rows = build_fusion_track_table(original_tracks, identity, threat, ownship);
    assert(isequal(history_rows, current_rows));
    fprintf('TEST_FUSION_TRACK_TABLE_OK\n');
end
