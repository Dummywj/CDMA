# 接收机位宽贪心搜索

N5 噪声模型下，0.28 dB 预算的最小预测面积为 **1,440,215.21 µm²**，相对宽表的 6,440,281.14 µm² 减少 **77.64%**。AWGN 9600、QS [2,7]、QS [2,7.5] 的预测损失分别为 **0.27930、0.34398、0.34529 dB**。六张参数各异的候选在模型输出精度下并列，面积由 184,129.02 µm² 逻辑和 1,256,086.18 µm² 存储组成，存储为 30,988 bit。

## 面积–损失预算曲线

| AWGN 预算（dB） | 边际贪心面积（µm²） | 局部改进后面积（µm²） | AWGN 9600（dB） | QS [2,7]（dB） | QS [2,7.5]（dB） | 回溯深度 |
| --- | --- | --- | --- | --- | --- | --- |
| 0.18 | 1,708,862.62 | 1,657,156.35 | 0.17960 | 0.21420 | 0.21546 | 40 |
| 0.23 | 1,667,031.43 | 1,464,975.36 | 0.22967 | 0.29923 | 0.30010 | 40 |
| 0.28 | 1,650,707.23 | 1,440,215.21 | 0.27930 | 0.34398 | 0.34529 | 39 |

## 0.28 dB 预算下排名前六的候选

| 位宽表 | 总面积（µm²） | AWGN 9600（dB） | QS [2,7]（dB） | QS [2,7.5]（dB） | AGC 目标功率 | Viterbi q / shift / branchWidth / metricWidth / depth |
| --- | --- | --- | --- | --- | --- | --- |
| [greedy_best](../../hardware/link/widths/search/greedy_best.json) | 1,440,215.21 | 0.27930 | 0.34398 | 0.34529 | 0.957603 | 5 / 9 / 6 / 7 / 39 |
| [greedy_rank02](../../hardware/link/widths/search/greedy_rank02.json) | 1,440,215.21 | 0.27930 | 0.34398 | 0.34529 | 0.957603 | 5 / 9 / 6 / 7 / 39 |
| [greedy_rank03](../../hardware/link/widths/search/greedy_rank03.json) | 1,440,215.21 | 0.27930 | 0.34398 | 0.34529 | 0.957603 | 5 / 9 / 6 / 7 / 39 |
| [greedy_rank04](../../hardware/link/widths/search/greedy_rank04.json) | 1,440,215.21 | 0.27930 | 0.34398 | 0.34529 | 0.957603 | 5 / 9 / 6 / 7 / 39 |
| [greedy_rank05](../../hardware/link/widths/search/greedy_rank05.json) | 1,440,215.21 | 0.27930 | 0.34398 | 0.34529 | 0.957603 | 5 / 9 / 6 / 7 / 39 |
| [greedy_rank06](../../hardware/link/widths/search/greedy_rank06.json) | 1,440,215.21 | 0.27930 | 0.34398 | 0.34529 | 0.957603 | 5 / 9 / 6 / 7 / 39 |

| 备选位宽表 | 相对第一名调整的参数及备选值 |
| --- | --- |
| greedy_rank02 | `adc.out=[23, 21]` |
| greedy_rank03 | `agc.threshLo=[15, 4]` |
| greedy_rank04 | `mf.coef=[7, 6]` |
| greedy_rank05 | `adc.out=[23, 21]`, `agc.threshLo=[15, 4]` |
| greedy_rank06 | `adc.out=[23, 21]`, `mf.coef=[7, 6]` |

### 按模块分解（µm²）

