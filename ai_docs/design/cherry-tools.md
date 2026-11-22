# cherry RTL 与综合环境

在 `cherry@192.168.0.100`（Ubuntu 22.04）上，先加载环境，再从 `~/cdma` 运行项目脚本。

```bash
source ~/tools/env.sh
cd ~/cdma
```

| 工具 | 验证版本 | cherry 路径 |
| --- | --- | --- |
| Yosys / ABC | Yosys 0.33 (`2584903a060`)，与本机相同的 ABC 构建 | `~/tools/yosys-0.33/bin` |
| Verilator | 5.020（Debian `5.020-1`） | `~/tools/verilator-5.020/bin` |
| Icarus Verilog / `vvp` | 12.0 stable | `~/tools/iverilog-12.0/bin` |
| Python / NumPy / SciPy | 3.10.12 / 1.26.4 / 1.11.4 | `~/tools/python-3.10/bin` |

三个 EDA 工具取自本机 Ubuntu 24.04 的构建。可执行文件在 cherry 上通过 `~/tools/noble-runtime/lib` 加载兼容运行库（glibc 2.39），Verilator 用 cherry 系统的 GCC 11 编译仿真模型。本机默认 Python 3.12.3 的 NumPy 是 1.26.4，SciPy 未安装，因此 cherry 使用本机 Ubuntu 软件源对应的 SciPy 1.11.4。cherry 系统 Python 缺少 `ensurepip`，用 `venv --without-pip` 建环境，再用系统 pip 将 wheel 安装到虚拟环境的 `site-packages`。

`env.sh` 将 `SKY130_LIBERTY` 和 `SKY130_LIB` 指向用户目录内的原样副本。该库与本机的 SHA-256 均为 `ec0e1067a35c8bf20b11e58d1e8ac53326067e4dac84a125cc1b917a3518d0d9`。硬编码 `/usr/local/share/yosys` 的 Python 综合流程可用 `~/tools/sky130-path` 启动。它用 PRoot 在该命令及其子进程中映射路径。

```bash
~/tools/sky130-path python3 hardware/link/cost/synth_module.py rx_pn_gen hardware/link/widths/wide_f1.json
```

## 验收

用 `rsync -a` 将 `hardware/` 和 `matlab/` 同步到 cherry 的 `~/cdma`。将本机已有的 `results/link-rtl/viterbi/final/wide_f1/frames.txt` 复制到 cherry 的 `~/tools/verification/viterbi-wide/`，用 `wide_f1.json` 生成位宽头文件并回放，无需重新生成向量。构建以 `nice -n 19` 执行，Verilator 使用 `-j 2`。

| 测试 | 结果 |
| --- | --- |
| cherry Verilator 5.020 编译并回放 `tb_rx_viterbi` | `PASS,34,10570,5034,99495` |
| cherry Icarus 12.0 编译同一测试平台并用 `vvp` 回放 | `PASS,34,10570,5034,99495` |
| `hardware/link/tb/viterbi/run.sh --synth`，`wide_f1`，sky130 | 本机与 cherry 的 `rx_viterbi` 顶层面积均为 2,878,375.590399 µm²，含 `fx_quant_s` 子模块 |
| `synth_module.py rx_pn_gen`，`wide_f1`，sky130 | 本机与 cherry 均为 10,648.9632 µm² |

RTL 回放日志在 cherry 的 `~/tools/verification/viterbi-wide/`。Viterbi 综合日志在 cherry 的 `~/tools/verification/viterbi-sky130/sky130_wide.log`。
