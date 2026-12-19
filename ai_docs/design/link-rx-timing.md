# rx_top 双 SRAM22 接收机时序修复

## 结论

在 cherry-lite 上，以 `f682f6231ff9` 为起点，采用 `SYNTHESIS`、`LINK_SRAM22`、`final_rx.json`。**78.6432 MHz 映射网表通过 TT、SS、FF 两种负载下的 setup、hold、max transition 和 max capacitance 检查**。计入线容时最小 setup 裕量 0.513 ns，全部测试中最小 hold 裕量 0.01049 ns。总面积 698,917 µm²，比旧基线增加 2.97%。SRAM22 和全 DFF 各 15/15 项通过，另有 3 项参数化顶层回归和四组单元回归通过。

**物理实现仍有风险。** 在一版实验性 SS 布局上，复位到 RAKE 使能的路径出现 −17.10 ns。OpenROAD 按位置修复后，整机最差裕量升至 +2.19 ns，面积变为 733,300 µm²。尚未做 CTS、布线或提取签核。这个结果说明统一的扇出线容无法包住复位树长线，不能用映射结果直接承诺芯片频率。

## 实验与根因

[原 STA 依据](link-rx-sta.md)中的库版本、PVT、时钟周期 1000/78.6432 ns、时钟转换时间 0.138 ns、setup/hold 不确定度 0.200/0.100 ns、同步输入 max/min 2.0/0.2 ns、输出 2.0/−0.2 ns、20 fF 外部负载均沿用。未引入时序例外或禁用弧。Yosys 0.33（2584903a060，含随附 ABC）、OpenSTA 3.1.0（3b80c08c3d）。原始重跑的 cells、netnames、stat 与旧 `verified` 完全相同，见 [base 审计](../../results/link-timing/base/netlist_audit.json)。

### setup WNS 对比，单位 ns

同一阶段六组条件共用一份网表。S0 是修改 RTL 前单独保存的流程结果。另将最终 S2 脚本应用于原 RTL，单列为 S0 复核，便于分离映射和 RTL 收益。

| 负载 | 角 | 原始 | S0 | S0 复核 | S1 | S2 |
|---|---|---:|---:|---:|---:|---:|
| 零线容 | TT | −61.805 | −0.441 | +0.288 | +7.314 | +7.049 |
| 零线容 | SS | −106.174 | −12.626 | −10.961 | +3.312 | +3.128 |
| 零线容 | FF | −38.464 | +4.674 | +4.762 | +7.719 | +7.561 |
| 估算线容 | TT | −140.809 | −2.465 | −3.577 | +6.577 | +5.837 |
| 估算线容 | SS | −205.948 | −16.359 | −18.238 | +1.146 | +0.513 |
| 估算线容 | FF | −99.137 | +3.401 | +2.290 | +7.537 | +7.049 |

- 旧映射有扇出 945 的 NOR、961 的 Q 和 1,800 的同步复位，SS 零线容有 34,923 个 slew、218 个电容违例。S0 修复后最差路径由 Finger 变为 MF。SS 零线容流程先改善 93.548 ns。按最终流程做受控比较，映射改善 95.213 ns，RTL 再改善 14.089 ns。旧网表严重外推，差值只能表征报告变化。
- S0 用 SS 进行 DFF 映射和 ABC `-D 12715 -constr`，包含映射、buffer、upsize、dnsize。ABC 外部源为 buf_2、输出 5 fF。过滤单电源设计不使用的 lpflow。首版简单分树仍有 SS 带线容 66/9 个 slew/cap 违例，[调整现有缓冲尺寸后](../../results/link-timing/s0b/electrical.tsv)清零。所有映射后驱动，包括 Q、宏输出、输入，都进入扇出检查。小门直接负载限 3，超过时加树，每分支至多 10 项。宏的 93 个动态输入各用 buf_4 隔离，91 位外部输出各串 buf_1。后者消除了原 FF 的 89 个 hold 违例。
- 时序模式用真实 HD buf_4 驱动 `rst`，驱动输入 slew 为 0.138 ns，其余输入沿用 SDC。S2 的 rst 直接扇出 1，非时钟最大扇出 10。SS 带线容测得 rst slew 0.048207 ns，驱动负载增加 0.020325 ns 延迟。时钟 8,513 个负载，仍为理想时钟，交给 CTS。
- 线容模型在 Liberty 引脚电容和端口外部负载之外，对每条非时钟网按实际负载数加 2 fF/负载，无线阻。依据为 [ORFS sky130hd setRC.tcl](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/blob/202c7fccbce32e86db899c54b0a0f0484f869cc3/flow/platforms/sky130hd/setRC.tcl) 的 met1 0.172375 fF/µm，等效每个负载约 11.6 µm 局部走线（约 4.3 行高）。这是短线敏感性实验，长线和拥塞需另查。
- S1 的最后一轮带线容仍有十级串行 maj3 进位路径，最差 −0.421 ns。只从 ABC 候选集中移除 maj3，改由等价门实现，升至 +1.146 ns。STA 仍读取完整原库。S2 保留此映射，按 SS 每个输入上升/下降电容较大值加线容估算分支负载，超过 55 fF 用 buf_2，其余可用 buf_1，保持宏端专用驱动。只用小缓冲的试验余量约 0.082 ns。

