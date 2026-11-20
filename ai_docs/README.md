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