| 模块 | greedy_best | greedy_rank02 | greedy_rank03 | greedy_rank04 | greedy_rank05 | greedy_rank06 |
| --- | --- | --- | --- | --- | --- | --- |
| `rx_pn_gen` | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 |
| `rx_agc` | 7,803.34 | 7,803.34 | 7,803.34 | 7,803.34 | 7,803.34 | 7,803.34 |
| `rx_mf` | 50,149.30 | 50,149.30 | 50,149.30 | 50,149.30 | 50,149.30 | 50,149.30 |
| `rx_delay_buf` | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 |
| `rx_searcher` | 164,453.33 | 164,453.33 | 164,453.33 | 164,453.33 | 164,453.33 | 164,453.33 |
| `rx_fingers` | 37,577.18 | 37,577.18 | 37,577.18 | 37,577.18 | 37,577.18 | 37,577.18 |
| `rx_pilot_ma` | 346,515.51 | 346,515.51 | 346,515.51 | 346,515.51 | 346,515.51 | 346,515.51 |
| `rx_mrc_deint` | 102,831.21 | 102,831.21 | 102,831.21 | 102,831.21 | 102,831.21 | 102,831.21 |
| `rx_viterbi` | 666,893.85 | 666,893.85 | 666,893.85 | 666,893.85 | 666,893.85 | 666,893.85 |
| `rx_top_control` | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 |

### 按器件类分解（µm²）

| 器件类 | greedy_best | greedy_rank02 | greedy_rank03 | greedy_rank04 | greedy_rank05 | greedy_rank06 |
| --- | --- | --- | --- | --- | --- | --- |
| `adder` | 24,845.06 | 24,845.06 | 24,845.06 | 24,845.06 | 24,845.06 | 24,845.06 |
| `multiplier` | 7,836.44 | 7,836.44 | 7,836.44 | 7,836.44 | 7,836.44 | 7,836.44 |
| `squarer` | 4,362.76 | 4,362.76 | 4,362.76 | 4,362.76 | 4,362.76 | 4,362.76 |
| `const_mul` | 17,930.46 | 17,930.46 | 17,930.46 | 17,930.46 | 17,930.46 | 17,930.46 |
| `comparator` | 2,260.42 | 2,260.42 | 2,260.42 | 2,260.42 | 2,260.42 | 2,260.42 |
| `quantiser` | 9,176.63 | 9,176.63 | 9,176.63 | 9,176.63 | 9,176.63 | 9,176.63 |
| `mux` | 11,580.83 | 11,580.83 | 11,580.83 | 11,580.83 | 11,580.83 | 11,580.83 |
| `ff` | 44,927.06 | 44,927.06 | 44,927.06 | 44,927.06 | 44,927.06 | 44,927.06 |
| `storage` | 1,256,086.18 | 1,256,086.18 | 1,256,086.18 | 1,256,086.18 | 1,256,086.18 | 1,256,086.18 |
| `control` | 61,209.35 | 61,209.35 | 61,209.35 | 61,209.35 | 61,209.35 | 61,209.35 |

### 约束余量及有效范围边界

| 位宽表 | AWGN 余量（dB） | QS [2,7] 余量（dB） | QS [2,7.5] 余量（dB） | Viterbi 分支 / 路径下界 | 决策下界相等项 | 格式边界 |
| --- | --- | --- | --- | --- | --- | --- |
| greedy_best | 0.00070 | 0.05602 | 0.05471 | 6 / 7（等于 / 等于） | agc.detector F, search.input I/F, search.despread I/F, search.cohAcc I/F, search.cohScaled I/F, search.sq I, search.instEnergy I/F, search.iirDiff I/F, search.iirStep I/F, search.avgEnergy I/F, search.floorSum F | 无 |
| greedy_rank02 | 0.00070 | 0.05602 | 0.05471 | 6 / 7（等于 / 等于） | agc.detector F, search.input I/F, search.despread I/F, search.cohAcc I/F, search.cohScaled I/F, search.sq I, search.instEnergy I/F, search.iirDiff I/F, search.iirStep I/F, search.avgEnergy I/F, search.floorSum F | 无 |
| greedy_rank03 | 0.00070 | 0.05602 | 0.05471 | 6 / 7（等于 / 等于） | agc.detector F, search.input I/F, search.despread I/F, search.cohAcc I/F, search.cohScaled I/F, search.sq I, search.instEnergy I/F, search.iirDiff I/F, search.iirStep I/F, search.avgEnergy I/F, search.floorSum F | 无 |
| greedy_rank04 | 0.00070 | 0.05602 | 0.05471 | 6 / 7（等于 / 等于） | agc.detector F, search.input I/F, search.despread I/F, search.cohAcc I/F, search.cohScaled I/F, search.sq I, search.instEnergy I/F, search.iirDiff I/F, search.iirStep I/F, search.avgEnergy I/F, search.floorSum F | 无 |
| greedy_rank05 | 0.00070 | 0.05602 | 0.05471 | 6 / 7（等于 / 等于） | agc.detector F, search.input I/F, search.despread I/F, search.cohAcc I/F, search.cohScaled I/F, search.sq I, search.instEnergy I/F, search.iirDiff I/F, search.iirStep I/F, search.avgEnergy I/F, search.floorSum F | 无 |
| greedy_rank06 | 0.00070 | 0.05602 | 0.05471 | 6 / 7（等于 / 等于） | agc.detector F, search.input I/F, search.despread I/F, search.cohAcc I/F, search.cohScaled I/F, search.sq I, search.instEnergy I/F, search.iirDiff I/F, search.iirStep I/F, search.avgEnergy I/F, search.floorSum F | 无 |

