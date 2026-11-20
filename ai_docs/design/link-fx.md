# 阶段 9 流式链路定点模型设计与验收（F0–F2）

日期：2026-11-20 | 分支：`link-fx`（基于 `main` `a9c75c0`） | 规范：`ai_docs/specs/spec-link-fx.md`（commit `7879286`） | 代码目录：`matlab/link_fx/`（复用 `matlab/fixed/`） | 原始输出：`results/link-fx/`

---

## F0 — 节点清单、硬件化改写方案、定点库复用与运行计划

### 0.1 数字边界与模块开关

按规范要求 1，模拟/数字边界固定在 **VGA → ADC**：
- **保持双精度浮点（模拟域）**：多径延迟与叠加、准静态/时变瑞利衰落（`link_fading_step`）、AWGN 加噪、大尺度接收功率阶跃（`powerProfileFn`）、模拟 VGA 增益放大 `gainLin = 10^(gainDb/20)`。
- **定点（数字域）**：Tx 基带与成形 FIR、ADC 量化器、数字 AGC 功率检测与环路判决（输出整数 VGA 增益档位 `gainIdx`）、Rx 匹配 FIR、周期背景 Searcher 与 Finger 管理器、导频解扩与对称 MA 滤波、业务解扩与未归一化 MRC、解交织与重复软合并、自写终止模式 Viterbi 译码器。
- **独立模块浮点/定点开关**（`cfg.fixed.<Stage>`，默认全 `false` 时与浮点参考逐比特一致）：
  `Tx`、`TxFIR`、`ADC`、`AGC`、`MF`、`Searcher`、`Pilot`、`Rake`、`Viterbi`（共 9 个独立开关）。

---

### 0.2 全链路量化节点清单（F1 宽位基线与浮点范围来源）

F1 宽位基线沿用旧库保守双精度精确格式：`signal = s(38,22)`、`coef = s(25,23)`、`acc = s(50,22)`、`energy = s(50,22)`、`soft = s(38,22)`；默认舍入模式 `round`（硬件 `floor(x+0.5)`，半整数向正无穷）、溢出模式 `sat`（饱和）；Viterbi 路径度量支持 `minimum`（饱和）与 `modulo`（回绕）两种归一化模式。

