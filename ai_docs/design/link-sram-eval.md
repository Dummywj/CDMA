# sky130 接收机存储宏面积评估

日期：2026-11-21  
分支：`link-sram`  
范围：只评估最终接收机表 `hardware/link/widths/final_rx.json` 对应的存储，未修改 RTL、位宽表、噪声模型或面积模型。

## 结论

按现有 78.6432 MHz 时钟和分时架构，最合适的组合是用 SRAM22 的单端口宏替换大数组，并把需要的窄字打包到 8/16/32/40 bit 宏字中。`surv_ram` 使用 `sram22_512x32m4w8`，Viterbi 的路径度量、输入软值、分支度量和 `dec_buf` 合并使用一个 `sram22_256x32m4w8`，导频和搜索器分别使用 `sram22_256x32m4w8` 与 `sram22_128x40m4w20`，`traffic_ram` 使用 `sram22_128x16m4w8`，解交织使用 `sram22_512x8m8w1`。数值中加入了 5% 的直接端口适配开销和 10% 的打包/调度开销，未加入宏 halo。

存储面积由模型的 1,343,965 µm² 降到约 **809,312 µm²**。在逻辑面积沿用 199,001.67 µm² 的前提下，接收机总面积约 **1,008,313 µm²**，比模型总面积 1,542,966.86 µm² 少 534,654 µm²（34.65%），比完整 Yosys 映射的 1,650,781.98 µm² 少 642,469 µm²（38.91%）。这些是宏边界加 wrapper 的估算值，尚未经过宏级布局布线。

用户给出的数组清单和 RTL 一致。`dec_buf` 为 192 bit，`branch_metric` 为 24 bit，两者合计 216 bit。最终表的存储总量为 33,156 bit。

## 时钟、访问和周期预算

设计文档选择 `f_clk = 64 f_chip = 78.6432 MHz`，每个 ADC 样点 16 拍，每个码片 64 拍，每个符号 4096 拍，每个 20 ms 帧约 1,572,864 拍。依据为 [`link-rtl.md` §0.2](link-rtl.md) 的固定分时计划。以下周期数均来自当前 FSM，未假设更高的时钟频率。