- 0.18 dB 第一名触及的可搜索实测边界包括 adc.out F=22, mf.coef I=1, agc.detector F=2。
- 0.23 dB 第一名触及的可搜索实测边界包括 adc.out F=22/I=1, mf.coef I=1, agc.detector F=2。
- 0.28 dB 第一名触及的可搜索实测边界包括 adc.out F=22/I=1, mf.coef I=1, agc.detector F=2。
- `pilot.scaleCoef` 的实测格式只有 `[25,23]`，提交的候选沿用此格式。
- `rake.scaleCoef` 的实测格式只有 `[25,23]`，提交的候选沿用此格式。

| AWGN 预算（dB） | 面积更低的单步 | 面积更低的双步 | 其中 AWGN 超预算（单 / 双） | 其中任一 QS 超预算（单 / 双） | 其中模型不可行（单 / 双） |
| --- | --- | --- | --- | --- | --- |
| 0.18 | 53 | 4585 | 20 / 2455 | 8 / 1183 | 38 / 3646 |
| 0.23 | 52 | 4572 | 21 / 2620 | 6 / 742 | 37 / 3695 |
| 0.28 | 54 | 4650 | 22 / 2691 | 9 / 1071 | 39 / 3822 |

同一步可以同时触发多项条件。0.28 dB 第一名的 AWGN 余量为 0.00070 dB，回溯深度从 39 减到 38 会节省 10,376.86 µm²，但 AWGN 增至 0.30865 dB。路径度量和分支度量均达到模型下界，分别少 1 位时模型判不可行。`rake.repAcc` 与 `rake.soft` 均为 `[6,8]`，重复合并达到 N5 要求的整数位和小数位下界。

在 0.28 dB 第一名上，以下变量再减 1 位可降低面积，模型给出的阻断原因仅为实测域之外，三个场景的输出损失仍处于各自预算内。被标为域外的输出用于诊断边界，仍按不可行处理。

| 触及的下侧边界 | 当前位数 |
| --- | --- |
| AGC 检测小数精度 | `agc.detector.F=2` |
| Searcher 小数精度 | `search.input.F=2`、`search.cohAcc.F=2`、`search.cohScaled.F=3`、`search.instEnergy.F=4`、`search.iirStep.F=4`、`search.avgEnergy.F=4` |
| Searcher 联合饱和域 | `search.cohAcc.I=11`、`search.cohScaled.I=2`、`search.sq.I=3`、`search.instEnergy.I=7`、`search.iirDiff.I=7`、`search.avgEnergy.I=7`、`search.floorSum.I=4` |
| 两种 QS 的数据通路削波域 | `mf.acc.I=3`、`finger.input.I=3`、`finger.despread.I=3`、`pilot.sym.I=0`、`pilot.hHat.I=−2`、`rake.shift.I=1`、`rake.weighted.I=−1`、`rake.mrc.I=−3`、`rake.soft.I=−3` |
| 业务缩放常量实测小数位 | `rake.scaleCoef.F=23` |

ADC 整数位 `I=1` 也达到实测下界，减至 0 时三个损失同时超预算。ADC 的 `F=22` 和 MF 系数的 `I=1` 处于各自实测上界，向上一步预测面积及损失相同。将 MF 系数 `I` 改为 0 或 ADC `F` 改为 21 也保持面积和损失，见并列候选。三个预算的第一名均处于搜索格式范围及 AGC 对数网格的内部。[边界探针](../../results/link-search/greedy/boundary_probes.json)

