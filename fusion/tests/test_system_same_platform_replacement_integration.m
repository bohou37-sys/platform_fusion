function test_system_same_platform_replacement_integration()
% TEST_SYSTEM_SAME_PLATFORM_REPLACEMENT_INTEGRATION 验证真实报文入口及输出的三包交接。
% 无输入输出；静止地面目标经生产雷达跟踪/延迟报文发送，单平台移至挑战者附近。
% 位置ECEF/m，速度m/s，角度rad，时间s。所有MAT日志写独立临时results并清理。
% 检查平台绑定无空档、运动状态不被改写、旧成员保留以及候选/生效日志分离。
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));addpath(genpath(root));
original=pwd;folder=tempname;mkdir(folder);mkdir(fullfile(folder,'results'));
cleanup=onCleanup(@()finish(original,folder)); %#ok<NASGU>
cd(folder);
for mode={'age','fixed'}
    clear run_system_fusion
    ref=[30 110 1000];center=wgs84_to_ecef(ref(1),ref(2),ref(3));
    assoc=struct('confirmed_weight_mode',mode{1},'confirmed_cost_weight',.5,'diagnostic_level','replay');
    cfg=struct('dt',1,'ref_lla',ref,'reset_tracks',true, ...
        'ground_radars',struct('id',1,'pos_lla',ref,'params',struct('datalink_latency',2)), ...
        'system_fusion',struct('datalink_interval_s',1, ...
        'ground_track_reporting',struct('min_warmup_s',0),'platform_assoc',assoc));
    for t=0:10
        cfg.reset_tracks=t==0;range=10000;if t>=4,range=10450;end
        pos=ned_to_ecef([range 0 0],center,ref);
        track=struct('id',101,'time',t,'pos_ecef',pos,'vel_ecef',[0 0 0], ...
            'cov',diag([100 100 100 20 20 20].^2),'status','confirmed', ...
            'source','platform_fusion','sensor_attrs',struct(), ...
            'contributing_sources',{{'platform_fusion'}},'target_id_true',7);
        [outputs,~,diagnostic]=run_system_fusion(track,report(t),cfg);
        if t>=4
            selected=outputs([outputs.id]==101);bindings=selected.sensor_batch_bindings;
            bindings=bindings([bindings.sensor_id]==7);
            wanted=1;if t>=8,wanted=2;end
            assert(isscalar(bindings)&&bindings.sensor_batch_id==wanted,'交接期间平台绑定缺失或提前切换。');
            assert(isequal(selected.pos_ecef,track.pos_ecef)&&isequal(selected.vel_ecef,track.vel_ecef)&&isequal(selected.cov,track.cov));
            a=diagnostic.platform_associations;a=a([a.confirmed]);
            assert(isscalar(a)&&a.station_track_id==wanted&&a.platform_id==101);
        end
    end
    micro=load(fullfile(folder,'results','t2tf_micro_log.mat'));
    events=micro.t2tf_micro_logs;
    old=events([events.station_track_id]==1&[events.sample_time]==4);
    pending=events([events.station_track_id]==2&[events.sample_time]==4);
    released=events([events.station_track_id]==1&[events.sample_time]==6);
    committed=events([events.station_track_id]==2&[events.sample_time]==6);
    assert(isscalar(old)&&old.effective_platform_id==101&&old.effective_association_confirmed);
    assert(isscalar(pending)&&pending.platform_id==101&&~pending.effective_association_confirmed);
    assert(strcmp(pending.switch_kind,'same_platform_replacement')&&pending.switch_streak==1&&pending.switch_required_count==3);
    assert(pending.replacement_old_ground_id==1&&pending.replacement_new_ground_id==2&&pending.replacement_platform_id==101);
    assert(pending.replacement_gain>pending.switch_required_gain);
    assert(~released.effective_association_confirmed&&strcmp(released.establishment_reason,'released_by_same_platform_replacement'));
    assert(committed.effective_association_confirmed&&committed.effective_platform_id==101&&committed.switch_streak==3);
    assert(strcmp(committed.confirmation_reason,'same_platform_replacement')&&released.direct_break_count==0);
    assert(micro.t2tf_micro_log_meta.schema_version==7);
    metrics=load(fullfile(folder,'results','t2tf_metrics_log.mat'));
    assert(metrics.t2tf_metrics_log_meta.schema_version==6);
    packets=metrics.t2tf_eval_metrics;d=packets([packets.sample_time]==6).competition_diagnostic;
    assert(d.guard_schema_version==2&&d.replacement_count==1&&d.released_member_count==1&&d.health.break_count==0);
    % 原成员仍继续收到报文；退出平台关系不等于删除数据链目标。
    assert(any([events.station_track_id]==1&[events.sample_time]>6));
end
fprintf('TEST_SYSTEM_SAME_PLATFORM_REPLACEMENT_INTEGRATION_OK\n');
end

function x=report(t)
% REPORT 构造同站两条静止地面目标的原始量测；批号由生产跟踪器分配。
% 输入采样时刻s，输出range/az/el/rdot报告，单位m/rad/mps；真值仅离线评价。
d=struct('meas_type','range_az_el_rdot','meas_value',[1e4 0 0 0], ...
    'meas_cov',diag([30 .2*pi/180 .2*pi/180 3].^2),'local_track_id',73, ...
    'target_id_true',7,'attributes',struct('rcs',5,'type',3,'friendfoe',1,'military',1,'interClass',2));
d(2)=d(1);d(2).meas_value(1)=10500;d(2).local_track_id=74;d(2).target_id_true=8;
x=struct('sensor_id',1,'sensor_type','ground_radar','time',t,'updated',true,'n_detections',2,'detections',d);
end

function finish(original,folder)
% FINISH 恢复工作目录并清理本次tempname临时结果，不删除正式工程数据。
% 输入原路径及临时目录绝对路径，无输出；先验证临时路径前缀再递归清理。
clear run_system_fusion
cd(original);assert(startsWith(folder,tempdir),'测试目录必须位于系统临时目录。');
if isfolder(folder),rmdir(folder,'s');end
end
