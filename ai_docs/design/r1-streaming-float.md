# R1 流式浮点参考

## 结论

cfg.streaming 已加入并默认为 true。流式入口为
matlab/syncrake/run_syncrake_streaming.m，旧整批模型通过 cfg.streaming=false 保持可复现。
C、D 各完成 1000 批/点的配对扫描，每点 768000 个业务位，Searcher 捕获失败率为 0。

| 信道 | BER=1e-3 交点（dB） | bootstrap 95% CI（dB） |
| --- | ---: | ---: |
| C | 2.192 | [2.129, 2.277] |
| D | 2.771 | [2.701, 2.833] |

数据网格为 1.25:0.25:3.5 dB，交点附近使用 0.25 dB 间隔。每个批次使用与历史模型相同的
seed+batch 业务比特和独立 Eb/N0 噪声种子块。

## 流式结构

每个交通批次前增加 102400 chip 前缀。前 98304 chip 是纯 pilot 搜索窗口，之后的 4096 chip
是 pilot+sync warm-up。该长度覆盖 Nc*M=2048*48=98304 chip Searcher 窗口、AGC 预热和导频
估计窗口，且信道、噪声和 VGA 增益连续经过前缀和交通批次。Searcher 只读取前缀，Rake 从
交通批次边界按固定时延读取，代码没有把交通样本交给 Searcher 或导频估计。

AGC 位于信道和匹配滤波器之间。ADC 由 cfg.adcHook 插件提供，默认是 identity。VGA 增益
使用 0.5 dB 步进，功率检测块长 1024 sample，积分更新每块一次，目标功率为 1。1000
批主扫描的平均收敛时间为 39831 sample（约 9958 chip），稳态增益纹波为 0.191 dB。
C、D 的 Searcher 首峰锁定率均为 1.000。

导频估计使用前缀末端的因果滑动平均，窗口为 16384 chip。窗口扫描采用 C/D 各 50 批、
2/2.5/3 dB。

| 窗口（chip） | C 在 2/2.5/3 dB 的 BER | D 在 2/2.5/3 dB 的 BER |
| ---: | --- | --- |
| 1024 | 3.48e-2 / 6.25e-3 / 2.70e-2 | 1.15e-1 / 2.54e-2 / 2.95e-2 |
| 4096 | 1.35e-3 / 9.11e-4 / 3.91e-4 | 1.49e-2 / 2.86e-3 / 9.64e-4 |
| **16384** | **7.81e-4 / 8.07e-4 / 5.21e-5** | **7.92e-3 / 1.64e-3 / 2.08e-4** |
| 65536 | 9.11e-4 / 2.86e-4 / 5.21e-5 | 5.60e-3 / 5.99e-4 / 2.60e-4 |

16384 是主参考窗口，在保持 0.25 dB 网格和全前缀连续状态的条件下提供了与更长窗口相近的
BER，并把前缀状态和硬件存储量限制在较小的二次功耗范围内。

## Eb 定义和能量修正

本项目的 Eb 定义为交通 payload 比特的能量。每个 payload 比特经过卷积编码和 64-chip
Walsh 扩展，名义上对应 128 个 traffic chips，因此 Eb = trafficAmplitude^2 * 128。
pilot 和 sync 能量不计入 Eb。

旧浮点发送复合波形的平均 chip 能量为 1 + 0.5^2 + 0.25^2 = 1.3125，比只含 traffic
的名义值高 10*log10(1.3125)=1.181 dB。这来自 pilot/sync 共享发射功率，成形滤波器
归一化没有产生该偏差。流式参考用 txScale=1/sqrt(1.3125) 归一化复合波形，并同步按
(trafficAmplitude*txScale)^2 生成噪声。这样 Eb/N0 轴继续表示 traffic-only Eb/N0，且实测
复合 chip 能量为 1.000。

历史 C-hw/D-hw 交点分别为 1.92/2.20 dB。若把历史数值改写到复合波形总能量轴，应减去
1.181 dB，得到 0.739/1.019 dB。流式算法在 traffic-only 轴上的交点为 2.192/2.771 dB，
相对历史原轴的总变化为 +0.272/+0.571 dB，能量轴换算和流式算法影响分别可按上述两组
轴读数复核。

## 存档和复现

主 BER、逐批误码、Searcher 时延、锁定标志、AGC 轨迹和能量统计保存在
results/syncrake-streaming/{C,D}/sweep.mat，CSV 为 ber.csv 和 bootstrap.csv。提交中的
配对浮点参考副本位于 ai_docs/archive/r1-streaming-float/{C-sweep,D-sweep}.mat。MAT 文件
保存 cfg、ebnoGrid、seedIndices、batchErrors、searcherDelays、locks、agcConvergence、
agcRipple 和 energy，R2 可按同一批索引回放。

## 假设

1. 前缀中的前 98304 chip 允许只发 pilot，sync 在剩余 4096 chip warm-up 区间连续运行。
2. ADC identity hook 的输出量纲与浮点信道样本一致，5-bit ADC 在 R2 通过 cfg.adcHook 替换。
3. 交点 bootstrap 以批次为重采样单位，保持一个批次内 768 个 payload bit 的相关性。
