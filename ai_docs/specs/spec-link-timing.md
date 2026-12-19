CDMA 接收机 rx_top 时序修复（78.6432 MHz，TT/SS/FF）

# 任务

修复 `hardware/link/rtl/rx_top.sv`（编译定义 `LINK_SRAM22`，位宽表 `hardware/link/widths/final_rx.json`）的整机时序，使综合后映射网表在 78.6432 MHz（周期 12.7157 ns）下 TT / SS / FF 三角全部通过，功能与 MATLAB 定点模型保持逐比特一致，并尽量少增加面积。

仓库：`/home/yuweijie/projects/cdma`，分支已切到 `link-timing`，直接在这个检出上改。

先读：
- `ai_docs/design/link-rx-sta.md`：现有 STA 结论、覆盖核对和修复方向（必读）
- `ai_docs/design/link-sram-2macro.md`、`ai_docs/design/link-rtl.md`：双宏架构、周期预算
- `hardware/link/sta/`：现有 STA 流程（`run.py`、`analyze.tcl`、`rx_top.sdc`、`summarize.py`）
- `hardware/link/tb/top/regression.py`：逐比特回归

# 已知情况（请先自行复核，再据此行动）

现状：setup WNS 为 TT −61.8 / SS −106.2 / FF −38.5 ns，标准单元 356,529 µm²，两块宏 322,237 µm²，合计 678,767 µm²。

问题分两层：

1. **综合流程**：`synth -flatten` 加 `abc -fast`，没有延时目标，没有插缓冲，也没有调整驱动尺寸。例如一个 `nor2_1` 带 945 个负载，一个 `clkinv_1` 带 593 个负载。这一层贡献了大部分负裕量，并且使延迟数值落在 Liberty 表外，不可信。
2. **RTL 单拍路径过长**：缓冲修好之后预计仍会暴露，SS 角尤其明显。审阅代码时看到的可疑路径：
   - `rx_fingers`：`finger` →（经 `mf_finger`、`rx_top` 的 `finger_age`）→ `rx_delay_buf` 的取模地址计算和 96:1 读 → 量化 → PN 解扩 → 128:1 Walsh 选择 → 累加器选择、饱和加法 → 写回，全部在一拍内。DESPREAD 每码片只用 2 拍，预算 64 拍，有充足空间插寄存器。注意：两根 Finger 的读必须在下一次 `rx_delay_buf` 写入之前完成（写入间隔 16 拍），否则 `newest_index` 移动会读错样点。
   - `rx_searcher`：`search_age` 三项相加 → 96:1 读 → 量化 → 解扩 → `coh_*_ram` 读、饱和加法 → 移位量化 → `scl_*`。吞吐是每拍 1 个假设、64 拍跑满，不能降低吞吐，但这是前馈通路，同一假设约 64 拍后才再次访问，可以加流水级。注意：64 项扫描的最后一项与下一个 `accept_chip` 同拍，`pn_*`、`coh_first/last`、`inst_first/last`、`scan_idx`、写地址必须随流水级一起延迟；`start_sweep` 改窗口时也要保持原来的行为。
   - `rx_mf`：16:1 抽头选择 → 6×8 乘法与量化 → 三级串联饱和加法 → 输出量化，在一拍内。16 拍/样点跑满，可加流水级，但要核对 `sample_ready`、`busy` 和连续样点背靠背时的行为。
   - `rx_pilot_ma` 到共享 RAKE SRAM 的 `din` / `wmask`；`rx_mrc_deint` 的乘法和累加；`rx_pn_gen` 的 `cfg_load` 路径；同步复位 `rst`（1,800 个负载，现在靠理想输入转换时间掩盖）。

以上是线索，不是结论。以你实际跑出的 STA 为准。

# 步骤

**S0 只改流程，不改 RTL。** 给 `hardware/link/sta/run.py` 增加时序驱动的映射方式（保留原来的面积映射作为可选项，原结果必须仍能复现）。至少包括：ABC 延时目标与缓冲、驱动尺寸调整；寄存器输出、宏输出、`rst` 等 ABC 看作主输入的高扇出网络也要处理；建议用 SS 库做优化、三角检查。可以用更新版本的 Yosys 或其他开源工具，但只能装在用户目录或用 docker，不用 sudo，并记录版本和来源。S0 结束时单独记录一份结果，说明流程本身能解决多少。

**S1 改 RTL。** 按 S0 之后的真实关键路径逐条修，优先选择不增加存储位数的做法（插流水级、预先寄存选择结果、局部控制）。每改一处就跑快速回归，再看 STA。

**S2 收敛并回收面积。** 时序和电气都通过后，在仍然通过的前提下尽量减小面积。

