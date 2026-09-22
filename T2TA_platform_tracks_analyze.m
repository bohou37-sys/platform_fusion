function fig = T2TA_platform_tracks_analyze(mat_file_path, options)
% T2TA_PLATFORM_TRACKS_ANALYZE 按平台航迹生存期展示真值切换与已确认数据链关系。
% 输入：可选微观日志MAT路径或结果目录，默认本项目results/t2tf_micro_log.mat；
% options.visible默认'on'，可设'off'用于验证。读取同目录空间快照，文件缺失
% 明确报错。输出独立图窗fig；时间秒，编号无单位，不运行融合或修改任何日志。
% 主/子条采用加粗实线和圆头起点；GR1～GR4复用蓝/橙/金黄/紫站级基础色。
% 每行独立按身份首次出现顺序分色，切回原身份恢复原色，重叠关系在行内错开。
% 错联子区间用浅红背景/斜纹标记，依据采样历史中的生效平台真值，未知不误标。
% 顶部选择当前页平台并按需打开独立三维窗口；原分析脚本保持独立。
% 三维窗口及其布局/交互函数均为本文件局部函数，根目录只保留本分析入口。
% 三维复用本次载入的日志，场景按平台缓存，关联详情仍仅占位。
root=fileparts(mfilename('fullpath'));
if isfolder(fullfile(root,'evaluation')), addpath(fullfile(root,'evaluation')); end
if nargin<1 || isempty(mat_file_path), mat_file_path=fullfile(root,'results','t2tf_micro_log.mat'); end
if nargin<2, options=struct(); end
visible='on'; if isfield(options,'visible'), visible=options.visible; end
if isfolder(mat_file_path), mat_file_path=fullfile(mat_file_path,'t2tf_micro_log.mat'); end
[model,source]=load_timeline(mat_file_path);
scene_cache=cell(numel(model.platforms),1); viewer_cache=gobjects(numel(model.platforms),1);
screen=get(groot,'ScreenSize'); width=min(1880,max(1200,screen(3)-80)); height=min(1050,max(720,screen(4)-120));
fig=uifigure('Name','体系级关联总览 · 平台航迹索引','Position',[30 40 width height], ...
    'Visible',visible,'Color',[0.96 0.97 0.99],'Tag','T2TAPlatformTimeline');
setappdata(fig,'T2TAPlatformTimelineModel',model);
outer=uigridlayout(fig,[5 1],'RowHeight',{40,32,'1x',32,48},'Padding',[10 8 10 8],'RowSpacing',6);
toolbar=uigridlayout(outer,[1 4],'ColumnWidth',{'1x',75,225,95},'Padding',[0 0 0 0]);
uilabel(toolbar,'Text',sprintf('平台航迹关联总览  ·  %d 条平台 / %d 条确认判决', ...
    numel(model.platforms),model.confirmed_count),'FontSize',17,'FontWeight','bold');
uilabel(toolbar,'Text','关联时间：','HorizontalAlignment','right');
clock_selector=uidropdown(toolbar,'Items',{'到达时间（判决发生时刻）','采样时间（与平台真值对齐）'}, ...
    'ItemsData',{'arrival','sample'},'Value','arrival','Tag','PTTimeBasis','ValueChangedFcn',@time_changed);
uibutton(toolbar,'Text','恢复全时段','Tag','PTReset','ButtonPushedFcn',@reset_limits);
selection_bar=uigridlayout(outer,[1 4],'ColumnWidth',{78,90,145,'1x'},'Padding',[0 0 0 0]);
uilabel(selection_bar,'Text','当前平台：','HorizontalAlignment','right');
platform_selector=uidropdown(selection_bar,'Items',{'暂无平台'},'Tag','PTPlatformSelector');
button_3d=uibutton(selection_bar,'Text','三维航迹展示','Tag','PT3DOpen','ButtonPushedFcn',@open_platform_3d);
uilabel(selection_bar,'Text','也可点击平台主条或其关联子条选择平台。','FontColor',[.4 .43 .48]);
setappdata(fig,'PT3DSceneBuildCount',0);
tabs=uitabgroup(outer,'Tag','PTPages','SelectionChangedFcn',@page_changed);
pages=max(1,ceil(numel(model.platforms)/3)); page_handles=gobjects(pages,1);
page_axes=gobjects(pages,1); page_basis=repmat({''},pages,1);
for page_index=1:pages
    index=(page_index-1)*3+1:min(page_index*3,numel(model.platforms));
    if isempty(index), name='暂无平台'; else, name=sprintf('P%g～P%g',model.platforms(index(1)).id,model.platforms(index(end)).id); end
    page_handles(page_index)=uitab(tabs,'Title',name,'UserData',page_index);
end
help_tab=uitab(tabs,'Title','展示说明');
help_grid=uigridlayout(help_tab,[1 1]);
uitextarea(help_grid,'Editable','off','FontSize',14,'Value',{ ...
    '平台主条采用7pt实线，雷达站子条采用4.5pt实线；新起点与中断后重连的起点为圆头，连续条内部的身份切换保留清晰边界。', ...
    '主条首个已知真值以蓝色开始；GR1～GR4的首个关联批号分别以蓝、橙、金黄、紫色开始，同站跨平台保持一致。', ...
    '每个平台主条独立按真值首次出现顺序分配颜色；切换真值才换色，切回原真值恢复原色。灰色表示真值未知，不占用基础色。', ...
    '每个平台的每个雷达站行独立按批号首次关联顺序分色；批号不变时不因数据链真值变化换色。断开后重连原批号也恢复原色。', ...
    '颜色仅帮助观察本行的身份切换，不是跨平台/跨站的全局身份编码，也不代表正确或错误。具体身份以T编号和批号文字为准。', ...
    '每个平台下每个雷达站只占一行；该站不同批号按时间排列。如有同时重叠关系，在同一站行内上下错开，保留事实。', ...
    '子条只显示日志中已确认且生效的关系，错误关系也可能被确认。没有确认关联的站不生成空行。', ...
    '红色斜纹背景表示确认错联：该次事件的数据链真值与生效平台历史真值不同。比较采样时刻的标签，任一方未知或缺采样时间时不标错联。', ...
    '错联背景在状态/平台真值切换处拆分；到达/采样口径只改变显示位置，不重新判错。悬停背景可查看双方真值、时间和错联判决数。孤立事件只作点标记。', ...
    '到达时间模式：子条表示确认判决到达时刻，子条真值仍来自报文采样时刻。存在时延时，不可把同一横坐标的主/子条标签直接比较。', ...
    '采样时间模式：子条移到报文采样时刻，便于与平台历史真值对齐；它并不表示算法当时已收到报文。平台主条在两种模式下均采用平台实际状态时间。', ...
    '主条真值依次取同刻平台快照标签、体系输出中经平台编号/时间/位置校验的非盲区平台副本、微观日志平台侧标签；不依赖是否已与数据链关联。', ...
    '高优先级记录显式未知时保留未知；缺少同刻证据或同优先级证据冲突时也标为未知，不借其他目标标签或前后时刻填补。', ...
    '空间快照采样限制了可确认的生存边界。主条在相邻完整快照之间保持状态；平台缺席或快照缺口时断开。仅微观日志出现的平台只显示观测点。', ...
    '关联条连接连续报文上的确认观测，端点取实际记录，不外推到仿真结束；未确认、换平台、真值变化或报文缺口拆段。单次观测显示竖线。', ...
    '悬停或点击状态段可查看完整身份、真值、时段、报文数和时间口径。短段文字自动隐藏，放大后重新显示，数据没有被合并或删掉。', ...
    '平台真值标签可能来自累计量测投票：标签切换不等于所有混入量测的精确发生时刻，也不能仅凭颜色判断错误根因。', ...
    '同目录日志没有共同运行ID时，无法自动保证来自同一次仿真。缺少采样时间的关联只在到达模式展示。', ...
    '每次切页默认选择该页第一条平台；下拉框或点击主/子条可改选，再点“三维航迹展示”。', ...
    '三维按P编号筛选已确认且生效关系，始终用采样/状态时刻的空间位置；到达时间选项不改变三维坐标。', ...
    '默认聚焦平台、实际关联及同站同真值对照，可逐站/批号开关、显示完整批号背景、真实航迹、真值分段和错联关系。', ...
    '三维场景按平台缓存；已打开窗口再次点击时直接唤回。下方平台关联详情继续占位。'});
hint=uilabel(outer,'Text','','FontSize',12,'FontColor',[0.3 0.36 0.43],'Tag','PTHint');
detail_panel=uipanel(outer,'Title','平台关联详情（占位）');
dg=uigridlayout(detail_panel,[1 1],'Padding',[8 0 8 0]);
uilabel(dg,'Text','此处预留后续平台关联详情，本版暂不启用。','FontColor',[0.5 0.53 0.58]);
tooltip=uilabel(fig,'Visible','off','BackgroundColor',[1 0.99 0.91], ...
    'FontColor',[0.12 0.15 0.2],'FontSize',12,'WordWrap','on','Position',[20 20 520 118], ...
    'Tag','PTTooltip','Text','');
fig.WindowButtonMotionFcn=@hover_segment;
label_timer=timer('ExecutionMode','singleShot','StartDelay',0.12,'TimerFcn',@settled_labels, ...
    'Name','T2TAPlatformLabelLayout');
