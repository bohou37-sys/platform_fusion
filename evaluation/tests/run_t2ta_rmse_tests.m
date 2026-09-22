function run_t2ta_rmse_tests()
% RUN_T2TA_RMSE_TESTS 运行精确 T2TA RMSE 与确认绑定回归测试。
%
% 统一入口按依赖顺序运行纯RMSE、多站/单帧统计、地面站与T2TA分析器、
% 三维航迹/错联父子筛选、体系航迹分析器、日志schema、阶段A状态模板、
% 阶段B独立站级跟踪/复合身份、固定真值分组站级滤波、阶段C独立链路、阶段D
% 多站平台关联、阶段E
% 盲区跨链唯一航迹、阶段F平台—盲区接管/恢复、体系内部平台历史轻量化、
% 平台/盲区确认关系主动打破、站级上报门控、空间快照、盲区旁路诊断、
% 确认直分配、加权竞争/三包原子切换和地面来源绑定测试。测试前移除项目根
% results搜索路径，防止临时测试目录中的相对日志被同名
% 路径抢占。

projectRoot = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(projectRoot), '-begin');
remove_project_results_from_path(projectRoot);

test_compute_t2ta_rmse();
test_compute_t2ta_multistation_metrics();
test_compute_t2ta_single_frame_metrics();
test_t2ta_analyzer_smoke();
test_t2ta_single_frame_association_rate_smoke();
test_ground_station_tracks_five_target_paging();
test_ground_station_tracks_detail_scroll();
test_ground_station_tracks_3d_gap_segmentation();
test_ground_station_tracks_3d_batch_hierarchy();
test_ground_station_tracks_3d_full_batch_mode();
test_ground_station_tracks_3d_view_focus();
test_t2ta_tracks_detail_scroll();
test_t2ta_tracks_3d_track_tree();
test_t2ta_tracks_3d_wrong_relation_tree();
test_system_tracks_analyze_classification();
test_stage_g_multistation_analysis_smoke();
remove_project_results_from_path(projectRoot);
test_t2tf_micro_log_rmse_schema();
test_system_fusion_stage_a_state();
test_system_fusion_stage_b_station_tracking();
test_system_fusion_truth_grouped_station_tracking();
test_system_fusion_stage_c_independent_links();
test_system_fusion_stage_d_multi_station_platform_association();
test_system_fusion_stage_e_blind_multi_link_fusion();
test_system_fusion_stage_f_platform_blind_handover();
test_compact_system_fusion_platform_history();
test_system_confirmed_binding_direct_assignment();
test_system_confirmed_binding_break_state_machine();
test_platform_weighted_competition();
test_system_weighted_competition_integration();
test_system_blind_confirmed_binding_break_state_machine();
test_system_fusion_ground_track_reporting_gate();
test_system_sensor_batch_bindings();
test_run_fusion_system_spatial_snapshot();
test_analyze_blind_algorithm_diagnostics();
test_blind_algorithm_diagnostic_observer();

fprintf('ALL_T2TA_RMSE_TESTS_OK\n');
end

function remove_project_results_from_path(projectRoot)
% REMOVE_PROJECT_RESULTS_FROM_PATH 防止生产结果目录遮蔽临时测试日志。
%
% 输入：
%   projectRoot - track项目绝对根目录。函数只检查其直接子目录results。
%
% 输出：
%   无。若results当前位于MATLAB搜索路径，则将其移除；目录不存在或未加入
%   路径时静默返回。函数不删除任何文件，也不改变当前工作目录。
resultsDirectory = fullfile(projectRoot, 'results');
pathEntries = strsplit(path, pathsep);
if any(strcmpi(pathEntries, resultsDirectory))
    rmpath(resultsDirectory);
end
end
