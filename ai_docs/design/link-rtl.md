# 接收机 RTL 设计、逐比特对齐与 sky130 面积开销函数（H0–H2）

日期：2026-11-20 | 分支：`link-rtl`（基于 `main` `3f94f7a`） | 规范：`ai_docs/specs/spec-link-rtl.md` | 决策：`docs/decisions/07-rtl-quant-scope.md` | 代码目录：`hardware/link/`、`matlab/link_fx/` | 原始输出：`results/link-rtl/`

---

## H0 — 接收机架构规划、节点映射、位宽表规范与验证/综合计划

### 0.1 接收机量化节点到 RTL 模块与位宽参数的映射

全部接收机节点均来自阶段 10 宽位定点模型（`ai_docs/design/link-fx.md` §0.2），在单一 JSON 位宽表（`hardware/link/widths/*.json`）中逐节点独立配置 `(W, F)`。舍入模式统一为 `round`（硬件 `floor(x+0.5)`，半整数向正无穷）、溢出模式统一为 `sat`（饱和）；Viterbi 路径度量默认 `minimum`（减最小值归一化 + 饱和）。唯一例外已在下表注明。

| RTL 模块 | MATLAB 节点名 | 位宽参数（W / F） | 类型与默认（F1 宽位） | 舍入 / 溢出 | 说明 |
| --- | --- | --- | --- | --- | --- |
| 接口边界 | `adc.out` | `W_ADC_OUT`, `F_ADC_OUT` | complex signed, `s(38,22)` | `round/sat` | 模拟 VGA 后的 ADC 码字输入 |
| `rx_agc` | `agc.detector` | `W_AGC_DET`, `F_AGC_DET` | complex signed, `s(38,18)` | `round/sat` | 功率检测器重定量化输入 |
| `rx_agc` | `agc.sq` | `W_AGC_SQ`, `F_AGC_SQ` | real signed, `s(50,22)` | `round/sat` | 逐样点 $I^2+Q^2$ |
| `rx_agc` | `agc.acc` | `W_AGC_ACC`, `F_AGC_ACC` | real signed, `s(50,22)` | `round/sat` | 1024 样点块能量累加 |
| `rx_agc` | `agc.threshLo`, `agc.threshHi` | `W_AGC_TH`, `F_AGC_TH` (= `F_AGC_ACC`) | real signed, `s(50,22)` | `round/sat` | 由 `agcTargetPower` 派生的双常量门限 |
| `rx_mf` | `mf.input` | `W_MF_IN`, `F_MF_IN` | complex signed, `s(38,22)` | `round/sat` | 匹配 FIR 输入 |
| `rx_mf` | `mf.coef` | `W_MF_COEF`, `F_MF_COEF` | real signed, `s(25,23)` | `round/sat` | 48 抽头 IS-95 成形系数（MATLAB 与 RTL 同规则生成） |
| `rx_mf` | `mf.product` | `W_MF_PROD`, `F_MF_PROD` | complex signed, `s(53,45)` | `round/sat` | 单抽头乘积 |
| `rx_mf` | `mf.acc` | `W_MF_ACC`, `F_MF_ACC` | complex signed, `s(53,45)` | `round/sat` | 48 抽头累加器 |
| `rx_mf` | `mf.out` | `W_MF_OUT`, `F_MF_OUT` | complex signed, `s(38,22)` | `round/sat` | 匹配 FIR 输出 |
| `rx_searcher` | `search.input` | `W_SRCH_IN`, `F_SRCH_IN` | complex signed, `s(38,22)` | `round/sat` | 延迟缓冲读取样点 |
| `rx_searcher` | `search.despread` | `W_SRCH_DES`, `F_SRCH_DES` | complex signed, `s(38,22)` | `round/sat` | 无缩放 PN 复加减 $(\pm I \pm Q, \pm Q \mp I)$ |
| `rx_searcher` | `search.cohAcc` | `W_SRCH_COH`, `F_SRCH_COH` | complex signed, `s(50,22)` | `round/sat` | $N_c=1024$ 码片相干累加 |
| `rx_searcher` | `search.cohScaled` | `W_SRCH_SCL`, `F_SRCH_SCL` | complex signed, `s(38,22)` | `round/sat` | 右移 10 位（`>> log2(Nc)`） |
| `rx_searcher` | `search.sq` | `W_SRCH_SQ`, `F_SRCH_SQ` | real signed, `s(50,22)` | `round/sat` | 相干段平方能量 |
| `rx_searcher` | `search.instEnergy` | `W_SRCH_INST`, `F_SRCH_INST` | real signed, `s(50,22)` | `round/sat` | $M=24$ 非相干能量和 |
| `rx_searcher` | `search.iirDiff` | `W_SRCH_DIFF`, `F_SRCH_DIFF` | real signed, `s(50,22)` | `round/sat` | $E_{\text{inst}} - E_{\text{avg}}$ |
| `rx_searcher` | `search.iirStep` | `W_SRCH_STEP`, `F_SRCH_STEP` | real signed, `s(50,22)` | `round/sat` | `iirDiff >> s_k` |
| `rx_searcher` | `search.avgEnergy` | `W_SRCH_AVG`, `F_SRCH_AVG` | real signed, `s(50,22)` | `round/sat` | 移位 IIR 平均能量 |
| `rx_searcher` | `search.floorSum` | `W_SRCH_FLR`, `F_SRCH_FLR` | real signed, `s(50,22)` | `round/sat` | 非峰区噪声底和（交叉相乘比较） |
| `rx_fingers` | `finger.input` | `W_FNG_IN`, `F_FNG_IN` | complex signed, `s(38,22)` | `round/sat` | Active Finger 抽取样点 |
| `rx_fingers` | `finger.despread` | `W_FNG_DES`, `F_FNG_DES` | complex signed, `s(38,22)` | `round/sat` | 无缩放 PN 复加减（`rake.walsh` 为其精确符号翻转，零舍入/零溢出） |
| `rx_fingers` | `pilot.acc` | `W_PIL_ACC`, `F_PIL_ACC` | complex signed, `s(50,22)` | `round/sat` | 导频 64 码片累加 |
| `rx_fingers` | `pilot.shift` | `W_PIL_SH`, `F_PIL_SH` | complex signed, `s(38,22)` | `round/sat` | 导频 `>> 6` |
| `rx_fingers` | `pilot.scaleCoef` | `W_PIL_COEF`, `F_PIL_COEF` | real signed, `s(25,23)` | `round/sat` | 常量 $1/(A_p\sqrt{2})$ |
| `rx_fingers` | `pilot.sym` | `W_PIL_SYM`, `F_PIL_SYM` | complex signed, `s(38,22)` | `round/sat` | 导频符号 $y_{\text{pilot}}$ |
| `rx_fingers` | `rake.acc` | `W_RK_ACC`, `F_RK_ACC` | complex signed, `s(50,22)` | `round/sat` | 业务 64 码片累加 |
| `rx_fingers` | `rake.shift` | `W_RK_SH`, `F_RK_SH` | complex signed, `s(38,22)` | `round/sat` | 业务 `>> 6` |
| `rx_fingers` | `rake.scaleCoef` | `W_RK_COEF`, `F_RK_COEF` | real signed, `s(25,23)` | `round/sat` | 常量 $1/(A_{\text{tr,eff}}\sqrt{2})$（按速率 `R=1/2/4` 选表） |
| `rx_fingers` | `rake.sym` | `W_RK_SYM`, `F_RK_SYM` | complex signed, `s(38,22)` | `round/sat` | 业务符号 $z_{\text{traffic}}$ |
| `rx_pilot_ma` | `pilot.maAcc` | `W_PIL_MA`, `F_PIL_MA` | complex signed, `s(50,22)` | `round/sat` | 对称 MA $L=127$ 双运行累加器 |
| `rx_pilot_ma` | `pilot.hHat` | `W_PIL_HHAT`, `F_PIL_HHAT` | complex signed, `s(38,22)` | `round/sat` | 信道估计 $\hat{h}$（`>> 7`） |
| `rx_mrc_deint` | `rake.weighted` | `W_RK_WGT`, `F_RK_WGT` | real signed, `s(38,22)` | `round/sat` | $\operatorname{Re}(\hat{h}^* z) = h_r z_r + h_i z_i$（虚部未用，省去 2 乘法） |
| `rx_mrc_deint` | `rake.mrc` | `W_RK_MRC`, `F_RK_MRC` | real signed, `s(50,22)` | `round/sat` | 多径求和 |
| `rx_mrc_deint` | `rake.repAcc` | `W_RK_REP`, `F_RK_REP` | real signed, `s(50,22)` | `round/sat` | 重复软合并累加（$R \in \{1,2,4\}$） |
| `rx_mrc_deint` | `rake.soft` | `W_RK_SOFT`, `F_RK_SOFT` | real signed, `s(38,22)` | `round/sat` | MRC 与重复合并输出软值 |
| `rx_viterbi` | `vit.soft` / `vit.complement` | `VIT_Q`, `VIT_SHIFT` | unsigned, `u(13,0)`, `shift=12` | `round/sat` | 无符号置信度 `clip(floor(2^(q-1) - soft*2^shift), 0, 2^q-1)` |
| `rx_viterbi` | `vit.branch` | `VIT_BW` | unsigned, `u(14,0)` | `sat` | 2 符号分支度量 $0..2(2^q-1)$ |
| `rx_viterbi` | `vit.path` / `vit.normalize` | `VIT_MW` | unsigned, `u(20,0)` | `sat` | 256 状态路径度量与减最小值归一化 |
| `rx_viterbi` | `vit.depth` | `VIT_TB_DEPTH` | integer, `192` | — | 硬件幸存路径 RAM 深度（运行时有效深度 `min(VIT_TB_DEPTH, nTotal)`） |

