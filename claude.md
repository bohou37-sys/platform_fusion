# claude.md — 空域仿真与多传感器融合追踪 (项目参考文档)

## 2026-09-21 平台三维默认真值对照与逐段起点标注

- `T2TA_platform_tracks_analyze.m` 的新建三维窗口默认勾选平台父项、当前平台、“分段展示真值”，以及全部相关真实航迹；数据链实际/应关联对照、完整背景、错联、载机和雷达位置初始关闭，仍可独立手动开启。空真实航迹集合保持未选且禁用；复用已打开窗口时保留用户现有选择。
- 平台分段线继续按真值身份合并绘制，同一身份再次出现保持同色；起点标记按每个连续段创建，涵盖真值回切、缺测和坏坐标之后的首个有效位置。文字仅为 `T8` 等真值编号，不加平台前缀；真值缺失如实显示“真值未知”。实际真实航迹原有“真值 T8”标记保留，两类标签可区分。
- 每段起点的空心圆、同色虚点引线与标签复用现有屏幕投影避让；旋转、缩放及显隐后合并重排。三者统一加入平台分段图层，关闭分段模式或平台父项时同步隐藏；文字和引线不参与轨迹取景范围，不移动原始数据点。
- MATLAB Code Analyzer 对主文件及两份调整后的测试均为0条消息；`test_t2ta_platform_3d_viewer`、`test_t2ta_platform_reference_tracks`、`test_t2ta_platform_tracks_analyze` 三组回归通过，覆盖默认图层、T11→T12→T11的三个独立标记、引线锚点、父子显隐、手动开启数据链对照、缓存及计时器释放。场景数据比较排除MATLAB首次UI主题初始化可改变的纯显示RGB，原日志和几何字段仍须完全相等。
- 只读当前正式日志实测：P1的299个位置样本生成1个分段起点，默认显示4条相关真实航迹；P22的298个样本生成5个分段起点，默认显示7条相关真实航迹。逐一核验起点坐标/文字，检查默认与旋转视角的窗口截图，旋转后引线仍锚定原始平台样本。
- 本次只调整离线展示，不改体系关联融合、日志字段或仿真结果，无需重新仿真。修改前原件、源文件SHA256、测试日志与只读实测预览保存在 `D:/CodeStation/Matlab/Master/new_beginning/_codex_work/platform_truth_labels_20260921`。

## 2026-09-21 接收端完整逐帧耗时与阶段展示

- `run_system_fusion.m` 新增每个处理步的 `t2tf_frame_metrics`。计时覆盖平台历史缓存维护、到期报文收集、全部报文解包/坐标转换/协方差重构/历史查找、平台关联、接收缓存维护、盲区关联/聚类/状态管理、平台接管/贡献更新、体系输出组装、运行期内存评估与诊断及日志元数据封装。没有新报文、空心跳、无历史平台快照的步骤也逐帧记录。
- 接收端范围与仿真输入端明确分开：地面站量测处理/航迹生成/发送与链路等待模拟、初始化不在运行期接收端统计中。历史缓存和后续连续接收端秒表分段累计，保存日志的实际磁盘I/O在停止总计时后执行；绘图在离线脚本中执行。记录计时值自身的观察开销不计入被测区间。
- 五个互斥阶段字段为 `input_ms / packet_ms / blind_ms / output_ms / diagnostic_ms`，其和等于 `total_ms`。`blind_ms` 同时包含接收缓存/平台账本清理；其他内存诊断按实际所在处理区间计入，末尾独立诊断计入 `diagnostic_ms`。原逐包 `algo_time_ms` 仍为逐包平台关联局部计时，已包含于 `packet_ms`，不得重复加到总量。
- 逐帧记录同时包含 `time/frame_index/packet_count/station_ids/target_count/platform_count/blind_count/published_blind_count`。同一帧多站报文统一计时一次；接管和盲区公共处理不分摊重复写入各站。可选第三返回值新增只读 `frame_timing`，不参与在线决策。
- 新变量 `t2tf_frame_metrics` 与元数据 `t2tf_frame_timing_meta`（schema 1）随现有 `results/t2tf_metrics_log.mat` 集中保存；既有逐包变量、字段含义和指标schema 6不变。重置清空旧轮数据，保留既有末帧刷新，并覆盖零时长仿真的唯一完整帧。内存封装与磁盘写入拆为独立局部函数，不新增逐帧写盘。
- `analyze_algorithm_time.m` 默认显示“每帧总耗时”，另设“阶段耗时”和“分站单包关联耗时”。摘要只展示平均值和最大值，移除全部95百分位计算、命令行和图例；主摘要分全部帧、有新报文帧、无新报文帧，阶段占比按累计耗时计算。旧日志仅显示分站局部指标并提示重新仿真，不补算缺失总量；损坏的逐帧字段或阶段不守恒会报错。
- 验证：新增逐帧计时边界和展示兼容两项测试；覆盖多站同帧、空包、无包、无历史、末帧/reset、嵌套计时不重复、单帧和新旧日志、损坏数据拒绝。相同固定输入22帧体系输出与修改前逐帧完全一致；隔离副本在写盘处加入250 ms延迟，实测墙钟327.351 ms、接收端43.693 ms，确认磁盘延迟在计时之外（仅验证边界，不代表复杂场景性能）。展示脚本静态检查0条消息，图例兼容修复后导出检查正常。
- 回归共8项通过：新增逐帧边界/展示两项，加上既有保护关联、多站独立链路、平台—盲区接管、多站平台关联、同平台三包替换、微观日志接口。最后一项原测试硬编码状态schema 10，在修改前也于同一断言失败；本次仅将其状态schema断言及说明同步为工程当前schema 11，逐包指标仍要求schema 6，修正后通过。
- 原件、校验值、隔离代码、测试与预览位于 `D:/CodeStation/Matlab/Master/new_beginning/_codex_work/frame_timing_20260921`。正式仿真results保持原样；完整耗时曲线须重新仿真后读取。

## 2026-09-21 结果分析入口单文件整理

- 根目录的平台索引分析统一由 `T2TA_platform_tracks_analyze.m` 承载。原 `T2TA_platform_3d_viewer.m` 的三维窗口、图层交互及标注布局函数完整并入主文件，内部入口为局部函数 `show_platform_3d_viewer`；根目录不再保留独立 viewer 文件。历史章节中的旧文件名仅记录当时实现。
- 调用方式仍为 `T2TA_platform_tracks_analyze(mat_file_path, options)`，省略路径时读取本项目 `results/t2tf_micro_log.mat`。从顶部“三维航迹展示”按钮打开所选平台；默认分页选择、独立窗口、每平台场景缓存、已打开窗口唤回、全局/聚焦、树形筛选、同真值对照和计时器释放保持原行为。
- 根目录其余分析程序各为独立用途的入口，保留原文件名；`evaluation/` 内的数据整理函数继续复用。本次不改关联/聚类/航迹管理算法、日志字段或已有仿真结果，不需要重新仿真。
- 两个原来直接调用独立 viewer 的测试改为写入临时夹具、打开正式总览并触发三维按钮。缺坐标对照从日志端构造，覆盖正常读取和绘图路径；没有保留仅供测试的外部展示入口。
- 验证：合并主文件及两份调整后的测试均通过 MATLAB Code Analyzer（0条消息）；`test_t2ta_platform_tracks_analyze`、`test_t2ta_platform_3d_viewer`、`test_t2ta_platform_reference_tracks` 三组既有回归通过，覆盖二维标签/错联纹理、分页/缓存、独立子窗口、图层开关、取景、缺坐标对照及计时器清理。移入的三维函数体和下属函数与原件一致。
- 修改前原件、SHA256与验证日志保存在 `D:/CodeStation/Matlab/Master/new_beginning/_codex_work/analyzer_single_entry_20260921`；部署前再次逐文件校验，避免覆盖其他任务的并行修改。

## 2026-09-21 盲区成员竞争保护与接管冲突输出抑制（当前接口）

本次只调整“数据链成员对已有盲区航迹的归属”及冲突发布策略。新生完整一致性聚类（每站最多一个成员、簇内任意两成员须兼容）、首次2/3确认、最佳来源选择、平台接管与贡献投影规则保持原定义；没有实现专用的合并/拆分类算法。既有成员释放后仍可按原流程重新关联或参与新生聚类。

- 新增盲区专用 `update_blind_weighted_association`、`blind_association_incumbent_weights`、`normalize_blind_competition_options`，与平台策略文件/运行历史独立。默认 `guarded_competition + age`：原始6维马氏距离平方须不超过200，位置差须不超过10 km；仅健康确认边按连续健康采样时长赋权，至少3份样本，50 s从1降到下限0.5。新边权重1，不用真值和残差方差调权。
- 基准保留旧健康关系；全矩阵提议须满足实际旧边改善及逐边损失限制，同一组连续3份本站有效报文通过才原子提交。收益阈值 `min(max(变更旧边数×0.5, 旧成本和×0.1),0.9×旧成本和)`；逐边损失预算 `5+0.6×旧加权成本`。简单同盲区替换须本站未确认新成员连续3包明显胜出，提交后释放旧成员。最多3次额外受限重求解（初始提议与基准各1次），上限后不合格组回退旧基准。
- 提议、等待切换与有效确认关系分开结算。等待不使健康旧关系被普通M/N降级，也不把候选重复送入新生聚类。首次未确认候选沿用M/N；健康复核（软异常连续2次、硬距离平方800、位置10 km）、5 s成员超时及10 s盲区删除仍独立。硬/软失效不能靠权重重新取得准入。
- 所有站共享冻结盲区快照；有效账本提交后统一刷新成员与来源。空心跳中缺失的成员中断持续证据，重复/逆序报文不投票。本站同一步多包只使用最新序号所对应的缓存成员；缺号重计，不把略过包补成证据。50 Hz无新报文步只维护生命周期。
- `system_fusion.blind_assoc.suppress_conflict_output=true` 默认暂停 `ownership_status='conflict'` 的独立盲区输出，包括无所有者和保留旧所有者两类冲突。内部库、成员、状态与超时继续维护；不强行指定平台接管者。冲突解除后，仍有效且无平台所有者的盲区以原ID恢复；平台已接管或已删除的ID不恢复独立输出。隐藏可能暂时损失覆盖，不能把输出数减少当作关联正确率提高。
- 旧模式对照：`blind_assoc.assignment_mode='legacy_direct'`；抑制开关可独立关闭。`same_blind_replacement_enabled`、`replacement_confirm_count`、`switch_confirm_count`、`confirmed_weight_*`、`switch_min_gain_*`、`switch_local_loss_*`、`switch_gain_cap_ratio`、`switch_resolve_max_iterations` 均在盲区配置下独立控制。

接口：体系状态/1 Hz状态诊断 schema **11**；盲区逐事件诊断 schema **2**；外发数据链仍为v4，平台事件/策略契约未改。新增 `blind_competition_state`（分站组、关系版本、健康历史）及纯观察用 `blind_output_state`。盲区账本新增 `relation_epoch/confirmation_reason`。`update_blind_track_bank` 正式调用增加第8输入/第6输出竞争状态、第9输入本站最新报文头；必须跨步保存第6输出。旧7输入接口保留历史直分配兼容行为，不会无状态地伪装成持续保护模式。运行中更改竞争策略需重置，旧schema在线状态不可直接续接；旧日志仍可离线分析。

诊断：`blind_step.competition` 区分原提议、最终提议、旧基准、待审组、成本/权重/票数、保护原因及重求解；`assignments` 是有效确认或空闲端点首次候选，不是待切换提议。默认 `diagnostic_level='summary'` 不记录全部候选矩阵；设置 `matrix` 或 `replay` 保存原始距离、位置差及加权矩阵。`output_suppression` 记录隐藏ID、支持平台/成员、进入/退出时间、持续秒数及恢复/接管/删除原因。

验收记录（2026-09-21）：

- 13项测试套件通过：初始化与默认配置、盲区竞争核心、同盲区替换、盲区库集成、既有多链盲区融合与接管、旧直分配复核、诊断观察器，以及平台竞争/替换核心与入口回归。覆盖等待期间保留旧归属、三份有效报文整组提交、候选不重复新生、释放成员重新路由、空心跳/重复包/合包缺号、运行模式改变需重置、冲突隐藏及原ID恢复。MATLAB静态检查无语法错误，保留原有风格与动态数组提醒。
- 使用此前保存的固定seed101、6目标、90 s、dt=0.02 s共同输入，完成旧模式、仅保护、仅抑制、两项同时启用四组体系入口回放，共18,000步。四组平台关联账本及平台位置/速度/协方差逐帧完全一致；盲区每站一对一检查通过。该输入没有触发盲区换配或接管冲突，相关行为由上述专项场景验证；它不是用户300 s复杂场景的效果评估，不能据此给出正确率提升幅度。
- 四组整体耗时分别为102.52/111.34/105.07/105.40 s（包括观测与结果落盘）；仅保护/合用时每站竞争平均耗时2.15/1.07 ms。单次短场景计时受预热和I/O影响，只作规模参考，不作为普遍性能承诺。
- 基线副本、逐文件SHA256、测试及四组回放均保存在 `D:/CodeStation/Matlab/Master/new_beginning/_codex_work/blind_guarded_20260921`。部署前逐文件校验，避免覆盖其他任务修改；正式仿真结果不覆盖。新策略须从重置后的体系状态开始运行。



## 2026-09-20 同平台三次连续优势替换（当前接口）

默认在`guarded_competition`中增加同平台替换路径：本站已有健康确认关系`A→P`，未确认成员B在门内全局竞争中提议`B→P`，而A没有新去向时，不再一律否决。仅当同一替换连续3份有效本站报文通过审核，才在同一次事务中解除`A→P`并确认`B→P`；前两份继续输出A的旧绑定。释放关系不删除A的接收数据，A可继续参与后续平台/盲区处理。

| 配置字段（`system_fusion.platform_assoc`） | 默认值 | 含义 |
|---|---:|---|
| `same_platform_replacement_enabled` | `true` | 开启同平台单关系替换；关闭时恢复09-19版本禁止健康旧成员无去向的审核 |
| `replacement_confirm_count` | `3` | 同一替换连续有效证据数，独立于复杂交换的`switch_confirm_count` |

具体审核与边界：

- 原始6维马氏距离平方门限仍为200，位置硬门限仍为10 km；先检查原始门限，再给予健康旧边原有`age`/`fixed`权重。新边不继承旧边的健康时长优惠。
- 按同一个平台P比较旧加权成本`C_old=w_A*D(A,P)`与新成本`C_new=D(B,P)`。除整组分配目标严格改善外，`C_old-C_new`还须严格大于既有单边收益门槛`min(max(0.5,0.1*C_old),0.9*C_old)`，参数沿用`switch_min_gain_abs/rel`和`switch_gain_cap_ratio`，没有另加固定距离要求。A无去向不再折算成无限成本。
- 本路径只允许一条旧确认关系发生改变，且B当前在本站没有其他确认平台；复杂组涉及多条旧关系变更/释放时继续沿用原保护审核，不由此路径放宽。其他未改变的旧关系保持原版本。
- 证据身份为“站号、平台号、旧成员及旧关系版本、新成员”。同一报文即使多次求解也最多一票；候选变化、收益不够、成员/平台状态缺失、软异常和采样/序号缺口均不能续接旧票数。重复或逆序包不增加票数。
- 提交范围仅含A的旧关系与`B→P`；同连通组中无关的新候选仍须自行满足首次M/N窗口，不因本次替换被顺带确认。提交后校验同站一对一，跨站独立。
- 软异常连续2次、硬统计量800、超时及平台消失仍独立解除。一次软异常不触发本替换路径。新关系重新累计健康权重，替换释放不混记为健康检查失败。

接口与迁移：体系状态/诊断schema **10**，微事件schema **7**，报文统计schema **6**，`competition_diagnostic.guard_schema_version=2`。组诊断新增`kind`、`required_count`、有限的`release_indices/commit_pairs`以及`replacement_*`身份/代价/收益；微事件记录`switch_kind`、`switch_required_gain`、替换身份及成本。报文诊断新增`replacement_count/released_member_count`，正式确认原因是`same_platform_replacement`，释放原因可查`released_by_same_platform_replacement`。原有候选与正式生效关系仍分别记录。

外发地面报文schema **4**、原始站级日志schema **3**及展示脚本不变。旧日志可继续离线读取；旧在线状态和旧候选证据不得接续到本版，应重置并从仿真开始重新运行。更换开关或次数也须重置状态，策略签名会拒绝运行中变更。真值只用于离线验证，不进入任何替换条件。

验证：新增状态机与正式入口两项测试，连同原加权竞争、组保护、状态、日志、多站和平台—盲区交接共12项MATLAB测试通过。覆盖第三份才提交、前两份保留、弱优势/缺报/候选变化重计、复杂组拦截、同站唯一、跨站独立、无关候选不得提前确认及实际日志身份；正式入口分别验证`age`和固定0.5权重并使用2 s延迟报文。仿真观测与MAT正式结果未被修改，回放效果与整场新仿真验收应分别说明。

- 历史固定矩阵回放1128包/22551事件：关闭新路径逐事件完全复现09-19的guarded+age结果（16857正确、5453错联、241未确认）。启用三包替换后16859正确、5444错联、248未确认，发生1次同平台替换；全程校验同站唯一占用。此输入来自先前保存的300 s仿真，不是最新772包仿真的全场重跑，不据此承诺最新场景正确率或断联改善。
- 本次源代码原件、阶段测试与回放材料保存在`D:/CodeStation/Matlab/Master/new_beginning/_codex_work/same_platform_replacement_20260920`，其中`original`为修改前文件，`source_hashes.json`为原件校验值，`replay_validation`保存此次新旧对照结果；正式results未覆盖。

## 2026-09-19 平台关联切换保护与有限重求解（历史接口）

- 平台默认策略升级为 `guarded_competition`；健康旧关系采用 `age` 权重：至少3份连续健康报文后按采样时长从1降至0.5，50 s达到下限。缺失、采样缺口、软异常或关系版本变化重置历史。当前仅为连续健康时长模型，未引入残差方差稳定性，也不读取真值。
- 拆旧关系审核独立于匹配数量奖励：实际变更旧边总成本下降必须大于 `min(max(变更边数×0.5, 旧边成本和×0.1), 旧边成本和×0.9)`；每条变更旧边的成本增加不得超过 `5+0.6×该旧边成本`。健康旧地面成员不能被竞争直接丢弃。门限使用原始6维马氏距离平方，权重只影响门内比较。
- 不合格组只在本包暂保受保护边，最多额外求解3次；上限后整个不合格连通组回到保留旧关联的基准，独立组仍可提交。只对最终方案更新一次M/N和一次连续切换证据；同组连续3份有效本站报文通过后原子提交，未改变边保留版本。
- 保留软异常2次、硬距离平方800/位置10 km、超时5 s、平台消失的独立解除。重复/逆序包不增加证据，但仍允许生命周期清理；首次2/3仍是既有观测窗口，不能解释为缺报也填零的严格3站包窗口。
- 正式状态/体系诊断schema9，微观日志schema6，报文统计schema5；地面报文schema4和原始站级日志schema3不变。新增权重/健康年龄、原始及最终提议、每轮审核、收益、逐边损失、重求解次数及未建立原因。策略决策参数在一次状态生命周期内固定，更改参数须重置状态。
- 原基线须明确指定 `assignment_mode='weighted_competition', confirmed_weight_mode='fixed', confirmed_cost_weight=0.7`；`legacy_direct`继续可用。旧结果文件没有被改写，展示脚本沿用有效关系字段。
- 300 s既有矩阵回放：基线逐事件精确复现，22551事件中19990个应关联事件保持同一分母；正确16106→16857，正确率80.5703%→84.3272%。全部事件错联6295→5453，未确认150→241，故不能只报告正确率而忽略拒配增加。
- P1～P3四站首次确认后断联24→19段、累计缺失377→243站级采样间隔；正确确认2912→3103、错联71→14，首次等待均24帧。首次正确后“错联或断联”448→257帧，未把连续错联视作正确连续。P7错联17→12、GR2首次正确28→24 s。
- 限度：P3仍13段/208帧缺失，均由关系迁至P17引起（既有同真值重复平台迁移，也有评分支持的错配），最长56帧未改善。P5总体正确666→765，但GR2首次正确63→68 s、最长缺口29→45帧。此配置是本轮有界消融的折中结果，不是普适最优，未宣称消除所有断联。
- 验证完成：10项MATLAB回归全部通过，其中保护状态机覆盖14组行为；包含新默认正式入口、旧weighted/legacy对照、同站唯一占用、跨站独立、平台—盲区交接和日志schema。最终源代码再次回放得到相同16857/5453/241，基线逐事件差异为0。
- 独立输入验证：种子101/202/303，6目标，分别90/60/60 s，dt=0.02 s。从传感器、预处理及正式平台融合生成共同输入，再分别完整运行正式体系入口；未运行GUI、识别、威胁，也未复现旧GUI仿真未保存的原始量测。每种子两策略共用输入、逐帧校验同站一对一。三种子全部完成：101正确1557/1722两策略一致；202正确698/840→763/840、错联115→50、未确认27不变；303正确473/741两策略一致。短场景不能代替300s全场景效果验收。
- 回放与独立输入验证材料保存在 `D:/CodeStation/Matlab/Master/new_beginning/_codex_work/guarded_association_20260919`：`replay_final`、`full_validation_summary.json`、`final_test_batch.log`及输入/源文件哈希。原代码备份存放于同目录的`original_before_install`；正式results与展示脚本未被本次安装覆盖。

## 2026-09-18 平台T2TA加权竞争与连续整组切换（历史接口）

2026-09-18版本的默认平台策略为`weighted_competition`：原始6维距离平方门限200先筛选，健康确认边乘0.7，其余门内边乘1，共同参与全局匹配。同一严格更优替换组连续3份有效本站报文后整组提交；确认前仍为2/3。交换组采用同站一对一事务，跨站可共享平台，真值只用于离线评价。软异常2次、硬距离平方800/位置差10 km、5 s超时及平台消失仍独立处理。`legacy_direct`作为旧策略对照保留。

- 新增`update_platform_weighted_association`和`normalize_platform_competition_options`；正式状态新增`platform_competition_state`、账本关系版本及确认原因。主程序输出只使用提交后的正式账本。
- 微观日志schema 5、报文统计schema 4、体系诊断schema 8；地面报文schema 4及原始站级日志schema 3不变。候选`platform_id`与正式`effective_platform_id`可能不同；新增正式位置/速度/采样时刻，RMSE和三维连线不得串用候选位置。
- 新配置及实际值保存在日志元数据；`diagnostic_level`支持summary、matrix（默认）、replay。后者额外记录状态/协方差用于复算。旧M/N窗口不再承担确认关系的竞争降级，三次连续证据独立记录。
- 已完成矩阵状态机及正式入口新旧策略对照，验证两条/三条交换、独立组、缺报/重复/逆序、门限和健康解除；多站、盲区接管、日志、统计和三维读取回归通过。原P7截图场景未整场重跑，不据此宣称其正确率已提高。
- 详细配置、流程、迁移及测试证据见[实施及验证记录](docs/T2TA_weighted_competition_implementation_20260918.md)。下文旧章节中的平台“确认后优先直分配”描述仅适用于legacy_direct；盲区策略仍沿用既有实现。


> **本文档包含项目的完整架构、编码规范、接口定义与开发进度。**
> **每次代码修改后必须同步更新本文档。**

---

## 36. 2026-07-27 平台融合独立关联分析与结果GUI

- 2026-07-29：雷达/TCAS的ENU、ENT四幅关联分析图已从 `show_platform_fusion_analysis_gui` 页签移出，改由 `show_platform_fusion_radar_tcas_figure` 在普通 MATLAB `figure` 中按2×2布局独立显示；仿真结束且 `showAfterRun=true` 时，分析GUI与该独立图窗分别弹出。
- 不修改 `simulation_gui` 的控件、结果结构和评估页，也不修改体系融合、识别或威胁模块；正式调用仍为原有单输出 `platform_tracks = run_platform_fusion(...)`。平台入口仅在内部使用可选 `frame_info` 诊断，并由 `platform_fusion/` 下的专用函数管理分析会话。
- 平台分析会话独立保存逐量测波门候选数、最优/次优/最终代价、候选航迹ID，以及MDA候选对、冲突簇、精确/贪心求解方式、候选元组和最终选中元组；详细元组默认每1秒保存一次，每航迹保留前6个低代价元组并保证最终元组不丢失。
- `analyze_platform_association_results` 在最后一帧汇总各传感器输入、关联、波门拒绝、MDA拒绝、歧义率、候选数分布、代价间隔、ID切换、航迹碎片和混杂纯度。`target_id_true/rawTruthId` 仅用于离线正确/错误/漏关联评估，不进入在线代价、波门、EKF、起批或航迹管理。
- `platform_fusion_analysis_settings_gui` 是独立的平台分析设置窗口，可控制是否采集、是否在GUI仿真最后一帧后自动弹出分析窗口、是否保存MAT结果、MDA详细采样间隔和每航迹显示元组数；设置通过 MATLAB preferences 保存，不依赖主GUI。
- 最近一次结果由平台模块保存到 `platform_fusion/results/platform_fusion_analysis_latest.mat`；`show_platform_fusion_analysis_gui` 显示平台关联、MDA、ADS-B等分析页签，雷达/TCAS ENU-ENT改由独立2×2 Figure显示。原始量测直接从平台入口收到的雷达、TCAS和ADS-B报告提取，不读取主GUI结果。

## 1. 项目概述

本项目在 MATLAB 环境下开发，模拟机载平台在空域中通过多种异构传感器（雷达、光电/红外、ESM、IFF、ADS-B、TCAS）获取飞行目标信息，经数据预处理、关联融合生成统一航迹，并进行综合识别与威胁评估。

### 1.1 核心原则
- **语言**：MATLAB (`.m` 文件)
- **编程范式**：**纯过程式/函数式**，不使用面向对象 (class/classdef)
- **数据传递**：所有模块间通过 **struct** 结构体传递数据
- **架构**：分层解耦的模块化架构（5层）
- **坐标系基准**：内部统一使用 WGS-84 大地坐标系 / ECEF 地心地固坐标系

---

## 2. 目录结构

