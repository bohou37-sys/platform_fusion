function test_system_weighted_competition_integration()
% TEST_SYSTEM_WEIGHTED_COMPETITION_INTEGRATION 验证正式报文入口的加权交换与日志。
% 无输入/输出；在独立临时目录运行固定输入的两轮策略对照，不覆盖工程结果。
% 两个站级目标相隔500m，平台在t=4s互换位置；链路时延2s，旧边始终门内。
% 显式weighted_competition须在采样4/5/6s考察后、到达8s整组换配；legacy保持旧配对。
% 同时验证正式绑定、双时标、候选/生效位置分离、矩阵与协方差重放一致性。
root=fileparts(fileparts(fileparts(mfilename('fullpath')))); addpath(genpath(root));
original=pwd; folder=tempname; mkdir(folder); mkdir(fullfile(folder,'results'));
guard=onCleanup(@() finish(original,folder)); %#ok<NASGU>
cd(folder);
for mode={'weighted_competition','legacy_direct'}
    clear run_system_fusion
    ref=[30 110 1000]; center=wgs84_to_ecef(ref(1),ref(2),ref(3));
    xyz=[ned_to_ecef([1e4 0 0],center,ref); ned_to_ecef([10500 0 0],center,ref)];
    cfg=struct('dt',1,'ref_lla',ref,'reset_tracks',true, ...
        'ground_radars',struct('id',1,'pos_lla',ref,'params',struct('datalink_latency',2)), ...
        'system_fusion',struct('datalink_interval_s',1, ...
        'ground_track_reporting',struct('min_warmup_s',0), ...
        'platform_assoc',struct('diagnostic_level','replay', ...
        'assignment_mode',mode{1},'confirmed_weight_mode','fixed','confirmed_cost_weight',.7)));
    % 两轮均显式声明策略，避免生产默认提升后改变旧模式回归含义。
    for t=0:10
        cfg.reset_tracks=t==0;
        order=[1 2]; if t>=4, order=[2 1]; end
        tracks=[platform(t,101,xyz(order(1),:),7), platform(t,102,xyz(order(2),:),8)];
        [outputs,~,diag]=run_system_fusion(tracks,report(t),cfg);
        if t==8
            a=diag.platform_associations; a=a([a.confirmed]);
            pairs=sortrows([[a.station_track_id]',[a.platform_id]']);
            expected=[1 102;2 101];
            if strcmp(mode{1},'legacy_direct'), expected=[1 101;2 102]; end
            assert(isequal(pairs,expected),'正式入口的第3包交换未按策略生效。');
            for k=1:2
                output=outputs([outputs.id]==expected(k,2));
                binding=output.sensor_batch_bindings;
                binding=binding([binding.sensor_id]==7);
                assert(isscalar(binding)&&binding.sensor_batch_id==expected(k,1), ...
                    '输出批号绑定与整组提交后的账本不一致。');
            end
        end
    end
    data=load(fullfile(folder,'results','t2tf_micro_log.mat'));
    e=data.t2tf_micro_logs; e=e([e.station_track_id]==1);
    if strcmp(mode{1},'weighted_competition')
        held=e([e.sample_time]==4); switched=e([e.sample_time]==6);
        assert(isscalar(held)&&held.platform_id==102&&held.effective_platform_id==101, ...
            '考察第一包的候选/正式ID没有正确分离。');
        assert(held.arrival_time==6&&held.effective_platform_state_time==4&& ...
            held.switch_streak==1&&strcmp(held.switch_action,'pending'));
        assert(norm(held.platform_assoc_pos_ecef-xyz(1,:))<1e-5&& ...
            norm(held.effective_platform_assoc_pos_ecef-xyz(2,:))<1e-5, ...
            '候选位置被误用为旧生效关系的位置。');
        assert(switched.effective_platform_id==102&&switched.switch_streak==3&& ...
            strcmp(switched.switch_action,'commit')&& ...
            strcmp(switched.confirmation_reason,'competitive_switch'));
        [position,~,time]=t2ta_effective_platform_state(held);
        assert(norm(position-xyz(2,:))<1e-5&&time==4);
        metrics=load(fullfile(folder,'results','t2tf_metrics_log.mat'));
        packets=metrics.t2tf_eval_metrics;
        packet=packets([packets.sample_time]==4); d=packet.competition_diagnostic;
        for r=1:numel(d.ground_ids)
            for c=1:numel(d.platform_ids)
                delta=d.ground_states(:,r)-d.platform_states(:,c);
                S=d.ground_covariance+d.platform_covariances(:,:,c);
                assert(abs(delta'*(S\delta)-d.raw_d2(r,c))<1e-8, ...
                    '保存的6D状态/协方差无法复现实际候选代价。');
            end
        end
        assert(all([packets.direct_assignment_count]==0),'新模式仍发生优先直分配。');
    else
        late=e([e.sample_time]>=4);
        assert(all([late.effective_platform_id]==101), '旧策略对照未维持健康确认配对。');
    end
end
fprintf('TEST_SYSTEM_WEIGHTED_COMPETITION_INTEGRATION_OK\n');
end

function x=platform(t,id,pos,truth)
% PLATFORM 构造静止的确认平台输入，位置ECEF/m，速度m/s，时间s。
% 输入身份/时刻/位置/离线真值；输出常协方差平台struct；真值不进入候选代价。
x=struct('id',id,'time',t,'pos_ecef',pos,'vel_ecef',[0 0 0], ...
    'cov',diag([100 100 100 20 20 20].^2),'status','confirmed', ...
    'source','platform_fusion','sensor_attrs',struct(), ...
    'contributing_sources',{{'platform_fusion'}},'target_id_true',truth);
end

function x=report(t)
% REPORT 构造两条无噪静止目标的地面量测，距离m、方位俯仰rad、径向速度m/s。
% 输入采样时刻s；输出正式ground_radar报告，站级批号由生产跟踪器自主生成。
d=struct('meas_type','range_az_el_rdot','meas_value',[1e4 0 0 0], ...
    'meas_cov',diag([30 .2*pi/180 .2*pi/180 3].^2),'local_track_id',73, ...
    'target_id_true',7,'attributes',struct('rcs',5,'type',3,'friendfoe',1, ...
    'military',1,'interClass',2));
d(2)=d(1); d(2).meas_value(1)=10500; d(2).local_track_id=74; d(2).target_id_true=8;
x=struct('sensor_id',1,'sensor_type','ground_radar','time',t, ...
    'updated',true,'n_detections',2,'detections',d);
end

function finish(original,folder)
% FINISH 恢复原目录并清理本测试tempname目录；异常退出时同样执行。
% 输入原绝对目录和测试目录；无输出，仅允许清理系统临时目录下的本次目录。
clear run_system_fusion
cd(original);
assert(startsWith(folder,tempdir),'测试清理路径必须位于系统临时目录。');
if isfolder(folder), rmdir(folder,'s'); end
end
