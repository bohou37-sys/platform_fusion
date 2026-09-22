function state = init_system_fusion_state(sim_config)
% INIT_SYSTEM_FUSION_STATE 创建多雷达站、多数据链体系融合正式版状态骨架。
%
% =========================================================================
% 一、文件定位
% =========================================================================
% 本文件是“体系级关联融合模块”多雷达站、多数据链重构的集中状态初始化器，
% 也是正式版内部数据契约的单一入口。它负责回答以下问题：
%
%   1. 当前仿真配置了哪些地面雷达站；
%   2. 每个雷达站需要维护哪些独立的站级跟踪状态；
%   3. 每个雷达站对应的数据链需要维护哪些独立的发送、时延和队列状态；
%   4. 数据链报文、接收端航迹、平台关联账本、盲区关联账本采用什么字段；
%   5. 站级航迹批号、平台航迹ID和盲区体系航迹ID如何分层；
%   6. 后续多链关联和盲区去重功能应把运行状态保存在哪里；
%   7. 体系融合结果和诊断日志按什么仿真时间节拍保存。
%
% 本函数只创建初始值，不执行任何跟踪、关联、滤波、属性处理或文件保存。
% 换言之，它建立“容器和规则”，但不推进这些容器中的运行状态。
%
% =========================================================================
% 二、当前实施阶段与运行边界
% =========================================================================
% 本函数在多数据链重构“阶段A”中引入，用于先固化正式接口、状态结构和
% 配置参数。阶段B～E已经依次让站级跟踪、独立链路、多站平台关联和盲区
% 跨链融合正式接管运行；平台—盲区稳定移交及1 Hz集中写盘继续由后续阶段
% 接管。
%
% 截至阶段E已经完成：
%
%   - 正式schema版本号；
%   - 每站独立站级状态模板；
%   - 每站独立数据链通道和环形队列模板；
%   - 接收端数据链航迹模板；
%   - 平台航迹与数据链航迹的关联账本模板；
%   - 盲区体系航迹与多数据链成员的关联账本模板；
%   - 盲区体系航迹及“最佳来源状态”所需字段；
%   - 逐雷达站原始属性报告模板；
%   - 每秒结果保存时钟；
%   - 配置默认值、合法性检查和重复站号检查；
%   - 每站tracks_db/next_track_id正式接管CV预测、按原始量测真值确定归属、
%     卡尔曼更新和生命周期；站内GNN/Hungarian关联已从本基准版删除；
%   - 每站运行批号在reset后独立从1开始；
%   - rx_link_tracks正式接管接收缓存，并按复合身份更新；
%   - platform_link_assoc_db正式接管平台关联账本，并支持不同站多对一平台；
%   - blind_next_id只在跨站新生聚类建立盲区体系航迹时分配20000+体系ID；
%   - link_channels正式接管每站1 Hz发送时钟、序号、时延和独立队列；
%   - 每站独立发送schema v4报文，空目标报文作为链路心跳；
%   - 全部链路到期报文按采样时刻、站号、序号稳定排序并逐包消费；
%   - 满队列按两倍容量扩容，不再静默覆盖最旧报文；
%   - 每站sent/received/drop/max_queue_depth统计进入正式运行路径；
%   - blind_link_assoc_db以复合身份维护盲区成员M/N归属；
%   - 所有站基于同一个current_time冻结预测库分别执行Hungarian；
%   - 跨站未匹配成员执行完整一致性新生聚类，同站成员不得进入同一新生簇；
%   - blind_tracks_db成为盲区唯一输出权威库，不再逐接收成员生成体系目标；
%   - 盲区运动状态采用最佳数据链来源，不做CI、加权平均或属性投票；
%   - 最佳来源切换只按新报文证据累计滞回次数，不按50 Hz主循环重复累计；
%   - 盲区多站批号绑定、贡献来源及原始属性报告已按确认成员逐站列举；
%   - fusion_diagnostics已发布盲区账本、航迹摘要及本步分配诊断。
%
% 阶段F结束后尚未执行：
%
%   - 所有体系结果和诊断日志的1 Hz集中写盘及多站离线分析器正式升级。
%
% 因此，state.station_states(i).next_track_id=1、
% state.options.datalink_interval_s=1、blind_assoc、blind_state以及
% blind_tracks_db中的platform_owned/接管恢复计数都已进入实际运行语义；
% result_save仍主要是阶段G接口。必须逐字段判断其接管阶段，不能因同属一个
% state就误认为所有正式配置都已进入运行链路。
%
% =========================================================================
% 三、调用时机与生命周期
% =========================================================================
% run_system_fusion.m 将本函数的返回值保存在persistent变量
% system_fusion_v3_state中。正常调用时机为：
%
%   1. sim_config.reset_tracks=true时：为新一轮仿真重新创建完整状态；
%   2. persistent状态为空时：用于首次调用或clear run_system_fusion后的初始化。
%
% 后续阶段接管运行后，应继续遵守以下生命周期约定：
%
%   - 一次仿真会话内持续更新同一个state；
%   - reset时整体重建，不能沿用上一轮仿真的站级批号、关联账本或队列；
%   - 不使用global变量，不在不同函数中维护相互冲突的重复状态；
%   - 雷达站配置发生结构性变化时，应通过reset重建状态；
%   - templates只作为空结构和字段契约，不保存当前目标的运行数据。
%
% =========================================================================
% 四、输入sim_config
% =========================================================================
% 输入：
%
%   sim_config - struct，仿真总配置。必须为struct，否则抛出
%                init_system_fusion_state:InvalidConfig。
%
% 本函数直接使用的配置字段如下。
%
% 1. sim_config.ground_radars
%
%   地面雷达站struct数组。每个元素至少应包含：
%
%       .id                         雷达站编号，必须是唯一正整数
%
%   可选字段：
%
%       .params.datalink_latency   本站数据链传输时延，单位s，必须>=0
%
%   雷达站编号不要求连续。例如[1, 2, 5, 9]是合法配置。代码不得使用
%   数组下标替代station_id，也不得假定系统中永远只有4个站。
%
%   如果ground_radars不存在或为空，本函数返回空的station_states和
%   link_channels，其余正式模板仍会正常建立。
%
% 2. sim_config.system_fusion
%
%   可选struct。缺失、字段缺失或字段值非法时，对应项使用本函数默认值。
%   当前支持：
%
%       .datalink_interval_s               正式发送间隔，单位s，默认1.0
%       .default_datalink_latency_s         未配置本站时延时的默认值，默认8.0s
%       .queue_margin                       在途报文之外的队列安全余量，默认4包
%       .queue_min_capacity                 单链队列最小容量，默认12包
%       .result_save_interval_s             结果集中保存间隔，默认1.0s
%       .blind_track_id_start               盲区体系航迹起始ID，默认20000
%
%       .ground_track_reporting.min_warmup_s
%                                               每条站级航迹首次上报前的固定
%                                               预热时间，默认10.0s；这是唯一
%                                               的站级数据链上报条件
%
%       .platform_assoc.window_m            平台关联M/N窗口的M，默认2
%       .platform_assoc.window_n            平台关联M/N窗口的N，默认3
%       .platform_assoc.timeout_s            平台关联条目超时，默认5.0s
%       .platform_assoc.assignment_mode      默认guarded_competition，保护已有
%                                               健康确认关系后整组审核切换
%       .platform_assoc.confirmed_weight_mode
%                                               默认age：连续健康时长驱动权重
%                                               从1降至0.5，时间常数50s，至少
%                                               3份健康样本；不含残差方差模型
%       .platform_assoc.same_platform_replacement_enabled
%                                               默认true，允许未确认成员接替同平台旧成员
%       .platform_assoc.replacement_confirm_count
%                                               默认3，同一替换须连续3份有效本站报文
%       .platform_assoc.direct_recheck_gate_6d
%                                               确认直分配软复核门限，默认200
%       .platform_assoc.direct_hard_break_gate_6d
%                                               确认直分配硬打破门限，默认800
%       .platform_assoc.direct_hard_break_position_m
%                                               位置差硬打破门限，默认10000m
%       .platform_assoc.direct_soft_failure_limit
%                                               连续软异常打破次数，默认2
%
%       .blind_assoc.window_m               盲区成员关联M/N窗口的M，默认2
%       .blind_assoc.window_n               盲区成员关联M/N窗口的N，默认3
%       .blind_assoc.gate_threshold_6d      盲区6维马氏距离门限，默认200
%       .blind_assoc.member_timeout_s        盲区成员超时，默认5.0s
%       .blind_assoc.track_delete_timeout_s 盲区体系航迹删除超时，默认10.0s
%       .blind_assoc.direct_recheck_gate_6d 已确认盲区直分配软复核门限，默认200
%       .blind_assoc.direct_hard_break_gate_6d
%                                               已确认盲区直分配硬门限，默认800
%       .blind_assoc.direct_hard_break_position_m
%                                               盲区位置差硬门限，默认10000m
%       .blind_assoc.direct_soft_failure_limit
%                                               连续软异常打破次数，默认2
%
%       .blind_state.mode                   运动状态策略，仅接受best_source
%       .blind_state.switch_confirm_count   最佳来源切换确认次数，默认2
%       .blind_state.switch_score_margin    切换所需评分优势，默认0.10
%
% M/N参数归一化后保证M<=N。标量时间参数必须为有限实数；间隔和超时必须
% 大于0，链路时延和评分裕量允许等于0。包数、窗口长度和批号起始值必须
% 是满足相应正负约束的整数。非法可选值不会污染状态，而是回退到默认值。
%
% =========================================================================
% 五、输出state总览
% =========================================================================
% 输出：
%
%   state - struct，正式版体系融合的完整初始状态。顶层结构为：
%
%   state
%   ├─ schema_version                 正式状态契约版本，当前为11
%   ├─ options                        归一化后的正式配置
%   ├─ station_states                 每个雷达站的独立跟踪状态
%   ├─ link_channels                  每个雷达站的独立数据链状态
%   ├─ rx_link_tracks                 接收端按复合身份保存的数据链航迹
%   ├─ platform_link_assoc_db         数据链航迹—平台航迹关联账本
%   ├─ platform_competition_state     分站替换组证据及正式关系版本
%   ├─ blind_link_assoc_db            数据链航迹—盲区体系航迹关联账本
%   ├─ blind_tracks_db                去重后的盲区体系航迹库
%   ├─ blind_next_id                  下一个盲区体系航迹ID
%   ├─ next_results_save_time         下一次允许保存的仿真时刻，单位s
%   ├─ last_results_save_time         上一次保存的仿真时刻，单位s
%   └─ templates                      所有正式空模板和单条记录模板
%
% 所有状态均通过struct传递，符合本项目过程式/函数式设计约束，不使用
% class/classdef，也不依赖global变量。
%
% =========================================================================
% 六、三类编号空间与唯一身份
% =========================================================================
% 正式版必须严格区分以下三类编号：
%
% 1. station_track_id
%
%   目标在某一个雷达站航迹库中的批号。每个站拥有独立next_track_id，
%   均从1开始，因此不同站可以同时存在station_track_id=1。
%
% 2. platform_id
%
%   平台级融合模块产生的平台航迹ID，由平台级模块负责生命周期。
%
% 3. blind_track_id
%
%   体系级模块对盲区多链目标去重后产生的体系航迹ID。默认从20000开始，
%   与各站从1开始的station_track_id属于不同编号空间。
%
% 因为站级批号只在本站范围内唯一，所以任何跨站缓存、查找、账本或日志
% 都必须使用以下复合身份：
%
%       (station_id, station_track_id)
%
% 禁止只用station_track_id作为全局键，也禁止重新恢复“所有站共享一个
% 20000+站级批号池”的旧做法。
%
% 数据链报文中的tracks(i).id就是station_track_id。正式报文不再携带
% 地面雷达原始检测local_track_id，也不再额外携带sensor_batch_id飞线字段。
% 对外system_tracks.sensor_batch_bindings中的地面来源虽然沿用字段名
% sensor_batch_id以兼容综合识别接口，但其正式语义是station_track_id。
%
% =========================================================================
% 七、station_states：每站独立跟踪状态
% =========================================================================
% state.station_states与sim_config.ground_radars一一对应，每个元素包含：
%
%   .station_id              真实雷达站编号，不等于数组下标
%   .tracks_db               本站独立航迹库；初始为空struct数组
%   .next_track_id           本站下一个航迹批号；正式版初始值为1
%   .last_measurement_time   本站最近一次已处理量测时刻；初始为NaN
%
% 阶段B已把旧gr_tracks_db/gr_next_id运行逻辑迁入这些元素。本仿真基准版中，
% 各站的CV预测、按target_id_true确定原始量测归属、卡尔曼更新、命中/失配
% 计数和删除只读写本站tracks_db，不能因station_track_id数值相同而访问
% 其他雷达站航迹。target_id_true的这一用途止于站级航迹生成边界，后续平台
% 关联、盲区聚类、主来源选择和体系融合仍禁止读取真值作在线判决。
%
% =========================================================================
% 八、link_channels：每站独立数据链状态
% =========================================================================
% 每个雷达站对应一个link_channel，包含：
%
%   .station_id        该链路所属雷达站编号
%   .next_tx_time      下一次发送的仿真时刻，初始为一个发送间隔
%   .tx_sequence       本链路独立报文序号，初始为0
%   .interval          本链路发送间隔，单位s
%   .latency           本链路传输时延，单位s
%   .queue             本链路独立环形队列
%   .sent_count        累计发送报文数
%   .received_count    累计到达并消费报文数
%   .drop_count        累计因容量等原因丢弃的报文数
%   .max_queue_depth   运行期间观测到的最大队列深度
%
% 单链队列容量计算公式为：
%
%   capacity = max(queue_min_capacity,
%                  ceil(latency / datalink_interval_s) + queue_margin)
%
% ceil(latency/interval)估计链路中同时在途的完整报文数量，queue_margin
% 用于覆盖离散仿真步边界、同一步多报文处理及调度抖动，最小容量用于保证
% 短时延场景也有足够余量。每个站独立计算容量，不使用四站共享总队列。
%
% queue字段采用“可扩容环形缓冲”：
%
%   .buffer      1×capacity cell，每个单元存放一份完整报文
%   .head        下一份待读报文的位置，初始为1
%   .tail        下一份待写报文的位置，初始为1
%   .count       当前有效报文数，初始为0
%   .capacity    本环形队列当前容量
%
% 阶段C运行时，任何链路的排队、到达或阻塞不得影响其他链路；多个报文
% 同一步到达时全部收集处理。队列满时由run_system_fusion按两倍扩容并
% 保持FIFO顺序，不丢弃旧报文；初始容量仍由上式提供正常工况安全余量。
%
% =========================================================================
% 九、正式数据链报文契约
% =========================================================================
% state.templates.packet定义报文头：
%
%   .schema_version    报文schema版本，当前为4
%   .station_id        报文发送站编号
%   .sequence_number   本站链路独立递增的报文序号
%   .sample_time       报文内容对应的物理采样时刻，单位s
%   .arrival_time      报文经过链路后允许被接收的仿真时刻，单位s
%   .tracks            本站当前发送的站级航迹数组
%
% state.templates.link_track定义每条数据链航迹：
%
%   .id                本站station_track_id，不是体系盲区ID
%   .time              该条航迹的物理状态时刻，单位s
%   .lon/.lat          WGS-84经度/纬度，单位deg
%   .alt               WGS-84椭球高，单位m
%   .speed             三维速率，单位m/s
%   .heading           航向角，单位deg，北为0°、顺时针增加
%   .pitch             俯仰角，单位deg，上升为正
%   .rcs               雷达散射截面积属性；缺失时为-1
%   .type_code         目标类型码；缺失时为-1
%   .friendfoe         地面雷达原始敌我分类码；缺失时为-1
%   .military          地面雷达原始军民属性码；缺失时为-1
%   .target_id_true    仿真离线评估探针；缺失时为-1
%
% 报文不传输站级卡尔曼协方差，接收端仍按体系级先验重构协方差。属性字段
% 保留各站原始上报值，体系级不得在报文层投票、平均或改写。
%
% target_id_true绝对禁止参与在线关联、门限判断、批号绑定、盲区去重、
% 最佳来源评分或属性处理。它只能在全部在线决策完成后用于离线正确率评估。
%
% =========================================================================
% 十、rx_link_tracks：数据链接收端缓存
% =========================================================================
% 接收端航迹以(station_id, station_track_id)为唯一身份，主要字段为：
%
%   .sample_time           状态在发送端对应的物理采样时刻，单位s
%   .last_rx_time          最近一次收到该成员报文的接收时刻，单位s
%   .last_sequence_number  最近接收的本站报文序号
%   .pos_ecef/.vel_ecef    解包后的ECEF位置和速度
%   .cov                   根据数据链先验重构的6×6协方差
%   .source                可读来源标记
%   .rcs/.type_code/
%    .friendfoe/.military 该雷达站原始上报属性
%   .datalink_rx_count     累计收到该站级航迹的报文次数
%   .target_id_true        仅离线评估使用的真值探针
%
% sample_time和last_rx_time不能混用：前者用于状态时空对齐和盲推，后者
% 用于通信新鲜度、成员超时和缓存清理。链路时延存在时二者通常不相等。
%
% =========================================================================
% 十一、platform_link_assoc_db：平台多链关联账本
% =========================================================================
% 每条记录描述“某站某条数据链航迹”与“某条平台航迹”的关联假设：
%
%   .station_id/.station_track_id   数据链成员复合身份
%   .platform_id                    候选或已确认的平台航迹ID
%   .window                         M/N关联命中滑窗
%   .window_ptr                     下一次写入滑窗的位置
%   .confirmed                      是否已达到确认条件
%   .last_update_time               账本最近处理/触碰时刻，单位s
%   .last_sample_time               最近关联报文的物理采样时刻，单位s
%   .association_count              累计成功关联次数
%   .health_state                   tentative/confirmed/suspect/broken
%   .consecutive_validation_failures 连续确认直分配软复核异常次数
%   .last_validation_time/.last_valid_time
%                                    最近复核/最近通过复核时刻，单位s
%   .last_validation_d2             最近一次6维马氏距离平方
%   .last_position_gap_m            最近一次两端ECEF位置差，单位m
%   .last_break_time/.last_break_reason
%                                    最近一次主动打破时刻与原因
%   .direct_break_count             累计主动打破次数
%
% 正式版允许同一个platform_id同时对应多个不同station_id的数据链成员。
% 一个站的同号航迹不能覆盖或惩罚另一个站的同号航迹。阶段D已使用该账本
% 实施按站独立结算、同站一对一冲突降级，并向平台体系航迹发布多站来源。
%
% =========================================================================
% 十二、blind_link_assoc_db与blind_tracks_db：盲区跨链去重
% =========================================================================
% blind_link_assoc_db记录某个数据链成员属于哪条盲区体系航迹：
%
%   .station_id/.station_track_id   数据链成员复合身份
%   .blind_track_id                 去重后的盲区体系航迹ID
%   .window/.window_ptr             成员归属的M/N滑窗及写指针
%   .confirmed                      成员归属是否已确认
%   .last_update_time               最近处理时刻，单位s
%   .last_sample_time               最近成员物理采样时刻，单位s
%   .association_count              累计成功归属次数
%
% blind_tracks_db保存最终对外唯一输出的盲区体系航迹。一个盲区体系航迹可有
% 多个来自不同雷达站的members，但同一雷达站同一时刻原则上只能贡献一条
% 对应成员，避免本站自身重复航迹被无条件合并。
%
% blind_tracks_db中的关键字段：
%
%   .id                         blind_track_id，默认从20000开始
%   .state/.cov                 当前采用的最佳来源状态及对应协方差
%   .members                    全部已归属数据链成员
%   .datalink_attribute_reports 各站原始属性列表
%   .primary_station_id         当前最佳来源站号
%   .primary_station_track_id   当前最佳来源站级批号
%   .primary_since_time         当前最佳来源开始生效的时刻
%   .primary_score              当前最佳来源评分；越小表示越优
%   .last_update_time           盲区体系航迹最近更新时间
%   .platform_owned             是否已被平台航迹稳定接管
%   .platform_id                接管该目标的平台航迹ID
%
% 当前正式策略是不做协方差交叉融合（CI），也不平均多个站的运动状态，而是
% 选用一个最佳来源的完整state/cov。为避免评分轻微波动导致来源频繁跳变，
% 后续实现必须同时满足switch_confirm_count和switch_score_margin后再切换。
%
% platform_owned只控制盲区航迹是否对外输出，不应立即删除其成员与内部状态。
% 这样目标离开平台覆盖区后，体系级模块可以恢复已有盲区航迹而不是重新起批。
%
% =========================================================================
% 十三、datalink_attribute_reports：逐站原始属性列表
% =========================================================================
% 综合识别需要获得同一目标在不同数据链中的原始属性，而不是体系融合模块
% 预先给出的投票或平均结果。因此每一条报告保留：
%
%   .station_id             来源雷达站编号
%   .station_name           来源站可读名称
%   .station_track_id       目标在该站数据链中的航迹批号
%   .source                 原始来源标记
%   .sample_time            属性对应的发送端物理采样时刻，单位s
%   .last_rx_time           最近接收时刻，单位s
%   .association_count      该成员累计成功关联/归属次数
%   .rcs                    该站原始RCS值或缺失哨兵-1
%   .type_code              该站原始类型码或缺失哨兵-1
%   .friendfoe              该站原始敌我分类码或缺失哨兵-1
%   .military               该站原始军民属性码或缺失哨兵-1
%
% 体系级模块只负责按站列举，不执行以下处理：
%
%   - type_code/friendfoe/military的置信度投票或累计次数投票；
%   - rcs的加权平均、普通平均、中位数或稳健估计；
%   - 用“最新站”覆盖其他站的原始属性；
%   - 用target_id_true补齐或纠正属性。
%
% 阶段A～C只创建并透传空模板。阶段D已对平台确认关联填充；阶段E已对
% 盲区活动确认成员填充。两类输出都必须以
% (station_id, station_track_id)
% 识别报告来源，并保留每个雷达站最新、未经体系决策的原始值。
%
% =========================================================================
% 十四、结果保存时钟
% =========================================================================
% state.next_results_save_time初始等于result_save_interval_s，默认1s；
% state.last_results_save_time初始为0。后续阶段G应以仿真时间跨越判据触发
% 集中保存，而不是依赖函数调用次数，也不能在每个报文处理分支中分别写盘。
%
% 当sim_config.dt不能整除1s时，保存逻辑应判断是否跨越下一保存时刻，并在
% 保存后推进next_results_save_time，避免浮点数“恰好相等”判断造成漏存。
%
% =========================================================================
% 十五、配置校验与错误处理
% =========================================================================
% 本函数对“决定结构身份”的配置采用严格校验：
%
%   - sim_config不是struct：直接报错；
%   - ground_radars不是含id字段的struct数组：直接报错；
%   - station_id不是有限正整数：直接报错；
%   - station_id重复：直接报错。
%
% 这些错误不能静默修复，因为错误站号会导致跨站航迹串号、账本覆盖和来源
% 归属错误。平台竞争参数缺失时补齐默认值，显式非法值或门限冲突直接报错；
% 其余既有配置项保留各自的兼容回退行为，避免悄悄改变平台关联策略。
%
% =========================================================================
% 十六、后续维护约束
% =========================================================================
% 修改本文件或使用这些结构时，必须遵守：
%
%   平台竞争状态schema v10在v9基础上增加同平台替换身份、独立票数阈值及
%   有限提交集合；旧在线状态不直接续接，修改配置或升级后应重新初始化；
%   v8/v9旧结果可离线读取；本次新增证据结构不与旧在线候选状态混用。
%   建立窗口不再覆盖健康确认关系，竞争证据不参与盲区自身关联。
%   1. 新增正式状态字段时，同步更新模板、接口文档、测试和claude.md；
%   2. 不得用数组下标冒充station_id；
%   3. 不得只用station_track_id进行跨站查找；
%   4. 不得重新引入local_track_id到正式地面数据链批号的飞线；
%   5. 不得让target_id_true参与任何在线算法决策；
%   6. 不得在体系层融合平台航迹的运动状态；平台覆盖目标只补充来源和属性；
%   7. 盲区目标在未实施CI的当前方案中只能采用完整的最佳来源状态；
%   8. 多站属性必须原样列举，不得在体系层投票、平均或覆盖；
%   9. 时间字段必须明确是采样时刻、接收时刻还是处理/保存时刻；
%  10. 任何字段语义变化必须提升schema_version并提供迁移说明。
%
% 相关总体设计和阶段划分见：
%   docs/run_system_fusion_multi_datalink_refactor_plan.md
% 正式工程接口说明见：
%   PROJECT_WORD_PLAN.md

    if nargin < 1 || ~isstruct(sim_config)
        error('init_system_fusion_state:InvalidConfig', ...
            'sim_config必须为struct。');
    end

    options = normalize_system_fusion_options(sim_config);
    station_ids = configured_station_ids(sim_config);

    state = struct();
    % schema v7：站级数据链上报由v6多条件动态门控简化为“每个新批号仅做
    % 一次min_warmup_s预热”。预热完成且航迹仍在本站库中时，短时漏检的
    % 预测状态也持续上报。数据链报文仍保持v4，本次升级只改变体系内部
    % 正式状态、上报配置与1 Hz状态诊断契约。
    % schema v9：增加健康时长权重历史与切换保护审核状态。
    % schema v10：增加同平台替换证据及提交范围；须重置旧运行状态，对外报文仍为v4。
    % schema v11：盲区独立竞争历史、关系版本及接管冲突输出抑制；旧运行态须reset。
    state.schema_version = 11;
    state.options = options;
    state.station_states = make_station_states(station_ids);
    state.link_channels = make_link_channels( ...
        sim_config, station_ids, options);
    state.rx_link_tracks = empty_rx_link_tracks();
    state.platform_link_assoc_db = empty_platform_link_assoc_db();
    state.platform_competition_state = struct();
    state.blind_link_assoc_db = empty_blind_link_assoc_db();
    state.blind_competition_state = struct();
    state.blind_output_state = struct();
    state.blind_tracks_db = empty_blind_tracks_db();
    state.blind_next_id = options.blind_track_id_start;
    state.next_results_save_time = options.result_save_interval_s;
    state.last_results_save_time = 0;

    state.templates = struct( ...
        'station_state', station_state_template(), ...
        'link_track', datalink_track_template(), ...
        'packet', datalink_packet_template(), ...
        'datalink_attribute_report', datalink_attribute_report_template(), ...
        'empty_datalink_attribute_reports', ...
            empty_datalink_attribute_reports(), ...
        'empty_platform_link_assoc_db', empty_platform_link_assoc_db(), ...
        'empty_blind_link_assoc_db', empty_blind_link_assoc_db(), ...
        'empty_blind_tracks_db', empty_blind_tracks_db());