### 保持与电气

表中为 hold 最小裕量（ns）。写指寄存器到宏，读指宏到寄存器。每阶段整机值包含所有端口。

| 条件 | 原始 | S0 | S1 | S2 | S2 寄存器间 | RAKE 写/读 | Viterbi 写/读 |
|---|---:|---:|---:|---:|---:|---:|---:|
| TT | .031 | .173 | .173 | .173 | .241 | .332 / 3.358 | .320 / 3.674 |
| SS | .051 | .370 | .318 | .318 | .572 | .764 / 6.258 | .744 / 6.849 |
| FF | −.045 | .010 | .010 | .010 | .120 | .173 / 2.130 | .169 / 2.331 |
| TT 带线容 | .038 | .195 | .195 | .195 | .255 | .396 / 3.394 | .385 / 3.710 |
| SS 带线容 | .065 | .427 | .347 | .347 | .596 | .884 / 6.318 | .858 / 6.909 |
| FF 带线容 | −.040 | .026 | .026 | .026 | .131 | .219 / 2.152 | .213 / 2.353 |

S0、S0 复核、S1 和 S2 的六组电气计数均为 0/0，含宏引脚 0.351 ns 限制。S2 六组 setup/hold TNS 均为零。SS 带线容最小 slew 裕量 0.087958 ns，最小电容裕量 4.793 fF。零线容 SS 最差为 MRC 控制到软输出寄存器，加线容后变为 Viterbi `step_idx[1] → write_data[0]`。FF 最短为 `frame_done` 输出，约 10 ps 的余量对外部时钟偏斜敏感。

每角独立核对 8,685 个 setup 及 hold 端点，含 8,501 个有数据源的 D、93 个宏输入和 91 个输出。另有 10 个 MF 上下界 D 直接接字面常量，及两宏常高 rstb，在 [审计](../../results/link-timing/s2/netlist_audit.json)逐引脚列出。常量没有到达路径，Q 发起的路径照常分析。无未驱动、多驱动、空载驱动、残留 memory 或 process。所有角 `check_setup` 均通过。额外的归档 TT 结果一致。对 ABC 后的 36,042 个单元和 29 组端口做了[连接核对](../../results/link-timing/check.log)，去掉新增的 1,724 个缓冲并忽略 2,400 个同极性缓冲替换后逐引脚相同。审核时补做了映射前后的组合等价证明，见文末“审核补充”。

## RTL 改动与周期

各次修改使用缓存的 `awgn_9600_2_1` 两帧快速比对，并复查 SS 带线容。中间记录在 `results/link-timing/{mf,finger,search,manager,rake,vit,front,refine}.quick` 和同名子目录。顶层端口、位宽表、算法节点及舍入饱和规则保持不变。

