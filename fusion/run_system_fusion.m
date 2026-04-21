function system_tracks = run_system_fusion(platform_tracks, ground_radar_meas, sim_config, other_platform_tracks)
% RUN_SYSTEM_FUSION 体系级融合: 融合平台级航迹 + 地面雷达量测 + 协作平台航迹
%
% =========================================================================
% 功能说明
% =========================================================================
% 在平台内融合的基础上，将本机平台航迹与地面固定雷达站量测以及其他协同
% 平台的航迹数据融合，产生体系级统一目标航迹（第二级融合）。
%
% 融合层级:
%   本机平台航迹 (platform_tracks)
%       + 地面雷达量测 (ground_radar_meas, 可多站)
%       + 协作平台航迹 (other_platform_tracks, 可多平台)
%   ────────────────────────────────────────────────
%        ↓
%   体系级系统航迹 (system_tracks)
%
% 体系融合的核心优势:
%   - 克服单平台受地球曲率/遮挡限制
%   - 地面雷达低仰角覆盖弥补机载雷达盲区
%   - 多节点冗余提升目标关联可靠性和精度
%
% =========================================================================
% 输入
% =========================================================================
%   platform_tracks        - struct数组, 本机平台内融合航迹
%                            (来自 run_platform_fusion.m 的输出)
%                            字段: .id, .time, .pos_ecef, .vel_ecef, .cov,
%                                  .status, .source, .sensor_attrs
%
%   ground_radar_meas      - struct数组, 地面雷达站量测
%                            (来自 run_preprocessing.ground_radar_meas)
%                            每个元素字段:
%                              .sensor_id     - 地面雷达站编号
%                              .sensor_type   - 固定为 'ground_radar'
%                              .time          - 量测时刻 (s)
%                              .n_detections  - 检测目标数
%                              .detections    - struct数组:
%                                .meas_type    - 'range_az_el_rdot'
%                                .meas_value   - [range(m), az(rad), el(rad), rdot(m/s)]
%                                .meas_cov     - [4x4] 量测协方差
%                                .attributes   - struct (雷达RCS等)
%
%   sim_config             - struct, 仿真配置
%                              .dt, .ref_lla, .ground_radars (站点位置/参数)
%                              .ground_truth_ref (仿真真相, 仅调试用)
%
%   other_platform_tracks  - struct数组, 协作机载平台的融合航迹
%                            (通过数据链/Link-16传入, 每元素含 .platform_id)
%                            为空时 ([]) 忽略
%                       字段同 platform_tracks, 额外增加 .platform_id
%
% =========================================================================
% 输出
% =========================================================================
%   system_tracks - struct数组, 体系级融合航迹
%                   字段:
%                     .id                  - 整数, 体系级航迹编号
%                     .time                - 最近更新时刻 (s)
%                     .pos_ecef            - [1x3] 位置 ECEF (m)
%                     .vel_ecef            - [1x3] 速度 ECEF (m/s)
%                     .cov                 - [6x6] 位置+速度协方差
%                     .status              - 'tentative'/'confirmed'/'coasting'
%                     .source              - 贡献来源描述 (如 'onboard+GR1+GR2')
%                     .contributing_sources- cell数组, 各贡献节点标识
%                                            如 {'onboard','GR1','GR2'}
%                     .sensor_attrs        - 继承自 platform_tracks.sensor_attrs
%
% =========================================================================
% 融合算法建议 (待实现)
% =========================================================================
%   航迹到航迹融合 (Track-to-Track Fusion, T2TF):
%     1. 异步时间对齐: 将各来源航迹外推到公共时刻
%     2. 体系关联: 按马氏距离关联 platform_tracks 与 ground_radar 航迹
%     3. 协方差交叉(CI)融合:
%          调用: track_fusion(tracks_to_merge, 'CI', sim_config)
%          W1 = inv(P1);  W2 = inv(P2);
%          omega = trace(W1) / (trace(W1) + trace(W2));
%          P_fused = inv(omega*W1 + (1-omega)*W2);
%          x_fused = P_fused * (omega*W1*x1 + (1-omega)*W2*x2);
%     4. 体系航迹管理: 新航迹起始/合并/删除
%
%   多站地面雷达量测处理:
%     - 各站量测先在各自站坐标系转为ECEF
%     - 多站同目标量测按GNN/JPDA关联后联合滤波
%     - 或先各站独立成航迹再做T2TF
%
% 相关子函数:
%   track_fusion.m      — CI/ML/IDF 航迹融合算法
%   data_association.m  — 体系级跨站关联
%   state_estimation.m  — 外推+更新
%
% =========================================================================
% 占位实现 (待替换)
% =========================================================================
% 当前: 直接透传 platform_tracks, 标注贡献来源
% =========================================================================

    % 解析第4参数: 协作平台航迹
    if nargin < 4 || isempty(other_platform_tracks)
        other_platform_tracks = [];
    end

    system_tracks = [];

    % 若无平台航迹输入则直接返回空
    if isempty(platform_tracks)
        return;
    end

    % TODO: 实现体系级融合
    %   aligned_gt_tracks = time_align(ground_radar_tracks, platform_tracks(1).time);
    %   assoc = data_association(aligned_gt_tracks, platform_tracks, sim_config);
    %   [merged_list] = merge_associated_tracks(platform_tracks, aligned_gt_tracks, assoc);
    %   system_tracks = track_fusion(merged_list, 'CI', sim_config);
    %   system_tracks = track_management(system_tracks, sim_config);

    % --- 占位实现: 透传平台航迹, 追加体系来源标记 ---
    system_tracks = platform_tracks;
    n = length(system_tracks);

    % 统计活跃地面雷达站
    gr_ids = {};
    if ~isempty(ground_radar_meas)
        for g = 1:length(ground_radar_meas)
            if ground_radar_meas(g).n_detections > 0
                gr_ids{end+1} = sprintf('GR%d', ground_radar_meas(g).sensor_id); %#ok<AGROW>
            end
        end
    end

    % 统计其他平台
    other_ids = {};
    if ~isempty(other_platform_tracks)
        uids = unique([other_platform_tracks.platform_id]);
        for u = 1:length(uids)
            other_ids{end+1} = sprintf('PLT%d', uids(u)); %#ok<AGROW>
        end
    end

    % 构建贡献来源列表
    all_sources = [{'onboard'}, gr_ids, other_ids];

    for i = 1:n
        system_tracks(i).contributing_sources = all_sources;
        system_tracks(i).source = strjoin(all_sources, '+');
    end

end
