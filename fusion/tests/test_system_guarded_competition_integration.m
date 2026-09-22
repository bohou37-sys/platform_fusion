function test_system_guarded_competition_integration()
% TEST_SYSTEM_GUARDED_COMPETITION_INTEGRATION 验证保护模式贯通正式入口和诊断。
% 职责：在真实地面航迹生成/延迟报文入口中，检验强证据交换仍在第三包生效。
% 输入/输出：无；在独立临时results目录运行新默认及显式fixed对照，不覆盖正式结果。
% 单位：ECEF位置m、速度m/s、角度rad、时刻s；固定输入，不依赖随机真值。
% 约束：候选与正式输出分离，交换原子提交，权重及多轮审核诊断可追溯。
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));addpath(genpath(root));
initial=init_system_fusion_state(struct());assert_new_defaults(initial.options.platform_assoc);
configured=init_system_fusion_state(default_sim_config());
assert_new_defaults(configured.options.platform_assoc);
original=pwd;folder=tempname;mkdir(folder);mkdir(fullfile(folder,'results'));
cleanup=onCleanup(@() finish(original,folder)); %#ok<NASGU>
cd(folder);
for weight_mode={'default','fixed'}
    clear run_system_fusion
    ref=[30 110 1000];center=wgs84_to_ecef(ref(1),ref(2),ref(3));
    xyz=[ned_to_ecef([1e4 0 0],center,ref);ned_to_ecef([10500 0 0],center,ref)];
    assoc=struct('diagnostic_level','replay');
    if strcmp(weight_mode{1},'fixed')
        assoc.assignment_mode='guarded_competition';
        assoc.confirmed_weight_mode='fixed';assoc.confirmed_cost_weight=.7;
    end
    cfg=struct('dt',1,'ref_lla',ref,'reset_tracks',true, ...
        'ground_radars',struct('id',1,'pos_lla',ref,'params',struct('datalink_latency',2)), ...
        'system_fusion',struct('datalink_interval_s',1, ...
        'ground_track_reporting',struct('min_warmup_s',0),'platform_assoc',assoc));
    for t=0:10
        cfg.reset_tracks=t==0;order=[1 2];if t>=4,order=[2 1];end
        tracks=[platform(t,101,xyz(order(1),:),7),platform(t,102,xyz(order(2),:),8)];
        [outputs,~,diag]=run_system_fusion(tracks,report(t),cfg);
        if t==8
            a=diag.platform_associations;a=a([a.confirmed]);
            pairs=sortrows([[a.station_track_id]',[a.platform_id]']);
            assert(isequal(pairs,[1 102;2 101]),'保护模式未按第三包整组完成明显纠错。');
            for k=1:2
                selected=outputs([outputs.id]==pairs(k,2));bindings=selected.sensor_batch_bindings;
                bindings=bindings([bindings.sensor_id]==7);
                assert(isscalar(bindings)&&bindings.sensor_batch_id==pairs(k,1));
            end
        end
    end
    data=load(fullfile(folder,'results','t2tf_micro_log.mat'));
    events=data.t2tf_micro_logs;events=events([events.station_track_id]==1);
    pending=events([events.sample_time]==4);committed=events([events.sample_time]==6);
    assert(isscalar(pending)&&pending.platform_id==102&&pending.effective_platform_id==101);
    assert(strcmp(pending.switch_action,'pending')&&pending.switch_streak==1);
    assert(pending.arrival_time==6&&pending.effective_platform_state_time==4);
    assert(norm(pending.effective_platform_assoc_pos_ecef-xyz(2,:))<1e-5);
    assert(committed.effective_platform_id==102&&committed.switch_streak==3&& ...
        strcmp(committed.switch_action,'commit'));
    assert(isfinite(pending.incumbent_weight)&&pending.incumbent_weight>=.5&& ...
        pending.incumbent_weight<=1&&ischar(pending.establishment_reason));
    if strcmp(weight_mode{1},'fixed')
        assert(abs(pending.incumbent_weight-.7)<1e-12);
    else
        assert(pending.incumbent_weight>.7&&pending.incumbent_healthy_samples>0, ...
            '未显式设置模式的正式入口没有使用动态权重新默认。');
    end
    metrics=load(fullfile(folder,'results','t2tf_metrics_log.mat'));
    packets=metrics.t2tf_eval_metrics;d=packets([packets.sample_time]==4).competition_diagnostic;
    assert(isfield(d,'original_groups')&&isfield(d,'guard_attempts')&& ...
        isfield(d,'establishment_reasons')&&d.guard_schema_version==2);
    q=d.groups(strcmp({d.groups.action},'pending'));
    assert(isscalar(q)&&q.incumbent_gain>q.required_gain&& ...
        all(q.local_losses<=q.local_loss_budgets+1e-9));
    assert(all([packets.direct_assignment_count]==0),'保护模式错误地走了优先直分配。');