此外，位宽表包含标量控制参数 `agcTargetPower`（默认 `1.0`），供 MATLAB 与 RTL 代码生成器按相同公式计算 `agc.threshLo = 1024 * agcTargetPower * 10^(-0.5/20)` 与 `agc.threshHi = 1024 * agcTargetPower * 10^(+0.5/20)`。

---

### 0.2 接收机硬件架构与资源分时复用方案

IS-95 码片率 $f_{\text{chip}} = 1.2288\text{ Mchip/s}$，4× 过采样 ADC 速率 $f_{\text{samp}} = 4.9152\text{ MHz}$，符号率 $f_{\text{sym}} = 19.2\text{ ksym/s}$。选择单一同步系统时钟 **$f_{\text{clk}} = 16 f_{\text{samp}} = 64 f_{\text{chip}} = 78.6432\text{ MHz}$**（每 ADC 样点 16 拍、每码片 64 拍、每符号 4096 拍），架构完全固定且不随位宽改变，适合低速率基带芯片实现与高速 Verilator 仿真。

| 模块 | 输入速率 | 每处理单元拍数预算 | 并行度与分时复用设计 | 核心算术资源（固定结构） | 设计理由 |
| --- | --- | ---: | --- | --- | --- |
| `rx_pn_gen` | 1 码片 / 64 拍 | 64 拍 | 两路 15 位 LFSR + 零插入（支持任意 `pnPhase + frameOffsetChips` 复位快进），4 级移位寄存对齐 Finger 流水线 | 0 乘法，~35 FF | 标准 IS-95 硬件实现，消除 64 Kbit PN ROM，综合快速 |
| `rx_agc` | 1 样点 / 16 拍 | 16 拍 | 1 个实数平方器分 2 拍算 $I^2, Q^2$，第 3 拍累加；每 1024 样点做双门限比较更新 7 位有符号 `gainIdx` | 1 实数平方器 + 1 累加器 + 2 比较器 | 16 拍充裕，单平方器面积最小 |
| `rx_mf` | 1 样点 / 16 拍 | 16 拍 | 48 抽头直接型 FIR 分 **3 条并行复数 MAC 通道**（每拍 3 抽头 × 16 拍 = 48 抽头）；跨帧保留 47 样点移位寄存器 | 6 实数乘法器 + 6 累加器 | 不合并对称抽头，保证窄位宽 `mf.product`/`mf.acc` 饱和时仍与 `link_fx_fir` 逐比特一致；16 拍刚好完成 |
| `rx_delay_buf` | 1 样点 / 16 拍 | 16 拍 | 丢弃前 47 样点群延迟后写入 96 项环形缓冲（支持最大延迟 63 样点 + 4 码片 Searcher→Finger 流水裕量） | 单写双读环形缓冲 | 严格流式，零整帧缓冲；4 码片裕量让 Finger Manager 在帧边界有 256+ 拍从容完成而不阻塞流 |
| `rx_searcher` | 1 码片 / 64 拍 | 64 拍 | **1 假设/拍**串行扫描 `wLen ≤ 64` 个延迟假设；每 $N_c=1024$ 码片共享 **1 个复数模平方器**（2 实数乘法器）；帧末用同一状态机顺序完成 IIR、双峰搜索、噪声底求和与 3 步 Finger 判决（~160 拍 < 4 码片裕量） | 2 实数平方器 + 少量加减/交叉乘比较器 | 64 拍/码片恰好覆盖最大 64 个假设；1 假设/拍使能量累加、IIR、判决极简且面积最小 |
| `rx_fingers` | 1 码片 / 64 拍 | 64 拍 | `MAX_FINGERS = 2`，**1 套解扩通路分 2 拍复用**；符号末（每 4096 拍）共享 **1 个实数乘法器**顺序完成 2 径 × 2 信道 × I/Q 共 8 次缩放乘法 | 1 实数乘法器 + PN 符号加减 + 累加器 | 符号率极低，单乘法器利用率 < 0.2%，同时支持运行时可配置 64 位 Walsh 码（含同步钩子） |
| `rx_pilot_ma` | 1 符号 / 4096 拍 | 4096 拍 | 精确实现 O(1) 双运行累加器对称 MA（$L=127, D=63$）+ `>> 7`；2 径顺序复用 1 套复数加减器（每径 2 拍）；同步维护 63 符号 `zTraffic` 对齐延迟线 | 0 乘法，2 实数加减器 | 零除法零乘法，严格匹配 `link_fx_pilot_ma.m` 跨段边界语义 |
| `rx_mrc_deint` | 1 符号 / 4096 拍 | 4096 拍 | 每符号顺序遍历 2 径，共享 **1 个实数乘法器**计算 $h_r z_r + h_i z_i$ 并累加，直接按 `perm[n]` 写入单缓冲 384 项解交织 RAM；帧末第 383 符号后立即用 384 拍（< 0.1 符号）顺序读出做 $R\in\{1,2,4\}$ 重复合并并写入 `vit_in_buf` | 1 实数乘法器 + 1 累加器 | 帧末 384 拍清空解交织 RAM（距下一帧首符号还有 3700 拍），省去双缓冲解交织 RAM（~14.6 Kbit） |
| `rx_viterbi` | 1 帧 / 1.57M 拍 | ~108k 拍/帧 | **1 个单状态 ACS 单元**串行扫描 256 状态（256 拍 ACS + 256 拍减最小值归一化 + 滑窗/终止回溯），每帧总耗时 ≤ 108k 拍（占空比 < 7%）；支持运行时 `nTotal`（192/96/48）、`nPayload` 与 `terminated` | 1 ACS（2 加法 + 1 比较）+ 1 减法归一化 | 单 ACS 面积最小且有 14× 速度裕量；完美匹配 20 ms 终止帧 |

