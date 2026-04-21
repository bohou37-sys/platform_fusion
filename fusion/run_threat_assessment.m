function threat = run_threat_assessment(system_tracks, identity, ownship_state, sim_config)
% RUN_THREAT_ASSESSMENT 威胁评估: 综合航迹与识别信息输出各目标威胁等级
%
% =========================================================================
% 功能说明
% =========================================================================
% 对体系级系统航迹中的每个目标，结合识别结果（敌我属性/类型/型号），
% 从多个维度进行威胁度量化计算，输出 0-4 级威胁等级及告警信息。
%
% 三阶段评估流程:
%   阶段1 — 目标属性筛选: 民航/我方直接判定低威胁 (level=0/1)
%   阶段2 — 目标类型评估: 根据武器类型确定威胁基准权重
%   阶段3 — 目标航迹评估: 综合距离/速度/高度/航向细化威胁度
%
% 威胁等级定义:
%   0 — 无威胁 (民航/我方合作目标)
%   1 — 低威胁 (距离远, 航向无敌意)
%   2 — 中等威胁 (靠近中, 需关注)
%   3 — 高威胁 (快速接近, 高速/机动目标)
%   4 — 严重威胁 (即将交战/直接冲击航向)
%
% =========================================================================
% 输入
% =========================================================================
%   system_tracks - struct数组, 体系级融合航迹
%                   (来自 run_system_fusion.m 输出)
%                   关键字段:
%                     .id        - 航迹编号
%                     .pos_ecef  - [1x3] 位置 ECEF (m)
%                     .vel_ecef  - [1x3] 速度 ECEF (m/s)
%                     .cov       - [6x6] 协方差
%
%   identity      - struct数组, 目标识别结果
%                   (来自 run_identification.m 输出, 与system_tracks一一对应)
%                   关键字段:
%                     .id        - 与 system_tracks.id 对应
%                     .affil     - 敌我属性: 0=未知,1=敌,2=我方,3=民航
%                     .type_code - 目标类型: 0-6
%
%   ownship_state - struct, 本机当前状态
%                     .pos_ecef  - [1x3] 位置 ECEF (m)
%                     .vel_ecef  - [1x3] 速度 ECEF (m/s)
%                     .time      - 当前时刻 (s)
%
%   sim_config    - struct, 仿真配置
%                     .dt, .ref_lla
%
% =========================================================================
% 输出
% =========================================================================
%   threat - struct数组, 每条航迹的威胁评估结果 (与 system_tracks 一一对应)
%            字段:
%              .id            - 与 system_tracks.id 对应的航迹编号
%              .level         - 整数 0-4, 威胁等级
%              .score         - 浮点数 [0,1], 连续威胁度分数
%              .tau_s         - 浮点数 (s), 预计到达本机的时间 (碰撞时间估算)
%              .alert         - 字符串告警级别:
%                                 'none'     (level 0-1)
%                                 'advisory' (level 2,  需关注)
%                                 'warning'  (level 3,  采取战术机动)
%                                 'critical' (level 4,  立即规避/交战)
%              .factors       - struct, 各维度分项评分 [0,1]:
%                                 .distance  - 距离威胁分 (越近越高)
%                                 .speed     - 速度威胁分
%                                 .altitude  - 高度威胁分 (低空突防性高)
%                                 .heading   - 航向威胁分 (对头航向最高)
%                                 .type      - 类型威胁基准 (导弹1.0,战斗机0.8)
%                                 .affil     - 属性系数 (敌方1.0,未知0.5,我方0)
%              .range_m       - 与本机的当前距离 (m)
%              .speed_ms      - 目标速度 (m/s)
%              .heading_deg   - 目标相对本机的方位角 (deg, 0=北, 顺时针)
%              .closing_rate  - 接近速率 (m/s, 正值=接近, 负值=远离)
%
% =========================================================================
% 威胁度计算模型 (待实现)
% =========================================================================
%   距离威胁: T_dist = exp(-range_m / R_ref)
%                       R_ref: 参考距离 (~100km)
%
%   速度威胁: T_spd = (speed / v_max_ref)^2
%                     v_max_ref = 1000 m/s (约3600 km/h)
%                     gain: 导弹0.8, 战斗机0.7, 螺旋桨0.4
%
%   高度威胁: T_alt = exp(-decay * alt_km)  (低空突防更危险)
%                     decay ≈ 0.5 km⁻¹ (低空威胁权重高)
%
%   航向威胁: T_hdg = max(0, cos(theta)) ^ 2
%                     theta: 目标速度向量与"目标→本机"向量的夹角
%                     (直冲本机时 theta=0 → T_hdg=1)
%
%   综合威胁: score = affil_coeff * type_weight * ...
%                       (w1*T_dist + w2*T_spd + w3*T_alt + w4*T_hdg)
%             weights: [w1,w2,w3,w4] = [0.35, 0.25, 0.15, 0.25]
%
%   威胁等级映射:
%     score < 0.2  → level=0  alert='none'
%     score < 0.4  → level=1  alert='none'
%     score < 0.6  → level=2  alert='advisory'
%     score < 0.8  → level=3  alert='warning'
%     score >= 0.8 → level=4  alert='critical'
%
%   碰撞时间: tau_s = range_m / max(1, closing_rate)
%
% =========================================================================
% 占位实现 (待替换)
% =========================================================================

    n = length(system_tracks);
    if n == 0
        threat = [];
        return;
    end

    own_pos = ownship_state.pos_ecef;
    own_vel = ownship_state.vel_ecef;

    threat = repmat(struct( ...
        'id', 0, 'level', 0, 'score', 0, 'tau_s', Inf, ...
        'alert', 'none', ...
        'factors', struct('distance',0,'speed',0,'altitude',0, ...
                          'heading',0,'type',0,'affil',0), ...
        'range_m', 0, 'speed_ms', 0, 'heading_deg', 0, ...
        'closing_rate', 0), 1, n);

    for i = 1:n
        threat(i).id = system_tracks(i).id;

        % 基础几何量 (占位使用, 正式实现时同样需要)
        rel_pos = system_tracks(i).pos_ecef - own_pos;
        rel_vel = system_tracks(i).vel_ecef - own_vel;
        range_m = norm(rel_pos);
        speed_ms = norm(system_tracks(i).vel_ecef);
        closing_rate = -dot(rel_pos, rel_vel) / max(1, range_m);

        threat(i).range_m      = range_m;
        threat(i).speed_ms     = speed_ms;
        threat(i).closing_rate = closing_rate;
        threat(i).tau_s        = range_m / max(1, closing_rate);

        % TODO: 实现三阶段威胁评估
        % 阶段1: 属性筛选
        %   if identity(i).affil == 2 || identity(i).affil == 3
        %       threat(i).level = 0; threat(i).alert = 'none'; continue; end
        % 阶段2: 类型权重
        %   type_weight = get_type_weight(identity(i).type_code);
        % 阶段3: 航迹评分
        %   T_dist = exp(-range_m / 100e3);
        %   T_spd  = min(1, (speed_ms / 1000)^2);
        %   T_alt  = exp(-0.5 * alt_km);
        %   T_hdg  = ...;
        %   score = affil_coeff * type_weight * ...
        %           (0.35*T_dist + 0.25*T_spd + 0.15*T_alt + 0.25*T_hdg);

        % 占位: 全部返回 level=0, alert='none'
        threat(i).level = 0;
        threat(i).score = 0;
        threat(i).alert = 'none';
    end

end