end

function options = normalize_system_fusion_options(sim_config)
% NORMALIZE_SYSTEM_FUSION_OPTIONS 生成经过合法性归一化的体系融合配置。
%
% 职责：
%   先建立一份完整、可直接使用的正式默认配置，再用
%   sim_config.system_fusion中通过类型、维度、有限性和取值范围校验的字段
%   逐项覆盖默认值。这样后续初始化函数不需要反复判断配置字段是否存在。
%
% 输入：
%   sim_config - struct，仿真总配置。主函数已保证它是struct；本函数只读取
%                可选的.system_fusion及其嵌套配置，不修改输入。
%
% 输出：
%   options    - struct，字段完整且数值合法的正式配置，包含数据链调度、
%                队列、保存节拍、平台关联、盲区关联和最佳来源参数。
%
% 归一化规则：
%   1. system_fusion缺失或不是struct时，整体采用正式默认值；
%   2. 既有字段延续安全回退；新增平台竞争参数非法或新旧门限冲突时明确报错；
%   3. M/N窗口分别完成整数校验后，再强制window_m<=window_n；
%   4. 当前盲区运动状态只支持best_source，其他mode不会进入运行状态；
%   5. 本函数不打印警告，也不执行调度；它只产生确定性的配置结果。
    options = struct( ...
        'datalink_interval_s', 1.0, ...
        'default_datalink_latency_s', 8.0, ...
        'queue_margin', 4, ...
        'queue_min_capacity', 12, ...
        'result_save_interval_s', 1.0, ...
        'blind_track_id_start', 20000, ...
        'ground_track_reporting', struct( ...
            'min_warmup_s', 10.0), ...
        'platform_assoc', struct('window_m', 2, 'window_n', 3, ...
            'timeout_s', 5.0, ...
            'direct_recheck_gate_6d', 200.0, ...
            'direct_hard_break_gate_6d', 800.0, ...
            'direct_hard_break_position_m', 10000.0, ...
            'direct_soft_failure_limit', 2), ...
        'blind_assoc', struct('window_m', 2, 'window_n', 3, ...
            'gate_threshold_6d', 200.0, ...
            'member_timeout_s', 5.0, 'track_delete_timeout_s', 10.0, ...
            'direct_recheck_gate_6d', 200.0, ...
            'direct_hard_break_gate_6d', 800.0, ...
            'direct_hard_break_position_m', 10000.0, ...
            'direct_soft_failure_limit', 2), ...
        'blind_state', struct('mode', 'best_source', ...
            'switch_confirm_count', 2, 'switch_score_margin', 0.10));

    options.platform_assoc = normalize_platform_competition_options(options.platform_assoc, struct());
    options.blind_assoc = normalize_blind_competition_options(options.blind_assoc, struct());

    if ~isfield(sim_config, 'system_fusion') || ...
            ~isstruct(sim_config.system_fusion)
        return;
    end
    configured = sim_config.system_fusion;

    options.datalink_interval_s = positive_scalar_field( ...
        configured, 'datalink_interval_s', options.datalink_interval_s);
    options.default_datalink_latency_s = nonnegative_scalar_field( ...
        configured, 'default_datalink_latency_s', ...
        options.default_datalink_latency_s);
    options.queue_margin = nonnegative_integer_field( ...
        configured, 'queue_margin', options.queue_margin);
    options.queue_min_capacity = positive_integer_field( ...
        configured, 'queue_min_capacity', options.queue_min_capacity);
    options.result_save_interval_s = positive_scalar_field( ...
        configured, 'result_save_interval_s', ...
        options.result_save_interval_s);
    options.blind_track_id_start = positive_integer_field( ...
        configured, 'blind_track_id_start', options.blind_track_id_start);

    if isfield(configured, 'ground_track_reporting') && ...
            isstruct(configured.ground_track_reporting)
        source = configured.ground_track_reporting;
        options.ground_track_reporting.min_warmup_s = ...
            nonnegative_scalar_field(source, 'min_warmup_s', ...
            options.ground_track_reporting.min_warmup_s);
    end

    if isfield(configured, 'platform_assoc') && ...
            isstruct(configured.platform_assoc)
        source = configured.platform_assoc;
        options.platform_assoc.window_n = positive_integer_field( ...
            source, 'window_n', options.platform_assoc.window_n);
        options.platform_assoc.window_m = positive_integer_field( ...
            source, 'window_m', options.platform_assoc.window_m);
        options.platform_assoc.window_m = min( ...
            options.platform_assoc.window_m, options.platform_assoc.window_n);
        options.platform_assoc.timeout_s = positive_scalar_field( ...
            source, 'timeout_s', options.platform_assoc.timeout_s);
        options.platform_assoc.direct_recheck_gate_6d = positive_scalar_field( ...
            source, 'direct_recheck_gate_6d', ...
            options.platform_assoc.direct_recheck_gate_6d);
        options.platform_assoc.direct_hard_break_gate_6d = ...
            positive_scalar_field(source, 'direct_hard_break_gate_6d', ...
            options.platform_assoc.direct_hard_break_gate_6d);
        options.platform_assoc.direct_hard_break_gate_6d = max( ...
            options.platform_assoc.direct_hard_break_gate_6d, ...
            options.platform_assoc.direct_recheck_gate_6d);
        options.platform_assoc.direct_hard_break_position_m = ...
            positive_scalar_field(source, 'direct_hard_break_position_m', ...
            options.platform_assoc.direct_hard_break_position_m);
        options.platform_assoc.direct_soft_failure_limit = ...
            positive_integer_field(source, 'direct_soft_failure_limit', ...
            options.platform_assoc.direct_soft_failure_limit);
        options.platform_assoc = normalize_platform_competition_options(options.platform_assoc, source);
    end

    if isfield(configured, 'blind_assoc') && ...
            isstruct(configured.blind_assoc)
        source = configured.blind_assoc;
        options.blind_assoc.window_n = positive_integer_field( ...
            source, 'window_n', options.blind_assoc.window_n);
        options.blind_assoc.window_m = positive_integer_field( ...
            source, 'window_m', options.blind_assoc.window_m);
        options.blind_assoc.window_m = min( ...
            options.blind_assoc.window_m, options.blind_assoc.window_n);
        options.blind_assoc.gate_threshold_6d = positive_scalar_field( ...
            source, 'gate_threshold_6d', ...
            options.blind_assoc.gate_threshold_6d);
        options.blind_assoc.member_timeout_s = positive_scalar_field( ...
            source, 'member_timeout_s', ...
            options.blind_assoc.member_timeout_s);
        options.blind_assoc.track_delete_timeout_s = positive_scalar_field( ...
            source, 'track_delete_timeout_s', ...
            options.blind_assoc.track_delete_timeout_s);
        options.blind_assoc.direct_recheck_gate_6d = positive_scalar_field( ...
            source, 'direct_recheck_gate_6d', ...
            options.blind_assoc.direct_recheck_gate_6d);
        options.blind_assoc.direct_hard_break_gate_6d = ...
            positive_scalar_field(source, 'direct_hard_break_gate_6d', ...
            options.blind_assoc.direct_hard_break_gate_6d);
        options.blind_assoc.direct_hard_break_gate_6d = max( ...
            options.blind_assoc.direct_hard_break_gate_6d, ...
            options.blind_assoc.direct_recheck_gate_6d);
        options.blind_assoc.direct_hard_break_position_m = ...
            positive_scalar_field(source, 'direct_hard_break_position_m', ...
            options.blind_assoc.direct_hard_break_position_m);
        options.blind_assoc.direct_soft_failure_limit = ...
            positive_integer_field(source, 'direct_soft_failure_limit', ...
            options.blind_assoc.direct_soft_failure_limit);
        options.blind_assoc = normalize_blind_competition_options(options.blind_assoc, source);
    end

    if isfield(configured, 'blind_state') && ...
            isstruct(configured.blind_state)
        source = configured.blind_state;
        if isfield(source, 'mode') && ...
                strcmpi(char(string(source.mode)), 'best_source')
            options.blind_state.mode = 'best_source';
        end
        options.blind_state.switch_confirm_count = positive_integer_field( ...
            source, 'switch_confirm_count', ...
            options.blind_state.switch_confirm_count);
        options.blind_state.switch_score_margin = nonnegative_scalar_field( ...
            source, 'switch_score_margin', ...
            options.blind_state.switch_score_margin);
    end
