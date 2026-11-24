# 接收机极限位宽搜索

`bisect_extreme` 通过全部实测门槛。结构模型面积为 **1,321,494.39 µm²**，全 DFF 的 Yosys 扁平化综合面积为 **1,399,662.39 µm²**，较 `final_rx` 分别下降 **14.35%** 和 **14.40%**。推断 RAM 为 **28,300 bit**。独立搜索从 2026-11-23T07:17:36-08:00 起历时 6.922 h，使用本 worktree 的七槽文件锁和 `nice -n 10`。[交付位宽表](../../hardware/link/widths/bisect/bisect_extreme.json)

最后一次搜索在 00d31260 上找到额外的 `finger.despread` 缩减，结构面积为 1,321,411.43 µm²。该步只完成快速筛选，未获得本报告要求的独立 bank-60 三场景 BER、RTL 和鲁棒性全套验收，因此冻结表仍采用已完成全套验收的 f5238542。

## 三场景配对 BER 验收

相同场景下，两张表在各自交点的两侧复用发射位、热噪声种子和 QS 信道。分别在两点间对 `log(BER)` 插值到 10⁻³，再求候选与 `wide_f1` 的 Eb/N0 差。Bootstrap 使用 10,000 次配对重采样。AWGN 按独立分片重采样，QS 按层内独立通话重采样并按信道功率分布加权。搜索与最终 BER 用不同的种子组，最终种子组编号为 `60`。AWGN 每片 120 个计分帧，QS 每片 21 次通话，每次 10 个计分帧。QS 保留弱衰落层，并细分有效信噪比高于 8 dB 的强尾。


| 9600 bit/s 场景 | 每工作点分片 | 宽表交点 dB | 候选交点 dB | 损失 dB | 95% CI dB | 最大半宽 dB | 结果 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AWGN | 120 | 2.4890 | 2.8382 | 0.3492 | [0.3142, 0.3838] | 0.0350 | PASS |
| QS [2, 7] | 102 | 15.1658 | 15.4859 | 0.3200 | [0.3010, 0.3391] | 0.0191 | PASS |
| QS [2, 7.5] | 95 | 15.2318 | 15.5440 | 0.3122 | [0.2935, 0.3311] | 0.0189 | PASS |

相对于各场景名义 Eb/N0，两个交点各采用相隔 0.36 dB 的工作点。以下给出偏移和各处实测 BER。

| 场景 | 宽表偏移 dB | 宽表 BER | 候选偏移 dB | 候选 BER |
| --- | --- | --- | --- | --- |
| AWGN | -0.1800, +0.1800 | 0.0016837, 0.0005099 | +0.1400, +0.5000 | 0.0017720, 0.0005861 |
| QS [2, 7] | -0.1800, +0.1800 | 0.0010841, 0.0009214 | +0.1380, +0.4980 | 0.0010823, 0.0009246 |
| QS [2, 7.5] | -0.1800, +0.1800 | 0.0011080, 0.0009422 | +0.1400, +0.5000 | 0.0011030, 0.0009395 |

## 搜索轨迹

起点为 `final_rx`，其电路参数与 `widths/search/qs015/bisect_best.json` 相同。结构模型的有限面积差用于排序，噪声模型用于调整优先级。搜索用真实 `link_fx_run` 数据通路和经过逐值核对的 MEX 加速实现评估单比特减位、联合减位和精度交换。每次检查三种信道，基于同种子误码与 `wide_f1` 局部对数斜率筛选。在测得三种场景的 95% CI 上界均低于 0.40 dB 后保存阶段性最小面积表。共完成 316 张不同参数表的筛查、79 张表的追加配对复测与 16 次降面积检查点。原始记录在 `results/link-search/bisect_extreme/extreme_log.jsonl`。

配对实验使用整数 FIR、Searcher MEX 和固定发射星座查表。`wide_f1` 与 `final_rx` 的三场景比较对齐发射、接收探针、软值、逐帧误码和跟踪状态，最终表也与原始 `link_fx_run` 逐值核对。固定同一前端的 Viterbi 变体复用实测软值，并使用同一固定点解码器。