**S3 可行性探查（只探查，不必做完）。** 确认能否在不用 sudo 的情况下得到可用的 OpenROAD（docker 镜像或预编译包），以及 sky130hd 的 tech LEF、单元 LEF 和两块 SRAM22 LEF 是否齐备。给出下一步做布局后时序（placement 寄生 + CTS）的具体方案。如果很顺利，可以跑一次 floorplan + placement 级的估计并报告，但不要在这里陷入长时间排障。

# 验收标准

1. **时序**：沿用 `rx_top.sdc` 的时钟、不确定度和 I/O 假设，TT / SS / FF 的 setup WNS ≥ 0，寄存器到寄存器、寄存器到宏、宏到寄存器的 hold WNS ≥ 0。FF 角输出端口原有的 89 个 hold 违例（最差 −0.045 ns）也要处理，或者说明为什么应由外部约束解决。
2. **连线余量**：当前模型连线电容为 0，过于乐观。另加一组带连线负载估计的 STA（自己选合理的模型，例如按扇出估算的线电容，并写明依据），三角 setup 也要通过。两组结果都报告。
3. **电气**：三角的 max transition、max capacitance 违例为 0，宏输入引脚（上限 0.351 ns）也算在内；`rst` 用有限驱动强度的驱动单元建模，不能再靠理想转换时间。时钟网络留给 CTS，单独说明。
4. **约束诚实**：不得放宽时钟周期或不确定度。不要用 `set_false_path`、`set_multicycle_path`、`set_case_analysis` 掩盖违例。如果某条路径确实是多拍或准静态的，先按单拍报告，再把例外方案和 RTL 依据写进报告，由我决定。
5. **功能**：
   - 顶层 `--sram22 --full-table hardware/link/widths/final_rx.json` 全部 15 项通过；默认 DFF 构建的同一矩阵全部通过；`rx_viterbi`、RAKE、Searcher、前端的单元测试中受改动影响的都要通过。
   - 黄金向量直接复用 `results/link-sram2/reg_sram22/final_rx` 和 `results/link-sram2/reg_dff`（复制到新的输出目录，用 `--reuse-vectors`），不要重新生成参考。
   - 宽位表 `wide_f1.json` 和阶段 12 的 `widths/search/qs015/bisect_best.json` 至少各跑一个用例，确认参数化没有被破坏。
   - 测试台只允许为适应新增延迟而改动握手或等待，不允许放宽任何数值比对。改了测试台要在报告里逐条说明。1-LSB 负例必须仍能检出。
   - 吞吐和周期预算：报告改动后的 Searcher 判决延迟、Finger、导频、解交织、Viterbi 拍数，说明都在预算内。
6. **面积**：按原口径（标准单元 + 宏 LEF）报告，并给出逐步增量：原始 → S0 → S1 → S2。没有硬上限，但如果增幅超过 10%，要说明钱花在哪里。

# 边界

- 可以改：`hardware/link/rtl/`、`hardware/link/sta/`、`hardware/link/tb/`（限上面的条件）、`hardware/link/scripts/`。原始结果写到 `results/link-timing/`（不进 git）。
- 可以新建：`ai_docs/design/link-rx-timing.md`，并在 `ai_docs/README.md` 的 design 表里加一行。除此之外不要改任何文档，`docs/` 一律不动。
- 不要改：`hardware/link/widths/`、`matlab/`、`material/`，以及 `results/` 下已有的目录（只读）。
- **不改变**位宽、舍入、饱和、算法、顶层端口。发现可以省面积的架构改动（例如 Walsh 码改用索引生成、DFF 阵列改锁存器或循环移位）只记录到报告的建议里，这一轮不做。
- 不执行任何 git 写操作（commit、push、switch、stash、reset），由我审核后提交。不用 sudo。不要动其他进程和其他仓库：这台机器上还有别的任务在跑，你的并发控制在 8 个线程以内。
- `ai_docs/design/rx-area-limit-survey.md` 由另一个任务生成，不要碰。
- 代码注释用英文，保持原有风格，只写必要的注释。

# 交付

报告 `ai_docs/design/link-rx-timing.md`（中文）写清：根因拆分（流程占多少、RTL 占多少）、每处 RTL 改动及其延迟影响、三角两种负载模型的前后对比表、电气结果、面积增量表、回归结果、复现命令、剩余风险和 S3 的结论。

最终回复控制在 30 行以内：结论（是否全部达标，没达标的逐项列出）、前后 WNS/面积对比、RTL 改动清单、回归结果、报告与结果路径、未决问题。没有做到或没有验证的内容直接写明。

Placement: cherry-lite (environment 1c3c6493-963f-4fdc-a8a8-df69ddcbaec5), the user named it.
