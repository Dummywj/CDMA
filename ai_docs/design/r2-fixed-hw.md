# R2 硬件友好流式定点模型

## 结论

R2 已加入独立的 `fixed_streaming_batch` 生产入口。发送端把复 PN 的 `1/sqrt(2)` 和 R1 的 `txScale` 合并到 11 位成形 FIR 系数，PN 芯片路径只保留两个符号位。FIR 的乘积和完整累加器保持整数全精度，输出边界只执行一次舍入和饱和，因此直接型与零插值多相实现具有相同的算术定义。

接收端的模拟 VGA 在 5-bit ADC 之前施加。数字 AGC 只读取 ADC 整数码字的块内平方和，使用整数比较和半 dB 增益命令。基线 ADC 为有符号 `s(5,2)`，目标功率为 16 code²，R1 的前缀末端冻结增益。单批压力测试的 ADC 分量饱和率约 0.57%，其余节点没有饱和记录。

固定链路在 C、2 dB 的 10 批测试中为 4/7680 误码，在 C、2.5 dB 为 1/7680。D、2 dB 为 20/7680，D、2.5 dB 和 3 dB 的三批测试均为零误码。完整的 1000 批/点配对运行入口已提供，但本次 worker 运行只完成了上述短批次和严格整数检查，不能把短批次结果当作完整 BER 交点或损失验收。

## 生产入口和接口

| 文件 | 用途 |
| --- | --- |
| `matlab/fixed/fixed_hw_config.m` | 基线 I/F 格式、11 位系数、AGC 控制和内部宽度公式 |
| `matlab/fixed/fixed_streaming_batch.m` | R1 前缀、Tx、VGA/ADC、MF、Searcher、导频、Rake、解交织和 Viterbi |
| `matlab/fixed/fixed_hw_fir.m` | 常系数全精度 FIR，单次输出舍入/饱和 |
| `matlab/fixed/fixed_streaming_agc.m` | VGA 前置、5-bit ADC 和 ADC-code 检测器 |
| `matlab/fixed/fixed_hw_rake.m` | PN/Walsh 解扩、MRC 和一次性信道能量倒数乘法 |
| `matlab/fixed/run_fixed_streaming_acceptance.m` | 与 R1 MAT 归档配对，1000 批/点和 3000 次批级 bootstrap |
| `matlab/fixed/collect_fixed_streaming_ranges.m` | R5 的 max-abs、直方图和候选整数位尾部概率 |
| `matlab/fixed/verify_fixed_streaming_integer.m` | `fx_strict` 模式和每个接口网格检查 |
| `matlab/fixed/export_fixed_streaming_golden.m` | R3 分阶段 MAT/CSV golden-vector 导出 |

`fixed_streaming_batch` 的输出字段覆盖 Tx chips、Tx FIR、VGA command、ADC codes、MF、Searcher metric/decision、`h`、Rake soft、deinterleaved soft 和 decoded bits。交通批次的 PN 在前缀后按 R1 定义重新从 chip 0 开始，Searcher 的 PN 参考则带前缀相位偏移。

## 基线格式

整数位 `I` 包含符号位，定点总宽度为 `W=I+F`。基线格式如下。

| 组 | I | F | W | 说明 |
| --- | ---: | ---: | ---: | --- |
| `txSum` | 3 | 10 | 13 | 通道三路和 |
| `txFirOut` | 3 | 10 | 13 | Tx 成形输出 |
| `adcCode` | 3 | 2 | 5 | 固定 ADC |
| `mfOut` | 9 | 10 | 19 | 匹配 FIR 输出 |
| `searchAcc` | 14 | 10 | 24 | Searcher 相干累加 |
| `searchEnergy` | 29 | 8 | 37 | 平方和与门限 |
| `pilotH` | 3 | 10 | 13 | 一次性导频估计 |
| `rakeCombine` | 9 | 8 | 17 | MRC 合并 |
| `soft` | 8 | 8 | 16 | Viterbi 输入软值 |
| `vitReliability` | 8 | 0 | 8 | 无符号可靠度 |
| `vitPathMetric` | 14 | 0 | 14 | 归一化路径度量 |

