function fig = platform_fusion_analysis_settings_gui()
%PLATFORM_FUSION_ANALYSIS_SETTINGS_GUI 展示并修改平台分析偏好。
%   无输入；返回可交互设置窗口FIG。窗口读取MATLAB持久偏好，配置
%   平台关联数据采集、结果自动归档、诊断日志与显示选项；可重开最近
%   或任意历史MAT结果。取消文件选择不改变偏好，保存操作只更新用户
%   偏好，不修改仿真数据或在线融合状态。
settings = platform_fusion_analysis_settings();
fig = uifigure('Name', '平台级融合分析设置', ...
    'Position', [420, 140, 720, 520], 'Resize', 'off');
layout = uigridlayout(fig, [11, 2]);
layout.RowHeight = {42, 34, 34, 34, 34, 34, 38, 38, 36, 36, 42};
layout.ColumnWidth = {245, '1x'};
layout.Padding = [18 16 18 16];

titleLabel = uilabel(layout, 'Text', ...
    '这些设置仅控制 platform_fusion 的诊断、保存和独立结果窗口。', ...
    'FontWeight', 'bold');
titleLabel.Layout.Row = 1;
titleLabel.Layout.Column = [1 2];

enableBox = uicheckbox(layout, 'Text', '启用平台关联分析数据采集', ...
    'Value', settings.enabled);
enableBox.Layout.Row = 2;
enableBox.Layout.Column = [1 2];

showBox = uicheckbox(layout, 'Text', ...
    'GUI仿真最后一帧后自动显示分析GUI和雷达/TCAS 2×2 Figure', ...
    'Value', settings.showAfterRun);
showBox.Layout.Row = 3;
showBox.Layout.Column = [1 2];

showGui3dBox = uicheckbox(layout, ...
    'Text', 'GUI仿真最后一帧后自动显示同款3D Figure', ...
    'Value', settings.showGui3dFigureAfterRun);
showGui3dBox.Layout.Row = 4;
showGui3dBox.Layout.Column = [1 2];

saveBox = uicheckbox(layout, ...
    'Text', '每次仿真自动保存独立MAT结果及已显示的可重开FIG图窗', ...
    'Value', settings.saveResult);
saveBox.Layout.Row = 5;
saveBox.Layout.Column = [1 2];

saveLogBox = uicheckbox(layout, 'Text', ...
    '保存平台级诊断日志（错误关联、断批、位置误差）', ...
    'Value', settings.saveDiagnosticLog);
saveLogBox.Layout.Row = 6;
saveLogBox.Layout.Column = [1 2];

intervalLabel = uilabel(layout, 'Text', 'MDA详细元组采样间隔 (s)');
intervalLabel.Layout.Row = 7;
intervalLabel.Layout.Column = 1;
intervalField = uieditfield(layout, 'numeric', ...
    'Limits', [0 inf], 'Value', settings.detailIntervalSecond);
intervalField.Layout.Row = 7;
intervalField.Layout.Column = 2;

tupleLabel = uilabel(layout, 'Text', '每条航迹最多显示候选元组数');
tupleLabel.Layout.Row = 8;
tupleLabel.Layout.Column = 1;
tupleField = uieditfield(layout, 'numeric', ...
    'Limits', [1 100], 'RoundFractionalValues', 'on', ...
    'Value', settings.maxTuplePerTrack);
tupleField.Layout.Row = 8;
tupleField.Layout.Column = 2;

pathLabel = uilabel(layout, 'Text', ...
    ['结果文件名前缀：' settings.resultFile], ...
    'Tooltip', settings.resultFile);
pathLabel.Layout.Row = 9;
pathLabel.Layout.Column = [1 2];

logPathLabel = uilabel(layout, ...
    'Text', ['诊断日志：' settings.diagnosticLogFile], ...
    'Tooltip', settings.diagnosticLogFile);
logPathLabel.Layout.Row = 10;
logPathLabel.Layout.Column = [1 2];

buttonLayout = uigridlayout(layout, [1, 7]);
buttonLayout.Layout.Row = 11;
buttonLayout.Layout.Column = [1 2];
buttonLayout.ColumnWidth = {'1x', '1x', '1x', '1x', '1x', '1x', '1x'};
buttonLayout.Padding = [0 0 0 0];
uibutton(buttonLayout, 'Text', '保存设置', ...
    'ButtonPushedFcn', @save_settings);
uibutton(buttonLayout, 'Text', '恢复默认', ...
    'ButtonPushedFcn', @reset_settings);
uibutton(buttonLayout, 'Text', '打开最近结果', ...
    'ButtonPushedFcn', @open_latest_result);
uibutton(buttonLayout, 'Text', '选择历史结果', ...
    'ButtonPushedFcn', @open_saved_result);
uibutton(buttonLayout, 'Text', '打开3D Figure', ...
    'ButtonPushedFcn', @open_latest_3d_figure);
uibutton(buttonLayout, 'Text', '打开诊断日志', ...
    'ButtonPushedFcn', @open_latest_log);
