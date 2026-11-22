# 接收机位宽二分搜索

## 目标与复现

使用 Rev 3 结构化面积模型最小化接收机面积，要求共享噪声模型返回 `feasible=True`，且 AWGN 9600 预测损失分别满足 0.18、0.23、0.28 dB 的搜索预算。两种准静态瑞利场景都要求预测损失严格小于 0.4 dB。主交付采用 AWGN 0.28 dB。[搜索规范](../specs/spec-link-search.md)

在仓库根目录执行下列命令。默认种子为 `20261121`，每个 AWGN 预算做 25 次重启，六个 Python 进程上限包含主进程。完整模型输出、收敛记录、实际调用次数、耗时及模型文件摘要写入 `results/link-search/bisect/`。

```sh
python3 hardware/link/search/bisect/search.py \
  --width-output hardware/link/widths/search
```

## 搜索方法

1. 从宽位表及一组取不同 AGC 目标功率、ADC、MF 系数和 Viterbi 设置的宽前端表中，按共享模型筛选可行起点。重启改变坐标访问顺序和初始损失分配。有些顺序优先访问宽位起点上面积对位宽更敏感的节点。
2. 在当前表的预测损失与每个场景的上限之间，按当前变量分得的比例取局部上限。在其余参数固定时，以当前可行位宽为高端，探测低端，再逐次探测中点。首轮回溯深度分配的剩余损失比例取 100%、85%、60% 或 35%，部分重启将它放在首轮末尾。部分重启给各位宽分配 30%～85% 的剩余损失，比例由固定种子生成。后续各轮可使用全部剩余损失。
3. AGC 目标功率先粗取样，再用二分定位可行区间的边沿。Viterbi 在多个 `shift` 切片上二分 `q`，同时设置模型允许的最小 `branchWidth` 和 `metricWidth`。模型中更大的分支和路径位宽不降低损失，且只会增加面积。对紧耦合的小数位增加沿共同偏移量的二分方向，以保留这些节点之间的格点关系。节点自身仍独立参与逐变量二分。
4. 每步用真实面积和三个模型输出判定是否接受。等面积时依次选择声明位宽总和更小、最大场景损失更低的表，再按场景损失向量和参数元组排序。该排序确保相同状态只会访问一次作为当前解。每组按数值参数元组缓存评估结果，表名不参与去重。
5. 重启收敛后，合并各组访问过的低面积候选，再对各预算的当前最好表复核单轴取值，直到整轮无法改善排序。单轴复核覆盖所有合法节点位宽、回溯深度、AGC 取样格点，以及 `q/shift` 切片的组合。可用面积直接排除无法改善当前排序的表。二分用于加速搜索，复核用于发现位宽与预测损失存在非单调关系时漏掉的单轴变化。联合偏移量之外的多变量耦合仍可能使搜索停在局部最优，无法给出全局最优间隙。

## 参数范围与假设

| 参数 | 试探范围 | 依据 |
| --- | --- | --- |
| 37 个节点的 `I/F`，含 ADC、MF 系数及两路缩放系数 | `I = W − F − 1`，`I ∈ [−52,52]`，`F ∈ [0,52]`，`W ∈ [1,53]`，并与共享模型的实测域取交集 | 覆盖 MATLAB `fx_fmt` 支持的位宽并允许负 `I`。ADC、系数、AGC 与 Searcher 各节点的域来自模型参数 |
| `agc.acc` 和两个 AGC 门限的小数位 | 共用同一 `F`，三个 `I` 独立 | MATLAB AGC 与 RTL 参数生成器对比较操作数的共同二进制点要求 |
| `agc.targetPower` | `2^x`，在模型实测域内每倍频程取 128 点 | 取样间隔约 0.0235 dB |
| Viterbi `q`、`shift` | 共享模型的整数实测域 | 覆盖低位软译码工作点和宽位基线 |
| Viterbi `branchWidth`、`metricWidth` | 取各个 `q/shift` 的模型下界 | 更宽时模型损失不变，路径存储或逻辑面积上升 |
| Viterbi 回溯深度 | 共享模型实测域内的整数 | RTL 的最长帧为 192 步 |

架构、舍入和饱和以及 AGC 的 `stepDb`、`blockSamples`、`minGainDb`、`maxGainDb` 和 Viterbi 的 `scale`、`normalization` 都沿用 `wide_f1`。位宽可行性和模型标定范围由共享模型判断。

## 正式结果

