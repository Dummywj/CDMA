# 同步与两径 Rake 的 IS-95 成形模式

## 范围与入口

第一阶段实现模型和验证，第二阶段增加成形 BER 扫描与整 chip 定时消融。默认仍为每 chip 一个样本的矩形模式；`cfg.shaping=true` 启用每 chip 四个样本的 IS-95 成形模式。业务帧、编码、交织、导频估计与 Rake 合并公式沿用已有实现。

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

`build_syncrake` 将采样相关宽度写为 `cfg` 表达式，已保存的同一份模型可直接切换两种模式。修改生成器后执行 `build_syncrake` 并保存生成的 `syncrake.slx`。现有 `run_syncrake` 与 `diagnose_syncrake` 仍主动恢复原模式配置；第二阶段通过独立的 `run_syncrake_shaping` 扫描，不改变原入口的默认行为。

## 参数单位

| 字段 | 类型 | 单位与含义 |
| --- | --- | --- |
| `shaping` | 输入 | 默认 `false`；`true` 启用 48 抽头 IS-95 FIR |
| `forceIntegerChipTiming` | 输入 | 默认 `false`；为 `true` 时，导频估计和业务解扩两个 Finger 环节均将检测时延舍入至最近整 chip |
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

IQ 扩频后在相邻 chip 之间插入三个零，再用同一组实 FIR 系数分别处理 I、Q。系数与[成形图示脚本](../../docs/pic/make_shaping_svg.py) 一致：镜像 24 个系数得到 48 抽头，再除以系数的二范数。接收端使用相同的对称系数；单个 FIR 时延为 23.5 样本，收发级联时延为 47 样本。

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

## 第二阶段：实验设置

实验日期为 2026-11-04。五组均采用 192 位/帧、4 帧/批、9600 bit/s 业务速率，K=9、R=1/2 的 753/561 卷积码、逐帧零初态编码与截断软判决译码；没有 CRC、尾零或已知最终状态。扫描网格统一为 `-4:0.25:6`，共 41 点；每点 1000 批、4000 帧、768000 个业务位。三组成形扫描均保留目标批次数，没有降采样。

| 组别 | 波形与接收机 | 路径时延（chip） | Finger 定时 | 数据来源 |
| --- | --- | --- | --- | --- |
| A | 原矩形单径 AWGN、理想同步 | 单径 | 已知理想定时 | 复用 `results/baseline/ber.csv` |
| B | 原矩形两径 Rake | `[2;7]` | 1 sample/chip | 复用 `results/syncrake/ber.csv` |
| C | 4 倍采样 IS-95 成形两径 | `[2;7]` | 1/4 chip 网格 | 本次扫描 |
| D | 同 C，第二径增加 0.5 chip | `[2;7.5]` | 1/4 chip 网格 | 本次扫描 |
| D-int | 与 D 完全相同的信道 | `[2;7.5]` | 每个 Finger 舍入至最近整 chip | 本次扫描 |

B/C/D/D-int 的复路径增益均为 `[1;0.6*exp(1j*0.35)]`，名义路径系数平方和为 1.36；导频、同步、业务的幅度分别为 0.5、0.25、1。Eb/N0 按首径业务信息位能量定义，未将该名义两径功率归一化为 1，也不计入导频/同步支路额外能量。理想正交分支的 MRC 参照因此相对单径左移 `10*log10(1.36)=1.34 dB`；成形波形两条延迟副本并不正交，实际无噪声接收能量还包含相干交叉项，不能直接等同于 1.36，详见后面的审阅复核。

`audit_syncrake_shaping_reference` 对历史 `diagnostic.mat` 与当前各自初始化函数逐字段核对，涵盖载荷、速率、功率、编码网格、PN、Walsh、交织、种子和原 Rake 搜索参数，同时检查 CSV 的 41 点网格和每点 768000 位；检查通过，故不重跑或改写 A/B。A 保留其原始 `seed=20260927` 和跨 Eb/N0 复用噪声的历史约定；B/C/D/D-int 使用 `seed=20261018`，第 k 点的噪声偏移为 `k*100000`，每批再加批次索引。A 的种子约定与 B 不同，属于已有数据的比较边界，不能将 A/B 差异视为逐批配对实验。