| 模块 | 关键改动 | 调度结果 |
|---|---|---|
| rx_pn_gen | 配置相位分低 8 位、上 7 位并行求和，再并入进位。48 位计数器每字节预存下一次进位，只在配置或实际码片推进时更新 | 配置多 1 拍，最坏 383 拍启动上限，ready 之前不收 ADC |
| rx_agc | 寄存 Q 平方，待能量写回后再比较门限 | 块尾第 3 拍改第 5 拍，早于下一次第 16 拍采样 |
| rx_mf | 选抽头、原始乘积、量化、组增量及饱和界限、反馈、输出分级 | 接受后第 23 拍出结果，比原来多 7 拍。busy 与 sample_ready 只跟随 16 拍的抽头调度，末组仍可接下一样点 |
| rx_delay_buf、rx_top | 两端口分别锁存取模后的地址和有效位，独立单测保留默认异步读。顶层启用两路地址寄存 | 读多 1 拍，最大 age 79，下一次写不会覆盖待读条目 |
| rx_searcher 前馈 | 每次扫描仅在没有新样点时递减基准年龄，当前 strobe 单独补 1。地址、样点、量化、PN 解扩与前值读、相干和、瞬时能量、IIR 差值、步长和更新分级 | 每拍发射 1 项，最多 64 项。索引、符号、首尾标志和 valid 随数据推进，首项在原发射时刻锁定旧窗口元数据。新 accept_chip 和旧末项同拍也不混窗。能量链多 9 拍 |
| rx_searcher 判决 | 预读下一个管理地址。两次细化和两次分配各保持工作槽 6 拍，依次选候选、计算阈值乘积和比较再提交 | 多 20 拍。常用窗口 155→184 拍，hooks 的 64 项窗口 200→229 拍，低于 256 拍 |
| rx_fingers | 每径依次寻址、取样、解扩、Walsh 符号、累加，预取旧累加值。缩放拆成移位、乘法、量化 | 两径在第 2 和 7 拍取样，早于第 16 拍写。每码片 10 拍，符号末另加 8×3 拍，最坏 34/64 拍 |
| rx_pilot_ma | 减旧值、加新值分别先锁存加法器操作数，保留写仲裁和段号逻辑 | 两宏构建导频 12→16 拍，DFF 8→12 拍 |
| rx_mrc_deint | 乘数、实虚积、权重和累加分离，每径 6 拍。软输出增加一级可反压寄存，等 ready 时保持 | MRC 到 STORE 共 13 拍，共享 SRAM 再用 3 拍读改写。无反压帧末 384×3+1 = 1,153 拍排空，DFF 为 385 拍，均在 4,096 拍内 |
| rx_viterbi | 仅统一宏模式在读捕获时预选分支代价，最小值和同分替换比较移入下一捕获槽。最后一项在进入归一化时提交 | 译码本身未增加拍数。末软码后最多 219,156 拍，含装载 220,309 拍。DFF 分别为 105,028 和 105,413，低于 384×4,096 拍帧预算 |

MF 分组的等价依据如下。设每个已量化乘积在累加器 LSB 下的舍入增量为 a、b、c。因为已有累加值是该格点上的整数，向正无穷取半的舍入可先作用于增量。令 C 为原饱和函数，L/H 为上下轨中的低值和高值。原式 `C(C(C(x+a)+b)+c)` 等于把 `x+a+b+c` 夹到 `[C(C(L+b)+c), C(C(H+b)+c)]`。由平移与区间截断的复合可得，即使中途触轨后折回也成立。用反向平移的两条界限并行比较，组首预清反馈，不改变节点精度。对 final_rx 做了 [Yosys SAT 四拍检查](../../results/link-timing/check_mf.log)，验证流水后的组结果与三个原 fx_add_s 串联一致。另以 [50,000 拍脉冲、间隙和复位](../../results/link-timing/gaps.log) 对照旧 MF，ready 一致，valid 平移 7 拍，2,185 对结果一致。

## 面积及回归

标准单元统一按 TT Liberty 统计，宏 LEF 固定 123,328.7232 + 198,908.6016 µm²。

| 阶段和结果 | 标准单元 µm² | 两宏合计 µm² | 整机 µm² | 相对上步 µm² |
|---|---:|---:|---:|---:|
| [基线 base](../../results/link-timing/base/metrics.tsv) | 356,529.44 | 322,237.32 | 678,766.76 | — |
| [S0 s0b](../../results/link-timing/s0b/metrics.tsv) | 356,858.51 | 322,237.32 | 679,095.83 | +329.07 |
| [S1 s1](../../results/link-timing/s1/metrics.tsv) | 391,058.81 | 322,237.32 | 713,296.13 | +34,200.30 |
| [S2 s2](../../results/link-timing/s2/metrics.tsv) | 376,680.02 | 322,237.32 | 698,917.34 | −14,378.79 |

[S0 复核 s0final](../../results/link-timing/s0final/metrics.tsv) 的原 RTL 用最终流程为 669,723.09 µm²。DFF 由 7,346 增至 8,511，增加 1,165 位，约 23,322 µm²，主要是 MF 和 Searcher 的流水以及共享算术的输入寄存。未扩大 RAM 或新增宏。S2 有 4,190 个 buf_1、222 个 buf_2、93 个 buf_4。进一步可评估 Walsh 配置冗余、存储结构和复位树物理分区。

