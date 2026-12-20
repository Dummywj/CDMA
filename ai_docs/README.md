# AI 工作文档索引

本目录存放 Claude、Codex 等 AI 生成的工作文档：详细设计、实验报告、任务说明书和交接记录。给人阅读的精简版在 [`docs/`](../docs/README.md)。

## 详细设计与实验报告（`design/`）

| 文档 | 内容 | 来源 |
| --- | --- | --- |
| [baseline-plan.md](design/baseline-plan.md) | 浮点单径基线的范围、理想同步假设、Simulink 实现与运行方法 | Codex |
| [baseline-param.md](design/baseline-param.md) | 业务/同步/导频序列、Walsh、卷积码、功率分配、短 PN 的参数与复现样例 | Codex |
| [baseline-results.md](design/baseline-results.md) | 单径基线 41 点 BER 全表与验证项 | Codex |
| [syncrake-plan.md](design/syncrake-plan.md) | 同步与两径 Rake 的分阶段实现计划与验收标准 | Codex |
| [syncrake-results.md](design/syncrake-results.md) | 两径 Rake 第一版 BER 全表、锁定率与验证项 | Codex |
| [syncrake-fix.md](design/syncrake-fix.md) | 两径 Rake BER 异常的定位（噪声种子、Searcher 窗口与门限）和修正结果 | Codex |
| [syncrake-shaping.md](design/syncrake-shaping.md) | 4 倍过采样 IS-95 成形模式的参数、A/B/C/D/D-int 对照、相关峰偏移复核 | Codex |
| [searcher-hw.md](design/searcher-hw.md) | 导频分段能量 Searcher 的算法、100 组参数实验、位增长、BER 与差距归因 | Codex |
| [fixed-lib.md](design/fixed-lib.md) | `matlab/fixed/` 定点运算库接口、舍入/溢出语义与精确性边界 | Codex |
| [fixed-viterbi.md](design/fixed-viterbi.md) | 自写 Viterbi 的极性、回溯、平局规则、定点度量与位宽扫描 | Codex |
| [fixed-integration.md](design/fixed-integration.md) | 定点库接入成形链路（步骤 0~3）：黄金数据、节点开关、AGC、一致性与范围统计 | Codex |
| [fixed-perf.md](design/fixed-perf.md) | 整数节点、格式/范围精确性证明、strict 与新旧逐节点一致性及性能验收 | Codex |
| [fixed-parallel.md](design/fixed-parallel.md) | 多进程并行扫描 `fixed_sweep`：分片与种子、续跑、206 批一致性、进程数测速与诊断 | Codex |
| [quantization-selection.md](design/quantization-selection.md) | 噪声预算下的逐模块位宽筛选、FIR 频响、定点译码接入与配对 BER 验证 | Codex |
| [refactor-plan.md](design/refactor-plan.md) | 阶段 7 审核发现与重构计划（闭环 AGC、流式接收、硬件友好 FIR、RTL 标定开销函数、整数位搜索） | Claude |
| [r1-streaming-float.md](design/r1-streaming-float.md) | R1 流式浮点 AGC、Searcher、导频估计、Eb 标定与 C/D BER 参考 | Codex |
| [link-realism.md](design/link-realism.md) | L1–L2 连续流式浮点链路设计、冒烟证据、导频/重搜调优（默认 `ma_sym L=127`）、AWGN/瑞利 BER&FER 曲线、MRC/Searcher 消融与 AGC 鲁棒性报告 | Gemini |
| [link-power.md](design/link-power.md) | P1–P4 IS-98 相对功率比、准静态两径瑞利模式、分层抽样校验、`ma_sym L=127` 曲线、速率适配、消融、P3 Finger 偏移诊断及 P4 8 bit 尾比特重跑报告 | Gemini |
| [link-fx.md](design/link-fx.md) | 阶段 9 流式链路定点模型（F0–F2）：节点清单、硬件化改写、F1 宽位 s(38,22) 基线验证、Viterbi 回溯深度扫描与范围统计 | Gemini |
| [link-rtl.md](design/link-rtl.md) | 接收机 RTL 架构规划、逐节点位宽表、逐比特对齐验证与 sky130 面积开销函数标定（H0–H2） | Gemini |
| [link-rtl-frontend.md](design/link-rtl-frontend.md) | 接收机前端 RTL 接口、时序、逐位验证与 sky130 面积 | Codex |
| [link-rtl-rake.md](design/link-rtl-rake.md) | 双径 RAKE RTL 接口、时序、MATLAB 逐位验证与 sky130 面积 | Codex |
| [link-rtl-searcher.md](design/link-rtl-searcher.md) | Searcher 与两指分配接口、MATLAB 逐位验证与 sky130 面积 | Codex |
| [link-rtl-viterbi.md](design/link-rtl-viterbi.md) | 串行 Viterbi RTL 接口、时序、MATLAB 逐位验证与 sky130 面积 | Codex |
| [link-rtl-top.md](design/link-rtl-top.md) | 接收机顶层接口、全链路逐位回归、覆盖统计与 sky130 面积分解 | Codex |
| [link-noise.md](design/link-noise.md) | 接收机位宽表量化噪声与损失函数建模（理论增益、饱和模型、非线性项）与三场景实测验证（N0–N3） | Gemini、Codex |
| [link-verify.md](design/link-verify.md) | 候选接收机位宽表配对 BER、逐位 RTL、sky130 综合和最终表复测 | Codex |
| [link-sram-eval.md](design/link-sram-eval.md) | sky130 SRAM、SRAM22、DFFRAM 与 DFF 存储面积及端口访问评估 | Codex |
| [link-sram-rtl.md](design/link-sram-rtl.md) | SRAM22 宏接口时序筛选与接收机 RTL 集成验证 | Codex |
| [link-sram-2macro.md](design/link-sram-2macro.md) | 基于 `bisect_extreme` 的 2 宏 SRAM22 深度合宏（5 宏 582k → 2 宏 322k，整机 678.8k µm²）与全套逐比特回归验证 | Gemini |
| [link-rx-sta.md](design/link-rx-sta.md) | `final_rx` 双 SRAM22 接收机 78.6432 MHz 映射后 TT/SS/FF 整机 STA、覆盖与电气核查、关键路径和修复依据 | Codex |
| [link-rx-timing.md](design/link-rx-timing.md) | 双 SRAM22 接收机 78.6432 MHz 时序修复、双负载三角 STA、逐比特回归与 OpenROAD 布局估计 | Codex |
| [rx-area-limit-survey.md](design/rx-area-limit-survey.md) | 接收机面积下限与“全部 ≤ 8 bit”说法的文献调研和估算；开头的审核更正优先于正文 | Claude Sonnet，Claude 审核 |
| [link-search-bisect.md](design/link-search-bisect.md) | 接收机位宽二分搜索、预算曲线及六张候选表的面积和损失 | Codex |
| [link-search-bisect-extreme.md](design/link-search-bisect-extreme.md) | 基于阶段 12 二分表的 8 小时逐比特极限压缩（`bisect_extreme`，1.321M 模型 / 955k SRAM22，最终选定表） | Codex |
| [link-8bit.md](design/link-8bit.md) | 接收机有符号 8 bit 实验，含单节点配对 BER、结构补救、候选验收、SRAM22 综合、RTL 冒烟及中间位宽清单 | Codex |
| [link-rx8-rtl.md](design/link-rx8-rtl.md) | 可配置的 8 位接收机与低速率修复，模型对照、双构建逐比特回归、三角时序、等价、面积和试验布局 | Codex |
| [link-low-rate.md](design/link-low-rate.md) | 4800 / 2400 bit/s 定点损失、配对替换、低速率修复、独立验收与 RTL 实现说明 | Codex |
| [link-search-enum.md](design/link-search-enum.md) | 接收机位宽枚举、面积下界、三个 AWGN 预算与候选表分解 | Codex |
| [link-search-greedy.md](design/link-search-greedy.md) | 接收机边际贪心位宽搜索、单步与双步改进、六张候选表和三档 AWGN 预算结果 | Codex |
| [link-search-heuristic.md](design/link-search-heuristic.md) | 工程启发式位宽推导 R1/R2（`nosat` / `best` / `aggressive`）与配对 BER / RTL 验证 | Codex |
| [link-search-heuristic-extreme.md](design/link-search-heuristic-extreme.md) | 工程启发式 8 小时逐比特极限压缩（`heuristic_extreme`，1.581M 模型 / 994k SRAM22） | Codex |
| [link-search-agent-comparison.md](design/link-search-agent-comparison.md) | 多 Agent（Codex / Claude）与多方法位宽搜索的统一口径面积与 BER 对比总结 | Gemini |
| [cherry-tools.md](design/cherry-tools.md) | cherry 用户目录 EDA/Python 工具、sky130 库与双机验收 | Codex |

