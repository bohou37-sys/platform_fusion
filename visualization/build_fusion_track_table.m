function [rows, columns] = build_fusion_track_table(tracks, identity, threat, ownship_state)
% BUILD_FUSION_TRACK_TABLE 构造当前帧体系融合航迹的只读、威胁度降序列表。
% 输入：tracks为体系输出struct数组，identity和threat为同帧识别/威胁输出；
% ownship_state含pos_ecef(m)、pos_lla(deg,deg,m)，允许字段缺失。
% 输出：rows为可直接写入uitable的cell矩阵，columns为中文列名cell数组。
% 单位：斜距km、方位/俯仰/航向deg、WGS-84海拔m、速度m/s、时刻s；
% 威胁度直接使用模块发布的无量纲score，不重新计算、归一化或回写算法。
% 默认/异常：缺失或非有限数值显示--；缺失威胁排最后，同分按航迹ID升序；
% deleted航迹不发布，空输入返回带完整列结构的空表。输入应来自同一帧。
% 识别对应：正式接口每条体系航迹按原顺序生成一条识别结果，等长时按顺序
% 配对（识别id目前可能使用另一批号域）；非等长仅接受唯一id精确匹配。
% 阶段边界：只读取发布状态，不读取真值或识别/威胁中间量，不保存历史副本。

    columns = {'序号', '航迹批号', '威胁度', '威胁等级', '识别类型', '敌我', ...
        '斜距(km)', '方位(°)', '俯仰(°)', '高度(m)', '速度(m/s)', ...
        '航向(°)', '识别置信度', '时刻(s)', '航迹状态', '来源'};
    rows = cell(numel(tracks), numel(columns));
    scores = -inf(numel(tracks), 1);
    ids = inf(numel(tracks), 1);
    keep = false(numel(tracks), 1);
    catalog = target_type_catalog();
    own_pos = vector_field(ownship_state, 'pos_ecef');
    own_lla = vector_field(ownship_state, 'pos_lla');

    for index = 1:numel(tracks)
        track = tracks(index);
        if strcmpi(text_field(track, 'status', ''), 'deleted')
            continue;
        end
        keep(index) = true;
        track_id = number_field(track, 'id');
        ids(index) = track_id;
        rec = matching_identity(identity, tracks, index);
        thr = matching_id(threat, track_id);
        score = number_field(thr, 'score');
        if isfinite(score)
            scores(index) = score;
        end
        type_name = text_field(rec, 'label', '');
        if isempty(type_name)
            code = number_field(track, 'type_code');
            if isstruct(rec) && isfield(rec, 'recognition_v2')
                code = number_field(rec.recognition_v2, 'type');
            end
            type_name = '未知';
            type_index = find([catalog.code] == code, 1);
            if ~isempty(type_index)
                type_name = catalog(type_index).name_cn;
            end
        end
        affil = number_field(rec, 'affil');
        if ~isfinite(affil)
            affil = number_field(track, 'affiliation');
        end
        affil_names = {'未知', '敌方', '我方', '友方'};
        affil_name = '未知';
        if ismember(affil, 0:3)
            affil_name = affil_names{affil + 1};
        end

        position = vector_field(track, 'pos_ecef');
        velocity = vector_field(track, 'vel_ecef');
        range_m = NaN; az_rad = NaN; el_rad = NaN;
        altitude = NaN; heading = NaN;
        if all(isfinite(position))
            [lat, lon, altitude] = ecef_to_wgs84(position(1), position(2), position(3));
            if all(isfinite(own_pos)) && all(isfinite(own_lla))
                rel_ned = ecef_to_ned(position, own_pos, own_lla);
                [range_m, az_rad, el_rad] = cartesian_to_spherical( ...
                    rel_ned(1), rel_ned(2), rel_ned(3));
            end
            if all(isfinite(velocity))
                % 速度仅做ECEF到目标当地NED的线性旋转，零原点消除平移项。
                vel_ned = ecef_to_ned(velocity, zeros(1, 3), [lat, lon, altitude]);
                if hypot(vel_ned(1), vel_ned(2)) > 1e-6
                    heading = mod(atan2d(vel_ned(2), vel_ned(1)), 360);
                end
            end
        end
        level = text_field(thr, 'level_label', '--');
        if strcmp(level, '--') && isfinite(number_field(thr, 'level'))
            level_names = {'无威胁', '低威胁', '中威胁', '高威胁', '极高威胁'};
            code = number_field(thr, 'level');
            if ismember(code, 0:4)
                level = level_names{code + 1};
            end
        end
        rows(index, :) = {0, display_number(track_id, 0), display_number(score, 4), ...
            level, type_name, affil_name, display_number(range_m / 1000, 3), ...
            display_number(rad2deg(az_rad), 2), display_number(rad2deg(el_rad), 2), ...
            display_number(altitude, 1), display_number(norm(velocity), 1), ...
            display_number(heading, 2), display_number(number_field(rec, 'conf'), 3), ...
            display_number(number_field(track, 'time'), 2), ...
            text_field(track, 'status', '--'), text_field(track, 'source', '--')};
    end
    ids(~isfinite(ids)) = Inf;
    indices = find(keep);
    [~, order] = sortrows([-scores(keep), ids(keep), indices], [1, 2, 3]);
    rows = rows(indices(order), :);
    rows(:, 1) = num2cell((1:size(rows, 1))');
end

function rec = matching_identity(identity, tracks, index)
% MATCHING_IDENTITY 按正式逐航迹识别接口恢复当前条目的识别对应关系。
% 输入：同帧识别、完整体系航迹和未过滤的航迹下标；输出rec为标量struct。
% 单位不适用；等长数组按接口顺序匹配，非等长仅以唯一航迹id匹配，失败返回空struct。
% 约束：必须在删除航迹过滤及排序之前调用，不使用真值ID推断匹配。
    rec = struct();
    if isstruct(identity) && numel(identity) == numel(tracks)
        rec = identity(index);
    else
        rec = matching_id(identity, number_field(tracks(index), 'id'));
    end
end

function item = matching_id(items, id)
% MATCHING_ID 在同帧发布数组中查找唯一id匹配，防止位置错配威胁结果。
% 输入：items为struct数组，id为无单位批号；输出item为匹配项或空struct。
% 默认/异常：缺失、非有限或重复id均不匹配；不回退到数组下标或其他批号域。
    item = struct();
    if ~isstruct(items) || isempty(items) || ~isfield(items, 'id') || ~isfinite(id)
        return;
    end
    indices = find(arrayfun(@(x) number_field(x, 'id') == id, items));
    if isscalar(indices)
        item = items(indices);
    end
end

function value = number_field(data, name)
% NUMBER_FIELD 读取发布struct中的有限数值标量。
% 输入data为标量struct、name为字段名；输出double标量，单位沿用原字段。
% 缺失、非数值、非标量或非有限字段返回NaN；不采用0作为未知值。
    value = NaN;
    if isstruct(data) && isscalar(data) && isfield(data, name)
        candidate = data.(name);
        if isnumeric(candidate) && isscalar(candidate) && isreal(candidate) && isfinite(candidate)
            value = double(candidate);
        end
    end
end

function value = vector_field(data, name)
% VECTOR_FIELD 读取ECEF/经纬高三分量行向量，输出单位沿用原字段。
% 输入为标量发布struct和字段名；输出1x3 double，缺失/非法字段返回全NaN。
% 允许行列输入统一形状；不从其他数据源补造位置或速度。
    value = nan(1, 3);
    if isstruct(data) && isscalar(data) && isfield(data, name)
        candidate = data.(name);
        if isnumeric(candidate) && isreal(candidate) && numel(candidate) == 3
            value = reshape(double(candidate), 1, 3);
        end
    end
end

function value = text_field(data, name, fallback)
% TEXT_FIELD 读取发布文本，缺失时使用调用方提供的显示占位符。
% 输入为标量struct、字段名和默认字符文本；输出char，无物理单位。
% 默认/异常：只接受字符行或标量string，拒绝空文本和其他类型，不修改原对象。
    value = fallback;
    if isstruct(data) && isscalar(data) && isfield(data, name)
        candidate = data.(name);
        if (ischar(candidate) && isrow(candidate)) || (isstring(candidate) && isscalar(candidate))
            if ~ismissing(string(candidate)) && strlength(string(candidate)) > 0
                value = char(candidate);
            end
        end
    end
end

function value = display_number(number, digits)
% DISPLAY_NUMBER 将显示数值按精度舍入，保留uitable数值单元格类型。
% 输入为数值标量和小数位数；输出为舍入数值或字符--，单位沿用原字段。
% 缺失/非有限时返回--；排序在调用本函数之前使用原始精度的威胁度进行。
    if isfinite(number)
        value = round(number, digits);
    else
        value = '--';
    end
end
