# Spec: quantisation-noise / loss function of the receiver width table (N0–N2)

Author: Claude (coordinator/reviewer). Branch: `link-rtl` (shared worktree `/home/yuweijie/projects/cdma`).
Date: 2026-11-20. Read first: `docs/decisions/03-fixed-point-scope.md`, `docs/decisions/07-rtl-quant-scope.md`,
`ai_docs/design/link-fx.md` (wide fixed model, node table §0.2, range statistics §1), `ai_docs/design/link-rtl.md`
§H0/§H1 (per-node width table `hardware/link/widths/*.json`, loader in `link_fx_config`), `ai_docs/specs/spec-link-rtl.md`.

## Goal

A function `loss = link_noise_model(widthTable)` that predicts, for any receiver width table, the Eb/N0 loss at
BER = 1e-3 relative to the float link for the three acceptance scenarios — **AWGN 9600, quasi-static [2,7] and
[2,7.5]** (1 : 0.36, stratified estimator) — plus per-node contributions and a feasibility flag for saturation.
Later, three isolated search workers (enumeration / bisection / greedy) will minimise the sky130 area model
subject to this function (total loss < 0.4 dB in each scenario); the chosen tables are then verified by BER.
The user (and their advisor) want the model **theory-based** (uniform quantisation: Δ²/12, 6.02 dB per bit)
**and verified by measurement**.

## Background (decided — do not reopen)

- Bit-true model: `matlab/link_fx/` with a width table via `link_fx_config(struct('widthTable', path))`. Default
  `wide_f1.json` ≈ float (stage 10: ≤ 0.005 dB at both crossings), so measured losses may be taken against the
  wide-fixed run with paired seeds; state this.
- Float crossings (stage 9, tail bits on): AWGN 9600 2.512 dB, QS [2,7] 15.167 dB, QS [2,7.5] 15.184 dB.
- All nodes use round (floor(x+0.5)) + saturation; Viterbi soft input `clip(round(L/2 − soft·2^shift), 0, L)`.
- Search variables: integer and fraction bits of every receiver node, ADC width, AGC target power, MF coefficient
  width, Viterbi q/shift/branch/metric widths and traceback depth. Rounding/saturation modes are not variables.
- Unnormalised MRC: the decision variable scales with |h|², so in QS the signal level at each node varies by
  stratum (and with rate repetition). The model must account for this (both for noise-to-signal ratio and for
  saturation), not just use AWGN levels.

## Requirements

1. **Theory part (fraction bits of linear-path nodes).** For each node: quantisation noise power Δ²/12 with
   Δ = 2^−F (state where the white/uniform assumption needs a busy signal and check it holds: LSB ≪ signal/noise
   std at that node); propagation gain from the node to the Viterbi input soft value, derived from the structure
   (accumulation lengths, shifts, constant multiplies, MRC weights, repetition combining, rate R), written as a
   formula per node, checked numerically by injecting noise in float. Loss model at the decision point, e.g.
   ΔdB = 10·log10(1 + Σ σ²_q,eff / σ²_n) at the operating point; for QS derive how per-stratum losses combine
   into the loss of the stratified average BER at its 1e-3 crossing (state the derivation and assumptions).
2. **Integer bits (saturation).** From range statistics (link-fx F1 data; extend if needed with QS strongest
   strata, all three rates, and the ±10 dB step), give the saturation probability per node as a function of its
   integer bits, and a rule turning it into a constraint or a loss term. The threshold must be justified by
   measurement (requirement 4), not invented.
3. **Non-white / non-linear variables** — theory where it exists, plus measured tables:
   - ADC width with AGC target power (few-LSB regime, clipping vs granular noise);
   - MF coefficient width (deterministic coefficient error: compute the matched-filter mismatch loss
     analytically, then confirm by measurement);
   - Viterbi q / shift (soft-decision quantisation; compare with known results for K=9 r=1/2), branch/metric
     widths (saturation/normalisation), traceback depth (stage 10 measured: depth 96 ≤ 0.5% BER loss, 40 ≈ 1.6×);
   - Searcher energy/threshold nodes and AGC detector nodes: their errors act through decisions (finger
     assignment, gain steps). Measure the effect; if negligible above some width, give that width as a bound.
