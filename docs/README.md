# 项目文档索引

本目录只放给人阅读的文档。AI 生成的详细报告、任务说明书和交接记录在 [`ai_docs/`](../ai_docs/README.md)。

## 进度

- [项目进度总览](progress.md)：项目要求的完成情况、各阶段关键结果、当前待办和已知问题。

## 阶段结果

- [01 浮点单径基线](results/01-baseline.md)：单径 AWGN、理想同步，BER=1e-3 需 3.11 dB。
- [02 同步与两径 Rake](results/02-syncrake.md)：Searcher、导频估计、MRC，2.14 dB；第一版异常的定位与修正。
- [03 过采样与成形滤波](results/03-shaping.md)：4 倍过采样 + IS-95 FIR 的原因与效果，整 chip / 半 chip 两径对照，相关峰偏移现象。
- [04 硬件友好 Searcher](results/04-searcher-hw.md)：导频分段能量搜索，无开方无除法，C-hw 1.92 dB、D-hw 2.20 dB。
- [05 定点化基础与提速](results/05-fixed.md)：运算库、定点 Viterbi、宽位宽集成与范围统计、运算库提速 5.3 倍、4 进程并行扫描。
- [06 定点量化方案](results/06-quantization.md)：各阶段量化方法与单独损失（均 <0.04 dB），全链路累计损失 C/D 约 0.021 / 0.000 dB，定点与浮点 BER 曲线。
- [07 按硬件开销优化位宽](results/07-quant-opt.md)：定点 RTL 基线逐比特验收；三种独立搜索得到同一最优格式 `[2,2,1,2,3,3,4]`，模型开销 −6.02%、sky130 面积 −28.63%、Vivado DSP 换 LUT；按实际 Tx 能量修正后 BER 损失 C/D −0.059 / 0.157 dB，通过 0.40 dB 验收。

- [08 贴近真实系统的流式链路](results/08-link-realism.md)：连续发射、持续跟踪的接收机，单径 AWGN 与时变两径瑞利；AWGN 3.30 dB，瑞利跟踪损失 0.35～0.94 dB；MRC 归一化、Searcher 重搜、AGC 冻结的对照实验。车速相关结果已被阶段 9 取代，作为历史保留。
- [09 真实功率比、准静态瑞利与尾比特](results/09-link-power.md)：IS-98 功率比、准静态两径瑞利（分层抽样）、每帧 8 尾零、2.4/4.8 kbit/s 速率适配；AWGN 9600 bit/s 2.51 dB、准静态瑞利约 15.2 dB，跟踪损失 0～0.08 dB；帧尾误码集中现象与弱径 ¼ chip 偏移的解释。
- [10 流式链路的宽位定点模型](results/10-link-fx.md)：模拟/数字边界与 9 个模块开关、8 项硬件化改写、同步信道 4 个预留接口；宽位定点与浮点交点差 ≤ 0.005 dB、0 溢出；Viterbi 回溯深度建议（整帧 6 KB，或深度 96 / 3 KB）。不做位宽压缩。
- [11 接收机 RTL、开销函数与量化噪声函数](results/11-link-rtl-cost-noise.md)：接收机 RTL 架构与逐比特回归（63 组用例 0 差异）；按 10 类器件拆分的 sky130 面积开销函数（留出逻辑误差 ≤ 4.98%）；量化噪声函数的模型、配对耦合实验（误差 ≤ 0.032 dB）与未通过的多节点验收（AWGN 最大低估 0.118 dB）。
- [12 接收机位宽搜索与验证](results/12-link-width-search.md)：枚举 / 二分 / 贪心三种搜索，两轮余量（QS 预测 ≤ 0.15 dB）；最终表面积 −76%（1,542,967 μm²），BER 损失 AWGN 0.22、QS 0.31 / 0.26 dB，RTL 逐比特一致；完整逐节点位宽表与模块面积。
- [13 存储阵列改用 SRAM 宏](results/13-link-sram.md)：`surv_ram`、导频、Viterbi 工作存储、解交织、业务符号环改用 5 个 SRAM22 宏，Searcher 等保留 DFF；Yosys 面积 1,650,782 → 1,007,438 μm²（−39%），RTL 逐比特一致，78.6 MHz 下 TT/SS/FF 宏接口时序通过（未含后端）。
- [14 接收机时序修复](results/14-link-timing.md)：时序驱动映射、缓冲树和 RTL 流水；78.6432 MHz 下 TT/SS/FF 综合后时序全部通过，逐比特一致，综合面积 0.679 → 0.699 mm²；SS 角试验布局后 0.733 mm²。
- [15 全 8 bit 位宽实验](results/15-link-8bit.md)：累加值全部 ≤ 8 bit 可行，但要改 AGC、Searcher 和 Finger 的累加结构；候选表 `area40` 损失 0.252 / 0.376 / 0.339 dB，综合面积 0.699 → 0.647 mm²（−7.4%）；未做时序和布局，现有设计不变。
- [16 低速率的定点损失与修复](results/16-link-low-rate.md)：补测 4800 / 2400 bit/s，现有设计 AWGN 损失 0.44 / 0.61 dB，超过 0.40 dB；原因是重复合并后软值截顶和回溯太浅；软值乘 5/8、回溯加到 45 级后全部达标。
- [17 8 bit 接收机与低速率修复的正式 RTL](results/17-link-rx8-rtl.md)：三档速率损失都 < 0.40 dB；综合面积 0.699 → 0.648 mm²，试验布局 0.733 → 0.678 mm²；78.6432 MHz 三角时序通过，逐比特一致；未做时钟树和布线。