## Codex 任务说明书（`specs/`）

- [spec-quantization.md](specs/spec-quantization.md)：逐模块噪声预算、位宽筛选与累计验收；来源：用户授权，Codex 编写。

Claude 派给 Codex worker 的任务说明，记录当时的需求、约束和验收标准。

| 文档 | 任务 |
| --- | --- |
| [spec-shaping.md](specs/spec-shaping.md) | 成形模式总任务（后拆为 s1/s2） |
| [spec-s1.md](specs/spec-s1.md) | 成形模式第一阶段：模型与验证 |
| [spec-s2.md](specs/spec-s2.md) | 成形模式第二阶段：BER 扫描与对比 |
| [spec-quant.md](specs/spec-quant.md) | 定点教程初稿任务（已中止，教程改由 Claude 编写） |
| [spec-fxlib.md](specs/spec-fxlib.md) | 定点运算库与单元测试 |
| [spec-hwsearch.md](specs/spec-hwsearch.md) | 硬件友好 Searcher 浮点参考 |
| [spec-viterbi.md](specs/spec-viterbi.md) | 自写浮点/定点 Viterbi |
| [spec-fx03.md](specs/spec-fx03.md) | 定点集成步骤 0~3 |
| [spec-fxperf.md](specs/spec-fxperf.md) | 定点库性能优化第 1 步：整数表示与静态精确性检查 |
| [spec-fxpar.md](specs/spec-fxpar.md) | 定点库性能优化第 2 步：多进程并行扫描（不含缓存与 MEX） |
| [spec-link-realism.md](specs/spec-link-realism.md) | 删除 R2；连续发射、时变两径瑞利、持续跟踪接收机的流式浮点链路 |
| [spec-link-power.md](specs/spec-link-power.md) | IS-98 相对功率比、准静态两径瑞利（取代按车速的时变衰落）、统计方法与导频滤波、曲线重跑与手指统计 |
| [spec-link-fx.md](specs/spec-link-fx.md) | 阶段 9 流式链路的定点模型：F0 计划、F1 宽位定点基线 s(38,22) 与硬件化改写、F2 量化已取消；含同步信道预留接口 |
| [spec-link-rtl.md](specs/spec-link-rtl.md) | 接收机 RTL（逐比特对齐宽位定点模型）、逐节点位宽参数化、sky130 面积开销函数标定（H0–H2） |
| [spec-link-noise.md](specs/spec-link-noise.md) | 接收机位宽表的量化噪声 / 损失函数：理论模型（Δ²/12 + 传播增益 + 饱和概率）与逐节点实测验证（N0–N3，含成对耦合测试） |
| [spec-link-search.md](specs/spec-link-search.md) | 位宽搜索：枚举 / 二分 / 贪心三个隔离 worker（面积最小，AWGN ≤ 0.28 dB、QS < 0.4 dB），之后 BER、RTL 与综合验收 |
| [spec-link-timing.md](specs/spec-link-timing.md) | 接收机 78.6432 MHz 时序修复：时序驱动映射、RTL 流水、三角 STA 与逐比特回归 |
| [spec-link-8bit.md](specs/spec-link-8bit.md) | 全部节点压到 8 bit 的可行性实验：单节点、联合、结构补救、正式验收与综合；含深度 40 的后续验收 |
| [spec-link-lowrate.md](specs/spec-link-lowrate.md) | 4800 / 2400 bit/s 的定点损失：实测、原因定位、按速率缩放的修复与验收 |
| [spec-link-rx8-rtl.md](specs/spec-link-rx8-rtl.md) | `area40` 结构改动与低速率修复的正式 RTL：可配置、逐比特回归、三角时序、等价验证与试验布局 |

