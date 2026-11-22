# 接收机候选位宽表验证

## BER 测量口径

三种 9600 bit/s 工作点沿用 N3/N5，分别是 AWGN 2.512 dB、QS [2,7] 15.167 dB 和 QS [2,7.5] 15.184 dB。QS 径功率为 1 和 0.36，延迟单位为芯片采样间隔（每芯片四个样本）。每个 AWGN 分片有 5 帧预热和 200 帧计分。每个 QS 分片包含八层共 34 次独立通话，各层取样数为 2、3、4、6、7、5、4、3，每次通话包含 5 帧预热和 12 帧计分。按理论层概率加权通话 BER。

对每个候选和场景使用三种实现都有记录的分片。候选、较宽的 `wide_f1` 和 HW Float 配对使用同一批发射比特、热噪声和 QS 样本。HW Float 使用 F1 的 `hwFriendly=true, allFixed=false` 配置，保留相同的 AGC、Searcher 和导频处理算法。宽位参考优先复用同种子的 N3/N5 结果，再补算缺失分片。候选和宽位接收机使用 N3 的 MEX 路径。4800 和 2400 bit/s 的固定点译码调用原版 `vit_decode`，保留各速率的终止帧长度和码重复参数。

设 (x(B)) 为宽位参考曲线上 BER 等于 (B) 的等效 (E_b/N_0)。首先测候选相对宽位的损失 (x(B_w)-x(B_c))，再加实测宽位相对浮点偏移 (x(B_f)-x(B_w))。两项的 (B_w) 来自同一批配对样本，最终损失化简为 (x(B_f)-x(B_c))。置信区间按两项配对影响值之和计算，保留共享通话和曲线标定的协方差。区间半宽为影响值平方和的平方根乘以 1.959964。结果表分别列出宽位偏移及其区间，以便核查修正量。

9600 bit/s 的 AWGN 用 N3 在 2.10、2.30 和 2.70 dB 测得的宽位曲线在对数 BER 域分段插值，按独立分片估计计分和曲线锚点的影响值。相同分片 ID 的计分和锚点影响值相加，以计入配对协方差。QS 9600 沿用 N3/N5 的固定斜率 0.4472 dB⁻¹，按层对独立通话计算配对方差。QS 9600 区间以该斜率为条件。检查点使用 95% CI 半宽 ≤ 0.05 dB 和实测损失 < 0.4 dB 两项验收条件。区间跨越 0.4 dB 时单独记录。

## RTL 与面积口径

RTL 复用 H1 的窄表回归，覆盖 AWGN 9600 bit/s、2 dB 和 QS [2,7.5] 第 4 层，MATLAB 导出端取原版定点模型。每张表生成独立的 `link_width_pkg.svh` 并编译 Verilator。每张表比较 2 个用例、6 个输出帧、622,326 个 MF I/Q 样本、606 个 AGC 块、6 次 Searcher 决策、294 对瞬时和平均能量、8 条分配记录、2,304 个 hHat 符号、2,304 个 MRC 符号、2,304 个 Viterbi 输入码和 1,104 个载荷位。三个候选表在全部计数和边界值上均通过，最大 Searcher 决策时延 155 个时钟。MATLAB 参考样本和逐位比较日志见 [RTL 回归明细](../../results/link-verify/rtl/summary.csv)。

综合在 `cherry-server` 上运行 Yosys 0.33，使用 sky130 HD TT、25 °C、1.80 V。与 Rev 3 的主要对比使用扁平化 `rx_top`、`memory -nomap`、`dfflibmap` 和 `abc -fast`。逻辑为映射后的标准单元面积，存储为 Yosys 推断的 RAM 位数乘以 H2b 使用的 40.5346 µm²/bit。单独运行完整 RAM 映射，报告 FF 阵列实现面积。两种综合的面积差包括 RAM 展开引入的读写逻辑和联合优化变化。