| 阶段 | 节点名 | 含义 | F1 宽位格式 | 舍入 / 溢出 | 浮点范围来源（理论/设计预期，F1 实测标定） |
| --- | --- | --- | --- | --- | --- |
| `Tx` | `tx.pilotAmp` / `tx.syncAmp` / `tx.trafficAmp` | 预合并 `txScale / √2` 后的三路幅度常量 | `s(25,23)` | `round/sat` | `0.629` / `0.223` / `0.234`（IS-98 9600 bps，4800/2400 业务更小） |
| `Tx` | `tx.sum12` / `tx.composite` | 导频+同步、再+业务的三路实数和 | `s(38,22)` | `round/sat` | `\|x\| ≤ 1.086`（三路峰值和 × `txScale/√2`） |
| `Tx` | `tx.pnOut` | 复短 PN 符号选择 `(±c, ±c)`（无乘法） | `s(38,22)` | `round/sat` | `\|I\|, \|Q\| ≤ 1.086` |
| `TxFIR` | `txfir.input` | 4× 零插值后输入 | `s(38,22)` | `round/sat` | `\|I\|, \|Q\| ≤ 1.086` |
| `TxFIR` | `txfir.coef` | 48 抽头单位能量 IS-95 成形系数 | `s(25,23)` | `round/sat` | `\|h\| ≤ 0.415`，`∑\|h\| ≈ 3.49` |
| `TxFIR` | `txfir.product` / `txfir.acc` / `txfir.out` | 流式 FIR 乘积、累加器、输出（跨帧保留状态） | `s(38,22)` / `s(50,22)` / `s(38,22)` | `round/sat` | 输出峰值 `~1.5–2.0` |
| `ADC` | `adc.out` | 模拟 VGA 后的复 I/Q ADC 量化器 | `s(38,22)` | `round/sat` | 稳态 `E[\|x\|²]=1`（5σ≈3.5）；+10 dB 阶跃瞬态峰值 `~11` |
| `AGC` | `agc.detector` | 进入数字功率检测器的 ADC 抽头（防 `fx_abs2` 越 `2⁵³` 精确界） | `s(38,18)` | `round/sat` | 同 `adc.out`；`16×2¹⁸=4.2e6`，平方 `<2⁴⁶ ≪ 2⁵³` |
| `AGC` | `agc.sq` / `agc.acc` | 逐样点 `I²+Q²` 与 1024 样点块累加和 | `s(50,22)` | `round/sat` | 稳态块和 `~1024`；+10 dB 瞬态 `~10240` |
| `AGC` | `agc.threshLo` / `agc.threshHi` | 常量门限 `1024·P_target·10^(∓stepDb/20)` | `s(50,22)` | `round/sat` | `966.7` / `1084.7`（`stepDb = 0.5`） |
| `MF` | `mf.input` / `mf.coef` / `mf.product` / `mf.acc` / `mf.out` | 48 抽头流式 Rx 匹配 FIR（跨帧保留状态） | `s(38,22)` / `s(25,23)` / `s(38,22)` / `s(50,22)` / `s(38,22)` | `round/sat` | 稳态峰值 `~4–5`；+10 dB 瞬态 `~12` |
| `Searcher` | `search.input` / `search.despread` | 候选延迟抽取样点与无缩放 PN 复加减 `(±1∓j)` | `s(38,22)` | `round/sat` | `\|I\|, \|Q\| ≤ ~8`（瞬态 `~20`） |
| `Searcher` | `search.cohAcc` | `Nc = 1024` 码片相干累加 | `s(50,22)` | `round/sat` | 峰值 `~10³`（瞬态 `~3×10³`） |
| `Searcher` | `search.cohScaled` | 右移 10 位（`>> log2(Nc)`）后再求平方，满足 `fx_abs2 < 2⁵³` | `s(38,22)` | `round/sat` | 稳态 `~1–2`；瞬态 `~3–5` |
| `Searcher` | `search.sq` / `search.instEnergy` | 相干段平方能量与 `M = 24` 非相干能量和 | `s(50,22)` | `round/sat` | 稳态 `~2–100`；瞬态 `~1000` |
| `Searcher` | `search.iirDiff` / `search.iirStep` / `search.avgEnergy` | 移位 IIR 平均能量更新 `E + ((E_inst − E) >> s_k)` | `s(50,22)` | `round/sat` | 同 `search.instEnergy` |
| `Searcher` | `search.floorSum` | 非峰区噪声底能量和 `S_floor`（交叉相乘比较，无除法） | `s(50,22)` | `round/sat` | `N_floor ∈ [19, 34]`，`S_floor ~ 50–3000` |
| `Pilot` | `finger.input` / `finger.despread` | Active Finger 抽取与无缩放 PN 复加减 | `s(38,22)` | `round/sat` | 同 `search.despread` |
| `Pilot` | `pilot.acc` / `pilot.shift` | Walsh 0 64 码片累加与右移 6 位（`/64`） | `s(50,22)` / `s(38,22)` | `round/sat` | `pilot.acc ~ 60`；`pilot.shift ~ 1` |
| `Pilot` | `pilot.scaleCoef` / `pilot.sym` | 常量 `1/(A_p·√2)` 乘法得导频符号 `yPilot` | `s(25,23)` / `s(38,22)` | `round/sat` | `\|yPilot\| ~ 0.3–1.5` |
| `Pilot` | `pilot.maAcc` / `pilot.hHat` | 对称 MA `L=127` 双累加器运行和与右移 7 位（`/128`） | `s(50,22)` / `s(38,22)` | `round/sat` | `maAcc ~ 50`；`\|hHat\| ~ 0.3–1.0` |
| `Rake` | `rake.walsh` / `rake.acc` / `rake.shift` | 可配置 Walsh 列表符号翻转、64 码片累加、右移 6 位 | `s(38,22)` / `s(50,22)` / `s(38,22)` | `round/sat` | `rake.acc ~ 40`；`rake.shift ~ 0.6` |
| `Rake` | `rake.scaleCoef` / `rake.sym` | 常量 `1/(A_tr,eff·√2)` 乘法得业务符号 `zTraffic` | `s(25,23)` / `s(38,22)` | `round/sat` | `\|zTraffic\| ~ 0.3–2.0` |
| `Rake` | `rake.weighted` / `rake.mrc` | 复乘 `conj(hHat)·zTraffic` 与多径求和取实部 | `s(38,22)` / `s(50,22)` | `round/sat` | `\|mrc\| ~ 0.1–1.5` |
| `Rake` | `rake.repAcc` / `rake.soft` | 解交织与 `R ∈ {1,2,4}` 重复软合并输出 | `s(50,22)` / `s(38,22)` | `round/sat` | `\|soft\| ~ 0.1–3.0`（F1 实测确认移位量） |
| `Viterbi` | `vit.soft` / `vit.complement` | 无符号 `q`-bit 置信度 `clip(round(L/2 − soft·2^shift), 0, L)` 与补数 `L−z` | `u(12,0)` | `round/sat` | `[0, 4095]`（F1 `q=12`，`scale=1`，`shift` 由范围实测选定） |
| `Viterbi` | `vit.branch` | 2 符号分支度量 `0..2L` | `u(13,0)` | `round/sat` | `[0, 8190]` |
| `Viterbi` | `vit.path` / `vit.normalize` | 256 状态 ACS 路径度量与减最小值归一化 | `u(20,0)` | `round/sat` | 最大跨度 `≤ 18L = 73,710 < 2¹⁷`，`W=20` 零溢出 |

---

### 0.3 浮点链路硬件不友好运算清单与硬件化改写方案（需求 3）