## 阶段 7 重构（已改方向）

- [阶段 7 重构：流式架构与位宽优化](fix/07-quant-opt.md)：旧阶段 7 的审核问题和 R1～R6 计划。R1 已完成；R2 已删除，方向改为先做阶段 8 的贴近真实系统链路。

## 教程

- [CDMA 无线数据传输项目的时代背景](tutorial/background.md)：蜂窝通信的容量压力、模拟与数字通信和多址方式的区别。
- [CDMA 无线数据传输项目的实现路线](tutorial/route.md)：从规范冻结、浮点链路到定点、RTL 和硬件验证的基本步骤。
- [CDMA 链路定点化入门](tutorial/quant.md)：定点化的意义与 Q 格式、链路中哪些模块要定点化、逐层调试与验收方法。
- [流式 CDMA 链路入门](tutorial/stream-link.md)：从零讲流式实现：三路信道连续发射（IS-98 功率比、加尾零、速率适配）、准静态两径瑞利信道，接收端 AGC、后台 Searcher、导频滤波、MRC、解交织译码的节拍与状态。
- [AGC 入门](tutorial/agc.md)：为什么需要 AGC、模拟 VGA → ADC → 数字功率检测的闭环做法、ADC 加载与削峰的折中、CDMA 下 AGC 控制的是总功率。
- [瑞利衰落信道入门](tutorial/Rayleigh.md)：AWGN、多径与瑞利衰落的关系，多普勒扩展与深衰落，Rake 与交织的分集作用，接收机为什么要持续跟踪。

## 设计决策

- [帧长度选择](decisions/01-frame-length.md)：三个帧的长度信息。
- [基线载荷定义](decisions/02-baseline-payload.md)：业务帧固定为 192 个业务位，无 CRC、无尾零。
- [定点化范围与验收口径](decisions/03-fixed-point-scope.md)：只做 MATLAB 与 RTL 仿真，以成形模式为基线，相对浮点损失 < 0.4 dB，硬件 Searcher 与自写 Viterbi。
- [前向链路各信道的功率比](decisions/04-channel-power.md)：导频 : 同步 : 业务按 IS-98 相对比例（+8.6 : −0.4 : 0 dB），单用户。
- [瑞利信道的时变模型：准静态](decisions/05-quasi-static-channel.md)：用户不移动，两径增益每次通话随机抽取、通话内不变，不再按车速仿真。
- [业务帧加卷积码尾比特](decisions/06-tail-bits.md)：新链路每帧加 8 个尾零并按归零状态译码，业务位 184 / 88 / 40（9600 / 4800 / 2400 bit/s），不加 CRC。
- [接收机 RTL 与位宽压缩的范围](decisions/07-rtl-quant-scope.md)：只做接收机 RTL，开销按 sky130 面积标定，AWGN 与两种准静态瑞利损失均 < 0.4 dB，ADC 与系数位宽也参与搜索。

## 图示（`pic/`）