共享噪声模型采用提交 `6ddd09b`，面积采用 Rev 3。在 0.28 dB 预算下，最小找到面积为 **1,457,720.72 µm²**。三场景预测损失依次为 0.27767 / 0.26157 / 0.26295 dB。

本工作树的一致性检查覆盖 85 张表和 34 项可行性回归，Python 与 MATLAB 最大数值差为 0。

主表的 `agc.targetPower=1.12652162`，Viterbi 使用 `q=5`、`shift=9`、`branchWidth=6`、`metricWidth=7` 和 `depth=38`。

### AWGN 预算曲线

| AWGN 预算 (dB) | 面积 (µm²) | AWGN (dB) | QS [2,7] (dB) | QS [2,7.5] (dB) | 噪声模型调用 | 面积模型调用 | 缓存命中 | 复核轮次 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.18 | 1,610,439.44 | 0.17999 | 0.21388 | 0.21513 | 30,883 | 19,830 | 35,338 | 2 |
| 0.23 | 1,468,414.69 | 0.22891 | 0.22618 | 0.22809 | 29,750 | 19,806 | 36,259 | 2 |
| 0.28 | 1,457,720.72 | 0.27767 | 0.26157 | 0.26295 | 33,040 | 21,912 | 38,841 | 2 |

在 `cherry-lite` 上运行 Python 3.12.3，主进程加 5 个计算进程，每个预算 25 次重启，墙钟时间 138.5 秒。合计调用噪声模型 93,673 次、面积模型 61,548 次，噪声缓存命中 110,438 次。各组使用独立缓存，同一张表跨组调用时分别计数。面积次数包含起点的灵敏度调用，落盘候选的复核调用也计入总数。

### 0.28 dB 的六张候选表

| 排名 | 文件 | AGC 目标功率 | 总面积 (µm²) | AWGN (dB) | QS [2,7] (dB) | QS [2,7.5] (dB) | 最小损失余量 (dB) |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | [`bisect_best.json`](../../hardware/link/widths/search/bisect_best.json) | 1.12652162 | 1,457,720.72 | 0.27767 | 0.26157 | 0.26295 | 0.00233 |
| 2 | [`bisect_rank_02.json`](../../hardware/link/widths/search/bisect_rank_02.json) | 1.12043775 | 1,457,720.72 | 0.27768 | 0.26226 | 0.26365 | 0.00232 |
| 3 | [`bisect_rank_03.json`](../../hardware/link/widths/search/bisect_rank_03.json) | 1.13263852 | 1,457,720.72 | 0.27769 | 0.26090 | 0.26228 | 0.00231 |
| 4 | [`bisect_rank_04.json`](../../hardware/link/widths/search/bisect_rank_04.json) | 1.11438674 | 1,457,720.72 | 0.27770 | 0.26296 | 0.26436 | 0.00230 |
| 5 | [`bisect_rank_05.json`](../../hardware/link/widths/search/bisect_rank_05.json) | 1.10836841 | 1,457,720.72 | 0.27774 | 0.26368 | 0.26508 | 0.00226 |
| 6 | [`bisect_rank_06.json`](../../hardware/link/widths/search/bisect_rank_06.json) | 1.10238258 | 1,457,720.72 | 0.27780 | 0.26895 | 0.27033 | 0.00220 |

六张表共用同一套位宽，目标功率不同，因此面积分项相同。

### 按模块拆分

| 面积 (µm²) | 1 | 2 | 3 | 4 | 5 | 6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `rx_pn_gen` | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 |
| `rx_agc` | 7,576.36 | 7,576.36 | 7,576.36 | 7,576.36 | 7,576.36 | 7,576.36 |
| `rx_mf` | 44,443.18 | 44,443.18 | 44,443.18 | 44,443.18 | 44,443.18 | 44,443.18 |
| `rx_delay_buf` | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 | 49,752.73 |
| `rx_searcher` | 169,632.81 | 169,632.81 | 169,632.81 | 169,632.81 | 169,632.81 | 169,632.81 |
| `rx_fingers` | 37,703.59 | 37,703.59 | 37,703.59 | 37,703.59 | 37,703.59 | 37,703.59 |
| `rx_pilot_ma` | 357,850.22 | 357,850.22 | 357,850.22 | 357,850.22 | 357,850.22 | 357,850.22 |
| `rx_mrc_deint` | 119,983.05 | 119,983.05 | 119,983.05 | 119,983.05 | 119,983.05 | 119,983.05 |
| `rx_viterbi` | 656,540.03 | 656,540.03 | 656,540.03 | 656,540.03 | 656,540.03 | 656,540.03 |
| `rx_top_control` | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 |