C/D/D-int 的噪声种子规则与 B 相同，但原模式与成形模式的向量长度和滤波不同，不代表 B/C 共用同一份接收噪声样本。D 与 D-int 的发射数据、样本长度、信道、噪声和 Searcher 完全相同，能够进行逐批配对比较；汇总程序对二者全部搜索时延及锁定标志做严格一致性断言。

### 整 chip 定时开关

`cfg.forceIntegerChipTiming` 默认关闭，模型结构和 Searcher 均不改变。开启时，导频估计与业务 Rake 使用同一个舍入规则 `tauFinger=round(tauSearcher/4)*4`，保留 Searcher 的原始四分之一 chip 元数据，避免将检测精度与 Finger 执行精度混为一谈。半整数按 MATLAB 的正数四舍五入规则向上处理；无噪声 D-int 的 Searcher 输出 `[8;30]` 样本，两个 Finger 实际使用 `[8;32]` 样本，即 `[2;8]` chip。若自定义的搜索上界不是整 chip，舍入结果限制在已分配尾部内的最后一个整数 chip。

这个消融仅禁用 Finger 细定时，**不把 Searcher 的搜索网格改成整 chip**。当 Searcher 有噪声误差时，第二个 Finger 可能舍入到 7 或 8 chip；不能把 D-int 理解为始终固定选 8 chip。原模式每 chip 一个样本，开关不会改变结果。`verify_syncrake_integer_timing` 独立重算两个 Finger 的导频估计与软输出，验证它们都采用舍入时延，并检查原模式逐位一致。

### 扫描与复现

三组先分别运行 5 批、`[0 2 6]` dB 的冒烟测试，噪声偏移使用完整网格的第 `[17 25 41]` 点，而不是子网格的新序号；三个无噪声检查和冒烟扫描均通过。随后启动三个独立 `matlab -singleCompThread -batch` 进程。每个扫描函数自动将已保存的 `syncrake.slx` 复制到独立临时目录并在其中运行，避免模型文件和 Simulink 缓存锁竞争，退出时恢复工作目录及调用者配置。

在项目根目录用三个终端分别运行：

```bash
matlab -singleCompThread -batch "addpath('matlab/syncrake'); run_syncrake_shaping('C',1000,-4:0.25:6);"
matlab -singleCompThread -batch "addpath('matlab/syncrake'); run_syncrake_shaping('D',1000,-4:0.25:6);"
matlab -singleCompThread -batch "addpath('matlab/syncrake'); run_syncrake_shaping('D-int',1000,-4:0.25:6);"
```

全部结束后运行：

```matlab
addpath('matlab/syncrake');
audit_syncrake_shaping_reference;
diagnose_syncrake_shaping_reference(1000,[-4 0 2 4 6]);
compare_syncrake_shaping;
clear cfg;
verify_syncrake;
report = verify_syncrake_shaping();
verify_syncrake_integer_timing;
```

每组目录 `results/syncrake-shaping/<case>/` 包含相同七列格式的 `ber.csv`、`ber.png`、`timing.csv`、逐批统计及配置 `sweep.mat`。CSV 在每个 Eb/N0 点完成后写入；`timing.csv` 额外记录搜索时延精度、实际 Finger 精度、逐批 BER 标准误与每点耗时。根目录的 `comparison.csv`、`comparison.png`、`paired-timing-penalty.csv` 提供五组汇总与 D/D-int 配对比较；文档图为 `docs/pic/syncrake-shaping-ber.png`（复制自 `comparison.png`）。

### 统计口径

BER=1e-3 的 Eb/N0 由相邻实测点在 `log10(BER)` 上线性插值，不将理论曲线拟合到实测结果。固定 Eb/N0 的 BER 直接取 CSV，不做平滑或强制单调化。零错误点保留原始计数 0，在对数对照图中留空，不替换为 `0.5/N`。

Searcher 的“精确时延率”要求两条排序后的检测时延同时等于信道真值；“±1/4 chip 内”要求两条误差均不超过 0.25 chip（成形模式下即一个接收样本）；MAE 是所有批次、两个路径的平均绝对误差，单位为 chip，包含失锁及单 Finger 回退。锁定率只说明最强峰超过门限，不保证第二径正确。D-int 另列实际 Finger 时延误差，其 Searcher 统计仍与 D 相同。

