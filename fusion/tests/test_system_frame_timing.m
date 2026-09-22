function [inputs, outputs] = test_system_frame_timing()
% TEST_SYSTEM_FRAME_TIMING 验证逐帧计时覆盖空包、多站同帧、无包维护及末帧保存。
% 输入：无。输出：固定输入cell和对应体系输出cell，供外部基线回放逐帧比对。
% 单位：仿真时间s、位置m、速度m/s、计时ms。所有结果写入独立临时目录。
% 约束：不覆盖正式日志；检查阶段守恒、旧单包明细包含于新计时、reset清空。
root=fileparts(fileparts(fileparts(mfilename('fullpath')))); addpath(genpath(root));
folder=tempname; mkdir(folder); cleanup=onCleanup(@()finish(folder)); %#ok<NASGU>
clear run_system_fusion
ref=[30 110 1000]; center=wgs84_to_ecef(ref(1),ref(2),ref(3));
xyz=ned_to_ecef([10000 0 0],center,ref);
stations=repmat(struct('id',1,'pos_lla',ref,'params',struct('datalink_latency',0)),1,2);
stations(2).id=4; stations(2).params.datalink_latency=1;
cfg=struct('dt',.25,'t_total',5.25,'ref_lla',ref,'reset_tracks',false, ...
    'ground_radars',stations,'results_dir',fullfile(folder,'results'), ...
    'system_fusion',struct('datalink_interval_s',1, ...
    'ground_track_reporting',struct('min_warmup_s',0)));
times=0:.25:5.25; inputs=cell(size(times)); outputs=cell(size(times));
for k=1:numel(times)
    t=times(k); cfg.reset_tracks=k==1;
    platform=struct('id',101,'time',t,'pos_ecef',xyz,'vel_ecef',[0 0 0], ...
        'cov',diag([100 100 100 20 20 20].^2),'status','confirmed', ...
        'source','platform_fusion','sensor_attrs',struct(), ...
        'contributing_sources',{{'platform_fusion'}},'target_id_true',7);
    d=struct('meas_type','range_az_el_rdot','meas_value',[10000 0 0 0], ...
        'meas_cov',diag([30 .2*pi/180 .2*pi/180 3].^2), ...
        'local_track_id',73,'target_id_true',7,'attributes',struct());
    d(2)=d(1); d(2).target_id_true=8; d(2).local_track_id=74; d(2).meas_value(1)=20000;
    if t<2, d=d([]); end
    reports=repmat(struct('sensor_id',1,'sensor_type','ground_radar','time',t, ...
        'updated',true,'n_detections',numel(d),'detections',d),1,2);
    reports(2).sensor_id=4;
    inputs{k}={platform,reports,cfg};
    [outputs{k},~,diagnostics]=run_system_fusion(inputs{k}{:});
    row=diagnostics.frame_timing;
    assert(row.frame_index==k && row.time==t && row.total_ms>=0);
    assert(abs(row.total_ms-sum([row.input_ms,row.packet_ms,row.blind_ms, ...
        row.output_ms,row.diagnostic_ms]))<1e-6);
    if k==1, observed=row; else, observed(k)=row; end %#ok<AGROW>
end
assert(any([observed.packet_count]==0)&&any([observed.packet_count]==2));
assert(any([observed.packet_count]>0 & [observed.target_count]==0),'空心跳必须进入逐帧记录。');
assert(any([observed.blind_count]>0),'夹具必须实际执行盲区建轨维护。');
log=load(fullfile(cfg.results_dir,'t2tf_metrics_log.mat'));
assert(isequaln(log.t2tf_frame_metrics,observed),'末帧计时未完整保存。');
assert(log.t2tf_frame_timing_meta.includes_in_memory_diagnostics);
assert(log.t2tf_frame_timing_meta.simulation_step_s==cfg.dt);
packets=log.t2tf_eval_metrics;
assert(~isempty(packets),'夹具必须实际执行平台关联。');
for k=1:numel(observed)
    nested=sum([packets([packets.arrival_time]==observed(k).time).algo_time_ms]);
    assert(nested<=observed(k).packet_ms+1e-6,'嵌套关联明细不能超过整段逐包处理。');
end
% 无平台/无历史快照时仍记录所有接收步，不依赖旧eval_stat是否产生。
clear run_system_fusion
cfg.t_total=2.25;
for k=1:10
    args=inputs{k}; args{1}=[]; args{3}=cfg; args{3}.reset_tracks=k==1;
    run_system_fusion(args{:});
end
empty_history=load(fullfile(cfg.results_dir,'t2tf_metrics_log.mat'));
assert(numel(empty_history.t2tf_frame_metrics)==10);
assert(isempty(empty_history.t2tf_eval_metrics));
% 同一函数实例正式reset必须清空上一轮帧序号和日志。
args=inputs{1}; args{3}.t_total=0; args{3}.reset_tracks=true;
run_system_fusion(args{:});
reset=load(fullfile(cfg.results_dir,'t2tf_metrics_log.mat'));
assert(numel(reset.t2tf_frame_metrics)==1 && reset.t2tf_frame_metrics.frame_index==1);
fprintf('TEST_SYSTEM_FRAME_TIMING_OK\n');
end

function finish(folder)
% FINISH 清除测试persistent状态并删除唯一临时目录。
% 输入：tempname目录。输出无；仅允许系统临时目录下的目标，不触碰正式results。
clear run_system_fusion
assert(startsWith(folder,tempdir));
if isfolder(folder),rmdir(folder,'s');end
end