| 小时 | 父表 | 检查点 | 调整 | 结构模型面积 µm² | AWGN dB | QS [2,7] dB | QS [2,7.5] dB |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0.353 | `b9dc70c7` | `905a44f7` | `vit.depth=35` | 1,491,082.58 | 0.306 | 0.313 | 0.305 |
| 0.812 | `905a44f7` | `cfdd09f6` | `rake.soft=[6, 10]`, `pilot.sym=[4, 4]`, `search.cohAcc=[13, 2]` | 1,433,608.10 | 0.306 | 0.313 | 0.305 |
| 0.980 | `cfdd09f6` | `016fb5c2` | `agc.detector=[5, 2]`, `agc.sq=[6, 1]`, `finger.input=[8, 5]` | 1,432,103.91 | 0.306 | 0.313 | 0.305 |
| 1.267 | `016fb5c2` | `941996bb` | `mf.input=[7, 5]`, `mf.product=[10, 9]`, `pilot.scaleCoef=[10, 10]`, `rake.scaleCoef=[16, 14]` | 1,424,724.37 | 0.306 | 0.313 | 0.305 |
| 1.308 | `941996bb` | `75a31b5c` | `search.cohScaled=[5, 3]`, `search.sq=[7, 4]`, `search.instEnergy=[11, 4]`, `search.iirDiff=[11, 4]`, `search.iirStep=[10, 4]`, `search.avgEnergy=[11, 4]`, `rake.shift=[10, 9]` | 1,416,842.59 | 0.306 | 0.313 | 0.305 |
| 1.792 | `75a31b5c` | `4e0c7e82` | `mf.out=[7, 5]` | 1,408,509.33 | 0.308 | 0.312 | 0.328 |
| 1.797 | `75a31b5c` | `6c59608e` | `search.cohAcc=[12, 2]`, `search.cohScaled=[4, 3]`, `search.sq=[5, 4]`, `search.instEnergy=[9, 4]`, `search.avgEnergy=[9, 4]`, `search.iirDiff=[9, 4]`, `search.iirStep=[8, 4]` | 1,397,189.64 | 0.272 | 0.316 | 0.325 |
| 2.307 | `6c59608e` | `0e57f484` | `vit.q=4`, `vit.branchWidth=5`, `vit.metricWidth=6`, `vit.shift=8`, `vit.depth=37`, `mf.coef=[8, 7]`, `rake.acc=[12, 6]`, `pilot.acc=[13, 6]`, `pilot.hHat=[10, 11]`, `agc.targetPower=1.13` | 1,383,988.02 | 0.327 | 0.320 | 0.353 |
| 2.769 | `6c59608e` | `e9a0c808` | `rake.sym=[6, 6]`, `pilot.hHat=[10, 11]`, `vit.depth=34` | 1,375,863.24 | 0.309 | 0.328 | 0.338 |
| 2.789 | `0e57f484` | `8f0f4a15` | `pilot.sym=[3, 4]` | 1,363,038.92 | 0.321 | 0.346 | 0.327 |
| 2.821 | `6c59608e` | `3915b0cb` | `vit.q=4`, `vit.branchWidth=5`, `vit.metricWidth=6`, `vit.shift=9`, `vit.depth=35`, `rake.scaleCoef=[3, 1]`, `agc.targetPower=1.09` | 1,358,411.22 | 0.322 | 0.323 | 0.316 |
| 3.333 | `3915b0cb` | `3259c823` | `rake.soft=[5, 10]`, `pilot.sym=[3, 4]` | 1,321,859.59 | 0.318 | 0.323 | 0.316 |
| 4.402 | `e9a0c808` | `72321c5e` | `pilot.sym=[3, 4]` | 1,354,914.14 | 0.312 | 0.328 | 0.338 |
| 4.710 | `e9a0c808` | `61b5bab8` | `pilot.sym=[3, 4]`, `mf.out=[7, 5]`, `finger.input=[7, 5]` | 1,346,563.66 | 0.331 | 0.327 | 0.351 |
| 5.136 | `b3da7832` | `f5238542` | `rake.sym=[6, 6]`, `adc.out=[6, 4]`, `mf.input=[6, 4]`, `mf.coef=[8, 7]` | 1,321,494.39 | 0.286 | 0.300 | 0.302 |
| 6.870 | `f5238542` | `00d31260` | `finger.despread=[8, 5]` | 1,321,411.43 | 0.317 | 0.308 | 0.267 |

代表性未通过减位的配对结果如下。