| 序号 | 位置 | 浮点原运算 | 硬件不友好原因 | 提出硬件形式 | 是否改变浮点数值 | 验证策略 |
| --- | --- | --- | --- | --- | :---: | --- |
| 1 | `link_run.m:115-116` | `txScale * composite .* ((±1±j)/√2)` | 含 `1/√2` 乘法及复数 PN 乘法器 | 预合并 `txScale/√2` 进三路幅度常量，PN 改为纯符号选择 `(±c, ±c)` | 否（代数等价） | 逐节点探针比对 |
| 2 | `link_agc_step.m:30-37` | `errDb = 10*log10(P_target/p)`，`abs(errDb) >= stepDb/2` | 含 `log10`、除法、浮点 dB 状态 | 块能量和 `E_blk` 与两常量门限 `T_lo = N·P·10^(-0.025)`、`T_hi = N·P·10^(+0.025)` 比较；输出整数 `gainIdx` 给模拟 VGA | 否（单调变换精确等价） | 浮点逐帧对比 0 差异 |
| 3 | `link_searcher_step.m:13,19` & `link_run.m:202` | `seg .* conj(shortPn)`（含 `1/√2`） | 复数乘法与 `1/√2` 缩放 | 无缩放 `(±1∓j)` 纯加减实现（`±I±Q`, `±Q∓I`）；Searcher 能量统一多 2× 抵消，Finger 将 `1/√2` 吸收进符号率常量 `scaleCoef` | 否（代数等价） | 逐节点探针比对 |
| 4 | `link_searcher_step.m:25-29` | `alpha = max(0.15, 1/sweepCount)` | 含除法 `1/k` 及非 2 的幂系数 `0.15` | 移位表 `s_k = [0, 1, 2, 2, 3, 3, ...]`（即 `alpha = 1, 1/2, 1/4, 1/4, 1/8, ...`），`E ← E + ((E_inst − E) >> s_k)` | **是** | 先在浮点验证 vs `a9c75c0`（配对 CI） |
| 5 | `link_searcher_step.m:50-52,75,102` | `noiseFloor = mean(E(floorMask))`，`r = peak / noiseFloor` | 变长除数 `N_floor ∈ [19,34]` 除法与比值除法 | 交叉相乘：`S_floor = sum(E(floorMask))`，判断 `den·N_floor·peak ≥ num·S_floor`（零除法） | 否（结合 6 一起测） | 与 6 联合验证 |
| 6 | `link_searcher_step.m:75,83,102,124` | 门限 `1.6` / `1.35` / `1.25` / `1.05` | 非二进有理数常量 | 移位加二进有理数：`13/8 (1.625)`、`11/8 (1.375)`、`5/4 (1.25 精确)`、`17/16 (1.0625)` | **是**（~1.5%） | 与 4,5 联合在浮点验证 vs `a9c75c0` |
| 7 | `link_run.m:247` | `hHat = mean(yWin(sameSeg))`（`L=127` 与边界变长 `K`） | 除以 127 及边界变长 `K ∈ [64,126]` | 流式双运行累加器（处理跨段边界，每符号仅 2 次加减）+ 右移 7 位（`/128`），零除法零乘法零 LUT | **是**（稳态 127/128 比例不变，边界微弱衰减） | 与 4–6 联合在浮点验证 vs `a9c75c0` |
| 8 | `link_run.m:471` | `vitdec(..., nTotal, 'term', 'unquant')` | 依赖工具箱浮点译码 | 自写定点终止模式 Viterbi（扩展 `matlab/fixed/vit_decode.m` 支持 `terminated = true`、`scale = 1` 纯移位输入量化、可配回溯深度） | 仅定点量化（浮点 `vit_decode` 与 `vitdec` 逐比特一致） | 浮点逐比特一致性 + F1 宽位配对验证 |

---

### 0.4 旧定点库复用计划与同步信道预留接口（需求 4、5、6）

1. **目录与复用**：
   - 新建 `matlab/link_fx/` 存放阶段 9 流式链路定点模型及验证脚本，不修改 `matlab/link/`（除必要时参考）和 `matlab/syncrake/`。
   - 直接调用 `matlab/fixed/` 的 `fx_fmt`、`fx_node`、`fx_value`、`fx_quant`、`fx_add`、`fx_sub`、`fx_mul`、`fx_cmul`、`fx_abs2`、`fx_shift`、`fx_acc`、`fx_strict`、`fx_log_reset`、`fx_report`、`fixed_fmt`。
   - **唯一改动旧库的最小向后兼容扩展**：在 `matlab/fixed/vit_decode.m` 中新增可选参数 `terminated`（默认 `false`，保持旧 `'trunc'` 行为逐比特不变），当 `terminated = true` 时在帧末强制从 0 状态（MATLAB 索引 1）开始回溯（滑窗步 `k < N` 仍从当前最优状态回溯，与 MATLAB `vitdec(..., depth, 'term')` 语义一致）。改动后运行 `verify_vit`、`verify_fx_lib`、`verify_fx_integer`、`verify_fixed_integration(3)` 全部回归通过。
   - 在 `matlab/link_fx/` 中编写流式定点 FIR `link_fx_fir.m`（跨帧保留 `firState`，支持 `exactFIR` 快速整数路径并与 `fx_strict(true)` 逐比特一致）。
