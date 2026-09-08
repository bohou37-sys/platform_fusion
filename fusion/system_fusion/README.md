# 体系级关联融合专用功能函数

本目录只存放 `fusion/run_system_fusion.m` 为实现多雷达站、多独立数据链、
盲区跨链去重以及平台—盲区接管而新增的生产功能函数。

`run_system_fusion.m` 仍保留在上一级 `fusion` 目录中，继续作为体系级融合的
唯一正式入口。项目入口 `simulation_gui.m` 已使用
`addpath(genpath(project_root), '-end')`，因此本目录会在新一轮 MATLAB 会话启动时
自动加入路径，不需要为了发现本目录函数而修改 `run_fusion.m` 或其他模块。

目录内函数的职责如下：

- `init_system_fusion_state.m`：创建并校验多站、多链路、平台关联账本和盲区
  航迹库的完整持久状态骨架。
- `compact_system_fusion_platform_history.m`：将体系融合内部30 s平台历史压缩为
  关联必需字段，避免完整平台属性和批号绑定在50 Hz环形缓冲中重复驻留。
- `update_blind_track_bank.m`：以冻结预测库为基准完成盲区成员分站关联、跨站
  新生聚类、M/N归属确认、确认直分配持续复核与主动打破、最佳来源选择和
  生命周期维护。
- `update_platform_blind_handover.m`：依据平台账本和盲区账本的双确认关系结算
  平台—盲区所有权，处理恢复和多平台冲突。
- `apply_platform_owned_blind_contributions.m`：把已接管盲区航迹的有效地面站
  成员投影到平台航迹的来源、批号绑定和逐站原始属性报告中。
- `assemble_blind_system_tracks.m`：从盲区权威航迹库构造唯一的对外
  `system_tracks`盲区输出，抑制已由平台正式接管的重复目标。

`sensor_batch_bindings`沿用最新主线的六字段接口：`sensor_id`、
`sensor_name`、`sensor_batch_id`、`platform_fusion_batch_id`、
`last_association_time`和`association_count`。直接关联平台或已经完成平台接管的
盲区贡献必须写入所属平台批号；仍由盲区航迹独立输出的站级绑定将
`platform_fusion_batch_id`保持为0，绝不以20000以上的盲区体系ID冒充平台批号。

边界约束：本目录函数不负责GUI回放历史、历史压缩、磁盘回放后端、平台级
融合、综合识别或威胁评估。后续新增的体系级融合生产辅助函数也应优先放入
本目录，避免再次使 `fusion` 根目录变得拥挤。
