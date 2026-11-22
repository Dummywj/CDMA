# Searcher RTL 接口与模块验证

`rx_searcher` 按帧周期扫描 4 倍采样的导频。每拍读取一个延迟假设，每 1,024 码片生成一次相关能量，累计 24 段后更新移位 IIR 并发布两指分配。

## 接口与时序

| 端口 | 方向 | 约定 |
| --- | --- | --- |
| `clk`、`rst` | 输入 | 每码片 64 拍。同步高电平复位清除控制与 Finger 状态。 |
| `srch_chip_valid`、`srch_chip_idx[14:0]` | 输入 | 每 64 拍一次的码片脉冲。帧内索引 0–24575，索引 0 启动周期计数和新一帧扫描。 |
| `pn_i_bit`、`pn_q_bit` | 输入 | 与 `srch_chip_valid` 同拍的短 PN 符号，0 表示 +1，1 表示 −1。顶层以 `pnPhase + frameOffsetChips` 初始化 PN。 |
| `aligned_strobe` | 输入 | 接 `rx_delay_buf.aligned_strobe`。为 1 时，该样点已可从缓冲异步读口读取。H0 中间隔 16 拍。 |
| `cfg_max_delay[5:0]` | 输入 | 码片脉冲所在样点相对码片基准的延迟。即当前最新样点是 `rxFrame[4*c + cfg_max_delay]`。保持与顶层码片触发相位一致。固定为 63 可在保持触发相位时改窗口。 |
| `cfg_search_win_start[5:0]`、`cfg_search_win_len[6:0]` | 输入 | 在启用扫描的帧首采样。样点单位，合法范围满足 `1 <= len <= 64` 且 `start + len - 1 <= cfg_max_delay`。默认 MATLAB 窗口为 0–48，共 49 项。 |
| `search_enable` | 输入 | 在帧首采样。周期默认为每帧一次，可用 `SEARCH_PERIOD_FRAMES` 设定，首帧周期计数为 0。禁用的帧仍推进周期计数。 |
| `search_age[6:0]`、`search_i`、`search_q` | 输出、输入、输入 | 接 `rx_delay_buf` 的 Searcher 异步读口，年龄 0 为最新样点。扫描跨过新样点写入时增加年龄补偿。 |
| `finger_active[1:0]`、`finger_delay_0/1[5:0]` | 输出 | 两指当前分配，在 `decision_valid` 有效时更新。延迟为相对码片基准的绝对样点偏移。 |
| `decision_valid`、`finger_changed[1:0]` | 输出 | 单拍脉冲。对应指的 active 状态变化或有效延迟变化时，`finger_changed` 置位。可用于顶层递增两指的段号。 |
| `energy_valid`、`energy_delay[5:0]`、`inst_energy`、`avg_energy` | 输出 | 每个扫描窗口末段，每拍输出一组待写入的瞬时和平均能量，采样边沿为 `energy_valid` 有效的上升沿。码字格式分别为 `SRCH_INST`、`SRCH_AVG`。 |
| `peak_delay_0/1[5:0]`、`floor_sum`、`floor_count[6:0]` | 输出 | 与 `decision_valid` 同时读取。噪声底和保留 `SRCH_FLR` 码字，噪声底项数单独输出。 |
| `window_error` | 输出 | 一拍。启用帧的范围超出缓冲接口约定，或双峰屏蔽后没有噪声底项时产生。后者对应 MATLAB 的空掩码断言。错误不会发布 Finger 判决。 |

发出码片脉冲后的第 1 拍消费首个延迟样点。64 项窗口的末项可与下一码片脉冲同拍消费。最后一个扫描码片的能量流水线增加 2 拍，第一峰在 IIR 更新时查找。第二峰和噪声底各扫描窗口一次，最后 6 拍精修、解锁、处理冲突、分配和发布结果。因此判决在最后扫描码片脉冲后至多 `3 × len + 8` 拍到达，最大 200 拍。顶层按 H0 晚 4 码片启动 Finger 数据，并在新帧使用更新后的分配。

运行中更改窗口时，新窗口从首轮 IIR 初始化开始，管理器从空分配求解。新结果发布前，外部继续看到上次的分配。`finger_changed` 比较新旧发布状态。该语义以 MATLAB 中用新窗口重新初始化 Searcher 为参考。两指模式、8 样点最小间隔、固定门限及 `[0,1,2,2,3,...]` 调度与 H0 默认一致。`COH_LOG2` 和 `SEGMENTS` 仅在短仿真中改为 6 和 3。

## 算术与资源

- `fx_primitives.sv` 实现同 MATLAB 的半整数向正无穷舍入、饱和和二进制点变换。复数 PN 解扩先扩展符号位，保留最小负码字取反的精确值。
- 相干和、非相干和、噪声底和均按 MATLAB 顺序逐次量化。相关能量共用一个复数模平方器，使用两个实数平方器。
- 第二峰查询时同时读出两指当前能量。双峰、噪声底、解锁和分配都复用同一个平均能量读口。门限采用 `13/8`、`11/8`、`5/4`、`17/16` 交叉比较，噪声底与平均能量的二进制点对齐时保留全部有效位。
- 相干 I/Q、瞬时能量、平均能量的存储分别为 `64 × 2W_SRCH_COH`、`64 × W_SRCH_INST`、`64 × W_SRCH_AVG`，宽位合计 12,800 bit。首个有效输入通过控制路径选择零作为初值。

## 回归与面积

运行 `hardware/link/tb/searcher/run.sh`。脚本生成 MATLAB 向量、运行 Verilator 和 Icarus、扰动首条平均能量参考码字一个 LSB、综合宽位表，并在 `results/link-rtl/searcher/` 生成 `summary.csv` 和 `area.log`。

回归在 `cherry-lite` 上运行，模型为 MATLAB R2025b，仿真器为 Verilator 5.020 和 Icarus 12.0。每组比较瞬时能量、平均能量、双峰、噪声底和与项数、两指延迟、active 和 changed。AWGN 和 QS 用例在 `mf.out` 边界注入经脉冲成形的导频和滤波噪声。定向用例覆盖 64 项窗口、窗口重配、跳过扫描、非零 PN 初相、跨 PN 周期、零能量和多轮 IIR。

| 位宽表 / 仿真器 | 用例 | Finger 判决 | 能量对 | 不一致 |
| --- | --- | ---: | ---: | ---: |
| `wide_f1` / Verilator | AWGN | 6 | 294 | 0 |
| `wide_f1` / Verilator | QS [2, 7.5] | 6 | 246 | 0 |
| `wide_f1` / Verilator | 定向序列 | 9 | 516 | 0 |
| 5 张随机窄位宽表 / Verilator | 每表 AWGN 与 QS [2, 7.5] | 20 | 900 | 0 |
| `wide_f1` / Icarus | 定向短序列 | 9 | 516 | 0 |

随机表使用 `gen_random_widths.py`，种子为 `20261120`。其中表 01、02、04 的 Searcher 在 MATLAB 中分别记录 341,779、214,841、115,153 次饱和。人为改动平均能量 1 LSB 后，Icarus 在第 1 帧延迟 0 处报错，得到码字 `7958344`，扰动后的期望值为 `7958345`。

宽位综合用 Yosys 0.33 执行 `synth -flatten`、`dfflibmap`、`abc -fast` 和 `stat -liberty`，库为 `sky130_fd_sc_hd__tt_025C_1v80.lib`。结果包含三个映射为触发器阵列的存储，按同一工具链计算的面积为 **678,274.27 µm²**。