2. **同步信道预留接口（需求 5，不新增功能，须与无钩子版逐比特一致）**：
   - **(a) 显式时间参考状态 `timingState`**：结构体含 `sysChipCount`、`pnPhase`、`frameOffsetChips`（`int64`），由 `cfg.timingInit` 初始化（默认全 0 复现已知定时），取代 `(rxFrameIdx-1)*nChips`。
   - **(b) 参数化 Searcher 窗口**：`cfg.searchWindowStart`、`cfg.searchWindowLength`（与 `searchMinDelay`/`searchMaxDelay` 同步，不再写死 0–12 chips）。
   - **(c) 可配置 Finger Walsh 列表**：`cfg.fingerWalshCodes`（`64 × N_ch`，默认 `[W0, W1]`）、`cfg.fingerWalshNames`、`cfg.fingerWalshScales`，后续可直接追加 `W32` 同步分支而无需改解扩循环。
   - **(d) Viterbi 帧长参数化**：译码入口 `link_fx_decode_frame(soft, nTotal, nPayload, cfg)` 显式接收帧长 `nTotal` 与载荷长 `nPayload`。
3. **整比特可复现与范围统计（需求 6）**：
   - 所有定点模块内部全部使用 `fx_value` 整数载体运算，通过 `fx_strict(true)` vs `fx_strict(false)` 逐比特一致性测试验证无隐藏双精度算术。
   - 在 `link_fx_run.m` 中内建可选节点范围探针（记录每节点 `max(|x|)` 及分位数 `p50/p95/p99/p99.9/max`）与逐阶段浮点↔定点差值探针。

---

### 0.5 运行计划（主机分配、进程数与耗时估算）

可用计算资源（已实测 `free -g`）：
- 本地 `cherry-lite`：16 核 / 23 GB 可用，限制 `≤ 14` MATLAB 进程（规划用 12–14 进程）。
- 远端 `cherry-server`（`192.168.0.100`）：20 核 / 28 GB 可用，限制 `≤ 18` MATLAB 进程（规划用 16–18 进程）；每批前 `rsync -a --delete` 同步代码，结束后回传 `results/link-fx/`。
- 全部使用 `matlab -singleCompThread -batch`。

| F1 任务 | 规模 | 分配主机（进程数） | 预估墙钟时间 |
| --- | --- | --- | --- |
| 1. 硬件化浮点参考验证（需求 3） | AWGN 9600 (15 点×3000 帧) + QS `[2,7]` (10/14/15/16 dB × 210 通话) | `cherry-lite` (12) + `cherry-server` (16) | ~1.5 min |
| 2. 单元测试（无噪声、钩子逐比特、逐阶段探针、strict 整数复现、旧库回归） | 若干短仿真 | `cherry-lite` (1) | ~1 min |
| 3. F1 宽位定点 vs 新浮点配对曲线 | AWGN 9600 `0:0.25:3.5` (15 点×3000 帧) + 4800/2400 各 1 点 (2.5 dB) + QS `[2,7]` 9600 (`10, 14, 15, 16 dB`, 210 通话/点) + 4800/2400 各 1 点 (15 dB) | `cherry-server` (16–18) + `cherry-lite` (12–14) | ~8–15 min（宽位定点约慢于浮点 3–6×，先测单通话耗时再精确分配） |
| 4. 定点 Viterbi 回溯深度扫描 | AWGN 9600 2.5 dB (3000 帧) & QS `[2,7]` 15 dB (210 通话)，`depth ∈ {24, 32, 40, 48, 64, 96, 128, 192}` | `cherry-lite` (12) + `cherry-server` (16) | ~3–5 min |
| 5. 全节点范围统计（含 P2 ±10 dB 功率阶跃） | AWGN 2.5 dB、QS `[2,7]` 15 dB（覆盖深/浅衰落）、AWGN/Static `[2,7]` 2.0 dB ±10 dB 阶跃（3000 帧） | `cherry-lite` (4) | ~2–3 min |

---

### 0.6 F0 假设清单

1. **硬件化 Searcher 参数选择**：IIR 移位表取 `s_k = [0, 1, 2, 2, 3, 3, ...]`（稳态 `1/8 = 0.125` 替代 `0.15`），门限取 `13/8 (1.625)`、`11/8 (1.375)`、`5/4 (1.25)`、`17/16 (1.0625)` 替代 `1.6/1.35/1.25/1.05`；均先在浮点验证相对 `a9c75c0` 的配对差异。
2. **对称 MA 滤波除以 128**：用双运行累加器 + 右移 7 位（`/128`）替代 `/127` 及边界 `/K`，消除除法器与倒数 LUT；同样先在浮点验证配对差异。
3. **AGC 检测器输入宽位格式**：F1 中 `agc.detector` 取 `s(38,18)`（而非 `s(38,22)`），保证在 +10 dB 瞬态高斯极端峰（`|I|≈16`）下 `fx_abs2` 中间平方仍严格低于 `2⁵³` 精确界（500× 余量），精度 `2⁻¹⁸ ≈ 3.8×10⁻⁶`。
4. **F1 宽位 Viterbi 参数**：取 `q = 12`、`branchWidth = 13`、`metricWidth = 20`、`normalization = 'minimum'`、`scale = 1`（纯 2 的幂移位 `shift`，按实测软值范围选定使全链路无显著削波），保证宽位基线自身量化损失 ≈ 0 dB。
5. **F1 宽位 QS 抽样点**：按规范选取 BER `1e-2` 与 `1e-3` 附近点（`[10, 14, 15, 16]` dB，P4 交点分别为 `9.93 dB` 和 `15.17 dB`），每点 210 次配对分层通话（5+25 帧，沿用 `p4_qs_plan` 种子）。

---

