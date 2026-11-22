# Spec: receiver RTL bit-exact with the wide fixed model + calibrated cost function (H0–H2)

Author: Claude (coordinator/reviewer). Branch: `link-rtl` (already checked out; created from main 3f94f7a).
Date: 2026-11-20. User decisions: `docs/decisions/07-rtl-quant-scope.md` (read it; do not reopen).

## Background (decided — do not reopen)

- Bit-true reference = stage-10 wide fixed model `matlab/link_fx/` (report `ai_docs/design/link-fx.md`, node table
  §0.2, hardware-unfriendly-op table §0.3, F1 results §1). Float reference = `matlab/link/` (stage 9).
- **RTL scope = receiver only**: from complex ADC codes (4 samples/chip) to decoded payload bits. Includes the
  digital AGC (power detector, loop decision, integer `gainIdx` output to the analog VGA), periodic Searcher +
  finger manager, finger despreading with configurable Walsh list, pilot despread + symmetric MA L=127, traffic
  despread, unnormalised MRC, deinterleave, repetition soft-combining (R=1/2/4), terminated Viterbi with
  parameterised frame length and traceback depth. Tx, channel, VGA and ADC quantiser stay in MATLAB.
- The 4 sync-channel hooks of the fixed model must exist in RTL as well: explicit timing state
  (`sysChipCount`, `pnPhase`, `frameOffsetChips`, initialised from a register/port), Searcher window
  start/length as runtime inputs or parameters, per-finger Walsh code configurable, Viterbi frame length a
  runtime input (192/96/48 at least).
- The old `hardware/rtl`, `hardware/tb`, `hardware/cost`, `hardware/optimization` are the **rejected batch
  architecture**. Do not modify or reuse that RTL. You may read `hardware/cost/*.py`, `hardware/scripts/*.sh` for
  tool-flow ideas (Yosys + sky130 liberty `/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib`).
  New work goes into `hardware/link/` (`rtl/`, `tb/`, `cost/`, `scripts/`).
- Later phases (not in this spec, coordinator will write them after review): a quantisation-noise model, three
  isolated width searches (enumeration / bisection / greedy), BER acceptance (< 0.4 dB vs float at BER 1e-3 on
  AWGN 9600, QS [2,7] and QS [2,7.5]). Search variables will be **integer and fraction bits of every
  quantisation node, plus ADC width, AGC target power, matched-FIR coefficient width and Viterbi
  soft-bits/traceback depth**. H1/H2 must make all of these parameterisable — that is the main reason for this
  spec.

## Requirements

1. **Per-node width parameterisation (MATLAB + RTL from one source).** Today `link_fx_config` uses 5 shared
   format groups. Make every quantisation node in link-fx §0.2 (receiver side) individually configurable
   (word length, fraction length; rounding/saturation stay as listed unless a node has a reason to differ —
   list it). Define a single machine-readable width table (e.g. `hardware/link/widths/*.json`) that is read by
   MATLAB (`link_fx_config`) and turned into SV parameters/defines by a script, so the two cannot drift. Also
   parameterise ADC width (int/frac), AGC target power (with derived thresholds), MF coefficient width (coefficient
   quantisation computed from the same rule in both), Viterbi `q`/`shift`/branch/metric widths and traceback depth.
   The default table must reproduce stage 10 bit-exactly (prove with `verify_link_fx` and the F1 probe files;
   legacy checks `verify_fixed_integration(3)` and `verify_fx_lib` must still pass).
2. **Architecture first (H0).** There is no clock-frequency target; the data rate is low, so resources may be
   time-shared. Propose a concrete architecture: clock assumption (e.g. N× chip rate), which blocks are
   time-multiplexed (Searcher hypotheses, fingers, Viterbi ACS parallelism, MF taps), number of fingers, all
   memories with depth × width as a function of the width parameters. Architecture must be fixed and
   independent of widths (widths change only datapath/storage sizes). It must be a streaming design: no storage
   other than what the algorithm needs (MF delay line, Searcher accumulators, pilot 63-symbol delay line per
   finger, deinterleaver frame, Viterbi survivor memory per traceback depth, etc.). Choose something a real
   chip designer would build for this rate, and justify it in a table.
