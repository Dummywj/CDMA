# 成形模式第一阶段交接报告

日期：2026-11-04。范围：模型、验证及结果路径修正；未执行 BER 扫描，未创建提交。

## 完成情况

- 修复已有未提交实现，增加默认关闭的成形模式，采用与项目参考脚本相同的 48 抽头实对称 IS-95 FIR，单位能量归一化，I/Q 分别滤波。
- 保留完整发端尾部，在 4 倍采样信道中处理四分之一 chip 网格时延；AWGN 维持原 chip 域等效方差，接收匹配 FIR 后补偿 47 样本。
- Searcher 保持四倍采样流并搜索每个样本时延，使用统一能量归一化避免选相位偏差；各 Finger 分别按自己的相位抽取，导频估计与 Rake 公式保持不变。
- 生成器的采样相关接口宽度由 cfg 表达式决定，已重新生成 syncrake.slx；同一已保存模型完成两种模式的切换和仿真。
- 新增 verify_syncrake_shaping，并保持原 verify_baseline 与 verify_syncrake 文件逐字不变；额外将当前原模式与修改前 HEAD 的十个日志输出逐位比较，覆盖两个无噪声批次及两个有噪声批次，全部一致。
- 通过 Python 文本替换将 matlab 与 docs/design 的旧结果路径改为项目根 results，包含运行脚本中的 fullfile 路径，并更新文档索引。

## 第二阶段入口与参数

```matlab
addpath('matlab/syncrake');
clear cfg;
cfg = init_syncrake(struct('shaping',true, ...
    'pathDelays',[2;7.5], 'noiseEnabled',true, 'EbNoDb',2));
load_system('matlab/syncrake/syncrake.slx');
out = sim('syncrake','StopTime','0');
```

输入：`shaping`、`pathDelays`（始终以 chip 为单位）、`pathGains`、`noiseEnabled`、`EbNoDb`、`seed`、`noiseSeedOffset`；搜索参数 `searchMinDelay`、`searchMaxDelay`、`minPathSeparation` 仍使用 chip 单位。

派生字段：`osr=samplesPerChip=4`、`pathDelaySamples=4*pathDelays`、`matchFilterTaps`、`matchFilterGroupDelay=47`、`txSamples`、`channelSamples`、`rxSamples` 以及搜索参数的 `Samples` 版本。不要单独修改派生字段；通过 `init_syncrake(overrides)` 或模型初始化回调刷新。

`syncMeta` 中的时延单位是接收样本：`[2;7.5]` chip 报告 `[8;30]`，相位为 `[0;2]`。默认最小峰间隔为 2 chip；不包含任意非网格分数时延插值。现有 `run_syncrake` 与 `diagnose_syncrake` 仍恢复原模式，第二阶段应基于上述 `init_syncrake` + `sim` 接口扩展成形扫描；本阶段没有执行扫描。

## 实际验证输出

以下为最终运行日志原文，仅去除终端退格控制字符；生成模型时出现已有同名模型的 MATLAB 路径遮蔽警告，测试全部正常完成、退出码为 0。

```text
192-bit framing, unterminated decoding, BER counting, taps, PN, Walsh and sync-state checks passed.
[Warning: The model name 'syncrake' is shadowing another name in the MATLAB
workspace or path. Type "which -all syncrake" at the command line to find the
other uses of this name. You should change the name of the model to avoid
problems.] 
[> In build_syncrake (line 15)
In verify_stage1 (line 6)
In run (line 112)] 
Created /home/yuweijie/projects/cdma/matlab/syncrake/syncrake.slx
Synchronization, path delays, pilot H estimation and noiseless Rake checks passed.
Original-mode bit-exact regression passed: all 10 logged stages, two clean and two noisy batches.
Noiseless Simulink paths [2.00 7.00] chips: 0/1536 bit errors, Searcher [8 28] quarter-chip samples.
Noiseless Simulink paths [2.00 7.50] chips: 0/1536 bit errors, Searcher [8 30] quarter-chip samples.
Noiseless Simulink paths [2.25 7.75] chips: 0/1536 bit errors, Searcher [9 31] quarter-chip samples.
Impulse checks passed: Tx/Rx peak delay = 47 samples; I/Q and final-chip tail preserved.
Noise calibration at Eb/N0 = 2 dB: expected 80.762540, original 80.237455, shaped 80.878994 (difference 0.800%).
Post-MF noise variance by phase [0 1 2 3]: [80.999557 80.973487 80.880481 80.916078].
Desired chip amplitude: original 1.000000000+0.000000000j, shaped 1.000155295-0.000000000j (difference 0.016%).
Noiseless residual chip error (ISI): RMS 0.172293909, max 0.561349908; pulse ISI power -16.445 dB.
Shaped verification passed: noiseless integer/fractional paths, all Finger phases, 47-sample delay, noise/amplitude and mode switching.
All Stage 1 verification checks passed.
```

## 修改文件

- `docs/README.md`
- `docs/design/baseline-plan.md`
- `docs/design/baseline-results.md`
- `docs/design/syncrake-fix.md`
- `docs/design/syncrake-results.md`
- `docs/design/syncrake-shaping.md`
- `matlab/README.md`
- `matlab/baseline/plot_baseline_ber.m`
- `matlab/baseline/run_baseline.m`
- `matlab/syncrake/build_syncrake.m`
- `matlab/syncrake/compare_ber_theory.m`
- `matlab/syncrake/diagnose_syncrake.m`
- `matlab/syncrake/init_syncrake.m`
- `matlab/syncrake/run_syncrake.m`
- `matlab/syncrake/syncrake.slx`
- `matlab/syncrake/syncrake_step.m`
- `matlab/syncrake/verify_syncrake_shaping.m`

## 验证产物

- `results/syncrake/shaping-stage1/verification.log`：完整日志。
- `results/syncrake/shaping-stage1/verification_report.mat`：新增验证的结构化结果。
- `results/syncrake/shaping-stage1/report.md`：本交接报告。

所有本阶段任务完成；后续仅剩阶段二 BER 扫描及其后续工作，不在本次范围内。