```
track/
│
├── claude.md                        # 本文档 (项目参考)
├── PROJECT_WORD_PLAN.md              # 面向其他模块开发者的数据流/接口文档
├── README.MD                        # 开发人员文档
├── simulation_gui.m                 # 仿真主控GUI入口
│
├── config/                          # 配置文件目录
│   ├── default_sim_config.m         # 默认仿真参数配置 (含随机场景默认值)
│   ├── sensor_params.m              # 传感器参数集中配置 (按信源性能参数0611对齐)
│   ├── scenario_target_profiles.m   # 随机场景各类型高度/速度/RCS档案 (GUI可配) ✅
│   └── target_database.m            # 目标型号数据库 (物理参数/RCS/极限飞行信息)
│
├── scenarios/                       # 预定义仿真场景
│   ├── scenario_random_airspace.m   # 随机密集空域场景 (默认, 50~100批+交叉/平行航迹) ✅
│   ├── scenario_crossing_groups20.m # 20目标四横四竖棋盘交叉调试场景 ✅
│   ├── scenario_crossing_close_groups20.m # 20目标双组近距交叉调试场景（独立下拉选项） ✅
│   └── scenario_parallel_separated_groups20.m # 20目标纯平行调试场景（独立下拉选项） ✅
│
├── ground_truth/                    # 第1层：地理与态势真相层
│   ├── entity_models/               # 实体定义与建模
│   │   ├── create_ownship.m         # 创建本机实体 (位置/速度/姿态/传感器清单)
│   │   ├── create_target.m          # 创建目标实体 (位置/速度/RCS/属性/类型)
│   │   └── create_environment.m     # 创建环境实体 (地面雷达/地形)
│   ├── motion_models/               # 运动模型
│   │   ├── motion_cv.m              # 匀速运动模型 (Constant Velocity)
│   │   ├── motion_ca.m              # 匀加速运动模型 (Constant Acceleration)
│   │   ├── motion_ct.m              # 协调转弯模型 (Constant Turn)
│   │   ├── motion_composite.m       # 组合机动模型 (S形/螺旋/跃升/俯冲)
│   │   └── generate_trajectory.m    # 轨迹生成器 (根据航路点序列+运动模型)
│   ├── coordinate/                  # 坐标系管理
│   │   ├── wgs84_to_ecef.m          # WGS-84 → ECEF
│   │   ├── ecef_to_wgs84.m          # ECEF → WGS-84
│   │   ├── ecef_to_ned.m            # ECEF → NED (北东地)
│   │   ├── ned_to_ecef.m            # NED → ECEF
│   │   ├── ecef_to_body.m           # ECEF → 载体坐标系
│   │   ├── body_to_ecef.m           # 载体坐标系 → ECEF
│   │   ├── radar_to_body.m          # 雷达天线坐标系 → 载体坐标系
│   │   ├── cartesian_to_spherical.m # 直角坐标 → 极坐标 (NED→距离/方位/俯仰)
│   │   ├── spherical_to_cartesian.m # 极坐标 → 直角坐标
│   │   └── ned_vector_to_ecef.m     # NED速度向量→ECEF速度向量 (2026-07-16新增)
│   └── run_ground_truth.m           # 真相层主调用函数 (生成所有实体的真实轨迹)
│
├── sensor_models/                   # 第2层：传感器观测模型层
│   ├── radar_sensor.m               # 机载雷达传感器模型 (主动探测) ✅
│   ├── ground_radar_sensor.m        # 地面固定雷达传感器模型 ✅
│   ├── run_ground_radar_models.m    # 地面雷达调用函数 ✅
│   ├── eoir_sensor.m                # 光电/红外传感器模型 (被动探测) ✅
│   ├── esm_sensor.m                 # ESM传感器模型 (被动截获/测向) ✅
│   ├── iff_sensor.m                 # IFF敌我识别传感器模型 ✅
│   ├── adsb_sensor.m                # ADS-B传感器模型 ✅
│   ├── tcas_sensor.m                # TCAS防撞系统传感器模型 ✅
│   ├── check_visibility.m           # 可见性判断 (距离/视场角/遮挡) ✅
│   ├── in_sensor_coverage.m         # 角度覆盖判断 (前方扇区/全向 + 俯仰门限) ✅
│   ├── sensor_update_due.m          # 传感器采样时刻调度判断 ✅
│   └── run_sensor_models.m          # 传感器层主调用函数 ✅
│
├── preprocessing/                   # 第3层：数据处理与对齐层
│   ├── coordinate_transform.m       # 测量数据坐标系统一转换 🔲
│   ├── time_sync.m                  # 时间同步 (内插/外推法) 🔲
│   ├── data_format_unify.m          # 异构数据格式统一封装 🔲
│   ├── error_correction.m           # 系统误差校正 (安装误差/姿态角偏差) 🔲
│   └── run_preprocessing.m          # 预处理层主调用函数 (占位透传) 🔲
│
├── fusion/                          # 第4层：融合与评估算法层 (调度器+接口)
│   ├── run_fusion.m                 # 融合层总调度器 ✅ (4模块串行: 平台→体系→识别→威胁)
│   ├── run_platform_fusion.m        # 平台内融合接口 ✅ (调用platform_fusion/在线链)
│   ├── run_system_fusion.m          # 体系级融合 ✅ Phase D (1490行, 11 persistent)
│   ├── run_identification.m         # 综合识别主控 🔶 (135行, 接口完整+占位逻辑)
│   ├── run_threat_assessment.m      # 威胁评估主控 🔶 (160行, 接口完整+占位逻辑)
│   ├── ground_radar_to_ecef.m       # 地面雷达球坐标→ECEF转换 ✅ (336行)
│   ├── track_initiation.m           # 航迹起始 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── data_association.m           # 数据关联 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── state_estimation.m           # 状态估计 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── track_fusion.m               # 航迹融合 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── track_management.m           # 航迹管理 🔲 (占位, 实际逻辑在platform_fusion/)
│   ├── identification.m             # 综合识别 🔲 (占位, 实际逻辑在platform_fusion/)
│   └── threat_assessment.m          # 威胁评估 🔲 (占位, 实际逻辑在platform_fusion/)
│
├── platform_fusion/                 # 第4层扩展：在线原生量测融合核心引擎 ✅
│   ├── run_platform_fusion_adapter.m # GUI适配层 (调用正式平台接口, 发布confirmed/coasting)
│   ├── run_joint_online.m           # 联合在线运行入口 (独立仿真+评估+绘图)
│   ├── step_track_master_online.m   # 单帧在线融合调度器
│   ├── init_track_master_online.m   # 融合会话初始化 (航迹库/选项/缓存)
│   ├── update_measurement_fusion_track_bank.m # 预测→关联→更新→起始→合并→删除 (53k)
│   ├── track_master_measurements_to_fusion.m  # 传感器原始量测→统一原生量测适配
│   ├── update_local_tracks_from_measurements.m # 局部航迹量测更新
│   ├── initialize_local_track_from_measurement.m # 从量测初始化新航迹
│   ├── native_measurement_model.m   # 原生量测模型 (预测+线性化+新息)
│   ├── associate_mda_simple.m       # 分簇MDA关联 (冲突图分解+联合元组)
│   ├── associate_gnn_simple.m       # GNN关联 (马氏距离+Hungarian)
│   ├── associate_jpda_simple.m      # JPDA关联
│   ├── associate_mht_window_simple.m # MHT滑窗关联
│   ├── build_association_cost_simple.m # 关联代价矩阵构建
│   ├── global_assignment_simple.m   # Hungarian全局分配
│   ├── fuse_tracks_simple.m         # 航迹融合 (CI/加权)
│   ├── update_fusion_track_bank.m   # 融合航迹库更新
│   ├── evaluate_fusion_track_bank.m # 融合航迹库评估
│   ├── finalize_track_master_online.m # 航迹确认/滑行/删除+真值投票
│   ├── fusion_tracks_to_track_master.m # 内部状态→公开ECEF输出
│   ├── track_master_ownship_to_fusion.m # 本机状态适配
│   ├── ecef_to_enu_rotation.m       # ECEF→ENU旋转矩阵
│   ├── lla_to_ecef.m                # LLA→ECEF转换
│   ├── spherical_to_cartesian_cov_simple.m # 球坐标→直角坐标+协方差变换
│   ├── native_measurement_template.m # 原生量测模板
│   ├── local_track_template.m       # 局部航迹模板
│   ├── fusion_track_template.m      # 融合航迹模板
│   ├── joint_fusion_options.m       # 融合参数默认配置
│   ├── option_value.m               # 参数读取辅助
│   ├── sensor_is_due.m              # 传感器采样时刻判断
│   ├── build_online_plot_result.m   # 在线绘图结果构建
│   ├── plot_joint_online_results.m  # 联合在线结果绘图
│   ├── plot_main_style_results.m    # 主样式结果绘图
│   ├── plot_multifunction_radar_measurements.m # 雷达量测绘图
│   ├── prepare_fixed_plot_positions.m # 固定绘图位置准备
│   ├── write_joint_track_gif.m      # GIF动画导出 (当前暂停)
│   ├── platform_fusion_demo.m       # 平台融合演示脚本
│   ├── run_track_master_data.m      # 离线航迹数据处理
│   ├── run_track_master_data_0708.m # 离线数据处理 (0708版)
│   └── SIMULATION_GUI到平台融合数据模块关系.md # GUI→融合数据流文档
│
├── visualization/                   # 第5层：仿真结果评估与呈现
│   ├── plot_3d_scene.m              # 3D场景绘制 (ENU坐标系, 敌我颜色区分) ✅
│   ├── plot_2d_overhead.m           # 2D上帝视角俯视图 (距离标尺圈+方位线) ✅
│   ├── animate_trajectories.m       # 动画初始化 (预计算ENU+设置坐标轴+返回动画数据) ✅
│   └── draw_anim_frame.m            # 动画帧绘制 (更新线条/marker到指定帧) ✅
│
├── evaluation/                      # 性能评估
│   └── compute_fusion_metrics.m     # 融合结果RMSE评估 ✅
│
├── utils/                           # 通用工具函数
│   ├── add_gaussian_noise.m         # 添加高斯噪声 ✅
│   └── log_message.m                # 日志输出 ✅
│
├── tests/                           # 单元测试
│   └── test_phaseD_smoke.m          # Phase D物理隔离冒烟测试 ✅
│
├── docs/                            # 设计报告与参考资料
│   ├── client_confirmations.md      # 甲方确认清单
│   ├── generate_sample_data.m       # 样例数据生成脚本
│   ├── phaseA_implementation_report.md    # Phase A 地面雷达跟踪实施报告
│   ├── phaseB_implementation_plan.md      # Phase B T2TF 详尽设计报告 (14章+附录)
│   ├── phaseB_implementation_report.md    # Phase B T2TF 实施报告
│   ├── phaseB_t2tf_design_report.md       # Phase B T2TF 设计报告
│   ├── phaseC_implementation_report.md    # Phase C 微观埋点实施报告
│   ├── phaseC_ghost_suppression_report.md # Phase C 重影抑制报告
│   ├── phaseC_ghost_3d_fix_report.md      # Phase C 3D快照修复报告
│   ├── phaseC_micro_expansion_report.md   # Phase C 微观扩展报告
│   ├── phaseC_micro_instrumentation_report.md # Phase C 微观埋点仪器化报告
│   ├── phaseC_fusion_algorithm_review.md  # Phase C 融合算法评审
│   ├── phaseC2_kinematic_fusion_report.md # Phase C.2 OOSM运动学融合报告 (已回退)
│   ├── phaseD_physical_isolation_report.md # Phase D 物理隔离重构报告
│   ├── phaseD_safety_lock_3_report.md     # Phase D 安全锁3报告
│   ├── phase_algo_timing_instrumentation_report.md # 算法计时仪器化报告
│   ├── run_system_fusion_phaseA_implementation_plan.md # 体系级融合Phase A计划
│   ├── run_system_fusion_status_report.md  # 体系级融合状态报告
│   ├── 体系级关联融合算法模块_技术总结报告_草稿.md # 体系级融合技术总结
│   ├── sample_data/                 # 样例数据 (10批/20批交叉场景)
│   ├── 仿真场景设置.docx            # 甲方场景规格v1
│   ├── 仿真场景设置v2.docx          # 甲方场景规格v2
│   └── 信源性能参数0611（外发版）.xlsx # 传感器参数规格依据
│
├── results/                         # 仿真结果输出
│   └── (自动生成的 .mat 结果文件)
│
├── analyze_algorithm_time.m         # 算法耗时离线分析脚本
├── Ground_station_tracks_analyze.m  # 地面站航迹离线分析脚本
├── T2TA_tracks_analyze.m            # T2TA关联航迹离线分析脚本
├── T2TA_Correct_associationate_rate.m # T2TA正确关联率离线分析脚本
```

---

## 3. 系统架构 (分层设计)

```
┌─────────────────────────────────────────────────────────────────┐
│                   simulation_gui.m (仿真主控GUI)                   │
├─────────────────────────────────────────────────────────────────┤
│  第1层: 地理与态势真相层 (ground_truth/)                          │
│  ├─ 实体建模 (本机/目标/环境)                                     │
│  ├─ 运动轨迹生成 (CV/CA/CT/组合机动)                              │
│  └─ 坐标系管理 (WGS-84/ECEF/NED/载体)                           │
├─────────────────────────────────────────────────────────────────┤
│  第2层: 传感器观测模型层 (sensor_models/)                         │
│  ├─ 雷达 (主动探测, 距离/角度/速度)                               │
│  ├─ 光电/红外 (被动, 角度)                                       │
│  ├─ ESM (被动截获, 方位/频率特征)                                 │
│  ├─ IFF (询问应答, 敌我属性)                                     │
│  ├─ ADS-B (广播接收, 位置/速度/高度/航班号)                       │
│  ├─ TCAS (防撞, 相对距离/高度)                                   │
│  └─ 可见性判断 (距离/视场角/遮挡)                                 │
├─────────────────────────────────────────────────────────────────┤
│  第3层: 数据处理与对齐层 (preprocessing/)                         │
│  ├─ 坐标系转换 (传感器坐标→本机坐标)                              │
│  ├─ 时间同步 (内插/外推)                                         │
│  ├─ 数据格式统一 (标准量测结构体)                                 │
│  └─ 误差校正 (系统误差/姿态角偏差)                                │
├─────────────────────────────────────────────────────────────────┤
│  第4层: 融合与评估算法层 (fusion/)                                │
│  ├─ 航迹起始 / 数据关联 (NN/JPDA/MTT)                           │
│  ├─ 状态估计与滤波 (EKF/UKF/PF)                                 │
│  ├─ 航迹融合 (最大似然/信息去相关/协方差交叉)                      │
│  ├─ 航迹管理 (创建/删除/合并/分裂)                                │
│  ├─ 综合识别 (ADS-B→IFF→ESM→航迹序列判决)                       │
│  └─ 威胁评估 (属性→类型→航迹→威胁度)                              │
├─────────────────────────────────────────────────────────────────┤
│  第5层: 仿真结果评估与呈现 (visualization/ + evaluation/)         │
│  ├─ 动态3D可视化 (真相/点迹/融合航迹叠加)                         │
│  └─ 量化评估 (RMSE/关联准确率/识别率/航迹管理指标)                 │
└─────────────────────────────────────────────────────────────────┘
```

---

## 4. 编码规范

### 4.1 通用规范
- **不使用 class/classdef**，所有功能以函数形式实现
- 每个 `.m` 文件包含一个主函数，文件名与函数名一致
- 函数签名采用 `输出 = 函数名(输入1, 输入2, ...)` 格式
- 所有数据通过 **struct** 传递，不使用全局变量
- 注释使用**中文**，变量名/函数名使用**英文小写+下划线**命名

### 4.2 struct 命名约定
| struct 名称 | 说明 | 关键字段 |
|---|---|---|
| `sim_config` | 仿真配置 | `dt, t_total, n_steps, coord_sys` |
| `ownship` | 本机状态 | `pos_ecef, vel_ecef, attitude, sensors` |
| `target(i)` | 第i个目标 | `id, type, affiliation, pos_ecef, vel_ecef, acc_ecef, rcs, has_iff, has_adsb, is_emitter, motion_model, waypoints` |
| `ground_truth` | 真相数据 | `ownship_traj, target_traj(i).pos(:,k), timestamps` |
| `sensor_meas(j)` | 第j个传感器的量测 | `sensor_id, source_uid, sensor_type, time, updated, detections(d).local_track_id, meas_type, meas_value, meas_cov, target_id_true` |
| `preprocessed_meas` | 预处理后量测 | `time_aligned, pos_unified, cov_unified, sensor_id` |
| `track(k)` | 第k条航迹 | `track_id, state, cov, sensor_list, status, identity, threat_level` |

### 4.3 目标类型定义
| 类型编码 | 目标类型 | 英文名 |
|---|---|---|
| 1 | 战斗机 | fighter |
| 2 | 非战斗机 | non_fighter |
| 3 | 导弹 | missile |
| 4 | 舰船 | ship |
| 5 | 其它 | other |
| 0 | 未知 | unknown |

> 所有对外接口、仿真真值、传感器属性、融合航迹和识别结果仅允许上述五类。民航、直升机、运输机、预警机等仅可作为物理参数参照型号，统一归为非战斗机(2)，不再构成独立类型。

### 4.4 目标属性定义
| 属性编码 | 属性 | 英文名 |
|---|---|---|
| 1 | 敌方 | hostile |
| 2 | 我方 | friendly |
| 3 | 民航 | civil |
| 0 | 未知 | unknown |

### 4.5 运动模型编码
| 编码 | 模型 |
|---|---|
| 'CV' | 匀速直线 |
| 'CA' | 匀加速 |
| 'CT' | 协调转弯 |
| 'COMPOSITE' | 组合机动 |

---

## 5. 核心数据结构定义

### 5.1 仿真配置 `sim_config`
```matlab
sim_config.dt          = 0.02;       % 仿真步长 (秒), 默认50Hz以表达48Hz光电告警节奏
sim_config.t_total     = 300;        % 总仿真时间 (秒)
sim_config.n_steps     = t_total/dt; % 总步数
sim_config.coord_sys   = 'ECEF';     % 基准坐标系
sim_config.ref_point   = [lat0, lon0, alt0]; % 参考原点 (WGS-84)
```

### 5.2 本机 `ownship`
```matlab
ownship.id             = 0;
ownship.pos_lla        = [lat, lon, alt];     % WGS-84 经纬高
ownship.pos_ecef       = [x, y, z];           % ECEF位置 (m)
ownship.vel_ecef       = [vx, vy, vz];        % ECEF速度 (m/s)
ownship.attitude       = [roll, pitch, yaw];   % 姿态角 (rad)
ownship.sensors        = {'radar','eoir','esm','iff','adsb','tcas'}; % 搭载传感器列表
ownship.motion_model   = 'CV';                 % 本机运动模型
ownship.waypoints      = [];                   % 航路点序列
```

### 5.3 目标 `target(i)`
```matlab
target(i).id           = i;
target(i).type         = 1;           % 目标类型 (见4.3)
target(i).type_name    = 'F16';       % 目标型号名
target(i).affiliation  = 1;           % 敌我属性 (见4.4)
target(i).pos_lla      = [lat, lon, alt];
target(i).pos_ecef     = [x, y, z];
target(i).vel_ecef     = [vx, vy, vz];
target(i).acc_ecef     = [ax, ay, az];
target(i).rcs          = 5.0;         % 雷达散射截面 (m^2)
target(i).has_iff      = false;       % 是否携带IFF应答机
target(i).has_adsb     = false;       % 是否开启ADS-B
target(i).is_emitter   = true;        % 是否为辐射源 (ESM可探测)
target(i).emitter_params = struct();  % 辐射源参数 (频率/PRI/PW)
target(i).motion_model = 'CT';        % 运动模型
target(i).waypoints    = [];          % 航路点序列
target(i).physical     = struct('length', 15.09, 'wingspan', 9.45, ...
                                'height', 5.09, 'max_speed', 2448, ...
                                'cruise_speed', 1224, 'ceiling', 15240);
```

### 5.4 传感器量测 `sensor_meas`
```matlab
sensor_meas.sensor_id      = 1;              % 传感器编号
sensor_meas.source_uid     = 'onboard_radar_1'; % 跨来源全局唯一量测源标识
sensor_meas.sensor_type    = 'radar';         % 传感器类型
sensor_meas.time           = t;               % 量测时间 (秒)
sensor_meas.updated        = true;            % 本步是否到达该传感器采样时刻 (见 sensor_update_due.m)
                                               % false时n_detections恒为0, 表示"未采样"而非"采样到0个目标"
sensor_meas.n_detections   = N;               % 检测到的目标数 (仅updated=true时有意义)
sensor_meas.detections(d).target_id_true = id; % 真实目标ID (仿真用)
sensor_meas.detections(d).local_track_id = N;  % 传感器内部批号，平台融合输入
sensor_meas.detections(d).meas_value = [...];  % 量测值
sensor_meas.detections(d).meas_cov   = [...];  % 量测协方差
sensor_meas.detections(d).meas_type  = 'range_az_el_rdot'; % 量测类型
sensor_meas.detections(d).attributes = struct(); % 附加属性信息
```

`sensor_id` 仅在 `sensor_type` 对应的来源域内唯一；例如机载 `radar` 和
`ground_radar` 均可为1。跨模块索引必须使用 `source_uid`，或使用
`sensor_type + sensor_id` 复合键。对地面雷达，`sensor_id` 同时是站号，必须保留用于
匹配 `sim_config.ground_radars(i).id`。

### 5.5 传感器量测类型说明
| 传感器 | `meas_type` | `meas_value` 格式 | 附加属性 |
|---|---|---|---|
| 雷达 | `range_az_el_rdot` | `[range, az, el, range_rate]` | RCS值 + 目标类型分组 |
| 光电告警 | `az_el` | `[az, el]` | 目标类型(0不明/1导弹/2飞机) |
| 雷达告警(ESM) | `az_emitter` | `az` (标量, **仅方位**) | 频率/PRI/PW + 敌我码/类型码/型号/先验可信度 |
| ADI(IFF) | `adi_pos` | `[lat, lon, alt]` (**仅位置**) | 目标状态/上报高度 (无敌我/类型/型号) |
| ADS-B | `pos_vel_alt` | `[lat, lon, alt, vn, ve, vd]` | ICAO地址/航班号/类型码 + NIC/NACv |
| TCAS | `range_alt_bearing` | `[rel_range, rel_alt, bearing]` | TA/RA告警 + 告警类型码/SL等级 |

---

## 6. 传感器参数规格

> **参数依据《信源性能参数0611(外发版)》对齐**。下列为 `config/sensor_params.m`
> 中的"可配置默认值"(取值与规范表接近但不完全相同, 便于区分; 均可在 GUI 中修改)。
> 信源→传感器映射: 多功能雷达→radar, 光电告警→eoir, 雷达告警→esm, ADI→iff,
> ADS-B(in)→adsb, TCAS→tcas, 地面雷达/数据链(JIDS/HF/VU/卫通)→ground_radar。

### 6.0 各信源"可测量要素"与覆盖 (规范裁剪后)
| 传感器(信源) | 可测量要素 | 方位覆盖 | 俯仰覆盖 | 距离/精度 | 更新率 | 类型/敌我上报 |
|---|---|---|---|---|---|---|
| radar(多功能雷达) | 距离/方位/俯仰/速度 | 前方±90° | ±30° | ≥20km@5m²(RCS自适应) / 距离<30m,方位4°,速度5m/s | 50/100ms | 类型分组(1运输民预/2战斗/3导弹/4其他) |
| eoir(光电告警) | **仅方位/俯仰** | 360° | -90~+60° | 无测距 / 角精度>4mrad | 48Hz(规范约50Hz) | 类型(0不明/1导弹/2飞机) |
| esm(雷达告警) | **仅方位** | 360° | ±30° | 无测距 / 方位12° | 触发式/1s | 敌我(0/1敌/2我/3友/4中立)+类型+型号+先验可信度 |
| iff(ADI) | **仅位置(经纬高)** | 全向 | — | ≥80km / 惯导精度 | 1s | **无法上报敌我/类型/型号** |
| adsb(ADS-B in) | 位置/速度/高度/识别号 | 全向 | — | ≥80km / NIC,NACv | 1s | 仅协同(out)目标 |
| tcas(TCAS) | 距离/相对高度/方位 | 360° | -15~+20° | ≥80km / 距离~76m,方位5° | ~1s | SL等级 + 告警(0/1TA/2RA/3接近) |
| ground_radar(数据链) | 距离/方位/俯仰/速度→航迹 | 全向 | 0~60° | 600km威力 / 发送时延<10s | 1s | 全要素 |

### 6.1 关键默认值速查 (完整定义见 `config/sensor_params.m`)
> 下表仅列各传感器最常调的"作用参数"默认值; 字段全集、注释与覆盖角以 `config/sensor_params.m` 为准
> (该文件为单一可信源, 数值均"接近规范但不完全相同"且 GUI 可配)。

| 传感器 | 探测距离 | 角度噪声σ | 其它精度σ | 更新率 | 特有字段 |
|---|---|---|---|---|---|
| radar | `ref_range`22e3@5m²(R∝RCS^0.25), `max_range`120e3 | az 4.2°, el 3.0°(v2) | range 28m, rdot 4.8m/s, pd 0.88, `range_resolution`50m(v2) | 12Hz | `az_mode='front'`/`az_halfwidth_deg`92, `report_type_code` |
| eoir | clear 31e3/haze 18e3/rain 9e3 | az 0.24°, el 0.24° | pd 0.9 | 48Hz | `scan_el_range`[-90,60], `report_type_code` |
| esm | `max_range`120e3, `range_factor`1.25 | az 11° | poi 0.9 | 1Hz | `report_affiliation`/`report_type_code`, `conf_known`0.95/`conf_unknown`0.70 |
| iff(ADI) | `max_range`85e3 | — | pos 30m, alt 20m, `response_prob`0.95 | 1Hz | `report_identity=false` (无敌我/类型/型号) |
| adsb | `max_range`85e3 | — | pos 8m, vel 1.2m/s, alt 18m | 1Hz | `nic`8/`nacv`2 |
| tcas | `max_range`82e3 | bearing 5.2° | range 72m, alt 28m, TA35s/RA25s | 1Hz | `scan_el_range`[-15,20] |
| ground_radar | `max_range`600e3 | az 0.6° | range 90m, pd 0.92 | 1Hz | `datalink_latency`8s(<10s), `scan_el_range`[0,60] |

---

## 7. 函数接口定义 (核心函数签名)

### 7.1 第1层：真相层
```matlab
% 初始化仿真配置
sim_config = default_sim_config()

% 创建本机
ownship = create_ownship(pos_lla, vel_ned, attitude, sensor_list, motion_model, waypoints)

% 创建目标
target = create_target(id, type, affiliation, pos_lla, vel_ned, rcs, motion_model, waypoints, options)

% 运动模型 — 所有模型接口统一
state_next = motion_cv(state_current, dt)
state_next = motion_ca(state_current, dt)
state_next = motion_ct(state_current, omega, dt)    % omega: 转弯角速率 (rad/s)
state_next = motion_composite(state_current, dt, segment_list)

% 轨迹生成 (根据航路点和运动模型生成完整轨迹)
trajectory = generate_trajectory(entity, sim_config)
% trajectory.pos(3, n_steps)  — 每个时间步的ECEF位置
% trajectory.vel(3, n_steps)  — 每个时间步的ECEF速度
% trajectory.time(1, n_steps) — 时间戳

% 真相层主函数
ground_truth = run_ground_truth(ownship, targets, sim_config)

% 坐标转换
pos_ecef = wgs84_to_ecef(lat, lon, alt)
[lat, lon, alt] = ecef_to_wgs84(x, y, z)
pos_ned = ecef_to_ned(pos_ecef, ref_ecef)
pos_body = ecef_to_body(pos_ecef, ownship_pos_ecef, attitude)
```

### 7.2 第2层：传感器层
```matlab
% 各传感器统一接口：
% 输入: ground_truth, ownship_state, sensor_params, current_time
% 输出: sensor_meas (struct)

sensor_meas = radar_sensor(ground_truth, ownship_state, radar_params, t)
sensor_meas = eoir_sensor(ground_truth, ownship_state, eoir_params, t)
sensor_meas = esm_sensor(ground_truth, ownship_state, esm_params, t)
sensor_meas = iff_sensor(ground_truth, ownship_state, iff_params, t)
sensor_meas = adsb_sensor(ground_truth, ownship_state, adsb_params, t)
sensor_meas = tcas_sensor(ground_truth, ownship_state, tcas_params, t)

% 可见性判断
is_visible = check_visibility(target_state, sensor_state, sensor_params)

% 传感器层主函数
all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t)
```

### 7.3 第3层：预处理层
```matlab
meas_aligned = coordinate_transform(raw_meas, ownship_state, target_coord_sys)
meas_synced  = time_sync(meas_list, ref_time, method)  % method: 'interpolation'/'extrapolation'
meas_unified = data_format_unify(meas_synced)
meas_corrected = error_correction(meas_unified, calibration_params)

preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config)
```

### 7.4 第4层：融合层
```matlab
new_tracks   = track_initiation(preprocessed_meas, existing_tracks)
associations = data_association(preprocessed_meas, existing_tracks, method)
track_updated = state_estimation(track, associated_meas, filter_type)
fused_tracks = track_fusion(tracks_list, fusion_method)
tracks       = track_management(tracks, associations, sim_config)
identity     = identification(tracks, sensor_attributes, databases)
threat       = threat_assessment(tracks, identity, rules)

[tracks, identity, threat] = run_fusion(preprocessed, sim_config)
```

### 7.5 第5层：可视化与评估
```matlab
plot_3d_scene(ground_truth, all_sensor_meas, fused_tracks, sim_config)
plot_tracks_2d(ground_truth, fused_tracks)
rmse_result = compute_rmse(ground_truth, fused_tracks)
assoc_acc   = compute_association_accuracy(associations, ground_truth)
generate_report(rmse_result, assoc_acc, track_metrics, ident_rate)
```

---

## 8. 仿真主流程

```matlab
% simulation_gui.m 主流程伪代码

% 1. 加载配置
sim_config = default_sim_config();
[ownship, targets, sensor_config] = scenario_random_airspace(sim_config);

% 2. 生成真相轨迹
ground_truth = run_ground_truth(ownship, targets, sim_config);

% 3. 仿真主循环
for k = 1:sim_config.n_steps
    t = sim_config.dt * k;

    % 3.1 获取当前真相状态
    ownship_state = get_state_at_time(ground_truth.ownship_traj, k);

    % 3.2 传感器仿真
    all_sensor_meas = run_sensor_models(ground_truth, ownship_state, sensor_config, t);

    % 3.3 数据预处理
    preprocessed = run_preprocessing(all_sensor_meas, ownship_state, sim_config);

    % 3.4 融合处理
    [tracks, identity, threat] = run_fusion(preprocessed, sim_config);

    % 3.5 存储结果
    results(k) = store_step_result(t, all_sensor_meas, preprocessed, tracks, identity, threat);
end

% 4. 评估与可视化
plot_3d_scene(ground_truth, results, sim_config);
rmse_result = compute_rmse(ground_truth, results);
generate_report(rmse_result);
```

---

## 9. 目标型号数据库

| 型号 | 类型 | 长度(m) | 翼展(m) | 高度(m) | 升限(m) | 巡航速度(km/h) | 最大速度(km/h) | 最大航程(km) | 典型RCS(m²) |
|---|---|---|---|---|---|---|---|---|---|
| AH-64 | 非战斗机(2) | 17.7 | 14.6 | 4.0 | 6400 | 265 | 365 | 480 | 5 |
| P-3C | 非战斗机(2) | 35.61 | 30.37 | 4.9 | 8500 | 380 | 760 | 6500 | 30 |
| F-16 | 战斗机(1) | 15.09 | 9.45 | 5.09 | 15240 | 1224 | 2448 | 1825 | 5 |
| BrahMos | 导弹(3) | 8.1 | — | 1.6 | 15000 | 3060 | 3670 | 290 | 0.1 |
| B737 | 非战斗机(2) | 33.6 | 28.9 | 12.5 | 12500 | 828 | 876 | 5648 | 100 |
| MQ-9 | 非战斗机(2) | 11.0 | 20.0 | 3.8 | 15000 | 313 | 482 | 1850 | 1 |
| Y-20 | 非战斗机(2) | 47.0 | 50.0 | 15.0 | 13000 | 700 | 830 | 7800 | 80 |
| KJ-2000 | 非战斗机(2) | 46.6 | 50.5 | 14.8 | 10000 | 700 | 850 | 5000 | 100 |

---

## 10. 综合识别流程

```
接收ADS-B信号?
  ├─ 是 → 包含民航型号? → 是 → 输出: 民航目标 + 型号
  │                       └─ 否 → 进入IFF识别
  └─ 否 → 进入IFF识别

IFF询问应答:
  ├─ 正确应答 → 我方验证通道
  │              ├─ ESM我方数据库匹配 → 输出型号
  │              └─ 不匹配 → 航迹序列判决 → 输出型号
  └─ 错误/无应答 → 敌方验证通道
                    ├─ ESM敌方数据库匹配 → 输出型号
                    └─ 不匹配 → 航迹序列判决 → 输出型号
```

---

## 11. 威胁评估流程

```
第一阶段: 目标属性评估
  ├─ 民航 → 低威胁
  ├─ 我方 → 低威胁
  └─ 敌方 → 进入第二阶段

第二阶段: 目标类型评估
  ├─ 螺旋桨/直升机 → 中低威胁航迹评估
  └─ 喷气式/导弹   → 中高威胁航迹评估

第三阶段: 目标航迹评估
  └─ 结合距离/速度/高度/航向 → 威胁度模型 → 输出威胁等级

威胁度量化公式:
  速度威胁: T_v = gain * (v / v_max)^2,  gain ∈ [0.5, 0.8]
  高度威胁: T_h = exp(-decay * (h - h_low_ref)),  decay ≈ 1 km⁻¹
```

---

## 12. 开发进度追踪