| 数组 | RTL 访问模式 | 同时读写 | 地址序列和周期预算 | 所需端口 |
| --- | --- | --- | --- | --- |
| `surv_ram` | ACS 每拍写一个 survivor bit，traceback 每拍读一个 bit | ACS 与 traceback 分属不同阶段 | `state_idx` 0…255，`surv_row` 循环 40 行。每 trellis step 为 256 拍 ACS + 256 拍 normalize，traceback 每深度 40 拍。192 symbol 约 98,304 拍 ACS/normalize，仍远低于 1.57M 拍帧预算 | 1RW。同步读增加 1 拍即可在 traceback 状态中吸收 |
| `pm_raw`, `pm_even`, `pm_odd` | ACS 顺序读当前路径并写 `pm_raw`，normalize 顺序写偶/奇 bank | `pm_raw` 在 ACS 中有同址读写，偶/奇 bank 在 ACS 中读 | 256 状态顺序扫描。增加一拍读地址预取后仍可保持每状态两拍，Viterbi 帧占用约 200k 拍 | 1RW，或 1RW1R 以保留当前每状态一拍的读法 |
| `vit_in_even/odd` | LOAD 阶段写入，ACS 阶段每 symbol 读一对偶/奇软值 | LOAD 和 ACS 不重叠 | 384 个软值写入 384 拍，随后每 step 读一对，输入地址为 `step_idx` | 1RW，偶/奇值打包成一个 16 bit 字，读延迟由 ACS 预取吸收 |
| `dec_buf`, `branch_metric` | branch 阶段写 4 个度量，trace 阶段写 `dec_buf`，OUTPUT_BITS 读 `dec_buf` | 阶段互斥 | branch 4 拍，trace 每输出 bit 一拍，payload 最多 184 拍 | 1RW |
| `pilot_ram` | 每 finger 在 `READ_CENTER`、`READ_OUTGOING` 读，`SUBTRACT` 写当前样点 | 读写由 FSM 分离 | 每符号 2 finger × 4 状态 = 8 拍，远小于 4096 拍符号预算。地址为 `{pilot_ptr,finger}`，深度 254 | 1RW，宏读延迟放在已有 READ 状态 |
| `traffic_ram` | `READ_OUTGOING` 读，`SUBTRACT` 写 | 分离 | 同 `pilot_ram`，地址为 `{traffic_ptr,finger}`，深度 126 | 1RW |
| `coh_re/im` | 每扫描拍读当前 hypothesis 并写新累加值 | 同址读写 | `scan_idx` 0…63，每码片 64 拍。两路 I/Q 组成一个 32/40 bit 字 | 1RW，保留 old-data 读出语义 |
| `inst_e`, `avg_e` | 能量流水读前值并写更新值 | 同址读写，彼此可打包 | 每 1024 chip 产生一个 segment，24 个 segment 扫描后由 manager 顺序读 64 项 | 1RW |
| `deint_ram` | 帧内每符号写一次，帧末顺序读 384 项 | 写入和 drain 完全分离 | 每符号 4 拍，帧末 drain 384 拍，距下一帧仍有约 3700 拍余量 | 1RW |
| `rx_delay_ram` | 每 16 拍写一个 I/Q 样点，search 和 finger 两个年龄索引连续组合读 | 写与两个读可能同周期 | 环形地址 `index_at_age(newest, age)`，96 项。searcher 每码片 64 拍，finger 同时消费 | 1RW1R，或复制两份 1RW。单端口宏会改变两个读口的延迟/仲裁 |

## 宏数据和来源

面积均为 LEF `SIZE` 的乘积，单位为 µm²。下载的仓库只作为数据读取，未执行其中脚本。

| 宏 | 端口 | LEF 尺寸 | 容量 | 面积 | 面积/存储 bit |
| --- | --- | ---: | ---: | ---: | ---: |
| `sky130_sram_1kbyte_1rw1r_32x256_8` | 1RW1R | 479.78 × 397.50 | 8,192 | 190,712.55 | 23.28 |
| `sky130_sram_1kbyte_1rw1r_8x1024_8` | 1RW1R | 455.30 × 446.46 | 8,192 | 203,273.20 | 24.81 |
| `sky130_sram_2kbyte_1rw1r_32x512_8` | 1RW1R | 683.10 × 416.54 | 16,384 | 284,538.53 | 17.37 |
| `sram22_128x16m4w8` | 1RW，8 bit write mask | 250.84 × 224.32 | 2,048 | 56,268.43 | 27.47 |
| `sram22_128x40m4w20` | 1RW，20 bit write mask | 484.76 × 224.32 | 5,120 | 108,741.36 | 21.24 |
| `sram22_256x32m4w8` | 1RW，8 bit write mask | 422.88 × 291.64 | 8,192 | 123,328.72 | 15.05 |
| `sram22_512x8m8w1` | 1RW，1 bit write mask | 270.56 × 297.08 | 4,096 | 80,377.96 | 19.62 |
| `sram22_512x32m4w8` | 1RW，8 bit write mask | 443.28 × 448.72 | 16,384 | 198,908.60 | 12.14 |
| `DFFRAM` | DFFRAM 单端口 | 744.58 × 525.00 | 8,192 | 390,904.50 | 47.72 |

