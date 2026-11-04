# 同步与两径 Rake 的 IS-95 成形模式

## 范围与入口

本阶段只实现模型和验证，不执行 BER 扫描。默认仍为每 chip 一个样本的矩形模式；`cfg.shaping=true` 启用每 chip 四个样本的 IS-95 成形模式。业务帧、编码、交织、导频估计与 Rake 合并公式沿用已有实现。

在项目根目录执行无噪声、分数 chip 两径仿真：

```matlab
addpath('matlab/syncrake');
clear cfg;
cfg = init_syncrake(struct('shaping',true, ...
    'pathDelays',[2;7.5], 'noiseEnabled',false));
load_system('matlab/syncrake/syncrake.slx');
out = sim('syncrake','StopTime','0');
disp(squeeze(out.syncMeta.Data));
assert(isequal(out.txPayload.Data,out.rxPayload.Data));
```

固定 Eb/N0 的有噪声仿真将 `noiseEnabled` 设为 `true`，并设置 `EbNoDb`。一次运行多批可将 `StopTime` 设为 `sprintf('%.12g',(numBatches-1)*cfg.batchSeconds)`。`seed` 控制源数据及噪声种子基础值；`noiseSeedOffset` 控制噪声种子偏移，批次时钟继续参与种子计算。

`init_syncrake(overrides)` 接受标量结构体，在已有有效配置上覆盖输入，并重新计算采样率、时延和向量尺寸。不带参数时沿用工作区有效配置；清空 `cfg` 后不带参数调用则恢复原模式默认值。也可修改 `cfg.shaping` 后把 `cfg` 写入基础工作区，模型初始化回调会刷新派生字段。

`build_syncrake` 将采样相关宽度写为 `cfg` 表达式，已保存的同一份模型可直接切换两种模式。修改生成器后执行 `build_syncrake` 并保存生成的 `syncrake.slx`。现有 `run_syncrake` 与 `diagnose_syncrake` 仍主动恢复原模式配置；本阶段的成形仿真入口是上述 `init_syncrake` 加 `sim`，后续扫描阶段可在此接口上扩展。

## 参数单位

| 字段 | 类型 | 单位与含义 |
| --- | --- | --- |
| `shaping` | 输入 | 默认 `false`；`true` 启用 48 抽头 IS-95 FIR |
| `pathDelays` | 输入 | 两种模式始终以 chip 为单位；成形模式允许 0.25 chip 的整数倍 |
| `pathGains` | 输入 | 与路径一一对应的复增益；支持单径校准及两径仿真 |
| `searchMinDelay`、`searchMaxDelay` | 输入 | 搜索区间，单位 chip，默认 0 到 12 |
| `minPathSeparation` | 输入 | 两个候选峰的最小间隔，单位 chip，默认 2 |
| `searchLength` | 输入 | 相关窗口的 chip 数，默认整批 98304 |
| `osr`、`samplesPerChip` | 派生 | 原模式为 1，成形模式为 4，勿单独修改 |
| `pathDelaySamples` | 派生 | `pathDelays*samplesPerChip`，信道使用的整数样本时延 |
| `searchMinDelaySamples`、`searchMaxDelaySamples`、`minPathSeparationSamples` | 派生 | Searcher 使用的样本单位参数 |
| `matchFilterTaps` | 派生 | 实对称且单位能量的 FIR；原模式为 1 |
| `matchFilterGroupDelay` | 派生 | 收发两级 FIR 总时延；成形模式 47 样本，原模式 0 |

Searcher 的六项元数据仍为 `[lock; tau1; tau2; ratio1; ratio2; strongestTau]`，其中三个 `tau` 均使用当前接收采样单位。成形模式下 `[2;7.5]` chip 应报告 `[8;30]` 个四分之一 chip 样本；换算成 chip 需除以 `cfg.samplesPerChip`。两个 Finger 的相位分别为 `mod(tau1,4)` 与 `mod(tau2,4)`，不能先把整个流统一抽取到 chip 速率。

实现范围为采样网格上的分数 chip 时延，不包含任意非网格时延插值。默认最小峰间隔为 2 chip；本阶段验证不包含小于该间隔的近距离路径分辨能力。

## 波形与边界

IQ 扩频后在相邻 chip 之间插入三个零，再用同一组实 FIR 系数分别处理 I、Q。系数与[成形图示脚本](../pic/make_shaping_svg.py) 一致：镜像 24 个系数得到 48 抽头，再除以系数的二范数。接收端使用相同的对称系数；单个 FIR 时延为 23.5 样本，收发级联时延为 47 样本。

令 `N=chipsPerBatch`、`S=samplesPerChip`、`D=matchFilterGroupDelay`、`M=searchMaxDelaySamples`，关键接口为：

| 接口 | 字段 | 长度 |
| --- | --- | --- |
| 发端成形后 | `txSamples` | `N*S+D` |
| 两径及 AWGN 后 | `channelSamples` | `N*S+M+D` |
| 匹配滤波并补偿后 | `rxSamples` | `N*S+M` |
| Searcher 输出 | — | `rxSamples+6` |
| 导频估计输出 | — | `rxSamples+8` |

每批仍独立处理，边界按零延拓，非循环延迟。发端保留完整 FIR 尾部，信道保留群时延补偿所需样本；匹配滤波后删除开头 47 样本并保持 4 倍采样率，避免截掉最后一个 chip 的响应。Searcher 在所有样本时延上计算同步参考相关，各 Finger 按各自时延以步长 4 抽取，随后执行原有导频估计、PN/Walsh 解扩及 Rake 合并。

成形脉冲并非严格奈奎斯特脉冲，各抽样相位的信号功率不同。成形模式的 Searcher 对所有时延假设使用同一份四相位总能量归一化，避免逐相位分母将真正相关峰推到相邻样本；原模式的相关归一化保持原样。

## 噪声与幅度

复 AWGN 每个接收样本的方差沿用原模式：

`variance = trafficAmplitude^2 * chipRate / 9600 / 10^(EbNoDb/10)`。

I、Q 各占一半方差。单位能量 FIR 满足 `sum(abs(h).^2)=1`，匹配滤波后的噪声方差仍为该值，各 Finger 抽取也不改变方差，不能再乘或除以 4。级联脉冲中心抽样值同样为 1，因此期望 chip 幅度与原模式一致。

该 FIR 有残余 ISI，接收 chip 的逐点值不严格等于原 chip；整段波形均方功率也不能直接当作期望 chip 幅度。验证分别测量无噪声信号对原 chip 的复投影增益、含噪与无噪输出之差的噪声方差，并输出无噪声残余 chip 误差的 RMS 和最大值。

## 验证

```matlab
addpath('matlab/baseline');
verify_baseline;
clear cfg;
addpath('matlab/syncrake');
verify_syncrake;
report = verify_syncrake_shaping();
```

原有两个验证文件不修改。新增验证覆盖整 chip 两径、第二径增加 0.5 chip、其余两种 Finger 相位、复冲激与最后一个 chip 的尾部、47 样本群时延、固定 2 dB 的噪声与幅度标定，以及同一模型切回原模式。噪声与幅度误差容限为 3%；无噪声仿真要求逐位零误码并准确报告样本时延。验证结束后恢复调用者的基础工作区配置。