setappdata(fig,'PTLabelTimer',label_timer);
fig.DeleteFcn=@release_resources;
fig.AutoResizeChildren='off';
fig.SizeChangedFcn=@(~,~)queue_labels();
update_platform_selection(); time_changed([],[]);

    function update_platform_selection()
        % UPDATE_PLATFORM_SELECTION 将下拉框限定为当前页，切页默认选第一条实际平台。
        % 无输入/返回，P编号无单位；说明页/空日志禁用按钮，不启动三维加载。
        page=find(page_handles==tabs.SelectedTab,1);
        if isempty(page), ids=[]; else
            index=(page-1)*3+1:min(page*3,numel(model.platforms)); ids=[model.platforms(index).id];
        end
        if isempty(ids)
            platform_selector.Items={'暂无平台'}; platform_selector.Value='暂无平台';
            platform_selector.Enable='off'; button_3d.Enable='off';
        else
            items=arrayfun(@(id)sprintf('P%g',id),ids,'UniformOutput',false);
            platform_selector.Items=items; platform_selector.Value=items{1};
            platform_selector.Enable='on'; button_3d.Enable='on';
        end
    end

    function select_segment(data,tip)
        % SELECT_SEGMENT 点击主条、关联条或错联背景时选中所属平台并保留完整提示。
        % 输入图元数据struct及文字，无返回；只在当前页已有编号内选择，悬停不改选。
        item=sprintf('P%g',data.platform_id);
        if any(strcmp(platform_selector.Items,item)), platform_selector.Value=item; end
        show_tip(tip);
    end

    function open_platform_3d(~,~)
        % OPEN_PLATFORM_3D 按所选P编号懒构建场景，复用已打开窗口与本次日志缓存。
        % 输入标准UI事件，无返回；缺坐标参考点提示且不影响二维。首次解析后缓存，
        % 不随时间口径重读/重建；调用本文件三维局部函数，子窗口独立保留平台身份与快照。
        if strcmp(button_3d.Enable,'off'), return; end
        id=sscanf(platform_selector.Value,'P%f'); scene_index=find([model.platforms.id]==id,1);
        if isempty(scene_index), return; end
        if isgraphics(viewer_cache(scene_index))
            if strcmp(visible,'on'), figure(viewer_cache(scene_index)); end
            setappdata(fig,'PTLast3DViewer',viewer_cache(scene_index)); return;
        end
        button_3d.Enable='off'; progress=[];
        if strcmp(visible,'on')
            progress=uiprogressdlg(fig,'Title',sprintf('平台 P%g 三维航迹',id), ...
                'Message','正在准备平台及关联航迹…','Indeterminate','on');
        end
        cleanup=onCleanup(@()finish_platform_3d_open(progress,button_3d,platform_selector));
        try
            if isempty(scene_cache{scene_index})
                scene_cache{scene_index}=build_t2ta_platform_3d_scene(model.platforms(scene_index),source.logs,source.spatial,source.meta);
                setappdata(fig,'PT3DSceneBuildCount',getappdata(fig,'PT3DSceneBuildCount')+1);
            end
            viewer_cache(scene_index)=show_platform_3d_viewer(scene_cache{scene_index},struct('visible',visible));
            setappdata(fig,'PTLast3DViewer',viewer_cache(scene_index));
        catch exception
            if strcmp(visible,'off'), rethrow(exception); end
            uialert(fig,exception.message,'三维航迹暂不可用');
        end
    end

    function time_changed(~,~)
        % TIME_CHANGED 切换关联横轴口径；主条仍保持平台状态时间，清空各页绘图缓存。
        % 输入标准UI事件但不使用；仅刷新当前页，后续页按需绘制，不重新读取日志。
        page_basis(:)={''}; tooltip.Visible='off';
        if strcmp(clock_selector.Value,'arrival')
            hint.Text='主条：平台状态时间；子条：判决到达时间（含时延）。对照真值请切换到“采样时间”。悬停可查看完整标注。';
        else
            hint.Text=sprintf('主条与子条按状态/采样时刻对齐；确认判决实际在报文到达后发生。缺采样时间的 %d 条记录不在此模式展示。',model.missing_sample_count);
        end
        render_current();
    end

    function page_changed(~,~)
        % PAGE_CHANGED 进入平台分页时按需绘图，说明页不创建图形对象。
        % 输入页选择事件，无外部输出，重置为当前页第一平台，不自动打开三维。
        tooltip.Visible='off'; update_platform_selection(); render_current();
    end

    function render_current()
        % RENDER_CURRENT 绘制当前最多三个平台，按平台/站分组生成共享时间坐标轴。
        % 无输入输出；各行按完整历史首次身份出现顺序配色，切换时间口径和缩放
        % 不重分配颜色。错联背景在原线条下按真值子区间绘制，缓存与时间口径
        % 绑定；空模型显示提示，不改原始日志，后续缩放只更新纹理几何。
        selected=tabs.SelectedTab;
        page=find(page_handles==selected,1); if isempty(page), return; end
        if strcmp(page_basis{page},clock_selector.Value), refresh_labels(page_axes(page)); queue_labels(); return; end
        if ~isgraphics(page_axes(page))
            grid=uigridlayout(selected,[1 1],'Padding',[8 4 14 4]);
            page_axes(page)=uiaxes(grid,'Tag',sprintf('PTAxes%d',page));
            listener=addlistener(page_axes(page),'XLim','PostSet',@(~,~)refresh_labels(page_axes(page)));
            setappdata(page_axes(page),'PTLimitListener',listener);
            listener=addlistener(page_axes(page),'Position','PostSet',@(~,~)refresh_labels(page_axes(page)));
            setappdata(page_axes(page),'PTPositionListener',listener);
            listener=addlistener(page_axes(page),'YLim','PostSet',@(~,~)refresh_labels(page_axes(page)));
            setappdata(page_axes(page),'PTYLimitListener',listener);
        end
        ax=page_axes(page); cla(ax,'reset'); ax.Tag=sprintf('PTAxes%d',page);
        setappdata(ax,'PTLabels',struct('handle',{},'start_time',{},'end_time',{},'height',{},'y',{},'line_width',{},'has_wrong',{},'text',{}));
        setappdata(ax,'PTWrongBands',struct('box',{},'hatch',{},'first',{},'last',{},'y',{},'height',{}));
        hold(ax,'on'); ax.YDir='reverse'; ax.Box='off'; ax.FontSize=12;
        ax.SortMethod='childorder';
        ax.TickLabelInterpreter='none'; ax.XGrid='on'; ax.YGrid='off';
        index=(page-1)*3+1:min(page*3,numel(model.platforms));
        if isempty(index)
            text(ax,0.5,0.5,'日志中没有可展示的平台航迹','HorizontalAlignment','center');
            ax.XLim=[0 1]; ax.YLim=[0 1]; ax.YTick=[];
        else
            row=1; ticks=[]; names={};
            for pi=index
                platform=model.platforms(pi); station_count=numel(platform.stations);
                patch(ax,[model.time_limits fliplr(model.time_limits)], ...
                    [row-0.48 row-0.48 row+station_count+0.48 row+station_count+0.48], ...
                    [0.975 0.978 0.982],'EdgeColor','none','HitTest','off','HandleVisibility','off');
                ticks(end+1)=row; names{end+1}=sprintf('P%g  生存 / 真值',platform.id); %#ok<AGROW>
                life_colors=local_identity_colors([platform.life.truth_id],[platform.life.start_time]);
                life_round=free_segment_starts([platform.life.start_time],[platform.life.end_time], ...
                    ones(1,numel(platform.life)));
                for li=1:numel(platform.life)
                    part=platform.life(li); label=truth_text(part.truth_id);
                    tip=sprintf('平台 P%g  |  %s\n状态时间：%.3f～%.3f s  |  观测数：%d\n%s\n颜色表示本平台内的真值切换；灰色为真值未知。', ...
                        platform.id,label,part.start_time,part.end_time,part.point_count,part.source);
                    draw_segment(ax,part.start_time,part.end_time,row,0.95, ...
                        life_colors(li,:),label,tip,struct('kind','life','platform_id',platform.id,'segment',part),life_round(li));
                end
                for si=1:station_count
                    station=platform.stations(si); row=row+1;
                    ticks(end+1)=row; names{end+1}=sprintf('    GR%g',station.id); %#ok<AGROW>
                    segments=station.segments;
                    batch_colors=local_identity_colors([segments.batch_id],[segments.arrival_start],station.id);
                    [start_times,end_times]=association_times(segments,clock_selector.Value);
                    [slots,slot_count]=overlap_slots(start_times,end_times);
                    relation_round=free_segment_starts(start_times,end_times,slots);
                    for ri=1:numel(segments)
                        if ~isfinite(start_times(ri)), continue; end
                        part=segments(ri); label=sprintf('批%g · %s',part.batch_id,truth_text(part.truth_id));
                        y=row-0.34+(slots(ri)-0.5)*0.68/slot_count;
                        h=0.68/slot_count;
                        tip=sprintf('P%g ← GR%g / 批号%g  |  数据链真值：%s\n到达时间：%.3f～%.3f s  |  采样时间：%.3f～%.3f s\n已确认判决：%d 条；颜色表示本行的关联批号切换。', ...
                            platform.id,station.id,part.batch_id,truth_text(part.truth_id), ...
                            part.arrival_start,part.arrival_end,part.sample_start,part.sample_end,part.count);
                        draw_wrong_backgrounds(ax,part,y,h,platform.id,station.id);
                        draw_segment(ax,start_times(ri),end_times(ri),y,h, ...
                            batch_colors(ri,:),label,tip, ...
                            struct('kind','association','platform_id',platform.id,'station_id',station.id,'segment',part),relation_round(ri));
                    end
                end
                row=row+1.5;
            end
            ax.YTick=ticks; ax.YTickLabel=names; ax.YLim=[0.35 row-0.75];
            ax.XLim=model.time_limits;
        end
        if strcmp(clock_selector.Value,'arrival')
            xlabel(ax,'仿真时间 (s) · 主条为平台状态时刻，关联条为报文到达时刻');
        else
            xlabel(ax,'仿真时间 (s) · 平台状态与数据链采样时刻');
        end
        title(ax,'平台主条：真值分段    /    雷达站子条：批号与真值    /    红色斜纹：错联','FontSize',13);
        hold(ax,'off'); page_basis{page}=clock_selector.Value;
        drawnow; refresh_labels(ax); queue_labels();
    end

    function draw_wrong_backgrounds(ax,segment,y,height,platform_id,station_id)
        % DRAW_WRONG_BACKGROUNDS 为确认错联子区间创建位于航迹线下面的背景图元。
        % 输入图轴、父关联段、行中心/可用行高和平台/站编号；时间由子区间给出，
        % 单位s。每个区间仅建一个面和一条合并斜线，空集/未知/缺当前口径端点跳过。
        % 输出写入图轴appdata，纹理由refresh_wrong_bands按像素尺寸更新；不改
        % 关联线端点、颜色或标签。零时长事件仍为点，不人为增加持续时间。
        parts=segment.truth_runs;
        for wi=1:numel(parts)
            part=parts(wi); if ~strcmp(part.outcome,'wrong'), continue; end
            [first,last]=association_times(part,clock_selector.Value);
            if ~isfinite(first) || ~isfinite(last), continue; end
            tip=sprintf('P%g ← GR%g / 批号%g  |  确认错联\n数据链 %s ≠ 平台 %s（关联采样历史真值）\n到达：%.3f～%.3f s  |  采样：%.3f～%.3f s\n错联判决：%d 条；孤立观测不代表持续区间。', ...
                platform_id,station_id,segment.batch_id,truth_text(segment.truth_id), ...
                truth_text(part.platform_truth_id),part.arrival_start,part.arrival_end, ...
                part.sample_start,part.sample_end,part.count);
            data=struct('kind','wrong_association','platform_id',platform_id, ...
                'station_id',station_id,'batch_id',segment.batch_id,'segment',part,'tip',tip);
            box=patch(ax,nan(1,4),nan(1,4),[1 0.92 0.91],'FaceAlpha',0.65, ...
                'EdgeColor',[0.85 0.47 0.44],'LineWidth',0.6,'Clipping','on', ...
                'Tag','PTWrongBand','UserData',data,'ButtonDownFcn',@(~,~)select_segment(data,tip));
            hatch=plot(ax,NaN,NaN,'-','Color',[0.82 0.20 0.18],'LineWidth',0.7, ...
                'Clipping','on','Tag','PTWrongHatch','UserData',data, ...
                'ButtonDownFcn',@(~,~)select_segment(data,tip));
            bands=getappdata(ax,'PTWrongBands');
            bands(end+1)=struct('box',box,'hatch',hatch,'first',first,'last',last,'y',y,'height',height); %#ok<AGROW>
            setappdata(ax,'PTWrongBands',bands);
        end
    end

    function draw_segment(ax,first,last,y,height,color,label,tip,data,round_start)
        % DRAW_SEGMENT 绘制加粗实线/孤立观测标记，在独立起点叠加等线宽圆头。
        % 输入时间秒、行位置、可用行高(无单位)、RGB颜色、文字及只读数据；
        % round_start为逻辑值，只有非连续内部边界才启用圆头。输出写入ax，
        % 主条7pt、子条4.5pt；圆头直径等于线宽，不生成突出的圆点或修改时间。
        % 文字位于对应段中部上方，错联段为背景留出文字间距；悬停和点击保留
        % 完整信息，孤立点不伪造时长，背景不改变航迹的站级/身份配色。
        data.tip=tip;
        has_wrong=strcmp(data.kind,'association') && any(strcmp({data.segment.truth_runs.outcome},'wrong'));
        line_width=4.5; if strcmp(data.kind,'life'), line_width=7; end
        if last>first
            h=plot(ax,[first last],[y y],'-','Color',color,'LineWidth',line_width, ...
                'Tag','PTSegment','UserData',data,'PickableParts','all');
            if round_start
                h.Marker='o'; h.MarkerIndices=1; h.MarkerSize=line_width;
                h.MarkerEdgeColor='none'; h.MarkerFaceColor=color;
            end
        else
            h=plot(ax,first,y,'|','Color',color,'MarkerSize',8,'LineWidth',1.5, ...
                'Tag','PTSegment','UserData',data,'PickableParts','all');
        end
        h.ButtonDownFcn=@(~,~)select_segment(data,tip);
        text_handle=text(ax,(first+last)/2,y-height*0.15,label,'HorizontalAlignment','center', ...
            'VerticalAlignment','bottom','FontSize',10,'FontWeight','normal','Color',[0.18 0.22 0.28], ...
            'Interpreter','none','Clipping','on','Visible','off','UserData',data, ...
            'Tag','PTSegmentLabel','ButtonDownFcn',@(~,~)select_segment(data,tip));
        labels=getappdata(ax,'PTLabels');
        labels(end+1)=struct('handle',text_handle,'start_time',first,'end_time',last, ...
            'height',height,'y',y,'line_width',line_width,'has_wrong',has_wrong,'text',label);
        setappdata(ax,'PTLabels',labels);
    end

    function hover_segment(~,~)
        % HOVER_SEGMENT 根据鼠标命中的状态条显示提示；不遍历日志、不创建新图元。
        % 无数据输入输出；离开条目隐藏，停在提示框自身时保持，避免闪烁。
        hit=hittest(fig);
        if isequal(hit,tooltip), return; end
        if isgraphics(hit) && isprop(hit,'UserData') && isstruct(hit.UserData) && isfield(hit.UserData,'tip')
            show_tip(hit.UserData.tip);
        else
            tooltip.Visible='off';
        end
    end

    function show_tip(value)
        % SHOW_TIP 在鼠标附近显示有边界约束的文字浮层，时间秒且不改变图轴范围。
        % 输入完整中文提示字符串；无返回。固定复用一个标签，不启用详情占位区。
        point=fig.CurrentPoint; bounds=fig.Position;
        tooltip.Text=value;
        tooltip.Position=[max(5,min(point(1)+12,bounds(3)-535)), ...
            max(5,min(point(2)+12,bounds(4)-125)),525,118];
        tooltip.Visible='on';
    end

    function reset_limits(~,~)
        % RESET_LIMITS 恢复当前平台页的完整时间范围(s)，说明页不作操作。
        % 标准按钮事件输入，无输出，不修改分页、平台身份或关联状态。
        page=find(page_handles==tabs.SelectedTab,1);
        if ~isempty(page) && isgraphics(page_axes(page)), page_axes(page).XLim=model.time_limits; end
    end

    function queue_labels()
        % QUEUE_LABELS 合并分页/尺寸变化后的文字刷新，等待UI异步排版完成。
        % 无输入输出；单次延迟0.12秒，空闲时停止，无周期轮询或日志重算。
        if ~isvalid(label_timer), return; end
        stop(label_timer); start(label_timer);
    end

    function settled_labels(~,~)
        % SETTLED_LABELS 排版稳定后更新当前页文字显隐及错联纹理的像素间距。
        % 标准timer事件输入，无输出；仅当前平台页有效，窗口关闭后安全退出。
        if ~isgraphics(fig), return; end
        page=find(page_handles==tabs.SelectedTab,1);
        if ~isempty(page) && isgraphics(page_axes(page))
            drawnow; refresh_labels(page_axes(page));
        end
    end

    function release_resources(~,~)
        % RELEASE_RESOURCES 窗口销毁时释放专属单次计时器，避免残留后台回调。
        % 标准图窗删除事件输入，无返回；不关闭用户其他图窗或计时器。
        if isvalid(label_timer), stop(label_timer); delete(label_timer); end
    end

