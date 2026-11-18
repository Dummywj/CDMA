# 完整收发 RTL 资源

当前阶段一的各模块资源、存储容量和两个顶层的综合数据见 [resources.json](stage1/resources.json)。历史记录中的 ASIC 面积漏计了未映射的触发器。

## 历史 Tx 原型统计

本目录由 `hardware/scripts/run_yosys.sh` 和 `run_verilator.sh` 生成。完整原始日志在各工具子目录，输入文件清单和工具版本也随报告保存。

| 项目 | 结果 | 状态 |
| --- | ---: | --- |
| Yosys technology mapping 前 `$mul` | 98 | 实测，RTL 算子统计 |
| Yosys technology mapping 前 `$add` | 100 | 实测，RTL 算子统计 |
| Yosys technology mapping 前 `$sub` | 4 | 实测，RTL 算子统计 |
| Yosys technology mapping 前寄存器 `$dffe+$sdff+$sdffe` | 145 | 实测，RTL 算子统计 |
| sky130 映射 cell | 99,069 | 实测，Liberty 映射 |
| sky130 映射面积 | 636,466.672 | 实测，Liberty 面积单位 |
| Nangate45 映射 cell | 113,656 | 实测，Liberty 映射 |
| Nangate45 映射面积 | 122,105.438 | 实测，Liberty 面积单位 |
| xc7 LUT2/3/4/5/6 | 894/80/48/12/39，共 1,073 | 估算，Yosys technology mapping |
| xc7 `DSP48E1` | 98 | 估算，Yosys technology mapping |
| xc7 `FDRE` | 1,377 | 估算，Yosys technology mapping |
| xc7 BRAM | 0 | 估算，Yosys technology mapping |
| Verilator lint | exit_code=0 | 原始 RTL lint，通过但有 warning |
| Icarus 行为仿真 | exit_code=0，`TB PASS` | `tb_stage1.sv` ChannelSum/complex multiply/FIR golden 检查 |
| Vivado 对照 | 未运行 | `VIVADO_PART` 尚未指定 |

ASIC 日志未产生受约束时钟的关键路径延迟。Yosys 综合使用了结果目录中的 `compat_rtl/`，将 `always_comb` 改写为 `always @*` 以绕过 Yosys 0.33 的循环变量 latch 检查，原始 RTL 未修改。Icarus 日志还包含其对部分 `always_*` 常量选择的兼容性提示。
