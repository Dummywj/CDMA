# 量化选型证据

来源：Codex，2026-11-10 逐模块量化实验，MATLAB R2025b。原始分批数据和 MATLAB 日志在 `results/fixed/quantization/`；该目录不进 git，这里保存用于支撑结论的汇总表。

| 文件 | 内容与口径 |
| --- | --- |
| [stage-budgets.csv](stage-budgets.csv) | 七模块隔离量化；C/D 各三个点、每点 200 批；损失为 BER=1e-3 的对数插值点估计 |
| [soft-range-summary.csv](soft-range-summary.csv) | 同一浮点观测上比较六组可靠度位数、缩放和前置软值精度，最终选择 q=8、scale=32、F=8 |
| [fir-coefficient-mask.csv](fir-coefficient-mask.csv) | FIR 系数小数位 6～16 的密集频率网格检查；10 位小数首次通过既定模板 |
| [extremes.csv](extremes.csv) | 选定方案在 C/D、无噪声及 −4/0/2/6 dB、各三批的边界检查 |
| [acceptance-ber.csv](acceptance-ber.csv) | 最终 C/D 各五点、每点 1000 批的配对误码、锁定、路径判决差异及前端饱和统计 |
| [acceptance-thresholds.csv](acceptance-thresholds.csv) | BER=1e-3 交点与 3000 次批级配对 bootstrap 区间 |
| [acceptance-overflow.csv](acceptance-overflow.csv) | 所有节点的溢出次数、总样本数和比率，包含独立记录的 Viterbi 可靠度削峰 |
| [selected-formats.csv](selected-formats.csv) | 54 个节点/寄存器的 W、F、有符号、舍入和饱和规则；Node 使用配置字段的下划线命名 |
| [chosen-soft.json](chosen-soft.json) | 冻结软判决参数 q=8、scale=32、F=8，与最终工厂预设一致 |

累计验证共 10000 个配对批次，每个模型 768 万业务位；网格为 1.5:0.25:2.5 dB。C/D 损失分别为 0.02148255 / 0.00001943 dB，各自 95% 区间为 [−0.03469004, 0.08924053] / [−0.04981489, 0.04768515] dB，两组各 3000 次均得到交点。浮点误码和锁定标志逐批与历史归档一致。

内部算术溢出为零。ADC I/Q 共 8075 次饱和，分母为 7866220000 个分量样本；Viterbi 可靠度共削峰 70209 / 15360000，约 0.4571%。`acceptance-ber.csv` 中 Clips 只记录前端 ADC/soft.out；Viterbi 输入削峰须查完整溢出表，不能混用分母。

实验方法及被否决候选见[选型报告](../../design/quantization-selection.md)，面向用户的精简结论见[阶段 6](../../../docs/results/06-quantization.md)。完整 −4～6 dB、41 点曲线与 RTL 交叉验证尚未完成。

## 回归检查

| 检查 | 结果 |
| --- | --- |
| `verify_fx_lib` / `verify_fx_integer` | 480 万整数参考运算 / 996 组新旧配置通过 |
| `verify_quantization` | 六组长数组 FIR 快速与逐抽头输出/溢出表一致；舍入不兼容回退、相消前缀及真实 sat/wrap 溢出检查通过 |
| `verify_selected_quantization` | 30 批边界检查通过；无噪声全部业务位正确；完整一批与 strict 的节点及溢出表一致 |
| `verify_quantization_float_preset` | 两批 selected+float 与普通浮点入口逐位及溢出表一致 |
| 最终预设与静态检查 | 嵌套变量重命名前后预设完全一致；21 个新改 MATLAB 函数 Code Analyzer 消息为零；三个 Python 文件语法及 git 空白检查通过 |