end

function station_ids = configured_station_ids(sim_config)
% CONFIGURED_STATION_IDS 提取并严格校验全部地面雷达站编号。
%
% 职责：
%   从sim_config.ground_radars中按配置顺序提取.id，并保证这些编号可以安全
%   用作跨链复合身份(station_id, station_track_id)的第一部分。
%
% 输入：
%   sim_config  - struct，仿真总配置。
%
% 输出：
%   station_ids - 1×N double行向量，顺序与ground_radars结构数组完全一致；
%                 未配置地面雷达站时返回1×0空数值向量。
%
% 严格校验：
%   - ground_radars非空时必须是struct数组且每个元素都含id；
%   - 每个id必须是有限正整数；
%   - 所有id必须唯一，但不要求连续，也不要求从1开始。
%
% 错误策略：
%   站号决定账本身份，无法安全回退或自动改号，因此非法结构、非法站号或
%   重复站号均直接抛出带稳定identifier的错误，禁止静默修复。
    station_ids = zeros(1, 0);
    if ~isfield(sim_config, 'ground_radars') || isempty(sim_config.ground_radars)
        return;
    end
    if ~isstruct(sim_config.ground_radars) || ...
            ~all(isfield(sim_config.ground_radars, 'id'))
        error('init_system_fusion_state:InvalidStationConfig', ...
            'sim_config.ground_radars必须为含id字段的struct数组。');
    end
    station_ids = double([sim_config.ground_radars.id]);
    valid = isfinite(station_ids) & station_ids >= 1 & ...
        abs(station_ids - round(station_ids)) < 1e-9;
    if ~all(valid)
        error('init_system_fusion_state:InvalidStationId', ...
            '所有地面雷达站id必须为正整数。');
    end
    station_ids = round(station_ids);
    if numel(unique(station_ids)) ~= numel(station_ids)
        error('init_system_fusion_state:DuplicateStationId', ...
            '地面雷达站id必须唯一。');
    end
