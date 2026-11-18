# RTL 资源评估基线

## 完整收发定点基线

原始表记录早期 Tx 冒烟实验，旧 ASIC 面积缺少未映射触发器。当前基线、各阶段明细、存储器端口以及完整的 RTL 哈希见 [resources.json](../../hardware/results/stage1/resources.json)。运行 `python3 hardware/cost/calibrate.py` 和 `python3 hardware/cost/measure.py` 可重建标定和综合。当前流程先执行 dfflibmap 再执行 ABC，排除存储阵列后求标准单元面积，RAM/ROM 容量另报。两顶层按各一个计数，内部子模块用于诊断。

## 早期 Tx 原型实验（提交 cdcf9f8）

## 当前状态

评估脚本已经建立并已对当前顶层 `cdma_stage1_core` 运行。Icarus 测试平台已通过 ChannelSum、复数乘法和 FIR golden bit 检查。Yosys 两套 Liberty 综合和 xc7 technology mapping 已完成，原始报告保存在 `hardware/results/`。Vivado 已检测到但未运行，因为尚未指定器件型号。

## 已实测的本机工具与工艺库

| 项目 | 实测结果 | 证据命令 |
| --- | --- | --- |
| Icarus Verilog | `/usr/bin/iverilog`，12.0 stable | `iverilog -V` |
| Verilator | `/usr/bin/verilator`，5.020 2024-01-01 | `verilator --version` |
| Yosys | `/usr/bin/yosys`，0.33，git sha1 `2584903a060` | `yosys -V` |
| Vivado | `/opt/Xilinx/Vivado/2025.2/2025.2/Vivado/bin/vivado`，2025.2 | `vivado -version` |
| sky130 Liberty | `sky130_fd_sc_hd__tt_025C_1v80.lib` 可读 | `test -r /usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib` |
| Nangate45 Liberty | `NangateOpenCellLibrary_typical.lib` 可读 | `test -r /usr/local/share/yosys/liberty/nangate45/NangateOpenCellLibrary_typical.lib` |

`/home/yuweijie/hwtools/NangateOpenCellLibrary_typical.lib` 也存在，可作为 Nangate45 备份路径。没有发现可直接使用的 GF180、ASAP7 或商业工艺库文件。

以上是工具和文件存在性实测。

## 当前顶层的资源结果

下表来自 Yosys 0.33 的原始日志。`$mul`、`$add` 和寄存器项是 technology mapping 前的 RTL 算子统计，反映综合器看到的运算规模。ASIC 面积来自 Liberty 映射后的 `stat -liberty`。xc7 数字来自 Yosys `synth_xilinx -family xc7`，属于器件无关的映射估算。

| 指标 | sky130_fd_sc_hd | Nangate45 | Xilinx xc7 估算 |
| --- | ---: | ---: | ---: |
| technology mapping 前 cell 总数 | 621 | 621 | — |
| 乘法器 `$mul` | 98 | 98 | 已折叠进 DSP/LUT |
| 加法器 `$add` | 100 | 100 | 已折叠进 CARRY/LUT |
| 减法器 `$sub` | 4 | 4 | 已折叠进 CARRY/LUT |
| 寄存器 `$dffe + $sdff + $sdffe` | 145 | 145 | — |
| 映射后 cell 总数 | 99,069 | 113,656 | 2,695 |
| 映射后触发器 | 1,395 个 DFF 单元 | 1,395 个 DFF 单元 | 1,377 `FDRE` |
| 映射后面积 | 636,466.672 Liberty 面积单位 | 122,105.438 Liberty 面积单位 | — |
| LUT | — | — | LUT2 894、LUT3 80、LUT4 48、LUT5 12、LUT6 39，共 1,073 |
| DSP | — | — | 98 `DSP48E1` |
| BRAM | — | — | 0 |

Yosys 没有对该无约束 RTL 给出可引用的时钟周期或关键路径，因此时序列为未测量。ASIC 报告中的面积是 Liberty 单元面积求和，不能直接与 FPGA LUT 数比较。

为兼容 Yosys 0.33 对 `cdma_fir_complex.sv` 中 `always_comb` 循环变量的处理，脚本在 `hardware/results/yosys/latest/compat_rtl/` 生成了私有副本，将 `always_comb` 改写为 `always @*` 后综合。原始 RTL 未修改，Verilator lint 则直接检查原始 RTL。

## 可复现流程

在项目根目录执行以下命令。命令会把源文件清单、工具版本、完整 Yosys/Vivado 命令和原始日志写入 `hardware/results/`。

```bash
TOP=cdma_stage1_core TB_TOP=tb_cdma_stage1_core \
  hardware/scripts/run_iverilog.sh

TOP=cdma_stage1_core \
  hardware/scripts/run_verilator.sh

TOP=cdma_stage1_core \
  hardware/scripts/run_yosys.sh

# 只有已经确认的 Xilinx 器件型号才运行 Vivado 对照
TOP=cdma_stage1_core VIVADO_PART=<installed-xilinx-part> \
  hardware/scripts/run_vivado.sh
```

脚本默认收集 `hardware/rtl/` 顶层目录下的 `.v`、`.sv` 和 `.vh` 文件。需要固定文件集合时，可设置空格分隔的 `RTL_FILES` 和 `TB_FILES`。Icarus 没有测试平台时只做编译检查，并把状态标为 `compile_only`。Verilator 默认做 `--lint-only`，避免把没有 C++ 驱动的 RTL 误当成通过仿真。

## 结果口径

| 结果 | 来源 | 口径 |
| --- | --- | --- |
| ASIC 单元数、组合面积和 Liberty 延迟 | Yosys `techmap`、`abc -fast -liberty`、`stat -liberty` | RTL 综合后的实测结果，只有对应 `status.txt` 的 `exit_code=0` 才可引用。当前日志未提供受约束关键路径延迟 |
| FPGA LUT、FF、DSP、BRAM | Yosys `synth_xilinx -family xc7`、`stat` | 7 系列 technology mapping 估算，不等同于具体器件 Vivado 实现结果 |
| Vivado utilization/timing | `synth_design`、`report_utilization`、`report_timing_summary` | 指定器件和时钟约束后的对照实测，未设置 `VIVADO_PART` 时明确标为 `not_run` |
| Icarus/Verilator | 编译、lint 和测试平台输出 | 语法和行为检查，不提供面积或时序数值 |
| 乘法器、加法器、寄存器 | RTL 运算推断与综合后 cell 统计 | 已从当前 Yosys 原始报告提取。无法从工具推断的算子会标为工具不支持 |

`hardware/results/yosys/latest/asic-sky130/` 和 `asic-nangate45/` 保存两套 Liberty 原始日志。`fpga-xc7/` 保存 LUT/FF/DSP/BRAM 映射日志。`hardware/results/vivado/latest/` 保存 Vivado 原始 utilization 和 timing 报告。

## 尚未测量项目

- Icarus 当前只覆盖 `tb_stage1.sv` 中的 ChannelSum、复数乘法和 FIR golden 检查，完整链路测试仍未覆盖。
- Yosys FPGA 映射不能代表实际 Xilinx 器件布局布线后的时序和资源，需使用 Vivado 指定 `VIVADO_PART` 复核。
- 没有时钟端口或 `CLOCK_PORT` 未设置时，Vivado timing report 不能给出有意义的受约束时序。`CLOCK_PORT` 和 `CLOCK_PERIOD_NS` 必须随 RTL 接口填写。
- 综合工具对复杂 SystemVerilog、黑盒 IP 或行为级存储器的处理若失败，原始日志保留在结果目录，报告中按工具不支持处理。
