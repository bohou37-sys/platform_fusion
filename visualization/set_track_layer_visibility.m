function set_track_layer_visibility(anim_data, layer_visibility)
%SET_TRACK_LAYER_VISIBILITY 设置动画图层显隐，不依赖GUI的UserData状态。
% layer_visibility: ownship/enemy/friendly/platform/system 五个逻辑字段。

    if isempty(anim_data) || ~isstruct(anim_data)
        return;
    end
    set_fields_visible(anim_data, ...
        {'h_own_line3d', 'h_own_head3d', 'h_own_line2d', 'h_own_head2d'}, ...
        field_value(layer_visibility, 'ownship', true));
    set_target_group_visible(anim_data, 1, field_value(layer_visibility, 'enemy', true), 1);
    set_target_group_visible(anim_data, 2, field_value(layer_visibility, 'friendly', true), 2);
    set_fields_visible(anim_data, ...
        {'h_platform_line3d', 'h_platform_head3d', 'h_platform_line2d', ...
         'h_platform_head2d', 'h_platform_legend3d', 'h_platform_legend2d'}, ...
        field_value(layer_visibility, 'platform', true));
    set_fields_visible(anim_data, ...
        {'h_fused_line3d', 'h_fused_head3d', 'h_fused_line2d', ...
         'h_fused_head2d', 'h_fused_legend3d', 'h_fused_legend2d'}, ...
        field_value(layer_visibility, 'system', true));
end

function set_target_group_visible(anim_data, affiliation, is_visible, legend_index)
    if ~isfield(anim_data, 'tgt_affiliations')
        return;
    end
    if affiliation == 1
        target_mask = anim_data.tgt_affiliations == 1;
    else
        % 20目标场景只有敌/我；随机场景中未知与民航随非敌方组切换。
        target_mask = anim_data.tgt_affiliations ~= 1;
    end
    target_fields = {'h_tgt_line3d', 'h_tgt_head3d', 'h_tgt_line2d', 'h_tgt_head2d'};
    for field_index = 1:numel(target_fields)
        field_name = target_fields{field_index};
        if ~isfield(anim_data, field_name)
            continue;
        end
        handles = anim_data.(field_name);
        for target_index = find(target_mask)
            if target_index <= numel(handles) && isgraphics(handles{target_index})
                set(handles{target_index}, 'Visible', visible_value(is_visible));
            end
        end
    end
    legend_fields = {'h_truth_legend3d', 'h_truth_legend2d'};
    for field_index = 1:numel(legend_fields)
        field_name = legend_fields{field_index};
        if isfield(anim_data, field_name) && ...
                numel(anim_data.(field_name)) >= legend_index && ...
                isgraphics(anim_data.(field_name)(legend_index))
            set(anim_data.(field_name)(legend_index), 'Visible', visible_value(is_visible));
        end
    end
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
