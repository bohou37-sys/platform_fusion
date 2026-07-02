function ok = in_sensor_coverage(az_deg, el_deg, params, ownship_state)
% IN_SENSOR_COVERAGE 判断目标是否落在传感器角度覆盖范围内
%
% 输入:
%   az_deg        - 方位角 (deg), 北向顺时针 [0,360)
%   el_deg        - 俯仰角 (deg)
%   params        - 传感器参数 (.az_mode / .az_halfwidth_deg / .scan_el_range)
%   ownship_state - (可选) 本机状态, 用于 front 模式的航向基准 (.attitude(3)=偏航角)
%
% 输出:
%   ok - 逻辑值, true 表示目标在覆盖范围内
%
% 说明:
%   .az_mode = 'omni'  全向覆盖 (仅按俯仰门限)
%   .az_mode = 'front' 前方扇区, 以本机航向(偏航角, 缺省正北)为中心, 半张角 az_halfwidth_deg

    ok = true;

    % ----- 俯仰覆盖 -----
    if isfield(params, 'scan_el_range') && numel(params.scan_el_range) == 2
        if el_deg < params.scan_el_range(1) || el_deg > params.scan_el_range(2)
            ok = false;
            return;
        end
    end

    % ----- 方位覆盖 -----
    az_mode = 'omni';
    if isfield(params, 'az_mode')
        az_mode = params.az_mode;
    end

    if strcmpi(az_mode, 'front')
        halfwidth = 90;
        if isfield(params, 'az_halfwidth_deg')
            halfwidth = params.az_halfwidth_deg;
        end
        % 本机航向 (boresight): 优先取偏航角, 缺省正北(0°)
        bore_deg = 0;
        if nargin >= 4 && ~isempty(ownship_state) && isfield(ownship_state, 'attitude') ...
                && numel(ownship_state.attitude) >= 3
            bore_deg = ownship_state.attitude(3) * 180 / pi;
        end
        dev = mod(az_deg - bore_deg + 180, 360) - 180;   % 归一化到 (-180,180]
        if abs(dev) > halfwidth
            ok = false;
            return;
        end
    end

end
