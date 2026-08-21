function set_track_layer_visibility(anim_data, layer_visibility)
%SET_TRACK_LAYER_VISIBILITY 设置融合航迹图层显隐，不依赖GUI的UserData状态。
% 真值目标与本机的动态轨迹不属于显示图层，始终不绘制。
% layer_visibility: platform/system 两个逻辑字段。

    if isempty(anim_data) || ~isstruct(anim_data)
        return;
    end
    set_fields_visible(anim_data, ...
        {'h_platform_line3d', 'h_platform_head3d', 'h_platform_line2d', ...
         'h_platform_head2d', 'h_platform_legend3d', 'h_platform_legend2d'}, ...
        field_value(layer_visibility, 'platform', true));
    set_fields_visible(anim_data, ...
        {'h_fused_line3d', 'h_fused_head3d', 'h_fused_line2d', ...
         'h_fused_head2d', 'h_fused_legend3d', 'h_fused_legend2d'}, ...
        field_value(layer_visibility, 'system', true));
end

function set_fields_visible(anim_data, fields, is_visible)
    for field_index = 1:numel(fields)
        field_name = fields{field_index};
        if ~isfield(anim_data, field_name)
            continue;
        end
        handles = anim_data.(field_name);
        if iscell(handles)
            handles = [handles{:}];
        end
        for handle_index = 1:numel(handles)
            if isgraphics(handles(handle_index))
                set(handles(handle_index), 'Visible', visible_value(is_visible));
            end
        end
    end
end

function value = field_value(s, field_name, default_value)
    value = default_value;
    if isstruct(s) && isfield(s, field_name) && ~isempty(s.(field_name))
        value = logical(s.(field_name));
    end
end

function value = visible_value(is_visible)
    value = 'off';
    if is_visible
        value = 'on';
    end
end
