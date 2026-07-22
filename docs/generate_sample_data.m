function generate_sample_data(out_dir)
% GENERATE_SAMPLE_DATA 生成供其他模块开发者早期调试用的样例仿真数据
%
% 生成2组10批目标样例和2组20目标棋盘式正交交叉样例, 分别导出为:
%   docs/sample_data/sample_01_cross10.mat / .json
%   docs/sample_data/sample_02_cross10.mat / .json
%
% .mat  — 完整保真数据(MATLAB原生struct, 供本项目/MATLAB下游模块直接加载)
% .json — 同等完整数据的JSON版本(供非MATLAB的其他项目/语言读取), 使用
%         jsonencode 生成, 字段与.mat中的struct字段一一对应。
%
% 每组样例包含:
%   .meta          — 种子/步长/总时长/参考原点等元信息
%   .ownship       — 本机初始状态
%   .targets       — 目标初始属性(型号/类型/敌我/初始位置速度/RCS/网格元数据等)
%   .ground_truth  — 完整真值轨迹 (本机+10目标, 每步位置/速度)
%   .sensor_meas_history — 每步全部传感器量测 (含 radar/eoir/esm/iff/adsb/tcas/ground_radar)
%
% 用法: 在 MATLAB 中运行 generate_sample_data() 即可重新生成 (需先 addpath(genpath(项目根)))
%
% 说明 (针对"同一种子是否生成相同数据"的问题, 见 claude.md §7.3):
%   本脚本生成的数据已直接导出为文件, 下游开发者应直接加载这些文件,
%   而不是依赖"用相同种子重新跑一遍生成器"来复现——种子复现依赖完全相同的
%   MATLAB版本/调用顺序/代码版本, 跨项目/跨环境并不可靠。文件才是唯一可信的
%   数据交付物。

    specs = {
        101, 'sample_01_cross10', 'random_cross10';
        202, 'sample_02_cross10', 'random_cross10';
        301, 'sample_03_groups20_perpendicular', 'groups20_perpendicular';
        302, 'sample_04_groups20_perpendicular', 'groups20_perpendicular';
    };

    if nargin < 1 || isempty(out_dir)
        out_dir = fileparts(mfilename('fullpath'));
        out_dir = fullfile(out_dir, 'sample_data');
    end
    if ~exist(out_dir, 'dir')
        mkdir(out_dir);
    end

    for si = 1:size(specs, 1)
        seed = specs{si, 1};
        name = specs{si, 2};
        scenario_kind = specs{si, 3};
        fprintf('生成样例 %s (seed=%d) ...\n', name, seed);
        sample = build_one_sample(seed, scenario_kind);

        mat_path  = fullfile(out_dir, [name '.mat']);
        json_path = fullfile(out_dir, [name '.json']);

        save(mat_path, '-struct', 'sample');

        json_txt = jsonencode(sample, 'PrettyPrint', true);
        fid = fopen(json_path, 'w', 'n', 'UTF-8');
        fprintf(fid, '%s', json_txt);
        fclose(fid);

        fprintf('  -> %s\n  -> %s\n', mat_path, json_path);
    end

    fprintf('完成。\n');
end