3. **Bit-exact RTL (H1).** SystemVerilog, synthesisable by Yosys (no `initial`-based logic in RTL, no `real`).
   Verilator is the main simulator; iverilog as a cross-check on at least one short case.
   - Testbench replays MATLAB ADC codes. Because the AGC loop is closed through the analog VGA, the
     testbench must also compare the RTL `gainIdx` sequence with MATLAB's; equality makes the replayed codes
     valid.
   - Compare at module boundaries, not only final bits: AGC `gainIdx`, MF output, Searcher decisions/finger
     assignments, pilot `hHat`, MRC soft values, Viterbi input soft codes, decoded bits. Zero mismatches required.
   - Coverage (all at the default wide table): AWGN 9600 at ≥3 Eb/N0 incl. a low one with bit errors; 4800 and
     2400; QS [2,7] and [2,7.5] calls from several strata incl. the weakest and the strongest (the one with
     `vit.soft` clipping); the ±10 dB received-power step; multi-frame runs (≥ 20 frames) so state carried across
     frames is exercised; non-default hooks (shifted Searcher window, a non-traffic Walsh code on one finger,
     non-zero `frameOffsetChips` initialisation) compared against the MATLAB model with the same settings.
   - **Narrow widths**: ≥ 20 random width tables (random int/frac per node within sensible ranges, including
     tables that saturate and tables with small ADC/coef widths and short traceback), each run on one AWGN and
     one QS case: RTL vs MATLAB zero mismatches. This proves the parameterisation, not just the wide point.
   - Negative check: deliberately perturb one node by 1 LSB and show the comparator catches it.
   - One script runs the whole regression and writes a summary table.
4. **Cost function (H2).** Objective = sky130 area (Yosys `synth` → `dfflibmap` → `abc` → `stat -liberty`).
   - Per-module width sweeps of the H1 RTL (not hand-written operators only), fit an area model in terms of the
     width parameters (form suggested: adder bits, multiplier bit-products, register bits, plus constant; choose
     the form per module from data and report the fit residuals).
   - Storage: count memory bits from the H0 memory table as functions of widths; also synthesise them as flip-flop
     arrays where feasible to get a per-bit area, and report storage area separately from logic area.
   - Hold-out: ≥ 20 random width tables (different from the fitting set) synthesised as the full receiver;
     model prediction error < 5% on each (report max and mean). If not met, improve the model, do not relax.
   - Deliver the model as a function callable from MATLAB (and/or Python) taking a width table → area
     (total and per module), for the later search workers.
   - Report the wide-baseline area breakdown per module (which blocks dominate).

## Phases

### H0 — plan (write, commit, then continue without waiting)
`ai_docs/design/link-rtl.md` §H0: receiver node list mapped to RTL modules and width parameters; architecture
table (requirement 2); memory table; width-table format; test-vector plan; tool flow; run plan (hosts, processes).

### H1 — parameterised model + bit-exact RTL
Requirements 1 and 3. Report in §H1 with the regression summary.

### H2 — cost function
Requirement 4. Report in §H2. Then `worker_done` and **stop** for coordinator review.

## General rules

- No invented constraints: every choice not stated here is an assumption — list it with its reason.
- Compute: local ≤ 14 MATLAB processes; `ssh cherry@192.168.0.100` ≤ 18 MATLAB processes (20 cores, 31 GB,
  R2025b; `~/cdma` there is a plain copy, not git — `rsync -a --delete` code before each batch, rsync results
  back; check whether Yosys/Verilator exist there before using it for synthesis sweeps). Always
  `matlab -singleCompThread -batch`; check `free -g` first. Parallel Yosys runs: keep total load ≤ core count.
  Record which host produced each file.
- Raw data and generated vectors under `results/link-rtl/` (not committed; keep committed test vectors small).
  Documents only under `ai_docs/` (register new ones in `ai_docs/README.md`); do **not** edit `docs/`.
- English code comments and commit messages; compact code; commit after each coherent step. Never commit
  `AGENTS.md`, `docs/log.md` or root `results/`. Never push, merge or switch branches.
- `worker_done` at the end of H2 with results, assumptions and open questions.

## Rev 2 (2026-11-20): parallel split of H1 (user request)

H0 (`ai_docs/design/link-rtl.md` §H0, commit f3a0f34) is accepted as the architecture: 64× chip clock, 2 fingers,
module list and memory table as written. H1/H2 are now split across workers that share this worktree
(`/home/yuweijie/projects/cdma`, branch `link-rtl`):

| Worker | Owns (may edit) | Task |
| --- | --- | --- |
| A (agy) | `matlab/link_fx/`, `hardware/link/widths/`, `hardware/link/scripts/`, `hardware/link/rtl/fx_primitives.sv`, `hardware/link/rtl/link_width_pkg.svh` (generated), `hardware/link/cost/`, `ai_docs/design/link-rtl.md` | Requirement 1 (per-node width table, MATLAB side, generator), random width-table generator, then H2 cost function on the RTL modules as they land |
| B (codex) | `hardware/link/rtl/rx_pn_gen.sv`, `rx_agc.sv`, `rx_mf.sv`, `rx_delay_buf.sv`, `hardware/link/tb/frontend/` | front end |
| C (codex) | `hardware/link/rtl/rx_searcher.sv` (+ finger-manager decision), `hardware/link/tb/searcher/` | Searcher |
| D (codex) | `hardware/link/rtl/rx_fingers.sv`, `rx_pilot_ma.sv`, `rx_mrc_deint.sv`, `hardware/link/tb/rake/` | fingers, pilot MA, MRC, deinterleave, repetition combining |
| E (codex) | `hardware/link/rtl/rx_viterbi.sv`, `hardware/link/tb/viterbi/` | terminated Viterbi |
| later | `hardware/link/rtl/rx_top.sv`, `hardware/link/tb/top/` | integration + full requirement-3 regression (dispatched after B–E) |

