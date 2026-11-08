# 阶段 1：浮点单径基线

## 结论

- 单径 AWGN、理想同步的浮点链路已经跑通，无噪声 768,000 位全部正确。
- **BER=1e-3 需要 Eb/N0 ≈ 3.11 dB**。它是后续所有阶段的起点对照（组 A）。
- 比卷积码理论界（2.19 dB）差约 0.9 dB，主要怀疑是每帧无尾零、截断译码造成的，尚未单独验证。

## 做了什么

这一阶段只验证“发端和收端的算法能否对上”，故意不做同步和多径：接收端直接知道定时、PN 相位和信道增益。

| 项目 | 配置 |
| --- | --- |
| 业务帧 | 20 ms，192 个业务位，无 CRC、无尾零（见[载荷决策](../decisions/02-baseline-payload.md)） |
| 批次 | 80 ms = 4 个业务帧，768 位，9.6 kbit/s |
| 卷积码 | K=9、R=1/2（753/561），每帧从零状态开始 |
| 交织 | 每帧 384 符号块交织 |
| Walsh | 导频 W0、同步 W32、业务 W1，长度 64 |
| 幅度 | 业务 1、导频 0.5、同步 0.25 |
| 扩频与调制 | I/Q 短 PN，QPSK，1 个样本/chip |
| 信道 | 单径 AWGN |
| 接收 | 理想同步，PN 解扩 → Walsh 相关 → 解交织 → 非量化 Viterbi（截断模式，回溯 40） |

## BER 曲线

扫描 −4~6 dB，步长 0.25 dB，每点 1000 批（768,000 位）。

![单径基线 BER](../pic/baseline-ber.png)

| Eb/N0（dB） | 0 | 1 | 2 | 3 | 4 | 5 | 6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| BER | 0.187 | 5.49e-2 | 7.85e-3 | 1.20e-3 | 2.64e-4 | 7.16e-5 | 1.69e-5 |

## 局限

- 只有 9.6 kbit/s；没有长码扰码、功控位、成形滤波，同步信道发送的是固定测试模式。
- 各 Eb/N0 点复用同一组噪声（只按比例缩放），点与点之间误码相关。两径阶段已修正这一点，基线未重跑。

## 复现与详细资料

```matlab
addpath('matlab/baseline');
verify_baseline;
results = run_baseline(1000);
```

- 详细设计与运行方法：[ai_docs/design/baseline-plan.md](../../ai_docs/design/baseline-plan.md)
- 序列与参数定义：[ai_docs/design/baseline-param.md](../../ai_docs/design/baseline-param.md)
- 41 点 BER 全表与验证项：[ai_docs/design/baseline-results.md](../../ai_docs/design/baseline-results.md)
