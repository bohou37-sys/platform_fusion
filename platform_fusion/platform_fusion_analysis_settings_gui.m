function fig = platform_fusion_analysis_settings_gui()
%PLATFORM_FUSION_ANALYSIS_SETTINGS_GUI 平台融合分析开关与采样设置。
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

saveBox = uicheckbox(layout, 'Text', '保存最近一次平台分析MAT结果', ...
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

pathLabel = uilabel(layout, 'Text', ['结果文件：' settings.resultFile], ...
    'Tooltip', settings.resultFile);
pathLabel.Layout.Row = 9;
pathLabel.Layout.Column = [1 2];

logPathLabel = uilabel(layout, ...
    'Text', ['诊断日志：' settings.diagnosticLogFile], ...
    'Tooltip', settings.diagnosticLogFile);
logPathLabel.Layout.Row = 10;
logPathLabel.Layout.Column = [1 2];

buttonLayout = uigridlayout(layout, [1, 6]);
buttonLayout.Layout.Row = 11;
buttonLayout.Layout.Column = [1 2];
buttonLayout.ColumnWidth = {'1x', '1x', '1x', '1x', '1x', '1x'};
buttonLayout.Padding = [0 0 0 0];
uibutton(buttonLayout, 'Text', '保存设置', ...
    'ButtonPushedFcn', @save_settings);
uibutton(buttonLayout, 'Text', '恢复默认', ...
    'ButtonPushedFcn', @reset_settings);
uibutton(buttonLayout, 'Text', '打开最近结果', ...
    'ButtonPushedFcn', @open_latest_result);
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
        pathLabel.Text = ['结果文件：' settings.resultFile];
        pathLabel.Tooltip = settings.resultFile;
        logPathLabel.Text = ['诊断日志：' settings.diagnosticLogFile];
        logPathLabel.Tooltip = settings.diagnosticLogFile;
    end

    function open_latest_result(~, ~)
        current = platform_fusion_analysis_settings();
        if ~isfile(current.resultFile)
            uialert(fig, '尚未生成平台级融合分析结果。', ...
                '没有结果', 'Icon', 'warning');
            return;
        end
        data = load(current.resultFile, 'platform_fusion_analysis_result');
        if ~isfield(data, 'platform_fusion_analysis_result')
            uialert(fig, '结果文件中缺少平台分析结构体。', ...
                '结果无效', 'Icon', 'error');
            return;
        end
        show_platform_fusion_analysis_gui( ...
            data.platform_fusion_analysis_result);
    end

    function open_latest_3d_figure(~, ~)
        current = platform_fusion_analysis_settings();
        if ~isfile(current.resultFile)
            uialert(fig, '尚未生成平台级融合分析结果。', ...
                '没有结果', 'Icon', 'warning');
            return;
        end
        data = load(current.resultFile, 'platform_fusion_analysis_result');
        if ~isfield(data, 'platform_fusion_analysis_result')
            uialert(fig, '结果文件中缺少平台分析结构体。', ...
                '结果无效', 'Icon', 'error');
            return;
        end
        show_platform_fusion_gui_3d_figure( ...
            data.platform_fusion_analysis_result);
    end

    function open_latest_log(~, ~)
        current = platform_fusion_analysis_settings();
        if ~isfile(current.diagnosticLogFile)
            uialert(fig, '尚未生成平台级融合诊断日志。', ...
                '没有日志', 'Icon', 'warning');
            return;
        end
        if ispc
            winopen(current.diagnosticLogFile);
        else
            open(current.diagnosticLogFile);
        end
    end
end
