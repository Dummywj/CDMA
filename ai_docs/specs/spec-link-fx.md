# Spec: fixed-point model of the stage-9 streaming link (F0–F1; F2 cancelled)

Author: Claude (coordinator/reviewer). Branch: `link-fx` (already checked out; created from main a9c75c0).
Date: 2026-11-20.

## Background (decided — do not reopen)

- Float reference = stage 9 streaming link, `matlab/link/` on main a9c75c0 (report `ai_docs/design/link-power.md`,
  human summary `docs/results/09-link-power.md`). Defaults: IS-98 amplitudes (+8.6 / −0.4 / 0 dB), quasi-static
  two-path Rayleigh with the stratified estimator (`qs_strat_sample` / `qs_strat_stats`), 8 tail bits +
  terminated Viterbi (184/88/40 payload), rate adaptation 9600/4800/2400 by code-symbol repetition, symmetric MA
  pilot filter L=127, continuous AGC, periodic Searcher (Nc 1024, M 24), unnormalised MRC.
- Fixed-point scope and acceptance: `docs/decisions/03-fixed-point-scope.md` — MATLAB fixed model + later RTL only,
  no specific FPGA; loss measured **against the float link** at BER = 1e-3, paired seeds; **total loss < 0.4 dB**;
  hardware-friendly Searcher (no sqrt/division, shift comparisons); own fixed Viterbi (not `vitdec`).
- Legacy fixed model `matlab/fixed/` (old batch link, s(38,22) everywhere: signal s(38,22), coef s(25,23),
  acc/energy s(50,22), soft s(38,22); fx library `fx_*.m`, fixed Viterbi `vit_decode.m`, `verify_vit.m`) is the
  starting point to reuse. It must stay bit-exact: `verify_fixed_integration(3)` and `verify_fx_lib` must still
  pass at the end of every phase. Prefer new code in a new directory `matlab/link_fx/` that calls the fx library;
  if you must change an `fx_*` function, keep it backward compatible and prove it with those two checks.
- The earlier "R2 hardware model" was deleted by the user; do not restore it. Its findings may be consulted
  (`docs/fix/07-quant-opt.md` §一 lists real hardware problems: AGC must be an analog VGA before the ADC, no
  whole-batch buffers, Tx FIR should not multiply by a rounded 1/√2, etc.) but nothing there is a requirement
  unless restated here.

## Requirements for the fixed model

1. **Digital boundary**: analog part (channel, noise, VGA gain applied before the ADC) stays float; the ADC is a
   quantiser with a configurable format. Everything digital after the ADC (matched FIR, Searcher, finger
   despreading, pilot filter, MRC, deinterleave/de-repetition, Viterbi, AGC power detector and loop decision)
   is fixed-point. The Tx digital part (spreading, Walsh sum, Tx FIR) is also fixed-point with its own switch,
   as in the legacy `fixed_config` stage switches. Each stage has an independent float/fixed switch.
2. **Streaming / causal**: the arithmetic must be what a streaming circuit would compute (no whole-call or
   whole-frame buffers other than those the algorithm inherently needs: interleaver frame, pilot-filter
   symmetric delay line of 63 symbols, Viterbi frame). Processing in MATLAB in frame blocks is fine if the result
   equals the sample-by-sample circuit.
3. **Hardware-unfriendly float operations**: list every operation in the float link that has no direct hardware
   form (e.g. division by L=127 in the MA filter, IIR β = 0.15, Searcher thresholds 1.6 / 1.35 / 1.25 / 1.05,
   dB-domain AGC step, any sqrt/abs/division/log). For each, give the hardware form (shift, constant multiply,
   comparison of cross-multiplied terms, LUT, …). If the hardware form changes the algorithm's numbers (e.g. β
   0.15 → 1/8), first apply it **in float**, rerun the float reference on the affected curves, report the
   difference vs a9c75c0 with paired CI, and use that as the new float reference (decision 03 rule). Do not
   change algorithm behaviour silently.