end

function finish_platform_3d_open(progress,button,selector)
% FINISH_PLATFORM_3D_OPEN 无论成功或失败都关闭本次进度框并恢复选择按钮。
% 输入本次进度对象和UI句柄，无返回；已关闭窗口不再访问，不影响其他图窗。
% 采用普通局部函数，避免嵌套清理函数持有自身onCleanup导致循环引用。
if ~isempty(progress)&&isvalid(progress), close(progress); end
if isgraphics(button)&&isgraphics(selector), button.Enable=selector.Enable; end
end

function [model,source] = load_timeline(path)
% LOAD_TIMELINE 加载同目录微观判决与空间存在性快照，构建独立展示模型。
% 输入MAT绝对/相对路径；输出模型及只读原日志缓存source，缺meta为空。
% 缺必要文件/变量报中文错误；缓存复用已加载微观与空间数据，三维几何只在
% 点击按钮时按平台生成，不加载完整仿真、不保存文件。
if ~isfile(path), error('T2TA:MissingMicroLog','找不到微观日志：%s',path); end
raw=load(path,'t2tf_micro_logs','t2tf_micro_log_meta');
if ~isfield(raw,'t2tf_micro_logs'), error('T2TA:InvalidMicroLog','文件中没有t2tf_micro_logs。'); end
space_path=fullfile(fileparts(path),'t2tf_3d_spatial_log.mat');
if ~isfile(space_path), error('T2TA:MissingSpatialLog','平台生存期需要同目录空间快照：%s',space_path); end
spatial=load(space_path,'t2tf_3d_spatial_log');
if ~isfield(spatial,'t2tf_3d_spatial_log') || ~isfield(spatial.t2tf_3d_spatial_log,'snapshots')
    error('T2TA:InvalidSpatialLog','空间日志没有snapshots字段。');
end
meta=struct(); if isfield(raw,'t2tf_micro_log_meta'), meta=raw.t2tf_micro_log_meta; end
model=build_t2ta_platform_timeline(raw.t2tf_micro_logs,spatial.t2tf_3d_spatial_log.snapshots,meta);
source=struct('logs',raw.t2tf_micro_logs,'spatial',spatial.t2tf_3d_spatial_log,'meta',meta);
end

function [first,last] = association_times(segments,basis)
% ASSOCIATION_TIMES 选择关联段到达/采样端点(s)；缺该口径时间保留NaN供界面跳过。
% 输入关联段数组与arrival/sample字符串；输出同长列向量，不替换缺失端点。
if strcmp(basis,'sample')
    first=[segments.sample_start]'; last=[segments.sample_end]';
else
    first=[segments.arrival_start]'; last=[segments.arrival_end]';
end
end

function [slots,total] = overlap_slots(first,last)
% OVERLAP_SLOTS 对同站同时重叠关系分配行内小层，避免覆盖而不新增坐标轴/站行。
% 输入时间区间(s)；输出每段正整数层号和总层数，NaN区间不占层，空集返回1。
slots=ones(size(first)); ends=[];
[~,order]=sortrows([first last],[1 2]);
for k=order(:)'
    if ~isfinite(first(k)), continue; end
    available=find(ends<first(k)-1e-9,1);
    if isempty(available), available=numel(ends)+1; end
    slots(k)=available; ends(available)=last(k); %#ok<AGROW>
end
total=max(1,numel(ends));
end

