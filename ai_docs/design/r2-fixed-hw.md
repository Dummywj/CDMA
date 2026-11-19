# R2 硬件友好流式定点模型

## 最终结论

R2 采用了按阶段筛选后的基线格式和 `agcTargetCodePower=40`。Tx 通道和所有接收节点都经过整数网格边界，Tx/MF FIR 采用完整乘积累加后单次输出舍入。C/D 与 R1 浮点归档逐批配对，各 1000 批、每点 768000 bit，BER=1e-3 交点和 3000 次批级 bootstrap 结果如下。

| 信道 | R1 浮点交点 | R2 定点交点 | 损失 | 损失 95% CI |
| --- | ---: | ---: | ---: | --- |
| C | 1.867399 dB | 1.910571 dB | 0.043172 dB | [0.000606, 0.112553] dB |
| D | 2.211736 dB | 2.284057 dB | 0.072321 dB | [0.007612, 0.161057] dB |

完整逐批数据位于 `ai_docs/archive/r2-fixed-hw/acceptance_selected40/`。旧的宽格式对照结果位于 `acceptance_points/`，其损失 C/D 为 0.291986/0.296807 dB，最终选择采用下面的减宽格式。

## 选定格式

整数位 `I` 包含符号位，`W=I+F`。ADC 总宽度固定为 5 位，FIR 系数总宽度固定为 11 位，二者没有进入搜索变量。

| 组 | I | F | W | 选择依据 |
| --- | ---: | ---: | ---: | --- |
| `txSum` | 2 | 2 | 4 | `{-1.75:0.25:1.75}` 精确集合，最小有符号格式 |
| `txFirOut` | 2 | 8 | 10 | 100 批范围最大值 0.875，保留 1 个整数余量 |
| `adcCode` | 3 | 2 | 5 | 用户固定的 5-bit ADC |
| `mfOut` | 8 | 8 | 16 | 100 批最大值 11.49，I=8 无饱和 |
| `searchAcc` | 11 | 8 | 19 | 2048-chip 相干和，100 批范围最大 351.9，I=11 保留约 2x 峰值余量 |
| `searchEnergy` | 23 | 8 | 31 | 100 批最大值 2.34e6，I=23 无饱和 |
| `pilotH` | 3 | 8 | 11 | 100 批最大值 0.199 |
| `rakeCombine` | 7 | 8 | 15 | 100 批最大值 4.42 |
| `soft` | 7 | 8 | 15 | 与 Viterbi q=8 接口对齐 |
| `vitReliability` | 8 | 0 | 8 | q=8 无符号可靠度 |
| `vitPathMetric` | 14 | 0 | 14 | 每步最小值归一化 |

内部宽度公式使用最坏累加增长。

| 内部量 | I | F | W |
| --- | --- | --- | --- |
| FIR product | `I_x+I_c` | `F_x+F_c` | `W_x+W_c` |
| FIR accumulator | `I_product+ceil(log2(Ntap))` | `F_product` | `W_product+ceil(log2(Ntap))` |
| Searcher coherent | `I_mf+ceil(log2(M))` | `F_mf+F_pn` | `I+F` |
| Pilot accumulator | `I_mf+ceil(log2(65536))` | `F_mf+F_pn` | `I+F` |
| Walsh accumulator | `I_mf+6` | `F_mf` | `W_mf+6` |

## Tx、FIR 和 AGC

复 PN 的两个分量只用于符号翻转，`1/sqrt(2)` 和 R1 `txScale` 合并到固定 11-bit Tx FIR 系数。

`c_tx = round_s(11,10)((txScale/sqrt(2))*h_shape)`，其中 `txScale=0.8728715609`。匹配 FIR 系数为 `round_s(11,10)(h_shape)`。两种 FIR 都保持整数乘积和完整累加器，输出端执行一次 round/sat。

AGC sweep 的 10 批/点 SQNR 和 ADC 分量 clipping rate如下，C/D 数值几乎相同。

| 目标 code² | SQNR C/D | clipping C/D |
| ---: | ---: | ---: |
| 16 | 11.502/11.501 dB | 0.575965/0.576022% |
| 24 | 12.728/12.729 dB | 0.577180/0.577237% |
| 32 | 13.508/13.506 dB | 0.585989/0.586012% |
| 40 | 14.268/14.267 dB | 0.626290/0.626457% |
| 48 | 15.041/15.040 dB | 0.763622/0.763178% |
| 56 | 15.427/15.426 dB | 0.908674/0.908346% |
| 64 | 15.831/15.831 dB | 1.1766/1.1760% |

选择 40 是 SQNR 与 clipping 的折中，100 批/点范围运行的总 ADC 饱和计数为 C 6,753,429、D 6,751,751，节点日志中只有 ADC code 出现饱和。VGA 先施加模拟增益，ADC code 平方和检测和半 dB 整数命令在随后进行，前缀末端冻结命令。

## 阶段损失分配和实测

总预算按 0.10 dB 分配。下表的实测值来自同一 seed、C/D、2/2.5 dB、每点 20 批的单阶段对照，记录该阶段收窄格式与宽格式的 BER。小样本点用于筛选，最终验收使用上面的 1000 批曲线。