end

function station_states = make_station_states(station_ids)
% MAKE_STATION_STATES 为每个雷达站创建一份彼此隔离的跟踪状态。
%
% 输入：
%   station_ids    - 1×N合法站号向量，通常来自configured_station_ids。
%
% 输出：
%   station_states - N×1 struct数组。每个元素具有完全相同的字段，但拥有
%                    独立tracks_db、next_track_id和量测时间状态。
%
% 关键约束：
%   输出按输入站号顺序排列；station_id写入真实站号而不是数组下标。
%   每站next_track_id由模板初始化为1，阶段B已将其用于正式独立批号池。
%   本函数只分配空状态，不创建任何目标航迹。
    station_states = repmat(station_state_template(), numel(station_ids), 1);
    for index = 1:numel(station_ids)
        station_states(index).station_id = station_ids(index);
    end
end

function template = station_state_template()
% STATION_STATE_TEMPLATE 返回一条站级跟踪状态的标准模板。
%
% 输出：
%   template - 1×1 struct，字段含义如下：
%              .station_id            尚未绑定真实站号时使用0占位；
%              .tracks_db             本站独立航迹库，初始为空；
%              .next_track_id         本站下一批号，正式初始值为1；
%              .last_measurement_time 最近已处理量测时刻(s)，未知为NaN。
%
% 使用说明：
%   make_station_states通过repmat复制该模板，再逐元素写入station_id。
%   后续新增站级运行字段时，应首先修改本模板并同步更新阶段A/B状态测试。
    template = struct( ...
        'station_id', 0, ...
        'tracks_db', struct([]), ...
        'next_track_id', 1, ...
        'last_measurement_time', NaN);
