# R1 流式浮点参考

## 结论

本次复核修正了一个真实的因果性问题。旧实现让 AGC 在 Searcher 的相干窗口内继续改变
增益，导致 Searcher 度量和导频估计看到时变幅度。现在前缀先提供 16384 chip AGC warm-up，
再提供 98304 chip pilot-only Searcher 窗口，VGA 在前缀末端冻结并贯穿交通批次。

| 信道 | BER=1e-3 交点（dB） | bootstrap 95% CI（dB） | 旧 C-hw/D-hw |
| --- | ---: | ---: | ---: |
| C | 1.867 | [1.793, 1.942] | 1.92 |
| D | 2.212 | [2.145, 2.300] | 2.20 |

主参考使用 C/D 各 1000 批、每点 768000 个业务位，Eb/N0 网格为 1.5:0.25:3.5 dB。
Searcher 决策与真实路径时延的统计为 C 精确 48.0%、±1 sample 100%、MAE 0.065 chip，
D 精确 85.7%、±1 sample 99.6%、MAE 0.029 chip。首峰锁定率和失败率均为 100% 和 0%。

## 流式结构

每批前缀长度为 118784 chip。前 16384 chip 用于 AGC 收敛，接着 98304 chip 为 pilot-only
Searcher 窗口，最后 4096 chip 是 pilot+sync warm-up。Searcher 只读取中间窗口。信道、
噪声和 VGA 增益在前缀和交通批次间连续，Rake 从交通边界按 Searcher 给出的固定时延读取。
PN 参考在 Searcher 窗口使用对应的前缀相位，交通批次从 chip 0 重新开始其已定义的 PN。

AGC 使用 0.5 dB VGA 步进、1024 sample 功率检测块、每块一次积分更新和目标功率 1。主扫
描的平均收敛时间为 39550 sample，约 9888 chip。完成前缀收敛后增益保持不变，主扫描稳态
纹波为 0 dB。ADC 通过 cfg.adcHook 插件接入，默认 identity，R2 可替换为 5-bit ADC。

导频信道估计使用前缀 pilot-only 区域末端的一次累加，最终窗口为 65536 chip。窗口只需
累加器和位宽，前缀中已有完整 pilot-only 区域，因此选择依据是 BER 结果。

## 归因实验

以下每个点为 300 批，C/D 使用相同的批次和噪声种子规则，网格为 2/2.25/2.5 dB。

| 条件 | C BER（2/2.25/2.5 dB） | D BER（2/2.25/2.5 dB） |
| --- | --- | --- |
| pilot window 16384 | 9.64e-4 / 6.16e-4 / 4.56e-4 | 1.61e-3 / 9.42e-4 / 7.25e-4 |
| pilot window **65536** | **9.03e-4 / 5.77e-4 / 4.43e-4** | **1.45e-3 / 7.47e-4 / 4.47e-4** |
| pilot window 98304 | 9.07e-4 / 5.77e-4 / 4.47e-4 | 1.55e-3 / 7.34e-4 / 4.47e-4 |
| AGC gain frozen from prefix | 9.03e-4 / 5.77e-4 / 4.43e-4 | 1.40e-3 / 7.42e-4 / 4.47e-4 |
| old ideal whole-batch h | 8.20e-4 / 6.03e-4 / 4.38e-4 | 1.59e-3 / 8.38e-4 / 4.56e-4 |

修复前的 16384-chip 窗口取的是 prefix 尾部，包含 sync warm-up，且 AGC 同时在 Searcher
窗口内步进。该组合产生 C 约 +0.27 dB、D 约 +0.57 dB 的表观损失。增加 AGC warm-up、
校正 PN 窗口相位并在交通批次保持增益后，C 交点为 1.867 dB、D 为 2.212 dB。相对旧
参考的变化分别为 −0.053 dB 和 +0.012 dB，均落在这次 Monte Carlo 的置信区间量级内。
窗口长度和 h 的三组对照都只产生小于约 0.05 dB 的变化，主要损失来自 AGC 在 Searcher
窗口中步进和前缀时序错误，而非 pilot h 的估计 SNR。

## Eb 定义和能量说明

Eb 的定义保持不变，始终是 traffic payload 比特的能量。每个 payload bit 经卷积编码和
64-chip Walsh 扩展，对应 128 个 traffic chips，因此 Eb = trafficAmplitude² × 128。
pilot 和 sync 不计入 Eb。

旧浮点复合发送波形的平均 chip 能量为 1 + 0.5² + 0.25² = 1.3125，比 traffic-only
名义值高 1.181 dB。该偏移来自 pilot/sync 共享发射波形，是功率分配的物理结果，不是
成形滤波器 bug，也不是 Eb 定义错误。流式实现用 txScale = 1/sqrt(1.3125) 归一化复合
波形，并同步按 traffic-only 能量生成噪声，因而 Eb/N0 横轴仍表示同一个 traffic-only
Eb/N0。

## 存档和复现

主 BER、逐批误码、Searcher 时延、真实时延、锁定标志、AGC 轨迹和能量统计保存在
results/syncrake-streaming/{C,D}/sweep.mat，CSV 为 ber.csv 和 bootstrap.csv。提交中的
配对浮点参考副本位于 ai_docs/archive/r1-streaming-float/{C-sweep,D-sweep}.mat。MAT 文件
保存 cfg、ebnoGrid、seedIndices、batchErrors、searcherDelays、trueDelaysSamples、
delayErrors、locks、agcConvergence、agcRipple 和 energy，R2 可按同一批索引回放。

## 假设

1. 信道为静态两径 AWGN，h 在一个前缀和对应交通批次内保持不变，R2 的时变信道需重新评估。
2. 前缀允许先发 pilot-only warm-up 和 Searcher pilot-only 窗口，sync 在末端 warm-up 区间连续运行。
3. ADC identity hook 的输出量纲与浮点信道样本一致，5-bit ADC 在 R2 通过 cfg.adcHook 替换。
4. bootstrap 以批次为重采样单位，保持一个批次内 768 个 payload bit 的相关性。