**4 项同步信道钩子（Spec 背景要求）**：
1. `timingState`：`sys_chip_count`（48 位）、`pn_phase`（15 位）、`frame_offset_chips`（15 位），由端口 `cfg_init_sys_chip`、`cfg_init_pn_phase`、`cfg_init_frame_offset` 初始化。
2. Searcher 窗口：运行时端口 `cfg_search_win_start`（6 位样点）、`cfg_search_win_len`（7 位样点，`1..64`）。
3. 可配置 Walsh 码：运行时端口 `cfg_traffic_walsh`（64 位）、`cfg_pilot_walsh`（64 位，默认全 0 即全 `+1`）、`cfg_rate_rep`（3 位：`1/2/4`）。
4. Viterbi 帧长：运行时端口 `cfg_n_total`（8 位：`192/96/48`）、`cfg_n_payload`（8 位：`184/88/40`）、`cfg_terminated`（1 位）。

---

### 0.3 全接收机存储清单（随位宽参数变化）

所有存储均严格对应算法必需状态，无额外整帧 ADC/MF 缓存：

| 模块 | 存储名称 | 深度 | 宽度（位宽函数） | F1 宽位总比特数 | 备注 |
| --- | --- | ---: | --- | ---: | --- |
| `rx_mf` | `mf_delay_line` | 47 | $2 W_{\text{MF\_IN}}$ | 3,572 | 匹配 FIR 移位寄存器（FF 阵列） |
| `rx_delay_buf` | `rx_delay_ram` | 96 | $2 W_{\text{MF\_OUT}}$ | 7,296 | 63 样点最大延迟 + 4 码片流水裕量 |
| `rx_searcher` | `coh_acc_ram` | 64 | $2 W_{\text{SRCH\_COH}}$ | 6,400 | 64 延迟假设相干累加器 |
| `rx_searcher` | `inst_e_ram` | 64 | $W_{\text{SRCH\_INST}}$ | 3,200 | 非相干瞬时能量 |
| `rx_searcher` | `avg_e_ram` | 64 | $W_{\text{SRCH\_AVG}}$ | 3,200 | IIR 平均能量 |
| `rx_pilot_ma` | `pil_y_ram` | $2 \times 127 = 254$ | $2 W_{\text{PIL\_SYM}}$ | 19,304 | 2 径导频符号延迟线 |
| `rx_pilot_ma` | `pil_seg_ram` | $2 \times 127 = 254$ | $17$（1 valid + 16 segId） | 4,318 | 2 径段号延迟线 |
| `rx_pilot_ma` | `z_align_ram` | $2 \times 63 = 126$ | $2 W_{\text{RK\_SYM}} + 1$ | 9,702 | 2 径业务符号 + active 63 符号对齐 |
| `rx_mrc_deint` | `deint_ram` | 384 | $W_{\text{RK\_SOFT}}$ | 14,592 | 单缓冲解交织帧 RAM |
| `rx_viterbi` | `vit_in_ram` | 384 | $\text{VIT\_Q}$ | 4,992 | 重复合并后无符号软码字 |
| `rx_viterbi` | `pm_ram`（双体） | $2 \times 256 = 512$ | $\text{VIT\_MW} + 1$ | 10,752 | 256 状态路径度量 + valid（ping-pong） |
| `rx_viterbi` | `surv_ram` | $\text{VIT\_TB\_DEPTH}$ | $256$ | 49,152（depth=192） | 单比特幸存路径 RAM（depth=96 时 24,576） |
| `rx_viterbi` | `dec_buf` | 192 | $1$ | 192 | 逆序回溯输出暂存 |
| **合计** | | | | **136,672 bit (16.68 KB)** | depth=96 时为 112,096 bit (13.68 KB) |

---

### 0.4 单一信源 JSON 位宽表规范

位宽表存放在 `hardware/link/widths/`（默认宽位基线 `wide_f1.json`），结构如下：

```json
{
  "name": "wide_f1",
  "agc": { "targetPower": 1.0 },
  "vit": { "q": 13, "shift": 12, "branchWidth": 14, "metricWidth": 20, "depth": 192, "normalization": "minimum" },
  "nodes": {
    "adc.out": [38, 22],
    "agc.detector": [38, 18],
    "agc.sq": [50, 22],
    ...
  }
}
```

- **MATLAB 读取**：在 `link_fx_config.m` 中新增 `widthTable` 覆盖项（可为 JSON 文件路径或已解析 struct），默认读取 `hardware/link/widths/wide_f1.json`（与 F1 默认完全等价），将所有节点映射写入 `cfg.fx.nodes`、`cfg.agcTargetPower` 和 `cfg.vit`。
- **RTL 生成**：`hardware/link/scripts/gen_width_pkg.py` 读取同一 JSON 文件，生成 `link_width_pkg.svh`（含全部 `W_*`/`F_*` 宏、按 MATLAB `fx_quant` 相同半整数向正无穷舍入规则计算好的 48 个 `MF_COEF[0..47]`、`AGC_THRESH_LO/HI`、`PILOT_SCALE_COEF` 及 `RAKE_SCALE_COEF_R1/R2/R4` 精确整数常量），彻底消除 MATLAB 与 RTL 漂移。

---

### 0.5 测试向量、验证覆盖与回归计划（H1）

统一回归脚本 `hardware/link/scripts/run_regression.sh` 调用 MATLAB 导出 ADC 码字与逐模块边界参考（`results/link-rtl/vectors/`），编译并运行 Verilator 测试平台 `tb_rx_top`，比对 7 处模块边界：
1. AGC `gainIdx`（每 1024 样点块，逐块一致证明闭环重放有效）
2. MF 输出 `mf.out`（逐样点 I/Q）
3. Searcher `avgEnergy` / `fingerDelays` / `fingerActive`（逐帧）
4. Pilot `hHat`（逐符号 I/Q）
5. MRC `rake.soft`（逐符号）
6. Viterbi 输入 `vit.soft`（逐符号）
7. 译码输出 `decBits`（逐比特）