| 模块 | 文件 | 状态 | 说明 |
|---|---|---|---|
| 仿真配置 | `config/default_sim_config.m` | ✅ 已完成 | 步长/时间/坐标系/地面雷达 |
| 传感器参数 | `config/sensor_params.m` | ✅ 已完成 | **按《信源性能参数0611》对齐**: 探测距离~80km/RCS自适应、精度、覆盖角、可测量要素裁剪, 全部GUI可配 |
| 场景类型档案 | `config/scenario_target_profiles.m` | ✅ 已完成 | 6个物理参数档案，映射到当前五类目标接口 (GUI可配默认值) |
| 角度覆盖判断 | `sensor_models/in_sensor_coverage.m` | ✅ 已完成 | 前方扇区/全向 + 俯仰门限 |
| 目标数据库 | `config/target_database.m` | ✅ 已完成 | 8个型号 (含 Y-20 运输机 / KJ-2000 预警机) |
| 本机创建 | `ground_truth/entity_models/create_ownship.m` | ✅ 已完成 | |
| 目标创建 | `ground_truth/entity_models/create_target.m` | ✅ 已完成 | 含options可选参数 |
| 环境创建 | `ground_truth/entity_models/create_environment.m` | ✅ 已完成 | 地面雷达站+地形+WGS-84参数 |
| CV模型 | `ground_truth/motion_models/motion_cv.m` | ✅ 已完成 | 6维状态 [x,y,z,vx,vy,vz] |
| CA模型 | `ground_truth/motion_models/motion_ca.m` | ✅ 已完成 | 9维状态 [x,y,z,vx,vy,vz,ax,ay,az] |
| CT模型 | `ground_truth/motion_models/motion_ct.m` | ✅ 已完成 | 6维状态+omega参数 |
| 组合机动 | `ground_truth/motion_models/motion_composite.m` | ✅ 已完成 | 切换CV/CA/CT |
| 轨迹生成 | `ground_truth/motion_models/generate_trajectory.m` | ✅ 已完成 | 航路点+航段管理 |
| 坐标转换 | `ground_truth/coordinate/*.m` | ✅ 已完成 | 9个函数全部完成 (含cartesian_to_spherical) |
| 真相层主函数 | `ground_truth/run_ground_truth.m` | ✅ 已完成 | 支持标准轨迹及 `relative_path` 相对本机有界轨迹 |
| 机载雷达 | `sensor_models/radar_sensor.m` | ✅ 已完成 | 距离/方位/俯仰/径向速度 |
| 地面雷达 | `sensor_models/ground_radar_sensor.m` | ✅ 已完成 | 固定站雷达仿真 |
| 地面雷达调用 | `sensor_models/run_ground_radar_models.m` | ✅ 已完成 | 多站调用 |
| 光电/红外 | `sensor_models/eoir_sensor.m` | ✅ 已完成 | 方位/俯仰, 天气影响 |
| ESM传感器 | `sensor_models/esm_sensor.m` | ✅ 已完成 | 仅方位+辐射源特征；俯仰仅用于内部覆盖判定 |
| IFF传感器 | `sensor_models/iff_sensor.m` | ✅ 已完成 | 距离/方位+身份编码 |
| ADS-B传感器 | `sensor_models/adsb_sensor.m` | ✅ 已完成 | 位置/速度/高度/ICAO/航班号 |
| TCAS传感器 | `sensor_models/tcas_sensor.m` | ✅ 已完成 | 相对距离/高度/方位+TA/RA告警 |
| 可见性判断 | `sensor_models/check_visibility.m` | ✅ 已完成 | 距离+地球曲率遮挡 |
| 传感器主函数 | `sensor_models/run_sensor_models.m` | ✅ 已完成 | 6种传感器统一调度 |
| 坐标转换预处理 | `preprocessing/coordinate_transform.m` | 🔲 占位 | 各传感器量测→ECEF统一坐标 |
| 时间同步 | `preprocessing/time_sync.m` | 🔲 占位 | 内插/外推/最近邻 |
| 数据格式统一 | `preprocessing/data_format_unify.m` | 🔲 占位 | 异构量测→标准结构体 |
| 误差校正 | `preprocessing/error_correction.m` | 🔲 占位 | 安装偏差/姿态漂移/大气折射 |
| 预处理主函数 | `preprocessing/run_preprocessing.m` | 🔲 占位 | 透传+量测分离(onboard/ground_radar) |
| 航迹起始(接口) | `fusion/track_initiation.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/update_measurement_fusion_track_bank.m` |
| 数据关联(接口) | `fusion/data_association.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/associate_*.m` |
| 状态估计(接口) | `fusion/state_estimation.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/update_measurement_fusion_track_bank.m` (批量EKF) |
| 航迹融合(接口) | `fusion/track_fusion.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/fuse_tracks_simple.m` |
| 航迹管理(接口) | `fusion/track_management.m` | 🔲 占位接口 | 实际逻辑在 `platform_fusion/finalize_track_master_online.m` |
| 综合识别(接口) | `fusion/identification.m` | 🔲 占位接口 | 实际逻辑待实现 |
| 威胁评估(接口) | `fusion/threat_assessment.m` | 🔲 占位接口 | 实际逻辑待实现 |
| **平台内融合** | `fusion/run_platform_fusion.m` | ✅ 已完成 | 调用 `platform_fusion/` 在线原生量测融合链 (MDA+批量EKF+航迹管理), 不读取真值 |
| **平台融合核心引擎** | `platform_fusion/step_track_master_online.m` | ✅ 已完成 | 单帧在线融合调度 (预测→关联→更新→起始→管理) |
| **平台融合初始化** | `platform_fusion/init_track_master_online.m` | ✅ 已完成 | 跨帧航迹库+低维量测缓存+传感器属性汇总 |
| **量测→航迹更新** | `platform_fusion/update_measurement_fusion_track_bank.m` | ✅ 已完成 | 预测→关联→更新→起始→合并→删除 (53k行) |
| **量测适配** | `platform_fusion/track_master_measurements_to_fusion.m` | ✅ 已完成 | 传感器原始报告→统一原生量测 (position3d/azimuth1d等) |
| **MDA分簇关联** | `platform_fusion/associate_mda_simple.m` | ✅ 已完成 | 冲突图分解+联合量测元组+收益优先近似 |
| **GNN关联** | `platform_fusion/associate_gnn_simple.m` | ✅ 已完成 | 马氏距离+Hungarian全局最优分配 |
| **航迹确认/管理** | `platform_fusion/finalize_track_master_online.m` | ✅ 已完成 | 位置命中累计+最小二乘初速+M/N确认+滑行+删除+真值投票 |
| **联合在线入口** | `platform_fusion/run_joint_online.m` | ✅ 已完成 | 独立仿真+融合+评估+绘图; 支持预览模式+分簇MDA |
| **GUI适配** | `platform_fusion/run_platform_fusion_adapter.m` | ✅ 已完成 | GUI调用适配, 发布confirmed/coasting航迹+识别+威胁 |
| **体系级融合** | `fusion/run_system_fusion.m` | ✅ Phase D 完成 | 1490行, 11 persistent: Phase A(地面雷达跟踪)+B(五模块T2TF)+C(微观埋点)+D(物理隔离+盲推外推), T2TA纯关联模式 |
| 地面雷达ECEF转换 | `fusion/ground_radar_to_ecef.m` | ✅ 已完成 | 球坐标→ECEF + 雅可比协方差变换 + rdot速度投影 (336行) |
| **综合识别主控** | `fusion/run_identification.m` | ✅ 已接入 v3.1 | 从体系级航迹 `sensor_attrs` 提取雷达/ESM/ADS-B证据，D-S融合输出类型、敌我、军民属性；不读取仿真真值 |
| **威胁评估主控** | `fusion/run_threat_assessment.m` | ✅ 已接入 v3.1 | AHP+熵权综合权重，结合航迹距离/速度/接近率/高度和识别属性输出评分与等级 |
| **融合主函数** | `fusion/run_fusion.m` | ✅ 已完成 | 4模块串行调度器；第四诊断输出记录平台/体系航迹快照及四模块逐帧耗时 |
| 离线分析: 地面站航迹 | `Ground_station_tracks_analyze.m` | ✅ 已完成 | 地面雷达站航迹离线分析 |
| 离线分析: T2TA航迹 | `T2TA_tracks_analyze.m` | ✅ 已完成 | T2TA关联航迹离线分析 |
| 离线分析: T2TA正确率 | `T2TA_Correct_associationate_rate.m` | ✅ 已完成 | T2TA正确关联率离线分析 |
| 离线分析: 算法耗时 | `analyze_algorithm_time.m` | ✅ 已完成 | 算法耗时离线分析 |
| 融合RMSE | `evaluation/compute_fusion_metrics.m` | ✅ 已完成 | 按航迹+全局RMSE |
| 管线评估 | `evaluation/compute_pipeline_metrics.m` | ✅ 已完成 | 平台/体系融合精度与覆盖率、识别准确率、威胁输出分布及逐模块耗时 |
| 动画初始化 | `visualization/animate_trajectories.m` | ✅ 已完成 | 预计算ENU+动态句柄+地面雷达站可视化；R2022a UIAxes使用DisplayName图例，最多显示前48个目标，避免空图例对象报错和50项警告 |
| 动画帧绘制 | `visualization/draw_anim_frame.m` | ✅ 已完成 | 高效更新XData/YData/ZData |
| 仿真GUI | `simulation_gui.m` | ✅ 已完成 | 完整融合链或“仅生成场景”二选一；后者保留真值/量测/回放并跳过融合、识别、威胁评估及精度统计 |
| 默认随机场景 | `scenarios/scenario_random_airspace.m` | ✅ 已完成 | 50~100批随机目标, 6:1:1:1:0.5:0.5比例, 敌我5:5, 保证交叉+平行贴近航迹 (旧 scenario_dense_airspace 已删除) |

### 当前开发阶段

**Phase 1: 场景生成与传感器仿真** ✅ 已完成
- 真相层（第1层）全部完成：运动模型(CV/CA/CT/COMPOSITE)、坐标转换(10个函数含ned_vector_to_ecef)、轨迹生成
- 传感器模型层（第2层）全部完成：6种机载传感器 + 地面雷达 + 可见性判断 + 角度覆盖 + sensor_update_due采样调度
- GUI主控 `simulation_gui.m` 已完成 (含CA加速度配置+回放控制+传感器覆盖范围可视化)
- 3D/2D可视化完成: 静态绘制 + 动画回放 (animate_trajectories + draw_anim_frame)

**Phase 2: 平台内在线原生量测融合** ✅ 已完成 (2026-07-17)
- `platform_fusion/` 目录实现完整的在线原生量测融合引擎:
  - 跨帧持久会话管理 (step_track_master_online + init_track_master_online)
  - 6类机载传感器量测适配为统一原生量测 (position3d/azimuth1d/range_az_el_rdot等)
  - 分簇MDA关联 (冲突图分解+联合量测元组) + GNN/JPDA/MHT备选
  - 批量EKF状态更新 + 低维量测缓存
  - 航迹起始 (位置命中累计+最小二乘初速) → M/N确认 → 滑行(coasting) → 删除
  - 传感器属性汇总 (sensor_attrs: radar/eoir/esm/adi/tcas/adsb)
  - 正式接口 `run_platform_fusion(onboard_meas, ownship_state, sim_config)` 不读取真值
  - GUI适配 `run_platform_fusion_adapter.m` 发布 confirmed/coasting 航迹
- `fusion/run_fusion.m` 已重构为4模块串行调度器 (272行)

**Phase 3: 体系级融合 (T2TA)** ✅ Phase D 完成 (2026-07-17)
- `fusion/run_system_fusion.m` (1490行, 11 persistent):
  - Phase A: 地面雷达站级航迹跟踪 (CV预测→GNN关联→EKF更新→M/N管理, 按站物理隔离)
  - Phase B: 五模块T2TF数据链融合 (打包→8s延迟队列→协方差重构→1500帧历史对齐→M/N=2/3序贯关联→属性旁路缝合)
  - Phase C: 微观埋点与离线评估 (9字段微观日志+1Hz 3D空间快照+4维统计量)
  - Phase C.2 OOSM运动学融合: ❌ 已回退 (12字段协议信息降维→协方差失真→公里级位置爆炸)
  - Phase D: 物理隔离重构 (修复"上帝视角"漏洞: 接收端独立缓存rx_gr_tracks+盲推外推, 消除8~16s链路延迟)
  - 当前架构: T2TA纯关联模式 — 6D Hungarian + M/N滑窗 + 属性旁路缝合, 不做运动学融合
- 4个离线分析脚本: Ground_station_tracks_analyze / T2TA_tracks_analyze / T2TA_Correct_associationate_rate / analyze_algorithm_time
- Phase D 冒烟测试 `tests/test_phaseD_smoke.m` 通过

**Phase 4: 综合识别与威胁评估** ✅ v3.1 已接入 (2026-07-20)
- `fusion/recognition_v31/`：D-S证据融合识别、AHP+熵权综合威胁评估及其默认配置。
- `run_identification.m`：只消费体系级航迹已经关联的 `sensor_attrs` 与航迹状态；雷达/ESM/ADS-B作为证据源，ADI当前只上报位置，不作为敌我识别证据。属性传感器缺少某一识别维度时，只为该维度补充低置信度航迹证据。`target_id_true` 和其他真值字段仅供评估，禁止进入识别关联。
- `run_threat_assessment.m`：以航迹几何量构造距离、速度、接近率、高度效用，以识别的类型、敌我、军民属性进行修正，输出 `score`、`level`、`alert`、`F_vector` 及中间量。
- 评估显示：`run_fusion` 不修改算法输入输出契约的前三个返回值，额外提供诊断输出；GUI 在仿真结束时通过 `compute_pipeline_metrics.m` 汇总平台/体系融合位置与速度RMSE、覆盖率、识别类型/敌我准确率、威胁输出分布和各模块耗时。真值仅用于评估。
- 运行进度：GUI 每个仿真步刷新步骤号、完成百分比、量测数、四模块输出数，以及平台融合/体系融合/识别/威胁评估/总计的单步耗时和累计耗时；运行进度对话框支持取消。需要逐步写入命令行时勾选“逐步输出到命令行”，默认关闭以避免 15000 步默认仿真被控制台 I/O 拖慢。关闭窗口会先停止仿真，运行回调检测到窗口失效后直接返回，不再访问已删除控件。
- 左侧布局：为兼容 MATLAB R2022，取消固定高度内部画布和整列滚动定位。左侧改为“场景配置”和“运行与回放”两个页签：前者承载仿真参数、本机配置、目标配置，后者承载运行、回放、传感器覆盖、统计和状态；目标配置使用场景页剩余高度，不再挤压下方运行控件。

**Phase 5: 预处理层补全** 🔲 待实现
- `preprocessing/coordinate_transform.m` / `time_sync.m` / `data_format_unify.m` / `error_correction.m` 均为占位
- `run_preprocessing.m` 当前仅做来源分流 (onboard_meas / ground_radar_meas)
- 预处理层实际坐标转换已在各模块内分散实现, 此处指统一预处理流水线

---

### 开发历史与关键里程碑

**2026-06-17 — 信源性能参数对齐**
- 依据《信源性能参数0611(外发版)》重写 `config/sensor_params.m`
- 新增 `sensor_models/in_sensor_coverage.m` 统一处理角度覆盖
- 新增 `scenarios/scenario_random_airspace.m` 作为默认场景

**2026-06-29 — 场景v2需求确认**
- 各类型高度/速度/RCS范围按v2表填入; 雷达距离分辨率50m, 俯仰精度3°

**2026-07-01 — 架构澄清与联调基础设施**
- 新增 `sensor_models/sensor_update_due.m`; 仿真步长下调至 0.02s
- 场景种子复现修复; 新增样例数据+20目标交叉场景

**2026-07-03~06 — 体系级融合 Phase A + Phase B**
- Phase A: `ground_radar_to_ecef.m` + 地面雷达站级跟踪
- Phase B: `run_system_fusion.m` 五模块T2TF (1006行), 严格遵守12字段降维+8s延迟约束

**2026-07-07~08 — 体系级融合 Phase C**
- 微观事件埋点+1Hz 3D空间快照+4维统计量; 3份评估数据文件

**2026-07-14 — OOSM运动学融合回退 (Phase C.2)**
- 12字段协议截断协方差→静态对角协方差盲目乐观→公里级位置爆炸
- 当前架构锁定为纯T2TA模式 (不做运动学融合)

**2026-07-16 — 雷达量测坐标与径向速度修正**
- 新增 `ned_vector_to_ecef.m`; 雷达/地面雷达/TCAS径向速度统一在ECEF系投影
- 验证: NED/ECEF位置闭环误差 1.93e-10 m; 径向速度误差 1.14e-13 m/s

**2026-07-16 — 20目标冲突分簇MDA + 关联门限收紧**
- 错误关联数 794→119, 错配率 20.92%→3.17%, 位置RMSE 251.35→191.02 m

**2026-07-17 — ESM/ADI量测适配与航迹生命周期重构**
- ESM: az_emitter仅方位1D进入融合; ADI: adi_pos经纬高→ENU相对位置
- 航迹确认: 位置命中跨时刻累计+最小二乘初速, 确认最短时长2.0s
- EOIR/ESM方位量测只能辅助更新, 不能单独维持航迹

**2026-07-17 — 正式平台级融合接口 + GUI入口去重**
- `fusion/run_platform_fusion.m`: 正式三输入单输出; 删除同名 `platform_fusion/run_fusion.m`
- GUI恢复调用 `run_fusion(preprocessed, sim_config)` 正式总入口
- 删除真值fallback航迹分支; GUI仅绘制confirmed/coasting航迹

**2026-07-17 — 体系级融合 Phase D: 物理隔离重构**
- 修复"上帝视角"漏洞: 新增rx_gr_tracks接收端缓存(第11 persistent)
- 盲推外推: pos_ecef += vel_ecef * (current_time - 采样时间)
- 冒烟测试通过: 物理隔离✅ / 盲推连续性(1197次校验, 最大残差1.14e-9m)✅

**2026-07-19 — run_joint_online 快速预览模式 + 虚假航迹率独立绘图**

---

### 累积修复清单

- **GUI与可视化修复**: 地面雷达站3D标记高度偏移 / 2D图例ishandle报错 / R2022a ItemHitFcn空对象 / 负高度航迹 / 坐标轴NaN防护 / 融合虚线大跨度断点
- **仿真引擎修复**: pi变量遮蔽 / 错误诊断增强(catch+getReport) / 场景种子复现 / 低维量测缓存去重 / 航迹库状态契约保护
- **融合算法修复**: coasting航迹纳入评估 / 虚假航迹10km一对一匹配 / 进度输出每5% / 暂停GIF导出
## 13. GUI 模块 (`simulation_gui.m`)

### 13.1 功能概述
基于 MATLAB uifigure + uigridlayout 的过程式 GUI (无 classdef，使用 App Designer 风格组件)。

### 13.2 界面布局
| 区域 | 位置 | 内容 |
| ------ | ------ | ------ |
| 场景配置页 | 左侧页签一 | 仿真参数、本机配置、目标配置：目标列表(listbox)、添加/删除/更新、场景类型下拉框、生成场景/场景配置按钮、型号/类型/敌我/位置/速度/RCS/运动模型/ω/**加速度(An/Ae/Ad)**/IFF/ADS-B/辐射源 |
| 运行与回放页 | 左侧页签二 | 运行仿真、仅生成场景、停止、清除图形、导出结果、保存配置/加载配置；回放、传感器覆盖显示、传感器统计和运行状态 |
| 3D可视化 | 右上 | axes3d, ENU坐标系, 自由旋转, 动画回放 |
| 2D俯视图 | 右下 | axes2d, 上帝视角鸟瞰, 距离标尺圈+方位十字线, 动画回放 |

### 13.2.1 响应式布局
GUI 使用 `uigridlayout` 管理主窗口缩放。
- **左侧面板**: 主网格列宽为 520px；采用 `uitabgroup` 将互斥操作分为两个页签，避免 MATLAB R2022 `uipanel.Scrollable` 对固定内部画布的初始位置和滚动范围处理不一致。
  - **场景配置**: 仿真参数和本机配置为固定行，目标配置占用其余高度；目标编辑区自身保留滚动能力。
  - **运行与回放**: 运行控制、回放控制、传感器覆盖显示、传感器统计和状态均位于独立页签内，始终不会被目标编辑区裁剪。
- **右侧3D/2D面板**: 由右侧网格上下各占一半并随窗口大小自适应。

### 13.3 核心功能
- **目标场景生成**: 目标配置区提供场景类型下拉框，支持 `scenario_random_airspace` 默认密集空域场景(50~100批目标, 含交叉/平行贴近航迹)、`scenario_crossing_groups20` 20目标四横四竖棋盘交叉调试场景，以及独立的 `scenario_crossing_close_groups20` 20目标双组近距交叉调试场景。近距交叉场景中A/B两组各10个目标分别按西向东、南向北飞行，在中段90度交叉；组内航路间隔默认300m，B组采用150m半格横向错位，实际交叉距离不低于 `min_approach_distance`（默认20m），不会重合。目标真实高度、速度和RCS均从物理档案取值；对外类型统计为16非战斗机、2战斗机、2导弹，全体目标敌我固定10敌/10我。该选项不替代棋盘式交叉场景。
- **纯平行场景**: `scenario_parallel_separated_groups20` 单独生成20条东向平行航路，标称横向间隔20m，实际间隔加入2%余量约为20.4m，以满足 `min_track_separation_m`（默认20m）和 `min_approach_distance`。不同物理档案的真实速度只造成同航向的前后错位，不会形成航迹交叉；对外类型和敌我比例同近距交叉场景。
- **运行中关闭**: 点击窗口关闭按钮时不再弹出阻塞确认框；GUI立即写入停止/退出请求，仿真循环在当前步完成后跳过不完整结果的统计、动画和评估并安全销毁窗口。进度更新使用 `drawnow` 处理关闭、停止和进度框取消事件，避免关闭请求长期排队。
- **仅生成场景**: 运行控制区的同名按钮生成真值轨迹、全部传感器量测和回放画面，但不调用预处理、平台/体系融合、识别、威胁评估及精度统计。
- **运动模型选择**: CV / CA / CT 下拉选择 (本机和各目标独立配置)
- **CA加速度配置**: 选择CA运动模型时可设置 An(m/s²)、Ae(m/s²)、Ad(m/s²) 三轴加速度
- **传感器勾选**: 6种传感器可独立启用/禁用
- **实时进度**: 仿真过程中实时更新进度百分比和当前检测数
- **实时态势显示**: 真相轨迹生成后即初始化 3D/2D 图层；主循环在传感器、平台级融合、体系级融合和识别完成后按可配置频率刷新雷达监测、ESM方位检测、平台融合和体系融合四类点迹。运行中不再创建模态 `uiprogressdlg`，用户可直接旋转/缩放视图、切换图层或修改显示控制；停止由主窗口“停止”按钮处理。计算仍保持每个 `sim_config.dt` 步执行，显示默认 10Hz，不改变传感器、关联或融合算法。
- **点迹图层、有界尾迹与标签**: 运行页只保留“雷达监测点迹、ESM检测点迹、平台融合、体系融合”四个图层开关；每层旁均提供“最近N步”数值框（默认300，可输入任意正整数），按各自窗口独立显示点迹。不显示雷达/光电/ESM/ADI/ADS-B/TCAS的覆盖范围，也不再提供本机、敌方、我方真值的分色或开关。真值目标和本机的动态轨迹/当前位置均不绘制；仅保留静态本机起点和地面雷达站场景标记，且二者不进入图例，颜色只用于四类数据点迹。点迹坐标按每个仿真步进入有界缓存，故界面刷新频率不会丢失低数据率ESM量测；仿真结束后修改N值或拖动回放滑块，会由已保存的量测/融合历史重建该时间窗口。ESM模型只有方位角，GUI以当前视图内的固定距离作方位投影并明确标注，绝不以真值距离伪造位置。实时面板可设置 5/10/20Hz 或每步刷新，以及当前最多绘制 20/100/300/500/1000 个仿真步或“全部”。有限窗口下每条线最多 500 个顶点；“全部”同时取消时间窗口和顶点上限，用于离线核查，长场景下不承诺交互流畅。标签采用固定 60 个句柄，仅标注当前帧，随对应图层开关显示；雷达标签显示原始 RAE，平台/体系标签显示识别模块输出的标签、置信度和由融合航迹相对机载雷达位置反算的 RAE，绝不使用 `target_id_true` 冒充识别结果。
- **标签渲染与尾迹验证**: 当前点标签使用真实换行符和 `Interpreter='none'`，不再把字面量 `\\n` 交给 MATLAB 文本解释器，避免 `SceneNode` 无效解释器语法警告及其逐帧性能开销。图形对象冒烟验证确认：100步场景从“100步”切换到“20步”后真值线顶点数立即由100变为20；切换“全部”恢复完整历史。
- **起点和当前点**: 仅绘制静态本机起点；本机和全部目标的动态真值轨迹、当前位置与目标起点均不显示，避免与四类数据点迹混淆。
- **显示诊断**: 结果窗口新增“显示诊断”页，记录刷新频率、尾迹窗口、顶点/标签上限和实际平均/最大绘制耗时，用于验证显示层不会成为仿真瓶颈。
- **动画与回放**: 仿真开始前初始化3D+2D动态图层；仿真结束后可从滑块回放完整结果，但每次绘制只保留配置的有界尾迹窗口。
- **结果导出**: 将仿真结果保存为 `.mat` 文件
- **配置保存**: 将当前所有GUI参数(本机/目标/仿真参数/传感器/加速度)保存为 `.mat` 文件
- **配置加载**: 从 `.mat` 文件恢复所有GUI配置, 便于调试和记录
- **轨迹回放**: 仿真完成后支持逐步回放, 可调速度(1x~50x)和步间隔(1~100步), 支持拖拽滑块跳帧

### 13.4 数据存储
所有 GUI 状态数据存储在 `figure.UserData` (app struct) 中，嵌套回调函数通过 `get(fig, 'UserData')` / `set(fig, 'UserData', app)` 读写。

新增回放相关字段:
- `app.anim_data`: animate_trajectories返回的动画数据struct
- `app.playback_timer`: MATLAB timer对象句柄
- `app.playback_playing`: bool, 是否正在播放
- `app.playback_frame`: 当前帧索引
- `app.playback_speed_vals`: [1,2,5,10,20,50] 速度倍率
- `app.playback_skip_vals`: [1,5,10,50,100] 步间隔

### 13.5 plot_3d_scene 接口 (静态绘图, 保留用于命令行模式)
```matlab
plot_3d_scene(ax, ground_truth, sim_config)
```
- `ax`: axes句柄 (由GUI提供或独立figure)
- 坐标系: NED → ENU (X=东, Y=北, Z=上)
- 颜色编码: 本机=蓝, 敌方=红, 我方=绿, 民航=青, 未知=金黄
- 线型编码: CV=实线, CA=虚线, CT=点划线
- 标注: 起点(型号名)、终点(三角箭头)、沿途时间标记
- 需要 `ref_ecef` 参数: 从 `sim_config.ref_lla` 计算

### 13.6 plot_2d_overhead 接口 (静态绘图, 保留用于命令行模式)
```matlab
plot_2d_overhead(ax, ground_truth, sim_config)
```
- 2D俯视: X=东向(E), Y=北向(N), 等比例坐标轴
- 以本机起点为圆心的距离标尺圈 (自动计算合理间距)
- 方位角N/E十字线
- 各目标起点标注高度信息
- 颜色/线型编码与3D视图一致

### 13.7 动画系统 (GUI模式使用)
```matlab
anim_data = animate_trajectories(ax3d, ax2d, ground_truth, sim_config)
draw_anim_frame(anim_data, frame_idx)
```
- `animate_trajectories`: 预计算所有ENU坐标, 设置坐标轴静态元素(起点/参考圈/图例/地面), 创建动态线条和marker句柄, 返回anim_data
- `draw_anim_frame`: 通过 `set(handle, 'XData', ...)` 高效更新显示, 帧号1~n_steps
- 回放由 MATLAB timer 驱动 (固定30fps), 通过 speed_val × skip_val 控制每tick推进的帧数
- 播放/暂停/重置/滑块拖拽均在GUI回调中实现

#### 传感器覆盖范围可视化
- GUI中提供传感器覆盖显示控制面板(复选框: 雷达/光电/ESM/IFF/ADS-B/TCAS)
- 勾选复选框后, 在3D和2D视图中以半透明扇形/球形显示传感器覆盖范围
- 传感器范围跟随本机位置动态更新(播放/拖拽滑块时自动刷新)
- 颜色编码: 雷达(红), 光电(绿), ESM(蓝), IFF(黄), ADS-B(青), TCAS(品红)
- 覆盖范围参数:
  - 雷达: 200km (从sensor_params读取max_range), 方位0-360°, 俯仰-5~60°
  - 光电/红外: 30km (晴天), 窄视场角锥体
  - ESM: 400km 全向球形 (被动接收电磁信号)
  - IFF: 350km 全向球形 (机载应答机接收)
  - ADS-B: 370km 全向球形 (200海里空对空接收)
  - TCAS: 70km 全向球形 (防撞系统有效范围)
- 实现函数: `update_sensor_ranges()`, `draw_sensor_coverage()`, `draw_sensor_cone()`, `draw_sensor_sphere()`

### 13.8 配置保存/加载格式
保存文件变量名: `gui_config` (struct), 包含:
- `save_time`: 保存时间戳
- `sim_time`, `sim_dt`, `rng_seed`: 仿真参数 (字符串)
- `own_lat/lon/alt`, `own_vn/ve/vd`, `own_motion_idx`, `own_omega`: 本机参数
- `own_an/ae/ad`: 本机加速度 (CA模型, 字符串)
- `sensor_enabled`: [1x6] 传感器启用状态
- `n_targets`: 目标数量
- `targets(i)`: 各目标参数 (.id, .type_code, .affiliation, .model_name, .pos_lla, .vel_ned, .rcs, .motion_model, .omega, .acc_ned, .has_iff, .has_adsb, .is_emitter)

---

## 14. 注意事项

1. **不使用面向对象**：所有功能用函数+struct实现，避免 classdef
2. **struct 字段命名一致**：严格遵循第4-5节定义的字段名
3. **坐标系**：内部统一ECEF，传感器输出可为极坐标，在预处理层转换
4. **单位**：距离(m)，速度(m/s)，角度(rad/deg需标明)，时间(s)，频率(Hz)
5. **随机数可复现**：使用 `rng(seed)` 设置随机种子
6. **每次修改后同步更新本文档的开发进度表**
7. **GUI 使用 uifigure/uigridlayout**，配合 App Designer 风格组件 (uidropdown/uieditfield/uicheckbox 等)
8. **除非指定 否则不执行 git操作

## 15. 客户确认项（Initial Client Confirmations）

> 完整甲方确认清单(项目优先级/输出接口/真相标注/性能目标/威胁规则/验收基线/安全级别/联络审批等)
> 已移至 [`docs/client_confirmations.md`](docs/client_confirmations.md)，供项目启动与验收对接使用。

## 16. 2026-07-16 雷达量测坐标与径向速度修正

- 多功能雷达量测绘图不再把本机局部ENU偏移直接叠加到固定参考ENU；现按“本机局部NED → ECEF → 固定参考ENU”完整转换。
- 雷达量测图改为等比例坐标轴，避免三维显示比例对量测散布方向造成额外视觉拉伸。
- 新增 `ground_truth/coordinate/ned_vector_to_ecef.m`，轨迹生成的 `.vel_ecef` 现为真实ECEF速度，不再直接保存NED分量。
- 机载雷达、地面雷达和TCAS的视线速度投影统一在ECEF坐标系计算，消除ECEF相对速度与NED视线向量混用。
- 验证结果：NED/ECEF位置闭环误差 `1.93e-10 m`；无噪声雷达量测绘图回到真值点误差 `0 m`；径向速度误差 `1.14e-13 m/s`；20目标联合在线流程100帧冒烟测试通过。

## 17. 2026-07-16 暂停联合在线动图导出

- `run_joint_online` 暂停调用 `write_joint_track_gif`，默认运行及传入 `saveAnimationGif=true` 时均不再生成GIF，以缩短算法调试阶段的总运行时间。
- 保留 `result.animationGifPath=''` 字段和 `write_joint_track_gif.m` 实现，后续算法稳定后可直接恢复调用。
- 静态融合结果图、雷达量测图以及可选联合诊断图保持不变。

## 18. 2026-07-16 20目标冲突分簇MDA

- `run_joint_online` 的原生量测MDA不再按“全场航迹数大于8”直接退化为逐传感器Hungarian分配。
- 门控后按共享候选量测建立航迹—量测冲突图，将全场问题拆成互不共享量测的独立簇；默认8条及以下的小簇执行完整联合MDA。
- 大冲突簇使用联合量测元组的收益优先近似分配，保持同一量测只能分配一次，并继续使用跨传感器联合新息、属性和质量代价。
- `run_joint_online` 默认每传感器保留2个候选、每航迹最多40个联合元组；可通过 `mdaExactClusterMaximumTarget`、`mdaMaxCandidatePerSensor`、`mdaMaxTuplePerTarget` 覆盖。
- `init_track_master_online` 已显式传递上述三个分簇MDA参数及可选 `mdaTupleGateThreshold`，确保入口覆盖值实际进入关联核心。
- 固定随机种子、12秒/600帧对比：错误关联数 `794 → 154`，已关联量测错配率 `20.92% → 4.04%`，位置RMSE `251.35 m → 171.14 m`；确认参数传递生效后的复测平均单帧 `0.1030 s`、P95 `0.1474 s`，整次运行 `66.2 s`（计时会随机器负载波动）。

## 19. 2026-07-16 联合在线运行进度

- `run_joint_online` 默认输出准备、真值生成、融合循环、后处理四个阶段状态；融合循环默认每5%输出帧数、仿真时间、实际耗时、预计剩余时间、航迹数、确认数及累计转换/关联量测数。
- 新增运行参数 `showProgress`（默认 `true`）和 `progressIntervalPercent`（默认5，可设0.1~100）；低频输出避免逐帧打印拖慢运行。
- 结果新增 `result.runElapsedSecond`，`JOINT_RUN_DONE` 同步输出整次运行耗时。

## 20. 2026-07-16 关联门限收紧

- `joint_fusion_options` 收紧原生量测关联：`gateThreshold 64→20`、联合元组门限显式设为50、`missPenalty 250→120`、缺失传感器代价设为10。
- 新航迹/二次门限调整为 `16/64`，无标识航迹接纳带标识量测的最大距离由20km缩小至3km。
- 雷达关联和更新的径向速度标准差下限均由300m/s恢复至10m/s；低维量测缓存年龄由2s缩短至1s。
- 类型/敌我/RCS代价权重调整为 `2.0/2.0/0.5`，过程噪声位置/速度调整为 `[20,20,10] m`、`[6,6,4] m/s`，雷达/TCAS初始速度标准差调整为300m/s。
- 固定随机种子、12秒/600帧复测：错误关联 `154→119`，已关联量测错配率 `4.04%→3.17%`，关联数 `3810→3749`，位置RMSE `171.14→191.02 m`；P95单帧 `0.1104 s`，整次运行 `49.5 s`。该配置优先减少可疑关联，接受少量漏关联增加。