## 搜索开销

`cherry-lite` 使用 Python 3.12.3，共 6 个进程。搜索及结果复算耗时 698.014 秒。去重搜索调用面积模型 1,908,208 次，噪声模型 704,905 次。两种模型各复算 9 次，记录完整候选明细。缓存命中 490,698 次，含仅需读面积的命中。

| 预算（dB） | 接受的边际贪心步 | 接受的局部单步 | 接受的局部双步 |
| --- | --- | --- | --- |
| 0.18 | 1215 | 11 | 45 |
| 0.23 | 1227 | 26 | 46 |
| 0.28 | 1230 | 17 | 47 |

共享模型采用提交 `6ddd09b`（参数版本 `1.4-n5-saturation`）。同一工作树运行 `verify_parity.py`，85 张表的 Python 与 MATLAB 输出最大数值差为 0，34 项可行性回归通过。另从落盘 JSON 复算六张候选及三个预算第一名，并确认六张表均可生成 SV 参数头文件。[一致性日志](../../results/link-search/greedy/parity.log) · [候选复核日志](../../results/link-search/greedy/verify.log)

候选仍需由 V 完成配对 BER、RTL 逐比特回归和综合验证。低速率与功率阶跃按规范在最终方案复查。

## 搜索方法

每个 AWGN 预算从 `wide_f1.json` 独立出发，用 Rev 3 结构面积和共享噪声模型评估每一步。候选需满足模型 `feasible`、AWGN 9600 损失不超过对应预算、QS [2,7] 和 QS [2,7.5] 损失均严格小于 0.4 dB。所有损失均用模型返回值判断。

1. 每步评估每个坐标的 ±1 变更。对可行且面积下降的变更，把三个场景各自的损失增量除以该场景的预算，取最大正值。优先接受三个场景损失都未增加的变更，按面积节省排序。其余变更按面积节省除以上述最大正值排序。分数相同时优先较大面积节省，再按确定性的坐标顺序决胜。无可行降面积单步时结束此阶段。
2. 局部改进先查全部单步，再查任意两个不同坐标的四种 ±1 组合，选本轮面积最小的可行改动。相同面积依次比较三个场景的最大预算占用率与占用率之和，允许以更小的占用率移过面积平台。每次接受变更后重新检查单步。两种邻域均无法改进时停止。
3. 各预算共享已评估的候选与模型缓存。对任一预算可行的候选按面积和同样的预算占用率排序，完全同分时保留发现顺序，最终取六张不同参数表。若另一预算的轨迹发现更好的表，从该表再次做局部改进，直到三个预算的第一名都通过邻域停止条件。双步候选先算面积，按面积从小到大分批算噪声。面积同时超过本轮最优可行面积和该预算第六名面积的候选之后需要时再补算噪声。搜索确定性运行，无随机种子。

## 搜索范围及假设

| 参数 | 范围和步长 | 依据 |
| --- | --- | --- |
| 37 个节点，包括 ADC 和 MF 系数 | `I = W − F − 1`，`I` 为 −52 至 52，`F` 为 0 至 52，`W` 为 1 至 53，均为整数 | 覆盖 `fx_fmt` 支持的 `(W,F)`，包括 `I < 0` |
| AGC 门限和累加器 | 三个整数位各自独立，三个小数位共用一个坐标 | `gen_width_pkg.py` 按同一二进制小数点产生两个比较门限 |
| AGC 目标功率 | `P = 2^(k/16)`，`k` 为 −96 至 96，每步 ±1 | 以宽表的 1.0 为中心对数取样，比较尺度变化。外边界可由 `--power-octaves` 扩大，分辨率可由 `--power-ticks-per-octave` 调整 |
| Viterbi `q` | 2–13 | `vit_decode.m` 的支持范围 |
| Viterbi `shift` | −52–52 | `vit_decode.m` 的支持范围 |
| Viterbi `branchWidth` | 1–53 | `fx_fmt` 的字长范围，分支下界由共享模型检查 |
| Viterbi `metricWidth` | 2–40 | `vit_decode.m` 的支持范围，工作点下界由共享模型检查 |
| Viterbi `depth` | 1–192 步 | 正整数，192 是完整帧长度，模型也以该值封顶存储 |

