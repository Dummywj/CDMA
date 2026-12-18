# `rx_top` 78.6432 MHz 整机映射后静态时序验证

## 1. 结论

以 `main` 基线 `eded155`、`final_rx.json`（与 `bisect_extreme.json` 逐字节一致）、`SYNTHESIS` 和 `LINK_SRAM22` 为输入，复现阶段 13 之后的两宏扁平化面积网表。**当前映射在 TT、SS、FF 三角均无法满足 78.6432 MHz（12.715657552 ns）建立时间要求。** 最坏路径均为 `rx_fingers` 内部的 `finger → pil_acc_q[0]`，主要延迟来自未缓冲的高扇出控制/译码网络。SS 最差建立裕量为 −106.174 ns；FF 有 89 个输出端点不满足本次假设的外部保持时间，整机内部寄存器到寄存器的保持检查均通过。

| 角 | Setup WNS (ns) | Setup TNS (ns) | Setup 违例端点 | Hold WNS (ns) | Hold TNS (ns) | Hold 违例端点 | 推算最短周期 (ns) / 频率 (MHz) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| TT | −61.805 | −101,278.711 | 4,655 | +0.031 | 0 | 0 | 74.521 / 13.42 |
| SS | −106.174 | −215,617.620 | 5,285 | +0.051 | 0 | 0 | 118.890 / 8.41 |
| FF | −38.464 | −50,687.282 | 3,354 | −0.045 | −2.419 | 89 | 51.180 / 19.54 |

各角的 setup/hold 均有 7,530 个实际受约束端点。WNS 是其中最小裕量（通过时为正数），TNS 为每个违例端点最坏负裕量之和，计数不重复累计同一端点的多条路径及两个边沿。表中最短周期按相同单时钟及不确定度的 `T − WNSsetup` 计算，与 OpenSTA `report_clock_min_period` 一致，内部和含端口路径的计算结果相同。上述频率仅是本版单元选择、负载和时序模型的建立时间数学边界；降低频率不能消除 FF 保持违例和电气违例。关键单元负载、转换时间严重超出 Liberty 表征范围，数值存在明显外推误差，不能据此承诺 8.41 MHz 或给出签核频率。

两块 SRAM22 的输出到寄存器路径在三角均通过建立/保持检查。Viterbi `512×32` 的寄存器到宏路径也全部通过建立/保持检查。RAKE 共享 `256×32` 的最差寄存器到宏写数据建立裕量为 TT −1.479 ns、SS −12.918 ns，需处理其外围高扇出选择逻辑；宏输入转换时间本身也有违例。

本次是综合后、映射级 STA，包含真实标准单元和真实 SRAM 的 Liberty 弧、实际连接引脚电容与显式 I/O 约束。时钟为理想时钟，走线电容设置为零，没有布局、时钟树、SPEF、RC 角、时钟偏斜、OCV 或提取后信号完整性模型。尚未做时序驱动映射、缓冲、尺寸优化或布局布线，因此不构成物理实现签核。RTL、位宽、算法、接口、时钟和既有面积基准均未修改。

## 2. 复现输入、工具与库

工具为 Yosys 0.33（`2584903a060`）和 OpenSTA 3.1.0（`3b80c08c3d`）。Yosys 沿用旧结果 [synth.ys](../../results/link-sram2/final_sram22_2macro/synth.ys) 的逐文件读取顺序、宏定义、`hierarchy -check -top rx_top; synth -top rx_top -flatten; dfflibmap; abc -fast; opt_clean`。ABC 使用原 TT Liberty，无额外延时目标或面积优化开关。使用一次映射网表分析所有时序角；每角同时装入相应的 HD 标准单元 Liberty 和两个宏 Liberty。