## 21. 2026-07-16 融合虚线大跨度显示修正

- `build_online_plot_result` 新增 `fusedTrackId(target, frame)`，记录每个真值显示槽位逐帧实际对应的系统航迹号；该字段仅用于显示连续性判断，不反馈给关联算法。
- `plot_main_style_results` 在系统航迹ID切换时插入断点，不再把逐帧真值重映射后的两条不同系统航迹强行连接成大跨度虚线。
- 增加显示层相邻点跳变保护，默认 `maximumFusedPlotStepDistance = 2000 m`；超过该距离的相邻融合点断线，可由调用参数覆盖，设置为 `Inf` 可关闭。
- 修正只作用于静态航迹图，原始 `fusedState`、位置误差、覆盖率、RMSE及关联统计保持不变。

## 22. 2026-07-17 ESM/ADI量测适配与航迹生命周期重构

- 量测适配器新增当前ESM实际输出 `az_emitter`，按一维方位角 `azimuth1d` 进入融合，不再要求不存在的俯仰角；ESM敌我编码统一映射到融合侧编码。
- 量测适配器新增当前ADI/IFF实际输出 `adi_pos`，将绝对经纬高转换到固定参考ENU，再减去本机ENU位置，形成目标相对本机的 `position3d` 量测；经纬高协方差同步换算为ENU米制协方差。
- `native_measurement_model` 与 `initialize_local_track_from_measurement` 新增 `position3d` 支持；IFF传感器协方差修正为配置标准差平方，不再误用本次随机噪声样本平方。
- 航迹确认改为“跨时刻有位置能力量测命中”：雷达、TCAS、ADI/IFF、ADS-B可累计；EOIR/ESM方位量测只能辅助更新，不能累计命中、清零丢失计数或单独维持航迹。
- 新航迹保存最近5个位置/时间历史点。雷达、TCAS等无完整速度量测的航迹在至少2个跨时刻位置点后用最小二乘估计初速，默认连续3次有效命中且速度已初始化后才确认；同一帧多传感器上报只计一次时间命中。
- 新增可调参数 `confirmationKinematicHitCount=3`、`kinematicConfirmationMaximumGapSecond=1.5`、`maximumInitialSpeedMeterPerSecond=1500`、`initialVelocityBlend=0.7` 与 `positionInitialVelocitySigma=300`。
- 定向验证：ESM/ADI/雷达合成量测转换结果为 `3/3`，无跳过；雷达第1次命中未确认、方位辅助量测后命中数仍为1、第3次位置命中后确认且估计速度为 `100 m/s`；TCAS在第2次命中估计速度 `92.89 m/s`、第3次命中以 `98.89 m/s` 确认。3.2秒20目标短场景中ADI/IFF转换/关联均为12条、ADS-B转换/关联均为36条，跳过0条，最终17条航迹中14条确认，位置RMSE为 `19.30 m`。

## 23. 2026-07-17 正式平台级融合接口

- `fusion/run_platform_fusion.m` 已按正式方案实现 `platform_tracks = run_platform_fusion(onboard_meas, ownship_state, sim_config)`，用持久在线会话调用 `platform_fusion/` 原生量测融合核心，彻底移除真值加80m噪声的占位航迹。
- 所有传感器检测项新增 `local_track_id`：它模拟传感器内部已正确完成起批的本地航迹号。每个传感器首次检测到目标时独立分配下一个批号，后续即使漏测或重新出现仍保持不变；不同传感器因数据率、覆盖范围和首次发现顺序不同可得到不同数值，例如同一目标可为 `[radar=1,eoir=9,esm=22,iff=3,adsb=1,tcas=11]`。预处理原样透传，`track_master_measurements_to_fusion` 写入原生量测 `trackId`；滑窗关联只在同一传感器内使用该本地批号，绝不以它跨传感器直接等同目标，也不使用 `target_id_true` 做融合决策。
- 接口边界只接收本机 `radar/eoir/esm/iff/adsb/tcas` 六类量测，主动排除 `ground_radar`；空量测帧仍执行预测和航迹滑行，不会提前清空已有航迹。
- 平台航迹统一输出 `id/time/pos_ecef/vel_ecef/cov/status/source/sensor_attrs/target_id_true`；`sensor_attrs` 按航迹保存雷达、EOIR、ESM、ADI、TCAS、ADS-B已关联报告属性，状态支持 `tentative/confirmed/coasting`。
- `platform_fusion/run_platform_fusion_adapter.m` 为GUI适配层：调用正式平台接口，只向GUI发布 `confirmed/coasting` 航迹，并由平台航迹属性生成识别输入后继续威胁评估。
- MATLAB定向验证通过：存在 `ground_truth_ref` 且无量测时输出为空；误传地面雷达时输出为空；三帧雷达量测由航迹ID 1完成确认且不使用仿真真值ID 999，下一空量测帧输出 `coasting`；雷达RCS与ADS-B呼号均进入 `sensor_attrs`；GUI适配层同步输出1条航迹、识别和威胁结果。

## 24. 2026-07-17 run_joint_online滑行航迹评估修复

- 修复平台航迹新增 `coasting` 状态后，`build_online_plot_result` 仍只保留 `confirmed`，导致已关联到滑行航迹的量测因评估侧找不到航迹而被错误计为 `wrong association` 的问题。
- 关联正确率现在使用全部活动航迹映射 `assignedTrackId`；状态误差和3D轨迹绘图使用 `confirmed + coasting` 已建立航迹，`tentative` 只参加关联诊断。
- `finalize_track_master_online` 的位置/速度误差及覆盖率同步纳入 `coasting`，与GUI发布边界和平台航迹生命周期语义保持一致。
- 20目标3.2秒/160帧定向验证：`fusion_metrics` 与 `fusion_plot` 的关联计数完全一致，均为正确249、错误1、漏关联917；历史中包含140个 `coasting` 样本，位置RMSE为 `19.30 m`，不再出现评估侧将滑行航迹批量误判为错误关联。

## 26. 2026-07-17 run_joint_online虚假航迹指标

- 虚假航迹定义为：当前帧中状态为 `confirmed/coasting` 的已建立航迹，无法在10 km评估门限内与任一真值目标完成一对一匹配。
- `fusion_metrics` 与 `fusion_plot` 新增逐帧虚假航迹数、已建立航迹数、累计虚假航迹样本数、虚假航迹率、最终帧虚假航迹数及最大虚假航迹数。
- 总关联柱状图新增 `False track`，逐帧关联图新增虚假航迹数量和比例曲线；`JOINT_RUN_DONE` 新增 `falseTracks` 与 `falseRate` 终端摘要。
- MATLAB 定向验证通过：人为构造1条真航迹和1条距离真值25 km的滑行航迹，指标为虚假 `1/2`、虚假率 `50%`、最终/最大虚假数均为1；20目标3.2秒/160帧真实短场景中，已建立航迹样本154个、虚假航迹样本0个、最终/最大虚假数均为0，`fusion_metrics` 与 `fusion_plot` 完全一致。

## 25. 2026-07-17 GUI融合入口去重与平台航迹真值标注

- 删除同名的 `platform_fusion/run_fusion.m`，新增 `platform_fusion/run_platform_fusion_adapter.m`；`simulation_gui` 的入口校验和逐帧调用同步改名，工程中只保留 `fusion/run_fusion.m` 一个 `run_fusion`。
- `fusion/run_platform_fusion.m` 输出新增 `target_id_true`。该字段在MDA/EKF及航迹管理全部完成后，使用诊断字段 `rawTruthId` 与 `assignedTrackId` 建立“系统航迹ID—真值目标ID”累计投票映射；未知值为0。
- 真值投票状态与融合 `platform_session` 分离，不回写航迹库，也不参与下一帧代价矩阵、状态更新或航迹管理；空量测和`coasting`帧沿用已有评估映射。

## 27. 2026-07-17 GUI恢复正式融合总入口

- `simulation_gui.m` 的逐帧融合调用由 `run_platform_fusion_adapter(preprocessed, sim_config)` 恢复为正式总入口 `run_fusion(preprocessed, sim_config)`。
- GUI启动时的入口路径校验同步指向 `fusion/run_fusion.m`；平台级、体系级、识别和威胁评估内部实现均未修改。

## 28. 2026-07-19 移除真值后备融合航迹

- 删除 `fusion/run_fusion.m` 在 `system_tracks` 为空时读取 `preprocessed.ground_truth_ref`、以真值位置加噪声和真值速度构造 `source='fallback'` 航迹的分支。
- GUI 保持从 `results.fusion_tracks_history` 绘制紫色虚线；现在其中仅包含正常融合链输出。无可发布融合航迹时，`tracks`、`identity` 和 `threat` 均保持为空，不再将真值衍生结果显示为融合航迹。

## 29. 2026-07-19 GUI仅绘制已确认融合航迹

- `simulation_gui.m` 的 `build_fused_tracks_enu` 新增发布边界：仅将状态为 `confirmed` 或 `coasting` 的融合航迹加入紫色虚线绘图数据；`tentative` 航迹继续在融合器内部进行确认判定，但不再显示。

## 30. 2026-07-19 run_joint_online 快速预览模式

- `run_joint_online(struct('preview', true))` 新增快速预览模式，默认每10个源仿真帧保留1帧进入原有量测转换、MDA、EKF、航迹管理与威胁评估链；可通过 `previewFrameStride` 调整抽帧间隔。
- 预览保留源帧的真实时刻、真值状态和量测生成帧号，并在结果中记录 `result.preview.sourceFrameIndices`；输出真值/历史同步抽帧，便于绘图和指标索引。该模式用于快速观察和调试，因时间分辨率降低，不能替代正式全帧结果作性能对比。
- 入口新增数值运行方式：`run_joint_online(1)` 为正常全帧模式，`run_joint_online(0)` 为默认十倍抽帧预览模式；结构体调用可使用 `runMode=1/0`，且其优先级高于旧的 `preview` 开关。
- 修复预览抽帧期间低维量测缓存去重：对缓存条目的 `sensorId/time` 先验证标量性，异常元数据条目不参与重复判定，避免 `&&/||` 接收向量操作数而中断仿真。
- 修复在线量测融合航迹库的状态契约保护：每帧预测/关联前校验 `state` 为有限6维、`covariance` 为有限6×6；发现空状态或坏协方差航迹时输出带航迹ID的警告并移除，避免 `native_measurement_model` 因索引空状态而中断。
- 修正空 `position` 的真实入口：量测模型中的 `position = state(1:3) - sensorPosition` 在 `sensorId` 为0/空/越界时同样会变空。现在线性化前校验每条原生量测的标量传感器ID、时刻、支持的量测类型及一致的有限 `z/R` 维度；非法量测不进入关联/缓存，且按源索引回填分配结果。
- 航迹确认新增真实时间约束 `confirmationMinimumDurationSecond=2.0`：除连续3次位置命中和速度初始化外，从当前连续命中段首次命中起还必须经过至少2秒才可转为 `confirmed`；正常/预览模式使用相同物理时间标准，命中中断后重新计时。该参数仅推迟航迹发布，不改变量测关联门限。

## 31. 2026-07-19 run_joint_online 虚假航迹率独立绘图

- `plot_main_style_results` 的总关联柱状图仅保留正确关联、错误关联和漏关联，不再混入分母口径不同的虚假航迹率。
- 逐帧关联统计图仅保留正确、错误、漏关联、已分配数量及累计正确率，不再叠加虚假航迹曲线。
- 新增独立的 `fusion false track rate` 图：上半图显示逐帧虚假航迹数与已建立航迹数，下半图显示逐帧虚假航迹率，并在标题中标明累计“虚假航迹样本数 / 已建立航迹样本数”。

## 33. 2026-07-23 运行时内存诊断

- 新增 `evaluation/memory_snapshot.m`：安全读取 MATLAB 进程占用、可分配数组空间和物理内存信息；平台不支持 `memory` 时返回不可用状态，不中断仿真。
- 新增 `memory_monitor_init/sample/should_sample/finalize`：默认每 100 帧记录一次真相生成、传感器、地面雷达、预处理、融合链与历史写入边界的进程内存，结果保存到 `results.memory_profile`。最终汇总 `ground_truth`、各类量测/航迹/识别/威胁/诊断历史的 `whos` 大小，用于定位持续驻留的数据结构。
- 每次初始采样及每个采样帧均覆盖写入 `results/memory_diagnostics_latest.mat`。该文件仅含小型诊断记录；即使 MATLAB 因内存耗尽未生成完整结果，也可读取最后一次采样以查看故障前的进程内存和模块阶段。
- `fusion/run_fusion.m` 在同一采样帧内额外记录平台内融合、体系级融合、综合识别和威胁评估四段的进程内存增量，并随 `diagnostics.memory` 写入历史；该数据用于归因模块边界，不表示 MATLAB 分配器可立即归还内存。
- GUI“运行与回放”页新增“内存剖析”复选框，默认关闭。勾选后用 MATLAB `profile -memory on` 记录函数级 `PeakMem`、累计分配/释放与调用次数；仿真完成后“融合与评估结果”窗口新增“内存诊断”页，同时命令行输出进程基线/峰值、前三个常驻对象和前三个函数热点。函数级剖析会增加时间和内存，仅用于复现问题时启用。

## 34. 2026-07-24 雷达直接起批（默认，跨帧缓存关闭）

- 平台融合默认关闭 `radarTrackletInitiationEnabled`：未关联的 `radar4d` 量测不再进入跨帧雷达起批缓存，也不再执行“历史缓存—当前雷达点”的代价矩阵与匈牙利分配；雷达量测可直接创建暂定航迹。
- 建立暂定航迹后的正式确认门限仍为至少 5 次连续运动学命中；雷达速度也在连续 5 个位置命中后才完成初始化。默认关闭雷达+光电联合确认，确认不再依赖光电同帧命中。
- 保留缓存实现及其同帧去合并保护，仅供后续通过显式配置重新启用；当前 GUI 默认链路不调用该起批缓存。

## 33. 2026-07-24 Platform fusion debug-entry cleanup

- Removed legacy offline demo, replay, plotting, GIF, and track-master import entrypoints from `platform_fusion/`.
- Removed `run_crossing20_platform_diagnostic`, `run_single_target_platform_diagnostic`, and the bearing-only guard smoke test.
- GUI production flow remains `simulation_gui -> run_fusion -> run_platform_fusion -> step_track_master_online`; core platform association, EOIR bearing-track, and radar-initiation functions are retained.

## 32. 2026-07-21 ESM单方位与20目标网格场景

- `esm_sensor.m` 的接口明确为 `az_emitter`：`meas_value` 与 `meas_cov` 均为一维方位角；真实俯仰角只参与ESM内部覆盖判定，不进入传输、关联或识别输入。平台量测适配文档同步改为 `azimuth1d`。
- 恢复 `relative_path` 真值轨迹：`run_ground_truth` 在目标声明相对路径时调用 `generate_relative_trajectory`，目标随本机平移且速度在ECEF坐标系正确叠加，避免本机前飞后目标落入后向盲区。
- `scenario_crossing_groups20` 更新为两组各10目标的四横四竖棋盘航迹：东向/南向严格90度、相邻主航迹间距约1km、每条主线含2~3个同向目标；第2、第4条横向主线各有一对同平面位置但垂直相差约1km的副航迹。目标高度限制为8~10km、总敌我固定为10敌/10我；类型档案（含RCS范围）继承GUI“场景配置”。目标随本机保持在前方约73~87km；真值验证最小三维间距为1000.0m。GUI下方2D视图在该相对有界场景自动使用本机相对局部坐标，以展示棋盘交叉；体系融合航迹绘制前同样减去逐帧本机位移，避免全局ENU轨迹错叠到局部图。上方3D视图保留固定ENU全局态势并明确标注“含本机前飞”，因此其屏幕航迹不应按相对90度交叉解读。紫色虚线表示体系级融合航迹，不是传感器范围；图例只显示本机、敌方、我方和体系融合四类，使用显式固定句柄构造以兼容 R2022 的 `AutoUpdate='off'` 行为；左侧“图层与传感器显示”可稳定切换真值/融合航迹显隐。该距离超过光电典型有效距离，是否检测由各传感器量程决定。
- 平台级融合的逐帧输出一直保存在 `results.platform_tracks_history` 并已用于精度统计，但旧GUI只读取 `fusion_tracks_history`，所以仅能看到紫色体系级航迹。现新增橙色点划线“平台融合航迹”、独立图层复选框和图例项；平台/体系两层都在20目标局部俯视图中减去逐帧本机ENU位置，保证可与棋盘真值轨迹直接比较。
- 图层开关细化为本机、敌方目标、我方目标、平台融合、体系融合五项；20目标场景仅有敌/我两类，其他场景中的未知/民航目标随“我方目标”组统一显隐。为满足甲方联调口径，机载雷达的5m^2基准探测距离和硬上限均改为150km，仍按RCS四次方根缩放；光电晴天、薄雾、小雨的仿真作用距离均统一为150km，以隔离天气衰减影响。这样80km棋盘场景可同时产生雷达、光电量测；该参数是联调假设，不再代表原始规范中的最低保证距离。
- 修复图层开关状态回写：动画初始化完成后必须将含 `anim_data` 的 `app` 写回 `figure.UserData`。此前仿真结束尾部重新读取了动画初始化前的 `UserData` 并覆盖局部 `app`，使复选框回调总是读到空动画数据而直接返回；现已在启用回放控件时回写。为彻底隔离回放等回调对 `UserData` 的覆盖，动画句柄同时存入 `figure` 专用 `appdata('track_anim_data')`，显隐逻辑收敛到可独立测试的 `visualization/set_track_layer_visibility.m`。该修复不改动任何融合算法。
- 150km联调结果（`sim_results.json`，2026-07-21）表明高频光电量测进入后需要算法侧专项调参：总量测325,514，其中雷达50,590、光电259,271；平台融合位置RMSE 2,247m、平均活跃航迹12.42，体系级RMSE 1,743m、平均活跃航迹27.64，识别联合准确率0.9%。与原22/31km量程运行相比，量测增加但航迹/识别恶化；场景和接口链路已通，根因应优先检查平台融合对 `bearing2d` 光电量测的关联门限、低维量测缓存和权重，而不是将纯方位量测伪造成带距离量测。
- GUI运行控制新增“仅生成场景”按钮：生成真值、传感器量测、统计和回放，跳过预处理、平台/体系融合、识别、威胁评估及精度统计；结果保留在 `app.results`，可正常导出。

## 35. 2026-07-27 传感器本地批号参与交叉场景关联

- 六类机载传感器检测项原有的 `local_track_id` 现由 `track_master_measurements_to_fusion` 校验后写入原生量测 `trackId`；`truthId` 继续固定为 0，`target_id_true` 仍只保留在外层诊断统计中，不参与代价矩阵、滤波、起批或航迹管理。
- 平台航迹按传感器分别保存 `sourceTrackId/sourceTrackLastTime/sourceTrackBindCount`，只在同一传感器内部比较本地批号。只有能独立给出完整三维位置的量测可以建立绑定；EOIR/ESM 等纯角度量测可以经MDA独占更新已有平台航迹，但不能依靠批号创建或绑定平台航迹，也不能单独确认、续航、清零或增加失配计数。
- 默认启用本地批号连续性：同批候选降低代价，不同批候选增加代价；确认航迹的有效冲突以及某一批号已有唯一确认归属时可执行硬拒绝。绑定默认有效期 2.0 s，连续收到 2 次新批号后才允许改绑。所有行为均可由 `localTrackContinuityEnabled`、`localTrackContinuityBonus`、`localTrackSwitchPenalty`、`localTrackBindingMaximumAgeSecond`、`localTrackHardConflictEnabled`、`localTrackOwnershipHardEnabled` 和 `localTrackRebindHitCount` 配置。
- 航迹合并不再对不同传感器批号逐元素取最大值，而是保留主航迹已有绑定，仅补齐空缺绑定并合并同批号的最新时间与累计次数，避免把数值更大的批号误当作更可信来源。
- 新增 `test_local_track_id_continuity`：验证适配器透传批号且不透传真值，并构造两条已确认航迹位置交叉、雷达批号不交叉的定向用例；MATLAB R2022a 输出 `TEST_LOCAL_TRACK_ID_CONTINUITY_OK`。
- 新增固定种子 `20260727` 的 20 目标 10 s 开/关消融测试。启用批号连续性后，相比关闭组：错误关联 `1483 -> 1376`、ID 切换 `229 -> 186`、位置 RMSE `2023.780 m -> 1901.883 m`、速度 RMSE `833.420 m/s -> 743.202 m/s`；同时正确关联 `309 -> 290`、漏关联 `8601 -> 8727`、覆盖率 `0.499300 -> 0.470300`，说明交叉错配得到抑制但硬保护会带来小幅拒配代价。该短场景共触发同批候选 1308 次、换批惩罚 516 次、确认冲突拒绝 298 次、唯一归属拒绝 817 次；用于回归和调参，不替代正式全时长场景验收。

## 37. 2026-07-27 平台融合雷达三坐标与整体关联正确率图

- 平台级融合分析会话在采集雷达原始 `[range, azimuth, elevation, rangeRate]` 的同时，按雷达传感器模型的真实坐标约定转换并保存本机局部 NED 坐标；若当前帧提供有效 `ownship_state.pos_ecef/pos_lla`，继续调用 `ned_to_ecef` 得到 WGS-84/ECEF 全局位置。该转换仅用于运行后分析绘图，不回写原生量测、代价矩阵或滤波状态。
- “平台级融合关联分析”窗口新增“雷达三个坐标系”页，分别显示雷达球坐标（方位角、俯仰角、斜距）、本机局部 NED 直角坐标（北、东、地）和 WGS-84/ECEF 全局直角坐标（X、Y、Z）；第4个子图保留径向速度随时间分布。三种位置图均以量测时间着色。
- 原“雷达/ADS-B原始量测”页中的 ADS-B 图保留并拆分为独立“ADS-B原始量测”页。对于旧版分析结果，球坐标和 NED 可由已保存的雷达量测重建；由于旧结果没有逐帧本机位置，ECEF 图会明确提示需要重新运行。
- 新增“整体关联正确率”页：左侧绘制随时间累计的 `正确/(正确+错误)` 与 `正确/(正确+错误+漏关联)` 两种口径，右侧显示正确、错误、漏关联总量，并在标题中标明两种最终正确率。真值仅在关联结束后的离线统计中读取，不参与在线融合。
- 新增 `test_platform_analysis_coordinate_plots`：用方位90度、俯仰0度、距离10 km的已知雷达点验证 NED 结果为约 `[0, 10000, 0] m` 且 ECEF 有效，并实际创建分析窗口确认雷达页4个坐标轴、正确率页2个坐标轴。MATLAB R2022a 输出 `TEST_PLATFORM_ANALYSIS_COORDINATE_PLOTS_OK`；原 `TEST_MDA_TUPLE_TRUTH_DIAGNOSTICS_OK` 与 `TEST_LOCAL_TRACK_ID_CONTINUITY_OK` 同步回归通过。

## 37. 2026-07-27 平台级MDA元组正确性诊断

- 平台融合在MDA关联和航迹更新全部完成后，按原始传感器报告号/检测号把 `target_id_true` 附加到 `frameInfo.mdaDiagnostic` 的副本中；该字段只进入离线结果分析，不参与波门、代价矩阵、元组生成、求解、滤波或航迹管理。
- 平台分析结果新增 `trackTruthMap`，使用整次运行内“平台航迹ID—已关联报告真值”的多数映射作为航迹参考真值；这是评估基准，不是在线航迹身份输入。
- “MDA元组与代价”表新增“元组报告真值、航迹参考真值、离线判定、判定依据”四列。元组内报告真值相互冲突，或唯一真值与航迹参考真值不一致时判为错误；最终选中空元组判为漏检；真值缺失时明确显示未知，不把未知误报为正确。
- 最终选择行按绿色/红色/黄色/灰色分别强调正确、错误、漏检和未知，并在每个详细帧顶部汇总最终选择的四类数量。旧结果文件没有逐元组真值字段，需重新运行GUI仿真后才能得到完整判定。

## 38. 2026-07-28 平台关联“策略过滤”与“漏关联”口径拆分

- 平台逐量测诊断新增 `measurementAssociationEligible` 和 `measurementPolicyFiltered`。未进入任何关联分支的报告属于策略过滤；EOIR纯方位报告现已进入主MDA，因此“无同帧雷达的EOIR”不再属于策略过滤。
- 策略过滤报告不再计入 `missCountBySensor`、漏关联总数、波门候选数均值、歧义率或“正确+错误+漏关联”分母。漏关联仅表示具备关联资格、实际进入关联流程但最终未分配到航迹的报告。
- 独立平台分析GUI将总输入拆为“实际参与关联、最终关联、策略过滤（未参与）、真正漏关联”，时间曲线和总体柱状图同步单列策略过滤；旧结果缺少资格字段时明确提示需要重新运行。
- 新增定向测试：单帧仅含EOIR且没有既有平台航迹时，EOIR实际进入MDA并计为漏关联，但不得独立起批；存在已确认平台航迹时，EOIR可以独占更新该航迹，同时不得建立源批号或局部航迹绑定。

## 39. 2026-07-28 基于传感器局部航迹批号的滑窗平台融合

- 正式链路 `run_platform_fusion -> step_track_master_online -> update_measurement_fusion_track_bank` 新增平台内部 `localTrackBank`。局部航迹以 `(sensorId, local_track_id)` 为唯一键，同一传感器内部已关联滤波的后续点只追加到对应批号，不在平台侧重新进行点级归批；不同传感器的相同批号和同一传感器的不同批号均完全隔离。
- 每个原生量测同步保存上报时刻的本机固定参考 ENU 位置/速度。平台关联使用该局部航迹最近 N 秒内的点，将平台航迹反向预测到各点时刻，在传感器原生量测空间计算时间衰减平均 NIS；当前点仍须通过硬波门。历史点只参与窗口代价和首次状态估计，每帧仅用最新上报点执行一次平台 EKF 更新。
- 默认关联窗长/起批点数/最大点间隔按 `radar/eoir/esm/iff/tcas/adsb` 分别为 `[3,3,3,3,3,3] s`、`[5,0,0,3,3,2]`、`[0.5,0.5,3,3,3,3] s`。独立 `platform_fusion_window_settings_gui` 的“关联窗”单位已改为秒；参数保存于 MATLAB preferences 并在下一次平台融合会话建立时生效，EOIR/ESM 起批点数强制为 0。
- 雷达、ADI/IFF、TCAS、ADS-B 局部航迹达到门限后可创建 `confirmed` 平台航迹。雷达5点只对初始位置做信息加权，初始速度采用最新径向速度先验，切向速度至少观察3s并只拟合稳定尾窗；TCAS 单源目标第1/2点只积累，第3点直接建轨并立即绑定。TCAS排他性起批和原距离门限保持不变，不强行禁止形成P2。
- 由局部航迹建立的平台航迹立即硬绑定；普通关联连续 2 次选择同一平台航迹后绑定。2026-07-29 起，已绑定批号的后续报告直接分配给原平台航迹，不再经过窗口验证或连续失败解绑；只有原平台航迹已被删除时才清除绑定并恢复普通关联。平台航迹失配只在其已绑定的全维传感器实际采样时累计，TCAS 单源航迹不会因中间雷达帧而产生虚假失配。
- 平台分析窗口新增“局部航迹滑窗”页，显示传感器、批号、累计/窗口点数、平台航迹、即时代价、最近N秒总体代价、MDA所选代价和判定原因；单目标页增加雷达/TCAS/ADS-B本地批号到平台航迹ID的变化摘要，并可直接打开独立滑窗参数窗口。以上真值只用于运行后筛选与正确性诊断，不进入滑窗代价、绑定、起批或滤波。
- `test_platform_local_track_window` 覆盖不同传感器批号隔离、按秒截窗、运动方向消歧、雷达5点、IFF/TCAS 3点、ADS-B 2点起批、雷达3s速度bootstrap、EOIR同帧修正雷达首点、纯角度禁起批、TCAS单源节奏及正式入口；相关平台回归均输出 `OK`。

## 40. 2026-07-29 平台融合GUI同款经典3D Figure

- `platform_fusion/show_platform_fusion_gui_3d_figure.m` 新增经典 MATLAB `figure + axes` 三维调试图。坐标使用与 `simulation_gui` 相同的固定参考 ENU，视角固定为 `view(30,25)`，并复用主 GUI 的坐标范围、地面参考面、起点标记、目标敌我颜色、CV/CA/CT 线型、本机蓝色轨迹、地面雷达站标记和橙色点划线平台融合航迹样式。
- 该图只读取平台融合模块拥有的数据。真值和本机轨迹仅作为调试背景，平台融合航迹为估计输出；不读取体系融合航迹，也不让显示数据进入关联、起批、绑定或滤波。经典 Figure 默认启用旋转工具栏，可用于数据光标、缩放、旋转和直接调试图形对象。
- `build_platform_fusion_gui_3d_debug_data` 在平台分析结束时从 `sim_config.ground_truth_ref` 提取完整本机/目标 ECEF 轨迹、目标编号、敌我属性、型号、运动模型、相对场景标志和地面雷达位置。结果保存为分析 MAT 中的 `gui3dDebug`，版本升级为 `platform-association-analysis-v4`，因此关闭 GUI 后仍可重新加载同一张 Figure；旧版结果缺少该字段时会提示重新运行。
- 平台分析设置新增 `showGui3dFigureAfterRun`，默认开启且独立于原分析窗口开关。`platform_fusion_analysis_settings_gui` 可分别控制“运行后显示分析窗口”和“运行后显示GUI同款3D Figure”，并提供“打开3D Figure”按钮；分析窗口顶部也新增手动打开按钮。本次未修改 `simulation_gui.m`。
- `test_platform_analysis_coordinate_plots` 新增完整三维数据构建、MAT 保存/重新加载、经典 Figure 创建和样式检查：确认单一经典三维坐标轴、`view(30,25)`、本机图层、平台融合图层及全局轨迹标题。MATLAB R2022a 输出 `TEST_PLATFORM_ANALYSIS_COORDINATE_PLOTS_OK`。

## 41. 2026-07-29 平台量测ENU/ENT、确定绑定直分配与诊断日志

- 雷达/TCAS ENU-ENT不再占用平台分析GUI页签，改由普通 MATLAB 2×2 Figure 独立显示：第一行显示雷达相对 `sim_config.ref_lla` 的 ENU 和 ENT，第二行以相同方式显示 TCAS；ENT 定义为三维 `[E, N, T]`，其中 `T` 为量测时刻。各传感器量测按时间排序后以带 mark 的线连接，并在四幅图中叠加按平台航迹 ID 分段、按时间排序的带 mark 平台融合航迹。
- GUI 同款经典 3D Figure 的平台融合航迹改为橙色点划线加菱形 mark；长航迹只稀疏显示 mark，轨迹线与末端标记仍保留，避免 50 Hz 长时仿真把图形对象压满。
- 两级确定绑定均改为直分配：平台级 `(sensorId, local_track_id)` 已确定绑定且原平台航迹仍存在时，后续报告不再进入瞬时波门、滑窗 NIS、GNN/JPDA/MHT/MDA 或解除绑定计数，而是从求解器竞争集合中剔除并在求解后直接写回原平台航迹；体系级 `platform_id <-> ground_id` 已通过 M/N 确认后，只要数据包中的地面局部航迹和历史快照中的平台航迹仍存在，就先锁定一对一直分配，剩余未绑定行列才进入 6D 波门与匈牙利关联。原绑定目标已删除时才恢复普通关联。平台级逐传感器新增 `directAssignedCountBySensor`，逐量测判定记录“确定绑定，直接分配”。
- 新增 `write_platform_fusion_diagnostic_log`。平台分析结束时默认生成 `platform_fusion/results/platform_fusion_diagnostic_latest.log`，记录关联汇总、逐传感器输入/分配/确定绑定直分配、错误关联事件、同一真值的平台航迹 ID 切换/断批事件，以及按平台航迹和总体统计的 ECEF 位置 RMSE、中位数、P95、最大误差。真值只在在线融合完成后用于该离线诊断，不回写关联、绑定、起批或滤波。分析 MAT 版本升级为 `platform-association-analysis-v5` 并包含 `diagnostic` 与日志路径。
- 平台分析设置新增诊断日志保存开关、路径展示和“打开诊断日志”按钮。`test_local_track_id_continuity` 增加“原始代价为无穷仍按确定绑定直分配”的平台级回归；新增 `test_system_confirmed_binding_direct_assignment`，让已确认体系绑定在 6D 马氏距离越过门限后仍直接分配；`test_platform_local_track_window` 继续验证 TCAS 起批/续批；`test_platform_analysis_coordinate_plots` 验证分析GUI中不再存在ENU-ENT页签、独立Figure含4幅ENU/ENT图、量测/平台 mark、3D mark、v5保存结果及日志三类核心章节。