AGC 的 `stepDb`、`blockSamples`、`minGainDb`、`maxGainDb` 以及 Viterbi 的 `scale`、`normalization` 取宽表值。模型判断节点削波、决策路径、死区和 Viterbi 度量是否可行。搜索的停止条件仅覆盖单步和双步邻域，整体最优差距未知。

## 复现

在工作树根目录运行以下命令。原始 `summary.json` 记录各预算的最后一张表、候选明细和被约束排除的低面积邻居，`trace.json` 记录接受的变更。搜索只调用 Python 模型。可用 `--tables` 指定候选表输出目录。

```bash
python3 hardware/link/search/greedy/search.py --processes 6 \
  --output results/link-search/greedy \
  --tables hardware/link/widths/search
```

## QS ≤ 0.15 dB re-search

为覆盖 BER 复核得到的准静态 Rayleigh 偏差，本次将两种 QS 场景的严格上限设为 0.15 dB，AWGN 上限仍按各预算取 0.18、0.23 和 0.28 dB。`search.py` 新增 `--qs-limit` 参数，默认值仍为 0.4 dB，旧命令的搜索结果因此保持可复现。除 QS 约束外，搜索、面积模型和 N5 噪声模型均未改变。

### 面积–损失预算曲线

运行使用 Python 3.12.3 和 6 个进程，N5 参数版本为 `1.4-n5-saturation`。总耗时 469.725 s，面积模型调用 1,188,268 次，噪声模型调用 450,911 次，缓存命中 1,171,755 次。下表的局部改进后表为各预算最终表。

| AWGN 预算（dB） | 边际贪心面积（µm²） | 局部改进后面积（µm²） | AWGN 9600（dB） | QS [2,7]（dB） | QS [2,7.5]（dB） |
| --- | ---: | ---: | ---: | ---: | ---: |
| 0.18 | 1,771,951.08 | 1,757,572.71 | 0.17457 | 0.14811 | 0.14981 |
| 0.23 | 1,771,951.08 | 1,757,572.71 | 0.17457 | 0.14811 | 0.14981 |
| 0.28 | 1,771,280.65 | 1,756,902.28 | 0.23603 | 0.14811 | 0.14981 |

0.18 dB 表的预算余量为 0.00543、0.00189 和 0.00019 dB，0.23 dB 表的余量为 0.05543、0.00189 和 0.00019 dB，0.28 dB 表的余量为 0.04397、0.00189 和 0.00019 dB。三组结果均由 QS [2,7.5] 约束最先达到上限附近。

### 排名前六的候选

六张参数各异的表面积和模型损失相同。相对第一名的参数变化列出产生不同参数表的坐标，完整位宽见候选 JSON 文件。

| 位宽表 | 总面积（µm²） | AWGN / QS [2,7] / QS [2,7.5]（dB） | 相对第一名的参数变化 |
| --- | ---: | --- | --- |
| [greedy_best](../../hardware/link/widths/search/qs015/greedy_best.json) | 1,756,902.28 | 0.23603 / 0.14811 / 0.14981 | 无 |
| [greedy_rank02](../../hardware/link/widths/search/qs015/greedy_rank02.json) | 1,756,902.28 | 0.23603 / 0.14811 / 0.14981 | `adc.out=[23,21]` |
| [greedy_rank03](../../hardware/link/widths/search/qs015/greedy_rank03.json) | 1,756,902.28 | 0.23603 / 0.14811 / 0.14981 | `agc.threshLo=[15,4]` |
| [greedy_rank04](../../hardware/link/widths/search/qs015/greedy_rank04.json) | 1,756,902.28 | 0.23603 / 0.14811 / 0.14981 | `mf.coef=[7,6]` |
| [greedy_rank05](../../hardware/link/widths/search/qs015/greedy_rank05.json) | 1,756,902.28 | 0.23603 / 0.14811 / 0.14981 | `adc.out=[23,21]`, `agc.threshLo=[15,4]` |
| [greedy_rank06](../../hardware/link/widths/search/qs015/greedy_rank06.json) | 1,756,902.28 | 0.23603 / 0.14811 / 0.14981 | `adc.out=[23,21]`, `mf.coef=[7,6]` |

