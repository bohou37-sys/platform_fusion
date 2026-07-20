# 体系级融合算法性能埋点报告

> **状态**: ✅ 已完成  
> **日期**: 2026-07-16  
> **文件**: `fusion/run_system_fusion.m`  
> **修改行数**: 3处插入，共9行

---

## 1. 背景与目的

项目即将进入交付与验收阶段。项目甲方提出硬性工程指标：**必须量化评估"体系级航迹关联算法"在处理密集目标交叉时的实时性能（处理延迟）**。

为获得最纯粹、最能反映算法复杂度的"净耗时"，埋点需排除数据链报文解析、内存预分配以及后续 I/O 落盘操作，仅统计以下核心计算链路的毫秒级耗时：

```
构建 6D 代价矩阵 → 匈牙利全局分配 → M/N 滑窗状态机更新
```

---

## 2. 修改方案

### 2.1 计时器选型

使用 MATLAB 高精度计时器：
- **启动**: `algo_timer_start = tic;`
- **停止**: `algo_time_ms = toc(algo_timer_start) * 1000;`

### 2.2 插入位置（三处）

在 `consume_datalink_packet` 局部辅助函数中插入：

| 步骤 | 行号 (修改后) | 操作 | 说明 |
|---|---|---|---|
| **Step 1** | `:993` | 插入 `algo_timer_start = tic;` | STEP 1 解包完成后、STEP 2 代价矩阵构建前 |
| **Step 2** | `:1226` | 插入 `algo_time_ms = toc(algo_timer_start) * 1000;` | STEP 4D 微观埋点回填结束后、`eval_stat` 组装前 |
| **Step 3** | `:1234` | `eval_stat` 新增字段 `'algo_time_ms', algo_time_ms` | 将耗时写入离线评估结构体 |

### 2.3 计时范围示意

```
consume_datalink_packet()
│
├─ STEP 1: 数据包解包 (WGS84→ECEF + 速度转换)    ← 不计时
│
├─ ⏱ algo_timer_start = tic;                     ← ★ 秒表启动
│
├─ STEP 2: 构建 6D 关联代价矩阵 (n_gr × n_hist)
│   └─ 双重循环: 6维马氏距离 + 卡方门限
│
├─ STEP 3: 匈牙利全局最优分配 (matchpairs)
│
├─ STEP 4A: 结算命中 — 推true + 属性缝合
├─ STEP 4B: 结算未匹配地面航迹 — rejected 埋点
├─ STEP 4C: 全局罚机制 — 未匹配推false + 状态机降级
├─ STEP 4D: 微观埋点滑窗状态字符串回填
│
├─ ⏱ algo_time_ms = toc(algo_timer_start) * 1000; ← ★ 秒表停止
│
└─ 组装 eval_stat (含 algo_time_ms)              ← 不计时
```

---

## 3. 代码变更 (Diff)

### 3.1 Step 1: 启动秒表

```diff
+% =========================================================================
+% ★ 性能统计埋点：启动算法高精度秒表 (跳过数据解包开销)
+% =========================================================================
+algo_timer_start = tic;
+
 % =========================================================================
 % STEP 2: 构建 6D 关联代价矩阵 (n_gr × n_hist)
 % =========================================================================
 cost_matrix = inf(n_gr, n_hist);
```

### 3.2 Step 2: 停止秒表

```diff
     micro_events(m).window_str = win_str;
 end
 
+% =========================================================================
+% ★ 性能统计埋点：停止秒表并计算算法净耗时 (毫秒)
+% =========================================================================
+algo_time_ms = toc(algo_timer_start) * 1000;
+
 % --- 汇总本帧统计结果并返回 ---
```

### 3.3 Step 3: 写入评估结构体

```diff
 eval_stat = struct('time', current_time, ...
                    'expected', eval_expected, ...
                    'correct', eval_correct, ...
                    'rejected', eval_rejected, ...
-                   'false_alarm', eval_false);
+                   'false_alarm', eval_false, ...
+                   'algo_time_ms', algo_time_ms);
```

---

## 4. 合规性验证

| 检查项 | 状态 | 说明 |
|---|---|---|
| **计时器作用域** | ✅ | `tic` 在 `cost_matrix` 初始化之前；`toc` 在 `eval_stat` 赋值之前。精确覆盖 6D代价矩阵→匈牙利→M/N滑窗全链路 |
| **单位正确性** | ✅ | `toc() * 1000` 确保写入单位为毫秒 (ms) |
| **安全返回** | ✅ | 两处早期 `return`（空数据包 `:911-914` / 无历史快照 `:919-924`）均返回 `eval_stat = []`，`algo_timer_start` 不会被引用，不触发未定义变量错误 |
| **函数签名不变** | ✅ | 输入输出参数列表未修改，调用方 (`run_system_fusion` 主函数 `:242-245`) 无需改动 |
| **向后兼容** | ✅ | `eval_stat` 新增字段为追加，不影响现有 `t2tf_eval_metrics` 的累积逻辑 (`:248-261`) |

---

## 5. 数据输出

耗时数据随 `eval_stat` 静默保存至 `results/t2tf_metrics_log.mat`，每条记录新增字段：

| 字段 | 类型 | 单位 | 说明 |
|---|---|---|---|
| `algo_time_ms` | double | ms | 单帧算法净耗时（不含数据解包与I/O） |

可通过以下命令离线分析：

```matlab
load('results/t2tf_metrics_log.mat', 't2tf_eval_metrics');
algo_times = [t2tf_eval_metrics.algo_time_ms];
fprintf('平均: %.2f ms, 最大: %.2f ms, 最小: %.2f ms\n', ...
    mean(algo_times), max(algo_times), min(algo_times));
```

---

## 6. 影响范围

- **修改文件**: `fusion/run_system_fusion.m` (1个文件)
- **新增代码行数**: 9行（含注释）
- **修改代码行数**: 1行（`eval_stat` 组装追加字段）
- **删除代码行数**: 0行
- **接口变更**: 无