function refresh_labels(ax)
% REFRESH_LABELS 按可见区间与行间距显示能容纳的线段标签，输入图轴，无返回。
% 同步更新错联背景几何；文字水平容纳且行间距至少18px才显示，放大后恢复。
% 文字在实际线宽/错联背景上方保持3px间隙，不改变原线端点、颜色或判决。
% 过密重叠行可悬停查看；时间s、字体/线宽pt、排版像素，空图轴安全返回。
if ~isgraphics(ax), return; end
refresh_wrong_bands(ax);
labels=getappdata(ax,'PTLabels'); if isempty(labels), return; end
width=max(1,ax.InnerPosition(3)); limits=ax.XLim; span=diff(limits);
for k=1:numel(labels)
    item=labels(k); if ~isgraphics(item.handle), continue; end
    left=max(limits(1),item.start_time); right=min(limits(2),item.end_time);
    pixel_width=max(0,right-left)/span*width;
    text_width=9*sum(1+(double(item.text)>255)*0.65)+10;
    pixel_height=item.height*ax.InnerPosition(4)/diff(ax.YLim);
    if pixel_width>=text_width && pixel_height>=18
        pos=item.handle.Position; pos(1)=(left+right)/2;
        offset_px=item.line_width*get(groot,'ScreenPixelsPerInch')/144+3;
        if item.has_wrong, offset_px=max(offset_px,wrong_band_height(ax,item.height)/2+3); end
        pos(2)=item.y-offset_px*diff(ax.YLim)/max(1,ax.InnerPosition(4));
        item.handle.Position=pos;
        item.handle.Visible='on';
    else
        item.handle.Visible='off';
    end
end
end

function refresh_wrong_bands(ax)
% REFRESH_WRONG_BANDS 按当前可见时间及像素比例更新错联背景和45度红色斜线。
% 输入二维图轴，无返回；每段只复用一面一线，NaN分隔多条斜线，间距14px、
% 高度最多18px。只生成可见部分纹理，缩放/平移/窗口变化不重读日志、不创建
% 新图元；真实区间边界始终保留。反向Y轴用于行排序，时间s、行坐标无单位。
% 自动坐标范围尚未稳定时不更新，避免几何变动触发自动缩放递归；缺对象跳过。
% 零时长错联以红色竖线表示，不扩展横向时间长度；未知区间不会进入此列表。
if ~strcmp(ax.XLimMode,'manual') || ~strcmp(ax.YLimMode,'manual'), return; end
bands=getappdata(ax,'PTWrongBands'); if isempty(bands), return; end
width=max(1,ax.InnerPosition(3)); height=max(1,ax.InnerPosition(4));
x_scale=diff(ax.XLim)/width; y_scale=diff(ax.YLim)/height;
if x_scale<=0 || y_scale<=0, return; end
spacing=14;
for k=1:numel(bands)
    item=bands(k); if ~isgraphics(item.box) || ~isgraphics(item.hatch), continue; end
    left=max(item.first,ax.XLim(1)); right=min(item.last,ax.XLim(2));
    if right<left
        item.box.Visible='off'; item.hatch.Visible='off'; continue;
    end
    item.box.Visible='on'; item.hatch.Visible='on';
    height_px=wrong_band_height(ax,item.height); half=height_px*y_scale/2;
    top=item.y-half; bottom=item.y+half;
    item.box.XData=[item.first item.last item.last item.first];
    item.box.YData=[top top bottom bottom];
    if item.first==item.last
        item.hatch.XData=[item.first item.first]; item.hatch.YData=[top bottom]; continue;
    end
    % 将斜线锚定在区间实际起点，同时仅计算可见范围，避免大倍率放大后图元膨胀。
    phase=mod((left-item.first)/x_scale,spacing);
    offsets=(-ceil(height_px/spacing)*spacing-phase):spacing:((right-left)/x_scale);
    base=left+offsets*x_scale;
    a=max(base,left); b=min(base+height_px*x_scale,right);
    valid=b>a; a=a(valid); b=b(valid); base=base(valid);
    ya=bottom-(a-base)/x_scale*y_scale; yb=bottom-(b-base)/x_scale*y_scale;
    item.hatch.XData=reshape([a;b;nan(size(a))],1,[]);
    item.hatch.YData=reshape([ya;yb;nan(size(a))],1,[]);
end
end

function value = wrong_band_height(ax,row_height)
% WRONG_BAND_HEIGHT 计算错联背景像素高度，输入图轴与可用行高(无单位)。
% 输出2～18px，通常18px，行内关系重叠/窗口缩小时限制为可用行高的60%；
% 与文字偏移共用同一计算，保证红框不遮住标签或占满邻行，无数据副作用。
available=row_height*max(1,ax.InnerPosition(4))/diff(ax.YLim);
value=max(2,min(18,0.60*available));
end

function value = truth_text(id)
% TRUTH_TEXT 将真值编号格式化为T标签，未知输出中文；无单位，无外部副作用。
if isfinite(id) && id>0, value=sprintf('T%g',id); else, value='真值未知'; end
end

function colors = local_identity_colors(ids,times,base_index)
% LOCAL_IDENTITY_COLORS 在一个平台主条或一个雷达站行内分配稳定的局部身份色。
% 输入：同长身份编号与首次观察时间(s)，base_index为基础色索引，默认1(蓝)。
% 输出N×3 RGB；采用与原展示相同的lines配色，站1～4分别为蓝/橙/金黄/紫。
% 身份按时间首次出现排序，新身份使用其他区分色，原身份复现时复用原色。
% 未知身份为灰色且不占用颜色序号；空输入输出0×3。使用完整行历史，不能
% 只传可见段，确保缩放/分页/时间口径切换不改色。颜色不是全局身份编码。
ids=ids(:); times=times(:); colors=repmat([0.64 0.67 0.71],numel(ids),1);
if nargin<3, base_index=1; end
valid=isfinite(ids) & ids>0;
ordered_times=times; ordered_times(~isfinite(ordered_times))=Inf;
[~,order]=sortrows([ordered_times ids],[1 2]);
identities=unique(ids(order(valid(order))),'stable');
palette=lines(7);
base_index=1+mod(base_index-1,size(palette,1));
palette=palette([base_index,setdiff(1:size(palette,1),base_index,'stable')],:);
for k=1:numel(identities)
    if k<=size(palette,1)
        color=palette(k,:);
    else
        color=hsv2rgb([mod(0.58+(k-8)*0.61803398875,1),0.65,0.78]);
    end
    colors(ids==identities(k),:)=repmat(color,sum(ids==identities(k)),1);
end
end

function free = free_segment_starts(first,last,slots)
% FREE_SEGMENT_STARTS 找出同一视觉行中没有连续前段的起点，供圆头装饰使用。
% 输入同长时间端点(s)与行内层号；输出同长逻辑列向量。内部颜色切换边界
% 不加圆头，避免遮盖相邻颜色；空/未知时间不生成圆头，孤立点另作观测标记。
first=first(:); last=last(:); slots=slots(:); free=false(size(first));
for k=1:numel(first)
    if ~isfinite(first(k)) || last(k)<=first(k), continue; end
    previous=slots==slots(k) & first<first(k)-1e-9 & abs(last-first(k))<=1e-9;
    free(k)=~any(previous);
end
end

function fig = show_platform_3d_viewer(scene,options)
% SHOW_PLATFORM_3D_VIEWER 展示单个平台、实际确认关联和独立的同真值对照航迹。
% 输入build_t2ta_platform_3d_scene生成的只读scene、可选options.visible(默认on)。
% 输出独立uifigure；ENU位置m、时间s。新窗口默认显示平台真值分段及全部相关
% 真实航迹；实际/对照数据链、错联、完整批号、载机和雷达背景按需开启。
% 每个连续真值段在首个有效位置标注T编号（未知则如实标注），重复真值再次
% 出现或缺测后重现均单独标注；沿用屏幕投影引线避让，颜色与对应平台段一致。
% 同站应关联对照为绿实线加菱形，仅用于离线对照，不计入确认记录。开关不
% 重建或重新关联；分段线、起点、引线与文字统一显隐，不改变原始点的位置。
% 本函数仅由平台总览的三维按钮调用；窗口独立于父图窗存活，按P编号组织。
% 空图层禁用对应开关；所有位置缺失时保留空轴与文字提示，不伪造航迹。
if nargin<2, options=struct(); end
visible='on'; if isfield(options,'visible'), visible=options.visible; end
screen=get(groot,'ScreenSize'); w=min(1840,max(1180,screen(3)-80)); h=min(1020,max(740,screen(4)-100));
fig=uifigure('Name',sprintf('平台 P%g 三维航迹展示',scene.platform_id), ...
    'Position',[50 40 w h],'Visible',visible,'Color','w','Tag','PT3DViewer');
setappdata(fig,'PT3DScene',scene);
layout=uigridlayout(fig,[1 2],'ColumnWidth',{'1x',420},'Padding',[8 8 8 8]);
ax=uiaxes(layout,'Tag','PT3DAxes'); hold(ax,'on'); grid(ax,'on'); view(ax,3);
ax.Projection='orthographic'; ax.PlotBoxAspectRatio=[1.25 1 0.85];
ax.TickLabelInterpreter='none'; ax.FontSize=12;
xlabel(ax,'东向 East (m)'); ylabel(ax,'北向 North (m)'); zlabel(ax,'高度 Up (m)');
title(ax,sprintf('平台 P%g：实际关联与应关联航迹对照',scene.platform_id));
panel=uipanel(layout,'Title','三维显示筛选','FontWeight','bold');
side=uigridlayout(panel,[3 1],'RowHeight',{36,'1x',76},'Padding',[4 4 4 4]);
buttons=uigridlayout(side,[1 2],'Padding',[0 0 0 0]);
uibutton(buttons,'Text','全局展示','Tag','PT3DGlobal','ButtonPushedFcn',@(~,~)set_view(true));
uibutton(buttons,'Text','聚焦所选航迹','Tag','PT3DFocus','ButtonPushedFcn',@(~,~)set_view(false));
station_ids=unique([scene.grounds.station_id]);
nrows=9+2*numel(station_ids)+2*numel(scene.grounds)+numel(scene.references)+numel(scene.truths)+numel(scene.wrong);
controls=uigridlayout(side,[nrows 4],'RowHeight',repmat({29},1,nrows), ...
    'ColumnWidth',{18,18,18,'1x'},'Scrollable','on','Padding',[5 5 5 5],'RowSpacing',2);
