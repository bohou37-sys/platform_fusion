function test_target_type_taxonomy()
% TEST_TARGET_TYPE_TAXONOMY 验证仿真侧正式链路只使用统一五类目标类型。

    catalog = target_type_catalog();
    assert(isequal([catalog.code], 1:5));
    assert(isequal({catalog.name_cn}, {'战斗机', '非战斗机', '导弹', '舰船', '其它'}));

    db = target_database();
    assert(all(ismember([db.type_code], 1:5)));
    assert_target_database_type_mapping(db);

    for idx = 1:numel(catalog)
        target = create_target(idx, catalog(idx).code, 0, ...
            [39, 116, 8000], [200, 0, 0], 1, 'CV', [], struct());
        assert(strcmp(target.type_name_en, catalog(idx).name_en));
    end

    profiles = scenario_target_profiles();
    assert(all(ismember([profiles.type_code], 1:5)));
    assert(~any(ismember({profiles.name_cn}, {'民航机', '直升飞机', '运输机', '预警机'})));

    sim_config = default_sim_config();
    assert(~isfield(sim_config.scenario, 'range_resolution'));
    sim_config.scenario.n_targets = 20;
    rng(42);
    [~, random_targets] = scenario_random_airspace(sim_config, ...
        struct('n_targets', 20));
    assert(all(ismember([random_targets.type_code], 1:5)));

    [~, crossing_targets] = scenario_crossing_groups20(sim_config);
    [~, close_targets] = scenario_crossing_close_groups20(sim_config);
    [~, parallel_targets] = scenario_parallel_separated_groups20(sim_config);
    assert(all(ismember([crossing_targets.type_code], 1:5)));
    assert(all(ismember([close_targets.type_code], 1:5)));
    assert(all(ismember([parallel_targets.type_code], 1:5)));
    assert_structured_scene_type_counts(crossing_targets);
    assert_structured_scene_type_counts(close_targets);
    assert_structured_scene_type_counts(parallel_targets);

    fprintf('TEST_TARGET_TYPE_TAXONOMY_OK\n');
end

function assert_target_database_type_mapping(db)
    % 物理型号保持不变，仅映射到对外统一五类目标类型。
    expected_names = {'AH-64', 'P-3C', 'F-16', 'BrahMos', ...
        'B737', 'MQ-9', 'Y-20', 'KJ-2000'};
    expected_codes = [2, 2, 1, 3, 2, 2, 2, 2];
    assert(isequal({db.name}, expected_names));
    assert(isequal([db.type_code], expected_codes));
end

function assert_structured_scene_type_counts(targets)
    % 三个20目标调试场景保持相同的对外类别统计。
    type_codes = [targets.type_code];
    assert(sum(type_codes == 1) == 2);
    assert(sum(type_codes == 2) == 16);
    assert(sum(type_codes == 3) == 2);
    assert(~any(ismember(type_codes, [4, 5])));
end