| 回归 | 结果 |
|---|---|
| [final_rx SRAM22](../../results/link-timing/reg_sram22/summary.csv)、[final_rx DFF](../../results/link-timing/reg_dff/summary.csv) | 各 13 个 Verilator 正例、1 个 Icarus 正例、1 个 Verilator 1-LSB 负例，均符合预期。每种构建的 13 个正例共 77 帧、7,780,671 个 MF 样点、3,818 对能量、12,584 个译码位。两组负例均在样点 0 抓到实际 (−1,−1) 与扰动后 (0,−1) 不同 |
| [wide_f1](../../results/link-timing/param/wide.csv)、[阶段 12 qs015](../../results/link-timing/param/summary.csv) | 带宏定义自动回退，wide 的 awgn_9600_2_1 及 bisect_best 的 awgn_9600_2_2、qs_7.5_4 全通过，阶段 12 生成头与缓存逐字节相同 |
| [前端](../../results/link-timing/frontend.units.log) | 宽表和 5 窄表各 3 个流式正例，PN 初相与回绕测试、Icarus 短测、MF 负例通过 |
| [Searcher](../../results/link-timing/search.units.log) | 13 个 Verilator 正例、Icarus directed、能量负例通过 |
| [RAKE](../../results/link-timing/rake.units.log) | 17 个 DFF 正例，含 final_rx、宽表三速率两信道和 5 窄表，final_rx 和宽表 MRC 负例通过。共享 SRAM 仲裁由顶层覆盖 |
| [Viterbi](../../results/link-timing/vit.units.log) | 统一宏 9 帧和宽表 DFF 34 帧各通过 Verilator、Icarus 和负例，另 5 组随机宽表通过 |

测试台只调整等待与拍号。前端 `stream_tick` 在下一采样周期偏移 7 拍核对 MF，尾部增加 7 拍排空，块尾 AGC 比较改到第 5 拍，PN 等待上限 382→383。顶层 Searcher 等待上限 200→256，与独立 Searcher 测试和 4 码片预算一致。保留所有数值比较、计数检查、有效位检查和扰动，未改黄金向量。仿真器为 Verilator 5.020、Icarus 12.0。

## S3 布局可行性

