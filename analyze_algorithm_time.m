function analyze_algorithm_time(mat_file_path)
% ANALYZE_ALGORITHM_TIME 展示接收端逐帧完整耗时、阶段分解及分站关联明细。
% 输入：mat_file_path为可选MAT路径，默认本项目results/t2tf_metrics_log.mat。
% 输出：无；创建图窗并打印平均值/最大值，所有耗时单位ms、仿真时间单位s。
% 口径：完整耗时包含解包、关联、盲区、接管、输出及内存诊断；不含发送端
% 仿真、磁盘落盘和绘图。逐包algo_time_ms为嵌套明细，不能再加到逐帧总量。
% 兼容：旧日志仅展示分站关联并明确提示；无报文但有逐帧记录仍可正常展示。
% 不补算缺失耗时，不覆盖结果文件；新口径必须重新运行仿真后获得。
project_root = fileparts(mfilename('fullpath'));
if nargin < 1 || isempty(mat_file_path)
    mat_file_path = fullfile(project_root,'results','t2tf_metrics_log.mat');
end
[packets,frames,phase_fields,phase_labels] = load_timing_data(mat_file_path);
if isempty(packets) && isempty(frames)
    error('T2TA:EmptyTimingLog','日志中没有有效的逐帧或逐包耗时记录。');
end
if isempty(frames)
    name = '体系级T2TA算法耗时（多雷达站）';
else
    name = '体系级关联融合每帧处理耗时';
end
fig = uifigure('Name',name,'Position',[100 80 1380 820], ...
    'Color','w','Tag','AlgorithmTiming');
layout = uigridlayout(fig,[1 1],'Padding',[10 10 10 10]);
tabs = uitabgroup(layout);
if ~isempty(frames)
    draw_frame_timing(uitab(tabs,'Title','每帧总耗时'),frames);
    draw_phase_timing(uitab(tabs,'Title','阶段耗时'),frames,phase_fields,phase_labels);
else
    fprintf('旧日志未记录完整逐帧耗时；以下仅为分站单包关联处理耗时。\n');
end
draw_packet_timing(uitab(tabs,'Title','分站单包关联耗时'),packets,isempty(frames));
end

function [packets,frames,fields,labels] = load_timing_data(path)
% LOAD_TIMING_DATA 读取新旧日志并检查逐帧计时字段和阶段守恒。
% 输入：MAT路径。输出：规范化逐包/逐帧struct和阶段字段/标签cell数组。
% 时间s、耗时ms；旧日志缺逐帧变量返回空。新日志字段缺失、非有限、负值或
% 阶段总和不一致时报错，避免把损坏数据当完整耗时；不猜测或伪造新指标。
if isstring(path) && isscalar(path), path=char(path); end
if ~ischar(path) || ~isfile(path)
    error('T2TA:MissingTimingLog','未找到耗时日志。');
end
data=load(path);
fields={'input_ms','packet_ms','blind_ms','output_ms','diagnostic_ms'};
labels={'输入与接收维护','逐包平台关联处理','盲区与缓存维护','接管与输出','诊断与其余维护'};
raw=struct([]);
if isfield(data,'t2tf_eval_metrics') && isstruct(data.t2tf_eval_metrics)
    raw=data.t2tf_eval_metrics;
end
packets=normalize_packet_metrics(raw);
frames=struct([]);
if ~isfield(data,'t2tf_frame_metrics') || isempty(data.t2tf_frame_metrics), return; end
frames=data.t2tf_frame_metrics;
required=[{'time','frame_index','packet_count','total_ms'},fields];
if ~isstruct(frames) || ~all(isfield(frames,required))
    error('T2TA:InvalidFrameTiming','逐帧耗时日志缺少必要字段。');
end
for k=1:numel(frames)
    for j=1:numel(required)
        value=frames(k).(required{j});
        if ~isnumeric(value) || ~isscalar(value) || ~isfinite(value) || value<0
            error('T2TA:InvalidFrameTiming','逐帧耗时日志存在非法字段值。');
        end
    end
    phase_sum=0;
    for j=1:numel(fields), phase_sum=phase_sum+frames(k).(fields{j}); end
    if abs(phase_sum-frames(k).total_ms)>max(1e-6,frames(k).total_ms*1e-8)
        error('T2TA:InvalidFrameTiming','阶段耗时之和与本帧总耗时不一致。');
    end
end
[~,order]=sortrows([[frames.time]',[frames.frame_index]'],[1 2]);
frames=frames(order);
end