逻辑按扁平化实例名或单元源位置归属模块。ABC 新生成的组合单元沿保留的网名和下游归属追踪，跨模块共享的单元面积平均分摊。模块面积属于归属估计，芯片总面积以 Yosys Liberty 统计为准。存储按推断 RAM 的实例前缀直接归属。误差统一定义为 `(综合口径面积 − 模型面积) / 模型面积`。

## 复现

在项目根目录运行。cherry 的独立工作目录为 `~/cdma-verify`。将 `matlab/` 和 `hardware/` 同步过去并在两台主机各运行一次 MEX 编译。已有 N3/N5 数据放在本机原结果目录，9600 bit/s AWGN 的区间计算需要 N3 的宽位边点。原始输出放在 [results/link-verify/](../../results/link-verify/)。

```sh
rsync -a matlab hardware cherry@192.168.0.100:cdma-verify/
matlab -singleCompThread -batch "addpath('matlab/link_verify'); verify_prepare_fast"
ssh cherry@192.168.0.100 'cd ~/cdma-verify && matlab -singleCompThread -batch "addpath('\''matlab/link_verify'\''); verify_prepare_fast"'

python3 hardware/link/verify/ber.py run --tables enum_best
python3 hardware/link/verify/ber.py run --tables greedy_best bisect_best enum_probe_int
python3 hardware/link/verify/ber.py summarize

hardware/link/tb/top/run_regression.sh --jobs 2 --build-jobs 2 --output results/link-verify/rtl \
  --table hardware/link/widths/search/enum_best.json \
  --table hardware/link/widths/search/greedy_best.json \
  --table hardware/link/widths/search/bisect_best.json

ssh cherry@192.168.0.100 'source ~/tools/env.sh && cd ~/cdma-verify &&
  for table in enum_best greedy_best bisect_best; do
    python3 hardware/link/verify/synthesis.py "hardware/link/widths/search/$table.json" || exit
  done'
```


## Round 2 (QS ≤ 0.15 dB)

第二轮使用 `hardware/link/widths/search/qs015/` 下的三张表，采用配对种子、wide fixed 参考和 HW Float 偏移修正。每个 AWGN 场景完成 65 个分片，每个 QS 场景完成 18 个分片。验收条件为 95% CI 半宽不超过 0.05 dB 且实测损失小于 0.4 dB。

### BER 结果

| 表 | 场景 | 模型预测 dB | 实测损失 dB | 实测 − 预测 dB | 95% CI 半宽 dB | 结论 |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| bisect_best | AWGN 9600 | 0.16583 | 0.22247 | +0.05664 | 0.04159 | 通过 |
| bisect_best | QS [2,7] | 0.14823 | 0.30755 | +0.15932 | 0.04305 | 通过 |
| bisect_best | QS [2,7.5] | 0.14985 | 0.26339 | +0.11354 | 0.03970 | 通过 |
| enum_best | AWGN 9600 | 0.16966 | 0.26330 | +0.09364 | 0.03929 | 通过 |
| enum_best | QS [2,7] | 0.14827 | 0.20518 | +0.05691 | 0.03030 | 通过 |
| enum_best | QS [2,7.5] | 0.14992 | 0.18093 | +0.03101 | 0.02542 | 通过 |
| greedy_best | AWGN 9600 | 0.23603 | 0.23987 | +0.00384 | 0.03877 | 通过 |
| greedy_best | QS [2,7] | 0.14811 | 0.29339 | +0.14528 | 0.04305 | 通过 |
| greedy_best | QS [2,7.5] | 0.14981 | 0.21972 | +0.06991 | 0.03229 | 通过 |

三张表均通过，最终表选择面积最小的 `bisect_best`，模型面积为 1,542,967 µm²。`enum_best` 的面积为 1,548,309 µm²，比最终表高约 0.35%，但 BER 余量更大。

第一轮路径错误记录如下。首次 table 1、2、3 结果分别读取了旧的 `hardware/link/widths/search/{bisect_best,enum_best,greedy_best}.json`，其 SHA-256 如下。其中首次 table 1 的 QS [2,7] 结果为 0.4103 ± 0.0410 dB。这些结果已被本节使用 QS015 表的结果取代。