end

function channels = make_link_channels(sim_config, station_ids, options)
% MAKE_LINK_CHANNELS 为每个雷达站创建独立数据链通道和环形队列。
%
% 输入：
%   sim_config  - struct，提供ground_radars(i).params.datalink_latency；
%   station_ids - 1×N站号向量，必须与ground_radars按相同顺序一一对应；
%   options     - normalize_system_fusion_options生成的合法正式配置。
%
% 输出：
%   channels    - N×1 struct数组，每站一条独立链路。链路之间不共享发送
%                 时钟、报文序号、时延队列或收发统计。
%
% 初始化步骤：
%   1. 读取本站合法时延；缺失或非法时使用default_datalink_latency_s；
%   2. 根据“在途报文数+安全余量”计算本站队列容量；
%   3. 首次发送时刻设为一个完整发送间隔，而不是仿真时刻0；
%   4. 为本站创建按公式确定初始容量的空环形队列；阶段C运行时允许扩容。
%
% 队列容量：
%   max(queue_min_capacity,
%       ceil(latency/datalink_interval_s)+queue_margin)
%
% 本函数只初始化链路状态；阶段C的run_system_fusion负责实际打包、入队、
% 扩容、到达、稳定排序和消费。
    channels = repmat(link_channel_template(), numel(station_ids), 1);
    for index = 1:numel(station_ids)
        latency = station_latency(sim_config, index, ...
            options.default_datalink_latency_s);
        capacity = max(options.queue_min_capacity, ...
            ceil(latency / options.datalink_interval_s) + ...
            options.queue_margin);
        channels(index).station_id = station_ids(index);
        channels(index).next_tx_time = options.datalink_interval_s;
        channels(index).interval = options.datalink_interval_s;
        channels(index).latency = latency;
        channels(index).queue = empty_packet_queue(capacity);
    end
