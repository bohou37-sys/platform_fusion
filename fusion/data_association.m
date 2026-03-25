function associations = data_association(preprocessed_meas, existing_tracks, method, sim_config)
% DATA_ASSOCIATION 数据关联: 将量测分配给已有航迹
%
% =========================================================================
% 功能说明
% =========================================================================
% 将当前步的量测与已有航迹进行关联匹配, 确定哪些量测属于哪条航迹。
%
% 支持方法:
%   'GNN'  — 全局最近邻 (Global Nearest Neighbor)
%            基于马氏距离的二分图最优匹配 (Munkres/Hungarian算法)
%   'JPDA' — 联合概率数据关联 (Joint Probabilistic Data Association)
%            计算每个量测属于每条航迹的概率, 加权更新
%   'MHT'  — 多假设追踪 (Multiple Hypothesis Tracking)
%            维护多个关联假设树, 延迟决策
%
% =========================================================================
% 输入
% =========================================================================
%   preprocessed_meas - struct数组, 标准化量测列表
%                       每个元素:
%                         .pos_ecef, .vel_ecef, .meas_cov_ecef
%                         .source_sensor, .time
%
%   existing_tracks   - struct数组, 当前航迹列表
%                       每个元素:
%                         .id, .pos_ecef, .vel_ecef, .cov, .status
%
%   method            - 字符串, 关联方法: 'GNN' / 'JPDA' / 'MHT'
%                       默认: 'GNN'
%
%   sim_config        - struct, 仿真配置
%
% =========================================================================
% 输出
% =========================================================================
%   associations - struct, 关联结果
%     .track_to_meas  - [n_tracks x 1] cell, 每条航迹关联到的量测索引列表
%     .meas_to_track  - [n_meas x 1], 每个量测关联到的航迹ID (0=未关联)
%     .unassoc_meas   - [1 x m] 索引, 未关联的量测索引列表
%     .unassoc_tracks - [1 x p] 索引, 未获得量测的航迹索引列表
%     .cost_matrix    - [n_tracks x n_meas], 代价矩阵 (马氏距离)
%     .method         - 使用的关联方法
%     .gate_threshold - 关联门限值
%
% =========================================================================
% TODO: 实现数据关联逻辑
% =========================================================================
% 当前版本: 占位实现, 所有量测标记为未关联
%
% 实现建议 (GNN):
%   1. 计算每条航迹预测位置与每个量测的马氏距离
%   2. 设置关联门限 (卡方分布, 自由度=量测维度)
%   3. 构建代价矩阵, 用Hungarian算法求最优匹配
%   4. 输出匹配结果和未关联量测/航迹
% =========================================================================

    if nargin < 3 || isempty(method)
        method = 'GNN';
    end

    n_meas   = length(preprocessed_meas);
    n_tracks = length(existing_tracks);

    associations = struct();
    associations.track_to_meas  = cell(n_tracks, 1);
    associations.meas_to_track  = zeros(n_meas, 1);
    associations.unassoc_meas   = 1:n_meas;
    associations.unassoc_tracks = 1:n_tracks;
    associations.cost_matrix    = [];
    associations.method         = method;
    associations.gate_threshold = 9.21;  % 卡方门限 (99%, 2自由度)

end