## 随代码生成的报告（`reports/`）

Codex worker 在 `results/` 下生成的报告。根目录 `results/` 不进 git，所以复制到这里保存；报告中指向 CSV、MAT 等原始数据的链接仍指向本机 `results/`。

| 文档 | 原位置 | 内容 |
| --- | --- | --- |
| [migration-handoff.md](reports/migration-handoff.md) | `results/migration/HANDOFF.md` | 2026-11-03 从远端 Codex 会话迁移时的交接记录 |
| [shaping-stage1.md](reports/shaping-stage1.md) | `results/syncrake/shaping-stage1/report.md` | 成形模式第一阶段 worker 交接报告 |
| [shaping-stage2.md](reports/shaping-stage2.md) | `results/syncrake-shaping/report.md` | 成形 BER 扫描第二阶段 worker 交接报告 |
| [shaping-review-timing.md](reports/shaping-review-timing.md) | `results/syncrake-shaping/review-timing/report.md` | C 组弱径相关峰偏移的审阅复核报告 |
| [searcher-hw-worker.md](reports/searcher-hw-worker.md) | `results/searcher-hw/worker-report.md` | 硬件 Searcher worker 报告（内容已并入 design/searcher-hw.md） |
| [searcher-hw-summary.md](reports/searcher-hw-summary.md) | `results/searcher-hw/summary.md` | 硬件 Searcher 由 CSV 自动生成的统计表 |
| [fixed-summary.md](reports/fixed-summary.md) | `results/fixed/summary.md` | 定点步骤 0~3 由 CSV 自动生成的验收统计 |
| [量化选型证据](reports/quantization/README.md) | `results/fixed/quantization/` | 单模块预算、软值范围比较、FIR 频谱、边界与累计 BER 验证的精简表；来源：Codex |
| [rtl-resources.md](reports/rtl-resources.md) | `hardware/results/` | RTL 综合、FPGA 资源估算和 EDA 工具基线；来源：Codex |
| [rtl-implementation.md](reports/rtl-implementation.md) | `hardware/rtl/`、`hardware/tb/` | 阶段 1 参数化定点 RTL、逐比特 golden 测试与覆盖边界；来源：Codex |