end

function template = link_channel_template()
% LINK_CHANNEL_TEMPLATE 返回一条独立数据链通道的标准模板。
%
% 输出：
%   template - 1×1 struct，包含站号、下一发送时刻、本站独立序号、发送
%              间隔、链路时延、环形队列以及发送/接收/丢包/峰值深度统计。
%
% 占位值说明：
%   station_id=0和next_tx_time=NaN表示模板尚未绑定具体雷达站；interval=1
%   与latency=8是可读默认占位值，make_link_channels会用归一化配置覆盖；
%   queue暂以容量1构造，也会在绑定具体链路时替换为按公式计算的真实容量。
%
% 维护约束：
%   新增链路统计字段时，应在此统一给出初始值，避免不同雷达站产生异构
%   struct而导致MATLAB结构数组赋值失败。tx_sequence=0表示尚未发送；阶段C
%   在每次打包前先递增，因此正式首包sequence_number=1。
    template = struct( ...
        'station_id', 0, ...
        'next_tx_time', NaN, ...
        'tx_sequence', 0, ...
        'interval', 1.0, ...
        'latency', 8.0, ...
        'queue', empty_packet_queue(1), ...
        'sent_count', 0, ...
        'received_count', 0, ...
        'drop_count', 0, ...
        'max_queue_depth', 0);
end

function queue = empty_packet_queue(capacity)
% EMPTY_PACKET_QUEUE 创建指定容量的空环形报文队列。
%
% 输入：
%   capacity - 正整数，队列可同时保存的完整报文数量。调用者负责根据链路
%              时延、发送间隔、最小容量和安全余量计算并保证其合法。
%
% 输出：
%   queue    - 1×1 struct：
%              .buffer   1×capacity cell，保存完整报文struct；
%              .head     下一条待读位置，初始为1；
%              .tail     下一条待写位置，初始为1；
%              .count    当前有效报文数，初始为0；
%              .capacity 当前容量，阶段C运行时允许按两倍增长。
%
% 约定：
%   head/tail采用MATLAB的1基索引。空队列时二者均为1，但不能仅凭
%   head==tail判断空/满，必须同时使用count。阶段C入队/出队函数维护这些
%   字段的一致性；满队列先扩容，只有未来明确增加工程硬上限并实际丢包时
%   才允许增加所属链路的drop_count。
    queue = struct( ...
        'buffer', {cell(1, capacity)}, ...
        'head', 1, ...
        'tail', 1, ...
        'count', 0, ...
        'capacity', capacity);
end

function latency = station_latency(sim_config, index, default_latency)
% STATION_LATENCY 读取指定雷达站的数据链时延并提供安全回退。
%
% 输入：
%   sim_config      - struct，含ground_radars结构数组；
%   index           - ground_radars中的数组下标，不是station_id；
%   default_latency - 非负默认时延(s)，来自归一化正式配置。
%
% 输出：
%   latency         - 有限非负double标量，单位s。
%
% 读取规则：
%   只有params是struct，且params.datalink_latency为有限、数值、标量、
%   非负值时才采用本站配置；其他情况统一返回default_latency。
%
% 注意：
%   本函数中的index仅用于访问与station_ids同序的配置数组，绝不能作为
%   雷达站身份写入报文或账本。真实身份始终来自ground_radars(index).id。
    latency = default_latency;
    radar = sim_config.ground_radars(index);
    if isfield(radar, 'params') && isstruct(radar.params) && ...
            isfield(radar.params, 'datalink_latency') && ...
            isnumeric(radar.params.datalink_latency) && ...
            isscalar(radar.params.datalink_latency) && ...
            isfinite(radar.params.datalink_latency) && ...
            radar.params.datalink_latency >= 0
        latency = double(radar.params.datalink_latency);
    end
end

function template = datalink_track_template()
% DATALINK_TRACK_TEMPLATE 返回一条正式数据链航迹的字段模板。
%
% 输出：
%   template - 1×1 struct，表示一个雷达站在一份报文中发送的一条站级
%              航迹。位置采用WGS-84经纬高，运动采用速率/航向/俯仰，
%              属性保留发送雷达站的原始上报值。
%
% 关键字段语义：
%   .id             目标在发送雷达站航迹库中的station_track_id；
%   .time           航迹物理状态时刻(s)，不是报文到达时刻；
%   .lon/.lat       WGS-84经纬度(deg)；
%   .alt            WGS-84椭球高(m)；
%   .speed          三维速率(m/s)；
%   .heading        航向角(deg)，北为0°并顺时针增加；
%   .pitch          俯仰角(deg)，上升为正；
%   .rcs            原始RCS，缺失时为-1；
%   .type_code      原始类型码，缺失时为-1；
%   .friendfoe      原始敌我分类码，缺失时为-1；
%   .military       原始军民属性码，缺失时为-1；
%   .target_id_true 仿真离线评估探针，缺失时为-1。
%
% 正式约束：
%   模板故意不含sensor_batch_id和local_track_id。数据链目标批号就是.id，
%   其全局身份由报文头station_id与本字段id共同组成。target_id_true不得
%   参与任何在线关联、去重、批号绑定、来源选择或属性修正。
    template = struct( ...
        'id', 0, ...
        'time', NaN, ...
        'lon', NaN, ...
        'lat', NaN, ...
        'alt', NaN, ...
        'speed', NaN, ...
        'heading', NaN, ...
        'pitch', NaN, ...
        'rcs', -1, ...
        'type_code', -1, ...
        'friendfoe', -1, ...
        'military', -1, ...
        'target_id_true', -1);
end

function packet = datalink_packet_template()
% DATALINK_PACKET_TEMPLATE 返回一份正式站级数据链报文模板。
%
% 输出：
%   packet - 1×1 struct，包含报文协议版本、发送站身份、本站独立序号、
%            采样/到达双时间戳和本站站级航迹数组。
%
% 字段语义：
%   .schema_version  当前正式协议版本4；字段语义不兼容变化时必须升级；
%   .station_id      发送雷达站真实编号；0表示模板尚未绑定具体站；
%   .sequence_number 本站链路独立序号；不同站允许出现相同序号；
%   .sample_time     本包状态快照的物理采样时刻(s)；
%   .arrival_time    加入链路时延后允许接收的仿真时刻(s)；
%   .tracks          0×1或N×1正式站级航迹结构数组。
%
% 初始化约定：
%   tracks必须以datalink_track_template预声明为空结构体数组，而不是普通[]，
%   从而保证空报文和非空报文的字段schema一致。阶段C发送时应复制模板后
%   填值，不能在不同雷达站中临时拼出字段不一致的报文。
    packet = struct( ...
        'schema_version', 4, ...
        'station_id', 0, ...
        'sequence_number', 0, ...
        'sample_time', NaN, ...
        'arrival_time', NaN, ...
        'tracks', repmat(datalink_track_template(), 0, 1));
end