## F1 — 宽位 `s(38,22)` 定点流式链路实现与验收

（注：按协调者范围更新 `3e44e13`，F2 量化阶段已取消，本报告止于 F1 宽位基线与精简范围统计。）

### 1.1 实现摘要与代码结构

- **旧库唯一最小向后兼容扩展**：`matlab/fixed/vit_decode.m` 新增可选参数 `terminated`（默认 `false`），`true` 时帧末回溯强制从 0 状态（索引 1）起始，滑窗步 `k < N` 仍从当前最优状态回溯；与 MATLAB `vitdec(..., depth, 'term', 'unquant')` 在 `N ∈ {192, 96, 48}`、`depth ∈ {24, 40, N}` 上逐比特一致（0 比特差异）。
- **新建流式定点链路**（`matlab/link_fx/`）：
  - `link_fx_config.m`：9 个独立浮点/定点开关（`Tx`/`TxFIR`/`ADC`/`AGC`/`MF`/`Searcher`/`Pilot`/`Rake`/`Viterbi`）、`hwFriendly` 开关、全精度 FIR MAC 格式 `s(53,45)`（触发 `exactFIR` 快速整数路径且与 `fx_strict(true)` 逐比特一致）、F1 宽位 Viterbi（`q=13, scale=1, shift=12, branchWidth=14, metricWidth=20, minimum`）、以及需求 5 的 4 项同步信道预留钩子（`timingInit`/`timingState`、`searchWindowStart/Length`、`fingerWalshCodes/Names/Scales`、显式 `nTotal/nPayload` 译码参数）。
  - `link_fx_fir.m`：跨帧保持延迟线状态的流式定点 FIR。
  - `link_fx_agc_step.m`：模拟浮点 VGA → ADC 量化器 → 数字能量累加 + 双常量门限比较器（输出整数 `gainIdx`，零 `log10`、零除法）。
  - `link_fx_searcher_step.m`：无缩放 PN 复加减、`Nc=1024` 相干累加 + `>> 10` 缩放到 `fx_abs2` 安全域、`M=24` 非相干和、移位 IIR（`s_k = [0,1,2,2,3,...]`）、交叉相乘二进有理数门限比较（`13/8, 11/8, 5/4, 17/16`，零除法）。
  - `link_fx_pilot_ma.m`：O(1) 双运行累加器流式对称 MA（`L=127, D=63`）+ `>> 7`（`/128`，零除法零乘法零 LUT）。
  - `link_fx_decode_frame.m` 与 `link_fx_run.m`：完整流式主循环、可配置多 Walsh 解扩、未归一化 MRC、重复软合并与自写定点终止模式 Viterbi。
  - 实测全定点仿真速度：`0.425 s/帧`（较初版逐抽头 FIR/逐符号 MA 提速 **3.1×**）。

---

### 1.2 单元测试、逐阶段探针与旧库回归（`verify_link_fx.m`，主机：`cherry-lite`）

| 检查项 | 结果 | 关键指标 |
| --- | :---: | --- |
| 1. `hwFriendly=false, allFixed=false` vs `a9c75c0 link_run` | **PASS** | AWGN & QS × 三速率（6/6）逐帧误码与 Finger 延迟完全一致 |
| 2. 流式定点 FIR 逐帧拼接 vs 整段滤波 | **PASS** | 最大差 `0.00e+00`（逐比特一致） |
| 3. 双累加器流式 Pilot MA vs 直接滑窗 `sum(sameSeg) >> 7` | **PASS** | 含静默/切换段边界最大差 `0.00e+00`（逐比特一致） |
| 4. 无噪声全定点 0 误码（AWGN & QS `[2,7]` × 9600/4800/2400） | **PASS** | 6/6 均为 `0` 误码、`0` 溢出、`100.0%` 锁定 |
| 5. 需求 5 同步信道钩子逐比特一致（含追加 `W32` 同步分支） | **PASS** | 误码、`hHat`、`softCombined`、`decBits` 逐比特一致 |
| 6. 需求 6 整数可复现性（`fx_strict(true)` vs `fx_strict(false)`） | **PASS** | 全链路所有探针逐比特一致、`0` 溢出 |
| 7. 旧库回归（`verify_fx_lib`、`verify_fx_integer`、`verify_vit`、`verify_fixed_integration(3)`） | **PASS** | 全部通过（18/18 宽位恒等批 0 差异 0 溢出） |

#### 逐阶段浮点↔宽位定点探针差值（`hwFriendly=true`，QS `[2,7]` 10 dB，0 溢出，0 比特差异）

| 探针节点 | 最大绝对差 `MaxAbsDiff` | 最大相对差 `MaxRelDiff` | 说明 |
| --- | ---: | ---: | --- |
| `txChips` | `2.895e-07` | `1.886e-07` | `~1.2 × 2⁻²²` |
| `txWave` | `7.236e-07` | `5.940e-07` | 全精度 `s(53,45)` MAC 单次舍入 |
| `adcWave` | `6.819e-07` | `1.939e-07` | `s(38,22)` ADC 边界 |
| `mfRaw` | `1.199e-06` | `2.729e-07` | 48 抽头匹配 FIR 累计 |
| `searchInstEnergy` / `searchAvgEnergy` | `1.209e-05` / `1.114e-05` | `7.205e-07` / `6.674e-07` | 平方能量相对差 `< 10⁻⁶`，延迟判决一致 |
| `yPilot` / `hHat` | `2.658e-07` / `2.373e-07` | `8.206e-07` / `1.071e-06` | `~2⁻²²` 级别 |
| `zTraffic` / `softCombined` | `3.141e-07` / `3.112e-07` | `6.839e-07` / `2.231e-06` | `~2⁻²²` 级别 |

