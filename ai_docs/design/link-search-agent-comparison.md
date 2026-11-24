# 多 Agent 与多方法接收机位宽搜索统一对比总结

日期：2026-11-23  
口径：全部候选表均在 `main` 上使用同一套结构面积模型（`hardware/link/cost/link_structural_cost.py`）、Yosys 0.33 + `sky130_fd_sc_hd__tt_025C_1v80.lib` 扁平化综合、以及阶段 13 的 `LINK_SRAM22` 宏自动触发规则（5 宏全触发 LEF 总面积为 `582,212.43 µm²`）统一评估。

## 最终选型

选取 **Codex (`gpt-6.2-sol`) Bisect 8 小时极限搜索**得到的 [bisect_extreme.json](../../hardware/link/widths/bisect/bisect_extreme.json) 作为最终位宽表（同步更新至 [final_rx.json](../../hardware/link/widths/final_rx.json)；原阶段 12 基线仍保留在 `hardware/link/widths/search/qs015/bisect_best.json`）。

- 结构模型总面积：**1,321,494 µm²**（较原阶段 12 `final_rx` 降 14.4%，较宽位 `wide_f1` 降 79.5%；逻辑 174,365，存储 1,147,129，推断 RAM **28,300 bit**）。
- Yosys 全 DFF 面积：**1,399,662 µm²**；阶段 13 5 宏 `LINK_SRAM22` 总面积：**955,054 µm²**（372,841 标准单元 + 582,212 宏）。
- 独立 bank-60 三场景配对 BER 损失（BER = 1e-3，95% CI）：AWGN **0.349 dB** `[0.314, 0.384]`、QS `[2,7]` **0.320 dB** `[0.301, 0.339]`、QS `[2,7.5]` **0.312 dB** `[0.294, 0.331]`；4800 / 2400 bit/s 低速与 ±10 dB 功率阶跃全通过；DFF 与 `LINK_SRAM22` RTL 逐比特一致。

## 统一口径汇总表

### 一、通过 `< 0.40 dB` 验收的正式候选

| 排名 | Agent / 阶段 | 方法 | 位宽表 | 模型逻辑 (µm²) | 模型存储 (µm²) | 模型总面积 (µm²) | RAM (bit) | Yosys 全 DFF (µm²) | SRAM22 含宏 (µm²) | 触发宏 | 实测 BER 损失 AWGN / QS7 / QS7.5 (dB) |
|---:|---|---|---|---:|---:|---:|---:|---:|---:|:---:|---|
| 1 | Codex (`gpt-6.2-sol`) | Bisect + 8h 极限挤压 | `widths/bisect/bisect_extreme.json` | 174,365 | 1,147,129 | 1,321,494 | 28,300 | 1,399,662 | 955,054 | 5/5 | 0.349 / 0.320 / 0.312 |
| 2 | 阶段 12 基线 | Bisect (qs015) | `widths/search/qs015/bisect_best.json` | 199,002 | 1,343,965 | 1,542,967 | 33,156 | 1,650,782 | 1,007,438 | 5/5 | 0.222 / 0.308 / 0.263 |
| 3 | 阶段 12 基线 | Enum (qs015) | `widths/search/qs015/enum_best.json` | 194,129 | 1,354,180 | 1,548,309 | 33,408 | — | ~1,037k (估) | 4/5 (缺 traffic) | 0.263 / 0.205 / 0.181 |
| 4 | Codex (`gpt-6.2-sol`) | Heuristic + 8h 极限挤压 | `widths/heuristic/heuristic_extreme.json` | 198,561 | 1,382,716 | 1,581,277 | 34,112 | 1,630,752 | 994,223 | 5/5 | 0.329 / 0.265 / 0.254（2400 AWGN 偏高） |
| 5 | Claude Opus 5.5 (`high`) | Free 自由发挥 (`cand_v2`) | `widths/claude_free/claude_free_best.json` | 216,016 | 1,395,201 | 1,611,217 | 34,420 | 1,684,099 | ~1,174k (估) | 3/5 (缺 deint/traffic) | 0.335 / 0.285 / 0.244（9600 & DFF RTL PASS） |
| 6 | Codex (`gpt-6.2-sol`) | Heuristic R2 `aggressive` | `widths/heuristic/heuristic_aggressive.json` | 199,300 | 1,538,369 | 1,737,669 | 37,952 | 1,800,421 | 1,196,197 | 4/5 (缺 vit_work) | 0.169 / 0.199 / 0.210 |
| 7 | 阶段 12 基线 | Greedy (qs015) | `widths/search/qs015/greedy_best.json` | 183,836 | 1,573,067 | 1,756,902 | 38,808 | — | ~1,376k (估) | 4/5 (缺 vit_work) | 0.240 / 0.293 / 0.220 |
| 8 | Codex (`gpt-6.2-sol`) | Heuristic R1 `best` | `widths/heuristic/heuristic_best.json` | 236,630 | 1,926,691 | 2,163,320 | 47,532 | — | ~1,733k (估) | 2/5 | 0.047 / 0.075 / 0.080 |
| 9 | Codex (`gpt-6.2-sol`) | Heuristic R1 `nosat` | `widths/heuristic/heuristic_nosat.json` | 309,120 | 2,712,900 | 3,022,020 | 66,928 | — | ~3,191k (估) | 0/5 | 无饱和保守基线 |
| — | 阶段 10 基线 | 宽位定点 `wide_f1` | `widths/wide_f1.json` | 1,042,856 | 5,397,425 | 6,440,281 | 133,156 | 6,738,991 | 6,704,201 | 0/5 | 0.000 |

### 二、Claude Opus 5.5 上游中转中断前的中间产物

三路 Claude Opus 5.5 (`high`) 从零隔离实验在中途因上游 API 中转工具桥接故障中止，其全部探索代码与中间表已归档保留：

| 赛道 | 中间候选 | 模型总面积 (µm²) | RAM (bit) | 触发宏 | 状态 / 实测结果 |
|---|---|---:|---:|:---:|---|
| Claude Bisect (Stage-1) | `search/claude_bisect/bisect_from_vit_0.35.json` | 1,509,465 | 32,648 | 4/5 (缺 deint) | 汇总其已完成 shards：AWGN `+0.333 ± 0.042` PASS，QS `[2,7]` `+0.457 ± 0.043` / QS `[2,7.5]` `+0.433 ± 0.042` 均超 0.40 dB（FAIL） |
| Claude Free (Stage-3) | `search/claude_free/cand_v3_qs0.22.json` | 1,536,294 | 33,084 | 3/5 (缺 deint/traffic) | 刚产出，未做 BER 实测 |
| Claude Heuristic (WIP) | `widths/claude_heuristic/c1_f8_g0_d48.json` | 2,301,248 | 49,996 | 1/5 (仅 surv) | 停在统一 `F=8` 且 Viterbi 未压缩（`q=13, mw=20`） |

## 归档代码位置

- Codex Bisect 极限搜索：`hardware/link/search/bisect_extreme/`，详细报告 [link-search-bisect-extreme.md](link-search-bisect-extreme.md)
- Codex 工程启发式 R1–R3：`hardware/link/search/heuristic/`，详细报告 [link-search-heuristic.md](link-search-heuristic.md)、[link-search-heuristic-extreme.md](link-search-heuristic-extreme.md)
- Claude Free：`hardware/link/search/claude_free/`、`hardware/link/widths/claude_free/`
- Claude Bisect：`hardware/link/search/claude_bisect/`、`hardware/link/widths/claude_bisect/`
- Claude Heuristic：`hardware/link/search/claude_heuristic/`、`hardware/link/widths/claude_heuristic/`