从 [Precision Innovations 的 Ubuntu 22.04 amd64 包](https://github.com/Precision-Innovations/OpenROAD/releases/download/2024-12-14/openroad_2.0-17598-ga008522d8_amd64-ubuntu-22.04.deb) 得到 OpenROAD v2.0-17598-ga008522d8，包 SHA-256 为 `40ed178396b0276a5d5dfbbe695c9de9aac9088157a6655be02b39a0cef07207`。Ubuntu 24.04 上用 dpkg-deb 解包到 `results/link-timing/s3/local`，依赖使用 apt-get download 获取 Qt5、tclreadline 等，另解包 Ubuntu 22.04 的 libpython3.10，运行时用局部 LD_LIBRARY_PATH 和 TCLLIBPATH。未用 sudo。来自 [ORFS 固定版本](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/tree/202c7fccbce32e86db899c54b0a0f0484f869cc3/flow/platforms/sky130hd) 的 tech LEF、合并单元 LEF、setRC.tcl 与原两块 SRAM22 LEF 均实读成功。

[布局脚本](../../hardware/link/sta/place.tcl)在 1100×1100 µm die 留约 20 µm 边，宏 R0 放在左下、右下，随机 I/O、目标密度 0.60，非时序驱动全局布局再合法化，使用 OpenROAD 的 placement RC 估算。仅运行 SS，时钟仍理想。[完整记录](../../results/link-timing/s3/s2-place.log)和[修复后 DEF](../../results/link-timing/s3/placed.def)。

| SS 实验 | setup / hold ns | slew / cap 违例报告行 | 面积 µm² |
|---|---:|---:|---:|
| S2 初始布局 | −17.10 / +0.42 | 3,273 / 438 | 698,917 |
| repair_design 后重新合法化并估算寄生 | +2.19 / +0.42 | 0 / 0 | 733,300 |

初始最差是 `rst → RAKE/ce`，到达时间 29.21 ns。物理修复插 124 个缓冲，调整 7,616 个实例，最差转为 MRC 控制到软输出。优化后的物理设计未回灌到 S2 的综合网表。后续应按真实引脚位置、宏通道及供电规划重排，预留宏边界并按物理位置分配复位和高扇出译码。布局后先用三角库和 placement RC 修电气、setup，随后用 sky130hd clkbuf 系列做 CTS、传播时钟，重做合法化及 setup/hold 修复，重点盯 FF 输出、SRAM 输入 slew 和复位。最终以全局布线寄生及详细布线后提取的 SPEF、多角和真实外部采样合同复核。

## 复现

仓库根目录运行。旧的 `results/` 输入均只读，以下用新子目录。已保存的 [原 RTL 快照](../../results/link-timing/original/)也可从上述起点的 `hardware/link/rtl` 提取。原始面积映射仍是默认选项，`--wire-ff 0` 可只跑原有角。旧源码换路径会使网表 src 字符串不同，本次基线结构核对在原路径修改前完成。

```bash
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
ulimit -c 0
h=hardware/link
r=results/link-timing
o=$r/replay
mkdir -p "$o"
sta=(python3 "$h/sta/run.py" --lib-dir results/link-rx-sta-78mhz/verified/libs)
"${sta[@]}" --rtl-dir "$r/original" --mapping area --output "$o/base"
"${sta[@]}" --rtl-dir "$r/original" --mapping timing --drive 4 --allow-maj3 --output "$o/s0b"
"${sta[@]}" --rtl-dir "$r/original" --mapping timing --output "$o/s0final"
"${sta[@]}" --mapping timing --drive 4 --output "$o/s1"
"${sta[@]}" --mapping timing --output "$o/s2"

reg=(python3 "$h/tb/top/regression.py" --reuse-vectors --jobs 1 --build-jobs 1)
for mode in sram22 dff; do
    opts=()
    if [ "$mode" = sram22 ]; then opts=(--sram22); fi
    dest=$o/reg_$mode
    mkdir -p "$dest/final_rx"
    cp -r results/link-sram2/reg_$mode/final_rx/{awgn*,qs*,hooks,step} "$dest/final_rx/"
    "${reg[@]}" --output "$dest" --full-table "$h/widths/final_rx.json" "${opts[@]}"
done
mkdir -p "$o/wide/wide_f1" "$o/qs015/bisect_best"
cp -r results/link-rtl/top/regression/wide_f1/awgn_9600_2_1 "$o/wide/wide_f1/"
cp -r results/link-verify/round2/rtl/bisect_best/{awgn_9600_2_2,qs_7.5_4} "$o/qs015/bisect_best/"
"${reg[@]}" --output "$o/wide" --quick --sram22
"${reg[@]}" --output "$o/qs015" --sram22 --table "$h/widths/search/qs015/bisect_best.json"
for suite in frontend search rake vit; do
    bash "$h/scripts/replay_rx_units.sh" "$suite" "$o/units"
done

mkdir -p "$o/placement"
cp "$r"/s3/{sky130_fd_sc_hd.tlef,sky130_fd_sc_hd_merged.lef,setRC.tcl} "$o/placement/"
export RX_STA_DESIGN="$PWD/$o/s2" RX_STA_SDC="$PWD/$h/sta/rx_top.sdc"
tools="$PWD/$r/s3/local"
export LD_LIBRARY_PATH="$tools/usr/lib/x86_64-linux-gnu:$tools/opt/or-tools/lib"
export TCLLIBPATH="$tools/usr/lib/tcltk/x86_64-linux-gnu/tclreadline2.3.8"
script="$PWD/$h/sta/place.tcl"
(cd "$o/placement" && "$tools/usr/bin/openroad" -threads 1 -no_init -exit "$script")
```

[S2 清单](../../results/link-timing/s2/manifest.json)记录库地址、哈希和工具版本。最终明细见[逐类路径](../../results/link-timing/s2/path_summary.tsv)、[宏输入](../../results/link-timing/s2/macro_input_slacks.tsv)、[电气](../../results/link-timing/s2/electrical.tsv)和[模组端点](../../results/link-timing/s2/endpoint_modules.tsv)。S1 首次汇总因常量 D 无到达路径触发端点断言，确认 10 个字面常量后单独登记并在同一份 STA 输出上重新运行 `summarize.py`。S2 完整流程一次通过。

## 审核补充（Claude，2026-12-19）

- **独立复跑**：用当前 RTL 重跑 `run.py --mapping timing`，映射网表（去掉 src 注释）与 S2 相同，各角 WNS 完全一致；SRAM22 顶层回归 15/15 通过。两种构建的 143 个黄金向量文件与 `results/link-sram2/` 逐字节相同，各用例比对计数与修复前相同。
- **组合等价**：在 8,511 个 DFF 和两块宏的引脚处切开，用 ABC `cec` 比较 `dfflibmap` 之后、ABC 之前的逻辑与最终 `mapped.json`，8,697 个输出全部等价。12 个 NAND2→NOR2 突变全部检出。复现：`hardware/link/sta/check_equiv.sh results/link-timing/s2 <新目录> 12`。
- **门级仿真**：用 Liberty 函数模型回放 `awgn_9600_2_1`、`qs_7_4`、`awgn_2400_2_2`、`hooks`，译码比特和 AGC 增益一致。同样的突变在 `awgn_9600_2_1` 上只检出 4/16，灵敏度低，不作主要证据。
- 原始记录在 `results/link-timing/review/`。