4. **Measurement (required by the user).**
   - Single-node sensitivity: for each node (grouping nodes is allowed only if they are always in the same
     path with the same gain — list the groups), narrow its fraction bits to values the theory predicts give
     ~0.05, ~0.15 and ~0.4 dB loss, all other nodes wide; measure the loss with paired seeds on AWGN 9600 near
     the crossing and on QS [2,7] (stratified). Convert BER differences to dB with the local slope of the
     reference curve or by measuring two Eb/N0 points; give CIs. Compare predicted vs measured; the model passes
     if |pred − meas| ≤ max(0.05 dB, 25% of meas) for the points with loss ≥ 0.05 dB, or explain and fix it.
   - Integer bits: for the main nodes, measure the loss as integer bits are cut until it appears, to calibrate
     requirement 2's threshold.
   - Additivity: ≥ 8 multi-node tables (random, but with predicted total loss in 0.1–0.5 dB) on all three
     scenarios: predicted vs measured total loss.
   - The QS [2,7.5] scenario must be included at least in the additivity check.
5. **Deliverable**: MATLAB and Python implementations of `link_noise_model` (identical outputs), taking the same
   JSON width table as `link_area_model`; outputs per scenario: total loss, per-node contributions, saturation
   flags/margins. Runtime ≤ 10 ms per call (searches will call it many times). Report in
   `ai_docs/design/link-noise.md` (register in `ai_docs/README.md`): formulas, gain table, measured-vs-predicted
   tables and plots (`results/link-noise/` PNGs referenced by path), assumptions, limits.

## Phases

- **N0 plan** (commit, continue without waiting): node list with gain formulas, grouping, measurement plan with
  frame/call counts per point, runtime estimate and host split.
- **N1 theory model + noise-injection check of the gains.**
- **N2 measurements, model fixes, deliverable.** Then `worker_done` and stop.

## General rules

- No invented constraints: every choice not stated here is an assumption — list it with its reason.
- Code under `matlab/link_noise/` and `hardware/link/noise/`. Do **not** edit `matlab/link_fx/` or
  `hardware/link/` other than `hardware/link/noise/` (other workers own them). If you need a probe or loader change
  there, send an `ask` to the coordinator. You may create extra width tables under `hardware/link/noise/tables/`.
- Compute: worker A is running Yosys locally — use at most 8 local MATLAB processes; `ssh cherry@192.168.0.100`
  ≤ 18 MATLAB processes (20 cores, 31 GB, R2025b; `~/cdma` there is a plain copy, not git — `rsync -a --delete`
  code before each batch and rsync results back). Always `matlab -singleCompThread -batch`; check `free -g`
  first. The bit-true link runs ~0.43 s/frame; budget the measurement plan accordingly and record hosts.
- Raw data under `results/link-noise/` (not committed). Documents only under `ai_docs/`; do **not** edit `docs/`.
- Shared worktree: commit only your own paths (`git commit -- <paths>`); never `git add -A`, stash, reset,
  checkout; never push, merge or switch branches. English code comments and commit messages.

## Rev 2 (2026-11-21): N3 — tighten the measurement where the search will operate (coordinator review of N2)

N2 (bf43143, report `ai_docs/design/link-noise.md` §N2) is accepted as the model structure: gain table, Δ²/12 +
propagation, QS stratified composition, small-tap truncation, pilot dead zone, Bussgang Viterbi input, the
`floor(x+0.5)` DC-bias terms, decision-block bounds, saturation model, Python/MATLAB parity (keep all of these).
It is **not yet accepted as verified**, for these reasons (from `results/link-noise/n2_summary.csv`):

1. **AWGN statistics too weak.** n2a used 600 frames/point (spec said 1,200); CIs are ±0.15–0.2 dB, several
   measured losses are negative down to −0.23 dB. With such CIs the 0.05 dB criterion cannot be tested.
   "Within 95% CI ± 0.05 dB" is not the spec's pass criterion; report the spec criterion
   |pred − meas| ≤ max(0.05 dB, 25% of meas) as the headline, with the CI alongside.
2. **Additivity tested off the operating region.** Spec asked for predicted totals 0.1–0.5 dB; only add_02/03/04/09
   are in range, and on AWGN all four are **under-predicted** (0.129/0.322, 0.354/0.500, 0.267/0.397,
   0.336/0.529). Under-prediction is the dangerous direction: the searches would accept tables that miss 0.4 dB.