function draw_frame_timing(tab,frames)
% DRAW_FRAME_TIMING 绘制所有处理步的总耗时及按报文有无划分的摘要。
% 输入：父页签、完整逐帧记录；输出无。横轴仿真s，纵轴实测ms。
% 有报文帧是packet_count>0，包含空心跳；空子集显示NaN，不伪造零耗时。
layout=uigridlayout(tab,[3 1],'RowHeight',{'1x',135,44},'Padding',[12 12 12 12]);
ax=uiaxes(layout,'Tag','FrameTimingAxes');
time=[frames.time]; total=[frames.total_ms]; active=[frames.packet_count]>0;
plot(ax,time,total,'-','Color',[.15 .40 .70],'LineWidth',1.1,'DisplayName','每帧总耗时');
hold(ax,'on');
if any(active)
    plot(ax,time(active),total(active),'.','Color',[.85 .35 .10], ...
        'MarkerSize',9,'DisplayName','有新报文的帧');
end
hold(ax,'off'); grid(ax,'on'); legend(ax,'Location','best');
xlabel(ax,'仿真时间（s）'); ylabel(ax,'每帧处理耗时（ms）');
title(ax,'体系级关联融合每帧处理耗时（不含日志落盘及绘图）');
masks={true(size(active)),active,~active}; names={'全部帧','有新报文的帧','无新报文的帧'};
rows=cell(3,4);
fprintf('=== 体系级接收端完整逐帧耗时（含内存诊断，不含落盘及绘图）===\n');
for k=1:3
    values=total(masks{k}); [average,peak]=timing_summary(values);
    rows(k,:)={names{k},numel(values),average,peak};
    fprintf('%s: %d帧，平均 %.3f ms，最大 %.3f ms\n',names{k},numel(values),average,peak);
end
uitable(layout,'Data',rows,'ColumnName',{'统计范围','帧数','平均耗时（ms）','最大耗时（ms）'}, ...
    'ColumnWidth',{'1x','1x','1x','1x'},'RowName',{},'Tag','FrameTimingSummary');
uilabel(layout,'Text','每帧汇总全部到期报文和公共盲区处理；无新报文帧仍包含维护开销。统计包含内存评估与诊断，不包含地面站生成/发送仿真。', ...
    'WordWrap','on','FontColor',[.35 .40 .46]);
end

function draw_phase_timing(tab,frames,fields,labels)
% DRAW_PHASE_TIMING 展示互斥阶段堆叠曲线及均值/最大值/累计占比。
% 输入：页签、逐帧记录、五阶段字段和中文标签；输出无，时间s、耗时ms。
% 占比按各阶段累计耗时除以全部帧总耗时计算；总量为0时占比记0。
layout=uigridlayout(tab,[3 1],'RowHeight',{'1x',200,40},'Padding',[12 12 12 12]);
ax=uiaxes(layout,'Tag','PhaseTimingAxes');
values=zeros(numel(frames),numel(fields));
for j=1:numel(fields), values(:,j)=[frames.(fields{j})]'; end
if numel(frames)>1
    shapes=area(ax,[frames.time],values,'LineStyle','none');
else
    shapes=bar(ax,frames.time,values,'stacked');
end
% 独立图例代理避免部分MATLAB版本在隐藏页签初始化Area图例时出现SceneNode错误。
colors=lines(numel(fields)); proxies=gobjects(1,numel(fields)); hold(ax,'on');
for j=1:numel(fields)
    set(shapes(j),'FaceColor',colors(j,:),'HandleVisibility','off');
    proxies(j)=plot(ax,NaN,NaN,'-','Color',colors(j,:),'LineWidth',6);
end
hold(ax,'off');
grid(ax,'on'); xlabel(ax,'仿真时间（s）'); ylabel(ax,'阶段耗时（ms）');
title(ax,'接收端各阶段耗时（堆叠总高度等于本帧总耗时）');
legend(ax,proxies,labels,'Location','best');
denominator=sum([frames.total_ms]); rows=cell(numel(fields),4);
for j=1:numel(fields)
    [average,peak]=timing_summary(values(:,j));
    fraction=100*sum(values(:,j))/max(denominator,eps);
    rows(j,:)={labels{j},average,peak,fraction};
end
uitable(layout,'Data',rows,'ColumnName',{'处理阶段','平均耗时（ms）','最大耗时（ms）','累计耗时占比（%）'}, ...
    'ColumnWidth',{'1x','1x','1x','1x'},'RowName',{},'Tag','PhaseTimingSummary');
uilabel(layout,'Text','分站单包关联耗时已包含在“逐包平台关联处理”中，不再重复计入总量。各阶段最大值可能出现在不同帧。', ...
    'WordWrap','on','FontColor',[.35 .40 .46]);
end

function draw_packet_timing(tab,packets,legacy_only)
% DRAW_PACKET_TIMING 保留旧口径的分站单包关联曲线，仅展示平均和最大值。
% 输入：页签、规范化逐包记录、是否只有旧口径；输出无。时间s、耗时ms。
% 空数据展示说明而不报错；旧日志提示无法推算完整耗时，不把公共阶段分摊到站。
layout=uigridlayout(tab,[3 1],'RowHeight',{45,'2x','1x'},'Padding',[12 12 12 12]);
message='局部明细：仅数据链—平台关联及其诊断，不含解包、盲区处理和输出组装。';
if legacy_only
    message=['旧日志未记录完整逐帧耗时，需重新仿真。当前仅展示分站单包关联耗时。 ' message];