A 为理想同步，不含 Searcher，因此锁定率和捕获误差记为不适用；已知定时误差为 0。B 的 BER 直接复用存档，另用 `diagnose_syncrake_shaping_reference` 在 `[-4 0 2 4 6]` dB、同一套 1000 批与种子上仅重放发端、信道和 Searcher，不重新译码或改写 BER；得到的锁定次数与存档逐点完全一致，输出为 `B-timing.csv`。因此这里 B/C/D/D-int 的时延准确率使用一致的每点 1000 批口径，不混用原来每点 100 批的诊断结果。

每点有 1000 个独立批次，报告 `SE=std(每批错误位数/768)/sqrt(1000)` 及截断在 `[0,1]` 内的 `BER±1.96*SE`，以保留同批译码错误的相关性；D/D-int 的差值采用同批 BER 差的标准误。它们是正态近似区间，不是低错误数下的精确覆盖保证。若假定 768000 位相互独立，在 BER 约 1e-3 时名义 95% 相对半宽约为 7.1%，而突发译码错误可能使实际区间更宽；应优先参考逐批统计。高 Eb/N0 只有极少错误或零错误时，不能把退化为零的样本标准误理解为确定无误码。

## 第二阶段结果

在 BER=1e-3 处，C 比 B 高 **0.102 dB**；D-int 比 D 高 **0.281 dB**，即当前 1/4 chip 选相位接收机相对整 chip Finger 量化取得约 0.28 dB 的门限收益。门限是有限样本曲线的插值点估计，以下按两位小数展示，不能据此宣称同等精度的统计置信度。

![五组 BER 与理想理论参照](../../docs/pic/syncrake-shaping-ber.png)

| 组别 | BER=1e-3 所需 Eb/N0（dB） | BER（0 dB） | BER（1 dB） | BER（2 dB） | BER（4 dB） | BER（6 dB） |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| A | 3.11 | 0.1872 | 0.05489 | 0.007845 | 0.0002643 | 1.693e-05 |
| B | 2.14 | 0.07704 | 0.01011 | 0.001353 | 6.641e-05 | 2.604e-06 |
| C | 2.24 | 0.07236 | 0.01192 | 0.001465 | 6.12e-05 | 0（未观测） |
| D | 2.76 | 0.1548 | 0.04009 | 0.005017 | 0.0001133 | 1.302e-06 |
| D-int | 3.04 | 0.1966 | 0.05636 | 0.007755 | 0.0002448 | 1.953e-05 |

完整汇总见 [comparison.csv](../../results/syncrake-shaping/comparison.csv)，PNG 见 [comparison.png](../../results/syncrake-shaping/comparison.png)。6 dB 的错误位数依次为 A=13、B=2、C=0、D=1、D-int=15，每组分母均为 768000；少量错误的排序不宜解释为稳定的高信噪比性能优势。C 的零计数只表示本次未观测到错误；若额外假定各位独立，其 95% 单侧二项上限为 3.9e-06，但卷积译码错误相关，不能把该名义上限当作严格的真实覆盖保证。

### 2 dB 的统计不确定性

| 组别 | 错误位数 / 768000 | BER | 逐批近似 95% 区间 |
| --- | ---: | ---: | --- |
| C | 1125 | 0.0014648 | [0.0011563, 0.0017734] |
| D | 3853 | 0.0050169 | [0.0042694, 0.0057645] |
| D-int | 5956 | 0.0077552 | [0.0070125, 0.0084979] |

按同批数据配对，2 dB 的 D-int−D BER 差为 **0.0027383**，近似 95% 区间为 **[0.0022049, 0.0032717]**；区间不含 0。完整逐点配对统计见 [paired-timing-penalty.csv](../../results/syncrake-shaping/paired-timing-penalty.csv)。

### Searcher 与 Finger 精度

每个实测单元均使用 1000 批；下表的两径精确率和 ±1/4 chip 内比例均要求两条路径同时满足条件。A 没有 Searcher，已知理想 Finger 定时误差为 0。

