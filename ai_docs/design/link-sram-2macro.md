# 接收机 2 宏 SRAM22 深度压缩设计与验证（`bisect_extreme` / `final_rx`）

日期：2026-11-23  
分支：`main`  
位宽表：`hardware/link/widths/final_rx.json`（即 Codex 极限二分表 `hardware/link/widths/bisect/bisect_extreme.json`）  
修改代码：`hardware/link/rtl/{rx_viterbi,rx_pilot_ma,rx_mrc_deint,rx_top}.sv`（编译定义 `-DLINK_SRAM22`）

## 结论

在完全不改变算法定点位宽与 BER 的前提下，将阶段 13 的 **5 块分散 SRAM22 宏（582,212 µm²）**深度整合为 **2 块宏（322,237 µm²，1× `512×32` + 1× `256×32`）**，并压紧 `pilot_ram` 段号 tag 与包装寄存器：

- **Yosys + sky130 扁平化总面积降至 `678,767 µm²`（0.679 mm²）**：
  - 标准单元逻辑（含 SRAM 打包/仲裁适配）：`184,282 µm²`（`memory -nomap`）
  - 剩余 DFF 存储及读写逻辑（Searcher 4 数组 + `rx_delay_ram` + `branch_metric`，共 4,372 bit）：`172,248 µm²`
  - 2 块 SRAM22 宏 LEF 面积：`322,237 µm²`（物理容量 24,576 bit，有效数据 20,372 bit，利用率从 5 宏的 **61.5%** 提升至 **82.9%**）
- **降幅对比**：
  - 相对宽位 `wide_f1` 全 DFF（`6,738,991 µm²`）：**−89.9%**
  - 相对 `final_rx` 全 DFF 综合（`1,371,848 µm²`）：**−50.5%**
  - 相对阶段 13 `final_rx` 5 宏（`1,007,438 µm²`）：**−32.6%**（−328,671 µm²）
  - 相对 `bisect_extreme` 5 宏（`955,054 µm²`）：**−28.9%**（−276,287 µm²）
- **向后兼容**：默认无 `-DLINK_SRAM22` 构建保持全 DFF 不变；较宽位宽表（如旧阶段 12 的 `search/qs015/bisect_best.json`）自动回退到 5 宏模式（已综合确认 5 宏实例化正常）；`wide_f1` 自动回退到全 DFF。
- **全项逐比特验证通过**：13 个 Verilator 顶层正例 + 1 个 Icarus 正例 + 1-LSB 负例，以及 `rx_viterbi` 9 帧独立单元测试（Verilator `-Wall` 0 告警 + Icarus + 负例），与 MATLAB 定点模型全部 **0 差异**。

---

## 1. 两项合宏架构与地址映射

### 1.1 `rx_viterbi` 二合一单宏（`sram22_512x32m4w8`，198,908.60 µm²）

- **自动启用条件**：`USE_UNIFIED_SRAM = (SURV_ROWS <= 40) && (VIT_Q <= 4) && (VIT_MW + 1 <= 8)`（`bisect_extreme` 为 `depth=36, q=4, mw=6`）。
- **零加法器地址规划（512 × 32 bit）**：
  - `0..319`（`{6'(row), state[7:5]}`）：`surv_ram`，每行 8 字，最多 40 行（`bisect_extreme` 用 288 字）。
  - `320..367`（`{3'b101, step[7:2]}`）：48 字，每字节存一步的 4-bit 偶/奇软码 `{odd[3:0], even[3:0]}`；回溯写出的 `dec_buf` 仅覆盖已消费步（`trace_idx <= step_idx - depth` 或帧末），复用同一地址空间。
  - `384..511`（`{2'b11, state[6:0]}`）：128 字，`pm_even`（byte 0）、`pm_odd`（byte 1）、`pm_raw`（bytes 2..3），沿用字节写掩码。
- **单端口调度**：在 `ACS` 中每满 32 个状态产生 1 个 32-bit `surv_write_word` 时置 `surv_write_pending`，在紧接着的 `pm_raw` 写拍之后插 1 拍写入 `surv_ram`（每帧仅多 `8 × 192 = 1,536` 拍，占帧预算 0.1%）；`TRACE_READ` / `SOFT_READ` / `OUTPUT_READ` 统一等待 `!work_write_pending` 后再发起读操作。

### 1.2 `rx_pilot_ma` + `rx_mrc_deint` 三合一单宏（`sram22_256x32m4w8`，123,328.72 µm²）