4. **Fixed Viterbi**: extend/reuse `vit_decode.m` to support zero-state terminated decoding, frame length
   192/96/48 (not hard-coded 384 symbols), the repetition soft-combining before it, and a configurable traceback
   depth. The float reference uses full-frame traceback (192/96/48); stage 9 found `tblen=40` cost ~1.6× BER at
   AWGN 3 dB. Choose the fixed traceback depth by measurement and justify it (memory/latency vs loss).
5. **Hooks for a later power-on / sync-channel flow** (user requirement — implement as structure now, no new
   functionality):
   a. time reference as explicit state (a system-time / PN-phase counter plus frame-boundary offset) instead of
      `chipStartRx = (rxFrameIdx-1)*nChips` derived from the frame index; the current known-timing behaviour is
      obtained by initialising that state;
   b. Searcher window (start, length) as parameters, not hard-coded 0–12 chips;
   c. finger Walsh despreading configurable (list of Walsh codes per finger, so a W32 sync branch can be added);
   d. Viterbi frame length a parameter (sync frames could time-share the decoder).
   These must not change any result (bit-exact with the hook-free version).
6. **Bit-true reference for RTL**: every fixed stage must be reproducible from integers (no hidden double
   arithmetic; the legacy `fx_strict` / `verify_fx_integer` style check). Rounding and saturation modes per node
   must be explicit and listed.

## Phases

### F0 — plan (short, then continue without waiting)

Write `ai_docs/design/link-fx.md` §F0: node list (every quantisation point, with its float range source), the
hardware-unfriendly-operation table of requirement 3 with proposed forms, reuse plan for the legacy fx library,
and the run plan (hosts, processes, runtime estimate). Commit, then continue to F1 directly.

### F1 — wide fixed baseline (s(38,22)-class formats) — stop and report after F1

- Implement the fixed model with the legacy wide formats (signal s(38,22), coef s(25,23), acc/energy s(50,22),
  soft s(38,22); ADC wide too) plus any float-reference changes from requirement 3.
- Checks:
  - noiseless: zero errors, all three rates, AWGN and quasi-static;
  - hooks of requirement 5 bit-exact;
  - per-stage float↔fixed probe differences (should be at the 2^-22 level);
  - integer-reproducibility check (requirement 6);
  - wide-fixed vs float BER, paired, on AWGN 9600 (0:0.25:3.5 dB) and quasi-static [2,7] 1:0.36
    (stratified estimator, points around BER 1e-2 and 1e-3) — expected loss ≈ 0 within CI;
  - one point each for 4800 and 2400;
  - Viterbi traceback-depth sweep (fixed decoder) on AWGN 9600 at 2.5 dB and QS [2,7] at 15 dB;
  - range statistics of every node (max |x|, percentiles) on AWGN and quasi-static, including the ±10 dB
    received-power step scenario from stage 9 P2, to feed F2.
- Report in `ai_docs/design/link-fx.md` §F1, `worker_done`. Wait for coordinator review.

### F2 — quantisation: CANCELLED (user decision 2026-11-20)

The user decided to stop at the F1 wide fixed baseline. Do not do bit-width compression and do not propose a
quantisation method. Range statistics in F1 are still wanted (they document the wide model), but keep them
compact.

## General rules

- No invented constraints: every choice not stated here is an assumption — list it with its reason.
- Compute: local ≤ 14 MATLAB processes; `ssh cherry@192.168.0.100` ≤ 18 MATLAB processes (20 cores, 31 GB,
  R2025b; `~/cdma` there is a plain copy, not git — `rsync -a --delete` the code over before each batch and rsync
  results back). Always `matlab -singleCompThread -batch`; check `free -g` first. Use both hosts for sweeps and
  record which host produced each file.
- Raw data under `results/link-fx/` (not committed). Documents only under `ai_docs/` (register new ones in
  `ai_docs/README.md`); do **not** edit `docs/`.
- English code comments and commit messages; compact code; commit after each coherent step. Never commit
  `AGENTS.md`, `docs/log.md` or root `results/`. Never push, merge or switch branches.
- `worker_done` at the end of F1 (and later F2) with a summary of results, assumptions and open questions.
