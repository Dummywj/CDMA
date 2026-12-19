CDMA 接收机“所有数值 ≤ 8 bit”可行性实验（MATLAB BER，不改 RTL）

# 要回答的问题

有一种说法是，类似系统量化后所有数值都能放在 8 bit 内，包括各种累加的中间值。请用本项目的定点模型给出实验结论：

1. 现在超过 8 bit 的 20 个节点，单独压到 8 bit 各损失多少 dB？哪些压不下去，原因是什么？
2. 全部压到 8 bit 后，三个场景的损失能否仍 < 0.4 dB？如果只改位宽做不到，最少要改哪些结构？
3. 这样做能省多少面积？

结论可以是“不可行”。不要为了得到“可行”而放宽口径，也不要因为预期不可行就少试补救办法。

# 先读

- `ai_docs/design/link-search-bisect-extreme.md`：`final_rx.json` 的来历、配对 BER 方法、失败过的减位
- `hardware/link/search/bisect_extreme/`：`measure.py`、`verify_ber.py`、`verify_candidate.py`、`race_*.m`（复用它们的方法和种子规则）
- `matlab/link_fx/`、`matlab/fixed/`：参考模型
- `ai_docs/design/rx-area-limit-survey.md`：开头的“审核更正”和 §6、§8。其中的数字是估算，不是结论

仓库 `/home/yuweijie/projects/cdma`，分支已切到 `link-8bit`，直接在这个检出上工作。

# 口径

基准表：`hardware/link/widths/final_rx.json`，已验收损失 AWGN 0.349 / QS [2,7] 0.320 / QS [2,7.5] 0.312 dB（相对 `wide_f1`，BER = 1e-3，bank 60）。限值 0.4 dB。

超过 8 bit 的 20 个节点：`agc.acc` 13、`agc.threshLo` 12、`agc.threshHi` 13、`mf.product` 10、`mf.acc` 13、`search.cohAcc` 13、`search.instEnergy` 9、`search.iirDiff` 9、`search.avgEnergy` 9、`search.floorSum` 9、`finger.despread` 9、`pilot.acc` 12、`pilot.shift` 11、`pilot.scaleCoef` 10、`pilot.maAcc` 9、`pilot.hHat` 9、`rake.acc` 11、`rake.shift` 10、`rake.weighted` 11、`rake.mrc` 9。

报告里分开使用三种口径，不要混用：

- **A 存储口径**：所有寄存器和存储里的数据值 ≤ 8 bit。
- **B 节点口径**：位宽表 37 个节点全部 ≤ 8 bit，Viterbi 的 `q`、`branchWidth`、`metricWidth` 和路径和也 ≤ 8 bit。这是本实验的主目标。
- **C 全部中间结果**：连舍入前的精确乘积、对齐后的加法、门限交叉相乘也 ≤ 8 bit。不做 BER，只在最后静态列一张清单，写明最终方案里还有哪些信号超过 8 bit、分别多宽。

计数器、地址、PN 移位寄存器、状态机不算“数值”。

无符号数单独说明：模型和 RTL 的节点都按有符号存，恒为非负的量（`agc.sq/acc/thresh*`、`search.sq/instEnergy/avgEnergy/floorSum`、正的系数）用无符号 8 bit 等价于表里的有符号 9 bit。主结果按严格的有符号 W ≤ 8 做；如果某个节点只有在“无符号 8 bit”下才过，另列一行，不要悄悄算作通过。

# 已知约束（我读代码得到的，请复核）

1. 累加器在模型和 RTL 里都是每加一次就舍入并饱和一次，不是最后才饱和。
2. `fx_fmt` 要求 0 ≤ F ≤ 52，不支持负小数位。`agc.acc` 的正常值约 1024 × 1.09 ≈ 1116，所以 8 bit 不可能只靠改位宽表实现。即使放开负小数位，每个样点的功率约 1，逐次舍入后也会全部变成 0，因此必须分段累加或抽样检测。
3. 舍入是 `floor(x+0.5)`，有 +0.5 个输入 LSB 的均值偏差。累加器的 F 小于输入的 F 时，每加一次都会带入这个偏差。PN 解扩之前的直流偏差影响小，`pilot.acc` / `rake.acc` / `search.cohAcc` 在解扩之后，偏差会累积进信道估计。
4. 上一轮搜索记录过：`search.cohAcc=[12,2]` 在 QS [2,7.5] 的强信号通话里出现 1,840 bit 错 211 bit。分片少、没有强信号分层时会漏掉这种失效。凡是改 Searcher 或累加器饱和点的方案，必须用含扩展分层（bank ≥ 50 的 EDGES/COUNTS）的样本检查。
5. 现在窄于 8 bit 的节点（ADC 6、`vit.q` 4、`vit.metricWidth` 6、`rake.soft` 5、`pilot.sym` 3 等）可以放宽到 8 bit，用来补偿其他节点的损失。上一轮搜索只往下减，没有试过这个方向。