Rules for B–E:
- Follow H0 §0.2 timing (one clock = 1/64 chip; sample strobe every 16 clocks, chip strobe every 64, symbol
  every 4096) and the node/parameter names of §0.1. Use `fx_primitives.sv` and `link_width_pkg.svh`; do not edit
  them — if they are wrong or missing something, report it to the coordinator (who forwards to A).
- Document your module ports, strobes/latency and any assumption in `ai_docs/design/link-rtl-<module>.md`
  (register in `ai_docs/README.md` with one line; that file is shared, edit only your line).
- Module-level bit-exact test: generate input/expected vectors from `matlab/link_fx` (call the existing functions
  or instrument a copy under your tb dir — do not edit `matlab/link_fx/`; if you need a probe added there, ask
  the coordinator) and compare in Verilator, zero mismatches, at the default wide table and — once A's per-node
  width table lands — at ≥ 5 random narrow tables. One script `hardware/link/tb/<dir>/run.sh`.
- Yosys must synthesise the module with the sky130 flow of §0.6 (report area at the wide table).
- Shared worktree: never `git add -A`/`git add .`, never `git stash`, `reset`, `checkout --`, or touch other
  workers' files. Commit only your own paths: `git add <your paths> && git commit -m ... -- <your paths>`;
  retry if `index.lock` exists. Never push, merge or switch branches.
- Finish with `worker_done`: pass/fail table, area, interface summary, assumptions, open questions.

## Rev 3 (2026-11-20): device-level cost function (user request) — worker A

Integration (rx_top, commit a525b85) passed: 13 wide + 50 random-width cases, zero mismatches; flattened wide
area 6.786 mm². The H2 per-module regression model (6d42d19) is kept as reference only. Problems: it lumps adders,
multipliers and flip-flops into one fitted polynomial per module, several coefficients are negative (not physical),
up to 13 features on 29 samples, and its wide prediction 6.495 mm² is 4.3% below the flattened rx_top 6.786 mm².
The user wants the cost split **by device type**. Replace it with a structural model:

1. **Device classes** (extend only if the RTL needs it, list why): adder/subtractor/accumulator adder (width W);
   general multiplier (Wa × Wb); squarer; constant multiplier (by a fixed coefficient — MF taps, pilot/rake scale
   constants; cost depends on width and the coefficient's non-zero digits — model and justify); comparator;
   quantiser (round + saturation from W_in/F_in to W_out/F_out); multiplexer; flip-flop register bit; storage
   (RAM) bit, keeping the FF-equivalent per-bit cost; fixed control logic (width-independent constant per module).
2. **Operator inventory**: for every module, a table node → device class → count → operand widths as functions of
   the width-table entries, derived from the RTL source. Cross-check it against Yosys pre-techmap cell statistics
   (`$add`, `$sub`, `$mul`, `$lt`/`$ge`, `$mux`, `$dff`/`$sdff*`, `$mem_v2`, with widths) on the wide table and at
   least 3 random tables: counts and widths must match, or explain each difference (e.g. Yosys constant folding).
3. **Unit costs**: calibrate each device class on standalone sky130 synthesis of that primitive over a width
   sweep (same Yosys flow), giving a unit-area function per class (e.g. adder a0 + a1·W, multiplier
   m0 + m1·Wa·Wb + …). Coefficients must be non-negative and physically interpretable.
4. **Total** = Σ count × unit cost + per-module control constant. Report the breakdown by device class and by
   node (area per bit of each node's W and F: this is what the searches will use).
5. **Validation**: flattened full `rx_top` synthesis (not module sums) on wide_f1 and the 25 hold-out tables:
   error < 5% on every table; also per-module errors. If the purely structural model misses (cross-boundary
   optimisation), at most one multiplicative correction per device class fitted on the training tables is
   allowed; report it and its effect on hold-out. Compare against the old regression model on the same tables.
6. Deliver as Python + MATLAB functions (width table → total, per module, per device class, per node), keeping
   `link_area_model.*` working (new function names fine). Report in `ai_docs/design/link-rtl.md` §H2b.
Rules as before (own paths only; Yosys parallel load ≤ core count; record host). `worker_done` when finished.