## 42. 2026-07-29 单目标P1雷达起批、EOIR独占MDA与协方差一致性修复

- MDA前局部航迹多帧NIS由“最近点数”统一改为“最近秒数”，配置字段为 `associationWindowSecondBySensor`，六类传感器默认均为3s。窗口点按报告时间截取，使用时间衰减平均NIS；当前点硬波门、历史权重上限0.7、各传感器起批点数及最大点间隔仍分别配置。
- 只有雷达、ADI/IFF、TCAS、ADS-B等完整三维位置报告可以创建和绑定平台航迹。EOIR始终作为 `bearing2d` 进入主MDA，可在没有同帧雷达时独占更新已有平台航迹，但不能独立起批、建立源批号/局部航迹绑定、确认或维持航迹；EOIR-only帧不增加或清零失配计数，若同帧已绑定全位置传感器实际采样但未关联，则即使EOIR更新成功仍按该全位置传感器周期累计一次miss。
- 雷达5点起批不再用短窗笛卡尔位置斜率直接声明三维速度收敛。初始位置采用5点完整位置协方差的信息加权均值，避免最后一个3°俯仰离群点直接成为平台首点；初始速度只保留最新径向速度先验，至少积累3s后仅用最近2.4s稳定尾窗估计切向速度，完成后不再反复用历史位置覆盖滤波速度。
- 同一帧内雷达刚建立全位置平台航迹后，若EOIR对本帧新航迹只有一个有效候选，则立即以EOIR方位/俯仰更新该航迹首点，但仍不建立EOIR绑定。雷达固定绑定在MDA求解后写回，EOIR在MDA中独立竞争，二者随后进入同一批原生量测更新，消除“雷达先剔除导致EOIR无联合元组”的逻辑死锁。
- P1位置协方差在含雷达的更新帧采用“雷达距离+最佳可用角度”构造下界：有EOIR时使用EOIR角协方差，无EOIR时使用雷达角协方差，防止重复更新把P压到与公里级实际误差不相称。未改TCAS距离门限、MDA门限或TCAS排他性起批策略，也未禁止P2。
- 对2026-07-29 15:58旧结果的离线核对：P1首点0.50s的固定ENU为 `[40714.5,57256.3,4205.7] m`，真值为 `[43067.3,55610.3,8612.2] m`；对应第5个雷达点俯仰为-3.09°，在约70.3km距离上造成-4.41km高度误差。EOIR在0.54s后把高度拉回8056m、0.56s回到8625m，证明异常是首个雷达起批点而非错关联或ID切换。
- 固定种子单目标12s验证：雷达/EOIR对P1关联123/504次，首点位置误差558.6m、最大592.1m、误差中位数144.1m，位置NEES中位数0.79、P95为4.66；速度峰值310.1m/s、4s后速度中位数263.1m/s，3s bootstrap正常开始并结束，最终仅1条平台航迹。`test_platform_local_track_window`、`test_mda_tuple_truth_diagnostics`、`test_local_track_id_continuity`、`test_platform_analysis_coordinate_plots` 均通过。

## 43. 2026-07-29 GUI体系航迹按ID分色

- `simulation_gui` 的体系融合航迹不再全部使用同一种紫色。GUI根据本次结果中的体系航迹ID排序，并通过 MATLAB `lines` 色板为每条航迹分配稳定颜色；同一航迹的3D/2D轨迹线和末端方形标记保持同色，回放过程中颜色不随帧变化。
- 颜色只用于显示，不改变平台融合、体系融合、关联、滤波或航迹管理。图例仍保留单一“体系融合航迹”类别。

## 44. 2026-08-11 T2TA 历史关联状态精确 RMSE

- `run_system_fusion` 保留第41节的体系确认绑定直分配、原始 `distance_matrix` 与剩余行列 Hungarian 逻辑，仅扩展离线微观日志。schema v2 事件新增 `sample_time`、`platform_state_time`、`platform_assoc_pos_ecef`、`platform_assoc_vel_ecef`、`association_confirmed`、`window_hits`；其中平台关联状态与 6D 马氏距离使用同一 `z_pred`，记录的是报文物理采样时刻实际参与关联的历史预测状态，不是8秒后到达时刻的当前平台状态。
- 微观日志继续用 `.time` 表示数据包到达/消费时刻以兼容原甘特图；`rejected` 事件统一使用 `NaN` 平台状态、`association_confirmed=false`、`window_hits=0`。仿真 reset 时立即覆盖保存带完整字段的空结构数组和 `t2tf_micro_log_meta.schema_version=2`，避免新一轮首包到达前误读上一轮日志。
- 新增纯评估函数 `evaluation/compute_t2ta_rmse.m`。仅对 `status='correct' && association_confirmed=true` 的事件，在 `sample_time` 线性插值对应目标真值，计算单事件三维位置误差及按 `(ground_id, platform_id)`、时间连续性分段的 `sqrt(mean(||e||^2))`。空间快照不再参与精确 RMSE；`t2tf_3d_spatial_log.mat` 只保留给3D诊断视图。
- `T2TA_tracks_analyze.m` 的主函数名与文件名统一；默认路径由脚本所在项目解析，自定义微日志路径的真值和空间日志从同一结果目录读取。schema v2 显示采样时刻误差、分段及总体 RMSE；旧日志继续显示甘特图和可用的3D信息，但明确提示精确 RMSE 不可用。空日志、缺字段、损坏 MAT 和非法真值使用稳定错误标识；空间日志在点击3D后惰性加载、校验并由 `onCleanup` 关闭进度框。
- 宏观分页显式保存页签与坐标轴映射，并验证点击对象属于当前宏观轴，避免点击目标表格或3D按钮时误清空多选。3D轨迹提取对数值空航迹、缺字段及非法ECEF位置安全跳过。
- 新增 `test_compute_t2ta_rmse`、`test_t2ta_analyzer_smoke`、`test_t2tf_micro_log_rmse_schema` 和统一入口 `run_t2ta_rmse_tests`；同时扩展 `test_system_confirmed_binding_direct_assignment` 验证 `time=32`、`sample_time=24`、历史平台状态、3/3确认及 `d2>200` 直分配。MATLAB 回归输出 `ALL_T2TA_RMSE_TESTS_OK`。

## 45. 2026-08-20 量测源全局唯一标识

- 原始量测结构体 `sensor_meas` 新增 `source_uid`。机载传感器采用 `onboard_<sensor_type>_<sensor_id>`，地面雷达站采用 `ground_radar_<station_id>`，例如 `onboard_radar_1` 与 `ground_radar_1`。
- 这是向后兼容的接口扩展：原有 `sensor_id` 和 `sensor_type` 均保留，现有平台融合、体系融合、识别和威胁评估算法不需要修改。地面雷达 `sensor_id` 继续表示站号，用于匹配 `sim_config.ground_radars(i).id`。
- 后续跨模块日志、索引和外部接口不得只以裸 `sensor_id` 作为量测源主键；应优先使用 `source_uid`，兼容旧接口时使用 `sensor_type + sensor_id` 复合键。

## 46. 2026-08-24 逐融合航迹传感器批号绑定与综合识别取数

- 不新增全局映射表，也不新增独立第二输出。平台内部融合航迹以 `recognitionSourceTrackId/LastTime/BindCount` 维护各传感器的局部航迹批号；同一批号连续关联即累加，候选批号连续命中 `localTrackRebindHitCount`（默认2）后才切换，避免单帧误关联造成识别属性跳变。
- 对外的每条 `track_master` 航迹新增 `sensor_batch_bindings` 结构体数组，元素包含 `sensor_id`、`sensor_name`、`sensor_batch_id`、`platform_fusion_batch_id`、`last_association_time`、`association_count`；其中 `platform_fusion_batch_id` 与发布该记录的平台航迹 `track.id` 相同，使单条记录可独立表达“传感器局部批号→平台融合航迹批号”。体系级融合仅透传该字段，不改变体系级关联和滤波。
- 综合识别用 `(sensor_id, sensor_batch_id)` 在本帧预处理量测中精确找到对应 `local_track_id` 的属性，并只将该类当前成功匹配的传感器报告写入识别历史；在线流程以融合航迹 `id` 作为识别批号，`target_id_true` 仅保留给离线评估，不参与属性匹配或历史写入。
- 兼容原有已发布的 `sensor_attrs` 读取方式，并保留 EOIR、TCAS 的属性入口；新增 `test_sensor_batch_bindings` 覆盖公开字段、无真值映射查询和识别输出。

## 47. 2026-08-25 融合评估结果窗口可重新打开

- `simulation_gui` 的“运行与回放”页新增“查看评估”按钮。仅在完整融合链成功结束后启用，可重新打开本次已保存的 `results` 中的平台内航迹融合、体系级融合、综合识别、威胁评估、内存诊断和显示诊断页面。
- 自动结果窗口改为主界面完成最终帧绘制后再创建，避免最后一帧绘图刷新将新窗口遮挡。`仅生成场景` 仍明确不产生融合、识别、威胁或内存评估数据，按钮保持禁用，防止将场景结果误当作算法评估。

## 48. 2026-08-26 长时仿真收尾阶段与内存热点采样上限

- 完整仿真的主循环到达 `n_steps` 后，还需离线汇总平台融合精度、体系融合/识别/威胁指标、识别准确率、内存诊断和最终显示数据；GUI 在这些阶段明确显示收尾状态，不再把“步骤 100%”误显示为全部工作已经完成。
- 进程级内存采样、保留对象大小和各融合模块峰值继续覆盖全程。勾选“内存剖析”时，MATLAB 函数级 `profile -memory` 仅采样前 `function_profile_max_steps=1000` 步并在该时刻立即收集热点，避免 15000 步长时会话在最终 `profile('info')` 处长时间阻塞结果窗口和按钮复位。
- 内存诊断页标注函数级热点的采样步数；该热点列表用于定位高分配函数，不再被误解为完整运行期间的逐函数内存总账。
- 收尾阶段每个耗时统计任务开始前都会重新读取“停止”状态。用户在收尾状态下点击“停止”时，当前阶段结束后即退出，不产生不完整的评估窗口或结果文件。

## 49. 2026-08-26 长时仿真历史内存收敛

- `simulation_gui` 的 `results.*_history` 从逐帧保留完整运行态对象改为 `compact_runtime_v1` 快照：保留轨迹的 ID、时间、ECEF 状态、协方差、状态和离线真值关联字段；保留识别的发布结果、`recognition_v2` 与 `recognitionTruth_v2`；保留威胁发布字段、计时和内存诊断。识别的传感器证据/D-S 中间量、威胁中间量，以及 diagnostics 中重复的三类航迹不再写入历史。
- 此变更不改变当前帧的融合、识别或威胁计算；完整 `ground_truth` 与 `sensor_meas_history` 仍保留，回放、轨迹绘制、RMSE、综合识别准确率、威胁汇总、计时和内存页继续使用历史中的必需字段。`results.history_storage='compact_runtime_v1'` 用于标识新结果结构。
- `run_platform_fusion` 在平台分析未显式开启时不再让在线会话复制 GUI 已保存的全帧 `trackHistory/frameDiagnostics`；平台分析显式开启时仍保留其专属诊断历史，行为不变。
- 新增 `evaluation/compact_runtime_history_frame.m` 和 `evaluation/tests/test_compact_runtime_history_frame.m`。该测试构造含大中间量的单帧，确认快照剔除冗余字段、离线指标与识别准确率接口仍可用，并输出 `TEST_COMPACT_RUNTIME_HISTORY_FRAME_OK`。
- `collectRecognitionAccuracyFromIdentityHistory` 原先在每个识别样本上反复拼接结构体数组，长时运行约36万样本时出现 O(N^2) 复制，导致 GUI 长时间停在“正在汇总综合识别准确率”。现新增 `includeSamples` 参数：GUI 以 `false` 直接线性累计类型、敌我、军民和类间正确数，不再重复保存样本；原始逐帧 `recognition_v2/recognitionTruth_v2` 仍在 `fusion_identity_history`，默认 `true` 的三输出接口继续兼容离线调用。

## 50. 2026-08-26 主窗口关闭语义

- 点击主窗口 X 时，无论仿真、收尾统计或回放是否进行，界面都会立即销毁，并同时关闭已打开的融合评估窗口、停止回放 timer。运行中的计算链通过后续 `gui_is_alive()` 检测退出；单次不可中断模块调用仍会完成当前调用，但不再保留一个无法关闭的界面或要求用户用任务管理器结束 MATLAB。

## 51. 2026-08-27 端到端耗时拆分

- 完整仿真结果新增 `results.runtime_timing`，以不改变算法链的外层计时记录真相轨迹、初始视图、机载传感器、地面雷达、预处理、完整融合链、紧凑历史快照、实时点迹缓存、实时绘制、进度/GUI事件、离线指标/内存汇总和最终回放视图初始化的墙钟耗时。
- “融合与评估结果”新增“耗时拆分”页，所有外层阶段展示秒数与占总运行时间的比例；平台融合、体系融合、综合识别、威胁评估继续作为“融合链总计”的内部明细展示，禁止与融合链总计重复相加。
- 未归入上述阶段的 `drawnow`、内存采样、数组拼接及其他调度会明确归为“其他/未细分调度”，用于避免将端到端耗时误全部归因于绘制或算法。旧运行结果没有 `runtime_timing`，重新运行后才会出现该页签。

## 52. 2026-08-30 统一五类目标类型

- 仿真侧正式类型码收敛为 `1战斗机/2非战斗机/3导弹/4舰船/5其它/0未知`。`config/target_type_catalog.m` 为仿真、传感器、融合航迹和显示的统一目录；识别和威胁分系统须按双方约定独立适配该接口。
- 具体型号只保留为物理参数和传感器特征参考。既有民航、直升机、运输机和预警机型号全部输出为非战斗机(2)，不再作为独立识别或显示类别；20目标结构化场景的对外分布为16非战斗机、2战斗机、2导弹。
- 四个场景的代码注释、随机场景参数表和 README 已明确区分“对外目标类型”与“内部物理参数档案”；B737、AH-64、Y-20、KJ-2000 等不再作为类型显示或接口值。
- 新增 `evaluation/tests/test_target_type_taxonomy.m`，持续验证仿真侧五类目录、目标数据库、四个场景的类型码及三个20目标场景的16/2/2类别统计。

## 53. 2026-08-31 目标配置列表显示与型号映射核对

- 修正目标配置列表的格式化参数：列表现在固定显示“类型 | 型号 | 敌我 | 高度”，不再将高度数值错误作为字符串参数输出，避免出现乱码和空的 `Alt=`。
- 物理型号数据库未因五类类型收敛而替换：`F-16` 映射为战斗机(1)，`BrahMos` 映射为导弹(3)，`AH-64/P-3C/B737/MQ-9/Y-20/KJ-2000` 映射为非战斗机(2)。型号下拉框切换时仍自动同步默认类型与 RCS，用户也可按需手工选择类型。
- 修正文档中 `MQ-9` 被误记为其它(5)的条目，并在 `test_target_type_taxonomy` 中增加型号到五类类型映射的回归断言。

## 54. 2026-08-31 场景配置窗口语义清理

- GUI 的“场景配置”窗口改名为“随机场景与物理档案配置”。档案表新增“代表型号”列，明确 B737、AH-64、Y-20、KJ-2000 等是同属非战斗机(2)的不同物理参数档案，不是重复的目标类型。
- 高度、速度和 RCS 档案范围传递给全部四个内置场景；最小/最大距离及平行贴近间距系数明确标为仅对“随机空域”场景生效。
- 删除未被场景生成逻辑读取的 `sim_config.scenario.range_resolution` 和对应 GUI 编辑项。机载雷达的实际距离分辨率仍由 `config/sensor_params.m` 管理，未作任何改变。
## 55. 2026-08-28 多站体系级关联融合迁移到 ram_good

- 以同事的`ram_good/track`为唯一新基线迁移原`track`中阶段A～G的多雷达站、
  多独立数据链体系级关联融合；没有用旧项目整体覆盖新项目，因而保留了
  `function_profile_max_steps=1000`、紧凑GUI历史、运行耗时拆分等低内存改动。
- `fusion/run_system_fusion.m`继续作为唯一公开入口。新增加的生产功能函数统一
  整理到`fusion/system_fusion/`，包括状态初始化、盲区冻结预测/聚类、
  平台—盲区接管、接管贡献投影、盲区输出组装和体系内部历史压缩；项目已有
  `addpath(genpath(project_root))`可自动发现该子目录，不修改`run_fusion.m`。
- `sim_config.system_fusion`正式加入新基线默认配置：各站默认1 s独立发送，
  站级批号分别从1开始，平台与盲区关联均使用复合身份，盲区状态采用
  `best_source`而不是CI/平均。原`memory_monitor`配置保持原样。
- 新增`compact_system_fusion_platform_history`。体系内部30 s平台历史只保留
  `id/time/pos_ecef/vel_ecef/cov/target_id_true`，不再把完整平台来源、属性和
  `sensor_batch_bindings`复制保留1500帧；当前帧实时`platform_tracks`及最终
  `system_tracks`中的绑定不受影响。新增纯内存单元测试覆盖字段投影、输入不变、
  空输入和非法输入。
- 多站离线分析脚本和复合身份评估函数迁入隔离副本。T2TA三维逐站航迹直接
  使用微观日志中的`ground_pos_ecef`，本次不修改`run_fusion.m`空间日志代码，
  不新增GUI历史写盘或磁盘回放功能。
- 由于迁移时原始`ram_good/track`正在MATLAB中执行长时低内存仿真，所有工作
  先落在`ram_good/.system_fusion_migration/track`；原仿真结束后按45项精确
  清单落入正式目录，没有复制`results`、`simulation_gui.m`或`run_fusion.m`。
- 正式验证完成：45个迁移文件SHA-256差异数为0；六个专用生产函数的
  `checkcode`提示数均为0；`run_system_fusion`只有6项既有动态扩容/未使用
  返回值类提示，无语法错误；全量回归输出`ALL_T2TA_RMSE_TESTS_OK`，未修改的
  `run_fusion`按原两输出接口集成测试输出`RUN_FUSION_RAM_GOOD_INTEGRATION_OK`。
- 最小集成测试确认`run_fusion.m`仍具有既有的相对`results/`目录约束。该问题
  属于同事的总调度/空间日志边界，本次没有修改；在GUI正常项目工作目录及测试
  预建目录条件下接口通过。
- 详细范围、目录和验收项见
  `docs/ram_good_system_fusion_migration_report.md`。

## 56. 2026-08-28 地面数据链原始识别属性接口升级

- 体系级模块的正式数据链单目标属性由旧版`rcs/type_code/iff_code/model_name`
  升级为`rcs/type_code/friendfoe/military`。每目标报文字段总数仍为13，
  只替换两个上游实际无法提供的属性字段，没有新增报文负载字段；状态、报文、
  接收缓存、关联微观日志和状态诊断日志的契约版本同步提升为schema v4。
- 地面雷达量测属性采用明确的一对一映射：`attributes.rcs -> rcs`、
  `attributes.type -> type_code`、`attributes.friendfoe -> friendfoe`、
  `attributes.military -> military`。`interClass`不再进入体系数据链；体系级不根据
  其他字段推测敌我或军民属性，也不执行属性投票、平均、置信度融合或语义改写。
  `rcs_meas/type_code/target_type_code/iff_code`仅作为旧测试或旧输入的读取别名，
  正式对外结构不再包含`iff_code/model_name`。
- 数值0和缺失哨兵-1严格区分。只要上游字段存在且为有限标量，包括取值0，
  就原样写入站级航迹、数据链报文、接收缓存和逐站属性报告；仅当字段不存在、
  为空、非数值、非标量或非有限数时才保留-1。因此当前上游用0填充RCS时，
  体系结果会忠实呈现0，而不会误显示为“数据链传输丢失”。
- 平台确认关联目标与盲区目标都通过`datalink_attribute_reports`按
  `(station_id, station_track_id)`逐站罗列原始属性。盲区输出中既有的聚合
  `sensor_attrs`仍保持平台/机载通用接口，其中`iff_code`和EOIR/ESM的
  `model_name`属于另一接口，不用任何单站地面属性覆盖；综合识别应读取逐站报告
  才能区分多个雷达站各自的原始证据。
- 只读追踪确认模块外RCS为0的直接原因不在多站循环：
  `ground_truth/run_ground_truth.m`已保存真实目标RCS，
  `sensor_models/run_ground_radar_models.m`只是逐站独立调用同一个地面雷达模型；
  但`sensor_models/ground_radar_sensor.m`没有像机载`radar_sensor.m`那样读取
  真值RCS并生成带误差的RCS量测，而是先将RCS留空，再由属性补全逻辑写成0。
  因而单站和多站理论上都会得到0，多站只让该现象同时出现在更多报告中。
  按项目边界，本次没有修改任何地面雷达模型、总调度、GUI历史或磁盘保存代码。
- 回归验证通过阶段A状态契约、阶段B站级跟踪、阶段D多站平台关联、阶段E盲区
  多链融合、阶段F平台接管、确认绑定直分配、传感器批号绑定及T2TF微观日志
  schema测试；其中绑定测试专门覆盖`rcs=0`仍原样输出。阶段C独立链路测试的
  在线诊断站号/时延正确，但磁盘微日志元数据仍出现默认站号`[1 2 3 4]`和默认
  时延`[8 8 8 8]`，与本次属性变更无关，且属于用户明确禁止修改的同事磁盘
  保存边界，因此本次仅记录现象，没有越界修复。

## 57. 2026-08-31 T2TA关联总览每页目标数调整

- `T2TA_tracks_analyze.m`上方“多雷达站—平台航迹关联状态总览”由每页最多
  10个物理目标调整为每页最多5个。四站1 Hz数据下，每个物理目标需要同时
  展示多条站级子线以及建立中、确认、错联和拒绝标记，减少单页目标数可明显
  增加目标主行和各站子线之间的纵向间距，降低标记重叠。
- 页数、每页首末目标以及页签标题继续由同一个`page_size`参数自动计算；
  100个目标会生成20页，最后一页不足5个目标时只显示实际剩余目标。
- 本次只改变宏观总览的视觉分页，不改变微观日志、关联正确性判定、RMSE、
  下方逐站详细分页、右侧目标多选、三维航迹显示或任何在线融合算法。

## 58. 2026-09-01 确认直分配主动打破状态机

- 平台关联账本不再把`confirmed_direct`解释为永久绑定。每份本站数据链报文在
  强制分配前按同一历史对齐状态重新计算6维马氏距离与ECEF位置差；健康关系
  继续直分配，首次软异常进入`suspect`并只维持一帧，连续第二次软异常在
  当前帧分配前解除确认，任一硬异常则在首个异常报文立即解除。
- 默认参数位于`sim_config.system_fusion.platform_assoc`：软复核门限200、
  硬马氏门限800、硬位置差10000 m、连续软异常次数2。首次关联门限仍为200，
  首次确认仍为M/N=2/3；本阶段没有实施门限收紧、最优/次优候选差值或多站
  一致性判决。
- 主动打破按`(station_id, station_track_id, platform_id)`逐关系执行：置
  `confirmed=false`、清空原M/N窗口并释放地面行/平台列参加同帧Hungarian；
  账本条目保留为`broken`供诊断，原组合若重新进入波门必须重新累计2/3证据。
  不同雷达站指向同一平台的其他正确关系不被连带降级。
- 平台账本新增`health_state`、连续复核异常数、最近复核/有效时刻、最近d2、
  位置差、打破时刻/原因和累计打破次数；微观日志、耗时统计及状态诊断快照
  增加对应只读字段，使后续离线结果可区分`confirmed/suspect/broken`，在线
  决策仍不读取`target_id_true`。
- 主动释放首次让旧影子盲区航迹重新接收成员时，暴露了历史空主来源标识参与
  MATLAB标量短路判断的边界。`update_blind_track_bank`现仅在主来源站号和批号
  均为有限数值标量时解释为已有来源；空值、NaN或非标量按首次初始化处理。
- 新增`test_system_confirmed_binding_break_state_machine`，覆盖软异常第一帧维持、
  第二帧打破、20 km硬异常首帧打破、账本诊断以及平台输出旧地面绑定释放；
  原确认直分配测试改为验证软门限内健康关系不受影响。排除历史`results`目录
  的干净MATLAB路径下，11项体系融合测试全部通过。

## 59. 2026-09-01 盲区确认直分配主动打破第一阶段

- 阶段E盲区成员关系不再把`confirmed_direct`解释为永久绑定。每个本步新到达
  的数据链成员在强制直分配前，都会与“上一正式盲区航迹外推到当前时刻”的
  冻结预测重新比较。复核必须发生在当前成员更新盲区状态之前，防止同一份错误
  报文先改写主来源状态、再用改写后的状态证明自己一致。
- 盲区关系正式采用`confirmed -> suspect -> broken`健康状态机。6维马氏距离
  小于等于软门限时保持确认并清零连续异常；第一次软异常进入`suspect`且只
  容忍当前一包继续直分配；连续第二次软异常在本包分配前主动打破；非有限
  状态、越过硬马氏门限或越过绝对ECEF位置差门限时，在第一份异常报文立即
  打破。
- 默认复核配置位于`sim_config.system_fusion.blind_assoc`：
  `direct_recheck_gate_6d=200`、`direct_hard_break_gate_6d=800`、
  `direct_hard_break_position_m=10000`、`direct_soft_failure_limit=2`。
  这些参数与首次盲区关联门限分离；本阶段保持首次`gate_threshold_6d=200`、
  首次M/N=2/3、跨站完整一致性新生聚类和最佳来源评分不变。
- 主动打破仅作用于异常三元关系
  `(station_id, station_track_id, blind_track_id)`：设置`confirmed=false`、
  清空原M/N窗口并保留`broken`账本历史。成员在同一步立即回到普通单站
  Hungarian或新生聚类；若重新落回原盲区ID，也只作为新一轮M/N的第一份
  证据，不能在打破帧直接恢复确认。其他站成员和其他盲区ID不被连带降级。
- 盲区账本新增健康状态、连续异常数、最近复核/有效时刻、最近d2、ECEF位置
  差、最近打破时刻/原因及累计打破次数。`blind_step.direct_revalidation`同时
  保存每步checked/suspect/soft break/hard break计数和逐关系轻量事件。
  体系内部正式状态及1 Hz状态诊断契约提升为schema v5；地面数据链报文和
  T2TF微观事件仍保持schema v4，避免把纯内部健康诊断误解释为报文协议变化。
- 按此前离线复盘约定，`fusion/run_fusion.m`现只在既有
  `results/t2tf_3d_spatial_log.mat`的1 Hz快照中新增轻量`system_tracks`字段，
  记录最终体系输出的`id/time/pos_ecef/vel_ecef/status/source`、是否盲区输出
  和仿真真值探针；不复制协方差、属性树、逐站报告或批号绑定。该扩展不修改
  GUI显示、回放或其他同事的界面逻辑，旧离线程序忽略新增字段即可继续运行。
- 本阶段明确没有实施：首次错误确认门限收紧、最优/次优候选差值、多站一致性
  否决、可疑成员源隔离、盲区航迹拆分或GUI改造。第一次软异常仍会按现有
  主来源规则更新盲区状态；这是后续第二阶段需要结合运行结果评估的边界。
- 新增`test_system_blind_confirmed_binding_break_state_machine`，覆盖健康直分配、
  第一次软异常、连续软异常打破、位置硬异常首包打破、同帧释放和诊断原因码；
  新增`test_run_fusion_system_spatial_snapshot`，覆盖隔离目录下的非空20000+
  体系输出快照及大字段排除。MATLAB `checkcode`对新增配置、初始化器、两个
  新测试和空间日志改动均为0提示；12项体系融合回归全部通过，空间快照集成
  测试另行输出`TEST_RUN_FUSION_SYSTEM_SPATIAL_SNAPSHOT_OK`。

## 60. 2026-09-01 T2TA正确率窗口固定报文到达时刻

- `T2TA_Correct_associationate_rate.m`不再显示“时间语义”标签或到达/采样时刻
  下拉框。界面每次启动都以`time_basis='arrival'`调用多站统计核心，所有总体、
  单站趋势和确认错联事件段统一按数据链报文到达时刻归入固定1 s统计箱。
  `compute_t2ta_multistation_metrics`仍保留采样时刻参数兼容纯评估调用方，但
  离线正确率窗口不再暴露该选择，避免同一结果生成两种横轴口径。
- 顶部橘黄色公式说明横幅及其占用的第二行布局已删除；顶部汇总区由125 px、
  两行九列缩为92 px、单行六列，只保留五个总体指标和“1 s固定聚合”提示。
  新schema正常运行时不再显示任何说明横幅；旧日志兼容性警告改为追加到
  “统计口径说明”页末尾，不因界面清理而静默丢失。
- “统计事件总数”的计算没有改变：它是每条本站航迹随每份已到达报文接受一次
  体系关联处理所形成的关联判决事件总数，包含建立中、拒绝、未知和暂不可评价
  事件，不等于成功关联数。说明页已补充这一更直观表述。
- “正确拒绝”的计算没有改变：平台库不存在与地面目标同真值的平台航迹，且
  本次没有把该地面航迹强行分给其他平台时计一次。目标尚未在机载平台起批、
  平台航迹中断或删除而地面站仍持续报告，均可能形成这种负关联机会；真值未知
  事件仍归入不可评价，不会冒充正确拒绝。
- `test_stage_g_multistation_analysis_smoke`同步要求正确率窗口中不存在任何
  `uidropdown`、橘黄色口径横幅或“时间语义”标签，同时继续检查总体、GR1～GR4、
  分目标、错联事件段和口径说明八个分页。界面主脚本`checkcode`为0提示，四站
  冒烟测试输出`TEST_STAGE_G_MULTISTATION_ANALYSIS_SMOKE_OK`。

## 61. 2026-09-01 T2TA拒绝类统一为业务状态

- `T2TA_Correct_associationate_rate.m`的每秒事件构成由五类收敛为四类：
  `确认正确、确认错联、启动期、门限拒绝`。
- 顶部“统计事件总数”更名为“关联判决总数”；分目标异常表同步将两类拒绝
  计数相加后以“门限拒绝”单列展示，并按确认错联数、合并拒绝数重新排序。
- 界面中的“门限拒绝”等于底层`rejected_expected + correct_rejection`；不再
  单列“正确拒绝”，也不再向用户展示“应关联但拒绝”。底层字段继续保留，供
  后续诊断平台库当时是否存在同真值目标，不影响在线算法和既有比率公式。
- 单站1 s柱图的总数定义为该窗口内实际写入微观日志的本站航迹判决事件数。
  在1 Hz且日志完整时通常等于该份报文中的可评价航迹数，但它不是对报文头
  目标数的无条件复制；缺少真值、异常漏记或同秒多包时两者可不相等。
