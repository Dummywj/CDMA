# 阶段 3：4 倍过采样与 IS-95 成形滤波

## 结论

- 链路改为每 chip 4 个样本，发端加 IS-95 48 抽头成形 FIR，收端加同系数匹配滤波，Searcher 和 Finger 可以按 1/4 chip 选相位。
- **整 chip 两径（C）BER=1e-3 需要 2.24 dB**，与未成形的 B（2.14 dB）只差 0.1 dB：成形本身没有带来明显损失。
- **半 chip 两径（D）需要 2.76 dB**。若把 Finger 强制舍入到整 chip（D-int），需要 3.04 dB，说明 1/4 chip 细定时带来约 **0.28 dB** 收益。
- D 比 C 差约 0.5 dB，后来查明主要原因是 **原 Searcher 漏掉弱径**，由阶段 4 的硬件 Searcher 解决。

## 为什么要过采样和成形

![加入过采样与成形滤波的链路图](../pic/cdma-link-filter.png)

一句话因果链：**规范要求发射频谱限制在约 ±740 kHz 内** → 而每 chip 1 个样本只能表示 ±614.4 kHz，过渡带会混叠 → 所以需要过采样（取 4 倍，4.9152 MHz）→ 只插零会留下很高的镜像旁瓣 → 用成形 FIR 低通把它们滤掉。

740 kHz 不是信道带宽，而是 IS-2000-2-A 基带滤波器模板的阻带边缘（通带 590 kHz，阻带 740 kHz）。

![成形滤波时域四阶段](../pic/shaping-time.png)

时域上：chip 样本插 3 个零后，经 FIR 变成平滑的波形，相邻 chip 的脉冲互相重叠；匹配滤波后在整 chip 位置抽样，大部分重叠被抵消，残余码间干扰约 −16.4 dB。

![成形滤波频域对比](../pic/shaping-freq.png)

频域上：仅插零时镜像谱完整保留；方波的旁瓣衰减很慢；IS-95 FIR 的频谱落在规范模板内。

![成形脉冲与收发级联](../pic/shaping-pulse.png)

收发两级 FIR 共延迟 47 个样本（约 11.75 chip），接收端需要扣除这一延迟。

## 对照实验

| 组别 | 波形 | 路径时延（chip） | Finger 定时 |
| --- | --- | --- | --- |
| A | 单径基线，理想同步 | — | 理想 |
| B | 原矩形两径 Rake（阶段 2） | 2, 7 | 整 chip |
| C | 成形两径 | 2, 7 | 1/4 chip |
| D | 成形两径，第 2 径偏半 chip | 2, 7.5 | 1/4 chip |
| D-int | 与 D 完全相同 | 2, 7.5 | 强制舍入到整 chip |

D 和 D-int 的数据、噪声、Searcher 结果逐批完全相同，只差 Finger 定时，二者可以严格配对比较。

![五组 BER 与理论参照](../pic/syncrake-shaping-ber.png)

| 组别 | BER=1e-3 所需 Eb/N0（dB） | BER @ 2 dB |
| --- | ---: | ---: |
| A | 3.11 | 7.85e-3 |
| B | 2.14 | 1.35e-3 |
| C | 2.24 | 1.46e-3 |
| D | 2.76 | 5.02e-3 |
| D-int | 3.04 | 7.76e-3 |

每点 1000 批（768,000 位）。2 dB 处 D-int − D 的配对 BER 差为 2.7e-3，95% 区间 [2.2e-3, 3.3e-3]，不含 0，细定时收益是显著的。

## 一个“看起来像 bug”的现象

C 组的弱径（7 chip）只有约 50% 的批次时延完全正确，其余几乎都提前了 1 个样本（1/4 chip），在无噪声时也会出现。

![两径相关峰偏移诊断](../pic/syncrake-peak-bias.png)

原因是强径相关峰的旁瓣和弱径主瓣相干叠加，把弱径真实位置和提前一个样本的位置“抬”到几乎一样高（相差约 0.1%），于是由噪声决定选哪个。这是多径信号本身的物理现象，不是实现错误。它的影响很小：90% 以上的批次两条径误差都在 1/4 chip 以内。

## 局限

- 静态两径、固定增益，没有衰落、频偏、采样钟漂移；路径间隔 ≥ 2 chip。
- D 只验证了半 chip 偏移，没有单独比较 1/4 chip 与 1/2 chip 网格的优劣。

## 复现与详细资料

```bash
matlab -singleCompThread -batch "addpath('matlab/syncrake'); run_syncrake_shaping('C',1000,-4:0.25:6);"
# D、D-int 同理，三组可并行；完成后运行 compare_syncrake_shaping
```

- 参数、实验设置、统计口径与全部表格：[ai_docs/design/syncrake-shaping.md](../../ai_docs/design/syncrake-shaping.md)
- 相关峰偏移复核报告：[ai_docs/reports/shaping-review-timing.md](../../ai_docs/reports/shaping-review-timing.md)