内部宽度按下式推导，`ceil(log2(N))` 是 N 项累加的最坏增长。

| 内部量 | I | F | W |
| --- | --- | --- | --- |
| FIR product | `I_x + I_c` | `F_x + F_c` | `W_x + W_c` |
| FIR accumulator | `I_product + ceil(log2(N_tap))` | `F_product` | `W_product + ceil(log2(N_tap))` |
| Searcher coherent | `I_mf + ceil(log2(M))` | `F_mf + F_pn` | `W_mf + ceil(log2(M))` |
| Pilot accumulator | `I_mf + ceil(log2(65536))` | `F_mf + F_pn` | `W_mf + ceil(log2(65536))` |
| Walsh accumulator | `I_mf + 6` | `F_mf` | `W_mf + 6` |

Tx 成形系数为

`c_tx = round_to_s(11,10)((txScale/sqrt(2)) * h_shape)`，

其中 `txScale=1/sqrt(1+0.5^2+0.25^2)=0.8728715609`。匹配 FIR 系数为 `round_to_s(11,10)(h_shape)`。系数宽度固定为 11 位，不作为 R5 搜索变量。

## AGC、Rake 和定点语义

每个 AGC 块先以当前整数命令驱动模拟 VGA，再对 I/Q 各自量化到 `s(5,2)`。检测量为 `sum(I_code^2+Q_code^2)/N`，阈值为 `target*10^(±step/10)`，命令是整数半 dB 步数。实现中没有逐样本除法或平方根。Rake 的 `1/sum(|h|^2)` 在一次 pilot block 结束时计算为常量定点乘数，交通样本只经过乘法和累加。

`fixed_hw_fir` 以整数 payload 做卷积，乘积和所有累加前缀不量化。仅输出端执行 `fx_quant`，且会记录输出饱和。Searcher、pilot、Walsh、Rake、软值和 Viterbi 复用 `fx_*` 的舍入、饱和、严格整数检查和溢出日志。

## 证据和复现

```matlab
addpath('matlab/syncrake'); addpath('matlab/fixed');
assignin('base','cfg',struct());
cfg=init_syncrake(struct('shaping',true,'searcherMode','hw', ...
    'streaming',true,'EbNoDb',2));
n=fixed_streaming_batch(cfg,0);
verify_fixed_streaming_integer(cfg,0);
export_fixed_streaming_golden('ai_docs/archive/r2-fixed-hw/golden','C',2,0);
collect_fixed_streaming_ranges('ai_docs/archive/r2-fixed-hw/ranges',1,2);
```

完整配对入口为 `run_fixed_streaming_acceptance`。它读取 `ai_docs/archive/r1-streaming-float/{C,D}-sweep.mat`，沿用相同 batch index、noise seed 和 Eb/N0 网格，计算 BER=1e-3 交点、损失及批级 bootstrap 95% CI。当前提交中的 `archive/r2-fixed-hw/ranges/` 保存 C/D、2 dB 单批 CSV/MAT，用于确认 R5 文件格式，完整 1000 批范围统计需在长时运行中生成。

## 假设

1. 信道、AWGN 和浮点随机源仍使用 R1 的静态两径模型，定点边界从发端通道和 ADC/VGA 开始建模。
2. ADC 为有符号二补码 `s(5,2)`，I/Q 独立量化，饱和是允许记录的节点。
3. AGC 采用 1024 sample 检测块、0.5 dB 命令步长，并在 `streamingPrefixChips` 末端冻结，与 R1 流程一致。
4. `I` 包含符号位，复数节点的范围统计把 I/Q 分量作为同一格式的标量样本。
5. 导频窗口固定为 65536 chip，Searcher 只读取 pilot-only 前缀窗口。
6. Rake 的信道能量倒数是块级常量乘数，允许在 pilot 与 traffic 边界计算一次。
7. 本次 worker 未完成 1000 批/点长时 BER 和完整 C/D 范围扫描，报告中的短批次数据只用于回归和接口检查。