| 组别 | Eb/N0（dB） | 锁定率 | 双径精确率 | 双径 ±1/4 chip 内 | Searcher MAE（chip） | 实际 Finger MAE（chip） |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| A | 全部 | 不适用 | 不适用 | 不适用 | 不适用 | 0 |
| B | 2 | 100.0% | 95.1% | 95.1% | 0.1225 | 0.1225 |
| B | 4 | 100.0% | 99.8% | 99.8% | 0.0050 | 0.0050 |
| B | 6 | 100.0% | 100.0% | 100.0% | 0.0000 | 0.0000 |
| C | 2 | 100.0% | 44.8% | 90.0% | 0.3081 | 0.3081 |
| C | 4 | 100.0% | 49.0% | 99.1% | 0.0856 | 0.0856 |
| C | 6 | 100.0% | 50.2% | 100.0% | 0.0624 | 0.0624 |
| D | 2 | 100.0% | 57.1% | 79.2% | 0.5904 | 0.5904 |
| D | 4 | 100.0% | 78.5% | 95.3% | 0.1505 | 0.1505 |
| D | 6 | 100.0% | 86.8% | 99.3% | 0.0349 | 0.0349 |
| D-int | 2 | 100.0% | 57.1% | 79.2% | 0.5904 | 0.7600 |
| D-int | 4 | 100.0% | 78.5% | 95.3% | 0.1505 | 0.3675 |
| D-int | 6 | 100.0% | 86.8% | 99.3% | 0.0349 | 0.2675 |

低信噪比 −4 dB 的锁定率分别为 B=82.9%、C=78.4%、D/D-int=76.0%，没有把全网格锁定率写成 100%。D 与 D-int 的全部 41000 批搜索时延及锁定标志严格相同；D-int 的实际 Finger 双径精确率始终为 0，因为 7.5 chip 真值无法被整数 chip 表示，这是消融定义的结果，不代表 Searcher 在所有批次都失败。

### 运行耗时

冒烟测试后用后两个点的平均单批耗时保守外推，三进程并行墙钟预计约 7071 秒（1.96 小时），低于 6 小时预算，因此保持每点 1000 批；估算保存在 runtime-estimate.json。实际三组均以退出码 0 结束：

| 组别 | 41 点仿真耗时合计（秒） | 单点耗时中位数（秒） | MATLAB 进程墙钟（秒） |
| --- | ---: | ---: | ---: |
| C | 3589.1 | 85.4 | 3617.9 |
| D | 4305.2 | 106.0 | 4333.1 |
| D-int | 4985.6 | 123.2 | 5012.9 |

三进程合计墙钟为 **5012.9 秒（83.55 分钟）**，不是把三组进程时间相加。单点计时覆盖该点模型仿真及统计；进程墙钟还包括启动、无噪声检查、文件写入及绘图。B 的额外 Searcher 诊断耗时 139.7 秒，与主扫描并行执行，未重跑 A/B BER；历史 A/B 的硬件环境不同，未用于本次运行速度比较。三组成形扫描共计 94464000 个业务位。

## 机理与边界

### C 与 B：成形不应产生虚假的 6 dB 增益或损失

两者的首径信息位 Eb/N0、业务幅度和路径系数平方和相同，但不能据此断言两径波形叠加后的总能量相同。单位能量收发 FIR 的级联中心抽样值为 1，接收匹配滤波后的复噪声方差等于原 chip 域方差，四倍采样只增加样本数，不额外增加四倍业务能量。若在当前离散能量约定下再次对噪声方差乘/除以 4，会人为引入约 6.02 dB 的偏移。最终验证同时检查信号投影增益及噪声方差，不能仅凭波形平均功率判断 Eb/N0 是否一致。

该 IS-95 FIR 并非严格奈奎斯特脉冲；整 chip 抽样的非中心脉冲能量为 **−16.445 dB**，因此 C 的接收 chip 与 B 不会逐点相等。同时，匹配滤波将白噪声变为相关噪声：边际方差保持不变，但时域协方差由 FIR 自相关决定，不能认为抽取后的所有噪声样本独立。残余 ISI、路径波形相干叠加、导频估计和复合相关峰偏移共同影响结果；本实验没有逐项关闭这些机制来测量 BER，因此不能把 C/B 的全部差异直接换算为“ISI 损失”。

实测 C 在 2 dB 为 1125/768000、B 为 1039/768000；C 的逐批近似 95% 区间为 `[1.156e-3,1.773e-3]`，包含 B 的点估计。3 dB 的错误位数分别为 157 与 156。BER=1e-3 的插值门限只相差约 0.10 dB，说明在当前噪声与信道条件下，两条曲线总体接近；不能据此宣称成形无任何损失，也不能将这一小差值认定为显著的纯滤波损失。