- “门限拒绝”沿用用户界面业务简称；当前在线`rejected`还可能包含一对一竞争
  后未获分配的成员，因此说明页明确披露该边界。
- `evaluation/tests/test_stage_g_multistation_analysis_smoke.m`新增拒绝事件及图例
  断言，防止后续再次显示“正确拒绝”或“应关联但拒绝”。

## 62. 2026-09-01 新增T2TA单帧即时关联统计窗口

- 新增根目录入口`T2TA_single_frame_association_rate.m`，与既有滑窗确认统计
  `T2TA_Correct_associationate_rate.m`并列存在。新窗口只读取微观事件原始
  `status`：`correct`为单帧关联正确、`false_alarm`为单帧关联错误、
  `rejected`为门限拒绝；不读取`decision_outcome`、M/N命中数、确认标志或
  生效确认关系。因此滑窗尚在启动期但本帧即时分配正确的事件，在新窗口中
  直接计为单帧正确。
- 新增纯评估函数`evaluation/compute_t2ta_single_frame_metrics.m`。函数按正式
  报文身份`(station_id, packet_sequence)`对齐`t2tf_micro_logs`与
  `t2tf_eval_metrics`，报文目标总数以逐包`track_count`为第一可信源，三类
  判决数以逐航迹`status`为第一可信源。逐包日志缺失时才回退为微观事件数。
- 统计结果包含逐包摘要、同一到达时刻全站合计、各站独立到达时刻序列和全时段
  累计。总体页按真实报文到达时刻合并同时到达的全部雷达站报文；GR分页按日志
  动态创建，不固定为四站，也不做1 s滑动平均或跨时刻平滑。
- 总体与每站页面均采用上下布局：上方为单帧正确、错误、拒绝堆叠柱，并叠加
  黑色“报文目标总数”折线；下方为以目标总数为共同分母的单帧正确率、错联率
  和拒绝率。顶部显示数据链报文目标累积总数及三类累计计数/比例。
- 日志守恒不通过时不篡改分类：三类和小于`track_count`的差额记为
  `unclassified_count`，大于时记为`extra_event_count`；黑色总数线与柱顶差异、
  单站摘要和说明页共同暴露问题，缺失事件绝不自动补成门限拒绝。
- 新增`test_compute_t2ta_single_frame_metrics`，覆盖忽略滑窗结果、跨站同刻求和、
  分站隔离、逐包缺失回退和未覆盖差额；新增
  `test_t2ta_single_frame_association_rate_smoke`，覆盖总体、GR1～GR4、说明页、
  十个坐标轴及七项图例。四个新文件`checkcode`均为0提示，两项测试分别输出
  `TEST_COMPUTE_T2TA_SINGLE_FRAME_METRICS_OK`和
  `TEST_T2TA_SINGLE_FRAME_ASSOCIATION_RATE_SMOKE_OK`。
- 使用当前`results`真实多站日志只读验证：1160份站级报文、23178个目标，
  单帧正确14068、单帧错误8472、门限拒绝638，未覆盖0、额外事件0；四站、
  290个全站到达时刻均成功生成，界面启动与关闭正常。

## 63. 2026-09-02 单帧统计顶部指标精简

- `T2TA_single_frame_association_rate.m`首个指标卡由“累计报文目标”更名为
  “数据链报文中的目标累积总数”，明确该数值来自全部站级数据链报文中的
  `track_count`累计，而不是平台航迹库规模或三类判决数倒推值。
- 删除顶部“日志覆盖率”指标卡，汇总区由五列改为四列，只保留目标累积总数、
  单帧关联正确、单帧关联错误和门限拒绝。底层`coverage_pct`、未覆盖数和额外
  事件数继续保留；日志不守恒时仍通过各站摘要和“统计口径说明”页暴露。
- `test_t2ta_single_frame_association_rate_smoke`同步断言新标题存在且界面中不再
  出现“日志覆盖率”，防止顶部精简在后续修改中回退。

## 64. 2026-09-02 多工作区版本收敛与高级T2TA展示合并

- 完成`ram_good`目录下五个同源Git工作区的只读版本审计，并正式选定
  `ram_good/track`作为后续唯一代码主线。五个工作区均位于`master`分支和同一
  提交`24fa94d`，此前所谓“版本差异”全部来自尚未提交的工作区修改，而不是
  可追踪的分支或提交差异。
- 从`ram_good/stand_location_result/track`合并完整的
  `T2TA_tracks_analyze.m`。合并后恢复每页5目标宏观状态、目标间分隔线、物理
  目标双侧事件归属、每站三层详细时间线、独立30 s滑块、横向交错M/N窗口、
  单帧位置误差、严格确认正确分段RMSE、三维诊断、航迹起点与批号标注，以及
  目标切换时隐藏辅助图元的彻底清理。根目录入口仍保持不套壳的调用方式。
- 同步合并高级`evaluation/compute_t2ta_rmse.m`及其单元测试。RMSE阶段现在仅由
  平台航迹存在、最终确认且真值正确的连续事件构成；平台航迹中断、错联或拒绝
  均会切断阶段，避免阶段指示线跨越错误帧或无平台航迹区间。
- `evaluation/tests/test_stage_g_multistation_analysis_smoke.m`采用手工并集合并，
  没有整文件覆盖：新增高级T2TA详情页、双侧目标归属、隐藏图元清理、简洁宏观
  图例和短仿真滑块检查，同时保留当前主线已经实现的固定报文到达时刻、无时间
  选择框、拒绝类统一为“门限拒绝”和顶部“关联判决总数”等最新断言。
- 明确保留`ram_good/track`中的最新在线体系融合核心，包括平台确认直分配打破
  状态机、盲区确认直分配打破状态机、schema v5内部诊断和1 Hz
  `system_tracks`空间快照；也保留最新`T2TA_Correct_associationate_rate.m`、
  `T2TA_single_frame_association_rate.m`及单帧评估核心。此次没有复制或改写任何
  `results`数据，也没有用旧工作区覆盖融合配置与在线状态机。
- MATLAB回归验证通过：`test_compute_t2ta_rmse`、多站统计、单帧统计、航迹展示
  冒烟、阶段G四窗口冒烟、单帧窗口冒烟均成功；平台确认直分配打破、盲区确认
  直分配打破和体系空间快照三项在线核心测试亦全部成功。合并后的RMSE核心
  `checkcode`为0提示，主体展示脚本仅保留既有的非阻断静态建议。
- 当前仍未执行Git提交。待合并版本由用户确认后，应以本工作区创建正式提交或
  标签，并避免把多个完整项目根目录同时加入MATLAB路径，以免同名函数被旧版
  工作区抢先解析。

## 65. 2026-09-02 站级航迹成熟后数据链上报第一版

- 地面雷达站的1 Hz数据链不再把全部`hit_count>=3`航迹直接装包。站级确认与
  数据链可上报资格现为两个独立概念：前者仍由既有站内跟踪器累计命中确认，
  后者必须同时满足站级已确认、最短预热、连续命中、当前无漏检、最近连续
  预测残差稳定以及状态新鲜度。未成熟航迹只从报文目标列表中省略；各站发送
  时钟、序列号、空心跳、链路时延和FIFO队列语义均保持不变，也不会缓存后
  延迟释放旧快照。
- 正式默认配置新增`sim_config.system_fusion.ground_track_reporting`：
  `min_warmup_s=10`、`min_consecutive_hits=5`、
  `stable_required_count=3`、`stable_gate_6d=60`、
  `stable_position_residual_m=3000`、
  `stable_velocity_residual_mps=500`、`max_report_age_s=1`。其中六维归一化
  稳定门限按本轮约定暂定60；位置/速度物理门限作为防止协方差膨胀掩盖明显
  跳变的第一版保护值，后续应依据新日志中的真实残差分布校准。
- 每条站级航迹新增`birth_time`、`last_hit_time`、
  `consecutive_hit_count`、`consecutive_stable_count`、
  `last_prediction_d2`、`last_position_residual_m`、
  `last_velocity_residual_mps`、`reportable`、`first_report_time`和
  `report_suppression_reason`。新生帧计一次连续命中，但因没有上一状态预测，
  连续稳定从0开始；残差严格使用KF更新前的`z-x_pred`计算。
- 稳定判定要求六维马氏距离、位置物理残差和速度物理残差同时通过。一次真实
  关联命中才会推进连续命中/稳定计数；一次真实空扫描或未分配会立刻清零两类
  连续计数并暂停上报。`updated=false`的50 Hz未采样主循环不推进、不清零这些
  计数，避免把“雷达本帧没有工作”误当成漏检。
- 上报资格是动态资格而非永久锁存。已成熟航迹发生一次漏检后，本包即省略该
  目标；后续必须重新满足连续命中和连续稳定要求才恢复，但`first_report_time`
  保留第一次实际装包时刻。封包仍使用当前新鲜状态，绝不补发抑制期间的历史
  状态。既有8 s传输时延从实际发送时刻起算，没有额外叠加整站延迟。
- 体系正式内部状态和1 Hz状态诊断升级为schema v6，数据链报文结构仍保持
  schema v4。`station_reporting`诊断按站保存总航迹数、确认数、可上报数、六类
  抑制原因计数及逐航迹预热/残差/首次上报信息；诊断与元数据不发布真值，且
  `t2tf_state_diagnostic_log_meta`固化本轮完整上报门控参数。原始站级3D诊断
  `raw_gr_tracks`仍按站级确认口径展示，便于对比“站内已经建成”和“实际进入
  数据链”的差异。
- 新增`test_system_fusion_ground_track_reporting_gate`，覆盖预热前空心跳、
  成熟后首次上报、漏检立即暂停、重新资格、物理残差超限、未采样帧不重复
  计数，以及生产默认策略恰在t=10首次上报。既有阶段B～F、链路、批号绑定和
  日志测试显式采用宽松测试门控，以隔离各自原有验收目标；生产默认值仍由
  阶段A状态测试和新增专项测试直接验收。本轮未修改GUI、平台级关联、盲区
  聚类/确认直分配状态机或数据链协议字段。

## 66. 2026-09-02 站级数据链改为每批号仅预热10秒

- 第62节的多条件动态门控已由本节正式取代。站级数据链现在只检查一项：
  `sample_time-birth_time >= min_warmup_s`。生产默认`min_warmup_s=10.0`秒；
  每个新生站级批号独立从出生时刻累计一次，旧批号删除后重新起批的航迹必须
  重新等待10秒。
- 删除`ground_track_reporting`中的`min_consecutive_hits`、
  `stable_required_count`、`stable_gate_6d`、
  `stable_position_residual_m`、`stable_velocity_residual_mps`和
  `max_report_age_s`。站级确认命中数、当前是否漏检、连续命中、预测残差及
  最近命中时间均不再控制数据链装包。
- 航迹完成预热后，只要仍存在于本站`tracks_db`中，就在每个1 Hz发送时刻持续
  装入报文。真实空扫描或一对一分配失败只会增加既有`miss_count`并由站级
  CV滤波器继续预测；在`miss_count>MISS_DELETE`真正删除批号前，预测状态仍
  连续上报，不撤销资格，也不重新累计预热。
- `consecutive_hit_count`和三类滤波前预测残差继续保留为离线诊断信息；已废弃
  的`consecutive_stable_count`保留为NaN兼容字段。旧的五类动态抑制计数字段
  也暂留在`station_reporting`中供既有脚本读取，但schema v7正常运行时应为0；
  当前只有`warmup_incomplete`和`reportable`两种有效状态。
- 体系正式内部状态及1 Hz状态诊断升级为schema v7；数据链报文仍为schema v4，
  链路1 Hz节拍、时延、空心跳、站级跟踪删除策略、平台关联、盲区状态机和GUI
  均未改变。诊断元数据新增`station_reporting_policy='track_age_only'`，并明确
  区分当前有效原因与退役原因。
- `test_system_fusion_ground_track_reporting_gate`已改为验证：预热前空心跳、
  达龄首次上报、漏检期间预测维持、大残差不再暂停、未采样帧不改变扫描计数、
  删除门限前持续上报、删除后停止，以及生产默认恰在t=10首次上报。其他短时
  集成测试只配置`min_warmup_s=0`，不再携带已删除的旧门控参数。
- MATLAB回归验证通过14项体系融合测试，覆盖阶段A～F、多链路、平台/盲区
  确认直分配与打破、批号绑定、空间快照、微观日志及历史压缩。默认配置、
  初始化器和三项直接修改的契约/专项测试`checkcode`均为0提示；体系主函数仍
  只有此前已有的数组增长与注释抑制静态建议。本轮没有执行Git提交。

## 67. 2026-09-02 GUI默认地面雷达站改为四站布设

- `default_sim_config.m`中的默认地面雷达由单站改为围绕场景参考中心
  `(39°N,116°E)`的北、东、南、西四站：GR1 `(39.45,116.00,50m)`、GR2
  `(39.00,116.58,50m)`、GR3 `(38.55,116.00,50m)`、GR4
  `(39.00,115.42,50m)`，四站最大探测距离均为600km。
- 每站继续完整复用`sensor_params().ground_radar`，因此检测概率、测量精度、
  1Hz数据率、8s链路时延和其他既有参数均未改变。配置使用MATLAB值语义的
  struct数组，GUI编辑任一站不会联动修改其他站。
- 未修改`simulation_gui.m`及按钮回调。GUI原本就在启动时把
  `default_sim_config().ground_radars`写入`app.ground_radars`，弹窗也只读取该
  当前数组，因此新启动GUI后首次点击配置按钮会自然显示四站；用户随后编辑、
  删除或加载配置时，重复打开弹窗不会被默认值强制覆盖。
- 新增`test_default_sim_config_ground_radars`，验证四站数量、ID顺序、经纬高、
  600km内部单位、完整参数继承和站间值隔离。本轮未修改仿真主循环、传感器
  模型、站级跟踪、体系融合、关联状态机或其他GUI显示逻辑。

## 68. 2026-09-03 盲区体系航迹乱线算法旁路诊断

- 本轮只增加诊断观察器和离线分析，不修改阶段E/F的关联门限、M/N窗口、
  确认直分配打破状态机、新生聚类、最佳来源评分/滞回、生命周期、平台接管
  或盲区发布条件。全部诊断均在正式判决或状态结算完成后构造值副本，任何
  诊断字段和仿真真值探针均不回写在线航迹、账本、接收缓存或下一ID池。
- `fusion/system_fusion/update_blind_track_bank.m`的可选`step_diagnostics`由原有
  摘要扩展为完整算法事件链：
  - `fresh_members`保存本步新到达、统一外推后的站级数据链成员；
  - `frozen_tracks`保存任何本站成员更新前的盲区航迹冻结预测、协方差、状态、
    主来源复合身份、所有权和真值探针；
  - `candidate_pairs`保存每个新到成员与全部既有盲区航迹的笛卡尔积候选，
    包括正式6维马氏距离、位置/速度差、候选排名、是否过门、既有确认关系、
    健康状态、最终是否被选择及分配方式；
  - `newborn_clusters`保存每个新生完整一致性簇的成员复合身份、两两6维距离、
    两两位置/速度差矩阵及混合真值事后标记；
  - `track_transitions`逐blind_track_id保存更新前预测和协方差、更新后状态和
    协方差、更新前后主来源/真值/生命周期、被选来源自身状态、来源相对预测
    的d2和物理距离、最终确认成员身份与真值集合，以及新生、刷新、切源、
    滑行或删除动作。
- `fusion/run_system_fusion.m`在盲区更新、平台所有权结算和对外输出组装全部
  完成后，追加事件驱动的`t2tf_blind_algorithm_logs`。每条记录同时保存核心
  `step_diagnostics`、所有权事件、结算后的盲区正式状态摘要以及本步实际发布
  的盲区体系航迹摘要，从而可以区分“状态本身跳变”“平台接管隐藏/恢复”和
  “最终发布集合变化”。没有新数据链成员、删除、直分配复核或所有权变化的
  纯50 Hz预测步不追加，避免把300秒运行膨胀为15000份全量候选快照。
- 集中保存新增`results/t2tf_blind_algorithm_diagnostic_log.mat`，变量为
  `t2tf_blind_algorithm_logs`和`t2tf_blind_algorithm_log_meta`。元数据schema
  为v1，明确标记`diagnostic_only=true`、`algorithm_state_feedback=false`、
  ECEF状态单位、复合地面身份、包含的数据层级及仿真真值只读语义，并固化
  本轮正式`blind_assoc`和`blind_state`配置快照。reset时先覆盖为空日志，随后
  与既有四类分析文件在同一集中保存边界写出；既有MAT变量名和schema不变。
- 新增根目录离线入口`analyze_blind_algorithm_diagnostics.m`。它不依赖GUI，
  可传入诊断MAT文件或results目录，返回并打印：按位置跃迁降序的状态表、
  主来源复合批号未变但真值改变的事件、错误真值候选选择、混合真值新生簇、
  混合真值既有航迹、确认直分配复核、平台—盲区所有权事件以及逐事件发布
  可见性变化。返回报告保留全部记录，`top_n`只控制命令行展示数量。
- 新增`fusion/tests/test_blind_algorithm_diagnostic_observer.m`，对完全相同输入
  分别请求4项和5项输出并断言四项业务状态`isequaln`，同时验证真值冲突只被
  诊断标记、不改变正式运动聚类。新增
  `fusion/tests/test_analyze_blind_algorithm_diagnostics.m`，用合成schema覆盖
  八类异常表和摘要计数。旁路观察器专项、离线分析器专项、盲区确认直分配
  打破状态机及阶段E多站唯一盲区融合测试均已通过；本轮未修改GUI或执行Git
  提交。

## 69. 2026-09-03 地面站离线总览改为每页5目标

- 根目录`Ground_station_tracks_analyze.m`的上方宏观总览由每页最多20个物理
  目标改为每页最多5个，页签继续根据当前页首尾真实目标ID命名。目标不足5个
  时只显示实际数量；超过5个时按排序后的物理真值ID连续分页，不丢失目标。
- 每个宏观目标仍占一条主行，GR1～GR4等实际雷达站继续使用各自固定颜色和
  站内微型子行；本次只增加纵向显示空间，没有改变1 Hz原始站级日志读取、
  `(station_id, station_track_id)`复合身份、连续段断线判据或真值归属口径。
- 下方详细区保持原语义：当前只分析一个物理目标；“全部雷达站对比”页把与
  该目标发生过关系的每个站级复合批号展开成独立行，GR分页只保留指定站；
  本行彩色连续段表示该批号当时跟踪当前目标，红叉表示同一批号在该时刻实际
  对应其他物理目标。右表复选只控制独立三维多选窗口，不改变下方当前目标。
- 新增`evaluation/tests/test_ground_station_tracks_five_target_paging.m`，用6目标
  隔离日志验证宏观页严格拆成“目标1～5”和“目标6～6”，并确认下方全部站与
  GR1详细页仍存在。本轮未修改仿真、站级跟踪、体系融合、结果日志或三维
  航迹选择上限。

## 70. 2026-09-03 地面站详细页错联红线与5行纵向浏览

- `Ground_station_tracks_analyze.m`下方批号生命周期不再用密集红色`x`标记
  错联。离线真值显示口径保持不变：同一
  `(station_id, station_track_id)`在某快照对应的`true_id`不等于当前物理目标
  时，改画高饱和亮红水平时间段，并用深暗红粗线作外描边。该配色与GR2橙色、
  GR3黄色等正常雷达站颜色保持明显视觉差异。
- 错联时间段按原快照连续阈值分组；相邻时刻不超过`gap_s`时合并成连续红线，
  超过阈值仍断开。单个1 Hz错联快照会扩展为接近一个采样周期宽的短线段，
  避免移除`x`后孤立错联完全不可见。该扩展只作用于图形横向宽度，不新增或
  修改任何日志事件。
- 下方“全部雷达站对比”和每个动态GR页各自增加独立纵向滑条。每页一次最多
  绘制5个复合批号状态；总行数不超过5时滑条隐藏且禁用，超过5时显示并从
  前5行开始。用户向下拖动时按一行粒度浏览后续批号，最后位置显示末5行；
  页标题同步显示“当前首行～末行/总行数”。
- 切换上方物理目标时，各详细页重新统计自身行数、重置到首5行并独立决定
  是否显示滑条。滚动只切片已经按站号和本站批号升序排列的可视行，不改变
  目标选择、右侧三维复选、批号身份、断线规则、正常段颜色或在线算法。
- 新增`evaluation/tests/test_ground_station_tracks_detail_scroll.m`，用同一目标
  的7个复合批号验证两个详细页均显示滑条、首屏为1～5/7、拖到底为3～7/7、
  亮红/暗红双层线存在且不再生成`x`标记；原每页5目标分页测试继续通过。
  本轮未修改仿真、站级跟踪、体系融合或结果保存。

## 71. 2026-09-03 地面站离线展示原生连续滚动与目标分区

- `Ground_station_tracks_analyze.m`下方“全部雷达站对比”和各GR详细页不再
  使用自定义`uislider`按整数首行切片并重绘。每页改由
  `Scrollable='on'`的原生`uigridlayout`承载完整坐标轴：复合批号不超过5行
  时坐标轴填满视口；超过5行时按总行数等比增高内容，使当前视口约显示5条
  状态，并由MATLAB原生纵向滚动条连续移动视口。滚动过程不触发批号重排、
  日志重读或图形重算，因此交互不再表现为逐行翻页。
- 详细页仍按`(station_id, station_track_id)`复合身份和站号/批号升序一次绘制
  全部生命周期；高饱和亮红错联段、深红描边、正常站色、1 Hz孤立错联短线
  扩展及快照断线阈值均保持不变。页标题改为显示完整行数，不再使用
  “第1～5/总行数”的离散分页表述。
- 上方每页5目标宏观总览在相邻目标展示区域之间新增中灰色水平分隔线，位置
  固定在相邻目标主行中点。分隔线不响应鼠标命中，不遮挡各雷达站微型子行，
  也不参与目标选择、轨迹统计或三维展示。
- 右侧物理目标浏览表删除“覆盖站数”列，仅保留复选框“选”和“物理目标”。
  该表的复选状态仍只控制三维航迹目标集合；删除展示列不会改变`target_db`
  中的站级反查关系，也不会改变日志、跟踪、关联或体系融合算法。
- 更新`test_ground_station_tracks_detail_scroll.m`：验证两个详细页均采用原生
  可滚动容器、旧滑块消失、7条批号一次完整绘制、内容高度超过视口，以及
  亮红/深红错联线和无`x`标记口径。更新
  `test_ground_station_tracks_five_target_paging.m`：验证5目标页具有4条边界线，
  且右表严格只剩两列。本轮仅修改离线展示与回归测试，未修改仿真主程序、
  站级跟踪、数据链上报、T2TA关联、盲区算法或结果保存结构。

## 72. 2026-09-03 地面站隐藏页滚动校正与表格空白回收

- 修正`Ground_station_tracks_analyze.m`下方原生滚动布局对隐藏GR页尺寸估计
  不可靠的问题。主窗口先以不可见状态完成全部组件构建，再一次性显示并
  `drawnow`取得稳定尺寸；详细页随后绘制全部可见/隐藏页的完整坐标轴，再用
  第二次`drawnow`等待UIAxes标题、刻度和页签内容完成布局。各页内容高度统一
  依据所有页签共享的父`UITabGroup.InnerPosition`计算，完全绕开隐藏
  子布局的0、1 px等临时占位尺寸。页签切换不再进行容易读到过渡尺寸的二次
  重算，因此单站出现
  6条、7条或更多批号时不再全部压缩进固定高度坐标轴，而是维持约5行的
  可读密度并使用MATLAB原生滚动条连续浏览。
- 只有父页签组和子容器都尚未形成有效尺寸的无头边界才使用300 px保守值；
  正常GUI不依赖该回退。切换目标时原生视口回到顶部，切换页签只显示已经
  按共享真实视口配置好的完整内容，不会重绘、筛选或重排日志数据；错联亮红线、正常站色、
  复合批号身份和完整生命周期口径保持不变。
- 删除“覆盖站数”后进一步回收右侧目标表的布局空间：详细区中间表格列由
  210缩窄至145逻辑像素，表内“选/物理目标”两列分别为35/90逻辑像素，
  剩余宽度用于表格原生滚动条；释放出的65逻辑像素自动归入左侧`1x`航迹
  详细图。“展示三维航迹”按钮列继续保持165逻辑像素，不改变交互功能。
- 更新`test_ground_station_tracks_detail_scroll.m`，新增从默认页切换到原先隐藏
  GR1页后的真实视口比例断言，验证7行内容高度约为视口的7/5；更新
  `test_ground_station_tracks_five_target_paging.m`，新增目标表内部列宽和外部
  布局列宽断言。本轮仍仅修改离线显示和回归测试，未修改仿真、地面站跟踪、
  数据链上报、关联状态机、盲区处理、体系融合或结果文件结构。

## 73. 2026-09-03 地面站三维航迹按真值连续片段断线

- 修正`Ground_station_tracks_analyze.m`三维目标窗口的跨空档误连线。原实现
  先从一个`(station_id, station_track_id)`复合批号的完整历史中筛出当前
  `true_id`，随后直接用一条折线连接全部命中点；如果该批号曾离开当前目标、
  跟踪其他目标或缺报一段时间后又重新跟回，空档两侧的点会被强行连接，形成
  看似长期并行的虚假航迹。
- 三维按钮回调现将建库阶段已经计算的`snapshot_gap_s`连续性阈值传入三维
  绘图。每个目标、雷达站和本站批号组合继续保留全部匹配样本，但东、北、
  高三个坐标都按匹配样本时间分段；相邻时刻超过阈值时同步插入`NaN`，使
  MATLAB在空档处停止连线。该处理不插值、不补点，孤立采样仍以点标记显示。
- 本次没有只挑选“主批号”，也没有删除短航段、次要批号或错跟踪样本，因此
  真实存在的批号碎片、同目标多批号和短时错误归属仍可在三维窗口中观察；
  修正的只是原显示层把不连续样本连成连续航迹的视觉夸大。
- 三维站级图元新增`Ground3DStationTrack`标签及只读复合身份`UserData`，用于
  自动化回归和离线定位，不参与任何在线算法。新增
  `evaluation/tests/test_ground_station_tracks_3d_gap_segmentation.m`，构造同一
  批号按T2→T1→T2变化的1 Hz日志，验证T2两侧样本均被保留且中间存在NaN
  断点。本轮未修改站级GNN、滤波器、批号管理、数据链上报、T2TA关联、盲区
  处理、体系融合或日志格式。

## 74. 2026-09-03 地面站三维窗口增加分站批号子项与分段起点

- `Ground_station_tracks_analyze.m`三维筛选区由单层雷达站复选框扩展为
  “雷达站—批号”两级结构。每个GR一级项下方缩进列出该站所有曾真实涉及
  当前所选物理目标的本站批号；单目标窗口显示“批号N”，多目标窗口显示
  “TN / 批号N”，避免不同目标共享同一批号时产生歧义。筛选区使用原生可
  滚动布局，批号较多时不挤压复选项。
- 一级雷达站复选框批量控制本级全部批号子项及其图元，二级批号复选框可以
  独立显示或隐藏该目标—站—批号组合。进入窗口时只默认显示站号排序中的
  第一个雷达站及其全部相关批号，其他站默认隐藏；物理真值和雷达站位置仍
  默认显示。关闭一个站的最后可见批号时，该站一级项同步取消。
- 航迹颜色改为按目标—站—批号组合分配，而非同一雷达站共用一种颜色。
  颜色表采用确定性的黄金比例色相步进，使绘制顺序相邻的批号保持明显差异；
  子复选框文字使用对应批号颜色，便于从目录直接定位图中航迹。雷达站位置
  三角形继续使用固定站色，物理真值继续使用虚线，语义不混用。
- 每个由`snapshot_gap_s`划分出的连续目标片段均在首点绘制空心圆，并在邻近
  位置标注“批号N”。同一批号如果离开目标后重新跟回，会形成多个断开的
  航段，每段都各自拥有起点和批号标注；线、起点和文字绑定到同一个批号
  子复选项。本次只读取既有`true_id`进行离线显示，不改变或补造任何轨迹点。
- 新增`evaluation/tests/test_ground_station_tracks_3d_batch_hierarchy.m`，用两站
  三批号及T1→T2→T1合成日志验证两级项数量、首站默认可见、同站批号异色、
  每段起点批号标注，以及父子复选联动。既有三维时间断线测试继续用于保证
  跨空档误连线不会回归。本轮未修改站级跟踪、关联、滤波、上报、盲区算法、
  体系融合或日志格式。

## 75. 2026-09-03 地面站三维航迹聚焦与全局视图

- 修正`Ground_station_tracks_analyze.m`三维窗口因严格`axis equal`和远端雷达
  站共同参与自动范围计算而导致的取景问题。原显示中东/北跨度通常达到数万
  至数十万米，而高度跨度只有数千米；等数据比例会把航迹压在绘图区边缘，
  相机中心又被远端站位拉离目标，滚轮稍作放大便容易把航迹推出可见区域。
- 三维坐标轴不再使用严格等数据比例，改用固定`[1.65, 1, 0.78]`绘图区比例，
  在保持东/北关系可读的同时为高度方向提供稳定显示空间。这里改变的是显示
  盒形状，不缩放、不修改任何ENU坐标，也不是简单扩大Z轴范围。
- 窗口创建完成后自动执行“聚焦可见航迹”：只汇总当前可见批号航迹和可见
  物理真值，远端雷达站位置不参与初始范围。东、北方向每端增加12%且至少
  1000 m余量，高度方向每端增加20%且至少500 m余量；相机目标固定在三个
  坐标范围的中心，避免目标航迹贴边。
- 右侧筛选区顶部新增“聚焦可见航迹”和“显示全局”按钮。前者按照当前复选
  状态重新计算航迹范围，并把滚轮修改为手动的`CameraViewAngle`恢复为自动，
  用于航迹消失后的快速复位；后者把全部批号航迹、全部真值和全部雷达站位置
  纳入范围，但不擅自改变任何图元的显示/隐藏状态。全局模式使用8%水平、
  12%高度余量以及同样的绝对最小余量。
- 真值线、站位和三维坐标轴分别增加只用于离线测试的稳定Tag。新增
  `evaluation/tests/test_ground_station_tracks_3d_view_focus.m`，构造约8000 m
  高目标和约百公里外雷达站，验证初始聚焦排除远端站位、三向余量、相机
  居中、绘图区比例、全局取景，以及模拟滚轮放大后的聚焦复位。本轮未修改
  站级跟踪、关联、滤波、数据链上报、盲区算法、体系融合或日志格式。

## 76. 2026-09-03 地面站三维窗口增加批号完整航迹模式

- `Ground_station_tracks_analyze.m`的每个“雷达站—批号”二级条目右侧新增
  “展示完整航迹”复选框，默认不勾选。默认模式继续只绘制该复合批号中
  `true_id`等于当前所选物理目标的片段，并保留每个连续片段各自的起点圆圈
  和批号标注，既有显示口径没有改变。
- 勾选“展示完整航迹”后，改为显示该`(station_id, station_track_id)`复合
  批号在日志中的全部历史采样；完整底色线沿用该批号自己的确定性颜色，
  仅按真实快照时间空档插入`NaN`断线，不插值、不补点，也不改变原始坐标。
  完整历史中`true_id`等于当前所选目标的点和线段另外以醒目的红色覆盖，
  用于辨认该批号何时跟踪当前目标、何时转而跟踪其他目标。
- 完整模式不再为每次重新跟回当前目标重复标注，只在整条批号历史的第一个
  有效采样处保留一个空心起点圆圈及“批号N”文字。局部模式与完整模式的
  图元互斥显示，避免两套线条和标签同时叠加。