| 阶段 | 预算 dB | 选定 F | C/D 单阶段结果 |
| --- | ---: | ---: | --- |
| Tx sum | 0.005 | 2 | 误码数完全相同 |
| Tx FIR | 0.010 | 8 | 误码数完全相同 |
| MF | 0.015 | 8 | C 3→2，D 不变 |
| Searcher coherent | 0.010 | 8 | 对照误码数不变 |
| Searcher energy | 0.010 | 8 | 对照误码数不变 |
| Pilot h | 0.020 | 8 | D 2.5 dB 15→27，仍由累计验收约束 |
| Rake | 0.015 | 8 | 对照误码数不变 |
| Soft/Viterbi | 0.015 | 8 | 对照误码数不变 |
| ADC/AGC | 0.010 | 2 | 由 AGC SQNR/clipping sweep 选择 |
| 合计 | 0.100 | — | 最终配对损失 C 0.043、D 0.072 dB |

## 范围、尾部和饱和证据

`ranges100_C/` 与 `ranges100_D/` 覆盖 1.5:0.25:3 dB、每点 100 批。每个 CSV/MAT 保存 max-abs、对数直方图、`I_base` 到 `I_base-4` 的 `P(|x|>=2^(I-1))`，以及最小零超限整数位 `IZeroMin`。C/D 在 2 dB 的关键行如下，完整 7 点文件保存在归档目录。

| 组 | Count | MaxAbs | I | F | IZeroMin | P(I) | P(I-1) | P(I-2) | P(I-3) | P(I-4) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| txSum | 43,417,600 | 1.75 | 2 | 2 | 1 | 0 | 0 | 0 | 0 | 0 |
| txFirOut | 173,679,800 | 0.875 | 2 | 8 | 1 | 0 | 0 | 0.0718 | 0.299 | 0.723 |
| ADC code | 173,689,400 | 4.0 | 3 | 2 | 4 | 0.00311 | 0.103 | 0.439 | 0.740 | 0.912 |
| MF out | 173,680,000 | 11.49 | 8 | 8 | 5 | 0 | 0 | 0 | 0 | 3.80e-5 |
| Search coherent (C/D) | 470,400/470,400 | 351.9/345.0 | 11 | 8 | 10 | 0 | 0 | 0.00170/0.00108 | 0.0596/0.0522 | 0.288/0.279 |
| Search energy | 9,800 | 2.34e6 | 23 | 8 | 23 | 0 | 7.14e-4 | 0.0347 | 0.0902 | 0.171 |
| Pilot h | 400 | 0.199 | 3 | 8 | -1 | 0 | 0 | 0 | 0 | 0 |
| Rake/soft | 307,200 | 4.42 | 7 | 8 | 4 | 0 | 0 | 0 | 0 | 1.30e-5 |
| Viterbi reliability | 307,200 | 269 | 8 | 0 | 10 | 0.255 | 0.482 | 0.499 | 0.500 | 0.500 |
| Viterbi path metric (C/D) | 100/100 | 1,494/1,467 | 14 | 0 | 12 | 0 | 0 | 0 | 0.97/0.98 | 1/1 |

`IZeroMin` 是按观测 max-abs 得到的最小无观测超限整数位。范围统计把复数 I/Q 分量作为同一格式的标量样本，ADC 和 Viterbi 允许饱和，其他节点内部溢出计数为零。

## 入口和复现

- `matlab/fixed/fixed_hw_config.m` 定义选定 I/F、AGC 和内部宽度。
- `matlab/fixed/fixed_streaming_batch.m` 是固定链路入口，输出 Tx chips、Tx FIR、VGA command、ADC codes、MF、Searcher metric/decision、h、Rake soft、deinterleaved soft 和 decoded bits。
- `matlab/fixed/run_fixed_streaming_acceptance.m` 可重跑完整配对验收。
- `matlab/fixed/merge_fixed_streaming_acceptance.m` 合并并计算阈值和 bootstrap CI。
- `matlab/fixed/collect_fixed_streaming_ranges.m` 和 `collect_fixed_streaming_saturation.m` 生成 R5 统计。
- `matlab/fixed/verify_fixed_streaming_integer.m` 的 strict 模式检查所有边界整数网格，最终选定格式运行的 `MaxGridError` 全部为 0。
- `matlab/fixed/export_fixed_streaming_golden.m` 导出 R3 的 per-stage MAT/CSV golden vectors。

## 假设

1. 信道和 AWGN 仍采用 R1 的静态两径模型，浮点信道只作为 ADC/VGA 前的测试夹具。
2. ADC 是有符号二补码 5-bit、`s(5,2)`，饱和只允许发生在 ADC code 节点。
3. AGC 使用 1024 sample 检测块、0.5 dB 整数命令，并在前缀末端冻结。
4. `I` 包含符号位，复数范围统计按 I/Q 标量合并。
5. 导频估计窗口固定 65536 chip，Searcher 只读取 pilot-only 前缀。
6. Rake 的信道能量倒数在 pilot block 结束时计算一次，交通样本只使用该常量乘法。
7. 选定格式的阶段筛选使用每点 20 批，最终 BER 和 CI 使用 C/D 各 1000 批，范围和饱和统计使用每点 100 批。