成形模式存在相邻 1/4 chip 的选峰偏移，而 B 的候选网格只有整数 chip，因此“检测时延完全等于真值”的比例不可脱离网格分辨率直接比较。C 的偏移不是笼统的随机相位抖动：强径旁瓣与弱径主瓣相干叠加，使弱径真实样本与提前一个样本几乎等高，甚至无噪声时也可选中提前点，定量证据见下一节。仍应同时看 ±1/4 chip 内比例、粗大时延误差、回退行为和 BER；不能因复合峰偏移有物理原因，就把它改记为正确的物理径时延。C 在 2 dB 虽只有 44.8% 的批次双径时延完全正确，但 90.0% 的批次双径误差均在 1/4 chip 内；小相位误差与漏掉第二径对业务恢复的影响不同。

### D 与 D-int：隔离 Finger 细定时的作用

D/D-int 只改变两个 Finger 的选相位，信道、噪声、同步锁定和搜索时延逐批完全相同。因此二者的 BER 差异可以解释为当前接收机启用/禁用细定时的净效果，不能归因于另一份噪声样本或不同的 Searcher。D-int 还会把第一径的相邻相位搜索误差舍入回整数点，这可能有利于第一径；测得的是两个 Finger 的整体净差，而不是仅第二径幅度损失。

对真实 7.5 chip 第二径，最近整数点有 0.5 chip 偏差。由同一组 FIR 系数计算，级联脉冲在半 chip 偏移处的幅度约为 `0.628765`，对应该径期望信号功率约下降 4.03 dB。若只计期望信号幅度、假定第一径完美且忽略 ISI、相关噪声和搜索误差，两径可用功率由 `1+0.6^2` 降至 `1+0.6^2*0.628765^2`，约损失 0.76 dB；这是机理参照，**不是本实现 BER 曲线必须平移的数值**。

D 与 C 的差异还包含相干接收能量、搜索峰形及漏检变化。例如 0 dB 时，两者精确双径时延率同为 32.9%，但 ±1/4 chip 内比例分别为 53.2% 与 71.9%，D 的平均时延误差也更大；锁定率接近 100% 并不能说明第二径已可靠恢复。仅比较 D/C，不能隔离 Finger 量化损失；这正是保留同信道 D-int 对照的原因。

## 审阅复核：C 的相邻样本偏移

复核结论是**复合相关峰的真实偏移与当前贪心选峰器的局限，没有发现收发 FIR 半样本错位、真值单位错误、逐相位归一化或最小峰间隔实现错误**。因此本次不修改核心模型、Searcher 或物理径真值，不重跑或改写已有的 1000 批 BER 扫描；上面的 A/B/C/D/D-int 表和 BER 图数值保持不变。新增诊断逐批重现 C、D 在 6 dB 的全部 1000 组存档时延，并与各自前三批真实 SLX 输出完全一致。D-int 的 Searcher 与 D 相同，既有 41000 批一致性断言仍适用。

### 定位到哪条径、哪个方向

| 6 dB、每组 1000 批 | 第一径正确 | 第一径晚 1 样本 | 第二径正确 | 第二径早 1 样本 | 第二径晚 1 样本 | 第二径回退到第一径 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| C | 997 | 3 | 504 | 496 | 0 | 0 |
| D | 1000 | 0 | 868 | 120 | 5 | 7 |

一个接收样本为 1/4 chip。C 的第二径主要在 **28 与 27 样本**之间选择，并非全链路统一偏移；有一个批次两条径同时出错，故双径精确率为 502/1000。D 的第二径主要在 30 与 29 样本之间选择，另有 7 批回退到 8 样本。完整 2/4/6 dB 方向直方图见 [archived-delay-errors.csv](../../results/syncrake-shaping/review-timing/archived-delay-errors.csv)。

### 单径对齐正确，复合峰却可能偏移

令 `q[k]` 为收发 FIR 级联脉冲，以其中心为 `k=0`；实测 `q[0]=1`、`q[±1]=0.897752919`。单个 FIR 的 23.5 样本延迟相加恰为 **47 样本**，补偿后单独强径、单独弱径的同步相关峰分别严格位于 C 的 `[8,28]` 与 D 的 `[8,30]`，没有半个接收样本的残余偏移。