---

### 1.3 硬件化浮点参考（需求 3）与 F1 宽位定点配对 BER 验收

所有曲线均在同一种子与同一信道样本上配对运行三种模式：**Legacy Float**（`a9c75c0` 精确复现）、**HW Float**（需求 3 硬件化浮点参考）、**Wide Fixed**（F1 全定点宽位基线）。

#### (a) 单径 AWGN（`0:0.25:3.5` dB，9600 bps，3,000 帧/点 + 4800/2400 @ 2.5 dB；主机：`cherry-server`；`results/link-fx/f1_awgn_summary.csv`）

| 曲线 | Eb/N0 (dB) | Legacy Float BER | HW Float BER | Wide Fixed BER | HW / Leg [95% CI] | Fx / HW [95% CI] | 溢出 |
| --- | ---: | ---: | ---: | ---: | --- | --- | ---: |
| `awgn_9600` | 0.00 | 1.7298e-1 | 1.7298e-1 | 1.7254e-1 | 1.0000 [1.0000, 1.0000] | 0.9975 [0.9928, 1.0020] | 0 |
| `awgn_9600` | 1.00 | 3.8832e-2 | 3.8832e-2 | 3.8656e-2 | 1.0000 [1.0000, 1.0000] | 0.9955 [0.9857, 1.0049] | 0 |
| `awgn_9600` | 2.00 | 3.2591e-3 | 3.2591e-3 | 3.3514e-3 | 1.0000 [1.0000, 1.0000] | 1.0283 [0.9948, 1.0815] | 0 |
| `awgn_9600` | 2.25 | 1.8804e-3 | 1.8804e-3 | 1.8696e-3 | 1.0000 [1.0000, 1.0000] | 0.9942 [0.9608, 1.0263] | 0 |
| `awgn_9600` | **2.50** | **1.0598e-3** | **1.0598e-3** | **1.0362e-3** | **1.0000 [1.0000, 1.0000]** | **0.9778 [0.9292, 1.0000]** | **0** |
| `awgn_9600` | 2.75 | 3.1703e-4 | 3.1703e-4 | 3.0797e-4 | 1.0000 [1.0000, 1.0000] | 0.9714 [0.9013, 1.0000] | 0 |
| `awgn_9600` | 3.00 | 1.0145e-4 | 1.0145e-4 | 1.2138e-4 | 1.0000 [1.0000, 1.0000] | 1.1964 [1.0000, 2.1379] | 0 |
| `awgn_9600` | 3.25 | 1.0326e-4 | 1.0326e-4 | 1.0326e-4 | 1.0000 [1.0000, 1.0000] | 1.0000 [1.0000, 1.0000] | 0 |
| `awgn_9600` | 3.50 | 0.0000e+0 | 0.0000e+0 | 0.0000e+0 | 1.0000 [1.0000, 1.0000] | 1.0000 [1.0000, 1.0000] | 0 |
| `awgn_4800` | 2.50 | 9.7727e-4 | 9.7727e-4 | 9.7727e-4 | 1.0000 [1.0000, 1.0000] | 1.0000 [1.0000, 1.0000] | 0 |
| `awgn_2400` | 2.50 | 3.0500e-3 | 3.0500e-3 | 3.0500e-3 | 1.0000 [1.0000, 1.0000] | 1.0000 [1.0000, 1.0000] | 0 |

- **AWGN 9600 BER = $10^{-3}$ 交点**（完整 15 点见 `f1_awgn_summary.csv`）：
  - Legacy Float：`2.5120 dB [2.4185, 2.5628]`
  - HW Float：`2.5120 dB [2.4185, 2.5628]`（配对 `HW − Leg = +0.0000 dB [+0.0000, +0.0000]`）
  - Wide Fixed：`2.5073 dB [2.4122, 2.5583]`（配对 `Fx − HW = −0.0047 dB [−0.0208, +0.0005]`）

#### (b) 准静态两径瑞利 `[2, 7]` `1:0.36`（210 次配对分层通话/点；主机：`cherry-lite`；`results/link-fx/f1_qs_summary.csv`）

