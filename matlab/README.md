# MATLAB / Simulink 仿真

主模型为 [baseline.slx](baseline/baseline.slx)，所有链路模块平铺在顶层。

在项目根目录执行：

```matlab
addpath('matlab/baseline');
init_baseline;
open_system('baseline');
```

点击 Run 可运行默认 10 批数据，查看 BER 标量。需要 MATLAB R2025b、Simulink、Communications Toolbox；其他版本尚未验证。

```matlab
verify_baseline;
results = run_baseline(1000);
```

以上命令检查关键编码约定并运行噪声扫点。当前 v2 定义为每 20 ms 帧 192 个业务位，无 CRC、无尾零；四帧组成一个 80 ms 批次，每批 768 位，Rb=9600 bit/s。`results/baseline/` 保存 `ber.csv`、`ber.png`、`diagnostic.mat` 和 `model.png`。默认扫描 `-4:0.25:6`，每点 1000 批，另执行独立无噪声检查；零误码点记录为未观测到错误，不替换成 `0.5/N`。

- [基线设计与参数](../ai_docs/design/baseline-plan.md)
- [仿真结果](../ai_docs/design/baseline-results.md)
- [同步与两径 Rake 计划](../ai_docs/design/syncrake-plan.md)
- [同步与两径 Rake 结果](../ai_docs/design/syncrake-results.md)
- `baseline/init_baseline.m`：参数初始化。
- `baseline/baseline_step.m`：顶层模块同名算法分支；模型运行依赖此文件。
- `baseline/plot_baseline_ber.m`：只根据实测 BER 绘图，可独立重新生成曲线。
- `baseline/short_pn.m`：标准 I/Q 短 PN 序列。
- `baseline/build_baseline.m`：重新生成模型，会覆盖已保存的 baseline.slx；正常使用无需执行。
- `test/bit_mapping_demo.slx`：原有练习模型，未修改。

当前实现是 v2 教学业务、物理测试同步分支和连续导频的理想同步浮点基线，不包含同步捕获、Rake、长码扰码、功控和成形滤波。所有 `.m` 辅助文件需与模型保留在同一目录。

`syncrake/` 是第二阶段浮点模型：以基线三路信道为发端，加入固定整数 chip 两径 AWGN、公共矩形 chip 匹配滤波、同步 Searcher、导频路径信道估计、双 Finger 和 Rake。它默认沿用原模式；可通过 `cfg.shaping=true` 启用 4 倍采样、48 抽头 IS-95 FIR 和 1/4 chip 网格时延。它仍不包含瑞利衰落、根升余弦成形和完整同步消息。

运行第二阶段模型：

```matlab
addpath('matlab/syncrake');
verify_syncrake;
results = run_syncrake(100, -4:0.25:6);
```

结果写入 `results/syncrake/`，其中 `ber.csv` 还记录每个 Eb/N0 点的同步锁定次数和锁定率。


可选成形模式：

```matlab
clear cfg;
cfg = init_syncrake(struct('shaping',true, ...
    'pathDelays',[2;7.5], 'noiseEnabled',false));
load_system('matlab/syncrake/syncrake.slx');
out = sim('syncrake','StopTime','0');
report = verify_syncrake_shaping();
```

`pathDelays` 始终使用 chip 单位，Searcher 时延输出在成形模式下使用四分之一 chip 样本单位。切换模式时模型会按配置刷新接口宽度。参数、噪声标定和批次边界见[成形模式设计与验证](../ai_docs/design/syncrake-shaping.md)；现有 `run_syncrake` 仍执行原模式扫描。

成形扫描的三个独立入口为 `run_syncrake_shaping('C',1000,-4:0.25:6)`、`run_syncrake_shaping('D',1000,-4:0.25:6)` 与 `run_syncrake_shaping('D-int',1000,-4:0.25:6)`，应在三个独立 MATLAB 进程中并行执行。每个进程自动复制模型到独立临时目录，结果写入 `results/syncrake-shaping/<case>/`。C 沿用 `[2;7]` chip 两径，D 与 D-int 使用 `[2;7.5]` chip；D-int 设置默认关闭的 `forceIntegerChipTiming`，在导频估计和业务解扩处禁用细定时，但保留 Searcher 的原始样本时延。

`audit_syncrake_shaping_reference` 检查历史 A/B 参数，`diagnose_syncrake_shaping_reference` 仅重放 B 的 Searcher 诊断并核对历史锁定次数，`compare_syncrake_shaping` 生成五组 BER 与理论对照、插值汇总和 D/D-int 配对差异统计，`verify_syncrake_integer_timing` 独立验证整 chip 选相位开关。

`diagnose_syncrake_peak_bias` 读取既有 C/D 扫描，重现全部 1000 批的 6 dB 时延，并增加各 100 批无噪声、30 dB、60 dB 对照，保存两径逐批复相关轮廓、误差方向与精确脉冲/参考自相关预测；`plot_syncrake_peak_bias` 绘制诊断图并汇总相干能量及相邻样本噪声差。输出在 `results/syncrake-shaping/review-timing/` 和 `docs/pic/syncrake-peak-bias.png`，不改写 BER 数据；物理机理和复核边界见[成形模式设计文档](../ai_docs/design/syncrake-shaping.md)。