### 按器件类别拆分

| 面积 (µm²) | 1 | 2 | 3 | 4 | 5 | 6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `adder` | 24,669.80 | 24,669.80 | 24,669.80 | 24,669.80 | 24,669.80 | 24,669.80 |
| `multiplier` | 8,608.22 | 8,608.22 | 8,608.22 | 8,608.22 | 8,608.22 | 8,608.22 |
| `squarer` | 4,362.76 | 4,362.76 | 4,362.76 | 4,362.76 | 4,362.76 | 4,362.76 |
| `const_mul` | 17,591.99 | 17,591.99 | 17,591.99 | 17,591.99 | 17,591.99 | 17,591.99 |
| `comparator` | 2,183.09 | 2,183.09 | 2,183.09 | 2,183.09 | 2,183.09 | 2,183.09 |
| `quantiser` | 9,272.20 | 9,272.20 | 9,272.20 | 9,272.20 | 9,272.20 | 9,272.20 |
| `mux` | 10,925.08 | 10,925.08 | 10,925.08 | 10,925.08 | 10,925.08 | 10,925.08 |
| `ff` | 42,220.49 | 42,220.49 | 42,220.49 | 42,220.49 | 42,220.49 | 42,220.49 |
| `storage` | 1,276,677.76 | 1,276,677.76 | 1,276,677.76 | 1,276,677.76 | 1,276,677.76 | 1,276,677.76 |
| `control` | 61,209.35 | 61,209.35 | 61,209.35 | 61,209.35 | 61,209.35 | 61,209.35 |

### 绑定约束

六张表都以 AWGN 为最紧的场景，其他两种场景各有至少 0.12967 dB 余量。下表按独立减一档的拒绝原因列出六张表共用的约束。有些坐标同时触发多项约束。

| 减一档的结果 | 六张表共用的坐标 |
| --- | --- |
| 超过 AWGN 预算 | `adc.out.F`, `mf.input.I`, `mf.input.F`, `mf.coef.F`, `mf.product.F`, `mf.acc.F`, `mf.out.I`, `mf.out.F`, `finger.input.F`, `finger.despread.F`, `pilot.acc.I`, `pilot.acc.F`, `pilot.shift.I`, `pilot.sym.F`, `pilot.maAcc.I`, `pilot.maAcc.F`, `pilot.hHat.F`, `rake.acc.I`, `rake.acc.F`, `rake.sym.F`, `rake.weighted.F`, `rake.mrc.F`, `rake.soft.F`, `vit.q`, `vit.shift`, `vit.depth` |
| 同时超过两个 QS 预算 | `finger.despread.F`, `pilot.acc.F`, `pilot.sym.F`, `pilot.maAcc.F`, `rake.acc.F`, `vit.q` |
| 正轨低于数据通路实测域下界 | `mf.input.I`, `mf.acc.I`, `mf.out.I`, `finger.input.I`, `finger.despread.I`, `pilot.shift.I`, `pilot.sym.I`, `pilot.hHat.I`, `rake.acc.I`, `rake.shift.I`, `rake.sym.I`, `rake.weighted.I`, `rake.mrc.I`, `rake.soft.I` |
| 超出 Searcher 联合饱和实测域下界 | `search.input.I`, `search.cohAcc.I`, `search.cohScaled.I`, `search.sq.I`, `search.instEnergy.I`, `search.iirDiff.I`, `search.iirStep.I`, `search.avgEnergy.I`, `search.floorSum.I` |
| 低于 Searcher 小数位实测域下界 | `search.input.F`, `search.despread.F`, `search.cohAcc.F`, `search.cohScaled.F`, `search.sq.F`, `search.instEnergy.F`, `search.iirDiff.F`, `search.iirStep.F`, `search.avgEnergy.F`, `search.floorSum.F` |

第 3 张表的 `pilot.shift.F` 和 `rake.weighted.F` 再减一档时，正轨也会低于数据通路实测域的下界。其余五张表的减位原因一致。

六张表的坐标均有相同的实测域端点。属于闭区间下端的是 `adc.out.I=1`、`mf.coef.I=0`、`agc.detector.F=2`，以及 `agc.sq.F`、`agc.acc.F`、`agc.threshLo.F`、`agc.threshHi.F` 均为 1。两路缩放系数 `pilot.scaleCoef` 和 `rake.scaleCoef` 均处于模型唯一实测格式 `[25,23]`，它同时构成两端。

主表的 `vit.branchWidth=6` 和 `vit.metricWidth=7` 分别达到模型针对 `q=5, shift=9` 的分支和路径度量下界。另行复核确认，三个预算的最好表均无能改善排序的单轴变更。

