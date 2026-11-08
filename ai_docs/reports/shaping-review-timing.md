# 成形同步相关峰审阅复核报告

## 结论

已完成 C/D 的逐径、逐方向、逐批复相关诊断，以及无噪声、6/30/60 dB 对照，未发现 Tx FIR/信道/MF/Searcher 的半样本对齐、单位、归一化或候选间隔实现错误。根因是强径旁瓣与弱径主瓣的相干叠加，使 C 的第二径真实样本与提前一个样本近乎等高；业务相关残差及 AWGN 决定逐批选中哪一个点，这是当前复合峰贪心估计器的物理径定时偏差。

因此没有给检测时延加补偿偏移，也没有修改核心模型或重新定义真值；原 41 点、每点 1000 批的 C/D/D-int 扫描和 A/B 参照均保留，本次未重复运行全网格 BER 扫描。更新后的文档解释原数据，新增诊断图；下表经原 comparison.csv 重新导出，数值不变。

## 五组结果

| 组别 | BER=1e-3 所需 Eb/N0（dB） | BER（0 dB） | BER（1 dB） | BER（2 dB） | BER（4 dB） | BER（6 dB） |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| A | 3.1091 | 0.187194 | 0.05488672 | 0.007845052 | 0.0002643229 | 1.692708e-05 |
| B | 2.1384 | 0.07703776 | 0.01010807 | 0.001352865 | 6.640625e-05 | 2.604167e-06 |
| C | 2.2401 | 0.07236068 | 0.01191927 | 0.001464844 | 6.119792e-05 | 0（本次未观测） |
| D | 2.7604 | 0.1547747 | 0.04008854 | 0.005016927 | 0.0001132813 | 1.302083e-06 |
| D-int | 3.0415 | 0.1965964 | 0.05635807 | 0.007755208 | 0.0002447917 | 1.953125e-05 |

每点 768000 位；C 在 6 dB 的 0 错误不表示真实 BER=0。D−C 门限差 0.520262 dB，D-int−D 为 0.281123 dB；完整置信区间和配对差异仍见主文档。

## 定量证据

1. 单独强径/弱径同步相关峰严格位于 C 的 [8,28]、D 的 [8,30] 样本，级联 FIR 时延为 47 样本；用实际有限参考自相关与脉冲计算全部 49 个候选的复相关，和实际滤波链最大差为 C 的 6.66e-16、D 的 4.44e-16。
2. C 仅同步的弱径早/真值幅度为 0.638864156/0.638095874，D 为 0.515532385/0.539173668；C 的强径脉冲旁瓣变化抵消了弱径孤立峰的相邻采样优势，单径脉冲中心高于相邻点并不保证两径复合峰也如此。
3. C 的全部支路无噪声早−真值均值为 -0.0012071，逐批标准差 0.0047628；6 dB 相邻径向噪声差的标准差预测 0.0232003，实测 0.0232130，所以净峰顶差远小于噪声。高斯近似预测 C/D 提前概率为 48.0%/12.2%，实测为 49.6%/12.0%。
4. C 在无噪声/30/60 dB 各 100 批中的第二径提前数为 35/32/34，第一径全部正确；D 相同条件下全部正确。C 在 60 dB 噪声差标准差仅 4.17e-5，仍有提前，证明不能仅归因于热噪声；同步与导频的固定相关及业务残差会改变平坦峰的局部排序。
5. C 6 dB 第二径 496/1000 提前到 27 样本、504 正确到 28；第一径 3/1000 晚一格，两径同时正确 502/1000。D 第二径 868 正确、120 提前一格、5 晚一格、7 回退至强径；没有统一的半样本时延偏移。
6. 两组 6 dB 的全部 1000 批时延与存档严格一致，前三批各与真实 SLX 输出逐项相同；共同归一化不改变相关排序，两个相邻候选均满足最小峰间隔。
7. 同一 1000 批完整发端波形的无噪声信道接收能量增益为 C 的 1.4050559、D 的 1.2862079，相差 0.383824 dB；名义路径系数平方和虽同为 1.36，延迟波形的相干交叉项不同。该差异与 0.520262 dB BER 门限差处于同一量级，不能把 D/C 简化为同有效 SNR 下只换采样相位，也不能把二者直接相减当成严格的接收机损失分解。

