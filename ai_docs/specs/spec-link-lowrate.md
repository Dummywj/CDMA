# 低速率（4800 / 2400 bit/s）的定点损失：实测、找原因、试修复

## 要回答的问题

1. `final_rx` 和 `area40` 在 4800、2400 bit/s 下，相对宽位表的实际损失是多少 dB？是否 < 0.40 dB？
2. 同一个 Eb/N0 下，为什么低速率的误码率比 9600 还高？其中多少是链路本来就有的，多少是位宽压缩造成的？
3. 如果超过 0.40 dB，用最小的改动能不能修好？

0.40 dB 以前只在 9600 bit/s 验收过。低速率只做过 `verify_robustness.py` 的运行检查，门槛是 `max(0.02, 4 × 宽表 BER)`，很松，会放过明显的退化。

## 先读

- `docs/results/09-link-power.md` 第 5 节、`docs/decisions/06-tail-bits.md`：速率适配、尾零开销。宽位 AWGN 交点约 2.51 / 2.50 / 2.87 dB（9600 / 4800 / 2400）
- `docs/results/15-link-8bit.md` 第 4 节、`ai_docs/design/link-8bit.md` E7 的低速率表
- `ai_docs/design/link-search-bisect-extreme.md` 第 70 行附近：`rake.scaleCoef` 从 `[3,1]` 改成 `[2,0]` 的经过
- `matlab/link_fx/link_fx_run.m`（`rake.scaleCoef` 一段）、`matlab/link_fx/link_fx_decode_frame.m`、`matlab/fixed/` 的 Viterbi 输入量化
- `hardware/link/rtl/rx_mrc_deint.sv`、`rx_viterbi.sv`、`rx_fingers.sv`：同一段在 RTL 里怎么做

## 我的怀疑（读代码得到，未验证，请用数据证实或推翻）

- 低速率的业务幅度按 1/√R 缩小。理想的 `rake.scaleCoef` 与 √R 成正比，但 `[2,0]` 只能表示 1，三种速率可能都量化成同一个值。
- 重复合并把 R 个软值相加，信号幅度约为 9600 的 √R 倍（2400 时为 2 倍）。合并后又量化回 `rake.soft = [5,9]`，再以固定的 `vit.shift` 送进 4 bit 译码输入。这一级的范围是按 9600 定的，低速率可能大量削顶，软判决退化成接近硬判决。
- 另一种可能：低速率单个符号的信噪比更低，重复合并前的 `rake.sym` / `rake.weighted` / `rake.mrc` / `rake.soft` 舍入噪声影响更大。

## 步骤

### L0 实测损失

- 表：`wide_f1`、`final_rx`、`area40`。另加阶段 12 的 `hardware/link/widths/search/qs015/bisect_best.json` 作参照，看退化是不是后来的极限压缩引入的。
- 速率 4800、2400；场景 AWGN、QS [2,7]、QS [2,7.5]。各表在各自的 BER = 10⁻³ 交点两侧取点，损失相对**同速率**的 `wide_f1`，方法与 9600 的正式验收相同（配对种子、对数插值、10,000 次 bootstrap、分层加权）。
- 低速率每帧只有 88 / 40 个业务位，比特数少，样本量要相应增加。先用小样本估计所需片数，写死后再正式跑。目标是区间半宽 ≤ 0.05 dB；QS 如果做不到，说明实际半宽。
- 用没用过的 bank。9600 的数字直接引用 E7，不用重跑。
- 同时给出宽位表三种速率各自的交点，以及在同一个 Eb/N0（2.512 dB）下三种速率的宽位 BER，用来回答问题 2 的“本来就有的”部分。

### L1 找原因

- 对 `final_rx` 和 `area40`，在 2400 和 4800 的交点附近统计：三种速率下 `rake.scaleCoef` 的实际量化值；合并前后软值的均方根、分布；`rake.soft`、`rake.repAcc`、Viterbi 输入三处的削顶比例。9600 作对照。
- 做替换实验：每次只把一处恢复成宽位（或只去掉一处削顶），看损失恢复多少。至少包括 `rake.scaleCoef`、合并后的 `rake.soft`、`rake.repAcc`、Viterbi 输入量化、合并前的四个节点、回溯深度。结论要由配对损失支持，不能只靠削顶比例推断。

### L2 修复

- 优先试几乎不花硬件的办法：重复合并后按速率右移（R = 2 移 0 或 1 位，R = 4 移 1 位或 2 位），`vit.shift` 随速率变化，或两者等价的写法。需要时再考虑放宽节点。
- 硬性要求：**9600 bit/s 的结果必须逐比特不变**，所有节点仍 ≤ 8 bit（`area40`）。
- 在筛选 bank 上选出一种修复，`final_rx` 和 `area40` 尽量共用。说明 RTL 要改哪里，估计多少触发器和选择器，周期是否够。

### L3 验收

- 冻结后换新 bank，只验收一次：`area40 + 修复`、`final_rx + 修复`，两种速率 × 三个场景。判据：95% 区间上界 < 0.40 dB、交点被包住、强尾通话零误码且全程激活。
- 同时查 9600 逐比特不变（含强信号用例），以及参考模型与加速路径逐值一致。
- 没过就如实报告，写明卡在哪里，不再换样本重试。
- 如果 L0 表明损失本来就 < 0.40 dB，L2、L3 仍做，但写明是改善而不是修复。

## 统计要求

筛选和验收用不同的 bank，列出用过的 bank。差值区间跨 0 的写“没测出差别”。每个损失值都带样本量和区间。

## 资源与边界

- cherry-lite 最多 7 个 MATLAB，cherry-server 最多 8 个，`nice -n 10`，单线程。没有截止时间。cherry-lite 上别人的任务不要动。
- 可以新建：`hardware/link/search/low_rate/`、`results/link-low-rate/`（不进 git）、`ai_docs/design/link-low-rate.md`，并在 `ai_docs/README.md` 的 design 表加一行。可以复用 `hardware/link/search/eight_bit/` 的代码，但不要改它。
- 不要改：`matlab/`、`hardware/link/rtl/`、`tb/`、`sta/`、已有位宽表、`docs/`、`material/`、`results/` 下其他已有目录。模型改动只放在实验副本里，默认关闭时与原模型逐值一致。
- cherry-server 上只能写 `~/cdma-link-8bit/`，其他目录只读。
- 不执行 git 写操作，由我审核后提交。不用 sudo。
- 代码注释用英文，只写必要的。

## 交付

报告 `ai_docs/design/link-low-rate.md`（中文）：先回答三个问题，再写 L0～L3 的数据、复现命令、没做的内容。每个数字能对应到 `results/link-low-rate/` 下的文件。

最终回复 20 行以内：三个问题的答案、损失表、修复方案与代价、文件路径、没做到的内容。

下一个任务是把 `area40` 做成正式 RTL，会连同这里选定的修复一起做，所以请把修复写成可以直接照着改 RTL 的程度。
