function settings = platform_fusion_analysis_settings(action, value)
%PLATFORM_FUSION_ANALYSIS_SETTINGS 读取或修改平台融合分析设置。
%   S = PLATFORM_FUSION_ANALYSIS_SETTINGS() 读取当前设置。
%   PLATFORM_FUSION_ANALYSIS_SETTINGS('set', S) 保存设置。
%   PLATFORM_FUSION_ANALYSIS_SETTINGS('reset') 恢复默认设置。

if nargin < 1 || isempty(action)
    action = 'get';
end
defaults = default_settings();
preferenceGroup = 'airspace_platform_fusion_analysis';

switch lower(char(string(action)))
    case 'get'
        settings = read_settings(preferenceGroup, defaults);
    case 'set'
        if nargin < 2 || ~isstruct(value)
            error('platform_fusion_analysis_settings:InvalidSettings', ...
                'The value for action set must be a struct.');
        end
        settings = validate_settings(merge_settings( ...
            read_settings(preferenceGroup, defaults), value));
        names = fieldnames(settings);
        for index = 1:numel(names)
            setpref(preferenceGroup, names{index}, settings.(names{index}));
        end
    case 'reset'
        if ispref(preferenceGroup)
            rmpref(preferenceGroup);
        end
        settings = defaults;
    otherwise
        error('platform_fusion_analysis_settings:UnknownAction', ...
            'Unknown action: %s.', char(string(action)));
end
end

function settings = default_settings()
moduleRoot = fileparts(mfilename('fullpath'));
settings = struct( ...
    'enabled', false, ...
    'showAfterRun', false, ...
    'showGui3dFigureAfterRun', false, ...
    'saveResult', false, ...
    'saveDiagnosticLog', false, ...
    'detailIntervalSecond', 1.0, ...
    'maxTuplePerTrack', 6, ...
    'resultFile', fullfile(moduleRoot, 'results', ...
        'platform_fusion_analysis_latest.mat'), ...
    'diagnosticLogFile', fullfile(moduleRoot, 'results', ...
        'platform_fusion_diagnostic_latest.log'));
end

function settings = read_settings(group, defaults)
settings = defaults;
names = fieldnames(defaults);
for index = 1:numel(names)
    name = names{index};
    if ispref(group, name)
        settings.(name) = getpref(group, name);
    end
end
settings = validate_settings(settings);
end

function settings = merge_settings(settings, override)
names = fieldnames(override);
for index = 1:numel(names)
    if isfield(settings, names{index})
        settings.(names{index}) = override.(names{index});
    end
end
end

function settings = validate_settings(settings)
settings.enabled = logical_scalar(settings.enabled, true);
settings.showAfterRun = logical_scalar(settings.showAfterRun, true);
settings.showGui3dFigureAfterRun = logical_scalar( ...
    settings.showGui3dFigureAfterRun, true);
settings.saveResult = logical_scalar(settings.saveResult, true);
settings.saveDiagnosticLog = logical_scalar( ...
    settings.saveDiagnosticLog, true);
settings.detailIntervalSecond = positive_scalar( ...
    settings.detailIntervalSecond, 1.0, true);
settings.maxTuplePerTrack = max(1, round(positive_scalar( ...
    settings.maxTuplePerTrack, 6, false)));
if ~(ischar(settings.resultFile) || ...
        (isstring(settings.resultFile) && isscalar(settings.resultFile)))
    settings.resultFile = default_settings().resultFile;
end
settings.resultFile = char(string(settings.resultFile));
if ~(ischar(settings.diagnosticLogFile) || ...
        (isstring(settings.diagnosticLogFile) && ...
        isscalar(settings.diagnosticLogFile)))
    settings.diagnosticLogFile = default_settings().diagnosticLogFile;
end
settings.diagnosticLogFile = char(string(settings.diagnosticLogFile));
end

function value = logical_scalar(value, defaultValue)
if ~(isnumeric(value) || islogical(value)) || ~isscalar(value) || ...
        ~isfinite(double(value))
    value = defaultValue;
end
value = logical(value);
end

function value = positive_scalar(value, defaultValue, allowZero)
valid = isnumeric(value) && isscalar(value) && isfinite(value);
if allowZero
    valid = valid && value >= 0;
else
    valid = valid && value > 0;
end
if ~valid
    value = defaultValue;
end
value = double(value);
end