**覆盖矩阵（全零误差）**：
1. **默认宽位基线 `wide_f1.json`**：
   - AWGN 9600：`Eb/N0 = 0.5, 2.0, 3.5 dB`（含高误码低信噪比点）
   - AWGN 4800（2.0 dB）与 AWGN 2400（2.0 dB）
   - QS `[2,7]` 与 QS `[2,7.5]`：覆盖弱层、中等层与最强层（含 `2400 bps` 出现 `vit.soft` 削波的强层）
   - ±10 dB 接收功率阶跃（AWGN 2.0 dB，多帧观测 AGC 跟踪）
   - 长多帧（25 帧，验证跨帧 FIR/PN/Searcher/Pilot MA/AGC 状态保持）
   - 非默认同步钩子：偏移 Searcher 窗口（`start=2, len=10`）、非默认业务 Walsh 码（Walsh 5）、非零 `frameOffsetChips`（`1234`）
2. **窄位宽随机表（≥ 20 组）**：
   - 24 组随机位宽表（覆盖每节点随机 int/frac、故意触发饱和的窄表、小 ADC/系数位宽、短 Viterbi 回溯深度 `depth ∈ {24, 32, 48, 64, 96}`、不同 `agcTargetPower`），每组各跑 1 个 AWGN 和 1 个 QS 用例，全部要求 0 误差。
3. **iverilog 交叉检查**：在至少 1 个短用例上用 `iverilog + vvp` 复跑 `rx_top` 并验证 0 误差。
4. **负向检验**：在测试脚本中故意将某一节点（如 `mf.out` 或 `rake.soft`）扰动 1 LSB，确认比对器立即报错并定位到对应模块与样本索引。

---

### 0.6 工具流与主机运行计划（H1 & H2）

- **工具链**（均已验证安装于本地 `cherry-lite`）：
  - 仿真：Verilator 5.020（主力）、iverilog/vvp（交叉验证）
  - 综合：Yosys 0.33 + sky130 standard cell library（`/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib`）
  - 综合流程：`read_verilog -sv` → `hierarchy -check -top` → `synth -top` → `dfflibmap -liberty` → `abc -fast -liberty` → `opt_clean` → `stat -liberty`；同时用 `memory -nomap` 区分逻辑面积与存储比特数，并实测 FF 阵列每比特面积以独立报告存储面积。
- **主机资源**：
  - 本地 `cherry-lite`（16 核 / 23 GB 可用）：运行 Yosys 综合扫描（≤ 12 并发，总负载 ≤ 16）、Verilator 仿真与 MATLAB 向量生成（≤ 12 `matlab -singleCompThread -batch`）。
  - 远端 `cherry-server`（20 核 / 28 GB 可用，有 MATLAB/Verilator，无 Yosys）：如向量生成耗时大可用于并行加速；小规模向量在本地即可在 1–2 分钟内完成。

---

### 0.7 H0 假设清单

1. **系统时钟选择 `64 × f_chip`（78.6432 MHz）**：规范未设时钟频率目标，选 16× 样点率使 48 抽头 MF（3 通道 × 16 拍）与 64 假设 Searcher（1 假设/拍）均为精确整除，且 25 帧 Verilator 仿真可在数秒内完成。
2. **Searcher 到 Finger 的 4 码片（16 样点）流水裕量**：`rx_delay_buf` 深度取 96（支持最大延迟 63 样点 + 16 样点裕量），使帧末 Finger Manager 状态机（~160 拍）在下一帧首码片到达 Finger 前从容完成，数学上与 `link_fx_run.m` 完全等价。
3. **仅计算 `rake.weighted` 实部**：`link_fx_run.m:347` 仅取 `real(wFx)` 送入 MRC，RTL 仅实现 $h_r z_r + h_i z_i$ 并按 `rake.weighted` 格式舍入饱和，数学上与 `fx_cmul` 实部逐比特等价且节省一半乘法器。
4. **`search.iirDiff` 与 `search.iirStep` 独立节点化**：原 `link_fx_searcher_step.m` 复用 `fAvg`，H1 将其改为 `fixed_fmt(cfg, 'search.iirDiff', fAvg)` 与 `fixed_fmt(cfg, 'search.iirStep', fAvg)`，默认与阶段 10 逐比特一致，同时满足每节点独立可配。
5. **单缓冲解交织 RAM + `vit_in_ram`**：帧末 384 拍（< 0.1 符号）将解交织 RAM 合并量化至 `vit_in_ram`，无需双缓冲 38 位解交织 RAM。
6. **存储面积计量**：遵循需求 4，H2 同时报告（a）逻辑标准单元面积（`memory -nomap` 下 Yosys 综合，不含 RAM 宏），（b）按 FF 阵列综合标定的单比特存储面积乘以 H0 存储总比特数，以及（c）两者之和，便于后续位宽搜索权衡逻辑与存储开销。

---

## H1（Worker A）— 单一信源逐节点位宽表、MATLAB/SV 参数化与随机位宽集

（按规范 Rev 2 并行分工，Worker A 负责需求 1 的单源位宽表、MATLAB 接入、SV 生成器、定点原语 `fx_primitives.sv` 及随机位宽表生成；各 RTL 模块与模块级仿真回归由 Worker B–E 完成并登记于各自 `ai_docs/design/link-rtl-*.md`。）

### 1.1 交付清单与验证结果（主机：`cherry-lite`）

- **单一信源位宽表与生成器**：
  - `hardware/link/widths/wide_f1.json`：阶段 10 F1 宽位基线，独立配置全部 37 个接收机量化节点 `(W, F)`、`agc.targetPower`（派生 `agc.threshLo/Hi`）及 Viterbi `q/shift/branchWidth/metricWidth/depth/normalization`。
  - `hardware/link/scripts/gen_width_pkg.py` → `hardware/link/rtl/link_width_pkg.svh`：按与 `matlab/fixed/fx_quant.m` 完全一致的半整数向正无穷舍入与饱和规则，自动生成全部 `W_*`/`F_*` 宏、48 抽头 IS-95 `MF_COEF_00..47`、`AGC_THRESH_LO_Q/HI_Q`、`PILOT_SCALE_Q`、`RAKE_SCALE_R1/R2/R4_Q` 及 Viterbi 参数。
  - `hardware/link/rtl/fx_primitives.sv`：可综合有符号定点原语 `fx_quant_s`、`fx_add_s`、`fx_sub_s`、`fx_mul_s`、`fx_abs2_s`、`fx_shift_s`（零 `real`、零 `initial`，支持任意 `F_a ≠ F_b` 对齐）。
  - `hardware/link/scripts/gen_random_widths.py`：生成 25 组 H1 随机窄位宽表（`hardware/link/widths/random/rand_01..25.json`，含 6 组强饱和窄表、小 ADC/系数位宽、短回溯深度与不同 `agcTargetPower`）与 25 组独立 H2 留出验证表（`hardware/link/widths/holdout/holdout_01..25.json`，不同种子 `20269999`）。