长同步参考能压低不同 chip 的相关旁瓣，但**同一同步波形的两条延迟副本会相干叠加**，强径在弱径位置的脉冲旁瓣不会随参考长度自动消失。若暂忽略参考的非零 chip 时移自相关，复相关近似为

`z(τ) ≈ h1*q[τ-d1] + h2*q[τ-d2]`。

C 两径相隔 20 样本，有 `q[19]=0.105737580`、`q[20]=0.039851773`；弱径单独从真值移到早一个样本本应减少约 `0.6*(1-q[1])=0.061348249`，但强径贡献增加约 **0.065885806**，与其量级相当，经过复相位叠加后几乎抵消。D 两径相隔 22 样本，`q[21]=-0.026371001`、`q[22]=-0.068017699`，抵消程度不同。只用这些脉冲值，C 弱径早/真值的复合幅度约为 `0.639008/0.637582`；D 为 `0.513959/0.536613`。

诊断进一步使用实际有限同步参考 `s[n]`（包含 PN、同步幅度和零边界）计算

`A[l] = sum_n(s[n-l]*conj(s[n]))/E_s`，`E_s=sum_n|s[n]|²=6144`，

`z_sync(τ) = sum_p h_p * sum_l A[l]*q[τ-d_p+4*l]`。

它与发端 FIR→实际两径→接收 FIR→相关计算的全部 49 个候选值最大差分别仅 **6.66e-16（C）/4.44e-16（D）**。因此不是仅靠近似曲线解释结果；包括有限参考的精确预测也重现了峰形。

| 仅同步支路、无噪声 | 早 1 样本的复合幅度 | 真值样本的复合幅度 | 早 − 真值 | 强径在早/真值处的实部贡献 |
| --- | ---: | ---: | ---: | --- |
| C | 0.638864156 | 0.638095874 | +0.000768281 | +0.104763501 / +0.039056617 |
| D | 0.515532385 | 0.539173668 | −0.023641282 | −0.026603708 / −0.067530821 |

同步加导频、尚未加入业务时，早−真值的幅度差为 C 的 **−0.001142038** 与 D 的 **−0.027562621**。业务支路带来逐批变化的相关残差；全部支路下 1000 批无噪声相关差的均值/标准差为 C 的 **−0.0012071 / 0.0047628**、D 的 **−0.0274471 / 0.0044164**。C 有 412/1000 批的无噪声局部相关幅度已是早样本更大；这项统计来自同一批次的去噪相关，不等同于对全部 1000 批重新执行无噪声 Searcher 的全局选峰计数。

![单径、两径、无噪声及逐批 6 dB 相关轮廓](../../docs/pic/syncrake-peak-bias.png)

图中每条径显示真值附近 ±2 个接收样本；C 选取批次 0（双径正确）与 2（弱径提前），D 选取批次 1 与 0，批次号从 0 起。全部 2600 个批次条件组合的两径局部复相关、无噪声相关、噪声及业务残差均保存在 [batch-profiles.csv](../../results/syncrake-shaping/review-timing/batch-profiles.csv)，不只保留图中示例；相应全局选峰及误差见 [batch-decisions.csv](../../results/syncrake-shaping/review-timing/batch-decisions.csv)，确定性分量的完整 49 点曲线见 [components.csv](../../results/syncrake-shaping/review-timing/components.csv)。

### 为什么 98304-chip 窗口仍会近似抛硬币

6 dB 的复 AWGN 样本方差是 `128/10^0.6=32.152`，而同步参考的能量是 `0.25²*98304=6144`。相邻候选相关噪声高度相关，不能用两个独立噪声方差相加；忽略非零 chip 自相关且两处相位相近时，径向幅度差的噪声标准差近似为

`sigma_delta ≈ sqrt((32.152/6144)*(1-q[1])) ≈ 0.0231`。