![局部相关轮廓](../../results/syncrake-shaping/review-timing/correlation-profiles.png)

## 诊断范围与产物

新增 diagnose_syncrake_peak_bias.m 和 plot_syncrake_peak_bias.m；全部代码注释使用英文，文档使用中文，未提交。C/D 各含无噪声 100 批、6 dB 1000 批、30 dB 100 批、60 dB 100 批，共 2600 个批次条件组合；6 dB 使用原完整网格第 41 点噪声偏移 4100000，其余诊断 SNR 复用基础高斯噪声并缩放。原核心模型和 BER 扫描入口没有因本次复核而修改。

- summary.csv、diagnostic.mat：条件汇总和逐批结构化数据。
- batch-profiles.csv：两径各 ±2 样本的逐批复相关、无噪声分量、噪声与业务残差，共 26000 行。
- batch-decisions.csv：2600 个条件/批次的全局选峰及方向误差。
- components.csv：各分量和精确自相关预测的完整 49 点候选轮廓。
- archived-delay-errors.csv：原扫描 2/4/6 dB 的分径方向直方图。
- mechanism.csv：峰顶差、预测噪声差、接收能量及图中批次编号。
- correlation-profiles.png 与 docs/pic/syncrake-peak-bias.png：新诊断图。
- diagnosis.log、analysis.log、verification.log：运行及验证日志。
- verification_report.mat：最终幅度、噪声与 ISI 验证数据。

主文档 docs/design/syncrake-shaping.md 已修正“相位跳动”和“总路径功率相同”的不充分解释，新增完整定量章节；docs/README.md、matlab/README.md 索引已更新。现有两批无噪声验证只针对固定载荷，不能外推为所有载荷均准确估计物理径。

## 最终验证

```text
Synchronization, path delays, pilot H estimation and noiseless Rake checks passed.
Noiseless Simulink paths [2.00 7.00] chips: 0/1536 bit errors, Searcher [8 28] quarter-chip samples.
Noiseless Simulink paths [2.00 7.50] chips: 0/1536 bit errors, Searcher [8 30] quarter-chip samples.
Noiseless Simulink paths [2.25 7.75] chips: 0/1536 bit errors, Searcher [9 31] quarter-chip samples.
Impulse checks passed: Tx/Rx peak delay = 47 samples; I/Q and final-chip tail preserved.
Noise calibration at Eb/N0 = 2 dB: expected 80.762540, original 80.237455, shaped 80.878994 (difference 0.800%).
Post-MF noise variance by phase [0 1 2 3]: [80.999557 80.973487 80.880481 80.916078].
Desired chip amplitude: original 1.000000000+0.000000000j, shaped 1.000155295-0.000000000j (difference 0.016%).
Noiseless residual chip error (ISI): RMS 0.172293909, max 0.561349908; pulse ISI power -16.445 dB.
Shaped verification passed: noiseless integer/fractional paths, all Finger phases, 47-sample delay, noise/amplitude and mode switching.
Integer-chip timing checks passed: Searcher [8 30] unchanged, Fingers [8 32], both stages match independent calculation, original mode bit-exact.
diagnose_syncrake_peak_bias: 0 issues
plot_syncrake_peak_bias: 0 issues
All timing-review verification checks passed.
```

三个要求的验证全部通过，新增两份 MATLAB 文件 Code Analyzer 均为 0 条问题；无剩余阻塞或未完成项。若未来要无偏物理径估计，可另行评估联合多径拟合/强径消除，这是后续接收机设计选择，不是本次需要修复的索引错误。