description=sprintf('P%g · %d 条确认判决 · %d 条错联判决\n绿色菱形实线：同站同真值对照，不表示已关联。\n红×为数据链端，红框为平台端；按采样时刻对齐。', ...
    scene.platform_id,scene.confirmed_count,scene.wrong_count);
if scene.missing_ground_count>0||scene.missing_endpoint_count>0
    description=sprintf('%s\n缺位置：数据链%d条、错联端点%d条，缺失处不连线。', ...
        description,scene.missing_ground_count,scene.missing_endpoint_count);
end
uilabel(side,'Text',description,'WordWrap','on','FontColor',[.35 .38 .43],'Tag','PT3DInfo');
row=0; palette=lines(7);
% 平台统一色加粗，分段模式严格使用二维主条的真值序列，不用地面标签代替。
platform_handles=draw_track(scene.platform,sprintf('P%g',scene.platform_id),[.08 .26 .43],'-',2.8,'PT3DPlatform','track',true);
segment_handles=gobjects(0,1);
ids=unique(scene.platform.truth(isfinite(scene.platform.truth)&scene.platform.truth>0),'stable');
for k=1:numel(ids)+1
    truth=NaN; color=[.64 .67 .71];
    if k<=numel(ids), truth=ids(k); color=identity_color(k); end
    part=scene.platform; mask=isequal_mask(part.truth,truth); part.enu(~mask,:)=NaN;
    if ~any(all(isfinite(part.enu),2)), continue; end
    hs=draw_track(part,sprintf('P%g → %s',scene.platform_id,truth_label(truth)),color,'-',2.8,'PT3DPlatformTruth','track',false);
    % 图线仍按真值合并绘制；标注按连续段分别创建，不能按真值去重。
    % 真值切换、显式断点及坏坐标均中断连续性；不在缺失坐标上伪造起点。
    valid=all(isfinite(part.enu),2);
    starts=find(valid & ([true;~valid(1:end-1)] | part.break_before(:)));
    for segment_start_index=starts(:)'
        annotations=plot_t2ta_3d_start_annotation(ax,part.enu(segment_start_index,:),truth_label(truth),color,'o', ...
            'PT3DPlatformTruthStart','PT3DPlatformTruthStartLabel');
        hs=[hs;annotations(:)]; %#ok<AGROW>
    end
    segment_handles=[segment_handles;hs]; %#ok<AGROW>
end
platform_root=box('显示平台航迹',0,true,'PT3DPlatformRoot',[.1 .1 .1]);
platform_box=box(sprintf('平台航迹 P%g',scene.platform_id),1,true,'PT3DPlatformToggle',[.08 .26 .43]);
segment_box=box('分段展示真值',2,true,'PT3DTruthMode',[.2 .3 .45]);
platform_root.ValueChangedFcn=@(~,~)platform_changed(true);
platform_box.ValueChangedFcn=@(~,~)platform_changed(false);
segment_box.ValueChangedFcn=@(~,~)platform_changed(false);
if isempty(platform_handles), platform_box.Enable='off'; platform_root.Enable='off'; segment_box.Enable='off'; end

ground_root=box(sprintf('显示雷达站航迹（实际%d / 对照%d）',numel(scene.grounds),numel(scene.references)),0,false,'PT3DGroundRoot',[.1 .1 .1]);
station_boxes=gobjects(numel(station_ids),1); ground_boxes=gobjects(numel(scene.grounds),1);
full_boxes=gobjects(numel(scene.grounds),1); ground_handles=cell(numel(scene.grounds),1); full_handles=ground_handles;
reference_boxes=gobjects(numel(scene.references),1); reference_handles=cell(numel(scene.references),1);
for si=1:numel(station_ids)
    sid=station_ids(si); members=find([scene.grounds.station_id]==sid);
    reference_members=find([scene.references.station_id]==sid);
    station_boxes(si)=box(sprintf('GR%g（实际%d / 对照%d）',sid,numel(members),numel(reference_members)),1,false,'PT3DStation',palette(1+mod(sid-1,7),:));
    station_boxes(si).UserData=sid; station_boxes(si).ValueChangedFcn=@(~,~)ground_changed('station',si);
    for gi=members
        g=scene.grounds(gi); label=sprintf('GR%g／批号%g',g.station_id,g.batch_id);
        full_handles{gi}=draw_track(g.full,[label ' 完整背景'],.62+.38*g.color,'-',1.1,'PT3DFullGround','track',true);
        set_visible(full_handles{gi},false);
        hs=gobjects(0,1);
        for k=1:numel(g.parts)
            part_handles=draw_track(g.parts(k),label,g.color,'-',2.0,'PT3DGround','track',k==1);
            hs=[hs;part_handles]; %#ok<AGROW>
        end
        ground_handles{gi}=hs;
        set_visible(hs,false);
        ground_boxes(gi)=box(sprintf('实际关联：批号%g',g.batch_id),2,false,'PT3DGroundToggle',g.color);
        ground_boxes(gi).Tooltip=[label '：与当前平台确认且实际生效的航迹段'];
        ground_boxes(gi).UserData=struct('station_id',g.station_id,'batch_id',g.batch_id);
        ground_boxes(gi).ValueChangedFcn=@(~,~)ground_changed('leaf',gi);
        full_boxes(gi)=box('显示该批号完整航迹（浅色背景）',3,false,'PT3DFullToggle',[.38 .43 .48]);
        full_boxes(gi).ValueChangedFcn=@(~,~)ground_changed('full',gi);
    end
    for ri=reference_members
        reference=scene.references(ri);
        label=sprintf('GR%g／批号%g 对照T%g',sid,reference.batch_id,reference.truth_id);
        reference_handles{ri}=draw_track(reference.track,label,reference.color,'-',2.3,'PT3DReference','track',true);
        set_visible(reference_handles{ri},false);
        reference_line=findobj(reference_handles{ri},'Tag','PT3DReference');
        if ~isempty(reference_line)
            reference_line.Marker='d'; reference_line.MarkerSize=5;
            valid_at=find(isfinite(reference_line.XData)&isfinite(reference_line.YData)&isfinite(reference_line.ZData));
            reference_line.MarkerIndices=valid_at(1:max(1,ceil(numel(valid_at)/16)):end);
        end
        reference_boxes(ri)=box(sprintf('应关联对照：批号%g · T%g',reference.batch_id,reference.truth_id),2,false,'PT3DReferenceToggle',reference.color);
        reference_boxes(ri).UserData=reference;
        reference_boxes(ri).Tooltip=sprintf('%s\n同站同报文、与平台采样历史真值相同；仅显示未被实际关联图层覆盖的记录。\n采样：%.3f～%.3fs；%d条原记录。仅作对照，不代表已通过门限或已建立关联。', ...
            label,min(reference.track.times),max(reference.track.times),numel(reference.record_indices));
        reference_boxes(ri).ValueChangedFcn=@(~,~)ground_changed('reference',ri);
        if isempty(reference_handles{ri}), reference_boxes(ri).Value=false; reference_boxes(ri).Enable='off'; end
    end
    state=scene.reference_status([scene.reference_status.station_id]==sid);
    note=reference_status_text(state);
    if ~isempty(note)
        row=row+1; message=uilabel(controls,'Text',note,'Tooltip',note,'FontColor',[.5 .32 .19],'Tag','PT3DReferenceStatus');
        message.Layout.Row=row; message.Layout.Column=[2 4]; message.UserData=state;
    end
end
ground_root.ValueChangedFcn=@(~,~)ground_changed('root',0);
if isempty(ground_boxes), ground_root.Value=false; ground_root.Enable='off'; end

truth_root=box(sprintf('显示相关真实航迹（%d条）',numel(scene.truths)),0,true,'PT3DTruthRoot',[.1 .1 .1]);
truth_boxes=gobjects(numel(scene.truths),1); truth_handles=cell(numel(scene.truths),1);
for k=1:numel(scene.truths)
    t=scene.truths(k); color=identity_color(k);
    truth_handles{k}=draw_track(t.track,sprintf('真值 T%g',t.id),color,'--',1.6,'PT3DTruth','track',true);
    truth_boxes(k)=box(sprintf('真实航迹 T%g',t.id),1,true,'PT3DTruthToggle',color);
    truth_boxes(k).ValueChangedFcn=@(~,~)simple_tree(false,'truth',k);
end
truth_root.ValueChangedFcn=@(~,~)simple_tree(true,'truth',0);
if isempty(truth_boxes), truth_root.Value=false; truth_root.Enable='off'; end

ownship_handles=draw_track(scene.ownship,'载机轨迹',[.4 .4 .4],'-',1.1,'PT3DOwnship','background',true);
set_visible(ownship_handles,false);
ownship_box=box('显示载机航迹',0,false,'PT3DOwnshipToggle',[.25 .25 .25]);
ownship_box.ValueChangedFcn=@(~,~)set_visible(ownship_handles,ownship_box.Value);
radar_handles=gobjects(0,1);
for k=1:numel(scene.radars)
    r=scene.radars(k); color=palette(1+mod(r.id-1,7),:);
    hradar=plot3(ax,r.enu(1),r.enu(2),r.enu(3),'^','MarkerSize',10,'MarkerFaceColor',color, ...
        'MarkerEdgeColor',[.25 .25 .25],'DisplayName',sprintf('GR%g 雷达站',r.id),'Tag','PT3DRadar');
    setappdata(hradar,'PT3DFitKind','background');
    radar_handles(end+1,1)=hradar; %#ok<AGROW>
end
set_visible(radar_handles,false);
radar_box=box('显示雷达站位置',0,false,'PT3DRadarToggle',[.25 .25 .25]);
radar_box.ValueChangedFcn=@(~,~)set_visible(radar_handles,radar_box.Value);
if isempty(ownship_handles), ownship_box.Enable='off'; end
if isempty(radar_handles), radar_box.Enable='off'; end