function sample = build_one_sample(seed, scenario_kind)

    rng(seed);
    sim_config = default_sim_config();
    sim_config.t_total  = 15;                 % 短时长, 便于早期调试快速加载
    sim_config.n_steps  = round(sim_config.t_total / sim_config.dt);
    sim_config.rng_seed = seed;
    sim_config.verbose  = false;

    opts = sim_config.scenario;
    opts.profiles = scenario_target_profiles();
    switch scenario_kind
        case 'groups20_perpendicular'
            opts.cross_time_s = sim_config.t_total * 0.5;
            [ownship, targets, sensor_config] = scenario_crossing_groups20(sim_config, opts);
        otherwise
            opts.n_targets = 10;                      % 十批目标
            [ownship, targets, sensor_config] = scenario_random_airspace(sim_config, opts);
    end
    ground_truth = run_ground_truth(ownship, targets, sim_config);

    n_steps = sim_config.n_steps;
    sensor_meas_history      = cell(n_steps, 1);
    ground_radar_meas_history = cell(n_steps, 1);

    for k = 1:n_steps
        t = k * sim_config.dt;
        os = struct();
        os.pos_ecef = ground_truth.ownship_traj.pos_ecef(:, k)';
        os.pos_lla  = ground_truth.ownship_traj.pos_lla(:, k)';
        os.vel_ecef = ground_truth.ownship_traj.vel_ecef(:, k)';
        os.attitude = ownship.attitude;
        os.sensors  = ownship.sensors;
        os.time     = t;
        os.step     = k;

        sensor_meas_history{k}       = run_sensor_models(ground_truth, os, sensor_config, t, k);
        ground_radar_meas_history{k} = run_ground_radar_models(ground_truth, sim_config, t, k);
    end

    % ----- 组装样例struct (字段与说明见文件头注释) -----
    sample = struct();

    sample.meta = struct( ...
        'seed', seed, ...
        'dt_s', sim_config.dt, ...
        't_total_s', sim_config.t_total, ...
        'n_steps', n_steps, ...
        'n_targets', numel(targets), ...
        'scenario_kind', scenario_kind, ...
        'ref_lla', sim_config.ref_lla, ...
        'coord_sys', sim_config.coord_sys, ...
        'note', '仅供早期联调使用的简化样例数据, 非最终交付格式');

    sample.ownship = struct( ...
        'pos_lla0', ownship.pos_lla, ...
        'vel_ned0', ownship.vel_ned, ...
        'attitude', ownship.attitude, ...
        'motion_model', ownship.motion_model, ...
        'sensors', {ownship.sensors});

    tgt_list = repmat(struct('id',0,'type_code',0,'type_name_en','','model_name','', ...
        'affiliation',0,'pos_lla0',[0 0 0],'vel_ned0',[0 0 0],'rcs',0, ...
        'has_iff',false,'has_adsb',false,'is_emitter',false, ...
        'group_id','','grid_row',0,'grid_column',0,'grid_altitude_layer',0, ...
        'relative_path',struct()), ...
        1, numel(targets));
    for i = 1:numel(targets)
        tgt_list(i).id           = targets(i).id;
        tgt_list(i).type_code    = targets(i).type_code;
        tgt_list(i).type_name_en = targets(i).type_name_en;
        tgt_list(i).model_name   = targets(i).model_name;
        tgt_list(i).affiliation  = targets(i).affiliation;
        tgt_list(i).pos_lla0     = targets(i).pos_lla;
        tgt_list(i).vel_ned0     = targets(i).vel_ned;
        tgt_list(i).rcs          = targets(i).rcs;
        tgt_list(i).has_iff      = targets(i).has_iff;
        tgt_list(i).has_adsb     = targets(i).has_adsb;
        tgt_list(i).is_emitter   = targets(i).is_emitter;
        if isfield(targets(i), 'group_id')
            tgt_list(i).group_id = targets(i).group_id;
        end
        if isfield(targets(i), 'grid_row')
            tgt_list(i).grid_row = targets(i).grid_row;
        end
        if isfield(targets(i), 'grid_column')
            tgt_list(i).grid_column = targets(i).grid_column;
        end
        if isfield(targets(i), 'grid_altitude_layer')
            tgt_list(i).grid_altitude_layer = targets(i).grid_altitude_layer;
        end
        if isfield(targets(i), 'relative_path') && isstruct(targets(i).relative_path)
            tgt_list(i).relative_path = targets(i).relative_path;
        end
    end
    sample.targets = tgt_list;

    % 真值轨迹 (仅调试可见, 生产算法不应依赖此字段做关联)
    sample.ground_truth = struct( ...
        'time', ground_truth.timestamps, ...
        'ownship_pos_ecef', ground_truth.ownship_traj.pos_ecef', ...
        'ownship_vel_ecef', ground_truth.ownship_traj.vel_ecef', ...
        'target_pos_ecef', {arrayfun(@(tt) tt.pos_ecef', ground_truth.target_traj, 'UniformOutput', false)}, ...
        'target_vel_ecef', {arrayfun(@(tt) tt.vel_ecef', ground_truth.target_traj, 'UniformOutput', false)}, ...
        'target_id_true', [ground_truth.target_info.id], ...
        'target_info', tgt_list);

    sample.sensor_meas_history       = sensor_meas_history;
    sample.ground_radar_meas_history = ground_radar_meas_history;

end
