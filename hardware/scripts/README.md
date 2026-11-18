# RTL 评估脚本

这些脚本用于在本机复现 RTL 的语法检查、综合和资源统计。脚本从
`hardware/rtl/` 自动收集 `.v`、`.sv` 和 `.vh` 文件，默认顶层名为
`cdma_stage1_core`，也可以通过环境变量 `TOP` 指定。

## 常用命令

```bash
cd /home/yuweijie/projects/cdma
TOP=<顶层模块> hardware/scripts/run_iverilog.sh
TOP=<顶层模块> hardware/scripts/run_verilator.sh
TOP=<顶层模块> hardware/scripts/run_yosys.sh
```

测试平台文件放在 `hardware/tb/`。Icarus 默认使用 `TB_TOP` 指定的测试平台
顶层，默认值为 `tb_<TOP>`。如果没有测试平台，Icarus 脚本会完成 RTL 编译
检查并明确标记仿真未运行。

`run_yosys.sh` 会分别尝试 sky130_fd_sc_hd 和 Nangate45 Liberty 库，并在
Yosys 支持时输出 Xilinx 7 系列的 LUT、FF、DSP 和 BRAM 估算。ASIC 报告的
面积和时序来自 Liberty 综合，FPGA 报告的资源来自 Yosys technology mapping。
工具不支持的项目会写入报告并保留原始日志。

Yosys 0.33 对部分 `always_comb` 循环写法会报告 latch。脚本会在结果目录
生成只供综合使用的兼容副本，将其改写成 `always @*`，原始 RTL 保持不变。
Verilator 直接检查原始 RTL，`-Wno-fatal` 只允许警告存在，真正的语法错误仍会失败。

环境变量如下。

| 变量 | 默认值 | 作用 |
| --- | --- | --- |
| `TOP` | `cdma_stage1_core` | RTL 顶层模块 |
| `TB_TOP` | `tb_${TOP}` | Icarus 测试平台顶层 |
| `RTL_FILES` | 自动发现 | 以空格分隔的 RTL 文件列表 |
| `TB_FILES` | 自动发现 | 以空格分隔的测试平台文件列表 |
| `CLOCK_PORT` | 空 | 可选时钟端口名，写入记录供后续时序约束使用 |
| `CLOCK_PERIOD_NS` | `10` | FPGA 估算使用的目标周期 |

脚本输出目录固定为 `hardware/results/`。每次运行会覆盖对应工具的
`latest/` 目录，同时保留原始命令和版本信息，便于逐字复现。