wrong_root=box(sprintf('显示错联关系（%d段）',numel(scene.wrong)),0,false,'PT3DWrongRoot',[.1 .1 .1]);
wrong_boxes=gobjects(numel(scene.wrong),1); wrong_handles=cell(numel(scene.wrong),1);
for k=1:numel(scene.wrong)
    item=scene.wrong(k); wrong_handles{k}=draw_wrong(item); set_visible(wrong_handles{k},false);
    label=sprintf('GR%g/批%g (%s) → P%g(%s) · %.1f～%.1fs', ...
        item.station_id,item.batch_id,truth_label(item.truth_id),scene.platform_id, ...
        truth_label(item.platform_truth_id),item.sample_start,item.sample_end);
    wrong_boxes(k)=box(label,1,false,'PT3DWrongToggle',[.75 .12 .12]);
    wrong_boxes(k).Tooltip=sprintf('%s\n采样：%.3f～%.3fs\n到达：%.3f～%.3fs\n%d 条确认错联判决', ...
        label,item.sample_start,item.sample_end,item.arrival_start,item.arrival_end,numel(item.record_indices));
    wrong_boxes(k).UserData=item;
    wrong_boxes(k).ValueChangedFcn=@(~,~)simple_tree(false,'wrong',k);
end
wrong_root.ValueChangedFcn=@(~,~)simple_tree(true,'wrong',0);
if isempty(wrong_boxes), wrong_root.Enable='off'; end
controls.RowHeight=repmat({29},1,row);
platform_changed(false);
hold(ax,'off');
setappdata(fig,'PT3DPlatformTruthIds',ids);
setappdata(fig,'PT3DGroundBoxes',ground_boxes);
setappdata(fig,'PT3DReferenceBoxes',reference_boxes);
setappdata(fig,'PT3DWrongBoxes',wrong_boxes);
install_t2ta_3d_label_layout(ax);
drawnow; set_view(false); request_t2ta_3d_label_layout(ax);

    function control = box(label,level,value,tag,color)
        % BOX 创建带层级缩进的筛选项，输入文字/层级0～3/值/Tag/RGB，无单位。
        % 输出checkbox，超长身份保留Tooltip；仅创建本窗口控件，不操作数据。
        row=row+1;
        control=uicheckbox(controls,'Text',label,'Value',value,'Tag',tag,'FontColor',color,'Tooltip',label);
        control.Layout.Row=row;
        if level==3, control.Layout.Column=4; else, control.Layout.Column=[level+1 4]; end
        if level==0, control.FontWeight='bold'; end
    end

    function handles = draw_track(track,label,color,style,width,tag,kind,annotate)
        % DRAW_TRACK 将带显式断点的ENU(m)轨迹绘为单条NaN分隔线和可选起点标注。
        % 输入track/身份/样式、取景类型和起点开关，输出句柄；坏点、缺包与真值
        % 切换保持断开，不跨区间拉直线；空轨迹返回空句柄。点标记保留孤立观测。
        handles=gobjects(0,1); if ~any(all(isfinite(track.enu),2)), return; end
        xyz=broken_points(track);
        line=plot3(ax,xyz(:,1),xyz(:,2),xyz(:,3),style,'Color',color,'LineWidth',width, ...
            'Marker','.','MarkerSize',5,'DisplayName',label,'Tag',tag,'UserData',track);
        setappdata(line,'PT3DFitKind',kind); handles=line;
        if annotate
            first=find(all(isfinite(track.enu),2),1);
            annotation_handles=plot_t2ta_3d_start_annotation(ax,track.enu(first,:),label,color,'o',[tag 'Start'],[tag 'StartLabel']);
            handles=[handles;annotation_handles(:)];
        end
    end

    function handles = draw_wrong(item)
        % DRAW_WRONG 绘制错联逐采样时刻的两端及连接线，单位ENU m/s。
        % 输入已核验场景段，输出三条合并图元；缺一端时只保留已知端，不补连线。
        % 原记录和双方采样位置保存在UserData；不把连续区间端点当作新增观测。
        a=item.ground_enu; b=item.platform_enu; both=all(isfinite(a),2)&all(isfinite(b),2);
        xyz=nan(3*sum(both),3); xyz(1:3:end,:)=a(both,:); xyz(2:3:end,:)=b(both,:);
        handles=gobjects(3,1);
        handles(1)=plot3(ax,xyz(:,1),xyz(:,2),xyz(:,3),'-','Color',[.92 .60 .60],'LineWidth',.8,'Tag','PT3DWrongConnector');
        handles(2)=plot3(ax,a(:,1),a(:,2),a(:,3),'rx','MarkerSize',5,'LineWidth',1.2,'Tag','PT3DWrongGround');
        handles(3)=plot3(ax,b(:,1),b(:,2),b(:,3),'rs','MarkerSize',5,'Tag','PT3DWrongPlatform');
        for hi=1:3
            handles(hi).UserData=item; handles(hi).HandleVisibility='off';
            setappdata(handles(hi),'PT3DFitKind','track');
        end
    end

    function platform_changed(from_root)
        % PLATFORM_CHANGED 同步平台父子选项，统一色和真值分段显示互斥。
        % 输入是否父项操作，无返回；保留分段偏好，隐藏平台同时隐藏起点文字。
        if from_root, platform_box.Value=platform_root.Value; else, platform_root.Value=platform_box.Value; end
        set_visible(platform_handles,platform_box.Value&&~segment_box.Value);
        set_visible(segment_handles,platform_box.Value&&segment_box.Value);
    end

    function ground_changed(level,index)
        % GROUND_CHANGED 同步总项/站/实际批号及应关联对照，完整轨迹由实际批号控制。
        % 输入操作层级与下标，无输出；父项批量设置叶项，叶项向上按any汇总。
        % 实际/对照叶项独立；取消实际批号不隐藏该站对照，保留完整背景偏好。
        % 无有效坐标的对照始终禁用；只改现有图元Visible，不重绘、不改变取景。
        switch level
            case 'root'
                for j=1:numel(ground_boxes), ground_boxes(j).Value=ground_root.Value; end
                for j=1:numel(reference_boxes), reference_boxes(j).Value=ground_root.Value&&strcmp(reference_boxes(j).Enable,'on'); end
            case 'station'
                members=find([scene.grounds.station_id]==station_ids(index));
                for j=members, ground_boxes(j).Value=station_boxes(index).Value; end
                refs=find([scene.references.station_id]==station_ids(index));
                for j=refs, reference_boxes(j).Value=station_boxes(index).Value&&strcmp(reference_boxes(j).Enable,'on'); end
        end
        for j=1:numel(ground_boxes)
            set_visible(ground_handles{j},ground_boxes(j).Value);
            set_visible(full_handles{j},ground_boxes(j).Value&&full_boxes(j).Value);
        end
        for j=1:numel(reference_boxes), set_visible(reference_handles{j},reference_boxes(j).Value); end
        for j=1:numel(station_ids)
            members=[scene.grounds.station_id]==station_ids(j);
            refs=[scene.references.station_id]==station_ids(j);
            station_boxes(j).Value=any(arrayfun(@(b)b.Value,[ground_boxes(members);reference_boxes(refs)]));
        end
        ground_root.Value=any(arrayfun(@(b)b.Value,[ground_boxes;reference_boxes]));
    end

    function simple_tree(from_root,kind,index)
        % SIMPLE_TREE 处理真实轨迹/错联段两层筛选，输入父操作标志、类型及叶序号。
        % 无输出；通过Visible批量控制当前图元，单项向上汇总，空集合安全。
        if strcmp(kind,'truth'), root_box=truth_root; children=truth_boxes; groups=truth_handles;
        else, root_box=wrong_root; children=wrong_boxes; groups=wrong_handles; end
        if from_root
            for j=1:numel(children), children(j).Value=root_box.Value; set_visible(groups{j},root_box.Value); end
        else
            set_visible(groups{index},children(index).Value);
            root_box.Value=any(arrayfun(@(b)b.Value,children));
        end
    end

    function set_view(global_view)
        % SET_VIEW 全局展示背景并按整体坐标取景，聚焦只依据当前可见航迹取景。
        % 输入逻辑标志，无输出；ENU m，保留旋转角，不以起点文字/引导线撑大范围。
        % 聚焦时隐藏载机/雷达背景；没有可见轨迹则保持当前视野并给状态提示。
        ownship_box.Value=global_view; radar_box.Value=global_view;
        set_visible(ownship_handles,global_view); set_visible(radar_handles,global_view);
        fit_lines=findall(ax,'Type','line'); points=zeros(0,3);
        for j=1:numel(fit_lines)
            line=fit_lines(j); kind=getappdata(line,'PT3DFitKind');
            if isempty(kind), continue; end
            if ~global_view && (~strcmp(kind,'track')||strcmp(line.Visible,'off')), continue; end
            if global_view && strcmp(kind,'track') && strcmp(line.Visible,'off'), continue; end
            xyz=[line.XData(:),line.YData(:),line.ZData(:)];
            points=[points;xyz(all(isfinite(xyz),2),:)]; %#ok<AGROW>
        end
        if isempty(points), title(ax,sprintf('平台 P%g：请勾选具有有效位置的航迹',scene.platform_id)); return; end
        title(ax,sprintf('平台 P%g：实际关联与应关联航迹对照',scene.platform_id));
        angle=ax.View; limits=zeros(3,2);
        for d=1:3
            lo=min(points(:,d)); hi=max(points(:,d)); span=max(hi-lo,50);
            limits(d,:)=[(lo+hi-span)/2-.12*span,(lo+hi+span)/2+.12*span];
        end
        ax.XLim=limits(1,:); ax.YLim=limits(2,:); ax.ZLim=limits(3,:);
        ax.CameraPositionMode='auto'; ax.CameraTargetMode='auto';
        ax.CameraUpVectorMode='auto'; ax.CameraViewAngleMode='auto'; view(ax,angle);
        request_t2ta_3d_label_layout(ax);
    end
end

