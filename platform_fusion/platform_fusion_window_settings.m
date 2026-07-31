function settings = platform_fusion_window_settings(action, value)
%PLATFORM_FUSION_WINDOW_SETTINGS 读取或修改局部航迹滑窗参数。
%   S = PLATFORM_FUSION_WINDOW_SETTINGS() 读取当前设置。
%   PLATFORM_FUSION_WINDOW_SETTINGS('set', S) 保存设置。
%   PLATFORM_FUSION_WINDOW_SETTINGS('reset') 恢复默认设置。

if nargin < 1 || isempty(action)
    action = 'get';
end
defaults = default_settings();
preferenceGroup = 'airspace_platform_fusion_window';

switch lower(char(string(action)))
    case 'get'
        settings = read_settings(preferenceGroup, defaults);
    case 'set'
        if nargin < 2 || ~isstruct(value)
            error('platform_fusion_window_settings:InvalidSettings', ...
                'The value for action set must be a struct.');
        end
        settings = validate_settings(merge_settings( ...
            read_settings(preferenceGroup, defaults), value), defaults);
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
        error('platform_fusion_window_settings:UnknownAction', ...
            'Unknown action: %s.', char(string(action)));
end
end

function settings = default_settings()
% 传感器顺序固定为 radar/eoir/esm/iff/tcas/adsb。
settings = struct( ...
    'enabled', true, ...
    'associationWindowSecondBySensor', 3 * ones(1, 6), ...
    'initiationPointCountBySensor', [5, 0, 0, 3, 3, 2], ...
    'maximumPointGapSecond', [0.5, 0.5, 3, 3, 3, 3], ...
    'bindingConfirmCount', 2, ...
    'bindingFailureLimit', 3);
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
settings = validate_settings(settings, defaults);
end

function settings = merge_settings(settings, override)
names = fieldnames(override);
for index = 1:numel(names)
    if isfield(settings, names{index})
        settings.(names{index}) = override.(names{index});
    end
end
end

function settings = validate_settings(settings, defaults)
settings.enabled = logical_scalar(settings.enabled, defaults.enabled);
settings.associationWindowSecondBySensor = positive_vector( ...
    settings.associationWindowSecondBySensor, ...
    defaults.associationWindowSecondBySensor);
settings.initiationPointCountBySensor = integer_vector( ...
    settings.initiationPointCountBySensor, ...
    defaults.initiationPointCountBySensor, 0, 100);
% 纯方位EOIR/ESM永远不能通过设置误开启六维航迹起始。
settings.initiationPointCountBySensor([2, 3]) = 0;
settings.maximumPointGapSecond = positive_vector( ...
    settings.maximumPointGapSecond, defaults.maximumPointGapSecond);
settings.bindingConfirmCount = integer_scalar( ...
    settings.bindingConfirmCount, defaults.bindingConfirmCount, 1, 20);
settings.bindingFailureLimit = integer_scalar( ...
    settings.bindingFailureLimit, defaults.bindingFailureLimit, 1, 20);
end

function value = logical_scalar(value, defaultValue)
if ~(isnumeric(value) || islogical(value)) || ~isscalar(value) || ...
        ~isfinite(double(value))
    value = defaultValue;
end
value = logical(value);
end

function value = integer_vector(value, defaultValue, minimum, maximum)
if ~isnumeric(value) || numel(value) ~= numel(defaultValue) || ...
        any(~isfinite(value(:)))
    value = defaultValue;
end
value = min(max(round(double(value(:)')), minimum), maximum);
end

function value = positive_vector(value, defaultValue)
if ~isnumeric(value) || numel(value) ~= numel(defaultValue) || ...
        any(~isfinite(value(:))) || any(value(:) <= 0)
    value = defaultValue;
end
value = double(value(:)');
end

function value = integer_scalar(value, defaultValue, minimum, maximum)
if ~isnumeric(value) || ~isscalar(value) || ~isfinite(value)
    value = defaultValue;
end
value = min(max(round(double(value)), minimum), maximum);
end
