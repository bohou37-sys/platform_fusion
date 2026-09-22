function test_analyze_algorithm_time_frames(output_directory)
% TEST_ANALYZE_ALGORITHM_TIME_FRAMES 验证总耗时、阶段分解、旧日志兼容及无分位值展示。
% 输入：可选截图目录；省略则不导出。输出无；耗时ms、仿真时刻s。
% 临时MAT夹具覆盖仅逐帧/仅逐包/两者皆有/单帧/损坏阶段和无报文子集。
% 只关闭本测试入口创建的图窗，不读取或改写正式仿真结果。
if nargin<1,output_directory='';end
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));addpath(genpath(root));
folder=tempname;mkdir(folder);cleanup=onCleanup(@()finish(folder)); %#ok<NASGU>
path=fullfile(folder,'timing.mat');
r=struct('time',0,'frame_index',1,'total_ms',15,'input_ms',1, ...
    'packet_ms',5,'blind_ms',4,'output_ms',3,'diagnostic_ms',2,'packet_count',0);
t2tf_frame_metrics=repmat(r,1,4);
for k=1:4
    t2tf_frame_metrics(k).time=k-1;t2tf_frame_metrics(k).frame_index=k;
    t2tf_frame_metrics(k).packet_count=2*mod(k,2);
end
t2tf_eval_metrics=struct('time',1,'algo_time_ms',3);
save(path,'t2tf_frame_metrics','t2tf_eval_metrics');
analyze_algorithm_time(path);drawnow;
fig=findall(groot,'Type','figure','Tag','AlgorithmTiming');assert(isscalar(fig));
assert(numel(findall(fig,'Type','uitab'))==3);
table=findall(fig,'Tag','FrameTimingSummary');assert(isequal([table.Data{:,2}],[4 2 2]));
assert(all([table.Data{:,3}]==15)&&all([table.Data{:,4}]==15));
phase=findall(fig,'Tag','PhaseTimingSummary');assert(abs(sum([phase.Data{:,4}])-100)<1e-8);
ax=findall(fig,'Tag','PacketTimingSummaryAxes');assert(numel(findall(ax,'Type','bar'))==2);
legends=findall(fig,'Type','legend');
for k=1:numel(legends),assert(~any(contains(string(legends(k).String),'95')));end
if ~isempty(output_directory)
    exportapp(fig,fullfile(output_directory,'frame_timing_preview.png'));
    group=findall(fig,'Type','uitabgroup');pages=findall(group,'Type','uitab');
    group.SelectedTab=pages(strcmp({pages.Title},'阶段耗时'));drawnow;
    exportapp(fig,fullfile(output_directory,'phase_timing_preview.png'));
end
close(fig);
save(path,'t2tf_eval_metrics');analyze_algorithm_time(path);drawnow;
fig=findall(groot,'Type','figure','Tag','AlgorithmTiming');
assert(numel(findall(fig,'Type','uitab'))==1);
labels=findall(fig,'Type','uilabel');assert(any(contains(string({labels.Text}),'旧日志未记录')));
close(fig);
t2tf_frame_metrics=t2tf_frame_metrics(1);t2tf_frame_metrics.packet_count=0;
save(path,'t2tf_frame_metrics');analyze_algorithm_time(path);drawnow;
fig=findall(groot,'Type','figure','Tag','AlgorithmTiming');
table=findall(fig,'Tag','FrameTimingSummary');assert(table.Data{2,2}==0&&isnan(table.Data{2,3}));
close(fig);
t2tf_frame_metrics.total_ms=100;save(path,'t2tf_frame_metrics');
try
    analyze_algorithm_time(path);error('Test:ExpectedFailure','损坏的完整耗时不应静默展示。');
catch err
    assert(strcmp(err.identifier,'T2TA:InvalidFrameTiming'));
end
fprintf('TEST_ANALYZE_ALGORITHM_TIME_FRAMES_OK\n');
end

function finish(folder)
% FINISH 清理本测试计时图窗和唯一临时结果目录。
% 输入：tempname路径；输出无。目录须位于系统临时区，异常退出同样执行清理。
close(findall(groot,'Type','figure','Tag','AlgorithmTiming'));
assert(startsWith(folder,tempdir));if isfolder(folder),rmdir(folder,'s');end
end
