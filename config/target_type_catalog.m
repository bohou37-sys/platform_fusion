function catalog = target_type_catalog()
% TARGET_TYPE_CATALOG 目标类型对外统一编码目录。
%
% 仅允许以下五个业务类型参与仿真、传感器属性、融合识别和显示：
%   1 战斗机，2 非战斗机，3 导弹，4 舰船，5 其它。
% 具体型号仅用于物理参数和传感器特征，不再构成额外目标类型。

    catalog = struct( ...
        'code', {1, 2, 3, 4, 5}, ...
        'name_cn', {'战斗机', '非战斗机', '导弹', '舰船', '其它'}, ...
        'name_en', {'fighter', 'non_fighter', 'missile', 'ship', 'other'});
end