function text = reference_status_text(status)
% REFERENCE_STATUS_TEXT 将同站对照缺失原因合并为一行，完整内容通过悬停查看。
% 输入该站诊断struct，输出中文字符；缺记录不推断雷达实际未探测，未知不补猜。
% 时间单位s、计数为原确认判决/位置点；正常无缺口时返回空串，不增加界面行。
parts={}; text=''; if isempty(status), return; end
if ~isempty(status.missing_times), parts{end+1}=sprintf('%d次同报文未记录同真值航迹',numel(status.missing_times)); end
if status.unknown_count>0, parts{end+1}=sprintf('%d次平台真值缺失',status.unknown_count); end
if status.missing_time_count>0, parts{end+1}=sprintf('%d次采样时间缺失',status.missing_time_count); end
if status.invalid_position_count>0, parts{end+1}=sprintf('%d个对照点位置无效',status.invalid_position_count); end
if ~isempty(parts), text=['对照提示：' strjoin(parts,'；')]; end
end

function points = broken_points(track)
% BROKEN_POINTS 在显式新段起点前插NaN，保留无效位置断线，不连接不同真值段。
% 输入times/ENU/断点同长track，输出N×3可绘制点(m)；空输入返回0×3。
points=nan(2*numel(track.times),3); cursor=0;
for k=1:numel(track.times)
    if track.break_before(k), cursor=cursor+1; end
    cursor=cursor+1; points(cursor,:)=track.enu(k,:);
end
points=points(1:cursor,:);
end

function set_visible(handles,value)
% SET_VISIBLE 批量设置仍有效图元的可见性；输入句柄数组/逻辑值，无输出。
% 空或已删除句柄忽略，不创建图元、不修改数据；监听负责合并标签排版。
handles=handles(isgraphics(handles)); state='off'; if value, state='on'; end
set(handles,'Visible',state);
end

function result = isequal_mask(values,id)
% ISEQUAL_MASK 对真值编号进行含NaN未知的逐项相等判断；无单位、不填补标签。
% 输入数值数组/标量，输出同形逻辑数组，空数组保持为空。
if isnan(id), result=isnan(values); else, result=values==id; end
end

function color = identity_color(index)
% IDENTITY_COLOR 按身份首次出现顺序返回稳定RGB，前7色与时间轴一致。
% 输入正整数序号，输出1×3 RGB；超出7个时采用固定黄金分割色相，不用随机数。
palette=lines(7);
if index<=7, color=palette(index,:); else, color=hsv2rgb([mod(.58+(index-8)*.61803398875,1),.65,.78]); end
end

function label = truth_label(id)
% TRUTH_LABEL 将有限正真值编号格式化为T文字，其他输出未知；无单位，无副作用。
if isfinite(id)&&id>0, label=sprintf('T%g',id); else, label='真值未知'; end
end

function handles = plot_t2ta_3d_start_annotation(ax, position_enu, ...
        label_text, color, marker, marker_tag, label_tag)
% PLOT_T2TA_3D_START_ANNOTATION 绘制三维航迹段起点符号及邻近身份文字。
%
% 输入：
%   ax           - T2TA三维诊断UIAxes；
%   position_enu - 1×3有限ENU起点坐标，单位m；
%   label_text   - 起点身份文字，例如“T51 起点”“P83 起点”或“载机起点”；
%   color        - 1×3 RGB颜色；
%   marker       - MATLAB单字符点型；
%   marker_tag   - 起点符号稳定Tag；
%   label_tag    - 起点文字稳定Tag。
%
% 输出：
%   handles      - 1×3图形句柄，依次为起点符号、文字引导线和文字。调用方可将
%                  三者同时加入对应复选框的可见性句柄集合。
%
% 显示规则：
%   起点符号始终留在真实三维坐标，绝不为了排版移动数据点；引导线和文字先在
%   起点处创建，待视口稳定后由layout_t2ta_3d_start_annotations按屏幕投影散开。
%   三者均不进入图例，UserData保存标签文本便于自动核验。雷达站航迹使用
%   GR站号／批号作为标签；复选框同步控制对应航迹和全部起点附属图元。
handles = gobjects(1, 0);
if ~isgraphics(ax) || ~isnumeric(position_enu) || ...
        numel(position_enu) ~= 3 || any(~isfinite(position_enu))
    return;
end
position_enu = double(reshape(position_enu, 1, 3));
leader_tag = strrep(label_tag, 'Label', 'Leader');
if strcmp(leader_tag, label_tag)
    leader_tag = [label_tag 'Leader'];
end
leader_handle = plot3(ax, [position_enu(1) position_enu(1)], ...
    [position_enu(2) position_enu(2)], [position_enu(3) position_enu(3)], ...
    ':', 'Color', color, 'LineWidth', 0.9, 'HandleVisibility', 'off', ...
    'HitTest', 'off', 'Tag', leader_tag, 'UserData', label_text);
marker_handle = plot3(ax, position_enu(1), position_enu(2), position_enu(3), ...
    marker, 'Color', color, 'MarkerFaceColor', 'w', ...
    'MarkerSize', 8, 'LineWidth', 1.8, 'HandleVisibility', 'off', ...
    'HitTest', 'off', 'Tag', marker_tag, 'UserData', label_text);
label_handle = text(ax, position_enu(1), position_enu(2), position_enu(3), ...
    label_text, 'Color', color, 'FontSize', 9, 'FontWeight', 'bold', ...
    'HorizontalAlignment', 'left', 'VerticalAlignment', 'middle', ...
    'Interpreter', 'none', 'Clipping', 'off', 'HitTest', 'off', ...
    'HandleVisibility', 'off', 'Tag', label_tag, 'UserData', label_text);
% 使用图元应用数据保存真实锚点和配套引导线，不改变既有UserData字符串口径。
% 这样自动测试仍可直接读取标签文字，排版函数也无需依赖图元创建顺序。
setappdata(label_handle, 'T2TA3DStartAnchorENU', position_enu);
setappdata(label_handle, 'T2TA3DStartLeaderHandle', leader_handle);
handles = [marker_handle leader_handle label_handle];
end

function install_t2ta_3d_label_layout(ax)
% INSTALL_T2TA_3D_LABEL_LAYOUT 安装视角/显隐监听与交互结束后的合并排版。
% 输入为已完成图元创建的三维UIAxes；无输出。计时器仅在变化后短暂运行，
% 连续旋转/缩放/勾选期间只标记时间，静止至少0.20 s后排布一次。关闭坐标轴
% 时清理计时器；监听保存在轴应用数据中，不使用全局变量，不修改原始航迹。
labels = findall(ax, 'Type', 'text');
labels = labels(arrayfun(@(h) isappdata(h, 'T2TA3DStartAnchorENU'), labels));
setappdata(ax, 'T2TA3DStartLabels', labels);
setappdata(ax, 'T2TA3DLabelLayoutBusy', false);
clock = timer('ExecutionMode', 'fixedSpacing', 'Period', 0.12, ...
    'StartDelay', 0.22, 'BusyMode', 'drop', 'Name', 'T2TA3DLabelLayout', ...
    'TimerFcn', @(src, ~) flush_t2ta_3d_label_layout(ax, src));
setappdata(ax, 'T2TA3DLabelTimer', clock);
% uigridlayout调整实际像素尺寸时不一定写入轴的Position属性，监听窗口尺寸
% 完成事件，覆盖最大化、恢复窗口及高DPI原生布局的异步更新。
fig = ancestor(ax, 'figure');
fig.AutoResizeChildren = 'off';
fig.SizeChangedFcn = @(~, ~) request_t2ta_3d_label_layout(ax);
listeners = {};
for property = {'View', 'Projection', 'CameraPosition', 'CameraTarget', 'CameraUpVector', ...
        'CameraViewAngle', 'XLim', 'YLim', 'ZLim', 'Position', ...
        'DataAspectRatio', 'PlotBoxAspectRatio'}
    listeners{end + 1} = addlistener(ax, property{1}, 'PostSet', ...
        @(~, ~) request_t2ta_3d_label_layout(ax)); %#ok<AGROW>
end
for index = 1:numel(labels)
    listeners{end + 1} = addlistener(labels(index), 'Visible', 'PostSet', ...
        @(~, ~) request_t2ta_3d_label_layout(ax)); %#ok<AGROW>
end
listeners{end + 1} = addlistener(ax, 'ObjectBeingDestroyed', ...
    @(~, ~) dispose_t2ta_3d_label_timer(clock));
setappdata(ax, 'T2TA3DLabelListeners', listeners);
end

function request_t2ta_3d_label_layout(ax)
% REQUEST_T2TA_3D_LABEL_LAYOUT 记录最后一次视图变化并唤醒空闲计时器。
% 输入UIAxes，无输出；已关闭、未安装或正在排布时忽略。高频回调不做投影、
% 聚类、绘图或drawnow，不反复停止/重启计时器，时间戳为tic句柄。
if ~isgraphics(ax) || ~isappdata(ax, 'T2TA3DLabelTimer') || ...
        getappdata(ax, 'T2TA3DLabelLayoutBusy'), return; end
setappdata(ax, 'T2TA3DLabelLastChange', tic);
clock = getappdata(ax, 'T2TA3DLabelTimer');
if isvalid(clock) && strcmp(clock.Running, 'off'), start(clock); end
end

function flush_t2ta_3d_label_layout(ax, clock)
% FLUSH_T2TA_3D_LABEL_LAYOUT 静止0.20 s后停止计时并完成一次标签排布。
% 输入轴和该窗口计时器，无输出；窗口已销毁则清理，连续交互则等待下次短周期。
if ~isgraphics(ax), dispose_t2ta_3d_label_timer(clock); return; end
if isappdata(ax, 'T2TA3DLabelLastChange') && ...
        toc(getappdata(ax, 'T2TA3DLabelLastChange')) < 0.20, return; end
stop(clock);
layout_t2ta_3d_start_annotations(ax);
end

function dispose_t2ta_3d_label_timer(clock)
% DISPOSE_T2TA_3D_LABEL_TIMER 停止并释放本窗口专属计时器，无效句柄安全跳过。
% 输入timer句柄，无输出；不影响其他窗口、用户计时器或MATLAB会话。
if isvalid(clock), stop(clock); delete(clock); end
end

