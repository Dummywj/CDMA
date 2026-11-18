# 阶段 1 定点 RTL 实现与逐比特验证

## 当前状态

本阶段已建立参数化 SystemVerilog RTL、Icarus/Verilator/Yosys 流程和一个可复现的 golden smoke test。所有 RTL 位宽集中在 hardware/rtl/cdma_params_pkg.sv 及各模块参数中，修改宏或参数后可以重新综合。

当前通过的行为测试覆盖以下核心路径：

- 三路信道定点饱和求和
- 复数定点乘法，含最近舍入和饱和
- 参数化复数 FIR 的系数装载、延迟线和输出量化

测试平台为 hardware/tb/tb_stage1.sv，当前 golden 结果为逐比特整数比较，Icarus 输出 TB PASS。

## 工具验证

在项目根目录执行：

    TOP=cdma_stage1_core TB_TOP=tb_stage1 hardware/scripts/run_iverilog.sh
    TOP=cdma_stage1_core hardware/scripts/run_verilator.sh
    TOP=cdma_stage1_core hardware/scripts/run_yosys.sh

当前结果如下：

| 检查 | 结果 |
| --- | --- |
| Icarus 行为仿真 | 通过，TB PASS |
| Verilator lint | 通过，exit_code=0 |
| Yosys sky130 Liberty | 通过，exit_code=0 |
| Yosys Nangate45 Liberty | 通过，exit_code=0 |
| Yosys xc7 technology mapping | 通过，exit_code=0 |

资源数字和原始日志见 hardware/results/summary.md 及 hardware/results/yosys/。

## 覆盖边界

cdma_stage1_core 当前顶层连接的是发端的信道求和、PN 复数扩频和复数 Tx FIR。hardware/rtl/ 中已经提供 ADC、匹配 FIR、Searcher、导频估计、Rake 和软值接口的参数化模块或 wrapper，完整接收机时序级联、定点 Viterbi trellis 和 MATLAB 长帧端到端逐比特回放仍需后续接入。

因此，本阶段的资源数字是当前可综合顶层的基线，不能解释为完整 CDMA 收发链路的最终资源。阶段 2 的位宽搜索先使用理论开销模型，待各方案确定后再把结果写入这些参数并重新综合。