原始结果位于 `results/link-search/bisect/awgn_*.json`，包含逐场景余量、模型警告及各次减位被拒绝的具体原因。六张表均用正式模型重新打分并能生成 RTL 参数头。配对 BER、RTL 逐比特回归及综合面积留给后续验证阶段。

## QS ≤ 0.15 dB re-search

BER 复核显示准静态瑞利场景需要 0.25 dB 裕量，因此在 `search.py` 增加了 `--qs-limit` 参数。默认值仍为 `0.4`，并按模型五位小数的舍入规则使用 `qs_limit - 0.00001` 作为内部上限。除 QS 上限外，坐标顺序、重启种子、面积模型、噪声模型和三档 AWGN 预算均未改变。本次命令为：

```sh
python3 hardware/link/search/bisect/search.py \
  --qs-limit 0.15 --processes 6 \
  --output results/link-search/bisect-qs015 \
  --width-output hardware/link/widths/search/qs015
```

搜索在 `cherry-lite` 上使用 Python 3.12.3，主进程加 5 个计算进程，每档 25 次重启。总墙钟时间为 207.4 秒，三档分别完成 32,741、31,925 和 32,164 次噪声模型调用，合计噪声模型 96,830 次、面积模型 59,913 次，缓存命中 111,700 次。QS 约束使三档 AWGN 预算得到同一面积最优表，预算曲线如下。

| AWGN 预算 (dB) | 面积 (µm²) | AWGN (dB) | QS [2,7] (dB) | QS [2,7.5] (dB) | 复核轮次 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 0.18 | 1,542,966.86 | 0.16583 | 0.14823 | 0.14985 | 2 |
| 0.23 | 1,542,966.86 | 0.16583 | 0.14823 | 0.14985 | 1 |
| 0.28 | 1,542,966.86 | 0.16583 | 0.14823 | 0.14985 | 1 |

### 六张 0.28 dB 候选表

六张表均满足 `feasible=True` 和两个 QS ≤ 0.15 dB 上限。第 2、3 张表保留了更多 AWGN 余量，第 6 张表的面积比最优面积高 53.46 µm²。

| 排名 | 文件 | AGC 目标功率 | 总面积 (µm²) | AWGN (dB) | QS [2,7] (dB) | QS [2,7.5] (dB) |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 1 | [`bisect_best.json`](../../hardware/link/widths/search/qs015/bisect_best.json) | 0.98922801 | 1,542,966.86 | 0.16583 | 0.14823 | 0.14985 |
| 2 | [`bisect_rank_02.json`](../../hardware/link/widths/search/qs015/bisect_rank_02.json) | 1.00000000 | 1,542,966.86 | 0.22750 | 0.14767 | 0.14929 |
| 3 | [`bisect_rank_03.json`](../../hardware/link/widths/search/qs015/bisect_rank_03.json) | 0.99459942 | 1,542,966.86 | 0.22752 | 0.14795 | 0.14957 |
| 4 | [`bisect_rank_04.json`](../../hardware/link/widths/search/qs015/bisect_rank_04.json) | 0.98922801 | 1,542,966.86 | 0.16583 | 0.14823 | 0.14985 |
| 5 | [`bisect_rank_05.json`](../../hardware/link/widths/search/qs015/bisect_rank_05.json) | 0.98922801 | 1,542,966.86 | 0.16583 | 0.14823 | 0.14985 |
| 6 | [`bisect_rank_06.json`](../../hardware/link/widths/search/qs015/bisect_rank_06.json) | 0.98922801 | 1,543,020.32 | 0.16592 | 0.14836 | 0.14998 |

### 按模块拆分

| 模块 | 1 | 2 | 3 | 4 | 5 | 6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `rx_pn_gen` | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 | 10,648.96 |
| `rx_agc` | 7,576.36 | 7,576.36 | 7,576.36 | 7,576.36 | 7,576.36 | 7,576.36 |
| `rx_mf` | 57,472.68 | 57,472.68 | 57,472.68 | 57,472.68 | 57,472.68 | 57,472.68 |
| `rx_delay_buf` | 65,420.78 | 65,420.78 | 65,420.78 | 65,420.78 | 65,420.78 | 65,420.78 |
| `rx_searcher` | 164,238.76 | 164,238.76 | 164,238.76 | 164,238.76 | 164,238.76 | 164,255.98 |
| `rx_fingers` | 40,675.50 | 40,675.50 | 40,675.50 | 40,675.50 | 40,675.50 | 40,711.73 |
| `rx_pilot_ma` | 378,974.32 | 378,974.32 | 378,974.32 | 378,974.32 | 378,974.32 | 378,974.32 |
| `rx_mrc_deint` | 137,037.06 | 137,037.06 | 137,037.06 | 137,037.06 | 137,037.06 | 137,037.06 |
| `rx_viterbi` | 677,332.63 | 677,332.63 | 677,332.63 | 677,332.63 | 677,332.63 | 677,332.63 |
| `rx_top_control` | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 | 3,589.80 |