共同的绑定条件是模型判定可行、`vit.branchWidth=11` 达到分支下界、`vit.metricWidth=15` 达到路径度量下界，以及 `agc.detector.F`、Searcher 的输入和累加节点达到决策下界。三种场景的余量依次为 0.04397、0.00189 和 0.00019 dB，QS [2,7.5] 是最紧约束。

### 按模块分解

六张表在结构面积模型中的模块面积完全相同，总面积为 1,756,902.28 µm²，逻辑面积为 183,835.52 µm²，存储面积为 1,573,066.76 µm²，存储位数为 38,808 bit。

| 模块 | greedy_best | greedy_rank02 | greedy_rank03 | greedy_rank04 | greedy_rank05 | greedy_rank06 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `rx_pn_gen` | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 |
| `rx_agc` | 7,803.34 | 7,803.34 | 7,803.34 | 7,803.34 | 7,803.34 | 7,803.34 |
| `rx_mf` | 43,839.16 | 43,839.16 | 43,839.16 | 43,839.16 | 43,839.16 | 43,839.16 |
| `rx_delay_buf` | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 |
| `rx_searcher` | 164,453.33 | 164,453.33 | 164,453.33 | 164,453.33 | 164,453.33 | 164,453.33 |
| `rx_fingers` | 38,081.47 | 38,081.47 | 38,081.47 | 38,081.47 | 38,081.47 | 38,081.47 |
| `rx_pilot_ma` | 378,609.83 | 378,609.83 | 378,609.83 | 378,609.83 | 378,609.83 | 378,609.83 |
| `rx_mrc_deint` | 135,909.20 | 135,909.20 | 135,909.20 | 135,909.20 | 135,909.20 | 135,909.20 |
| `rx_viterbi` | 924,214.46 | 924,214.46 | 924,214.46 | 924,214.46 | 924,214.46 | 924,214.46 |
| `rx_top_control` | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 |

### 约束和有效范围边界

| 位宽表 | AWGN / QS [2,7] / QS [2,7.5] 余量（dB） | 模型绑定项 | 有效范围边界 |
| --- | --- | --- | --- |
| greedy_best | 0.04397 / 0.00189 / 0.00019 | `branchWidth=11`、`metricWidth=15`、决策下界项 | `adc.out.F=22,I=1`，`mf.coef.I=1`，`agc.detector.F=2` |
| greedy_rank02 | 0.04397 / 0.00189 / 0.00019 | 同上 | `adc.out.I=1`，`mf.coef.I=1`，`agc.detector.F=2` |
| greedy_rank03 | 0.04397 / 0.00189 / 0.00019 | 同上 | `adc.out.F=22,I=1`，`mf.coef.I=1`，`agc.detector.F=2`，`agc.threshLo.I=10` |
| greedy_rank04 | 0.04397 / 0.00189 / 0.00019 | 同上 | `adc.out.F=22,I=1`，`mf.coef.I=0`，`agc.detector.F=2` |
| greedy_rank05 | 0.04397 / 0.00189 / 0.00019 | 同上 | `adc.out.I=1`，`mf.coef.I=1`，`agc.detector.F=2`，`agc.threshLo.I=10` |
| greedy_rank06 | 0.04397 / 0.00189 / 0.00019 | 同上 | `adc.out.I=1`，`mf.coef.I=0`，`agc.detector.F=2` |

六张表还共同触及固定有效范围 `vit.shift=12`、`vit.scale=1`、`pilot.scaleCoef=[25,23]`、`rake.scaleCoef=[25,23]` 及 AGC 的 `stepDb=0.5`、`blockSamples=1024`、`minGainDb=-24`、`maxGainDb=24`。搜索格式边界列表为空，说明这些候选没有触及 `Space` 的整数范围边界。

本次结果可用以下命令复现，输出目录与旧的 0.4 dB 结果分开。

```bash
python3 hardware/link/search/greedy/search.py --processes 6 --qs-limit 0.15 \
  --output results/link-search/greedy-qs015 \
  --tables hardware/link/widths/search/qs015
```