end
fprintf('TEST_SYSTEM_GUARDED_COMPETITION_INTEGRATION_OK\n');
end

function assert_new_defaults(o)
% ASSERT_NEW_DEFAULTS 验证空配置归一器与正式默认配置采用同一候选默认策略。
% 输入归一化platform_assoc选项，输出无；时间s、代价无量纲，偏差直接失败。
% 固定显式旧模式回归由另一测试承担，本函数只检查预期发布的保护/动态参数。
assert(strcmp(o.assignment_mode,'guarded_competition')&&strcmp(o.confirmed_weight_mode,'age'));
expected=struct('confirmed_cost_weight',.7,'confirmed_weight_floor',.5, ...
    'confirmed_weight_time_s',50,'confirmed_weight_min_samples',3, ...
    'switch_min_gain_abs',.5,'switch_min_gain_rel',.1,'switch_gain_cap_ratio',.9, ...
    'switch_local_loss_abs',5,'switch_local_loss_rel',.6,'switch_resolve_max_iterations',3);
names=fieldnames(expected);
for j=1:numel(names)
    assert(abs(o.(names{j})-expected.(names{j}))<1e-12, ...
        '保护模式默认参数%s与验证候选不一致。',names{j});
end
end

function x=platform(t,id,pos,truth)
% PLATFORM 构造确认平台状态，位置ECEF/m、速度m/s、状态时刻s。
% 输入平台身份、时刻、位置和仅离线使用的真值；输出常协方差struct，无副作用。
x=struct('id',id,'time',t,'pos_ecef',pos,'vel_ecef',[0 0 0], ...
    'cov',diag([100 100 100 20 20 20].^2),'status','confirmed', ...
    'source','platform_fusion','sensor_attrs',struct(), ...
    'contributing_sources',{{'platform_fusion'}},'target_id_true',truth);
end

function x=report(t)
% REPORT 构造两目标静止地面量测，距离m、角度rad、径向速度m/s、时刻s。
% 输入独立采样时刻；输出正式地面报告，批号由生产跟踪器生成，不由测试指定。
d=struct('meas_type','range_az_el_rdot','meas_value',[1e4 0 0 0], ...
    'meas_cov',diag([30 .2*pi/180 .2*pi/180 3].^2),'local_track_id',73, ...
    'target_id_true',7,'attributes',struct('rcs',5,'type',3,'friendfoe',1, ...
    'military',1,'interClass',2));
d(2)=d(1);d(2).meas_value(1)=10500;d(2).local_track_id=74;d(2).target_id_true=8;
x=struct('sensor_id',1,'sensor_type','ground_radar','time',t, ...
    'updated',true,'n_detections',2,'detections',d);
end

function finish(original,folder)
% FINISH 异常或正常结束时恢复原工作目录，清理本次唯一临时结果目录。
% 输入原目录和tempname路径；无输出，不删除或移动正式工程结果。
clear run_system_fusion
cd(original);
assert(startsWith(folder,tempdir),'测试清理路径必须位于系统临时目录。');
if isfolder(folder),rmdir(folder,'s');end
end