OpenRAM 预构建宏来自 efabless 仓库提交 `c2333394e0b0b9d9d71185678a8d8087715d5e3b`。仓库 README 说明当前发布 1 KB、2 KB、4 KB 配置，并区分 1RW、1RW1R 和 true dual-port。LEF 文件分别见 [1 KB 32×256](https://github.com/efabless/sky130_sram_macros_old/blob/c2333394e0b0b9d9d71185678a8d8087715d5e3b/sky130_sram_1kbyte_1rw1r_32x256_8/sky130_sram_1kbyte_1rw1r_32x256_8.lef)、[1 KB 8×1024](https://github.com/efabless/sky130_sram_macros_old/blob/c2333394e0b0b9d9d71185678a8d8087715d5e3b/sky130_sram_1kbyte_1rw1r_8x1024_8/sky130_sram_1kbyte_1rw1r_8x1024_8.lef) 和 [2 KB 32×512](https://github.com/efabless/sky130_sram_macros_old/blob/c2333394e0b0b9d9d71185678a8d8087715d5e3b/sky130_sram_2kbyte_1rw1r_32x512_8/sky130_sram_2kbyte_1rw1r_32x512_8.lef)。

SRAM22 宏来自提交 `de0a9a7cdabf941c807a5ab35864f80d97fccfea`。仓库 README 列出宏字数、宽度和已在 1.8 V、25 MHz 硅上验证的型号。LEF 文件见 [128×16](https://github.com/ucb-substrate/sram22_sky130_macros/blob/de0a9a7cdabf941c807a5ab35864f80d97fccfea/sram22_128x16m4w8/sram22_128x16m4w8.lef)、[128×40](https://github.com/ucb-substrate/sram22_sky130_macros/blob/de0a9a7cdabf941c807a5ab35864f80d97fccfea/sram22_128x40m4w20/sram22_128x40m4w20.lef)、[256×32](https://github.com/ucb-substrate/sram22_sky130_macros/blob/de0a9a7cdabf941c807a5ab35864f80d97fccfea/sram22_256x32m4w8/sram22_256x32m4w8.lef)、[512×8](https://github.com/ucb-substrate/sram22_sky130_macros/blob/de0a9a7cdabf941c807a5ab35864f80d97fccfea/sram22_512x8m8w1/sram22_512x8m8w1.lef) 和 [512×32](https://github.com/ucb-substrate/sram22_sky130_macros/blob/de0a9a7cdabf941c807a5ab35864f80d97fccfea/sram22_512x32m4w8/sram22_512x32m4w8.lef)。

DFFRAM 的真实 LEF 来自 Google FOSS EDA shuttle `mpw-001/slot-020`，文件 blob `c8359aea3fe591ed3243990409eb430231d1577b`，`SIZE 744.580 BY 525.000`，8 bit 地址和 32 bit 数据即 256×32 = 8,192 bit。文件见 [DFFRAM.lef](https://foss-eda-tools.googlesource.com/third_party/shuttle/sky130/mpw-001/slot-020/+/c8359aea3fe591ed3243990409eb430231d1577b/lef/DFFRAM.lef)。

OpenRAM 官方编译器为提交 `2f7b3866418ac1ce17ad959207a1489033d8c577` 的 [VLSIDA/OpenRAM](https://github.com/VLSIDA/OpenRAM/tree/2f7b3866418ac1ce17ad959207a1489033d8c577)。本机没有 `openram` 命令，当前 Python 环境也没有 `openram` 模块。在本次约一小时窗口内未安装完整 sky130 技术依赖，因此没有生成 custom macro。custom 面积采用已发布家族的 LEF 直接数值，误差来源主要是深度、宽度和外围电路变化，不能替代一次实际 OpenRAM 生成。

## 逐数组面积结果

基线是 `storage_calibration.json` 的 40.5346 µm²/bit。宏面积后的数值包含 wrapper 估算，直接字宽适配取 5%，需要字打包、读预取或端口调度取 10%。分摊到共享宏的数组按其逻辑 bit 数占共享宏有效 bit 数比例计算，因此共享宏总数不会重复计算。

Yosys 列使用 sky130 HD TT liberty，对每个深度×宽度数组生成临时 SystemVerilog wrapper，执行 `memory_map`、`techmap`、`dfflibmap`、`abc -fast` 和 `stat -liberty`。wrapper 保留一个同步写口和当前数组的读口数量，结果写入未提交的 [`results/link-sram/areas.csv`](../../results/link-sram/areas.csv)。

| 数组 | bit 数 | DFF 基线 µm² | Yosys 独立数组映射 µm² | 最佳实现 | 宏及 wrapper µm² | 节省 µm² | RTL 变化和风险 |
| --- | ---: | ---: | ---: | --- | ---: | ---: | --- |
| `surv_ram` | 10,240 | 415,074 | 428,417 | SRAM22 1RW，32 bit 字，40 行×8 字 | 218,799 | 196,275 | 增加 32 bit 写缓冲，连续 32 个 survivor bit 合成一次宏写。traceback 读延迟一拍。风险是 old-data 语义和行回绕验证 |
| `pm_raw` | 2,048 | 83,016 | 81,770 | 与 Viterbi 小数组共享 `sram22_256x32m4w8` | 44,582 | 38,433 | 共享宏有效容量按 32 bit 字对齐，ACS 读预取两拍/状态。需要确认 metric 的同址读写语义 |
| `pm_even/odd` | 2,048 | 83,016 | 85,105 | 同上 | 44,582 | 38,433 | 偶/奇 bank 打包成 16 bit 字，normalize 写入。风险是 ACS pipeline 与 `state_idx` 对齐 |
| `vit_in_even/odd` | 1,920 | 77,826 | 77,918 | 同上 | 41,796 | 36,031 | 每个地址存偶/奇各 8 bit，LOAD 仍按 384 个输入接受。读延迟在 ACS 前预取 |
| `dec_buf` | 192 | 7,783 | 9,082 | 同上 | 4,180 | 3,603 | 8 bit 对齐写入，OUTPUT_BITS 加一拍读延迟 |
| `branch_metric` | 24 | 973 | 1,287 | 同上 | 522 | 450 | 4 个 6 bit 度量装入一个 32 bit 字，branch 阶段写入 |
| `pilot_ram` | 6,858 | 277,986 | 271,166 | SRAM22 1RW，256×32，27 bit 样点加 5 bit 填充 | 129,495 | 148,491 | READ 状态吸收同步读一拍，SUBTRACT 使用 byte write mask。风险是 254 地址环与段 tag 对齐 |
| `traffic_ram` | 1,890 | 76,610 | 76,931 | SRAM22 1RW，128×16 | 59,082 | 17,529 | 15 bit 字填充到 16 bit，读写状态已分离 |
| `coh_re/im` | 1,792 | 72,638 | 113,689* | 与 `inst_e`、`avg_e` 共享 128×40 1RW | 64,408 | 8,230 | I/Q 合成 40 bit 字，扫描阶段保持同址读写。风险是累加器 old-data 语义 |
| `inst_e` | 768 | 31,131 | 48,724* | 与上项共享 | 27,604 | 3,527 | 每 segment 更新一次，和 `avg_e` 合并写 |
| `avg_e` | 768 | 31,131 | 48,724* | 与上项共享 | 27,604 | 3,527 | manager 读取阶段增加同步读等待 |
| `deint_ram` | 3,072 | 124,522 | 123,707 | SRAM22 1RW，512×8 | 84,397 | 40,125 | 384 个写地址保持不变，drain 读延迟一拍。风险较低 |
| `rx_delay_ram` | 1,536 | 62,261 | 78,341 | 保持 DFF | 62,261 | 0 | 两个年龄读口可能同周期发生，1RW1R 宏的最小尺寸和外围面积都不划算 |

带 `*` 的 Searcher 数值来自一个 128×40 共享 wrapper 的 211,136 µm² 映射面积，按逻辑 bit 比例分摊。Yosys 独立数组映射只包含数组、读 mux 和写译码，没有包含原模块算术或 FSM。

共享宏的逻辑容量为 Viterbi 小数组 7,456 bit 和 Searcher 5,120 bit。按实际填充后的字数，Viterbi 小数组使用 7,456 bit 的 32 bit 字槽，Searcher 使用 128×40 的全部 5,120 bit 容量。

## 端口选择和替代方案

`rx_delay_ram` 是唯一明确需要双读口的数组。`pilot_ram` 与 `traffic_ram` 每个数组本身都是单读单写，虽然两个数组在同一 `READ_OUTGOING` 状态各读一次，但它们使用独立宏。`surv_ram`、解交织和软值输入都可在阶段之间使用 1RW。`pm_raw` 的同址读写可以使用 1RW 的旧数据模式，也可用发布的 1RW1R 宏消除这一 RTL 风险。

如果不愿加入 Viterbi ACS 预取，发布的 `sky130_sram_1kbyte_1rw1r_32x256_8` 可容纳 Viterbi 四类小数组的 7,456 bit 填充数据，宏面积 190,713 µm²，加入 5% wrapper 后约 200,248 µm²，较当前 DFF 小数组基线 252,612 µm² 节省约 52,364 µm²。它的面积约比 SRAM22 单端口方案多 64,586 µm²。

DFFRAM 8,192 bit 宏的实测面积为 390,904.5 µm²，超过同容量 DFF 标定面积 332,059.4 µm²，且固定宏容量会造成小数组浪费。本评估没有把 DFFRAM 作为推荐实现。

## Break-even 和物理实现假设

按 40.5346 µm²/bit 和上述 wrapper，`sram22_128x16m4w8` 的面积等效阈值为 `59081.85 / 40.5346 = 1,458 bit`。这是单端口、可接受 16 bit 字填充时的最低 break-even。需要 1RW1R 的 1 KB OpenRAM 宏阈值为 `200248 / 40.5346 = 4,942 bit`。因此小于约 1.5 kbit 的单端口数组应继续用 DFF，1.5–4.9 kbit 取决于端口需求和宏形状，两个读口的 1.536 kbit `rx_delay_ram` 仍由 DFF 更优。

数字结果没有加入 halo、宏间距、供电网加宽和长距离 pin routing。OpenLane 的 [OpenRAM 教程](https://openlane.readthedocs.io/en/2023.09.07/tutorials/openram.html)在示例 floorplan 中为宏周围预留约 100 µm 级空间，实际芯片总面积会高于这里的宏边界和 wrapper 估算。SRAM22 与 OpenRAM 的 LEF pin 都集中在边缘，宏方向和相邻逻辑位置需要在 floorplan 阶段固定。

## 假设和待确认事项

1. 采用 [`link-rtl.md` §0.2](link-rtl.md) 的 78.6432 MHz 和 4096 拍/符号，不引入额外时钟目标。
2. 1RW SRAM 的同步读延迟均由现有 READ、TRACE 或 drain 状态吸收。需要在 RTL wrapper 仿真中检查 read-during-write 返回旧值还是新值。
3. 5% 和 10% wrapper 是估算，不是 Yosys 实测。它们覆盖字节拼接、部分写缓冲、地址重映射和少量控制寄存器，没有覆盖完整布局布线。
4. SRAM22 宏的行为模型带同步读和写 mask，实际 sky130 电源、时序和 hold 约束需使用其对应 Liberty 重新做 STA。
5. `rx_delay_ram` 若未来允许 search 和 finger 轮流取数，可重新评估 1RW 宏。当前 RTL 给出了两个组合读口，故本报告保持 DFF。
6. 需要用户确认的开放问题是 Viterbi 是否接受 ACS 每状态增加一拍，以及后端是否允许 SRAM22 宏作为工艺宏来源。若任一答案为否，Viterbi 小数组应退回 1RW1R OpenRAM 方案。
