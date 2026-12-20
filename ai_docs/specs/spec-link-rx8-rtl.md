# `area40` 与低速率修复的正式 RTL

## 目标

把两项已经在模型里通过 BER 验收的改动做成正式的、可配置的 RTL 和 MATLAB 定点模型：

1. `area40` 的结构改动：AGC 两级累加、Searcher 128 码片 × 24 段并在搜索帧末提交、导频 / 业务码片累加取偶舍入、回溯深度 40。
2. 低速率修复：4800 / 2400 时，重复合并后的和乘 5/8 再舍入到 `rake.soft`，回溯深度 45。9600 不变。

然后完成逐比特回归、三角时序、等价验证、面积和试验布局，达到阶段 14 的验证水平。做完后由我决定是否把它定为当前设计。

## 先读

- `ai_docs/design/link-low-rate.md` 的“RTL 修改说明”：低速率改法、地址映射、周期估算
- `ai_docs/design/link-8bit.md`、`hardware/link/search/eight_bit/prototype.py`、`results/link-8bit/hardware/area40/`：结构改动的实验 RTL 和生成脚本
- `ai_docs/design/link-rx-timing.md`：阶段 14 的流程、延迟预算、复现命令，本任务沿用
- `hardware/link/scripts/gen_width_pkg.py`、`hardware/link/tb/top/regression.py`、`hardware/link/sta/`

## 设计要求

**一张 JSON 表说明全部配置。** 结构选项和低速率选项都写进位宽表，字段名由你定，`gen_width_pkg.py` 和 `matlab/link_fx/` 读同一组字段。字段缺省时等于现在的行为，不要在 RTL 里写死 `area40` 的常量（例如实验副本里的 `8'sd76`、`8'sd85`、`COH_LOG2(7)`、`15'd24575`）。

**新增两张表**（放在 `hardware/link/widths/`，不改任何已有的表）：

| 表 | 内容 |
| --- | --- |
| `final_rx8.json` | `area40` 的位宽和结构 + 低速率修复，主要对象 |
| `final_rx_lr.json` | `final_rx` 的位宽和结构 + 低速率修复，备选 |

**对旧表零影响。** `final_rx.json`、`wide_f1.json` 和阶段 12 的表行为逐比特不变。`final_rx.json` 用阶段 14 的同一流程重新综合，单元数和面积应与 698,917 µm² 完全相同；如果不同，说明原因。

**不合法的组合要在生成或编译时报错**，例如低速率深度超出所选存储的行数、缩放选项与 `rake.repAcc` / `rake.soft` 的小数位不匹配。

可以加流水寄存器来满足时序，但要列出新增位数和延迟。不改位宽、算法、舍入和顶层端口。

## 我看代码时注意到的风险（请逐条核对）

- 5/8 缩放的加法和舍入接在 `rep_acc` 加法、`u_rep_acc` 量化之后，再进 `soft_out`。这条组合路径本来就靠近关键路径。
- `PUBLISH` 改成等到搜索帧末才提交。要确认这几种情况：帧中途改搜索窗（`hooks` 用例）、`search_enable` 中途变化、`SEARCH_PERIOD_FRAMES > 1`，以及提交与下一次搜索开始相邻时 `final_start` / `final_length` 是否仍是旧窗口的值。
- AGC 多了 `SEGMENT` 状态，块尾还有 `DECIDE`，都必须在下一个采样（16 拍）之前结束。`block_frozen`、复位和 `seen` 的清零时机要对。
- Viterbi 的四处软值 / 译码位地址必须用同一个掩码，深度要在 `frame_start` 锁存。相邻两帧速率不同（9600 → 2400 → 4800 → 9600）时，上一帧的深度和掩码不能影响下一帧。
- 全 DFF 构建的 `surv_ram` 要按 45 行分配，SRAM22 构建不能因此换到别的存储分支。

## 验收

