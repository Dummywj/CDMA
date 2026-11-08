# 成形 BER 扫描第二阶段交接报告

后续相关峰审阅已完成，见 [审阅复核报告](shaping-review-timing.md)：C 的弱径提前一个样本来自强径旁瓣相干叠加形成的近等高复合峰，单径对齐与 47 样本补偿正确；本报告 BER 数据保留，新增无噪声/高 SNR 诊断与三项回归验证均已完成。

已完成 C/D/D-int 三个独立 MATLAB 进程的全量扫描，每组 41 点、每点 1000 批，未降低批次数，未创建提交。A/B BER 复用存档，参数及哈希核验通过；B 另做同种子的 Searcher 诊断。

| 组别 | BER=1e-3 所需 Eb/N0（dB） | BER（0 dB） | BER（1 dB） | BER（2 dB） | BER（4 dB） | BER（6 dB） |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| A | 3.11 | 0.1872 | 0.05489 | 0.007845 | 0.0002643 | 1.693e-05 |
| B | 2.14 | 0.07704 | 0.01011 | 0.001353 | 6.641e-05 | 2.604e-06 |
| C | 2.24 | 0.07236 | 0.01192 | 0.001465 | 6.12e-05 | 0（未观测） |
| D | 2.76 | 0.1548 | 0.04009 | 0.005017 | 0.0001133 | 1.302e-06 |
| D-int | 3.04 | 0.1966 | 0.05636 | 0.007755 | 0.0002448 | 1.953e-05 |

总墙钟 5012.9 秒（83.55 分钟），D-int 相对 D 的门限损失 0.281 dB；C/B 接近，门限差 0.102 dB。C 在 6 dB 的 0 计数不能解释为真实 BER 为零；逐批置信区间、配对统计和时延精度详见[完整文档](../design/syncrake-shaping.md)。

![五组比较](../../results/syncrake-shaping/comparison.png)

## 验证输出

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
All Stage 2 verification checks passed.
```

```text
run_syncrake_shaping: 0 issues
compare_syncrake_shaping: 0 issues
verify_syncrake_integer_timing: 0 issues
audit_syncrake_shaping_reference: 0 issues
diagnose_syncrake_shaping_reference: 0 issues
```

## 产物

- C/、D/、D-int/：ber.csv、ber.png、timing.csv、sweep.mat、运行日志。
- comparison.csv、comparison.png、paired-timing-penalty.csv：五组结果、总图、配对差异。
- ../../docs/pic/syncrake-shaping-ber.png：文档总图（原为 SVG，后因 MATLAB SVG 导出排版错误改为 PNG）。
- parameter-audit.json、reference-sha256.json、B-timing.csv：A/B 参数、存档校验与时延诊断。
- verification.log、verification_report.mat、finalization.log：最终验证及汇总日志。
- docs/README.md、matlab/README.md 索引已更新；results/ 继续沿用仓库现有忽略规则，所有结果已实际落盘。

全部任务完成，剩余工作：无。