| 文件 | SHA-256 | 用途 |
| --- | --- | --- |
| `search/bisect_best.json` | `e2e9fb68f4f824bd06212ffbbf94d237af95862e0e095f91894654dcbc147dc0` | 首次 table 1 |
| `search/enum_best.json` | `3cad6ea006465ba4f0c01d8829c0f6fc031c54c58e7276bac3794f511b077cba` | 首次 table 2 |
| `search/greedy_best.json` | `056d6555fa1220b352d206ce8b5fa118978c73435e5103f670d5b5ffdc5606de` | 首次 table 3 |

本轮 BER 使用的表文件 SHA-256 如下。

| 文件 | SHA-256 |
| --- | --- |
| `search/qs015/bisect_best.json` | `c773a139a23e9fe5ad9c488b12ddf68782f563f68d3f637609fec34486700744` |
| `search/qs015/enum_best.json` | `10e0314abdc201b8e8b4fbe8cc4fc13182bafd6f1b057b49eac2c917566ad17c` |
| `search/qs015/greedy_best.json` | `d4215324660eb201b8e8b4fbe8cc4fc13182bafd6f1b057b49eac2cbb93ca9ecbfd` |

### 最终表位宽

下表按信号流顺序列出最终表的节点。`I = W − F − 1`，步长为 `2^-F`。RTL module 表示该节点所属的实现模块。

| 节点 | [W,F] | I | 步长 | RTL module |
| --- | ---: | ---: | ---: | --- |
| `adc.out` | [7,5] | 1 | `2^-5` | `rx_top` |
| `agc.detector` | [9,2] | 6 | `2^-2` | `rx_agc` |
| `agc.sq` | [13,1] | 11 | `2^-1` | `rx_agc` |
| `agc.acc` | [13,1] | 11 | `2^-1` | `rx_agc` |
| `agc.threshLo` | [12,1] | 10 | `2^-1` | `rx_agc` |
| `agc.threshHi` | [13,1] | 11 | `2^-1` | `rx_agc` |
| `mf.input` | [8,5] | 2 | `2^-5` | `rx_mf` |
| `mf.coef` | [7,6] | 0 | `2^-6` | `rx_mf` |
| `mf.product` | [13,9] | 3 | `2^-9` | `rx_mf` |
| `mf.acc` | [13,9] | 3 | `2^-9` | `rx_mf` |
| `mf.out` | [8,5] | 2 | `2^-5` | `rx_mf` |
| `search.input` | [6,2] | 3 | `2^-2` | `rx_searcher` |
| `search.despread` | [7,2] | 4 | `2^-2` | `rx_searcher` |
| `search.cohAcc` | [14,2] | 11 | `2^-2` | `rx_searcher` |
| `search.cohScaled` | [6,3] | 2 | `2^-3` | `rx_searcher` |
| `search.sq` | [8,4] | 3 | `2^-4` | `rx_searcher` |
| `search.instEnergy` | [12,4] | 7 | `2^-4` | `rx_searcher` |
| `search.iirDiff` | [12,4] | 7 | `2^-4` | `rx_searcher` |
| `search.iirStep` | [12,4] | 7 | `2^-4` | `rx_searcher` |
| `search.avgEnergy` | [12,4] | 7 | `2^-4` | `rx_searcher` |
| `search.floorSum` | [9,4] | 4 | `2^-4` | `rx_searcher` |
| `finger.input` | [9,5] | 3 | `2^-5` | `rx_fingers` |
| `finger.despread` | [9,5] | 3 | `2^-5` | `rx_fingers` |
| `pilot.acc` | [12,5] | 6 | `2^-5` | `rx_pilot_ma` |
| `pilot.shift` | [11,9] | 1 | `2^-9` | `rx_pilot_ma` |
| `pilot.scaleCoef` | [25,23] | 1 | `2^-23` | `rx_pilot_ma` |
| `pilot.sym` | [5,4] | 0 | `2^-4` | `rx_pilot_ma` |
| `pilot.maAcc` | [9,4] | 4 | `2^-4` | `rx_pilot_ma` |
| `pilot.hHat` | [9,10] | -2 | `2^-10` | `rx_pilot_ma` |
| `rake.acc` | [11,5] | 5 | `2^-5` | `rx_mrc_deint` |
| `rake.shift` | [11,9] | 1 | `2^-9` | `rx_mrc_deint` |
| `rake.scaleCoef` | [25,23] | 1 | `2^-23` | `rx_mrc_deint` |
| `rake.sym` | [7,7] | -1 | `2^-7` | `rx_mrc_deint` |
| `rake.weighted` | [11,11] | -1 | `2^-11` | `rx_mrc_deint` |
| `rake.mrc` | [9,11] | -3 | `2^-11` | `rx_mrc_deint` |
| `rake.repAcc` | [8,10] | -3 | `2^-10` | `rx_mrc_deint` |
| `rake.soft` | [8,10] | -3 | `2^-10` | `rx_mrc_deint` |