自绘图以 SVG 为源文件，用 `scripts/svg2png.sh` 渲染成同名 PNG；MATLAB 输出图直接用 PNG。文档中只引用 PNG。

| 图 | 用在 |
| --- | --- |
| `project.png` 训练项目要求 | progress |
| `baseline-ber.png` 单径基线 BER（MATLAB 输出） | 01-baseline |
| `syncrake-theory.png` 两径 Rake BER 与理论参照（MATLAB 输出） | 02-syncrake |
| `cdma-link` CDMA 链路图 | progress |
| `cdma-link-filter` 加入过采样与成形的链路图 | 03-shaping、06-quantization、quant |
| `shaping-time` / `shaping-freq` / `shaping-pulse` 成形滤波时域、频域、脉冲（由 `make_shaping_svg.py` 生成） | 03-shaping |
| `syncrake-shaping-ber.png` 五组 BER 对照（MATLAB 输出） | 03-shaping |
| `syncrake-peak-bias.png` 两径相关峰偏移（MATLAB 输出） | 03-shaping |
| `searcher-hw-ber` 硬件 Searcher BER 对照 | 04-searcher-hw |
| `fixed-quantization-ber-overview.png` 定点验收点叠加浮点完整 BER 曲线（MATLAB 输出） | 06-quantization |
| `fixed-quantization-ber.png` 选定格式与浮点的局部 BER 对照（MATLAB 输出） | 06-quantization |
| `quant-opt-flow` 位宽自动优化流程 | 07-quant-opt |
| `fix-stages` 重构六个阶段与状态 | fix/07-quant-opt |
| `fix-prefix-timeline` 流式接收的前导与业务批次时间线（旧 R1 结构） | fix/07-quant-opt |
| `stream-link-arch` 流式 CDMA 前向链路：发射机、信道与接收机 | stream-link |
| `agc-loop` AGC 闭环：模拟前端与数字检测控制 | agc |
| `agc-adc-loading.png` 5 位 ADC 加高斯输入的 SQNR 与回退量（MATLAB 输出） | agc |
| `rayleigh-multipath` 可分辨径与散射簇、r(t) 模型 | Rayleigh |
| `rayleigh-envelope.png` 800 MHz 瑞利衰落功率随时间变化（Python 输出） | Rayleigh |
| `rayleigh-ber.png` BPSK 在 AWGN、瑞利与两径 MRC 下的理论 BER（Python 输出） | Rayleigh |
| `link-pilot-filter.png` 导频滤波长度与跟踪损失（MATLAB 输出） | 08-link-realism |
| `link-awgn-ber.png` 新链路单径 AWGN 的 BER/FER（MATLAB 输出） | 08-link-realism |
| `link-rayleigh-ber.png` 新链路两径瑞利的 BER（MATLAB 输出） | 08-link-realism |
| `link-power-awgn-ber.png` 加尾零后单径 AWGN 三速率 BER 与 FER（MATLAB 输出） | 09-link-power |
| `link-power-qs-ber.png` 加尾零后准静态两径瑞利的 BER（MATLAB 输出） | 09-link-power |
| `link-power-tail-profile.png` AWGN 3 dB 下逐比特位置误码率，有无尾零对照（MATLAB 输出） | 09-link-power |
| `link-fx-boundary` 宽位定点链路的模拟/数字边界与 9 个模块开关 | 10-link-fx |
| `link-rtl-cost-noise` 位宽表、开销函数、噪声函数与位宽搜索的关系 | 11-link-rtl-cost-noise |
| `link-noise-additivity.png` 12 张多节点表三场景预测与实测损失（Python 输出） | 11-link-rtl-cost-noise |
| `link-noise-pairs.png` 11 组节点配对的模型误差与非加性（Python 输出） | 11-link-rtl-cost-noise |
| `link-noise-viterbi.png` Viterbi 输入量化与回溯深度损失（Python 输出） | 11-link-rtl-cost-noise |
| `link-final-widths` 最终位宽表：接收机信号流、关键位宽与模块面积 | 12-link-width-search |
| `link-search-ber` 第二轮三张表的模型预测与 BER 实测损失 | 12-link-width-search |
| `link-sram-area` 接收机面积构成：全 DFF 与两步换宏 | 13-link-sram |

## 参考材料

- [材料索引](../material/README.md)：按文档整理的 Markdown、原件和图片。