| 调整 | 阶段 | AWGN dB | QS [2,7] dB | QS [2,7.5] dB |
| --- | --- | --- | --- | --- |
| `vit.depth=30` | reject | 0.469 | 0.375 | 0.350 |
| `vit.depth=30`, `agc.targetPower=0.9` | reject | 0.466 | 0.425 | 0.488 |
| `vit.depth=29`, `agc.targetPower=0.9` | reject | 0.514 | 0.458 | 0.474 |
| `vit.depth=31` | reject | 0.411 | 0.359 | 0.365 |
| `vit.depth=32` | reject | 0.375 | 0.353 | 0.356 |
| `pilot.sym=[2, 3]` | reject | 0.216 | 0.369 | 0.386 |
| `rake.soft=[5, 10]`, `pilot.sym=[3, 4]`, `rake.sym=[6, 6]`, `pilot.hHat=[10, 11]` | reject | 0.340 | 0.343 | 0.337 |
| `search.input=[5, 1]`, `search.despread=[6, 1]`, `search.cohAcc=[12, 1]`, `vit.depth=34` | reject | 0.368 | 0.323 | 0.353 |
| `vit.q=3`, `vit.branchWidth=4`, `vit.metricWidth=5`, `vit.shift=8`, `vit.depth=35` | reject | 0.422 | 0.439 | 0.436 |
| `search.input=[5, 1]`, `search.despread=[6, 1]`, `search.cohAcc=[12, 1]` | reject | 0.343 | 0.313 | 0.339 |
| `pilot.sym=[3, 4]`, `vit.depth=34` | reject | 0.345 | 0.333 | 0.327 |
| `vit.q=3`, `vit.branchWidth=4`, `vit.metricWidth=5`, `vit.shift=8`, `vit.depth=36` | reject | 0.412 | 0.427 | 0.431 |

独立复核还检查了强衰落层中少见的误码。在 `[2, 7.5]` 的一个强信号通话中，`search.cohAcc=[12,2]` 的窄表在 1,840 bit 中出现 211 bit 错误，跟踪指在十帧内均保持活动。保持种子、信道和 Eb/N0 相同，将该节点恢复到 `[13,2]` 后，这个通话的误码数降到零。

`rake.scaleCoef=[3,1]` 将 9600、4800 和 2400 bit/s 的量化系数设为 0.5、1 和 1.5。在窄软缓冲候选中，2400 bit/s AWGN 的 BER 为 2.97%，相同样本下宽表为 0.097%。将该系数设为 `[2,0]`、将 RAKE 后级五处二进制点和 Viterbi `shift` 各减一，保留 9600 bit/s 的软量级并降低低速合并后的有效增益。同组低速试验的 BER 回落到 0.40%。


## 位宽和面积比较

接收节点为有符号 `[W, F]`，半格向正方向舍入，溢出时饱和。

| 参数 | wide_f1 | final_rx | bisect_extreme |
| --- | --- | --- | --- |
| `adc.out` | [38, 22] | [7, 5] | [6, 4] |
| `agc.detector` | [38, 18] | [9, 2] | [5, 2] |
| `agc.sq` | [50, 22] | [13, 1] | [6, 1] |
| `agc.acc` | [50, 22] | [13, 1] | [13, 1] |
| `agc.threshLo` | [50, 22] | [12, 1] | [12, 1] |
| `agc.threshHi` | [50, 22] | [13, 1] | [13, 1] |
| `mf.input` | [38, 22] | [8, 5] | [6, 4] |
| `mf.coef` | [25, 23] | [7, 6] | [8, 7] |
| `mf.product` | [53, 45] | [13, 9] | [10, 9] |
| `mf.acc` | [53, 45] | [13, 9] | [13, 9] |
| `mf.out` | [38, 22] | [8, 5] | [8, 5] |
| `search.input` | [38, 22] | [6, 2] | [6, 2] |
| `search.despread` | [38, 22] | [7, 2] | [7, 2] |
| `search.cohAcc` | [50, 22] | [14, 2] | [13, 2] |
| `search.cohScaled` | [38, 22] | [6, 3] | [4, 3] |
| `search.sq` | [50, 22] | [8, 4] | [5, 4] |
| `search.instEnergy` | [50, 22] | [12, 4] | [9, 4] |
| `search.iirDiff` | [50, 22] | [12, 4] | [9, 4] |
| `search.iirStep` | [50, 22] | [12, 4] | [8, 4] |
| `search.avgEnergy` | [50, 22] | [12, 4] | [9, 4] |
| `search.floorSum` | [50, 22] | [9, 4] | [9, 4] |
| `finger.input` | [38, 22] | [9, 5] | [8, 5] |
| `finger.despread` | [38, 22] | [9, 5] | [9, 5] |
| `pilot.acc` | [50, 22] | [12, 5] | [12, 5] |
| `pilot.shift` | [38, 22] | [11, 9] | [11, 9] |
| `pilot.scaleCoef` | [25, 23] | [25, 23] | [10, 10] |
| `pilot.sym` | [38, 22] | [5, 4] | [3, 4] |
| `pilot.maAcc` | [50, 22] | [9, 4] | [9, 4] |
| `pilot.hHat` | [38, 22] | [9, 10] | [9, 10] |
| `rake.acc` | [50, 22] | [11, 5] | [11, 5] |
| `rake.shift` | [38, 22] | [11, 9] | [10, 9] |
| `rake.scaleCoef` | [25, 23] | [25, 23] | [2, 0] |
| `rake.sym` | [38, 22] | [7, 7] | [6, 6] |
| `rake.weighted` | [38, 22] | [11, 11] | [11, 10] |
| `rake.mrc` | [50, 22] | [9, 11] | [9, 10] |
| `rake.repAcc` | [50, 22] | [8, 10] | [8, 9] |
| `rake.soft` | [38, 22] | [8, 10] | [5, 9] |
| `agc.targetPower` | 1.0 | 0.9892280131939755 | 1.09 |
| `agc.stepDb` | 0.5 | 0.5 | 0.5 |
| `agc.blockSamples` | 1024 | 1024 | 1024 |
| `agc.minGainDb` | -24.0 | -24.0 | -24.0 |
| `agc.maxGainDb` | 24.0 | 24.0 | 24.0 |
| `vit.q` | 13 | 5 | 4 |
| `vit.scale` | 1 | 1 | 1 |
| `vit.shift` | 12 | 9 | 8 |
| `vit.branchWidth` | 14 | 6 | 5 |
| `vit.metricWidth` | 20 | 7 | 6 |
| `vit.depth` | 192 | 40 | 36 |
| `vit.normalization` | minimum | minimum | minimum |

