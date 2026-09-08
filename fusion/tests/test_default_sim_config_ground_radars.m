function test_default_sim_config_ground_radars()
% TEST_DEFAULT_SIM_CONFIG_GROUND_RADARS 验证GUI使用的四站默认配置。
%
% 测试目标：
%   simulation_gui启动时直接把default_sim_config().ground_radars写入
%   app.ground_radars，配置弹窗又只读该数组生成表格。因此本测试验证默认
%   配置工厂的输出，即可覆盖“首次点击按钮显示四站”的数据契约，而无需启动
%   或修改GUI主体。
%
% 验收内容：
%   1. 默认恰有GR1～GR4四个站，ID连续且顺序稳定；
%   2. 经纬高与约定的北、东、南、西四站完全一致；
%   3. 每站最大距离均为600 km，内部单位保持m；
%   4. 每站保留完整地面雷达参数，修改配置副本中的一站不会改变其他站。
project_root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(project_root, 'config'), '-begin');

sim_config = default_sim_config();
radars = sim_config.ground_radars;
expected_lla = [ ...
    39.45, 116.00, 50; ...
    39.00, 116.58, 50; ...
    38.55, 116.00, 50; ...
    39.00, 115.42, 50];

assert(numel(radars) == 4 && isequal([radars.id], 1:4), ...
    '默认地面雷达站必须恰为按GR1～GR4排序的四个站。');
assert(isequal(vertcat(radars.pos_lla), expected_lla), ...
    '默认四站的经纬高与GUI约定不一致。');
assert(all(arrayfun(@(radar) ...
    radar.params.max_range == 600e3, radars)), ...
    '默认四站的最大距离必须均为600km。');

required_params = {'pd', 'sigma_range', 'sigma_az', 'sigma_el', ...
    'sigma_rdot', 'data_rate', 'datalink_latency'};
assert(all(isfield(radars(1).params, required_params)), ...
    '默认站未完整继承既有地面雷达测量与数据链参数。');
radars(1).params.max_range = 123e3;
assert(all(arrayfun(@(radar) ...
    radar.params.max_range == 600e3, radars(2:4))), ...
    '编辑一个雷达站的参数不应联动修改其他站。');

fprintf('TEST_DEFAULT_SIM_CONFIG_GROUND_RADARS_OK\n');
end