- **MATLAB 接入与回归**（`matlab/link_fx/link_fx_config.m`、`link_fx_searcher_step.m`、`link_fx_decode_frame.m`）：
  - `link_fx_config` 默认加载 `wide_f1.json`（可通过 `overrides.widthTable` 传入任意 JSON 路径或 struct），将全部节点写入 `cfg.fx.nodes`、`cfg.agcTargetPower` 和 `cfg.vit`。
  - `search.iirDiff` 与 `search.iirStep` 拆分为独立节点；`link_fx_decode_frame` 对 `cfg.vit.depth` 做 `min(depth, nTotal)` 钳位，使单份位宽表兼容 9600/4800/2400 三速率。
  - **等价性与旧库回归**：
    - `wide_f1.json` vs 阶段 10 默认（`widthTable=struct()`）：QS `[2,7]` 10 dB 全探针 `probes` 与 `trackFrameErrors` **100% 逐比特一致**。
    - `verify_fx_lib()`：**PASS**（4,800,000 随机 int64 参考用例）。
    - `verify_fixed_integration(3)`：**PASS**（18/18 宽位恒等批，0 差异 0 溢出）。
    - 随机窄表冒烟（`rand_01.json`、`rand_07.json`）：MATLAB `link_fx_run` 正常跑通无 `fx_guard` 报错。
    - 注：`verify_link_fx()` 中第 4 项无噪 AWGN 4800（`R=2`）因阶段 10 默认 `vit.shift=12`（满量程 `±1.0`）在无噪重复合并后软值达 `1.0248` 而产生 56 次 `vit.soft` 良性削波（0 误码，与阶段 10 无 JSON 版本完全一致）。

---

## H2 — sky130 面积开销函数标定与留出验证

综合工具链：Yosys 0.33 + `sky130_fd_sc_hd__tt_025C_1v80.lib`（`cherry-lite` 本机，10 并发综合任务）。综合脚本 `hardware/link/cost/synth_module.py` 在隔离临时目录生成私有 `link_width_pkg.svh`，执行 `hierarchy` → `proc` → `flatten` → `opt` → `wreduce` → `memory -nomap` → `techmap` → `dfflibmap -liberty` → `abc -fast -liberty` → `opt_clean` → `stat -liberty`，严格区分**逻辑标准单元面积**（含 FF 移位寄存器如 `rx_mf` 47 抽头延迟线，不含 `$mem_v2` RAM）与**推断 RAM 存储比特数**。

### 2.1 宽位基线（`wide_f1.json`）逐模块面积与存储分解

| 模块 | 逻辑面积 ($\mu\text{m}^2$) | 逻辑占比 | 推断 RAM 比特数 | 存储面积 ($\mu\text{m}^2$, FF 等效) | 模块总面积 ($\mu\text{m}^2$) | 乘法器数 / 寄存器位 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `rx_mf` | 425,403.00 | **38.76%** | 0 | 0.00 | 425,403.00 | 6 mul / 3,836 FF |
| `rx_searcher` | 199,633.96 | **18.19%** | 12,800 | 518,842.88 | 718,476.84 | 3 mul / 528 FF |
| `rx_fingers` | 133,451.74 | **12.16%** | 0 | 0.00 | 133,451.74 | 4 mul / 1,046 FF |
| `rx_mrc_deint` | 122,034.54 | **11.12%** | 14,592 | 591,480.88 | 713,515.42 | 2 mul / 547 FF |
| `rx_agc` | 98,443.16 | **8.97%** | 0 | 0.00 | 98,443.16 | 1 mul / 273 FF |
| `rx_pilot_ma` | 88,076.97 | **8.03%** | 33,324 | 1,350,775.01 | 1,438,851.98 | 3 mul / 1,261 FF |
| `rx_viterbi` | 14,814.21 | 1.35% | **65,144** | **2,640,586.00** | **2,655,400.21** | 0 mul / 132 FF |
| `rx_pn_gen` | 10,648.96 | 0.97% | 0 | 0.00 | 10,648.96 | 0 mul / 151 FF |
| `rx_delay_buf` | 4,925.97 | 0.45% | 7,296 | 295,740.44 | 300,666.41 | 0 mul / 28 FF |
| **全接收机合计** | **1,097,432.51** | **100.0%** | **133,156** | **5,397,425.20** | **6,494,857.71** | **19 mul / 7,802 FF** |

- **主导块分析**：
  - **纯逻辑面积**（`1.097 mm²`）：`rx_mf`（38.8%，6 路乘法器 + 47 抽头复数移位寄存器）与 `rx_searcher`（18.2%，相干模平方器 + 交叉乘判决）合计占 **57.0%**；加上 `rx_fingers`（12.2%）与 `rx_mrc_deint`（11.1%）后四模块占 **80.2%**。
  - **存储面积**（133,156 bit = 16.25 KB，FF 等效 `5.397 mm²`）：`rx_viterbi`（48.9%，其中幸存 RAM 占 49,152 bit）与 `rx_pilot_ma`（25.0%，导频 127 符号 + 业务 63 符号延迟线）合计占 **73.9%**。将位宽压缩至典型窄位（如 `holdout_01`）后，逻辑面积降至 `0.184 mm²`（**-83%**）、存储降至 `40,308 bit`（**-70%**）。

### 2.2 存储单比特 sky130 面积标定（`calibrate_storage.py`）

将参数化单写单读 RAM 阵列（`32×8` 至 `128×16`，256–2,048 bit）通过 Yosys `memory` 完整映射为 sky130 DFF 阵列与译码多路器，实测 8 个规模点全部落在 `40.29–42.62 μm²/bit`：
- 线性斜率标定：**`40.5346 μm²/bit`**（均值 `41.4120 μm²/bit`，见 `hardware/link/cost/storage_calibration.json`）。
- 推断 RAM 比特数解析公式（`link_area_model.py` / `link_area_model.m`）在 `wide_f1.json` 及全部 25 个留出表上与 Yosys `$mem_v2` 统计 **0 比特误差**。

### 2.3 逐模块特征选择、拟合残差与 25 组留出验证（`sweep_and_fit.py`）

每个模块在 29 组训练位宽表（`wide_f1` + 25 组 `random/rand_01..25` + 3 组缩放角点，共 233 次 Yosys 综合）上拟合**相对误差加权最小二乘**（$w_i = 1/y_i$）模型。关键建模改进：考虑 Yosys `wreduce/opt` 的常量与符号位传播，对串联量化节点使用有效非恒定位宽 $W_{\text{eff}}(s \to d) = 1 + \min(I_s, I_d) + \min(F_s, F_d)$（以及 $|h_k|<0.5 \Rightarrow W_{\text{coef,eff}} = 1 + F_{\text{coef}}$），并加入跨小数点对齐项 $|F_a - F_b|$，使最差留出误差由初版 `5.67%` 降至 **`3.74%`**。