end
uilabel(layout,'Text',message,'WordWrap','on','FontColor',[.45 .30 .10]);
ax=uiaxes(layout,'Tag','PacketTimingAxes'); summary=uiaxes(layout,'Tag','PacketTimingSummaryAxes');
if isempty(packets)
    title(ax,'当前日志没有单包平台关联计时记录');
    return;
end
ids=unique([packets.station_id],'sorted'); colors=lines(numel(ids));
bars=zeros(numel(ids),2); hold(ax,'on');
for k=1:numel(ids)
    selected=packets([packets.station_id]==ids(k)); values=[selected.algo_time_ms];
    plot(ax,[selected.arrival_time],values,'.-','Color',colors(k,:), ...
        'LineWidth',1.1,'MarkerSize',8,'DisplayName',sprintf('GR%d',ids(k)));
    [bars(k,1),bars(k,2)]=timing_summary(values);
    fprintf('GR%d 单包关联: %d包，平均 %.3f ms，最大 %.3f ms\n',ids(k),numel(values),bars(k,1),bars(k,2));
end
hold(ax,'off'); grid(ax,'on'); legend(ax,'Location','best');
xlabel(ax,'数据链报文到达时间（s）'); ylabel(ax,'单包关联耗时（ms）');
title(ax,'各雷达站单包平台关联处理耗时（局部明细）');
% 两列为均值和最大值；逐列作图也兼容只有一个雷达站时的MATLAB向量语义。
hold(summary,'on');
bar(summary,(1:numel(ids))-.18,bars(:,1),.32,'DisplayName','平均值');
bar(summary,(1:numel(ids))+.18,bars(:,2),.32,'DisplayName','最大值');
hold(summary,'off'); grid(summary,'on');
xticks(summary,1:numel(ids));
xticklabels(summary,arrayfun(@(id)sprintf('GR%d',id),ids,'UniformOutput',false));
xlim(summary,[.4,numel(ids)+.6]); ylabel(summary,'耗时（ms）');
title(summary,'分雷达站耗时摘要'); legend(summary,'Location','best');
end

function [average,peak] = timing_summary(values)
% TIMING_SUMMARY 计算有限样本均值和最大值，供图表及命令行统一使用。
% 输入：耗时ms向量；输出：两个ms标量。无有限样本时返回NaN，不用0代替缺测。
values=values(isfinite(values));
if isempty(values), average=NaN; peak=NaN; else, average=mean(values); peak=max(values); end
end

function metrics = normalize_packet_metrics(raw)
% NORMALIZE_PACKET_METRICS 将新旧逐包关联记录规范化为固定字段。
%
% 输入：
%   raw - 原始struct数组；缺站号按GR1，缺到达时间按time，非法耗时记录跳过。
%   耗时单位ms、仿真时间s；仅用于显示，不改变原日志或在线算法。
%
% 输出：
%   metrics       - 字段固定的struct数组：arrival_time、sample_time、
%                   station_id、packet_sequence、track_count和algo_time_ms。
template = struct('arrival_time', NaN, 'sample_time', NaN, ...
    'station_id', 1, 'packet_sequence', 0, 'track_count', 0, ...
    'algo_time_ms', NaN);
metrics = repmat(template, 1, 0);
for index = 1:numel(raw)
    algo_time = numeric_field(raw(index), 'algo_time_ms', NaN);
    if ~isfinite(algo_time) || algo_time < 0, continue; end
    item = template;
    item.arrival_time = numeric_field(raw(index), 'arrival_time', NaN);
    if ~isfinite(item.arrival_time)
        item.arrival_time = numeric_field(raw(index), 'time', index);
    end
    item.sample_time = numeric_field(raw(index), 'sample_time', ...
        item.arrival_time);
    item.station_id = round(numeric_field(raw(index), 'station_id', 1));
    if item.station_id < 1, item.station_id = 1; end
    item.packet_sequence = round(numeric_field( ...
        raw(index), 'packet_sequence', index));
    item.track_count = round(numeric_field(raw(index), 'track_count', 0));
    item.algo_time_ms = algo_time;
    metrics(end + 1) = item; %#ok<AGROW>
end
if ~isempty(metrics)
    [~, order] = sortrows([[metrics.arrival_time]', ...
        [metrics.station_id]', [metrics.packet_sequence]'], [1, 2, 3]);
    metrics = metrics(order);
end
end

function value = numeric_field(item, field_name, fallback)
% NUMERIC_FIELD 安全读取有限数值标量字段。
%
% 输入为单条耗时日志、字段名和回退值；输出double标量。字段缺失、非数值、
% 非标量或非有限时返回fallback，不从其他文本字段推测。
value = fallback;
if isfield(item, field_name)
    candidate = item.(field_name);
    if isnumeric(candidate) && isscalar(candidate) && isfinite(candidate)
        value = double(candidate);
    end
end
end