3. **Viterbi.** q3/q4/q5 at the same `shift` give identical measured loss (the loss is set by `shift`, i.e. soft
   scaling), q4 sh7 is under-predicted (0.223 vs 0.315). `metricWidth` 6 is predicted infeasible (5.2 dB) but
   measured lossless; `vit.metricWidth` is the most expensive node (~21,000 µm²/bit), so its bound must come from
   measurement down to the failure point plus the theory of metric-spread bounds for K=9 with the RTL's
   normalisation, not from a guessed `q+3`.
4. `pilot.sym` QS F2: predicted 3.82 vs measured 1.29 dB (and AWGN F1/F2 inconsistent). Either fix or state the
   region where the model is only an upper bound and make sure the search sees it as such.

### N3 tasks

1. **Statistics.** For every point whose predicted or measured loss is in 0.03–0.6 dB, rerun with enough paired
   frames (AWGN) / calls (QS) that the 95% CI half-width is ≤ 0.05 dB (estimate the count from the N2 variance
   first; state it). Measuring at two Eb/N0 points around the crossing instead of slope conversion is allowed if
   it is cheaper for the same CI — explain the choice. Use both hosts (local ≤ 14 MATLAB, cherry ≤ 18, both
   `-singleCompThread`, check `free -g`; cherry: `rsync -a --delete` code first).
2. **Additivity in the operating region.** ≥ 12 new tables with predicted total loss 0.15–0.5 dB in each
   scenario, built the way a search will build them: many nodes narrowed at once, each contributing a little,
   including ADC/coef/Viterbi/depth variables, at least 4 with a DC-bias configuration and at least 4 without.
   All three scenarios, CI half-width ≤ 0.05 dB. Report signed error (pred − meas): mean, max under-prediction.
3. **Model fix / calibration.** If a systematic signed error remains (e.g. AWGN under-prediction), find the
   physical cause first (e.g. correlation between nodes, non-white noise at coarse LSB, Viterbi soft scaling);
   only if none is found, add one documented calibration term fitted on the N3 data and checked on held-out
   tables. Final acceptance: on the operating-region tables, |pred − meas| ≤ max(0.05 dB, 25% of meas) on
   ≥ 90% of points and **no under-prediction larger than 0.08 dB**. Do not loosen this; if not met, report why.
4. **Viterbi.** Model the loss as a function of `shift` and `q` (soft scaling + clipping) and verify it on a grid
   q ∈ {3,4,5}, shift around the knee, with tight CIs on AWGN and QS [2,7]. Measure `metricWidth` downward
   (e.g. 4–7 for q = 3,4,5) until loss appears, and give the bound with its theory. Same for `branch` width if it
   is a separate variable. Traceback depth: a small table (e.g. 32/48/64/96) with tight CIs.
5. **`pilot.sym`** as in point 4 above.
6. Update the deliverable (Python + MATLAB, parity, ≤ 10 ms) and the report: new §N3 with the tables above, plus
   an updated "operating region" statement (which variables/ranges the model is verified in). Keep N2 text but
   mark the superseded numbers.

Rules as before (own paths `matlab/link_noise/`, `hardware/link/noise/`, `ai_docs/design/link-noise.md`, your line in
`ai_docs/README.md`; no edits to `matlab/link_fx/` or other `hardware/link/` dirs — `ask` the coordinator; raw
data under `results/link-noise/`; never commit `AGENTS.md`, `docs/log.md`, `results/`; path-scoped commits; no
push/merge/branch switching; no invented constraints, list assumptions). `worker_done` when N3 is finished.

### N3 addendum (2026-11-21, user concern: coupling between modules)

7. **Pairwise interaction test.** The model adds noise variances linearly at the Viterbi input (one log at the
   end) and has explicit pair terms only for the DC bias. Test coupling directly: pick ≥ 10 node pairs, each
   node narrowed to a ~0.1–0.2 dB point, covering (a) adjacent nodes on the same path (e.g. finger.input →
   finger.despread, rake.acc → rake.shift), (b) pilot × traffic (pilot.hHat × rake.sym / rake.soft:
   multiplicative weight error × data noise), (c) front end × back end (ADC width / AGC target × mf.out or
   rake.soft; vit.shift × rake.soft), (d) a decision block near its bound × a datapath node (Searcher energy ×
   mf.out; AGC detector × adc). For each pair measure L(A), L(B), L(A+B) with tight CIs (reuse task-1 points where
   possible) and report the interaction I = L(A+B) − model(A,B) and I_add = L(A+B) − combine(L(A),L(B)). Any
   |I| > 0.05 dB: explain the mechanism and add it to the model (then re-check task 3).