# 步骤

**E0 搭环境并复现基准。**
`results/link-search/bisect_extreme/fast` 在这个检出里不存在，需要重新生成加速代码并做逐值一致性检查。然后用 bank 60 的正式样本量复测 `final_rx.json`，必须复现 0.3492 / 0.3200 / 0.3122（同种子，应当完全一致）。复现不了就先查清原因，不要往下做。

**E1 单节点实验（只改位宽表）。**
20 个节点每次只改一个到 8 bit，其余保持 `final_rx`。每个节点扫所有合理的 F（从“F 不变、只减整数位”到“整数位不变、只减小数位”），取最好的一个。有硬性关联的节点（例如 AGC 累加与两个门限的 F 必须相同）按组处理，并说明。给出每个节点最好的格式、三个场景相对 `final_rx` 的配对差值和 95% CI、以及主要失真来自饱和、舍入噪声还是舍入偏差。

**E2 全部压到 8 bit（只改位宽表）。**
AGC 三个节点在这一步可以保留原宽，单独注明。做两种：
- E2a：只压 20 个节点，其他节点不变。
- E2b：允许所有节点放宽到 8 bit，Viterbi 的三个位宽也放宽到 ≤ 8，重新选各节点的 F 和 AGC 目标功率，得到口径 B 下损失最小的表。回溯深度先固定 36，再单独报告放宽深度的效果。

**E3 结构补救（只在实验副本里改模型）。**
对 E1、E2 中过不了的节点试下面的办法，每种先单独测，再组合。清单可以增减，写明理由：
- AGC：两级累加（例如先加 64 个样点，舍入后再加 16 段，两级寄存器各 8 bit）；抽样检测（1024 个样点里均匀取 64 个）。
- `pilot.acc` / `rake.acc`：两级累加，例如每 8 码片舍入一次再进第二级；必要时用收敛舍入消除偏差。
- `search.cohAcc`：缩短相干长度、增加非相干段数（`searcherNc` / `searcherM`，1024×24 → 256×96 或 128×192），配合较低的 `search.input` 小数位。注意两级累加在 Searcher 里要为 64 个假设各存两份部分和，比 13 bit 更费存储，要如实写出。
- `mf.acc`：调整累加顺序或分组舍入。

每个补救都写明：新增的寄存器和存储位数、RTL 需要改什么、现有周期预算是否够（Searcher 节拍是 100% 占满的）。

**E4 正式验收。**
最多选 2 张候选：“口径 B 下损失最小”和“口径 B 下通过验收且面积最小”。选定后冻结，再用 bank 60 的正式样本量（AWGN 120、QS7 102、QS7.5 95）验收；不要根据 bank 60 的结果回头调参。验收项：
- 三个场景损失的 95% CI 上界 < 0.40 dB；
- 4800 / 2400 bit/s 与 ±10 dB 功率阶跃检查，沿用 `verify_robustness.py` 的门槛；
- 实验用的加速路径与逐步参考模型逐值一致（每张候选表都要查，并覆盖会发生饱和的情况）。

如果没有任何方案过 0.4 dB，就正式测量损失最小的那张，给出它的实际损失。

**E5 面积。**
用结构面积模型给出候选表与 `final_rx` 的分项差值。只靠位宽表就能实现的候选，再用 `hardware/link/sta/run.py` 以 `LINK_SRAM22` 综合一次（先读它的选项，口径与 `docs/results/14-link-timing.md` 的 698,917 µm² 一致），并跑一个 RTL 冒烟用例确认逐比特一致。需要改结构的候选只给估算，标明是估算。另外单独回答：20 个节点全部压到 8 bit，面积一共能变化多少，主要来自哪几个节点。

**E6 口径 C 清单。** 针对最终方案，从 RTL 参数静态推出所有超过 8 bit 的中间结果及其宽度。

# 统计要求

- 用配对种子。E1～E3 的筛选用 bank 60 以外的样本。差值 CI 跨 0 的写“没测出差别”，不要写“无损失”。
- 损失明显过大的（例如首轮就 > 1 dB 或失锁）可以提前停，记录已有数据。
- 报告里每个损失值都带样本量和 CI。

# 资源与边界