| 曲线 | Eb/N0 (dB) | Legacy Float BER | HW Float BER | Wide Fixed BER | HW / Leg [95% CI] | Fx / HW [95% CI] | 溢出 |
| --- | ---: | ---: | ---: | ---: | --- | --- | ---: |
| `qs_9600` | 10 | 9.7192e-3 | 9.7220e-3 | 9.7266e-3 | 1.0003 [0.9984, 1.0029] | 1.0005 [0.9977, 1.0036] | 0 |
| `qs_9600` | 14 | 1.7284e-3 | 1.7307e-3 | 1.7364e-3 | 1.0013 [1.0000, 1.0034] | 1.0033 [1.0002, 1.0067] | 0 |
| `qs_9600` | 15 | 1.0719e-3 | 1.0717e-3 | 1.0719e-3 | 0.9999 [0.9995, 1.0002] | 1.0002 [0.9964, 1.0038] | 0 |
| `qs_9600` | 16 | 7.0793e-4 | 7.0777e-4 | 7.0637e-4 | 0.9998 [0.9990, 1.0002] | 0.9980 [0.9949, 1.0010] | 0 |
| `qs_4800` | 15 | 9.8905e-4 | 9.9002e-4 | 9.9067e-4 | 1.0010 [1.0001, 1.0021] | 1.0007 [0.9992, 1.0023] | 0 |
| `qs_2400` | 15 | 8.7487e-4 | 8.7597e-4 | 8.7679e-4 | 1.0013 [0.9998, 1.0036] | 1.0009 [0.9999, 1.0022] | 2403* |

*\*注：`qs_2400` 仅在最强层（`sh7`，瞬时 $\gamma_{\text{eff}} > 8\text{ dB}$ 且 $R=4$ 重复软叠加）出现 2,403 次 `vit.soft` 良性削波（FS ±1.0，对应通话 BER = 0），对误码无任何影响；其余全部 58/59 个任务均为 0 溢出。*

- **QS `[2, 7]` 9600 BER = $10^{-3}$ 交点**：
  - Legacy Float：`15.1673 dB [15.0404, 15.2687]`
  - HW Float：`15.1669 dB [15.0404, 15.2681]`（配对 `HW − Leg = −0.0004 dB [−0.0012, +0.0004]`）
  - Wide Fixed：`15.1665 dB [15.0395, 15.2673]`（配对 `Fx − HW = −0.0004 dB [−0.0076, +0.0075]`）
- **结论**：需求 3 全部硬件化改写（Searcher 移位 IIR、二进有理数交叉相乘门限、Pilot MA `/128`、AGC 双门限）在浮点与宽位定点上均与 `a9c75c0` 统计等价（交点差 `≤ 0.005 dB`，CI 完整包含 0）。

---

### 1.4 定点终止模式 Viterbi 回溯深度扫描（需求 4）

在完全相同的定点解调软值上扫描回溯深度 `depth ∈ {24, 32, 40, 48, 64, 96, 128, 192}`（AWGN 9600 @ 2.5 dB 3,000 帧产自 `cherry-server`；QS `[2, 7]` 9600 @ 15 dB 210 层通话产自 `cherry-lite`；`results/link-fx/f1_vit_depth_sweep.csv`）：

| 回溯深度 `depth` | 幸存 RAM (bit) | AWGN 2.5 dB BER | AWGN FER | AWGN vs 192 [95% CI] | QS 15 dB BER | QS FER | QS vs 192 [95% CI] |
| ---: | ---: | ---: | ---: | --- | ---: | ---: | --- |
| 24 | 6,144 (0.75 KB) | 4.9728e-3 | 1.840e-1 | 4.799× [3.796, 6.465] | 1.2315e-3 | 5.984e-3 | 1.149× [1.130, 1.169] |
| 32 | 8,192 (1.00 KB) | 2.6667e-3 | 1.000e-1 | 2.573× [2.121, 3.333] | 1.1630e-3 | 5.094e-3 | 1.085× [1.071, 1.100] |
| 40 | 10,240 (1.25 KB) | 1.6612e-3 | 5.500e-2 | 1.603× [1.375, 1.969] | 1.1234e-3 | 4.607e-3 | 1.048× [1.037, 1.060] |
| 48 | 12,288 (1.50 KB) | 1.2264e-3 | 3.233e-2 | 1.184× [1.045, 1.377] | 1.1020e-3 | 4.287e-3 | 1.028× [1.020, 1.038] |
| 64 | 16,384 (2.00 KB) | 1.0815e-3 | 2.000e-2 | 1.044× [0.984, 1.138] | 1.0803e-3 | 3.969e-3 | 1.008× [1.001, 1.014] |
| **96** | **24,576 (3.00 KB)** | **1.0417e-3** | **1.767e-2** | **1.005× [1.000, 1.019]** | **1.0725e-3** | **3.717e-3** | **1.001× [0.997, 1.005]** |
| 128 | 32,768 (4.00 KB) | 1.0362e-3 | 1.767e-2 | 1.000× [1.000, 1.000] | 1.0702e-3 | 3.687e-3 | 0.998× [0.996, 1.001] |
| **192 (整帧 ML)** | **49,152 (6.00 KB)** | **1.0362e-3** | **1.767e-2** | **1.000×（参考）** | **1.0719e-3** | **3.681e-3** | **1.000×（参考）** |

- **选型建议**：IS-95 业务帧为 20 ms 独立终止帧（`N_total = 192/96/48`），整帧回溯 `depth = N_total` 仅需 `256 × 192 = 49,152 bit`（**6 KB** 单比特幸存 RAM），无滑窗重复回溯控制开销且达到精确 ML 性能；因此 **默认推荐整帧回溯 `depth = N_total`**。若 RTL 需折中内存/延迟，**`depth = 96`**（`10.7×K`，3 KB RAM）可将 AWGN 与 QS 损失均压至 `≤ 0.5%`（`< 0.005 dB`）；`depth = 40` 在 AWGN 2.5 dB 仍造成 `1.60×` BER 恶化（与阶段 9 P4 浮点发现一致）。