- 雷达站父复选框、批号可见复选框和完整模式复选框形成独立的显示状态机：
  关闭批号或父站时两套图元都隐藏；重新打开后恢复该批号此前保存的局部或
  完整模式，而不会擅自重置用户选择。三维筛选面板加宽并改为三列可滚动
  布局，为模式复选框提供固定宽度。
- “聚焦可见航迹”同时识别当前可见的局部航迹和完整航迹；“显示全局”将
  两种模式的全部底色航迹纳入范围。红色目标覆盖层不单独扩张取景范围，
  因其坐标必然属于对应的完整底色航迹。
- 新增`evaluation/tests/test_ground_station_tracks_3d_full_batch_mode.m`，构造
  同一批号按T1→T2→T2→T1→T1变化且T2位置远离T1的合成历史，验证模式默认
  值、5点完整历史、3点红色T1覆盖、唯一完整起点标签、聚焦范围和父子可见
  状态恢复。本轮仍只修改离线展示、测试和说明，没有修改站级跟踪、关联、
  滤波、数据链上报、盲区算法、体系融合或日志格式。

## 77. 2026-09-03 T2TA全站关联假设详情增加原生纵向滚动

- `T2TA_tracks_analyze.m`下方“全部雷达站对比”页改用
  `Scrollable='on'`的单行`uigridlayout`承载完整UIAxes。一个物理目标涉及的
  每条`(station_id, station_track_id, effective_platform_id)`复合关联假设
  仍然一次性全部绘制；0～5行时坐标轴填满原视口，超过5行时按总行数等比
  增高内容，使窗口约显示5行，并由MATLAB原生滚动条连续上下浏览。
- 本次没有新增按整数行跳转的自定义滑块，也没有在滚动过程中截取、重绘或
  重新排序事件。目标切换完成后只重新计算该目标已经绘制的假设行数、配置
  内容高度并把原生视口回到顶部，关联判决、M/N窗口、RMSE和显示颜色不变。
- 逐站GR页固定只有“地面雷达跟踪段—滑窗判定层—机载平台跟踪段”三层，
  因此继续保留原有30 s横向时间滑块，不增加纵向滚动容器。这样纵向滚动只
  解决全站复合假设过密问题，不改变逐站时间窗口的交互方式。
- 视口高度优先读取全部详情页共享的父`UITabGroup.InnerPosition`，避免隐藏
  页签布局初期0或1 px占位尺寸造成错误放大；完整绘图后先做一次初始配置，
  再经`drawnow`使用外层比例布局最终分配的视口二次复算，确保7行内容严格
  保持约7/5视口高度。无头边界才使用300 px保守回退。
- 新增`evaluation/tests/test_t2ta_tracks_detail_scroll.m`，构造T7的7条假设与
  T8的3条假设，验证7行内容约为5行视口的7/5、全部7行均已绘制、逐站横向
  滑块保留，以及切换到3行目标后恢复无溢出的`1x`布局。本轮只修改离线
  展示、回归测试和说明，不修改T2TA在线关联、盲区处理、体系融合或日志。

## 78. 2026-09-04 `track_datalink_plus`固定真值分组站级滤波

- 本复制版的`run_system_fusion.m`不增加模式开关，固定使用地面雷达原始量测
  自带的`target_id_true`在每个雷达站独立航迹库中确定量测归属。原站内六维
  马氏距离代价、GNN/Hungarian分配、`GATE_THRESHOLD`和`COST_NON_ASSOC`
  已删除；平台T2TA与盲区阶段仍保留各自原有的Hungarian和门限算法。
- 新站级处理先严格校验同站同帧真值正整数且唯一，再预测本站活动航迹。已有
  同真值航迹沿用原六维线性KF更新、命中统计和属性刷新；未见真值建立新的
  本站`station_track_id`。活动批号真值不可改变，同站同真值重复活动批号、
  真值缺失或重复量测均显式报错，不允许静默回退到空间关联。
- 未采样50 Hz主循环仍不累计漏检；真实1 Hz空扫描或某真值缺测时仍沿用原
  `miss_count`老化、`MISS_DELETE=5`删除及预测状态。删除后同一真值再次出现
  会使用新的本站批号并重新经历10 s预热，不把真值ID永久映射成对外批号。
- 数据链schema、正式复合身份`(station_id,station_track_id)`、1 Hz发送、
  逐站时延、10 s预热、接收端协方差重构、平台关联、盲区聚类、最佳来源和
  体系融合均未改变。真值用途止于站级仿真输入生成和离线评估，不得进入上述
  下游在线判决。
- 新增`fusion/tests/test_system_fusion_truth_grouped_station_tracking.m`，覆盖
  两目标大幅交叉换位仍保持批号真值、短漏检保持、连续六次漏检删除后重新
  起批，以及缺失/重复真值显式报错。统一T2TA回归入口已加入该测试；完整
  `run_t2ta_rmse_tests`和站级上报、确认直分配、盲区诊断专项测试均通过。

## 79. 2026-09-06 体系级航迹平台关联/盲区分离离线展示

- 根目录新增`System_tracks_analyze.m`，读取同批次
  `t2tf_3d_spatial_log.mat`和`t2tf_state_diagnostics_log.mat`，建立独立的
  “已关联平台输出”“盲区输出”和“叠加对照”三维页签。右侧原生可滚动筛选
  区按体系输出ID建立父子复选框，默认只显示每类第一条航迹，并提供聚焦当前
  可见航迹、显示全局范围、全部关闭、所选航迹真值联动和雷达站位置开关。
- “已关联平台输出”采用严格逐时刻口径：空间快照中的非盲区
  `system_tracks.id`必须在相同`current_time`的`platform_associations`中至少
  匹配一条同`platform_id`且`confirmed=true`的站级复合批号，才保留该时刻
  样本。没有确认支持的普通平台输出只计入顶部排除统计，不会伪装成数据链
  已关联输出。空间日志0.02 s首帧与1 Hz诊断日志按时间匹配而非数组下标对齐。
- “盲区输出”只读取体系模块实际发布且`is_blind_output=true`的
  `system_tracks`，不依赖ID阈值猜测，也不混入已经被平台接管而仅在内部维护
  的盲区影子状态；同时间的`blind_tracks`仅用于显示主雷达站/批号、确认成员
  数、状态和平台接管标志。两类航迹始终按体系ID组织，`target_id_true`只用于
  离线真值参考和身份切换计数，不按真值重新拼接或修复输出。
- 同一体系ID仅连接时间差不超过空间快照中位间隔1.5倍的相邻样本；确认关联
  中断、体系输出缺失或ID消失再出现时在ENU三坐标同步插入`NaN`。详情区显示
  生命周期、样本/连续段/间断数、最大连续步长、速度矢量变化、真值切换、
  来源及平台支持或盲区主成员，使显示层跨缺报误连与算法真实位置震荡可以
  分开判读。取景逻辑沿用固定绘图区比例，聚焦模式不让远端雷达站拉大范围。
- 新增`evaluation/tests/test_system_tracks_analyze_classification.m`，以P10确认
  状态为真→真→假→真、P11始终未确认以及B20000连续实际输出的合成日志验证
  严格分类、未确认样本计数、P10关联空档NaN断线、三页分离、真值联动和类别
  父复选。该测试已加入`run_t2ta_rmse_tests`；真实保存数据冒烟与专项合成测试
  均通过。本轮只新增离线展示、测试和说明，未修改仿真、平台融合、站级滤波、
  T2TA确认关联、盲区聚类、平台—盲区接管或体系输出算法。

## 80. 2026-09-06 体系级航迹全集二分与统一三维页面

- `System_tracks_analyze.m`撤销“已关联平台输出”“盲区输出”“叠加对照”三个
  页签，改为一个统一三维页面，同时承载平台航迹和盲区航迹。右侧仍按两类
  建立父子复选框，平台航迹使用实线及`P`前缀，盲区航迹使用虚线及`B`前缀；
  两类可独立或叠加查看，真值联动、雷达站位置、聚焦和全局取景功能保留。
- 展示分类改为对有效`system_tracks`的全集二分：`is_blind_output=false`一律
  归为“平台航迹”，`is_blind_output=true`一律归为“盲区航迹”。不再要求
  非盲区样本必须在同一时刻具有`platform_associations.confirmed=true`才被
  纳入，因此从未关联数据链的本机平台航迹也不会成为遗漏的第三类，确认
  短暂中断也不再造成展示层人为断线。
- `platform_associations`继续读取，但降为平台航迹的诊断属性：顶部平台摘要
  在全部平台点数之后附带“确认支持点数”，单航迹详情同时显示确认关联样本
  数、无确认支持样本数以及提供支持的站级复合批号。该元数据不影响平台/
  盲区类别、样本收录、折线连续性或在线算法结果。
- 回归测试`evaluation/tests/test_system_tracks_analyze_classification.m`同步改为
  验证单页、P10/P11/B20000三条体系ID的完整二分、10个实际输出点全部纳入、
  确认支持3点只作子指标、两类默认航迹的真值联动以及盲区父项独立开关。
  本次仍只修改离线展示、测试和说明，不改变仿真、站级滤波、T2TA关联、
  盲区聚类、接管状态机、平台融合或体系级输出算法。

## 81. 2026-09-07 T2TA三维真值与平台航迹增加父子复选目录

- `T2TA_tracks_analyze.m`的“三维显示筛选”将原先只能整组切换的“显示真实
  航迹”和“显示平台航迹”改为父子两级。真实航迹子项按物理真值ID逐条建立，
  并明确标为“主目标真值 Tn”或“被错联目标真值 Tn”；平台航迹子项按平台
  批号逐条建立并标为“平台航迹 Pn”。子项颜色与其三维折线及图例一致。
- 每个子项的句柄组同时包含该航迹折线、所有连续段起点符号、文字引导线和
  起点文字，因此关闭单个T/P子项不会留下孤立标签。父级负责本类全部子项
  的一键全开/全关；单独关闭子项只影响自身，至少一个子项可见时父级保持
  选中，全部子项关闭后父级自动取消。原GR1～GR4、雷达站位置、错联两端及
  连接线的显示开关和数据口径均未改变。
- 筛选容器改为两列原生可滚动`uigridlayout`：左列显示子目录连接符，右列
  放置复选框；行数按实际有效真值航迹和平台航迹动态生成。目标或平台批号
  较多时连续上下滚动查看，不缩小控件、不做翻页，也不创建无有效轨迹子项。
- 真值与平台主折线新增稳定Tag及`track_id/role`显示身份，供复选回调和离线
  自动核验使用，不写入日志、不回流在线算法。新增
  `evaluation/tests/test_t2ta_tracks_3d_track_tree.m`，以T2/T9和P2/P20验证
  父子控件数量、身份绑定、默认可见性、逐条显隐、起点随动和父级批量状态；
  该测试已加入`run_t2ta_rmse_tests`。本轮只修改离线展示、测试及说明，没有
  修改T2TA关联、站级航迹、平台滤波、盲区聚类或体系融合算法。

## 82. 2026-09-07 T2TA三维错联关系按连续段建立子目录

- `T2TA_tracks_analyze.m`将原单一“显示错联地面端”开关改为“显示错联关系”
  父子目录。子项主键为`(station_id, station_track_id,
  relation_platform_id)`，再按对应雷达站正式数据链周期的1.5倍切分连续时段；
  同一站级批号与平台批号中断后再次错联会形成两个子项，不会重新堆成一个
  不可分辨的红色端点云。真值ID只写入说明标签，不参与主键，避免真值缺失
  把同一关系误切碎。
- 每个连续段自身包含两侧诊断上下文：地面侧采用所属GR颜色实线，平台侧采用
  所属P颜色虚线；逐帧地面端继续用红叉、平台端用深红空心方框、两端之间用
  浅红虚线。段首分别标注`GRx/批号n`和`Pn`，子项标签同时给出两侧真值、
  开始/结束时间和帧数。即使普通GR航迹或平台航迹目录被关闭，选中的错联段
  仍能独立说明“哪条地面航迹错连到哪条平台航迹”。
- 错联父项负责全部连续段的一键全开/全关，单个子项只控制本段全部图元；进入
  三维页面时默认只显示按时间排序的第一段，其余段保留在右侧原生滚动目录中。
  同一关系同一时刻的重复诊断事件在显示层只绘制一次，原始日志不修改。
- 新增`evaluation/tests/test_t2ta_tracks_3d_wrong_relation_tree.m`，构造同一
  `GR1/批2→P20`关系在2～3 s连续错联、5 s中断后再次错联的场景，验证两段
  切分、身份/时段/帧数标签、默认首段、双方上下文、独立子项和父级批量开关。
  测试已加入`run_t2ta_rmse_tests`。本轮只改变离线展示、测试和说明，没有
  修改T2TA关联判决、雷达站航迹、平台滤波、盲区聚类或体系融合结果。

## 83. 2026-09-07 T2TA错联段增加完整站级批号航迹下级选项

- `T2TA_tracks_analyze.m`三维筛选区顶部每个`GRx雷达站航迹`开关后动态追加
  当前实际绘制的本站批号；单批号显示为`（批号8）`，多批号按升序完整列出，
  无相关轨迹时显示`（无相关批号）`。同一文本写入Tooltip，批号来自当前目标
  的实际地面航迹分组，不硬编码，也不把不同雷达站同号批次混合。
- 每个错联连续段下面新增默认关闭的三级选项
  `展示完整雷达站航迹：GRx/批号n（N点）`。完整轨迹从本批次全部规范化
  T2TA微观日志中按`(station_id,station_track_id)`恢复，不受当前所选真值、
  平台候选、正确/错联状态或当前错联时段过滤；同一帧的重复平台假设只保留
  一个地面点，超过本站数据链周期1.5倍的缺报仍插入`NaN`断线。
- 完整航迹使用所属GR颜色，并只在全寿命第一个有效点标注
  `GRx/批号n 完整起点`。错联段原有地面/平台上下文、红叉、空心方框和连接线
  保持独立；因此用户可同时看到整个站级批号以及红色错联发生区间，也可关闭
  错联证据只查看完整批号轨迹。
- 同一站级批号若参与多个错联段，只创建一份完整轨迹图元。各段下级选项按
  `full_ground_key`共享该图层，任一项勾选即显示，最后一项取消才隐藏，避免
  重复绘制导致线宽和亮度异常。错联父项关闭会清空两级子项；重新打开只恢复
  全部错联段，不自动打开这些可选完整轨迹。
- 三维窗口默认尺寸增至1580×900，右侧筛选栏由245 px加宽到420 px，内部
  改为三列目录布局；长关系标签同时提供Tooltip，避免两侧批号、真值和时段
  被遮挡。扩展后的`test_t2ta_tracks_3d_wrong_relation_tree.m`覆盖顶部批号、
  420 px布局、两段下级选项、5点完整轨迹、默认隐藏、唯一共享图元和父子联动。
  本轮仍只修改离线展示、测试和说明，未改变在线关联、聚类、滤波或融合算法。

## 84. 2026-09-07 T2TA平台航迹子项显示真值身份

- `T2TA_tracks_analyze.m`的“显示平台航迹”子目录、三维图例和平台段首标注，
  由仅显示`P批号`改为同时显示该平台航迹的离线真值身份，例如
  `平台航迹 P20（真值T2）`。真值首先取自完整1 Hz空间快照中同批号平台航迹
  的`target_id_true`，从而与画出的完整平台轨迹保持同一口径；旧空间日志缺少
  该探针时，才从本批次全部T2TA微观事件回退读取平台侧真值。
- 同一平台批号若在保存时段内涉及多个有效真值，不隐藏平台航迹自身的身份
  切换，而以`真值T2/T9`完整列出；没有任何有效离线探针时显示`真值T?`。
  这些真值只用于离线标签和图例，绝不进入代价矩阵、门限、M/N确认、冲突
  结算、平台滤波、盲区聚类或体系融合。
- 扩展`evaluation/tests/test_t2ta_tracks_3d_track_tree.m`，在空间快照中显式设置
  P2→T2、P20→T9并验证两个平台子项文本。本轮没有修改在线关联算法或既有
  错联定义；`confirmed_wrong`仍指生效平台真值与地面真值不同，
  `establishing_wrong`仍指尚未确认阶段的单帧错误分配。

## 85. 2026-09-07 T2TA平台航迹增加真值分段三级展示

- `T2TA_tracks_analyze.m`在每个`平台航迹 Pn（真值...）`一级子项下面新增
  默认关闭的`分段展示真值`三级复选框。平台批号框仍负责整条航迹显隐；分段
  框只在该平台可见时，将原统一批号色虚线互斥替换为真值分段色，不会叠画
  两套轨迹，也不会把已经关闭的平台航迹重新打开。平台父项全关/全开时保留
  用户对各批号分段模式的选择。
- 真值分段以平台空间快照时刻为坐标：平台真值变化、已知/未知状态变化或平台
  快照缺口超过既有连续阈值时建立新段；每段首标注`P批号→T编号`，单点段画
  圆点，连续段保持平台虚线语义。相同T编号在真实航迹和全部平台段中使用由
  真值ID确定的稳定颜色，并避开错联证据的纯红色；未知段使用灰色T?。
- 新版空间日志若含`platform_tracks.target_id_true`则优先逐帧使用；当前旧日志
  缺少该字段时，从本批次全部微观日志的`platform_true_id`和
  `effective_platform_true_id`恢复时间序列。候选平台优先按platform_state_time
  对齐；生效平台与候选不同时改用sample_time。相同优先级同一时刻真值冲突
  明确标为未知，不任意选一个。首个探针前和最后探针后使用边界身份保持。
- 分段恢复绝不使用地面端`true_id`，避免把`GR/批号(T9)→P20(T2)`错联中的T9
  误涂到P20。所有新增处理只产生隐藏的离线图元和筛选控件，不修改门限、
  代价矩阵、M/N确认、冲突结算、平台滤波、盲区聚类或体系融合。
- 扩展`evaluation/tests/test_t2ta_tracks_3d_track_tree.m`，构造P20在1～2 s由
  T2切换为T9的快照，验证三级目录默认关闭、P20拆成两段、P2保持单段、
  `P20→T2/T9`段首标签、统一色/分段色互斥，以及关闭平台后保留分段模式并在
  重开时恢复。本轮仍仅修改离线展示、回归测试和说明。

## 86. 2026-09-07 体系级平台航迹增加真值分段三级展示

- `System_tracks_analyze.m`在每条平台航迹`Pn · T... · N点`子项下面新增默认
  关闭的`分段展示真值`三级复选框。开启后，原统一批号色平台航迹与真值分段
  图层互斥切换；关闭平台航迹不会清除分段模式，重新打开后按用户上次选择
  恢复。盲区航迹不建立该下级项，原平台/盲区全集二分和父目录语义不变。
- 分段直接使用体系空间快照随每条非盲区`system_track`保存的逐帧
  `target_id_true`，不依赖数据链事件，因此能够保留数据链开始上报以前的平台
  真值切换。真值变化、已知/未知变化或空间快照缺口都会切开新段；连续段保持
  平台实线语义，单点段用圆点表示，每段首标注`P批号→T编号`。相同T编号采用
  与T2TA页面一致的稳定真值颜色，未知段使用灰色。
- “聚焦当前可见航迹”已将真值分段折线纳入当前取景数据，避免切换分段模式后
  因统一色图层隐藏而无法正确聚焦。扩展
  `evaluation/tests/test_system_tracks_analyze_classification.m`，以P10从T1切换
  T3验证三级目录数量、默认状态、两段身份、段首文字、两套图层互斥以及关闭/
  重开平台航迹后的模式保持。本轮只修改离线展示、测试和说明，不改变体系
  关联、盲区聚类、平台融合、雷达站跟踪或任何在线输出。

## 87. 2026-09-08 体系级关联融合迁移到最新远程基线

- 以远程仓库最新提交`74ef61d`为唯一合并基线，将离线版本中已经验证的
  四地面雷达站、真值分组站级卡尔曼航迹、独立数据链、平台关联、盲区聚类、
  平台—盲区接管、体系输出诊断与离线分析工具整体迁入。站级航迹固定按原始
  量测`target_id_true`分组建立，不增加模式开关，也不保留旧雷达站跟踪系统
  作为运行分支；真值只用于该仿真数据链输入整形边界，后续关联和融合仍按
  状态、门限与确认机运行。
- 适配最新主线的`sensor_batch_bindings`六字段契约：平台直接关联与平台已接管
  的盲区贡献写入真实`platform_fusion_batch_id`，独立盲区输出写0；同一站级
  绑定更新时同步刷新平台批号，且禁止把盲区体系ID写入平台批号字段。由此保留
  最新主线对综合识别提供的平台批号语义，同时完整迁入离线体系融合行为。
- 保留最新主线的GUI回放与历史压缩、平台融合、目标类型配置、综合识别V2和
  威胁评估实现。`fusion/recognition_v2`、`fusion/run_identification.m`及
  `fusion/run_threat_assessment.m`没有修改；本次不处理综合识别使用
  `target_id_true`的问题，也不借迁移扩大模块边界。
- 将地面站航迹、T2TA关联、单帧关联、盲区诊断和体系航迹三维分析脚本及其
  回归测试一并迁入，并扩充统一测试入口，使站级五目标分页/滚动、批号层级、
  T2TA真值与错联关系树、体系平台/盲区分类、各阶段状态机、上报寿命门限、
  绑定语义、空间诊断快照及盲区诊断观察器均由同一套回归覆盖。
- 扩充后的`run_t2ta_rmse_tests`完整通过并输出`ALL_T2TA_RMSE_TESTS_OK`；最新
  主线的`test_target_type_taxonomy`和`test_sensor_batch_bindings`保护测试也
  单独通过。生产脚本同时完成MATLAB静态诊断，未发现阻止解析或运行的问题。
- 本次迁移按“一次最终提交”执行，不把中间拷贝、冲突解决或临时数据写入
  Git历史；仿真结果、MAT文件、压缩包和临时图片均不纳入提交。

## 88. 2026-09-16 单帧关联统计拆分四类真值判决

- `compute_t2ta_single_frame_metrics`输出升级为schema v2：保留即时正确、错误
  关联，将`rejected`按`expected_platform_present`拆为正确拒绝和漏关联。
  存在性指报文采样时刻的历史平台库；仍按报文到达时刻绘制，不读取M/N确认
  字段或`decision_outcome`，不改变任何在线关联、门限、分配或融合逻辑。
- 拒绝事件的存在标志仅接受logical或数值0/1标量，缺失或非法时记为不可评价。
  `unknown_event_count`与逐包计算的`log_gap_count`分别表达信息不足和缺少
  事件，不能相互替代；保留原始事件，并按同包同本站批号核验重复。重复组
  整体隔离为一个不可评价目标，另报额外重复条数，不任取其中一条判决。
- 总体、分站和各到达时刻均累加独立诊断，防止重复或跨包超额抵消缺口。缺少
  逐包日志时明确提示分母回退，缺少批号时提示查重受限；已记录报文的计数
  守恒不等于证明所有输入报文均有日志。未修改日志生产端，也未重跑仿真。
- `T2TA_single_frame_association_rate`使用五张卡片（总数及四类），绿/红/蓝/橙
  堆叠柱和四条占比曲线；不可评价非零时加灰柱，日志缺口不补柱。所有占比均
  除以报文目标总数，卡片保留两位小数，零分母显示N/A；动态生成实际站号页。
  页首分别报告不可评价、缺口、重复、额外事件，口径页解释历史时间和覆盖限制。
- 扩展统计与界面测试，覆盖四类计数、多站/到达时刻聚合、M/N独立性、非法及
  缺失存在标志、旧批号回退、重复和缺口同现、跨包超额、零分母、动态分页和
  灰色辅助柱。两项测试在MATLAB R2025b通过，四个修改的MATLAB文件均通过
  静态检查（0条诊断），并已导出实际日志界面检查布局。
- 现有日志只读核验：目标22551，正确关联14596（64.72%），错误关联7815
  （34.65%），正确拒绝11（0.05%），漏关联129（0.57%）；原140条拒绝因此
  拆为11+129。已记录报文内不可评价、缺口、重复和超额均为0，分母未回退；
  该结果不证明日志外的全部输入报文均已覆盖。未进行Git添加、提交或推送。

## 89. 2026-09-16 滑窗关联展示采用五类判决

- `compute_t2ta_multistation_metrics`新增统一的`undetermined`计数，仅合并
  `establishing_correct`与`establishing_wrong`，并保留原细分类别。五类业务
  结果为确认正确、确认错联、未确定、正确拒绝、漏关联；`unevaluable_total`
  单列已确认但真值未知及其他不可评价事件，五类加不可评价等于已记录事件总数。
- 离线分类优先使用生效确认关系及其真值，再评价本帧候选和未分配结果。
  本帧未分配但历史确认仍有效时按生效关系分类；重新建立的候选计未确定。
  正式生效平台身份/真值明确未知时不使用当前候选或历史缓存补齐，旧日志
  回退与原判决标签不一致时给出说明；未改在线M/N、门限或融合状态机。
- 平台存在标志仅接受logical或数值0/1，缺失或非法时单列
  `unknown_opportunities`。正/负机会指标保持原公式，但只使用已知机会并
  提示覆盖限制；未知拒绝事件不猜测为正确拒绝或漏关联，也不补入未确定。
- `T2TA_Correct_associationate_rate`总体及动态分站页固定展示绿/红/紫/蓝/橙
  五类柱与图例，零计数类别也保留。不可评价非零时增加灰色辅助柱；总体和
  分站摘要列出五类及诊断。顶部指标、下方三条指标曲线及1 s到达时刻分箱
  保持原口径。分目标表增加五类独立列，异常排序只优先考虑确认错联与漏关联。
- 扩展纯统计与阶段G界面测试，覆盖分类守恒、确认保留、重新建立、未知真值、
  非法存在标志、零计数图例、非连续站号、灰柱和目标排序。两项测试在MATLAB
  R2025b通过，两份生产脚本静态检查均无诊断；测试文件仅有原有的标量判断
  风格提示。已导出总体趋势和分目标表检查实际界面布局。
- 现有日志核验：确认正确14535、确认错联7749、未确定127（61+66）、正确
  拒绝11、漏关联129，总计22551，不可评价0。与修改前版本逐项比较，既有
  总体指标、系统目标指标及逐事件判决完全一致。原单帧四类修改、在线融合
  文件和生产MAT日志的哈希保持不变；没有执行Git添加、提交或推送。

## 90. 2026-09-16 滑窗密集柱形图增强类别颜色区分

- `T2TA_Correct_associationate_rate`将未确定从紫色改为深灰（RGB 0.16/0.16/
  0.16），正确拒绝改为亮蓝（RGB 0/0.55/1），拉开密集细柱中的色相和明暗差异。
  全部总体、分站页及图例使用同一配色，口径说明同步更新；不可评价保留更浅的
  中灰，确认正确、确认错联和漏关联沿用原颜色。仅调整展示配色及说明。

## 91. 2026-09-16 滑窗顶部指标增加中文分式及统计单元说明

- `T2TA_Correct_associationate_rate`将四张比例卡扩展为名称/数值、中文上下
  分式及口径说明。原生标签和水平分数线展示分子、分母，统一带×100%；
  确认精度使用确认正确数/全部可评价确认数，端到端率和正机会错联率分别
  使用正机会中的确认正确数、确认错联数/正关联机会总数，清洁率使用清洁
  目标时刻组数/有效目标时刻组数。统计核心和零分母N/A规则不变。
- 总数卡说明逐站、逐报文、逐条航迹累计判决，同目标跨站和跨报文分别计数；
  悬浮说明及口径页解释五类与不可评价均在总数内，不是去重目标或报文数。
  正机会以报文采样时刻历史平台库的同真值存在性为准；目标时刻组跨站合并，
  至少一站确认正确且无站确认错联才清洁。同步增加未知字段与分组边界说明。
- 已用现有日志检查1480×900与2048×1100窗口，中文分式和说明均完整显示；
  MATLAB静态检查无诊断，现有阶段G界面检查通过。口径说明保留旧日志缺少
  采样时刻时回退到到达时刻的兼容边界。

## 92. 2026-09-16 滑窗展示精简卡片并统一应关联目标用语

- `T2TA_Correct_associationate_rate`移除顶部各指标卡下方的小字说明和系统
  目标清洁率展示；顶部保留判决总数、确认关联精度、端到端正确融合率、
  应关联目标错联率及固定1 s聚合间隔。比例仍显示中文上下分式，顶部高度
  从180 px缩至134 px，累计统计和分母定义集中在统计口径页。
- 卡片、公式、曲线图例、全站及分站摘要、分目标表和说明页统一使用
  “应关联的目标总数”“应关联目标中确认正确/错联的数量”“应关联目标
  错联率”。总数仍按各站各报文的目标条目累计，不按真实目标去重；平台
  存在性未知的条目不猜测为应关联或不应关联。界面同步翻译旧日志提示用语。
- 纯统计核心、指标字段和实际分子分母保持原口径，五类判决名称及配色保持
  不变；现有界面检查的曲线名称同步更新，以继续核验实际曲线数值。

## 93. 2026-09-16 滑窗展示统一为应关联目标三项比率

- `T2TA_Correct_associationate_rate`移除顶部统计聚合间隔说明和确认关联精度
  卡片。四张等宽卡依次为关联判决总数、应关联目标正确关联率、应关联目标
  错联率、应关联目标漏关联率，后三项继续展示中文分子分母及×100%。
- 正确关联率沿用原`end_to_end_correct_pct`，错联率沿用
  `positive_confirmed_wrong_pct`，新增漏关联率展示读取已有
  `rejected_expected_pct`。三者均除以应关联的目标总数，漏关联只取五类
  中的漏关联，不含未确定或信息不足，不用100%减其他指标计算。
- 总体和分站折线图统一使用正确关联/错联/漏关联三条绿/红/橙曲线，图标题
  固定为“关联效果柱形图”和“关联效果折线图”。页首摘要移除不可评价、
  平台存在性未知的文字，统计核心及诊断计数保留；分目标表仍可查确认精度。
  实际1 s聚合与时间语义不变，详细口径仍在说明页，新增三项之和未必100%的解释。
- 同步现有阶段G界面检查的指标断言：包含待确认时漏关联率不补足至100%，
  含信息不足时按1/7显示14.3%，并检查曲线实际数值及空日志N/A。
- 本次MATLAB静态检查无诊断，现有阶段G界面检查通过；已检查默认和宽屏
  的总体、GR3及分目标表。现有日志漏关联率为129/19990×100%，按一位小数
  显示0.6%；正确关联率和错联率仍为72.7%、26.1%。

## 94. 2026-09-16 滑窗顶部指标随分页切换并展示实际分子分母

- `T2TA_Correct_associationate_rate`将三项分式更新为“文字（整数数量）”，
  总体/GR页同步更新判决总数、百分比、三个分子和共同分母。顶部标题显示
  “总体关联指标”或实际“GRx关联指标”；明细和说明页明确恢复总体统计。
  使用SelectedTab属性监听，覆盖鼠标和程序切页，按每页绑定的真实站号摘要
  取值，不按页序号猜站号；每次切页只刷新卡片，不重算统计、不重绘全部图表。
- 删除总体及各站趋势页的文字摘要控件、生成函数和58 px布局行，两幅图直接
  均分可用高度。指标仍是相应范围的全时段累计，图表缩放不改变卡片计数。
- 核心摘要新增`positive_confirmed_correct`显式保存正确关联率的原始整数
  分子，沿用既有筛选与百分比公式。排除不应关联或存在性未知的确认正确
  事件，不从四舍五入后的百分比反推，也不使用全部确认正确数替代条件分子。
- 扩展现有统计与界面检查，核验原始分子及分站/报文/时间累计、总体与多站
  往返切换、非连续站号、明细和说明页恢复总体、空数据0计数/N/A及摘要布局删除。