| 模块 | 特征数 | 核心物理项 | 训练 $R^2$ | 训练均值误差 | 训练最大误差 |
| --- | ---: | --- | ---: | ---: | ---: |
| `rx_pn_gen` | 1 | 常量（固定 15 位 LFSR） | 1.00000 | 0.00% | 0.00% |
| `rx_delay_buf` | 2 | `const`, `W_mf_out` | 1.00000 | 0.00% | 0.00% |
| `rx_agc` | 8 | `W_det_eff^2`（平方器）+ `W_adc/det/sq/acc` + `\|F_sq-F_acc\|` | 0.99840 | 3.24% | 8.80% |
| `rx_mf` | 10 | `W_in_eff * W_coef_eff`（6 乘法器）+ `W_in`（47 抽头 FF）+ `\|F_prod-F_acc\|` | 0.99862 | 2.43% | 8.73% |
| `rx_searcher` | 13 | `W_scl^2`（模平方器）+ 相干/非相干/IIR/噪声底宽度 | 0.99936 | 1.07% | 4.05% |
| `rx_fingers` | 13 | `max(W_psh,W_rsh)*max(W_pc_eff,W_rc_eff)` + 导频/业务累加宽度 | 0.99318 | 2.34% | 6.88% |
| `rx_pilot_ma` | 6 | `W_psym/pma/hhat/rsym` + `\|F_sym-F_ma\|` | 0.99480 | 1.97% | 6.79% |
| `rx_mrc_deint` | 9 | `W_hhat * W_rsym` + MRC/重复/软量化宽度 | 0.99938 | 1.69% | 4.62% |
| `rx_viterbi` | 5 | `VIT_Q`, `VIT_BW`, `VIT_MW`, `VIT_TB_DEPTH` | 0.98489 | 1.16% | 2.94% |

- **25 组独立留出验证**（`hardware/link/widths/holdout/holdout_01..25.json`，225 次 Yosys 综合，原始数据 `results/link-rtl/cost/holdout_report.json`）：
  - **全接收机逻辑面积误差**：均值 **`1.985%`**，最大 **`3.744%`**（**25/25 全部严格 `< 5%`**，满足需求 4）。
  - **全接收机推断 RAM 比特数误差**：最大 **`0 bit`**（25/25 精确一致）。
  - **全接收机总面积（逻辑 + FF 等效存储）误差**：最大 **`0.485%`**。
- **可调用接口（供后续位宽搜索 worker 直接调用）**：
  - Python：`hardware/link/cost/link_area_model.py`（`estimate_area(width_json_or_dict)` 或 CLI）
  - MATLAB：`hardware/link/cost/link_area_model.m`（`link_area_model(widthJsonOrStruct)`）
  - 实测 Python 与 MATLAB 在 `wide_f1.json` 与 `holdout_01.json` 上输出完全一致（`0.00 μm²` 差异）。
  - 参数文件：`hardware/link/cost/area_model.json`、`hardware/link/cost/storage_calibration.json`。

---

## H2b（Rev 3）— 按器件类型拆分的结构化 sky130 面积模型与扁平化 `rx_top` 验证

按规范 Rev 3 要求，针对 H2 逐模块多项式回归模型的局限（混合各类算子、存在负系数、样本数与特征数接近、且仅对 9 个独立模块求和而未含 `rx_top` 顶层胶合与跨边界优化），本节构建并验证**按 10 类器件拆分的结构化面积模型**（原 `link_area_model.*` 保留作对照）。所有综合均在本地主机 `cherry-lite`（Yosys 0.33 + `sky130_fd_sc_hd__tt_025C_1v80.lib`、10–12 并发）完成。

> **口径说明（`6.786 mm²` vs `6.420 mm²`）**：`run_area.sh`（commit `a525b85`）使用 `synth -top rx_top` 保留层次并将全部 RAM 展开为 FF 阵列，测得 `6,786,108 μm²`（含 `49,152×1` `surv_ram` 读多路器，等效存储 `42.53 μm²/bit`）。本节结构化验证采用统一的 `synth_module.py` 扁平化 `rx_top` 流程（`flatten` + `memory -nomap` + `dfflibmap` + `abc -fast`），在 `wide_f1` 上测得扁平化逻辑面积 **`1,022,366.78 μm²`**（比 9 模块独立求和 `1,097,432.51 μm²` 低 6.8%，原因在于 `rx_top` 顶层裁剪了 `u_search` 调试口与 `u_mrc.mrc_soft` 等悬空输出并传播了 `cfg_max_delay=63` 常量），加上 `133,156 bit` 推断 RAM × `40.5346 μm²/bit`（`5,397,425.20 μm²`），合计 **`6,419,791.98 μm²`**。

### 2b.1 器件类别定义与独立 sky130 原语单位面积标定（`calibrate_primitives.py`）

全部 10 类器件均以相同 Yosys + sky130 流程在独立 SV 原语扫描点（共 181 次综合，原始数据 `results/link-rtl/cost/primitive_sweeps.json`）上用**非负最小二乘（NNLS）**拟合，所有系数严格 $\ge 0$ 且具明确物理含义（参数文件 `hardware/link/cost/primitive_unit_costs.json`）：

| 器件类别 | 模型形式（参数均为非负） | sky130 独立标定公式 ($\mu\text{m}^2$) | 独立扫描误差（均值 / MAE） | 物理说明 |
| --- | --- | --- | ---: | --- |
| `adder` | $a_0 + a_1 W$ | $4.9184 + 42.6418\,W$ | 2.97% / 33.2 | 有符号加/减法器（减法比 1.091×；取反器实测 0.465× 加法器） |
| `multiplier` | $m_0 + m_1 W_a W_b + m_2(W_a+W_b)$ | $54.3627\,W_a W_b$ | 5.81% / 974.4 | 通用有符号乘法器（~54.4 $\mu\text{m}^2$/位积单元） |
| `squarer` | $s_0 + s_1 W^2 + s_2 W$ | $52.8926\,W^2 + 40.6820\,W$ | 6.24% / 299.8 | 有符号平方器 $a\cdot a$（Yosys 无专用平方宏，ABC 仅局部化简） |
| `const_mul` | 单常量：$W_a(N_{\text{nz}}-1)$；多抽头查表：$c_1 W_a W_{c,\text{eff}} + c_3 W_{c,\text{eff}}$ | 单常量：$57.25\,W_a(N_{\text{nz}}-1)+25.65\,W_a$<br>16 抽头 MF：$57.6646\,W_a W_{c,\text{eff}}+28.3920\,W_{c,\text{eff}}$<br>4 常量 Finger：$47.6350\,W_a W_{c,\text{eff}}$ | 3.19% (16-tap)<br>5.77% (4-tap) | RTL 中 MF 为 16 拍复用查表、Finger 为 4 常量复用查表，运行时选系数保留 `$mul` 但折叠高位符号扩展（MF $W_{c,\text{eff}}=\min(W_c,1+F_c)$） |
| `comparator` | $c_0 + c_1 W$ | $7.7334 + 27.5813\,W$ | 2.46% / 20.4 | 有符号比较器 `<`/`>=` |
| `quantiser` | $q_1 W_{\text{rnd}} + q_2 W_{\text{out}} + q_3(\text{sat}\cdot W_{\text{ex}})$ | $25.5067\,W_{\text{rnd}} + 13.9991\,W_{\text{out}} + 25.7842\,(\text{sat}\cdot W_{\text{ex}})$ | 13.52% / 123.3 | `fx_quant_s`：右移舍入加半宽度 $W_{\text{rnd}}$ + 输出钳位多路器 $W_{\text{out}}$ + 溢出检测位宽 $W_{\text{ex}}$ |
| `mux` | 2:1：$u_2 W$；$K$:1 ($K\ge 4$)：$u_k(K-1)W$ | 2:1：$12.5120\,W$；$K$:1：$9.3926\,(K-1)W$ | 0.00% (2:1)<br>12.79% ($K$:1) | 2:1 精确等于 `sky130_fd_sc_hd__mux2_1`（12.512 $\mu\text{m}^2$）；宽多路器用 `mux4_1` 树 |
| `ff` | $r_1 W$（按类型区分） | `sdffe`: $37.5360\,W$；`dffe`: $32.5312\,W$；`dff`: $20.0192\,W$ | 0.00% / 0.0 | 逐比特精确匹配 sky130 寄存器单元 |
| `storage` | $b_1 \cdot \text{bits}$ | $40.5346 \cdot \text{bits}$ | — | 沿用 H2 标定 FF 等效 RAM 单比特面积（`storage_calibration.json`） |
| `control` | 模块固定常数 $C_m \ge 0$ | 每模块独立非负控制逻辑常数 | — | 与数据位宽无关的 FSM、计数器、LFSR 及顶层 Walsh 流水寄存器 |

