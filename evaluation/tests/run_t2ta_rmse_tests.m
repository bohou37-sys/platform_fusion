function run_t2ta_rmse_tests()
% RUN_T2TA_RMSE_TESTS 运行精确 T2TA RMSE 与确认绑定回归测试。

projectRoot = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(projectRoot), '-begin');

test_compute_t2ta_rmse();
test_t2ta_analyzer_smoke();
test_t2tf_micro_log_rmse_schema();
test_system_confirmed_binding_direct_assignment();

fprintf('ALL_T2TA_RMSE_TESTS_OK\n');
end