AGC 参数为 `targetPower = 0.9892280132`、`stepDb = 0.5 dB`、`blockSamples = 1024`、增益范围 `[-24, 24] dB`。Viterbi 参数为 `q = 5`、`scale = 1`、`shift = 9`、`branchWidth = 6`、`metricWidth = 7`、`depth = 40`，归一化方式为 `minimum`。

### RTL、综合与速率检查

最终表生成了独立的 `link_width_pkg.svh` 并通过 Verilator 逐位回归。AWGN 9600 bit/s 用例 0 bit errors，QS [2,7.5] 第 4 层用例 25 bit errors，两个用例均 PASS，MF 样本 311,163，AGC 块 303，Searcher 决策 3 次，最大决策时延 155 个时钟。

扁平化 sky130 综合在 cherry-server 完成。模型面积为逻辑 199,001.67 µm²、存储 1,343,965.20 µm²、总计 1,542,966.86 µm²。`memory -nomap` 的逻辑面积为 206,175.24 µm²，较模型逻辑高 3.60%。完整 RAM 映射面积为 1,650,781.98 µm²，较模型总面积高 6.99%。

| RTL module | 模型逻辑 µm² | 模型存储 µm² | 模型总计 µm² | Yosys nomap 逻辑 µm² | Yosys mapped 总计 µm² |
| --- | ---: | ---: | ---: | ---: | ---: |
| `rx_pn_gen` | 10648.96 | 0.00 | 10648.96 | 10371.93 | 10389.40 |
| `rx_agc` | 7576.36 | 0.00 | 7576.36 | 7199.93 | 7332.51 |
| `rx_mf` | 57472.68 | 0.00 | 57472.68 | 56245.71 | 56216.90 |
| `rx_delay_buf` | 3159.63 | 62261.15 | 65420.78 | 2320.14 | 1228.43 |
| `rx_searcher` | 29339.61 | 134899.15 | 164238.76 | 31971.29 | 50650.20 |
| `rx_fingers` | 40675.50 | 0.00 | 40675.50 | 35401.45 | 51566.71 |
| `rx_pilot_ma` | 24377.64 | 354596.68 | 378974.32 | 21086.89 | 20044.60 |
| `rx_mrc_deint` | 12514.77 | 124522.29 | 137037.06 | 7937.20 | 7564.50 |
| `rx_viterbi` | 9646.70 | 667685.93 | 677332.63 | 12353.31 | 71442.02 |
| `rx_top_control` | 3589.80 | 0.00 | 3589.80 | 21287.40 | 1374346.71 |

4800 和 2400 bit/s 的 AWGN、QS [2,7]、QS [2,7.5] 三个延迟均通过 fixed 与 canonical 模型的六字段 bit-exact 检查。

±10 dB AGC 步进共 4,512 个块，两个转换段的收敛时间均为 18 块，即 3.75 ms。最终表的稳定增益为 −20 dB 和 −10 dB，wide 参考为 −19.5 dB 和 −9.5 dB。候选和 wide 的增益轨迹有 2,040 个块不同，候选记录 63 个错误、7,360 个测量位，wide 记录 17 个错误。