### 2b.2 逐模块算子清单与 Yosys 映射前单元统计交叉验证（`structural_inventory.py`）

清单直接从 `hardware/link/rtl/rx_*.sv` 源码推导，每条记录标注 `(module, node, device_class, count, params)`。在 `wide_f1` 及 3 组随机表（`rand_01`、`rand_07`、`rand_15`）上与 Yosys 映射前（`memory -nomap; opt_clean`）单元统计交叉验证（完整数据 `results/link-rtl/cost/yosys_crosscheck.json`）：

| 模块 | 主要数据通路器件清单（位宽函数） | Yosys / 清单 `$mul`（含 1b 索引） | Yosys / 清单 `$mem_v2` (bit) | `wide_f1` / `rand_01` / `rand_07` / `rand_15` 控制 FF 差值 |
| --- | --- | --- | --- | --- |
| `rx_pn_gen` | 纯固定控制（15b LFSR + 48b 计数器） | 0 / 0 (+0) | 0 / 0 | +151 / +151 / +151 / +151 |
| `rx_delay_buf` | 1 RAM (`96×2W_mf_out`) + 2×2:1 输出门控 mux | 0 / 0 (+0) | 7,296 / 7,296 (0) | +28 / +28 / +28 / +28 |
| `rx_agc` | 1 squarer (`W_det_eff`) + 2 add + 4 quant + 2 cmp + 5 FF 组 | 1 / 1 (+0) | 0 / 0 | +21 / +21 / +21 / +21 |
| `rx_mf` | 6 `const_mul` (16-tap) + 6 add + 16 quant + 6×16:1 mux + `96W_mf_in` FF | 6 / 6 (+0) | 0 / 0 | +6 / +6 / +6 / +6 |
| `rx_searcher` | 2 squarer (`W_scl`) + 1 mul (`W_avg×8`) + 17 add/neg + 12 quant + 8 cmp + 4 RAM | 3 / 3 (+0) | 12,800 / 12,800 (0) | +152 / +152 / +152 / +152 |
| `rx_fingers` | 1 `const_mul` (4-const) + 10 add/neg + 12 quant + 16 FF 组 | 1 / 1 (+3..5) | 0 / 0 | +342 / +342 / +342 / +342 |
| `rx_pilot_ma` | 4 add/neg + 4 quant + 26 FF 组 + 2 RAM（同步读口吸收进 `$mem_v2`） | 0 / 0 (+3..4) | 33,324 / 33,324 (0) | +153 / +153 / +153 / +153 |
| `rx_mrc_deint` | 1 mul (`W_hhat×W_rsym`) + 2 add + 5 quant + 11 FF 组 + 1 RAM | 1 / 1 (+1..2) | 14,592 / 14,592 (0) | +29 / +29 / +29 / +29 |
| `rx_viterbi` | 5 add/neg + 1 quant + 2 cmp + 3 mux + `min_metric` FF + 8 RAM | 0 / 0 (+0) | 65,144 / 65,144 (0) | +112 / +106 / +108 / +108 |
| **`rx_top` 扁平化** | 上述 9 模块（去除悬空 `mrc_soft` FF）+ `rx_top_control`（4×128b Walsh 流水等） | **12 / 12 (+7..11)** | **133,156 / 133,156 (0)** | **4 表全部 0-bit 存储误差、12/12 乘法器精确匹配** |

**差异说明**：
1. Yosys 映射前多出的 `7–11` 个 `(1×5)` `$mul` 均来自 `rx_fingers`/`rx_pilot_ma`/`rx_mrc_deint` 中 1-bit `finger * W` 切片索引，在 `techmap` 中直接折叠为 2:1 多路器，非算术乘法器。
2. `rx_pilot_ma` 的 `pilot_read`/`traffic_read` 及 `rx_mrc_deint` 的 `deint_read` 为同步 RAM 读口寄存器，被 Yosys 吸收进 `$mem_v2`（故不重复计入 `ff`）；修正后所有模块控制 FF 差值在 4 份位宽表上严格恒定（`rx_viterbi` 仅随 `2*clog2(VIT_TB_DEPTH)` 变化 ±6 bit）。
3. 乘法器/平方器输入使用跨级有效位宽 $W_{\text{eff}}(s\to d)=1+\min(I_s,I_d)+\min(F_s,F_d)$ 反映 Yosys `wreduce`/`abc` 的符号扩展折叠；而 `rx_mf`/`rx_agc` 移位/输入寄存器因 `fx_quant_s` 饱和常量 `max_val` 非全零，保留声明位宽 `W_MF_IN`/`W_AGC_DET`。

### 2b.3 扁平化 `rx_top` 校准与 25 组留出验证（`fit_and_validate_structural.py`）

纯结构化模型（所有器件类缩放系数固定为 `1.0`）在扁平化 `rx_top` 上存在系统性偏高（`wide_f1` `+17.52%`，25 组留出均值 `5.46%`、最大 `10.48%`），主要源于两项跨边界综合优化：（a）`rx_mf` 3 条通道共享系数 ROM 且 `mf.product` 截断高位；（b）`rx_searcher`/`rx_agc` 平方后右移 14–22 位，`abc` 裁剪大量低位部分积；（c）`fx_quant_s` 与上游加/乘法器合并优化。

按 Rev 3 第 5 条，仅在训练集 **`rand_01..25`** 上通过带轻微 $\lambda=0.18$ 锚定（向 `1.0` 正则化）的 NNLS 为每类逻辑器件拟合 **1 个非负乘性修正系数**（`wide_f1` 与 `holdout_01..25` 均完全不参与拟合）：
- **器件类修正系数**：`adder=1.1626`、`multiplier=1.0921`、`squarer=0.8223`、`const_mul=0.6489`、`comparator=0.4673`、`quantiser=0.6149`、`mux=1.0266`、`ff=1.0272`、`storage=1.0000`、`control=1.0000`（全部严格正值且符合上述综合优化机理）。
- **扁平化 `rx_top` 验证结果**（原始数据 `results/link-rtl/cost/rx_top_sweeps.json`、`structural_validation_report.json`）：