### 绑定约束

以下约束按候选表逐一执行独立减一档检查。六张表共同的模型边界约束为 `agc.detector.I`、`agc.sq.I`、`agc.acc.I` 的门限可达性，`agc.threshHi.I` 的静态饱和，`rake.repAcc.I/F` 的速率约束，以及 `vit.branchWidth=6` 和 `vit.metricWidth=7` 的 Viterbi 下界。AWGN 减一档在六张表中均由 `pilot.maAcc.I`、`rake.acc.F` 和 `vit.q` 触发。

QS 减一档的主要坐标如下，长列表的完整原因和模型警告保存在 `results/link-search/bisect-qs015/awgn_0.28.json`。

| 表 | QS [2,7] 减一档 | QS [2,7.5] 减一档的表间差异 |
| --- | --- | --- |
| 1、3、4、5 | `adc.out.F`、`mf.input.I/F`、`mf.coef.F`、`mf.out.I/F`、`finger.input.F`、`finger.despread.F`、`pilot.acc.F`、`pilot.sym.F`、`pilot.maAcc.F`、`rake.acc.I/F`、`rake.sym.I/F`、`rake.weighted.F`、`rake.mrc.F`、`rake.soft.F`、`vit.q/shift/depth` | 在共同集合上增加 `mf.product.F`、`mf.acc.F`、`pilot.acc.I`、`pilot.hHat.F`、`rake.shift.F` |
| 2 | `adc.out.F`、`mf.input.I`、`mf.coef.F`、`mf.out.I`、`finger.despread.F`、`pilot.acc.F`、`pilot.sym.F`、`pilot.maAcc.F`、`rake.acc.I/F`、`rake.sym.I/F`、`rake.weighted.F`、`rake.mrc.F`、`rake.soft.F`、`vit.q/shift/depth` | `mf.input.F`、`mf.out.F`、`finger.input.F` 及共同集合中的 `mf.product.F`、`mf.acc.F`、`pilot.acc.I`、`pilot.hHat.F`、`rake.shift.F` |
| 6 | 与 1、3、4、5 相同 | 共同集合上增加 `mf.product.F`、`mf.acc.F`、`pilot.acc.I`、`pilot.hHat.F`、`rake.shift.F`，以及 `finger.despread.I`、`pilot.shift.I/F`、`pilot.maAcc.I` |

### 实测域端点

下表给出每张表输出中的全部 `range_endpoints`。`pilot.scaleCoef` 和 `rake.scaleCoef` 的 `[25,23]` 是模型唯一实测格式并同时构成两端，其余端点是闭区间下界或上界。

| 表 | 有效范围端点 |
| --- | --- |
| 1 | `adc.out.I=1`、`mf.coef.I=0`、`pilot.scaleCoef=[25,23]`、`rake.scaleCoef=[25,23]`、`agc.detector.F=2`、`agc.sq.F=1`、`agc.acc.F=1`、`agc.threshLo=[12,1,10]`、`agc.threshHi.F=1` |
| 2 | 同表 1 |
| 3 | 同表 1 |
| 4 | `adc.out.I=1`、`mf.coef.I=1`、`pilot.scaleCoef=[25,23]`、`rake.scaleCoef=[25,23]`、`agc.detector.F=2`、`agc.sq.F=1`、`agc.acc.F=1`、`agc.threshLo=[12,1,10]`、`agc.threshHi.F=1` |
| 5 | `adc.out.I=1`、`mf.coef.I=0`、`pilot.scaleCoef=[25,23]`、`rake.scaleCoef=[25,23]`、`agc.detector.F=2`、`agc.sq.F=1`、`agc.acc.F=1`、`agc.threshLo.F=1`、`agc.threshHi.F=1` |
| 6 | 同表 1 |

六张表的原始逐场景结果、面积分项、绑定原因和端点分别保存在 `results/link-search/bisect-qs015/awgn_0.28.json`，对应的可复用宽度表位于 `hardware/link/widths/search/qs015/`。