诊断用实际 `A[l]` 和两个无噪声相关值的相位计算协方差，C 的标准差预测为 **0.0232003**，实测 **0.0232130**；D 为 **0.0231672** 与 **0.0225614**。这里实测量是噪声在各自无噪声相关相位上的径向投影之差，幅度非线性的高阶项另体现在最终选峰结果中。C 的净峰顶优势约 0.0012，远小于噪声差标准差；将逐批干扰和噪声近似为高斯，预测早样本胜出的概率约 **48.0%**，实测弱径早一格为 **49.6%**。D 的净优势约 0.02745，预测约 **12.2%**，实测 **12.0%**。这解释了“单独脉冲相邻采样低于中心”为何不足以排除两径中的相邻样本错误。

### 无噪声与极高信噪比对照

| 组别 | 条件 | 批次数 | 双径精确率 | 第一径精确率 | 第二径早 1 样本 |
| --- | --- | ---: | ---: | ---: | ---: |
| C | 无噪声 | 100 | 65.0% | 100.0% | 35.0% |
| C | 6 dB | 1000 | 50.2% | 99.7% | 49.6% |
| C | 30 dB | 100 | 68.0% | 100.0% | 32.0% |
| C | 60 dB | 100 | 66.0% | 100.0% | 34.0% |
| D | 无噪声 | 100 | 100.0% | 100.0% | 0.0% |
| D | 6 dB | 1000 | 86.8% | 100.0% | 12.0% |
| D | 30 dB | 100 | 100.0% | 100.0% | 0.0% |
| D | 60 dB | 100 | 100.0% | 100.0% | 0.0% |

无噪声/30/60 dB 使用相同的前 100 批载荷；诊断刻意复用完整扫描第 41 点的基础高斯噪声并缩放强度，以隔离 SNR，不是新增 BER 扫描的跨点种子约定。C 在 60 dB 的径向噪声差标准差仅 **4.17e-5**，比约 **0.00475** 的逐批无噪声相关差变化小两个数量级，仍有 34/100 批提前，接近完全无噪声的 35/100。第一阶段两批无噪声验证通过，仅表示那两个固定载荷通过；不能外推为所有载荷的物理径定时必然正确。此处 100 批与 1000 批子集不同，也不把 65% 当成精确的渐近正确率。

Searcher 成形分支的归一化分母是所有候选共用的正数，诊断直接用未做该归一化的相关幅度选峰，得到相同排序及峰/底比；C 的候选 27、28 距强径 8 分别为 19、20 样本，都大于最小间隔 8，不存在只有一侧被排除的问题。单径对齐、精确卷积预测、统一归一化和候选掩码共同排除了本次提出的实现错位假设；当前接收机的物理径时延估计偏差仍如实保留在指标中。

### D/C 的约 0.52 dB 差异还包含相干能量变化