1. **模型。** 正式 `link_fx` 模型配 `final_rx8.json` / `final_rx_lr.json`，与实验模型（`results/link-low-rate/model/` 的 `lr_ref` 及其依赖）在三种速率 × AWGN / QS7 / QS7.5 / 强信号下，软值、译码输入、译码位、AGC、Finger 指派全部逐值一致。这样就沿用已有的 BER 验收，不重跑大样本。旧表的结果与修改前逐值一致。
2. **低速率功率跳变。** 用 `final_rx8` 和 `wide_f1` 在 4800 / 2400 各跑一次 ±10 dB 阶跃，报告锁定情况和恢复时间。这项以前没测过。
3. **顶层逐比特回归。** SRAM22 和全 DFF 两种构建：
   - `final_rx8.json` 跑全部 15 项，新表的黄金向量由正式模型生成。
   - 增加低速率用例：4800 / 2400 × AWGN / QS7 / QS7.5 / 强信号，`final_rx8` 和 `final_rx_lr` 都跑。每个用例的帧数要够触发回溯环绕和软值截顶。
   - 增加相邻帧切换速率的定向测试。顶层不便做的话，可以在 `rx_mrc_deint` + `rx_viterbi` 一级做，同时带输出反压。
   - `final_rx.json` 用阶段 14 的旧向量跑全部 15 项，`wide_f1` 和阶段 12 的表各至少一项。
   - 负例仍要能检出。另外人为改错低速率逻辑（去掉缩放、深度用回 40、漏掉一处掩码），确认测试能抓到。
   - 受影响的单元测试全部通过。测试台不许放宽数值比对，改动逐条说明。
4. **时序与电气。** `final_rx8.json`、`LINK_SRAM22`、阶段 14 的约束和流程：TT / SS / FF × 两种线负载的建立、保持、转换时间、负载电容全部通过，不用时序例外，不放宽时钟。`final_rx_lr.json` 至少做综合和 SS 两种线负载。
5. **等价。** 用 `check_equiv.sh` 证明 `final_rx8` 的映射网表与映射前一致，并带至少 8 个改错对照。
6. **位宽。** 在展开后的 RTL 上核对：37 个节点、Viterbi 各量、新增的累加和缩放中间量都 ≤ 8 bit；乘积等例外列清楚，与实验报告的口径一致。
7. **面积。** 同口径给出 `final_rx`、`final_rx_lr`、`final_rx8` 的标准单元、宏、合计和触发器数，并拆出：低速率修复增加多少，为时序加的寄存器多少。实验副本是 647,482 µm²，差异要说明。
8. **试验布局。** 用 `place.tcl` 的同一设置跑 `final_rx8` 的 SS 角，报告 `repair_design` 前后的裕量、违例和面积，与阶段 14 的 733,300 µm² 对比。如果面积减小后密度或宏位置需要调整，同时保留一份设置不变的结果。

某一项做不到就如实写明，不要为了通过而缩小范围。

## 边界

- 可以改：`hardware/link/rtl/`、`hardware/link/tb/`、`hardware/link/scripts/`、`hardware/link/sta/`、`matlab/link_fx/`（缺省行为逐比特不变）。
- 可以新建：上面两张位宽表、`results/link-rx8/`（不进 git）、`ai_docs/design/link-rx8-rtl.md`，并在 `ai_docs/README.md` 的 design 表加一行。
- 不要改：已有位宽表、`hardware/link/search/`、`hardware/link/cost/`、`hardware/link/noise/`、`matlab/` 其他目录、`docs/`、`material/`、`results/` 下已有目录。
- 直接在当前检出的 `main` 上改，不切分支，不执行 git 写操作，由我审核后提交。
- 不用 sudo。cherry-lite 最多 7 个 MATLAB，综合、STA、布局合计不超过 8 个线程，`nice -n 10`；cherry-server 最多 8 个 MATLAB，只能写 `~/cdma-link-8bit/`。别人的任务不要动。没有截止时间。
- 看到不影响 BER 的面积优化机会，只记到报告的建议里，这一轮不做。
- 代码注释用英文，只写必要的。

## 交付

报告 `ai_docs/design/link-rx8-rtl.md`（中文）：先写结论，再写配置字段、每处 RTL 改动及延迟、上面 8 项验收的数据、复现命令、没做到的内容。每个数字能对应到 `results/link-rx8/` 下的文件。

最终回复 20 行以内：8 项验收逐项是否通过、三张表的面积、最差时序裕量、试验布局面积、没做到或没验证的内容、文件路径。