- 这台机器 16 核，并发 MATLAB 不超过 7 个，`nice -n 10`，单线程。总计算时间上限 14 小时；到点就停，报告已有结果和没做完的部分，优先保证 E1、E2、E4。
- 可以新建：`hardware/link/search/eight_bit/`（脚本和模型实验副本）、`hardware/link/widths/eight_bit/`（候选表）、`results/link-8bit/`（原始数据，不进 git）、`results/link-search/bisect_extreme/`（仅限重新生成加速代码）、`ai_docs/design/link-8bit.md`，以及在 `ai_docs/README.md` 的 design 表加一行。
- 不要改：`matlab/`、`hardware/link/rtl/`、`hardware/link/tb/`、`hardware/link/sta/`、已有的位宽表（尤其 `final_rx.json`）、已有的 `hardware/link/search/` 脚本、`material/`、`docs/`、`results/` 下其他已有目录。模型改动只放在实验副本里，默认关闭时要与原模型逐值一致。
- 不执行任何 git 写操作（commit、push、switch、stash、reset），由我审核后提交。不用 sudo。不要动其他进程和其他仓库。
- 代码注释用英文，只写必要的。

# 交付

报告 `ai_docs/design/link-8bit.md`（中文）：先写三个问题的结论，再写基准复现、E1 的 20 行表、E2/E3/E4 结果、面积、口径 C 清单、复现命令、没做或没验证的内容。每个数字能对应到 `results/link-8bit/` 下的文件。

最终回复 30 行以内：三个问题的结论、候选表与正式验收数字、面积变化、报告和结果路径、未决问题。没有做到或没有验证的直接写明。

---

后续任务：`area` 改用回溯深度 40，在新样本上做一次独立验收

# 背景

我已从原始分片独立重算了 E4 的全部交点、E1 的 6 行、位宽和面积，与报告一致，原结论保留：按预先冻结的规则，`area`（深度 37）未通过。

`area` 只在 QS7.5 超出 0.003 dB。`pre-freeze` 里同一前端、深度 40 的 bank 67 结果是 0.2433 / 0.3486 / 0.3399，上界都低于 0.3722，而深度 37 至 40 共用同一块 512×32 宏。当时按结构模型面积选了 37，该模型看不到这一点。bank 60 已经用过，不能再拿来挑表，所以换新样本验收。

# 要做的事

**1. 冻结。** 候选只有一张：`area.json` 仅把 `vit.depth` 由 37 改为 40，其余字段和结构参数都不变，存为 `hardware/link/widths/eight_bit/area40.json`。开始仿真前写好 `results/link-8bit/freeze40.json`（SHA-256、bank、片数、工作点、判据）。不改动原来的 `freeze.json` 和已有结果。

**2. 主速率验收。** 用 bank 80（先确认没有任何任务用过；用过就顺延，并写明）。三个场景各 120 片，片号 0 至 119，不做历史编号重建，不中途停止。跨度 ±0.18 dB，中心偏移固定为 AWGN 0.24、QS7 0.35、QS7.5 0.34。同批再测两张作对照：`final_rx`（中心 0.320 / 0.318 / 0.320）和 `area`（中心沿用原冻结值）。对照只用来说明样本批次的影响，不改变 bank 60 的判定。

判据与原来相同：三个场景 95% CI 上界都 < 0.40 dB，区间半宽 ≤ 0.04 dB，交点都被包住，强尾通话零误码且全程激活。

**3. 低速率与阶跃。** 沿用 `verify_robustness.py` 的判据，用 bank 101 各 3 片，与原来两张表可比；另用 bank 105 各 8 片再查一次低速率。

**4. 逐值一致和 RTL 冒烟。** 参考模型与加速路径逐值比对，4 种输入；隔离副本跑 `awgn_9600_2_2` 和 `qs_7.5_4`。

**5. 综合。** 用与 `area` 完全相同的流程和 `LINK_SRAM22` 综合 `area40`，给出标准单元、宏和合计面积，以及相对 698,917 和相对 `area` 的差。

**6. 补一个实测数字。** 用原 RTL 和同一流程综合 `final_rx` 只把 20 个节点压到 8 bit 的表（F 用 E1 选出的，AGC 三项 F=1；必要时说明改动）。它的 BER 已知失效，只用来给“仅压位宽到底省多少面积”一个实际综合值，替代现在的模型估算 2.90% 至 3.16%。这张表放在 `results/link-8bit/` 下，不放进 `hardware/link/widths/`。

# 规则

- 只验收这一次。无论过或不过都如实报告，不再改表、换样本或补选别的候选。
- 修改边界与原任务书相同，另允许新建 `hardware/link/widths/eight_bit/area40.json`。不执行 git 写操作，不用 sudo，cherry-server 只写 `~/cdma-link-8bit/`。
- cherry-lite 最多 7 个 MATLAB，cherry-server 最多 8 个。综合时相应减少本机进程。cherry-lite 上别人的任务不要动。
- 没有截止时间。

# 交付

在 `ai_docs/design/link-8bit.md` 里加一节“E7 深度 40 的独立验收”，并在开头结论里补一句，注明它是 bank 60 判定之后另做的验收。同时检查“局限与未验证项”是否需要更新。

最终回复 15 行以内：三个场景的损失与 CI（`area40`、`area`、`final_rx`）、其余检查是否通过、两次综合的面积、文件路径、没做到的内容。