**后续 Searcher 实验修正归因**：C/D 接收能量差 0.383824 dB 的测量仍成立，但它与旧 BER 门限差 0.520262 dB 数值接近，不能证明前者解释了后者的大部分。保持各自信道及噪声不变，换成导频分段能量 Searcher 后，C、D 门限分别改善约 0.321、0.562 dB，D−C 缩小为约 0.279 dB；2 dB 的弱径回退率分别从 10.0%/20.4% 降至 0%/1.0%。因此旧差距含有显著且信道相关的捕获影响，既不能全归于细定时，也不能主要归于能量。详细的 0–3 dB 精确率、范围率、回退、错候选及 B 对比见 [硬件友好 Searcher 的重新归因](searcher-hw.md#重新审视-dc-与无成形-b-的差距)；本节原有能量测量保留，作为物理机制参照而非 BER 因果分解。

令 `x` 为无噪声发端复成形波形，`rho_x(Δ)=sum_n x[n]*conj(x[n-Δ])/sum_n|x[n]|²`。两径叠加后的接收能量增益为

`G = |h1|²+|h2|²+2*Re(h1*conj(h2)*rho_x(Δ))`。

当 Δ 从 20 改为 22 样本，脉冲相关从正转负，C 的交叉项主要相长、D 主要相消。按全部支路、同一 1000 批载荷，在加噪声和接收 MF 之前直接测量 `sum|y_clean|²/sum|x|²`，C 为 **1.4050559**、D 为 **1.2862079**，相差 **0.383824 dB**；两组路径系数平方和仍都是 1.36，发端 Eb/N0 与噪声标定也未改变。这一物理能量差与 D−C 的 **0.520262 dB** BER 门限差处于同一量级，是不能把两组视作“只改变网格相位、有效 SNR 完全相同”的定量证据；并非严格的 BER 损失分解，接收机偏差、路径间干扰与弱径门限回退也有贡献。例如 2 dB 弱径回退到第一径附近的比例约为 C 的 10.0% 与 D 的 20.4%，尽管 D 的双径精确率反而较高。

诊断汇总见 [summary.csv](../../results/syncrake-shaping/review-timing/summary.csv) 和 [mechanism.csv](../../results/syncrake-shaping/review-timing/mechanism.csv)。若未来目标是无偏地恢复物理射线时延，需要评估联合多径拟合或强径抵消；给所有检测结果补固定半样本偏移既不符合单径证据，也不能解决这种依赖路径间隔、相位和业务载荷的复合峰偏移。

### 复核复现

已有 C/D 扫描产物存在时，在项目根目录执行：

```matlab
addpath('matlab/syncrake');
diagnose_syncrake_peak_bias;
plot_syncrake_peak_bias;
clear cfg;
verify_syncrake;
report = verify_syncrake_shaping();
verify_syncrake_integer_timing;
```

新增入口只写 `results/syncrake-shaping/review-timing/` 与诊断 SVG，不改写 BER CSV、既有比较图或核心算法。完整复核报告、运行日志、结构化数据与再次验证日志保存在该目录；这里的额外实验规模是 2600 个批次条件组合，没有声称重新完成三组全网格 BER 扫描。

## 适用范围

- D 使用半 chip 偏移，证明的是四相位接收机相对整 chip 量化的作用；它没有单独比较 1/4 chip 与 1/2 chip 网格，不能据此声称 1/4 chip 网格优于 1/2 chip 网格。第一阶段对 `[2.25;7.75]` chip 的无噪声验证覆盖其余相位，但没有提供该信道的 BER 扫描。
- 信道为固定复增益的静态两径 AWGN，无瑞利衰落、频偏、采样钟漂移、移动多普勒或连续跟踪环；路径间隔大于 2 chip，未验证近距离路径分辨能力。
- 每批独立、边界零延拓，包含有限帧长与无尾零截断 Viterbi 的影响；不代表连续标准 IS-95/IS-2000 消息链路、定点实现或硬件互通性能。
- 理论曲线复用 [`compare_ber_theory`](../../matlab/syncrake/compare_ber_theory.m) 的前 8 项距离谱软判决并联上界及理想 MRC 平移，假设理想定时与信道信息；它们是参照，不是对当前有限帧、残余 ISI、相关噪声和捕获误差实现的严格性能保证。
- A 保留旧种子及跨点相关噪声；B/C 的噪声样本因采样率与向量长度不同也不逐批配对。只有 D/D-int 的差异使用严格配对统计。
- 高信噪比处错误数有限，曲线轻微非单调和相邻点抖动可能是 Monte Carlo 波动；零误码点与少量错误不能证明不存在误码平台，也不能支撑精确到 0.01 dB 的统计结论。

## 最终验证

全量扫描和比较图完成后，重新运行原模式与成形模式的指定验证，并执行新增整 chip 定时验证，全部通过；原有两个验证文件未修改。比较脚本还核对了逐批错误数与 CSV 总数、三组冒烟/全量网格种子一致性，以及 D/D-int 的全量 Searcher 一致性；五个新增 MATLAB 入口均通过 Code Analyzer（0 条问题）。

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

完整日志和结构化噪声/幅度/ISI 检查位于 `results/syncrake-shaping/verification.log` 与 `verification_report.mat`；A/B/theory CSV 的 SHA-256 校验保持不变。

本次相关峰审阅复核结束后再次运行上述三个验证，全部通过，原有验证文件未修改；新增两个诊断/绘图入口的 Code Analyzer 均为 0 条问题。新日志为 [review-timing/verification.log](../../results/syncrake-shaping/review-timing/verification.log)，末尾为：

```text
diagnose_syncrake_peak_bias: 0 issues
plot_syncrake_peak_bias: 0 issues
All timing-review verification checks passed.
```

该回归验证与新增的 2600 批峰形诊断用途不同：前者检查固定验收载荷、冲激、能量及开关行为，后者揭示跨载荷的复合峰偏移；不能用前者的两批无噪声成功覆盖或否定后者的统计结果。