- **自动启用条件**：`USE_SHARED_RAKE_SRAM = (W_PIL_SYM <= 6) && (2*W_RK_SYM + 1 <= 16) && (W_RK_SOFT <= 5)`（`bisect_extreme` 为 `W_PIL_SYM=3, W_RK_SYM=6, W_RK_SOFT=5`）。
- **零加法器 / 零除法器地址规划（256 × 32 bit）**：
  - `0..126`（`{1'b0, ptr[6:0]}`）：`pilot_ram` 127 字，低/高 16 bit 分别放 Finger 0 / 1（`wmask = 4'b0011 / 4'b1100`）。每 16-bit 半字打包 `{active[0], seg[SEG_W-1:0], q, i}`，其中 `SEG_W = 15 - 2*W_PIL_SYM`（`W_PIL_SYM=3` 时 `SEG_W = 9` bit，可区分 512 帧连续段号，远大于 127 符号 = 0.33 帧的滑窗长度，不可能在窗内混叠）。
  - `128..190`（`{2'b10, traffic_ptr[5:0]}`）：`traffic_ram` 63 字，低/高 16 bit 分别放 Finger 0 / 1（`TRAFFIC_W = 13 <= 16`）。
  - `192..255`（`{2'b11, idx[5:0]}`）：`deint_ram` 64 字，每 32-bit 字用低 30 bit 紧凑打包 6 个 5-bit 软符号，槽号直接取 `idx[8:6]`（0..5，对应交织行号 `perm_row`），写操作走 3 拍读-改-写（`STORE_READ → STORE_CAPTURE → STORE_WRITE`）。
- **端口仲裁**：`rx_top` 实例化唯一 `u_rake_sram`，`rx_pilot_ma` 具优先权，`rx_mrc_deint` 以 `sram_grant = !ma_sram_ce` 门控访问。实际正常符号与帧末 drain 均远在 4,096 拍符号周期内错开完成。

### 1.3 为何不再压 Searcher 与 `rx_delay_ram`

- Searcher 4 个数组在 `bisect_extreme` 下共 2,816 bit（`coh_re/im` 1,664 bit + `inst_e/avg_e` 1,152 bit），单端口宏无法满足每码片 64 拍内 128 次读写，拆双宏面积大于 DFF。
- `rx_delay_ram` 为 96 × 16 = 1,536 bit 双组合读口，最小双口宏（191k）是 DFF（~62k）的 3 倍；合并进第二块宏需要升档 `256×32 → 512×32`（+75.6k），反而大于保留 DFF。
- 因此 `1× 512×32 + 1× 256×32` 是现有 SRAM22 预构建库下的理论最优宏组合。

---

## 2. Yosys 综合面积与扇出

工具：Yosys 0.33、`sky130_fd_sc_hd__tt_025C_1v80.lib`，扁平化 `rx_top`。

| 构建 | 位宽表 | 标准单元 (µm²) | 宏实例 | 宏面积 (µm²) | 总面积 (µm²) |
|---|---|---:|---|---:|---:|
| 全 DFF 映射 | `final_rx` (`bisect_extreme`) | 1,371,848.21 | 0 | 0.00 | 1,371,848.21 |
| 5 宏回退验证 (`LINK_SRAM22`) | 阶段 12 `bisect_best` | 402,360.90 | `512×32`:1, `256×32`:2, `512×8`:1, `128×16`:1 | 582,212.43 | 984,573.33 |
| **2 宏压缩 (`LINK_SRAM22`)** | **`final_rx` (`bisect_extreme`)** | **356,529.44** | **`512×32`:1, `256×32`:1** | **322,237.32** | **678,766.76** |
| 2 宏 `memory -nomap`（仅逻辑+适配） | `final_rx` (`bisect_extreme`) | 184,281.74 | `512×32`:1, `256×32`:1 | 322,237.32 | 506,519.06 |

网表 `dout` 负载检查：
- `u_viterbi_sram` (`sram22_512x32m4w8`)：`dout` 每 bit 扇出 2–4（与阶段 13 同量级，处于 ≤ 13 fF 的 SS 读时序裕量区间内）。
- `u_rake_sram` (`sram22_256x32m4w8`)：`dout` 每 bit 扇出 1–3。

---

## 3. 周期预算与逐比特回归结果

| 路径 | 2 宏实测拍数 | 预算拍数 | 占比 |
|---|---:|---:|---:|
| 导频与业务对齐（每符号） | 12 | 4,096 | 0.29% |
| 解交织帧末读出 | 1,152 | 4,096 | 28.1% |
| Viterbi 9600 bit/s（含加载） | 220,308 | 1,572,864 | 14.01% |
| Viterbi 4800 bit/s（含加载） | 108,756 | 1,572,864 | 6.91% |
| Viterbi 2400 bit/s（含加载） | 52,980 | 1,572,864 | 3.37% |

回归明细（均对 MATLAB `link_fx_run` 0 差异）：
- **顶层 `LINK_SRAM22` 全回归**（`results/link-sram2/reg_sram22/summary.csv`）：13 个 Verilator 正例（77 帧、7,780,671 MF 样点、26,400 Viterbi 软码、12,584 载荷位）+ 1 个 Icarus 正例 + 1-LSB 负例，**15/15 PASS**。
- **顶层默认 DFF 全回归**（`results/link-sram2/reg_dff/summary.csv`）：同 15 项全通过，确认默认 DFF 构建零回归。
- **`rx_viterbi` 独立 1 宏单元测试**：Verilator `-Wall` 0 告警 + Icarus + 1-LSB 负例，9 帧（含非终止帧、零载荷、输出反压）全部 PASS。
- **6 路 Verilator Lint**：`final_rx`、`bisect_best`、`wide_f1` 在 DFF 和 `LINK_SRAM22` 下均 0 告警通过。