function reports = empty_datalink_attribute_reports()
% EMPTY_DATALINK_ATTRIBUTE_REPORTS 创建类型稳定的空原始属性报告数组。
%
% 输出：
%   reports - 0×1 struct数组，字段与datalink_attribute_report_template
%             完全一致。
%
% 用途：
%   作为system_tracks.datalink_attribute_reports、盲区航迹属性列表和正式
%   状态模板的统一空值。使用0×1结构数组可保证后续纵向追加报告和体系航迹
%   拼接时类型稳定，避免使用无字段[]造成dissimilar structures错误。
    reports = repmat(datalink_attribute_report_template(), 0, 1);
end

function report = datalink_attribute_report_template()
% DATALINK_ATTRIBUTE_REPORT_TEMPLATE 返回一条逐站原始属性报告模板。
%
% 输出：
%   report - 1×1 struct，描述某条体系航迹从某一雷达站数据链获得的最新
%            原始属性及其来源身份、时间和累计关联信息。
%
% 身份字段：
%   .station_id/.station_track_id共同确定原始报告来源；.station_name和
%   .source用于人读、显示和下游识别，不得反向解析替代数值复合键。
%
% 时间字段：
%   .sample_time是属性在发送端对应的物理采样时刻；.last_rx_time是本模块
%   最近收到该报告的接收时刻。链路有时延时二者不同，不能混用。
%
% 属性策略：
%   .rcs/.type_code/.friendfoe/.military保存该站未经体系决策的原始值；
%   缺失数值使用-1。体系层只按站列举，不做投票、
%   平均、中位数或来源间覆盖，由综合识别模块自行利用这些原始报告。
    report = struct( ...
        'station_id', 0, ...
        'station_name', '', ...
        'station_track_id', 0, ...
        'source', '', ...
        'sample_time', NaN, ...
        'last_rx_time', NaN, ...
        'association_count', 0, ...
        'rcs', -1, ...
        'type_code', -1, ...
        'friendfoe', -1, ...
        'military', -1);
end

function tracks = empty_rx_link_tracks()
% EMPTY_RX_LINK_TRACKS 创建类型稳定的数据链接收端航迹空缓存。
%
% 输出：
%   tracks - 0×1 struct数组。后续每个元素代表一个唯一数据链成员，必须以
%            (station_id, station_track_id)作为查找和更新键。
%
% 状态与时间：
%   .pos_ecef/.vel_ecef/.cov是解包并重构后的ECEF状态；.sample_time用于
%   历史对齐和盲推，.last_rx_time用于通信新鲜度与超时清理；
%   .last_sequence_number用于识别重复、旧序或乱序报文。
%   .blind_track_id是阶段E盲区关联结果的只读镜像：成员尚未归属盲区体系
%   航迹时为NaN，形成候选或确认归属后写相应20000+体系ID。权威归属始终
%   位于blind_link_assoc_db，不能只读取本镜像作在线决策。该ID与每站从1
%   开始的station_track_id严格分离，多个跨站成员可以共享同一blind_track_id。
%
% 属性与统计：
%   原始rcs/type_code/friendfoe/military随成员独立保存；
%   datalink_rx_count累计收到该成员的报文次数。target_id_true仍只允许进入
%   离线评估，不能参与接收缓存合并或在线身份判断。
%
% 设计边界：
%   不同雷达站可以同时存在station_track_id=1，因此禁止仅按数值批号覆盖
%   缓存。阶段B运行代码已通过复合键查找；后续阶段C/D必须延续该约束，
%   且不得从source字符串猜测站号。
    tracks = repmat(struct( ...
        'station_id', 0, ...
        'station_track_id', 0, ...
        'sample_time', NaN, ...
        'last_rx_time', NaN, ...
        'last_sequence_number', 0, ...
        'blind_track_id', NaN, ...
        'pos_ecef', [NaN NaN NaN], ...
        'vel_ecef', [NaN NaN NaN], ...
        'cov', nan(6), ...
        'source', '', ...
        'rcs', -1, ...
        'type_code', -1, ...
        'friendfoe', -1, ...
        'military', -1, ...
        'datalink_rx_count', 0, ...
        'target_id_true', -1), 0, 1);
end

function entries = empty_platform_link_assoc_db()
% EMPTY_PLATFORM_LINK_ASSOC_DB 创建平台航迹—数据链航迹关联账本空数组。
%
% 输出：
%   entries - 0×1 struct数组；每条记录表示某个数据链成员与某个平台航迹
%             之间的一项候选或已确认关联假设。
%
% 复合身份与多链原则：
%   数据链侧必须用(station_id, station_track_id)唯一标识，平台侧使用
%   platform_id。同一个platform_id允许同时存在多个不同雷达站的确认条目，
%   这是后续支持“多条数据链共同贡献同一平台目标”的基础。
%
% M/N、生命周期与确认直分配健康字段：
%   .window/.window_ptr维护关联命中滑窗；.confirmed表示是否达到M/N确认；
%   .last_update_time用于账本处理超时，.last_sample_time记录最近命中报文的
%   物理时刻，.association_count累计成功关联次数。health_state及其复核、
%   打破字段只约束已确认直分配，不改变首次M/N确认门限和Hungarian候选选择。
%
% 注意：
%   模板窗口长度为正式默认N=3。若后续允许运行期采用其他N，应在建立实际
%   条目时按options.platform_assoc.window_n重建窗口，不能盲目沿用模板长度。
    entries = repmat(struct( ...
        'station_id', 0, ...
        'station_track_id', 0, ...
        'platform_id', 0, ...
        'window', false(1, 3), ...
        'window_ptr', 1, ...
        'confirmed', false, ...
        'last_update_time', NaN, ...
        'last_sample_time', NaN, ...
        'association_count', 0, ...
        'health_state', 'tentative', ...
        'consecutive_validation_failures', 0, ...
        'last_validation_time', NaN, ...
        'last_valid_time', NaN, ...
        'last_validation_d2', NaN, ...
        'last_position_gap_m', NaN, ...
        'last_break_time', NaN, ...
        'last_break_reason', '', ...
        'direct_break_count', 0, 'relation_epoch', 0, ...
        'confirmation_reason', ''), 0, 1);
end

function entries = empty_blind_link_assoc_db()
% EMPTY_BLIND_LINK_ASSOC_DB 创建数据链成员—盲区体系航迹关联账本空数组。
%
% 输出：
%   entries - 0×1 struct数组；每条记录描述一个站级数据链成员是否属于某条
%             去重后的blind_track_id，以及该归属假设的确认和时间状态。
%
% 与平台账本的区别：
%   platform_link_assoc_db的右端是平台级航迹；本账本的右端是体系级模块自己
%   维护的盲区航迹。二者不能共用confirmed或超时状态，否则平台关联失败会
%   错误破坏盲区跨链成员关系。
%
% 字段约定：
%   station_id/station_track_id是成员复合键；blind_track_id是盲区体系ID；
%   window/window_ptr/confirmed用于M/N归属确认；两个时间字段分别记录处理
%   时刻和物理采样时刻；association_count累计成功归属次数。health_state及
%   direct复核字段管理健康解除；relation_epoch隔离连续竞争证据，
%   confirmation_reason区分首次确认/换配。首次聚类和M/N口径保持原定义。
%
% 注意：
%   默认窗口长度为3。后续使用非默认blind_assoc.window_n时，实际条目必须
%   按归一化配置创建相应长度的逻辑窗口。
    entries = repmat(struct( ...
        'station_id', 0, ...
        'station_track_id', 0, ...
        'blind_track_id', 0, ...
        'window', false(1, 3), ...
        'window_ptr', 1, ...
        'confirmed', false, ...
        'last_update_time', NaN, ...
        'last_sample_time', NaN, ...
        'association_count', 0, ...
        'health_state', 'tentative', ...
        'consecutive_validation_failures', 0, ...
        'last_validation_time', NaN, ...
        'last_valid_time', NaN, ...
        'last_validation_d2', NaN, ...
        'last_position_gap_m', NaN, ...
        'last_break_time', NaN, ...
        'last_break_reason', '', ...
        'direct_break_count', 0, 'relation_epoch', 0, ...
        'confirmation_reason', ''), 0, 1);
end