uibutton(buttonLayout, 'Text', '关闭', ...
    'ButtonPushedFcn', @(~, ~) delete(fig));

    function save_settings(~, ~)
        updated = struct( ...
            'enabled', enableBox.Value, ...
            'showAfterRun', showBox.Value, ...
            'showGui3dFigureAfterRun', showGui3dBox.Value, ...
            'saveResult', saveBox.Value, ...
            'saveDiagnosticLog', saveLogBox.Value, ...
            'detailIntervalSecond', intervalField.Value, ...
            'maxTuplePerTrack', tupleField.Value, ...
            'resultFile', settings.resultFile, ...
            'diagnosticLogFile', settings.diagnosticLogFile);
        settings = platform_fusion_analysis_settings('set', updated);
        uialert(fig, '平台级融合分析设置已保存。', '设置完成', ...
            'Icon', 'success');
    end

    function reset_settings(~, ~)
        settings = platform_fusion_analysis_settings('reset');
        enableBox.Value = settings.enabled;
        showBox.Value = settings.showAfterRun;
        showGui3dBox.Value = settings.showGui3dFigureAfterRun;
        saveBox.Value = settings.saveResult;
        saveLogBox.Value = settings.saveDiagnosticLog;
        intervalField.Value = settings.detailIntervalSecond;
        tupleField.Value = settings.maxTuplePerTrack;
        pathLabel.Text = ['结果文件名前缀：' settings.resultFile];
        pathLabel.Tooltip = settings.resultFile;
        logPathLabel.Text = ['诊断日志：' settings.diagnosticLogFile];
        logPathLabel.Tooltip = settings.diagnosticLogFile;
    end

    function open_latest_result(~, ~)
        % 按钮事件回调：打开最近成功保存的MAT结果；指针缺失时回退到基础路径。
        % 无返回值；若文件不存在、缺少结果结构或读取失败，则通过界面提示。
        current = platform_fusion_analysis_settings();
        resultFile = current.resultFile;
        if isfield(current, 'lastResultFile') && ...
                isfile(current.lastResultFile)
            resultFile = current.lastResultFile;
        end
        if ~isfile(resultFile)
            uialert(fig, '尚未生成平台级融合分析结果。', ...
                '没有结果', 'Icon', 'warning');
            return;
        end
        data = load(resultFile, 'platform_fusion_analysis_result');
        if ~isfield(data, 'platform_fusion_analysis_result')
            uialert(fig, '结果文件中缺少平台分析结构体。', ...
                '结果无效', 'Icon', 'error');
            return;
        end
        show_platform_fusion_analysis_gui( ...
            data.platform_fusion_analysis_result);
    end

    function open_saved_result(~, ~)
        % 按钮事件回调：从runs目录选择一份归档MAT结果并打开分析GUI。
        % 无返回值；取消选择时直接返回，所选文件必须包含平台分析结构体。
        current = platform_fusion_analysis_settings();
        initialDirectory = fullfile(fileparts(current.resultFile), 'runs');
        if ~isfolder(initialDirectory)
            initialDirectory = fileparts(current.resultFile);
        end
        [fileName, fileDirectory] = uigetfile( ...
            {'*.mat', '平台级分析结果 (*.mat)'}, ...
            '选择要查看的平台级分析结果', initialDirectory);
        if isequal(fileName, 0) || isequal(fileDirectory, 0)
            return;
        end
        resultFile = fullfile(fileDirectory, fileName);
        data = load(resultFile, 'platform_fusion_analysis_result');
        if ~isfield(data, 'platform_fusion_analysis_result')
            uialert(fig, '所选文件中缺少平台分析结果结构体。', ...
                '结果无效', 'Icon', 'error');
            return;
        end
        show_platform_fusion_analysis_gui( ...
            data.platform_fusion_analysis_result);
    end

    function open_latest_3d_figure(~, ~)
        % 按钮事件回调：从最近保存的MAT结果重开平台级三维航迹图。
        % 无返回值；文件不存在或结构不完整时通过界面提示，不启动仿真。
        current = platform_fusion_analysis_settings();
        resultFile = current.resultFile;
        if isfield(current, 'lastResultFile') && ...
                isfile(current.lastResultFile)
            resultFile = current.lastResultFile;
        end
        if ~isfile(resultFile)
            uialert(fig, '尚未生成平台级融合分析结果。', ...
                '没有结果', 'Icon', 'warning');
            return;
        end
        data = load(resultFile, 'platform_fusion_analysis_result');
        if ~isfield(data, 'platform_fusion_analysis_result')
            uialert(fig, '结果文件中缺少平台分析结构体。', ...
                '结果无效', 'Icon', 'error');
            return;
        end
        show_platform_fusion_gui_3d_figure( ...
            data.platform_fusion_analysis_result);
    end

    function open_latest_log(~, ~)
        % 按钮事件回调：打开最近一次成功写出的诊断日志文件。
        % 无返回值；仅在日志文件存在时交由操作系统打开，否则提示用户。
        current = platform_fusion_analysis_settings();
        logFile = current.diagnosticLogFile;
        if isfield(current, 'lastDiagnosticLogFile') && ...
                isfile(current.lastDiagnosticLogFile)
            logFile = current.lastDiagnosticLogFile;
        end
        if ~isfile(logFile)
            uialert(fig, '尚未生成平台级融合诊断日志。', ...
                '没有日志', 'Icon', 'warning');
            return;
        end
        if ispc
            winopen(logFile);
        else
            open(logFile);
        end
    end
end