---

### 1.5 精简节点范围统计（含 P2 ±10 dB 功率阶跃，主机：`cherry-lite`，`results/link-fx/f1_range_stats.csv`）

全定点宽位模式在 4 个场景下均 **0 溢出**（±10 dB 阶跃 AWGN 2.0 dB BER = `3.625e-3`、Static `[2,7]` 2.0 dB BER = `2.638e-3`）：

| 节点 | AWGN 2.5 dB (`p99` / `max`) | QS 15 dB (`p99` / `max`) | ±10 dB 阶跃最严 (`p99` / `max`) | 全局最大 `max\|x\|` |
| --- | --- | --- | --- | ---: |
| `tx.composite` / `tx.pnOut` | 1.09 / 1.09 | 1.09 / 1.09 | 1.09 / 1.09 | 1.09 |
| `txfir.out` | 0.742 / 1.03 | 0.743 / 1.03 | 0.742 / 1.03 | 1.03 |
| `adc.out` | 2.98 / 7.67 | 1.83 / 4.02 | 3.12 / 8.25 | 8.25 |
| `agc.sq` / `agc.acc` | 15.7 / 68.9 ; 1.16e3 / 8.95e3 | 18.6 / 18.6 ; 1.19e3 / 1.29e3 | 16.6 / 72.6 ; 1.16e3 / 9.94e3 | 72.6 / 9.94e3 |
| `mf.out` | 3.04 / 7.19 | 2.89 / 6.30 | 3.26 / 8.81 | 8.81 |
| `search.cohAcc` / `cohScaled` | 550 / 1.06e3 ; 0.537 / 1.04 | 1.48e3 / 1.48e3 ; 1.45 / 1.45 | 524 / 1.29e3 ; 0.512 / 1.26 | 1.48e3 / 1.45 |
| `search.instEnergy` / `avgEnergy` | 4.53 / 6.56 ; 4.54 / 6.56 | 45.4 / 46.2 ; 45.4 / 45.5 | 4.06 / 6.82 ; 4.06 / 6.49 | 46.2 / 45.5 |
| `search.floorSum` | 1.51 / 2.15 | 10.7 / 10.7 | 1.43 / 2.50 | 10.7 |
| `finger.despread` | 5.58 / 6.02 | 6.28 / 6.28 | 5.47 / 11.4 | 11.4 |
| `pilot.acc` / `pilot.sym` | 59.8 / 62.1 ; 0.181 / 0.255 | 123 / 123 ; 0.410 / 0.506 | 58.4 / 128 ; 0.175 / 0.527 | 128 / 0.527 |
| `pilot.maAcc` / `pilot.hHat` | 15.7 / 16.2 ; 0.119 / 0.126 | 44.7 / 44.7 ; 0.345 / 0.349 | 14.9 / 22.3 ; 0.174 / 0.174 | 44.7 / 0.349 |
| `rake.acc` / `rake.sym` | 44.3 / 57.1 ; 0.294 / 0.631 | 76.6 / 76.6 ; 0.534 / 0.846 | 42.0 / 74.9 ; 0.290 / 0.827 | 76.6 / 0.846 |
| `rake.weighted` / `rake.soft` | 0.033 / 0.071 ; 0.036 / 0.071 | 0.194 / 0.293 ; 0.316 / 0.394 | 0.031 / 0.142 ; 0.035 / 0.127 | 0.293 / 0.394 |

---

### 1.6 F1 新增假设与原始数据索引

- **F1 新增假设**：
  6. **全精度 FIR MAC**：`txfir.product/acc` 与 `mf.product/acc` 采用 `s(53,45)`（完整乘积与累加器，仅在 `out` 处 `s(38,22)` 单次舍入），既符合硬件 DSP MAC 结构，又可激活 `exactFIR` 快速路径并与 `fx_strict(true)` 逐比特一致。
  7. **F1 宽位 Viterbi 移位与位宽**：由实测软值范围（AWGN 9600 软值 RMS `~0.025`，最大 `0.071`；QS 15 dB `9600` 最大 `0.394`）选定 `q = 13, scale = 1, shift = 12, branchWidth = 14, metricWidth = 20`（满量程 `±1.0`，步长 `2⁻¹² = 2.44×10⁻⁴`）。
- **原始数据与主机归属（`results/link-fx/`）**：
  - `f1_awgn_summary.csv`、`awgn/*.mat`（`cherry-server`）：AWGN 9600 15 点 + 4800/2400 @ 2.5 dB 配对对比及 AWGN Viterbi 回溯深度扫描。
  - `f1_qs_summary.csv`、`qs/*.mat`（`cherry-lite`）：QS `[2,7]` `1:0.36` 9600 (`10/14/15/16` dB) + 4800/2400 @ 15 dB 配对对比及 QS Viterbi 回溯深度扫描。
  - `f1_vit_depth_sweep.csv`（`cherry-server` + `cherry-lite`）：定点 Viterbi 回溯深度扫描汇总。
  - `f1_range_stats.csv`、`ranges/*.mat`（`cherry-lite`）：AWGN、QS 及 P2 ±10 dB 功率阶跃全节点范围统计。