function layout_t2ta_3d_start_annotations(ax)
% LAYOUT_T2TA_3D_START_ANNOTATIONS 按当前屏幕投影将可见起点文字作花瓣状散开。
% 输入为正交投影三维UIAxes；无输出。锚点ENU坐标单位m、避让距离单位像素。
% 只移动文字和引导线，起点符号及全部轨迹数据保持不变。隐藏项不占位置。
% 通过MATLAB文字单位转换标定三维到屏幕的仿射映射，兼容轴比例、缩放和旋转。
% 每个邻近簇使用四圈、每圈24个候选方向，按文字实际尺寸避让；有限搜索保证
% 开销有上限，空间不足时选择遮挡最少的位置，不承诺无限数量文字都无重叠。
% 结果确定且可复现；屏幕反投影附加少量深度错层，保持花瓣分布的空间层次。
if ~isgraphics(ax) || ~isappdata(ax, 'T2TA3DStartLabels'), return; end
if getappdata(ax, 'T2TA3DLabelLayoutBusy'), return; end
setappdata(ax, 'T2TA3DLabelLayoutBusy', true);
cleanup = onCleanup(@() release_t2ta_3d_label_layout(ax));
clock = getappdata(ax, 'T2TA3DLabelTimer');
if isvalid(clock) && strcmp(clock.Running, 'on'), stop(clock); end
started = tic;
% 原生UIAxes的自动相机与像素布局可能延后提交；先同步一次再标定，避免使用
% 改窗/取景之前的像素比例。重入保护使这一轮刷新不会再排队一次排版。
drawnow nocallbacks;
labels = getappdata(ax, 'T2TA3DStartLabels');
labels = labels(isgraphics(labels));
labels = labels(arrayfun(@(h) strcmp(h.Visible, 'on'), labels));
if isempty(labels)
    setappdata(ax, 'T2TA3DLabelLayoutStats', struct('count', 0, 'seconds', toc(started)));
    return;
end
% 字符排序使反复全局/聚焦、显隐重排不依赖findall逆序或随机数。
keys = arrayfun(@(h) string(h.Tag) + "|" + string(h.UserData), labels);
[~, order] = sort(keys); labels = labels(order);
n = numel(labels); anchors = zeros(n, 3); sizes = zeros(n, 2);
for index = 1:n
    anchors(index, :) = getappdata(labels(index), 'T2TA3DStartAnchorENU');
    label = labels(index);
    size_key = {label.String, label.FontName, label.FontSize, label.FontUnits, ...
        label.FontWeight, label.FontAngle, get(groot, 'ScreenPixelsPerInch')};
    cached = getappdata(label, 'T2TA3DTextSize');
    if ~isempty(cached) && isequal(cached.key, size_key)
        sizes(index, :) = cached.size;
    else
        % Extent读取会同步原生图形，字体/文字不变时复用尺寸，避免每次旋转
        % 为每条标签触发一次界面同步；改变字体、文字或DPI后自动重新测量。
        label.Units = 'pixels'; bounds = label.Extent; label.Units = 'data';
        sizes(index, :) = max(bounds(3:4), [20 12]) + [10 6];
        setappdata(label, 'T2TA3DTextSize', struct('key', {size_key}, ...
            'size', sizes(index, :)));
    end
end
[origin, span, pixel_origin, projection, viewport] = t2ta_3d_screen_projection(ax);
if any(~isfinite(projection), 'all') || rank(projection) < 2, return; end
pixels = ((anchors - origin) ./ span) * projection + pixel_origin;
% 聚焦后落在视口外的载机等背景起点不拉入图内；复位其文字并交给轴裁切。
inside = all(pixels >= 0 & pixels <= viewport, 2);
for index = 1:n
    labels(index).Clipping = 'off';
    if inside(index), continue; end
    labels(index).Clipping = 'on';
    if isappdata(labels(index), 'T2TA3DLabelScreenBox')
        rmappdata(labels(index), 'T2TA3DLabelScreenBox');
    end
    labels(index).Position = anchors(index, :);
    leader = getappdata(labels(index), 'T2TA3DStartLeaderHandle');
    if isgraphics(leader)
        leader.XData = repmat(anchors(index, 1), 1, 2);
        leader.YData = repmat(anchors(index, 2), 1, 2);
        leader.ZData = repmat(anchors(index, 3), 1, 2);
    end
end
labels = labels(inside); anchors = anchors(inside, :);
sizes = sizes(inside, :); pixels = pixels(inside, :); n = numel(labels);
inverse = pinv(projection);
depth_axis = cross(projection(:, 1), projection(:, 2))';
depth_axis = depth_axis / max(norm(depth_axis), eps);
% 只按当前可见起点在屏幕中的邻近程度组簇，转动视角后重新计算。
unassigned = true(n, 1); placed = zeros(0, 4);
for seed = 1:n
    if ~unassigned(seed), continue; end
    members = seed; unassigned(seed) = false; frontier = seed;
    while ~isempty(frontier)
        remaining = find(unassigned); next = [];
        for candidate = remaining'
            if any(sum((pixels(frontier, :) - pixels(candidate, :)).^2, 2) < 90^2)
                next(end + 1) = candidate; %#ok<AGROW>
                unassigned(candidate) = false;
            end
        end
        members = [members next]; frontier = next; %#ok<AGROW>
    end
    centre = mean(pixels(members, :), 1);
    for member = 1:numel(members)
        index = members(member); size_px = sizes(index, :);
        preferred = pi/2 - 2*pi*(member - 1)/numel(members);
        [position_px, box] = choose_t2ta_petal_position(centre, size_px, ...
            preferred, numel(members), placed, viewport);
        placed(end + 1, :) = box; %#ok<AGROW>
        depth = 0.025 * (mod(member - 1, 3) - 1) * depth_axis;
        data_position = origin + ((position_px - pixel_origin) * inverse + depth) .* span;
        labels(index).Position = data_position;
        labels(index).HorizontalAlignment = 'center';
        labels(index).VerticalAlignment = 'middle';
        setappdata(labels(index), 'T2TA3DLabelScreenBox', box);
        leader = getappdata(labels(index), 'T2TA3DStartLeaderHandle');
        if isgraphics(leader)
            % 引导线止于文字框边缘，避免穿过长标签。
            endpoint = min(max(pixels(index, :), box(1:2)), box(1:2) + box(3:4));
            endpoint_data = origin + ((endpoint - pixel_origin) * inverse + depth) .* span;
            leader.XData = [anchors(index, 1) endpoint_data(1)];
            leader.YData = [anchors(index, 2) endpoint_data(2)];
            leader.ZData = [anchors(index, 3) endpoint_data(3)];
        end
    end
end
setappdata(ax, 'T2TA3DLabelLayoutStats', struct('count', n, 'seconds', toc(started), ...
    'viewport', viewport, 'projection', projection));
end

function release_t2ta_3d_label_layout(ax)
% RELEASE_T2TA_3D_LABEL_LAYOUT 排布退出时释放重入保护，异常路径也会调用。
% 输入坐标轴，无输出；已销毁时不访问属性，不引发第二个异常。
if isgraphics(ax), setappdata(ax, 'T2TA3DLabelLayoutBusy', false); end
end

function [origin, span, base, projection, viewport] = t2ta_3d_screen_projection(ax)
% T2TA_3D_SCREEN_PROJECTION 利用原生text单位转换标定正交视图的屏幕仿射映射。
% 输入UIAxes；输出origin/span为数据中心与三轴跨度(m)，base为中心像素，
% projection为归一化数据到像素的3×2矩阵，viewport为轴内容区宽高(px)。
% 复用一个隐藏探针，四次取值不调用drawnow；它不参与图例、取景或起点集合。
origin = [mean(ax.XLim) mean(ax.YLim) mean(ax.ZLim)];
span = max([diff(ax.XLim) diff(ax.YLim) diff(ax.ZLim)], 1);
position = getpixelposition(ax); viewport = max(position(3:4), [100 100]);
probe = getappdata(ax, 'T2TA3DProjectionProbe');
if isempty(probe) || ~isgraphics(probe)
    probe = text(ax, origin(1), origin(2), origin(3), '', 'Visible', 'off', ...
        'HandleVisibility', 'off', 'HitTest', 'off', 'Tag', 'T2TA3DProjectionProbe');
    setappdata(ax, 'T2TA3DProjectionProbe', probe);
end
points = zeros(4, 2);
for index = 1:4
    coordinate = origin;
    if index > 1, coordinate(index - 1) = coordinate(index - 1) + span(index - 1); end
    probe.Units = 'data'; probe.Position = coordinate; probe.Units = 'pixels';
    points(index, :) = probe.Position(1:2);
end
probe.Units = 'data'; probe.Position = origin;
base = points(1, :); projection = points(2:4, :) - base;
end

function [centre, box] = choose_t2ta_petal_position(cluster, size_px, ...
        preferred, count, placed, viewport)
% CHOOSE_T2TA_PETAL_POSITION 在四圈花瓣候选中选择遮挡少且靠近预定方向的文字框。
% 输入簇中心、文字宽高、已放置矩形及视口均为px，preferred为rad，count为标签数。
% 输出文字中心和[x y width height]。有限96个候选，对已放置框计算重叠面积；
% 先避免重叠/越界，再优先内圈和预定方向。空间不足时返回代价最小的候选。
best = Inf; centre = cluster; box = [cluster - size_px/2 size_px];
for ring = 0:3
    for slot = 0:23
        angle = preferred + 2*pi*slot/24;
        radius = [55 38] + [24 15]*ceil(count/8) + [48 32]*ring + size_px/2;
        point = cluster + [cos(angle) sin(angle)].*radius;
        low = size_px/2 + 10; high = max(low, viewport - low);
        point = min(max(point, low), high);
        rectangle = [point - size_px/2 size_px];
        overlap = 0;
        if ~isempty(placed)
            intersection = max(0, min(placed(:,1:2) + placed(:,3:4), ...
                rectangle(1:2) + size_px + 4) - max(placed(:,1:2), rectangle(1:2) - 4));
            overlap = sum(prod(intersection, 2));
        end
        turn = min(slot, 24-slot);
        score = overlap*1000 + ring*80 + turn*6 + norm(point-cluster)*0.02;
        if score < best, best = score; centre = point; box = rectangle; end
    end
end
end