| 库组 | 来源及版本 | 条件 |
| --- | --- | --- |
| 原始 HD TT（综合与主 TT STA） | [OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/tree/202c7fccbce32e86db899c54b0a0f0484f869cc3/flow/platforms/sky130hd/lib)，提交 `202c7fcc…`，Liberty revision 1.0，SHA-256 `ec0e1067a35c8bf20b11e58d1e8ac53326067e4dac84a125cc1b917a3518d0d9`，与本机安装的旧基准库一致 | TT 25 °C / 1.80 V |
| HD 同系列 SS、FF、归档 TT | [Google FOSS EDA MPW-005 slot-011 sky130A PDK 快照](https://foss-eda-tools.googlesource.com/third_party/shuttle/sky130/mpw-005/slot-011/+/3a076350716fa07ce6182ce1107a8284f649581e/pdks/sky130A/libs.ref/sky130_fd_sc_hd/lib/)，提交 `3a076350716fa07ce6182ce1107a8284f649581e`（2022-04-30），Liberty revision 1.0，Git blob `bcbbe6c…` (SS)、`44fec32…` (FF)、`9e40bd3…` (TT) | SS 100 °C / 1.60 V，FF −40 °C / 1.95 V，TT 25 °C / 1.80 V |
| SRAM22 两宏 | [ucb-substrate/sram22_sky130_macros](https://github.com/ucb-substrate/sram22_sky130_macros/tree/de0a9a7cdabf941c807a5ab35864f80d97fccfea)，提交 `de0a9a7cdabf941c807a5ab35864f80d97fccfea`，Liberty revision 1.0，Liberate MX 23.1.3.126.isr3 2024-11 表征 | TT/SS/FF 与 HD 各 PVT 匹配 |

原始 ORFS TT 目录只有 TT 文件，SS/FF 采用归档 sky130A PDK 的同名真实标准单元 Liberty，均覆盖网表中实际使用的 65 种标准单元。归档 TT 与 ORFS TT 的文件哈希不同，并且默认扇出负荷字段不同。为核对分发版本差异，另用同一网表、归档 TT 和 TT SRAM 重跑，WNS、TNS、端点数、关键路径及电气违例数与主 TT 完全一致。归档 SS/FF/TT 的 `default_fanout_load` 为 0，OpenSTA 发出 Warning 1171，逐引脚电容模型正常参与计算，实际连接扇出独立统计。归档文件确认了工艺、电压、温度和时序模型，未从文件推断其与 ORFS 的 open_pdks 精确构建版本完全相同。所有库及 LEF 的完整下载地址、Git blob 校验值、SHA-256、RTL 和脚本哈希记录于 `manifest.json`，再现流程不依赖旧结果中的库副本。

执行（仓库根目录，`--output` 应为全新目录）：

```sh
python3 hardware/link/sta/run.py --output results/link-rx-sta-78mhz/replay \
  --reference results/link-sram2/final_sram22_2macro
```

`--reference` 可省略；若已有缓存，可用 `--lib-dir results/link-rx-sta-78mhz/verified/libs`，每个文件仍按固定 blob 校验。该命令生成位宽头、综合脚本、JSON 与 Verilog 网表，运行三角加归档 TT 复核，检查日志完成标志、汇总数据及连通性。使用缓存完整重跑与首次四角结果一致；另执行无缓存下载，所有固定库文件及 LEF 均下载并通过 Git blob 校验（`download-check.log`）。原始报告、复现命令中的数据目录及本次实际运行结果见 [results/link-rx-sta-78mhz/verified](../../results/link-rx-sta-78mhz/verified/)。

## 3. 约束和覆盖度

本任务无实际板级 I/O 时序合同，采用以下显式同步接口假设，所有时间均为 ns，电容为 pF。I/O 参数可直接在 [rx_top.sdc](../../hardware/link/sta/rx_top.sdc) 中查看。

| 约束项 | 数值/假设 |
| --- | --- |
| 时钟 | `clk`，`1000.0 / 78.6432` ns，50% 占空比，理想时钟，转换时间 0.138 ns |
| 时钟不确定度 | setup 0.200 ns，hold 0.100 ns，固定预留，尚无 CTS 实际偏斜 |
| 数据输入驱动 | 384 个非时钟输入位均使用理想外部驱动源，指定固定 0.138 ns 转换时间，无有限驱动电阻/单元的负载相关延迟 |
| 输入延迟 | 相对 `clk` 上升沿，max +2.000 ns，min +0.200 ns，包含 `rst`、配置、ADC、valid/ready 控制 |
| 输出延迟 | 91 个输出位，max +2.000 ns，min −0.200 ns（假设外部建立 2 ns、保持 0.2 ns） |
| 输出负载 | 每位 0.020 pF，内部仅计 Liberty 引脚电容；走线电容 0、无走线电阻 |
| 复位 | 顶层 `rst` 是同步复位，仍作为有正常输入延迟和转换时间的时序数据输入检查；Viterbi 的 `rst_n` 是其反相逻辑。两块 SRAM `rstb` 均固定为 1，RTL 通过 `ce` 屏蔽复位，故 `rst → ce` 等路径保留 |
| 例外 | 无 `false_path`、`multicycle_path`、`set_case_analysis`、人为禁用弧或忽略低频配置端口 |

顶层输出保持约束等效于理想捕获时钟边沿之后 0.300 ns 的最早数据到达要求。固定输入转换时间假设会理想化外部驱动，特别是 `rst` 的 1,800 个物理负载，故端口及复位到内部路径对真实接口实现敏感。内部最坏建立路径在上述 I/O 假设中由内部寄存器发起和捕获。

### 网表与覆盖核对

| 项目 | 实测 |
| --- | ---: |
| 标准单元实例 | 52,105（含 `dfxtp_1` 7,346 个） |
| `sram22_512x32m4w8` | 1，`u_viterbi.gen_unified_sram.u_viterbi_sram` |
| `sram22_256x32m4w8` | 1，`gen_shared_rake_sram.u_rake_sram` |
| 标准单元面积 | 356,529.44 µm² |
| 两宏 LEF 面积 | 198,908.6016 + 123,328.7232 = 322,237.3248 µm² |
| 总面积 | 678,766.7648 µm² |
| 残留 RTL memory / process | 0 / 0 |
| 无驱动的已使用位、多驱动位、无负载的已驱动位 | 0 / 0 / 0 |
| 与旧 `final_sram22_2macro` 比较 | cells、netnames、stat 中的 `rx_top` 字典全部相等 |

网表中只有两宏 `rstb` 直接常量连接，所有其他叶单元均由真实库解释。Yosys `read_liberty -lib` 后 `check -assert` 报告 0 problems；各角 OpenSTA `link_design -no_black_boxes` 成功，实例数 52,107。`all_registers` 返回 7,348 个标准单元寄存器/宏、7,348 个时钟引脚和 7,441 个数据检查引脚（7,346 个 DFF D + 95 个宏数据输入）。实际覆盖 7,346 + 93 个动态宏输入 + 91 个输出 = 7,530 个端点。两宏 `rstb` 为唯一常量检查端点，`report_disabled_edges` 恰好报告四条由常量禁用的 setup/hold 检查弧；没有组合环或用户约束禁用的弧。`check_setup -verbose` 四次均返回 1，无缺失时钟、输入/输出延迟、未约束端点或环路告警；`report_checks -unconstrained` 无 unconstrained 组。逐端点 TSV 与从网表独立枚举的所有动态端点集合完全相等，WNS/TNS/违例端点数由逐端点数据独立复核与 OpenSTA 原生汇总一致。

每角报告 65 种实际标准单元的代表实例边，组合单元均有各输入到输出的时序弧，`dfxtp_1` 有 clk→Q、setup、hold 和脉宽弧。两块宏的实例报告都显示正确 Liberty cell 和连接，每角包含 64 条宏 clk→dout 与 95 条 setup、95 条 hold 弧（含两条常量 `rstb` 检查）。无缺失 Liberty cell、无法解析网表、未建模的叶实例或未知时序弧告警。Yosys 综合日志已有 FIR 移位数组转寄存器、Liberty 中未被使用的 scan/带使能 FF 复杂功能表达式和 ABC 多输出门警告；实际映射使用普通 `dfxtp_1`，没有对应被跳过的 scan cell。OpenSTA `report_parasitic_annotation` 报告 52,554 个无 SPEF 注记驱动点，0 个部分注记点，符合本次无布线模型的实验设定。相关核查均在 `yosys.log`、各角 `sta.log`、`disabled_edges.rpt`、`unconstrained.rpt`、`netlist_audit.json` 中保留。

## 4. 内部关键路径及违例分布

### 4.1 最差 setup 路径

三角最坏均从 `$auto$ff.cc:266:slice$35495/Q`（`u_fingers.finger`/`mf_finger`）到 `$auto$ff.cc:266:slice$35143/D`（Q 对应 `u_fingers.pil_acc_q[0]`），同一时钟的相邻上升沿，均是内部 DFF→DFF。`rx_fingers.sv` 第 77–91、145 行的动态 Walsh 选择、累加器选择、符号变换和加法，以及 `finger` 的共享控制/写使能被 ABC 扁平化；两个中间控制门驱动数百个负载。以下延迟为完整路径报告的四个主要驱动及其余逻辑之和（不含接收 setup / uncertainty）。

| 路径段 | 扇出 | TT 延迟 (ns) | SS 延迟 (ns) | FF 延迟 (ns) |
| --- | ---: | ---: | ---: | ---: |
| 源 DFF clk→Q (`finger`) | 176 | 2.981 | 4.864 | 2.214 |
| `clkinv_1` `$...141710/Y` | 160 | 3.673 | 6.692 | 2.357 |
| `nor2_1` `$...173794/Y` | 945 | 27.346 | 44.952 | 19.061 |
| `clkinv_1` `$...173810/Y` | 593 | 31.786 | 44.857 | 22.030 |
| 其他组合逻辑 | — | 8.369 | 16.961 | 5.210 |
| 数据到达时间 | — | 74.155 | 118.326 | 50.872 |
| 目的 DFF setup | — | 0.166 | 0.363 | 0.107 |
| 时钟不确定度 | — | 0.200 | 0.200 | 0.200 |
| 所需周期（到达 + setup + uncertainty） | — | 74.521 | 118.890 | 51.180 |

TT 源 FF 的引脚负载为 0.416 pF（176 扇出），`nor2_1` 负载 2.220 pF，`clkinv_1` 负载 1.308 pF。仅后两级延迟合计 59.131 ns，约占 TT 到达时间 80%。SS 后两级合计 89.809 ns，占到达时间 76%。这些超载驱动器的时序查表显著外推，甚至在后续反相器出现 0.000 ns 输出 slew；由此可以确认严重的驱动/电气问题并定位瓶颈，但外推延迟的绝对精度有限。完整逐门延迟、负载、转换时间及逻辑网名在 `overall_max.rpt` / `dff_to_dff_max.rpt`。

### 4.2 其他模块

由每个 setup 端点的最差路径、并将映射 DFF Q 位反查到 RTL 公开网名获得下表。一个综合后网可能有多个 RTL 模块别名，因此按每端点唯一 Q 位的确定性别名进行统计，跨模块别名应结合实际 RTL 驱动解释。表列主要瓶颈的源→目的和 WNS，不把跨接口同一端点重复计入总体 TNS。

| 代表路径（RTL Q 网名） | TT WNS (ns) | SS WNS (ns) | FF WNS (ns) |
| --- | ---: | ---: | ---: |
| `u_fingers.finger → u_fingers.pil_acc_q[0]` | −61.805 | −106.174 | −38.464 |
| `u_search.samples_since_chip[0] → u_search.coh_im_ram[9/62][5]` | −36.252 | −69.744 | −20.557 |
| `u_mf.tap_group[1] → mf_i[0]`（亦名 `u_delay.mf_i[0]`） | −28.175 | −53.238 | −15.793 |
| `u_ma.finger → hhat_q[3]` | −6.879 | −23.251 | −0.612 |
| `u_ma.finger → RAKE SRAM/din[12]` | −1.479 | −12.918 | +2.712 |
| `u_mrc.state[6] → u_viterbi.gen_unified_sram.write_data[5/6]`（同一位的字节打包别名） | +1.572 | −9.771 | +5.783 |
| `cfg_load → u_pn.sys_chip_count[6]` | +2.361 | −6.327 | +5.810 |

TT 的端点统计中 Searcher 有 2,923 个负裕量，MF/Delay 共有 606 个（按别名归属），Fingers 350 个，MA 172 个，RAKE 宏输入 32 个。SS 共有 5,285 个负裕量端点，其中 Searcher 2,937 个；RAKE 宏 34 个。这说明修复单一最坏路径后仍需迭代整机时序。所有角、模块别名分组数据见 `endpoint_modules.tsv`，逐端点起止点和裕量见各角 `endpoints_max.tsv` / `endpoints_min.tsv`。

### 4.3 I/O 与 hold

| 路径类别 | TT setup / hold (ns) | SS setup / hold (ns) | FF setup / hold (ns) |
| --- | ---: | ---: | ---: |
| DFF→DFF | −61.805 / +0.338 | −106.174 / +0.744 | −38.464 / +0.185 |
| Primary input→DFF 或 SRAM | +0.319 / +0.068 | −7.977 / +0.051 | +3.706 / +0.070 |
| DFF 或 SRAM→primary output | +7.467 / +0.088 | +4.927 / +0.423 | +8.480 / −0.045 |
| Primary input→primary output | +6.909 / +0.031 | +5.568 / +0.116 | +7.419 / −0.008 |
| `rst`→任意端点 | +0.319 / +0.031 | −7.977 / +0.051 | +3.706 / −0.008 |

SS 的最坏输入建立路径为 `rst → u_fingers.pilot_walsh[0]`，包含 2.000 ns 外部输入延迟。该路径到达 19.935 ns，所需到达 11.957 ns。整机 setup 违例端点各自最差路径在三角皆由寄存器发起，故整体失败与输入延迟假设无关。

TT 的整机最差保持路径 `rst → bit_valid` 经一个 NOR，输入延迟 0.200 ns + 门延迟 0.131 ns = 到达 0.331 ns，要求 0.300 ns，裕量 +0.031 ns。SS 最差为 `rst → RAKE SRAM/ce`，到达 0.312 ns，要求 0.260 ns，余 +0.051 ns。FF 最差为 Viterbi `frame_done` FF（`$auto$ff.cc:266:slice$100092/Q`）直连输出，clk→Q 为 0.255205 ns，要求 0.300 ns，余 −0.044795 ns。FF 全部 89 个保持违例端点为输出端口，TNS −2.419 ns；其内部 DFF→DFF 和 SRAM 两侧保持裕量仍为正。在确定外部接收器保持需求及实际时钟偏斜后，应重查这些接口，并按需要插入保持延迟单元/缓冲器。降低主时钟频率对同边沿保持要求没有帮助。

## 5. SRAM22 实例级读写路径

读定义为宏 `dout → DFF/D`（包含宏 clk→Q）；写定义为 DFF/CLK 发起、宏 `addr/din/wmask/we/ce` 捕获（包括地址和控制）。另报告所有来源到宏输入的最坏值，监测 `rst` 直接控制等 I/O 路径。

| 宏及类别 | TT setup / hold (ns) | SS setup / hold (ns) | FF setup / hold (ns) |
| --- | ---: | ---: | ---: |
| RAKE `256×32` 读 | +8.354 / +3.341 | +4.744 / +6.232 | +9.888 / +2.116 |
| RAKE `256×32` 寄存器→宏 | −1.479 / +0.259 | −12.918 / +0.633 | +2.712 / +0.128 |
| RAKE `256×32` 全部来源→宏 | −1.479 / +0.068 | −12.918 / +0.051 | +2.712 / +0.070 |
| Viterbi `512×32` 读 | +8.304 / +3.660 | +4.685 / +6.828 | +9.849 / +2.318 |
| Viterbi `512×32` 寄存器→宏 | +10.490 / +0.203 | +8.691 / +0.503 | +11.168 / +0.095 |
| Viterbi `512×32` 全部来源→宏 | +10.152 / +0.071 | +8.691 / +0.055 | +10.280 / +0.074 |

最坏读建立路径三角一致，RAKE `dout[25] → u_ma.center_tag[3]`，Viterbi `dout[8] → u_viterbi.gen_unified_sram.soft_byte[0]`（亦名 `symbol_a[0]`）。最坏宏输入建立路径在 RAKE 三角一致，`u_ma.finger`（`$auto$ff.cc:266:slice$39406/Q`）→宏 `din[12]`。源 FF 扇出 353，TT clk→Q 5.636 ns、0.830 pF 负载、7.628 ns slew；下一级反相器扇出 215，其 TT 延迟 6.031 ns。两级将到达时间推至 11.667 ns，随后 1.970 ns 的打包/仲裁逻辑把输入到达推至 13.637 ns，超过宏 setup 和不确定度预留后的 12.158 ns 要求。SS 更严重，宏输入实际到达 24.779 ns、要求 11.861 ns。Viterbi TT/SS 最坏写路径 `phase[10] → addr[0]`，FF 为 `write_pending → din[11]`。

各读写最差建立路径的延迟组成如下，组合延迟取数据到达减源 clk→Q，另加 0.200 ns setup 不确定度。

| 角 | 路径 | clk→Q (ns) | 组合延迟 (ns) | 目的 setup (ns) | 到达 (ns) |
| --- | --- | ---: | ---: | ---: | ---: |
| TT | RAKE 读 | 3.359 | 0.683 | 0.120 | 4.042 |
| SS | RAKE 读 | 6.155 | 1.317 | 0.299 | 7.472 |
| FF | RAKE 读 | 2.163 | 0.385 | 0.079 | 2.548 |
| TT | Viterbi 读 | 3.676 | 0.441 | 0.095 | 4.117 |
| SS | Viterbi 读 | 6.744 | 0.822 | 0.265 | 7.566 |
| FF | Viterbi 读 | 2.364 | 0.239 | 0.064 | 2.602 |
| TT | RAKE 寄存器→宏 | 5.636 | 8.001 | 0.357 | 13.637 |
| SS | RAKE 寄存器→宏 | 9.047 | 15.732 | 0.654 | 24.779 |
| FF | RAKE 寄存器→宏 | 4.224 | 5.333 | 0.246 | 9.557 |
| TT | Viterbi 寄存器→宏 | 0.584 | 1.252 | 0.190 | 1.836 |
| SS | Viterbi 寄存器→宏 | 1.055 | 2.397 | 0.373 | 3.452 |
| FF | Viterbi 寄存器→宏 | 0.547 | 0.636 | 0.165 | 1.183 |

保持最坏读端点为 RAKE `dout[30] → u_mrc.gen_shared_deint_sram.rmw_word[30]`、Viterbi `dout[2] → trace_word[2]`。最坏内部写保持路径在三角一致，RAKE `rmw_word[25] → din[25]`、Viterbi `write_mask[0] → wmask[0]`。两宏所有来源最坏输入保持均落在 `rst → ce`，并通过本次 I/O 假设。任一宏输出直接组合返回本宏输入的路径报告均为 `No paths found`，符合读输出寄存后再处理的结构。

输入 pin group 最差建立裕量（含 I/O 来源），逐端点的保持值及起止点均保存于 `macro_input_slacks.tsv`：

| 宏 | pin group | TT (ns) | SS (ns) | FF (ns) |
| --- | --- | ---: | ---: | ---: |
| RAKE | addr | +6.722 | +1.855 | +8.727 |
| RAKE | din | −1.479 | −12.918 | +2.712 |
| RAKE | wmask | +0.201 | −8.860 | +3.820 |
| RAKE | we | +6.872 | +2.210 | +8.773 |
| RAKE | ce | +8.548 | +5.358 | +9.833 |
| Viterbi | addr | +10.490 | +8.691 | +11.188 |
| Viterbi | din | +10.506 | +8.782 | +11.168 |
| Viterbi | wmask | +11.367 | +10.341 | +11.766 |
| Viterbi | we | +11.282 | +10.203 | +11.686 |
| Viterbi | ce | +10.152 | +9.726 | +10.280 |

宏输出实际负载取每位连接的引脚电容（包括上升/下降边沿的最差值），无布线电容。512×32 每位扇出 2–4，256×32 每位 1–3，与旧映射结果一致。TT/SS/FF 各自最大引脚负载如下：

| 宏 | TT (fF) | SS (fF) | FF (fF) |
| --- | ---: | ---: | ---: |
| 512×32 | 9.288 | 9.233 | 9.365 |
| 256×32 | 7.341 | 7.321 | 7.339 |

此处输出负载均在旧 [宏级筛选](link-sram-rtl.md) 13 fF 假设以内，因而模型化的近端读路径尚有余量。实际 SRAM 输出表征网格、走线和接收端放置仍需后端复查。完整的读写路径报告见各角 `rake_read_*`、`rake_write_*`、`rake_input_*`、`viterbi_read_*`、`viterbi_write_*`、`viterbi_input_*`，逐位宏输出负载见 `macro_output_loads.tsv`。

## 6. 电气检查、扇出与延迟可信度

| 项目 | TT | SS | FF |
| --- | ---: | ---: | ---: |
| Max transition 违例引脚数（OpenSTA 原生计数） | 23,228 | 34,923 | 17,198 |
| Max capacitance 违例引脚数 | 128 | 218 | 83 |
| Max fanout 违例（库无 max fanout 约束） | 0 | 0 | 0 |
| RAKE 宏输入 max transition 违例引脚 | 40 | 41 | 30 |
| Viterbi 宏输入 max transition 违例引脚 | 1 | 11 | 1 |
| Clock min pulse width 最少裕量 (ns) | +5.986 | +5.713 | +6.068 |
| Clock min period 最少裕量 (ns) | +9.659 | +7.200 | +10.729 |

三角 max slew、max capacitance 最坏均为 `$abc$141655$auto$blifparse.cc:386:parse_blif$173794/Y`（`nor2_1`，945 个负载）。TT 上限 1.494 ns，实测 37.779 ns；cap limit 0.086070 pF，实际 2.220246 pF，超出 25.8 倍。SS 对应转换时间 60.638 ns（上限 1.479 ns）、电容 2.195749 pF（上限 0.050364 pF）。FF 转换时间 26.655 ns（上限 1.495 ns）、电容 2.235997 pF（上限 0.120860 pF）。宏 `default_max_transition` 为 0.351 ns，例如 TT 的 RAKE `wmask[0]` 已达 1.167 ns。宏本体 `min_period` 和 `min_pulse_width` 角点检查均通过，无恢复/移除检查路径（本版标准 DFF 和顶层复位为同步）。电气检查详细报告均保留。

Liberty 没有 `max_fanout` 限制，0 违例不能用于推断扇出设计合理性。`fanout.tsv` 从网表逐位计数，`clk` 扇出 7,348（TT 引脚电容最大 14.247 pF），`rst` 扇出 1,800（4.448 pF，外部固定 slew 理想化），非时钟内部最大的 DFF Q 为 `$auto$ff.cc:266:slice$43305/Q`（961 负载）。上述最差路径上的 NOR 和反相器分别有 945、593 个负载。另有 ABC 组合门扇出 704、616、594、567、538、516 等。高扇出不仅单独带来电气违例，还直接导致 WNS 极大负值。即使理想无走线，本版映射已经存在严重电气违规，需先对这些实际驱动器和网络做合法尺寸和缓冲优化，再解释优化后关键组合逻辑延时。

## 7. 有依据的后续修复方向

1. **优先做时序/负载驱动的单元映射与高扇出缓冲。** 旧版采用 `synth -flatten` + `abc -fast` 进行面积估算，当前单驱动器过载是最坏 WNS 的主要组成。先用目标 12.715658 ns、实际库电容/转换限制、负载估计进行逻辑重映射与缓冲/驱动尺寸优化。对 `finger`、译码选择、Searcher DFF 存储读写网络、FIR `tap_group` 和同步复位做网络分支和缓冲树修复，再检查所得面积和所有角的电气合法性。这一步可能改变面积，需将新结果作为独立实验，并保留原映射。缓冲后的关键路径还需重新审查，不能把当前各级外推延时简单减掉后视为已经达标。
2. **若逻辑映射优化后仍不足，分解最坏组合级。** Fingers 的 `pilot_walsh[{finger,chip_index}]`、定点符号变换及动态累加器多路选择可考虑按 finger 局部控制或预先寄存选择结果；Searcher 每码片 64 拍扫描、MF 每 ADC 样点 16 拍的流式预算需逐拍保持，不能直接在反馈回路插拍而丢失吞吐。应以新综合网表和原 MATLAB 逐比特回归验证任何 RTL 改动。
3. **RAKE SRAM 输入端优先让打包/仲裁控制与写数据在发起写入前稳定。** `u_ma.finger` 的 353/215 扇出级和 `din`/`wmask` 在 SS 的负裕量为依据。可将写地址/数据/掩码形成后就近寄存或局部门控；对共享 SRAM 的端口优先级、每符号 4,096 拍预算、帧末解交织 drain 和所有相关时序重新核查。Viterbi 宏周边已有较宽松的 setup 读写裕量，但也有输入 slew 违例，应纳入电气修复。
4. **收敛真实 I/O 和布局布线后的保持。** 确定 ADC/配置/下游采样时序及复位分配再设置外部 min/max；对 FF 输出最短路径、SS 复位到 RAKE CE 小裕量及全部宏写保持做实际 CTS+RC 多角复查。电气修复及重新映射亦会改变短路径，最终需后端按物理约束做 hold 修复。当前周期预算分析只能说明 RTL 调度在目标频率下的能力，测得的 STA 结果不能支撑现映射达到该频率。

## 8. 原始结果与代码索引

- [run.py](../../hardware/link/sta/run.py)、[analyze.tcl](../../hardware/link/sta/analyze.tcl)、[rx_top.sdc](../../hardware/link/sta/rx_top.sdc)、[summarize.py](../../hardware/link/sta/summarize.py)。
- [verified/manifest.json](../../results/link-rx-sta-78mhz/verified/manifest.json)、[synth.ys](../../results/link-rx-sta-78mhz/verified/synth.ys)、[yosys.log](../../results/link-rx-sta-78mhz/verified/yosys.log)、[netlist_audit.json](../../results/link-rx-sta-78mhz/verified/netlist_audit.json)、[stat.json](../../results/link-rx-sta-78mhz/verified/stat.json)、[mapped.json](../../results/link-rx-sta-78mhz/verified/mapped.json)、[mapped.v](../../results/link-rx-sta-78mhz/verified/mapped.v)、[checked.json](../../results/link-rx-sta-78mhz/verified/checked.json)、[download-check.log](../../results/link-rx-sta-78mhz/verified/download-check.log)。
- [metrics.tsv](../../results/link-rx-sta-78mhz/verified/metrics.tsv)、[path_summary.tsv](../../results/link-rx-sta-78mhz/verified/path_summary.tsv)、[endpoint_modules.tsv](../../results/link-rx-sta-78mhz/verified/endpoint_modules.tsv)、[electrical.tsv](../../results/link-rx-sta-78mhz/verified/electrical.tsv)、[fanout.tsv](../../results/link-rx-sta-78mhz/verified/fanout.tsv)、[macro_input_slacks.tsv](../../results/link-rx-sta-78mhz/verified/macro_input_slacks.tsv)、[macro_output_loads.tsv](../../results/link-rx-sta-78mhz/verified/macro_output_loads.tsv)。
- [TT](../../results/link-rx-sta-78mhz/verified/tt/)、[SS](../../results/link-rx-sta-78mhz/verified/ss/)、[FF](../../results/link-rx-sta-78mhz/verified/ff/)、[归档 TT](../../results/link-rx-sta-78mhz/verified/tt_archive/)。每角目录内有 `sta.log`、全部端点 slack TSV、最坏详细路径报告和 JSON、电气/脉宽/周期检查、时钟与复位连接报告、禁用弧和未约束检查。

相关设计依据：[两宏最终面积与逐比特验证](link-sram-2macro.md)、[SRAM22 宏级时序与集成验证](link-sram-rtl.md)。