function tracks = empty_blind_tracks_db()
% EMPTY_BLIND_TRACKS_DB 创建去重后的盲区体系航迹库空数组。
%
% 输出：
%   tracks - 0×1 struct数组。每个非空元素代表一个可以对外输出的唯一盲区
%            目标，而不是某一个雷达站的单独数据链航迹。
%
% 运动状态策略：
%   当前正式方案不执行CI或跨站状态平均。.state和.cov完整采用一个最佳来源
%   成员；primary_station_id/primary_station_track_id标识该来源；
%   primary_since_time、primary_score配合连续确认次数和评分裕量实现切换滞回。
%   candidate_primary_*保存尚未满足连续次数的候选来源，primary_switch_count
%   累计实际切换次数；评分只使用数据链可见的物理采样年龄，不读取雷达站
%   位置、原始量测或仿真真值。ever_confirmed区分从未建立的候选航迹与暂时
%   失去全部活动成员的滑行航迹。
%
% 多来源保留：
%   .members列出全部已归属的数据链成员；.contributing_sources提供可读来源
%   列表；.datalink_attribute_reports逐站保留未经投票、平均或覆盖的原始属性。
%
% 平台移交：
%   .platform_owned=true表示平台航迹已经稳定接管，此时可抑制该盲区航迹的
%   对外输出，但不应立刻删除内部成员；.platform_id保存接管平台航迹ID，
%   便于目标离开覆盖区后恢复原盲区航迹而不是重新起批。
%   .platform_owned_since_time记录本轮接管起点；.last_platform_support_time记录
%   最近一次双账本确认支持；.handover_count/.recovery_count累计接管和恢复
%   次数；.ownership_status使用blind/platform/conflict表达当前所有权解释。
%   阶段F只在相同复合成员同时获得盲区与平台确认后接管，候选平台假设不会
%   改变正式所有权；接管期间盲区航迹继续作为不对外发布的影子状态维护。
%
% 编号与评估：
%   .id来自独立blind_next_id编号空间；target_id_true只作离线评估探针。
%   source固定为ground_datalink_fusion，表示体系结果来自地面多数据链聚合。
    tracks = repmat(struct( ...
        'id', 0, ...
        'time', NaN, ...
        'state', nan(6, 1), ...
        'cov', nan(6), ...
        'status', '', ...
        'source', 'ground_datalink_fusion', ...
        'contributing_sources', {{}}, ...
        'members', empty_blind_members(), ...
        'datalink_attribute_reports', empty_datalink_attribute_reports(), ...
        'primary_station_id', NaN, ...
        'primary_station_track_id', NaN, ...
        'primary_since_time', NaN, ...
        'primary_score', Inf, ...
        'candidate_primary_station_id', NaN, ...
        'candidate_primary_station_track_id', NaN, ...
        'candidate_primary_count', 0, ...
        'primary_switch_count', 0, ...
        'ever_confirmed', false, ...
        'last_update_time', NaN, ...
        'platform_owned', false, ...
        'platform_id', NaN, ...
        'platform_owned_since_time', NaN, ...
        'last_platform_support_time', NaN, ...
        'handover_count', 0, ...
        'recovery_count', 0, ...
        'ownership_status', 'blind', ...
        'target_id_true', -1), 0, 1);
end

function members = empty_blind_members()
% EMPTY_BLIND_MEMBERS 创建盲区体系航迹的数据链成员空列表。
%
% 输出：
%   members - 0×1 struct数组；每个元素只保存成员身份和双时间戳，不复制
%             完整运动状态与属性，完整内容由rx_link_tracks按复合键提供。
%
% 字段语义：
%   .station_id/.station_track_id 是成员唯一身份；
%   .last_sample_time             是最近成员状态的物理采样时刻(s)；
%   .last_rx_time                 是最近收到该成员报文的接收时刻(s)。
%
% 生命周期：
%   阶段E按member_timeout_s清理长期失联成员。成员列表只列出当前已通过
%   盲区M/N确认且未超时的贡献来源；候选归属保存在blind_link_assoc_db中。
%   成员列表为空并不立即删除盲区体系航迹，最终删除还须遵守
%   track_delete_timeout_s，以便短时断链后继续使用原blind_track_id。
    members = repmat(struct( ...
        'station_id', 0, ...
        'station_track_id', 0, ...
        'last_sample_time', NaN, ...
        'last_rx_time', NaN), 0, 1);
end

function value = positive_scalar_field(source, field_name, default_value)
% POSITIVE_SCALAR_FIELD 读取有限正数配置字段，非法时返回默认值。
%
% 输入：
%   source        - struct，待查询的某一级配置；
%   field_name    - 字段名，char或可用于动态字段访问的名称；
%   default_value - 字段缺失或非法时返回的既定默认值。
%
% 输出：
%   value         - 合法字段的double值，或原default_value。
%
% 合法条件：
%   候选值必须同时满足numeric、scalar、finite和>0。函数不截断、不取绝对值，
%   也不对非法值报错，从而实现“单字段安全回退且不影响其他配置”的策略。
    value = default_value;
    if isfield(source, field_name)
        candidate = source.(field_name);
        if isnumeric(candidate) && isscalar(candidate) && ...
                isfinite(candidate) && candidate > 0
            value = double(candidate);
        end
    end
end

function value = nonnegative_scalar_field(source, field_name, default_value)
% NONNEGATIVE_SCALAR_FIELD 读取有限非负数配置字段，非法时返回默认值。
%
% 输入：
%   source        - struct，待查询配置；
%   field_name    - 动态字段名；
%   default_value - 缺失或非法时的回退值。
%
% 输出：
%   value         - 合法候选的double值，或原default_value。
%
% 与positive_scalar_field的区别：
%   本函数允许0，适用于链路零时延、队列零额外余量或最佳来源零评分裕量等
%   具有明确“关闭/无延迟”语义的配置；负数、NaN、Inf、向量和非数值均拒绝。
    value = default_value;
    if isfield(source, field_name)
        candidate = source.(field_name);
        if isnumeric(candidate) && isscalar(candidate) && ...
                isfinite(candidate) && candidate >= 0
            value = double(candidate);
        end
    end
end

function value = positive_integer_field(source, field_name, default_value)
% POSITIVE_INTEGER_FIELD 读取有限正整数配置字段，非法时返回默认值。
%
% 输入：
%   source        - struct，待查询配置；
%   field_name    - 动态字段名；
%   default_value - 缺失或非法时的正整数默认值。
%
% 输出：
%   value         - 合法候选经double转换和round规范后的正整数，或默认值。
%
% 合法条件：
%   候选必须是有限数值标量、>=1，并在1e-9容差内等于其最近整数。
%   该容差用于吸收浮点表示误差，不用于把1.2等非整数配置强行四舍五入。
%   本函数用于队列容量、M/N窗口长度、切换确认次数和批号起始值等离散量。
    value = default_value;
    if isfield(source, field_name)
        candidate = source.(field_name);
        if isnumeric(candidate) && isscalar(candidate) && ...
                isfinite(candidate) && candidate >= 1 && ...
                abs(candidate - round(candidate)) < 1e-9
            value = round(double(candidate));
        end
    end
end

function value = nonnegative_integer_field(source, field_name, default_value)
% NONNEGATIVE_INTEGER_FIELD 读取有限非负整数配置字段，非法时返回默认值。
%
% 输入：
%   source        - struct，待查询配置；
%   field_name    - 动态字段名；
%   default_value - 缺失或非法时的非负整数默认值。
%
% 输出：
%   value         - 合法候选经double转换和round规范后的非负整数，或默认值。
%
% 合法条件及用途：
%   候选必须是有限数值标量、>=0，并在1e-9容差内为整数。与正整数读取函数
%   相比，本函数允许0，当前主要用于queue_margin；0表示不增加额外安全包数，
%   但队列仍受queue_min_capacity和在途报文估算共同保护。
    value = default_value;
    if isfield(source, field_name)
        candidate = source.(field_name);
        if isnumeric(candidate) && isscalar(candidate) && ...
                isfinite(candidate) && candidate >= 0 && ...
                abs(candidate - round(candidate)) < 1e-9
            value = round(double(candidate));
        end
    end
end