| 验证集（扁平化 `rx_top`） | 指标 | 纯结构化 ($\alpha_c=1$) | **校准结构化（Rev 3）** | 旧 H2 回归模型（对照） |
| --- | --- | ---: | ---: | ---: |
| `wide_f1`（未入训练） | 逻辑面积误差 | +17.52% | **+2.00%** | +7.59% |
| `wide_f1`（未入训练） | 总面积误差（含存储） | +2.79% | **+0.32%** | +1.21% |
| 25 组留出表（`holdout_01..25`） | 逻辑面积均值误差 | 5.463% | **1.474%** | 2.159% |
| 25 组留出表（`holdout_01..25`） | 逻辑面积最大误差 | 10.483% | **4.979%** | 5.170% |
| 25 组留出表（`holdout_01..25`） | 逻辑 `< 5%` 通过率 | 9 / 25 | **25 / 25（100%）** | 24 / 25 |
| 25 组留出表（`holdout_01..25`） | 总面积最大误差 | — | **0.620%** | — |
| 全 26 表 | 推断 RAM 比特误差 | 0 bit | **0 bit** | 0 bit |

- **逐模块独立综合误差（校准结构化模型，25 组留出均值）**：`rx_pn_gen` `0.00%`、`rx_delay_buf` `0.73%`、`rx_viterbi` `2.04%`、`rx_mf` `3.22%`、`rx_mrc_deint` `3.37%`、`rx_pilot_ma` `3.49%`、`rx_fingers` `4.14%`、`rx_searcher` `4.94%`、`rx_agc` `13.98%`（`rx_agc` 仅占全芯片逻辑 ~5–9%，误差源于窄位下 `adc.out`→`agc.detector` 寄存器与平方器有效位宽差异）。

### 2b.4 宽位基线（`wide_f1`）按器件类型与按节点分解（含位宽搜索灵敏度）

**按器件类型分解**（扁平化 `rx_top`，预测逻辑 `1,042,871 μm²` + 存储 `5,397,425 μm²` = `6,440,296 μm²`）：

| 器件类别 | 面积 ($\mu\text{m}^2$) | 占逻辑面积 | 占总面积 | 类修正系数 $\alpha_c$ |
| --- | ---: | ---: | ---: | ---: |
| `storage`（推断 RAM，FF 等效） | 5,397,425.20 | — | **83.81%** | 1.0000 |
| `ff`（数据通路寄存器） | 249,112.71 | **23.89%** | 3.87% | 1.0272 |
| `const_mul`（MF/Finger 查表乘） | 236,766.96 | **22.70%** | 3.68% | 0.6489 |
| `squarer`（Searcher/AGC 平方器） | 179,571.15 | **17.22%** | 2.79% | 0.8223 |
| `multiplier`（MRC/Searcher 通用乘） | 109,472.75 | **10.50%** | 1.70% | 1.0921 |
| `adder`（加/减/累加/取反） | 100,282.00 | 9.62% | 1.56% | 1.1626 |
| `mux`（多路器） | 62,274.98 | 5.97% | 0.97% | 1.0266 |
| `control`（固定控制逻辑） | 61,209.35 | 5.87% | 0.95% | 1.0000 |
| `quantiser`（舍入+饱和） | 36,775.44 | 3.53% | 0.57% | 0.6149 |
| `comparator`（比较器） | 7,390.59 | 0.71% | 0.11% | 0.4673 |

**按节点面积与每比特灵敏度（供后续位宽搜索直接使用，列出 `wide_f1` 前 12 个高杠杆节点）**：

| 节点 / 参数 | 逻辑面积 ($\mu\text{m}^2$) | 存储面积 ($\mu\text{m}^2$) | $\partial\text{Logic}/\partial W$ ($\mu\text{m}^2$/bit) | $\partial\text{Storage}/\partial W$ ($\mu\text{m}^2$/bit) | $\partial\text{Total}/\partial W$ ($\mu\text{m}^2$/bit) | $\partial\text{Logic}/\partial F$ ($\mu\text{m}^2$/bit) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `vit.metricWidth` | 5,052.6 | 435,828.0 | +246.4 | **+20,753.7** | **+21,000.2** | — |
| `pilot.sym` | 42,980.6 | 957,508.3 | +357.5 | **+20,591.6** | **+20,949.1** | +1,761.9 |
| `rake.soft` | 1,554.6 | 591,480.9 | +37.2 | **+15,565.3** | **+15,602.5** | +1,738.2 |
| `vit.q` | 1,441.1 | 202,348.7 | -7.2 | **+15,565.3** | **+15,558.0** | — |
| `rake.sym` | 22,433.1 | 393,266.7 | +2,926.8 | +10,214.7 | **+13,141.5** | 0.0 |
| `vit.depth` | 0.0 | 1,992,356.7 | 0.0 | +10,376.9 | **+10,376.9** | — |
| `mf.out` | 6,509.4 | 295,740.4 | +272.6 | +7,782.6 | +8,055.2 | +2,010.2 |
| `search.cohScaled` | 0.0* | 0.0 | **+6,979.6** | 0.0 | +6,979.6 | 0.0 |
| `search.cohAcc` | 5,992.3 | 259,421.4 | +179.4 | +5,188.4 | +5,367.9 | -63.1 |
| `mf.input` | 173,891.6 | 0.0 | **+4,576.1** | 0.0 | +4,576.1 | +225.7 |
| `adc.out` | 0.0* | 0.0 | **+3,129.4** | 0.0 | +3,129.4 | -7,270.2 |
| `pilot.hHat` | 0.0* | 0.0 | **+2,652.2** | 0.0 | +2,652.2 | +31.5 |

（注：`*` 表示该节点自身主要作为下游乘法/平方器输入，其直接归属面积计入下游产物节点如 `search.sq`/`rake.weighted`/`mf.product`，但有限差分灵敏度 $\partial\text{Area}/\partial W$ 完整反映了压缩该节点所能释放的全部下游面积。）

### 2b.5 Python 与 MATLAB 交付接口

- **Python**：`hardware/link/cost/link_structural_cost.py`（`estimate_structural_area(width_json_or_dict)` 或 CLI），模型参数 `hardware/link/cost/structural_area_model.json`、`primitive_unit_costs.json`。
- **MATLAB**：`hardware/link/cost/link_structural_cost.m`（`link_structural_cost(widthJsonOrStruct)`），返回 `logicArea`、`storageArea`、`totalArea`、`perModule`、`perDeviceClass`、`perNode`、`nodeSensitivity`。
- **一致性与兼容性验证**：在 `wide_f1.json`、`holdout_01.json`、`holdout_15.json` 上实测 Python 与 MATLAB 输出差异 `0.0000 μm²`（逻辑/存储/总面积/灵敏度完全一致）；原 `link_area_model.py` 与 `link_area_model.m` 保持完整可用。