面积单位为 µm²。

| 指标 | wide_f1 | final_rx | bisect_extreme |
| --- | --- | --- | --- |
| 模型逻辑面积 | 1,042,855.94 | 199,001.67 | 174,365.21 |
| 模型存储面积 | 5,397,425.20 | 1,343,965.20 | 1,147,129.18 |
| 模型总面积 | 6,440,281.14 | 1,542,966.86 | 1,321,494.39 |
| 推断 RAM（bit） | 133,156 | 33,156 | 28,300 |
| Yosys 扁平逻辑 | 1,023,738.10 | 206,922.20 | 178,906.59 |
| Yosys 扁平全 DFF | 6,738,990.73 | 1,635,086.93 | 1,399,662.39 |

| 结构模型器件类别 | wide_f1 | final_rx | bisect_extreme |
| --- | --- | --- | --- |
| `adder` | 100,282.00 | 26,460.01 | 23,869.61 |
| `multiplier` | 109,472.75 | 9,439.35 | 7,480.24 |
| `squarer` | 179,571.15 | 4,362.76 | 2,489.17 |
| `const_mul` | 236,766.96 | 20,274.75 | 15,060.68 |
| `comparator` | 7,390.59 | 2,183.09 | 1,847.95 |
| `quantiser` | 36,775.44 | 10,414.99 | 10,009.40 |
| `mux` | 62,274.98 | 13,232.47 | 10,957.14 |
| `ff` | 249,112.71 | 51,424.90 | 41,441.68 |
| `storage` | 5,397,425.20 | 1,343,965.20 | 1,147,129.18 |
| `control` | 61,209.35 | 61,209.35 | 61,209.35 |

| 结构模型模块 | wide_f1 | final_rx | bisect_extreme |
| --- | --- | --- | --- |
| `rx_pn_gen` | 10,648.96 | 10,648.96 | 10,648.96 |
| `rx_agc` | 73,711.61 | 7,576.36 | 6,089.39 |
| `rx_mf` | 412,651.11 | 57,472.68 | 48,336.97 |
| `rx_delay_buf` | 300,441.53 | 65,420.78 | 65,420.78 |
| `rx_searcher` | 748,336.97 | 164,238.76 | 136,744.35 |
| `rx_fingers` | 105,091.16 | 40,675.50 | 35,328.04 |
| `rx_pilot_ma` | 1,421,631.18 | 378,974.32 | 326,846.90 |
| `rx_mrc_deint` | 709,236.84 | 137,037.06 | 89,550.59 |
| `rx_viterbi` | 2,654,941.98 | 677,332.63 | 598,938.60 |
| `rx_top_control` | 3,589.80 | 3,589.80 | 3,589.80 |