- MATLAB纯统计与阶段G界面检查通过，两份生产脚本静态检查无诊断；实际日志
  已检查总体默认/宽屏、GR1默认和GR3宽屏显示。总体分式为14535/19990、
  5218/19990、129/19990；切换GR3后为3614/4998、1339/4998、18/4998，
  顶部判决总数同步由22551变为5638，图表已使用删除摘要后腾出的高度。

## 95. 2026-09-17 三维诊断统一真值与平台航迹线型

- `T2TA_tracks_analyze`的三维窗口统一使用虚线显示主目标和被错联目标的真实
  航迹，使用实线显示平台航迹，便于区分平滑真值与可能抖动的平台估计轨迹。
- 平台统一批号色、分段真值色、错联关系的平台侧上下文均采用实线；同步更新
  控件说明和函数注释。各航迹身份颜色、起点符号、时间缺口断线和关联连接线
  的语义保持原有规则。本次只调整离线线型，不改变坐标、日志或在线算法。

## 96. 2026-09-17 三维雷达站三级目录、逐航迹配色与自动取景

- `T2TA_tracks_analyze`新增“展示雷达站航迹→GR站号→GR/批号”三级复选；
  同站不同批号、跨站相同批号独立控制，同一复合身份的多个真值段共享叶项。
  父项批量开关，子项向上按任一可见汇总，无有效位置的批号不生成叶项，空站禁用。
- 航迹颜色由站号和批号确定，勾选或换目标组合不变；普通航迹、错联上下文及
  完整站级航迹共用身份色。图例和起点标注显示GR/批号，真值/平台线型规则保持。
- 滚动目录上方固定“全局展示”“聚焦所选航迹”两个按钮。全局包含全部相关
  航迹、载机和雷达站背景；聚焦只使用可见航迹，包括已选错联上下文/完整航迹，
  排除载机、雷达站位置、隐藏航迹、文字引导线。保留勾选与观察角度，重置
  缩放/平移导致的相机偏移；单点保留最小边距，空选择提示且不改变当前范围。
- 新增界面回归检查覆盖复合身份、层级联动、无效位置、单点分段、空选择、
  远处背景排除、往返取景稳定与原始坐标不变；调整已有右栏布局检查。
- MATLAB静态检查及三项三维界面回归检查通过；实际T11/T12/T13数据确认四站
  共12个独立批号叶项，已检查全局、GR4三条航迹聚焦和GR4/批号9单条聚焦。
  聚焦后雷达站与载机不再拉大取景范围，三个批号颜色及开关互相独立。

## 97. 2026-09-17 起点花瓣布局与展示性能优化

- 三维起点标签按当前屏幕投影分簇，使用多方向、多圈有限搜索并按文字实际尺寸
  避让，仅处理可见标签。真实起点和航迹坐标不变，以同色细线连接文字。
- 旋转、缩放、平移、窗口尺寸及显隐变化合并处理，静止0.20 s后重新排布；
  空闲时停止计时器，窗口销毁时释放监听资源。全局/聚焦只用航迹几何范围。
- 物理目标两侧真值身份在规范化时缓存，避免为每个目标重复解析全部事件。
  单站详情页首次进入时绘制，重访复用，切换目标后清空旧图并失效待办缓存。
- 错联证据按连续段合并图形对象，全部逐帧端点保留，连线之间用NaN断开，
  UserData.sample_time保存对应样本时刻，不降低采样率或改变关联结果。
- 使用同一份实际T11/T12/T13仿真记录进行修改前后计时、功能及视觉验证。
- 验证完成：生产脚本及新增投影/取景断言静态检查无诊断；五项既有界面回归
  （三级雷达树与取景、真值/平台树、错联树、详情滚动、阶段G界面）通过。
  补充验证了直接改View、改变窗口尺寸、往返取景后的确定性、真实锚点不变、
  批量错联端点/NaN断线/逐样本时间完整性，以及窗口关闭时专属计时器释放。
- 同机器、同日志、相同profile条件的一次基线/最终对比：主界面52.140→12.901 s，
  三维T11/T12/T13窗口24.614→10.212 s。profile有额外开销，数值仅作本次对比，
  不作为所有数据规模和机器的固定耗时保证；各站详情首次切入仍有按需绘制开销。
- 实际8个可见平台标签及29个真值/平台/雷达站标签、多个观察角度的屏幕文字框
  重叠面积均为0；文字尺寸缓存后本次旋转/混合显示重排约0.35～0.65 s，连续
  鼠标操作期间只记录变化，静止后执行。特别处理uigridlayout异步尺寸分配和
  View属性更新；视口外背景起点不挤入聚焦范围，长标签保留原文并使用同色引线。
## 98. 2026-09-17 新增按异常事件展开的T2TA关联诊断

- 新增独立入口`T2TA_association_diagnose.m`，保留`T2TA_tracks_analyze.m`原文件。
  按雷达站、数据链目标和异常类别筛选连续时段，点击后统一定位当前判决；
  逐条导航、时间游标及前后5/10/20/30秒上下文同步空间、误差、候选和过程页。
- 新增只读`build_t2ta_diagnostic_model`与`query_t2ta_diagnostic_event`：正式
  生效关系优先；确认未知不能由当帧候选真值覆盖；异常段按复合批号、类别、
  平台、真值标签、正常间断及报文缺口拆分，不合并不同雷达站的相同批号。
- 同真值候选包含原始存在性记录和同采样时刻全部可恢复的同真值平台；明确
  这不是完整在线候选库。支持同真值多平台、实际候选与生效平台不同的情况。
  原始d²仅归属当帧分配对象；未分配最小门内代价不能挂到某个未知候选。
- 空间与误差采用采样时间，过程采用到达时间；标题并列显示两者及记录时延。
  本次判决状态、其他同刻微观观察、空间快照参考分别标注来源；缺少采样时间
  或真值范围外不外推。误差均相对当前研究目标，不冒充错误平台的自身RMSE。
- 候选表显示位置差、可用速度差、原始代价和同包其他批号分配；复核、窗口、
  最近解除与累计解除作为事实呈现，不把历史账本值当成本帧刚发生的解除。
  现有日志没有完整候选代价/协方差、竞争顺序、逐次量测归属和生成版本，
  界面明确证据边界，不自动断言抖动或串轨为根因。没有改动在线算法或日志。
- 仅绘制当前局部窗口，滑块拖动结束后刷新；切帧重置包括隐藏句柄在内的
  旧标记、文字、连接线和游标，防止前一对象遗留。平台编号过程使用阶梯图。
- 新增`test_t2ta_association_diagnose`，覆盖8秒时延、多正确候选、跨站同号、
  候选/生效分离、未知证据、未分配代价、缺包分段、空日志和无异常输入、
  筛选/导航联动及隐藏图元清理。四份生产/测试代码MATLAB静态检查无诊断，
  合成回归通过；当前results的只读副本(231条事件、77段异常)完成三个页面
  视觉验收。该副本为短时结果，不能代表此前22551条完整仿真的性能或覆盖率。
- 新增`docs/T2TA关联异常诊断使用说明.md`，说明启动、事件导航、各类证据的
  含义及后续如需完整因果复盘应补充的日志。Git添加、提交和推送由用户自行处理。

- 最终项目入口复验时完整结果已更新：22551条判决、236段异常，到达时间19～300秒。
  完整日志副本验证GR2/T11到达200秒、采样192秒的确认错联，实际P21、同真值
  候选P7、同包其他分配与8秒时延均正确联动。补充等比例水平视图的显式范围，
  防止裁切大偏差曲线；已知报文序号缺口强制断线。相关静态检查和回归通过。

## 99. 2026-09-17 新增以平台航迹为索引的关联状态条展示

- 新增独立入口 `T2TA_platform_tracks_analyze.m`，保留原真值索引展示与事件诊断
  脚本。每页最多三个平台，平台生存主条按同刻平台侧真值分色，段内标注T编号。
  同一真值再次出现恢复同色；没有证据、冲突或未知标签显示灰色，不填补首尾。
- 新增只读 `evaluation/build_t2ta_platform_timeline.m`：空间快照独立确定平台
  生存边界，微观日志仅辅助恢复同刻平台真值。平台ID不随真值切换拆分；没有
  空间存在性记录的平台仅显示观测点，不能以关联起止时间冒充完整平台寿命。
- 每个平台下每个雷达站只占一行，站号+批号决定稳定颜色，段内同时标批号和
  数据链真值。同站多个批号分时同排，重叠关系在该站行内错开，不互相覆盖。
  仅展示确认生效关系；未确认、换平台和缺包断段。只改变真值标签、关系连续
  时相邻状态段共用边界，不画成假断联。单次观测不伪造持续时长。
- 提供到达/采样两种关联时间口径，默认到达；主条始终使用平台状态时间。
  有时延时提示不能直接比较到达模式同横坐标标签；采样模式用于对齐历史真值。
  悬停/点击显示完整身份、双时间端点及报文数；短段文字随缩放自动显隐。
- 惰性绘制平台分页，只加载微观日志与空间快照，不启动原三维界面。UI排版
  后采用0.12秒单次延迟刷新文字，空闲停止、关闭窗口释放专属计时器。
  下方关联详情与三维展示仅占位，三维按钮禁用。
- 新增 `evaluation/tests/test_t2ta_platform_tracks_analyze.m`：覆盖生存缺口、
  真值切换和未知/冲突、候选/生效分离、同站多批号/重叠、未确认及缺包断线、
  8秒时延、惰性分页、短段放大、空日志和图窗计时器释放。三份MATLAB文件
  静态检查无诊断，合成回归通过；实际22551条判决、26条平台的22284条确认
  记录全部归入108个关联段，数量核对一致。已检查复杂平台页、采样放大视图
  和1280×760窗口布局，长段标签与短段显隐正常。
- 新增 `docs/T2TA平台航迹索引展示说明.md`，说明时间口径、快照分辨率、
  平台累计真值标签含义及日志证据边界；未修改在线算法、结果日志或原脚本。
  Git添加、提交、推送仍由用户手动处理。

## 100. 2026-09-18 平台索引展示统一基础配色与细线样式

- 调整 `T2TA_platform_tracks_analyze.m` 展示样式：平台主条4.5pt实线，数据链
  子条2.5pt实线，替换大面积色带；标签位于对应线段中部上方，统一深色文字。
- 所有平台主条与雷达站行都以深蓝基础色开始。每个平台主条独立按已知真值
  首次出现顺序配色，每个平台的每个雷达站行独立按批号首次关联顺序配色；
  切换到新身份才换色，切回原身份恢复原色，未知真值灰色且不占基础色。
  批号不变时不因数据链真值变化换色；颜色不再是跨平台/站的全局身份编码。
- 配色使用本行完整历史，分页、缩放、到达/采样口径切换均保持稳定；同期
  重叠关系仍在同一站行内错开。文字根据水平长度与行间距显隐，短段保留
  悬停/点击提示。关联数据、判决统计、时间口径、下方占位功能均未变更。
- 同步更新界面展示说明和 `docs/T2TA平台航迹索引展示说明.md`。现有平台
  时间轴回归通过，脚本MATLAB静态检查无诊断；使用实际22551条判决、26条
  平台、22284条确认记录检查普通页、复杂切换页、采样时间放大视图及
  1280×760窗口。已核对重复真值与批号返回原色，例如P22/GR2批11→批15→批11。
- 原 `T2TA_tracks_analyze.m` 和时间轴模型保持不变；不执行Git添加、提交或推送。

## 101. 2026-09-18 平台索引展示恢复分站配色、加粗与圆头起点

- 调整 `T2TA_platform_tracks_analyze.m`：采用与原展示相同的 `lines` 配色，
  GR1～GR4首个批号分别为蓝、橙、金黄、紫色，同站跨平台使用一致基础色。
  主条首个已知真值为蓝色；每行身份首次出现时分配新色，真值或批号返回
  时复用原色，未知真值仍为灰色；颜色继续由完整历史确定。
- 主条由4.5pt加粗至7pt，数据链子条由2.5pt加粗至4.5pt。独立起点和断开
  后重连的起点使用等线宽圆头，复用现有线对象的首点标记，不新增图元。
  连续主条内部颜色切换处保留平直边界；孤立观测仍用竖线，不伪造时长。
- 标签依据实际线宽与图轴尺寸放在线段顶部3px之外，保留短段显隐和悬停
  提示；同步更新界面展示说明及 `docs/T2TA平台航迹索引展示说明.md`。
- MATLAB静态检查无诊断，现有平台时间轴模型与UI回归通过。使用实际26条
  平台、22551条判决、22284条确认记录检查普通页、P22～P24复杂切换页、
  采样时间放大视图和1280×760窗口，确认线宽、圆头、标签及颜色复用正常。
- 原 `T2TA_tracks_analyze.m`、时间轴模型和结果数据不变；不执行Git添加、
  提交或推送。


## 102. 2026-09-18 平台索引主条读取独立体系输出真值副本

- 修正 `evaluation/build_t2ta_platform_timeline.m` 主条真值来源：优先使用
  同刻平台快照标签，其次使用同一快照体系输出中的平台真值副本，最后回退
  同刻微观事件的平台侧标签。平台是否建立数据链关联不再限制主条真值覆盖。
- 体系副本必须与平台存在性记录具有两边唯一的相同编号，显式为非盲区输出，
  状态时间差不超过1e-6s、ECEF位置差不超过1e-6m；不按距离重新关联，不因
  体系输出记录新增生存区间。字段缺失、重复身份或时空不一致时不采用副本。
  高优先级显式未知保留未知，禁止用低优先级标签覆盖，也不跨时刻填补。
- 更新 `T2TA_platform_tracks_analyze.m` 展示说明和
  `docs/T2TA平台航迹索引展示说明.md`，注明真值来源、优先级及数据边界。
- 扩展 `evaluation/tests/test_t2ta_platform_tracks_analyze.m`：覆盖无关联
  平台的完整标签、首尾及真值切换、未知优先级、旧日志回退、盲区隔离、重复
  身份和时空不一致排除，以及补真值不改变关联子条或填补平台缺席。
- 三份MATLAB文件静态检查无诊断，新增用例与原有模型/UI回归全部通过。
  实际7459个平台快照逐项核对与同刻体系输出标签一致；原1393个未知点补齐，
  本轮剩余未知点为0。P16恢复26个真值段，P18恢复7个。逐平台比较关联子条
  结构完全一致，22551条判决、22284条确认记录及平台生存快照数量均未改变。
  已检查P16～P18页到达/采样模式、局部放大和1280×760窗口显示。
- 仅修改离线读取与说明；原分析脚本、在线融合代码和MAT结果文件保持不变。
  本轮无需重新仿真；Git添加、提交、推送继续由用户手动执行。

## 103. 2026-09-18 平台索引关联子条增加错联背景和红色斜纹

- 在 `evaluation/build_t2ta_platform_timeline.m` 的每个确认关联段中增加
  `truth_runs`：逐事件比较数据链真值与采样历史中的实际生效平台真值，按
  正确/错联/未知状态及平台真值切分。缺采样时间或任一真值未知不判错联，
  不以其他候选平台或到达时刻的平台标签代替。连续记录共用下一判决边界，
  保留未确认/缺包断点与孤立观测，不外推最后一条记录。
- 在 `T2TA_platform_tracks_analyze.m` 的错联子区间绘制浅红半透明背景、
  细红框及45度红色斜纹，原有航迹线、圆头、配色和标签保留在背景上方。
  标签为背景留出间距；悬停/点击红框显示双方真值、采样/到达时间及判决数。
  到达/采样切换只调整显示位置，判错始终使用同一份采样历史证据。
- 每段背景仅使用一个面与一条NaN分隔的纹理线。缩放/平移/窗口调整复用
  原对象，只计算可见纹理，维持14px间距和最多18px框高；孤立错联以红色
  竖线显示，不增加横向时长。保留按页惰性绘制和单次排版计时器。
- 扩展 `evaluation/tests/test_t2ta_platform_tracks_analyze.m`：验证正确/
  错误/未知交替、候选/生效分离、缺采样时间排除、缺包/未确认断段、孤立
  错联、时间切换、图层顺序、45度纹理裁剪及缩放时图元复用。同步更新界面
  展示说明和 `docs/T2TA平台航迹索引展示说明.md`。
- 三份MATLAB文件静态检查无诊断，原有及新增回归通过。实际26条平台、
  22551条判决中的22284条确认记录逐项核对：14535条正确、7749条错联、
  0条未知。新增229个真值状态子区间；原108个关联段的端点、批号、真值、
  记录数以及平台生存条与基线完全一致。
- 已检查实际P7～P9的到达/采样视图、P16～P18、P22～P24复杂切换页、
  局部放大和1280×760窗口。原分析脚本、在线融合代码及MAT结果文件不变，
  无需重新仿真；Git添加、提交和推送继续由用户自行执行。

## 104. 2026-09-18 平台索引总览接入独立三维航迹展示

- 在 `T2TA_platform_tracks_analyze.m` 顶部增加“当前平台”下拉框及“三维航迹
  展示”按钮；切页默认选当前页第一条实际平台，点击主条、关联子条或错联
  背景也可改选。说明页与空数据禁用入口，下方平台关联详情继续占位。
- 新增 `evaluation/build_t2ta_platform_3d_scene.m`，以平台P编号构建只读
  空间场景。时间轴模型的关联段和真值子段新增原事件下标 `record_indices`，
  三维直接复用确认且实际生效的记录，不按真值编号扩大到其他平台，不混入
  未确认候选；站号与批号共同标识数据链航迹。
- 新增 `T2TA_platform_3d_viewer.m`：左侧ENU三维图，右侧平台/真值分段、
  雷达站→批号→完整航迹背景、相关真实航迹、载机、雷达位置和错联段筛选。
  平台与数据链使用实线，真值使用虚线；完整批号背景为浅色，只提供上下文。
  默认聚焦平台完整已保存轨迹及确认关联部分，真实航迹、背景和错联连线
  初始关闭。全局/聚焦按钮保留旋转角，起点标签与引导线不参与取景范围。
- 复用同目录空间日志内的参考点、平台、真值、载机与雷达位置，无需完整
  仿真文件。三维始终使用采样/状态时间；错联端点只采用身份和采样时刻匹配
  的历史关联位置或精确同刻平台快照。缺失不插值，不拿候选或到达时刻位置
  代替；平台缺席、报文缺口和无效位置断线，未知真值不判错联。
- 起点标签复用原三维的散开排布方法。筛选复用已有图元，场景在首次点击
  某平台时才生成；重复点击唤回已有窗口，关闭后重开复用场景缓存。不同
  平台窗口独立，关闭总览仍可查看已打开窗口；关闭三维释放专属排版计时器。
- 新增 `evaluation/tests/test_t2ta_platform_3d_viewer.m`，覆盖平台身份
  隔离、跨站同批号、候选/生效分离、8秒时延下的采样端点、缺失不补连、
  真值未知、层级筛选、完整背景、取景、分页选择、缓存与窗口资源释放。
  同步扩展原平台总览回归及 `docs/T2TA平台航迹索引展示说明.md`。
- 六份MATLAB代码静态检查通过，新旧回归通过。实际26个平台、22551条
  判决中的22284条确认记录逐条唯一归属；剔除新增下标字段后，二维模型
  与修改前完全一致。P1有1123条确认/0条错联，P7有1123条确认/280条错联，
  P22有937条确认/616条错联，错联均取得同采样时刻端点；无关联P16仍能
  展示自身298个保存点。检查普通、错联、真值分段、全局和1280×760布局。
- 本机单次实际数据验证中，P1首次打开约1.84秒，再次唤回约0.002秒；
  该数值仅为当次测量，不作运行时保证。原 `T2TA_tracks_analyze.m`、在线
  融合模块和MAT结果文件保持不变，无需重新仿真；Git操作仍由用户自行完成。

## 105. 2026-09-18 平台三维展示补充同站同真值的应关联对照

- 扩展 `evaluation/build_t2ta_platform_3d_scene.m`，新增独立的
  `references` 与逐站 `reference_status`。实际确认集合、平台航迹、错联
  端点和统计保持原样；对照不被计入已建立关联，也不触发在线重关联。
- 对每个确认判决，使用 `truth_runs.platform_truth_id` 中的采样历史平台
  真值，在同站同报文内寻找同真值数据链记录。采样时刻容差1e-6秒；两侧
  包号有效时必须相同，旧日志缺包号时还需到达时刻一致。允许对照处于未
  确认、拒绝或关联其他平台状态，不按距离择一；同真值多批号全部保留。
- 真值切换按逐条判决处理；未知真值、缺采样时间不补猜。已有实际关联原
  记录不重复绘入对照，缺包和无效位置保持断点，不扩展到无对应判决的时段。
  同报文无对应记录、平台真值缺失、采样时间缺失和对照坐标无效分别诊断，
  日志无对应记录不等同于雷达未探测，真值对应也不等同于通过关联门限。
- 调整 `T2TA_platform_3d_viewer.m`：每站下明确区分“实际关联：批号”和
  “应关联对照：批号·真值”；对照为绿色实线及间隔菱形，默认开启，叶项
  独立勾选，根项/站项汇总控制两类轨迹。没有有效坐标的对照禁用，缺证据
  在站下提示；沿用原图元复用、取景、缓存及排版策略，不修改二维时间条。
- 更新 `T2TA_platform_tracks_analyze.m` 展示说明以及
  `docs/T2TA平台航迹索引展示说明.md`。新增
  `evaluation/tests/test_t2ta_platform_reference_tracks.m`，覆盖跨站/跨包
  排除、平台真值切换、候选/生效分离、多批对应、实际记录去重、缺失分类、
  日志行列存储、无坐标禁用、独立勾选、父子汇总、取景及图元复用。
- 四份MATLAB代码静态检查通过，原三维回归和新增对照回归通过。实际P1、
  P7、P16、P22场景与修改前逐字段核对，除新增对照和诊断字段外完全一致。
  P7补入GR2批10/T11的280条记录，采样13～292秒，可与实际错联的GR2
  批13/T14及P7直接比较；1123条确认、280条错联统计不变。P22补入24组
  对照，逐条验证同站、同包、同采样时刻及平台采样真值一致。
- 已检查P7/GR2三方对照的大窗口、1280×760布局以及复杂P22页面。既有
  三维场景缓存继续有效于同一次总览运行；使用新功能需关闭旧窗口并重新
  运行总览，无需重新仿真。原真值索引脚本、在线融合和MAT结果文件不变；
  Git添加、提交、推送仍由用户自行完成。


## 106. 2026-10-08 独立轨迹可视化窗口

- 主控 GUI 集中显示场景、运行、回放和图层控制；3D轨迹可视化与空域俯视图分别放入两个可缩放、可原生最大化的非模态窗口，启动时一并打开。
- 主控顶部新增两个窗口打开按钮。绘图窗口点击 X 时隐藏并保留坐标轴和实时/回放句柄，再打开即可查看当前帧；主控窗口关闭时同时销毁两个绘图窗口并停止回放定时器。
- 两个窗口继续使用原有 `h_axes3d/h_axes2d` 更新路径，共享同一仿真帧、最近N步、标签和图层控制，不增加第二份场景或结果历史。
- 回放绘制的事件处理后检查主控窗口是否仍有效，避免关闭主控后定时器继续访问已销毁句柄。新增 `test_simulation_gui_windows`，覆盖窗口最大化、隐藏/重开、短时20目标场景绘制、回放及窗口/定时器清理。
- 运行中的回放timer停止后通过 `StopFcn` 删除，避免在绘图回调尚未退出时直接销毁timer产生R2022包装层失效句柄报错；只清理本主控拥有的timer，不再按公共Tag删除其他GUI的回放定时器。
- 2026-10-14 同步远程 `61cf638` 后保留远程全部体系级更新和开发记录，本节顺延为106。四站默认配置、平台/体系批号接口与独立GUI窗口测试通过；验证覆盖100帧场景与真实回放timer清理，未执行300s长时全算法仿真。

## 107. 2026-10-21 实时融合航迹列表与威胁排序

- 3D轨迹与空域俯视图独立窗口改为上图下表布局。两个只读表同步显示当前体系融合航迹，按威胁模块发布的 `score` 原精度降序排列，同分按航迹批号升序；未知威胁显示 `--` 并排在真实0之后。威胁度列一次性配置暖黄色背景、深色加粗文字，不逐帧重建样式。
- 列表包括批号、威胁度/等级、识别类型、敌我、相对本机RAE、WGS-84海拔、速度、航向、识别置信度、航迹时刻、状态和来源。威胁按体系航迹ID匹配；正式识别接口等长数组保持逐航迹输出顺序，显示侧先按该契约配对再排序，避免识别批号域与融合批号域不一致导致错配。不通过真值匹配或补造属性，不修改融合/识别/威胁算法。
- 当前表按既有显示刷新步间隔更新，只保留当前帧行数据；关闭实时点迹显示时列表仍更新。回放从对应帧的紧凑历史读取威胁和识别，空帧/新运行/清图清空旧行，仿真结束强制更新末帧列表。
- 完成结果继续自动显示在独立、可最大化的非模态“融合与评估结果”窗口，支持关闭后通过主控“查看评估”重开。新增显示侧数据构造和GUI短时全链测试，覆盖跨批号域、威胁排序、未知值、双表同步、回放与独立评估窗口。
- 验证：`test_fusion_track_table` 与 `test_simulation_gui_threat_tables` 通过，真实四模块两目标50帧运行并检查双表及评估窗口截图；100条列表数据构造10次平均约17.7ms（本机，仅数据构造，不含图形提交）。原有 `test_simulation_gui_windows` 主断言通过，但退出后仍偶发R2022 `timer/timercb` 包装层失效句柄报错；该关闭边界在此前窗口开发中也曾出现，本次未改动回放定时器实现，仍需单独修复。未执行300s长时全流程性能测试。

## 108. 2026-10-21 回放定时器防重入销毁与原子停止状态

- R2022的 `timer.delete` 在后端仍处于运行状态时会同步再次调用 `StopFcn`；原停止回调直接delete自身可能递归销毁，进而让 `timercb` 写入已删除对象。释放函数现先将该timer的 `StopFcn` 清空，再delete，切断删除回调重入。
- 停止统一先清空主控timer引用、播放标志和按钮状态，再停止/释放原timer。暂停、复位、停止和清图回调不再把旧app副本写回；末帧先完成绘制再停止，新仿真开始前停止旧回放。
- TimerFcn验证事件来源是当前主控拥有的有效timer，拒绝过期回调；使用 `BusyMode=drop` 和 `drawnow limitrate nocallbacks` 避免绘制内事件重入。周期显式舍入为0.033s，与R2022毫秒定时精度一致，消除周期舍入警告。
- 新增 `test_simulation_gui_playback_lifecycle`，覆盖快速暂停/恢复、旧回调隔离、复位、自动结束、停止、清图、启动即关闭、真实绘图XData事件内关闭及同Tag其他timer隔离；捕获并检查事件队列排空后的timercb输出，不仅依赖退出码。上一节记录的关闭缺口由本节修复验证追踪。
- 验证：生命周期压力测试通过；原有 `test_simulation_gui_windows` 连续3次运行并排空事件队列，均未出现timercb失效句柄报错；`test_simulation_gui_threat_tables` 的真实四模块、双表回放和独立评估窗口验证通过。第107节记录的回放退出报错已修复。

## 109. 2026-10-21 实时双图时间与显示帧同步

- 修复实时点迹已推进而两幅图标题停留首帧的问题：实时刷新分支原先只更新量测/融合点迹及标签，未更新时间标题，只有初始化、回放和最终帧会更新标题。
- 提取 `update_anim_frame_titles`，实时点迹和回放共用相同时间/帧号格式。标题按当前实际绘制的基础帧刷新，时刻沿用真值层 `frame_idx*dt`，显示两位小数以区分默认0.02s首帧；不将界面刷新次数误作仿真帧号。
- 只更新两个已有标题文本，不重绘全量真值轨迹、不调整用户视角/坐标范围、不新增定时器或历史副本；关闭实时显示时不虚推进标题。传感器、融合、识别和威胁算法保持不变。
- 验证：扩展后的 `test_simulation_gui_windows` 通过，20目标100帧真实场景/传感器运行中监听中间显示帧，核对双图标题、隐藏窗口更新、手动视角保持，以及结束/复位/拖动回放的时间一致性；`test_fusion_track_table`、`test_simulation_gui_threat_tables` 和 `test_simulation_gui_playback_lifecycle` 均通过，涵盖真实四模块50帧融合、双表、独立评估窗口与回放退出压力路径，未出现timercb句柄报错。修改文件MATLAB语法检查通过；未执行300s长时整机仿真。

## 110. 2026-10-28 平台分析结果按场景与运行时间自动归档

- GUI启动仿真时将场景下拉框的内部标识写入 `sim_config.scenario_name`，平台分析MAT结果和诊断日志据此命名；每次运行写入 `platform_fusion/results/runs/` 下的独立文件，文件名包含场景标识和毫秒级时间戳，存在重名时追加序号，不覆盖历史实验。
- 平台设置新增最近一次MAT结果与诊断日志路径。结果保存成功后更新最近结果指针，“打开最近结果”和“打开3D Figure”读取该文件；“选择历史结果”可浏览并打开任意已归档MAT文件；诊断日志开启时也按运行单独保存，并由“打开诊断日志”读取最近一份。
- GUI仿真在正式运行前记录墙钟计时起点，平台分析结果中保存起始时间、结果生成时间和耗时秒数；诊断日志同步打印耗时。耗时范围为开始运行至平台分析结构生成，不包括MAT/日志文件写入本身。独立调用平台融合时若没有GUI计时起点，则从分析会话初始化开始计时。
- 分析设置GUI明确标注MAT结果按运行独立另存。当前桌面MATLAB的 `saveResult` 与 `saveDiagnosticLog` 偏好均已启用；结果目录受Git忽略规则约束，不进入源码提交。
- 本次修改未运行MATLAB测试或完整仿真；四场景正式运行后需确认实际文件名和结果内容。

## 111. 2026-10-29 平台分析图窗按运行自动保存FIG

- MAT结果保存启用时，同步将平台关联分析GUI、雷达/TCAS 2×2图和平台级GUI同款3D图保存为MATLAB `.fig` 文件；各图与同次MAT/日志共用场景名、时间戳和运行编号，放在 `platform_fusion/results/runs/`。
- MAT结构记录各FIG文件路径，诊断日志列出已成功保存的图窗文件。经典Figure与uifigure均通过 `savefig` 保存；单个图窗保存失败仅发出警告，不阻断仿真结果及其它文件归档。
- 设置窗口将自动保存说明更新为MAT与可重开FIG。结果图仅在对应显示开关开启、且MAT结果保存开启时导出；用户桌面当前两个开关均已启用。
- 本次未运行完整仿真或MATLAB测试；下一次四场景运行需检查三类FIG文件均可打开及内容完整。

## 112. 2026-10-29 平台分析GUI增加分传感器关联正确率

- 平台关联分析GUI新增“各传感器关联正确率”页签，对RADAR、EOIR、ESM、IFF、TCAS、ADS-B分别绘制正确/(正确+错误)，并附正确、错误、漏关联计数表。漏关联不进入图表正确率分母，只作为单独计数展示。
- 分传感器判定沿用整体口径：先根据全体报告建立平台航迹ID到多数真值目标ID的离线映射，再逐报告判断映射是否与该传感器报告真值一致。策略过滤、真值未知和已分配但不能映射真值的报告不计入已分配报告可评分分母；没有可评分样本时显示无数据，不显示为0%。真值只用于仿真结束后的分析，不影响在线融合。
- 分析结构新增各传感器正确/错误/漏关联计数与两种正确率字段。旧MAT结果若内嵌分析结构缺少新字段，GUI会基于其逐帧诊断历史重新计算；若旧结果不含必要历史，则该页显示无可评分数据。
- 本次只完成代码与开发记录更新，未运行MATLAB测试或仿真；需在桌面MATLAB打开平台分析GUI，核对各传感器样本量、分母和柱状图显示。