| Yosys 扁平 LINK_SRAM22 | wide_f1 | final_rx | bisect_extreme |
| --- | --- | --- | --- |
| sky130 标准单元面积（µm²） | 6,704,201.11 | 425,225.32 | 372,841.33 |
| `sram22_128x16m4w8` 实例数 | 0 | 0 | 1 |
| `sram22_256x32m4w8` 实例数 | 0 | 2 | 2 |
| `sram22_512x32m4w8` 实例数 | 0 | 1 | 1 |
| `sram22_512x8m8w1` 实例数 | 0 | 0 | 1 |
| 含宏总面积（µm²） | 6,704,201.11 | 待宏面积 | 待宏面积 |

本次综合记录了标准单元面积和宏实例数量。计算含宏总面积需要对应 SRAM22 宏的 Liberty 面积。

## 低速、功率阶跃和 RTL

低速测试使用相同随机种子及各场景名义 Eb/N0。候选加权 BER 与最强层 BER 的门槛均为对应宽表结果的四倍与 0.02 中较大值。最强层要求每个计分帧保持至少一根活动跟踪指。

### 4800 bit/s

| 场景 | 候选 BER | 宽表 BER | 候选加权锁定率 | 结果 |
| --- | --- | --- | --- | --- |
| AWGN | 0.004545 | 0.000284 | 100.00% | PASS |
| QS [2, 7] | 0.001068 | 0.000916 | 100.00% | PASS |
| QS [2, 7.5] | 0.001074 | 0.000922 | 100.00% | PASS |

### 2400 bit/s

| 场景 | 候选 BER | 宽表 BER | 候选加权锁定率 | 结果 |
| --- | --- | --- | --- | --- |
| AWGN | 0.004167 | 0.000972 | 100.00% | PASS |
| QS [2, 7] | 0.000875 | 0.000723 | 100.00% | PASS |
| QS [2, 7.5] | 0.000903 | 0.000755 | 100.00% | PASS |

AWGN 与固定两径 [2,7] 在五帧预热后依次施加 +10、−10、−10、+10 dB 台阶。稳定时间为增益进入各段稳态中位数的 ±1 dB 范围且保持在该范围内的时间。

| 场景 | 候选锁定帧 | 候选稳定 ms | 宽表稳定 ms | 结果 |
| --- | --- | --- | --- | --- |
| awgn | 53/53 | 3.750, 3.750, 3.750, 3.750 | 3.542, 3.750, 3.750, 3.750 | PASS |
| static27 | 53/53 | 3.750, 3.750, 3.750, 3.750 | 3.750, 3.958, 3.958, 3.958 | PASS |

`gen_width_pkg.py` 退出码为 0。Verilator 执行默认 DFF 和 `LINK_SRAM22` 的完整 testbench。烟雾测试分别采用 AWGN 9600 和 QS [2,7.5] 2400 强层，比较各级中间值及最终解码位。

| 实现 | 用例 | Lint 退出码 | Lint 告警 | 比较的解码位 | 解码位差异 | 结果 |
| --- | --- | --- | --- | --- | --- | --- |
| dff | awgn_9600_2_2 | 0 | 0 | 552 | 0 | PASS |
| dff | qs_7.5_8 | 0 | 0 | 120 | 0 | PASS |
| sram22 | awgn_9600_2_2 | 0 | 0 | 552 | 0 | PASS |
| sram22 | qs_7.5_8 | 0 | 0 | 120 | 0 | PASS |

## 复现

在仓库根目录执行。Python 需要 NumPy，综合环境采用 Yosys 0.33 和 `sky130_fd_sc_hd__tt_025C_1v80.lib`。MATLAB 使用单计算线程。运行日志、配对样本及综合工件在本工作树 `results/link-search/bisect_extreme/`。

```sh
race_tools=hardware/link/search/bisect_extreme
race_results=results/link-search/bisect_extreme
race_table=hardware/link/widths/bisect/bisect_extreme.json
python3 "$race_tools/slot.py" matlab -singleCompThread -batch \
  "addpath('$race_tools'); race_prepare(); race_parity('hardware/link/widths/wide_f1.json',9600,3); race_parity('hardware/link/widths/final_rx.json',9600,3)" && \
  touch "$race_results/fast/parity-passed" "$race_results/fast/search-parity-passed" "$race_results/fast/tx-parity-passed"
python3 "$race_tools/verify_candidate.py" "$race_table" --bank 60 \
  --counts-by-scenario 120 102 95 --centers 0.320 0.318 0.320 --jobs 6
```

在已提交的位宽表上继续搜索可运行 `python3 "$race_tools/search.py" --batch 9 --screen 2 --medium 12 --confirm 28 --jobs 6`。搜索程序在交付表尚未生成时从 `final_rx` 开始。`--moves` 接受由若干参数变更字典组成的 JSON 数组。
