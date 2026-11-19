# Spec: realistic streaming float link (L0–L2)

Author: Claude (coordinator/reviewer). Branch: `link-realism`. Date: 2026-11-19.

## Background and decisions (made by the user — do not reopen)

The project wants the floating-point link to look like a real IS-95-style forward-link receiver before any
further fixed-point or RTL work. Decisions already made:

1. **Delete R2** (hardware fixed-point streaming model). Fixed-point stays at the original baseline
   `s(38,22)` defined in `matlab/fixed/fixed_config.m` (line `formats={fx_fmt(38,22),...}`); do not touch it.
2. **Channels**:
   - single-path AWGN (static, h=1) — needed for theory comparison and the later fixed-point loss acceptance;
   - two-path **time-varying Rayleigh** + AWGN, independent paths, Jakes/Clarke Doppler spectrum,
     several mobile speeds. Second-path delay in two geometries: integer chip and half chip
     (the old C/D geometries: paths at 2 and 7 chips, or 2 and 7.5 chips).
   - The old static two-path C/D channels are **dropped** as test cases.
3. **No carrier frequency offset, no net Doppler shift, no clock drift.** Only fading (Doppler spread). No DLL.
4. **Transmitter is continuous**: pilot (Walsh 0), sync (Walsh 32) and traffic are summed in every chip,
   at all times. **No pilot-only window** anywhere.
5. **Receiver tracks continuously**: AGC never freezes; pilot channel estimate is a filtered (sliding/IIR)
   estimate per finger; MRC uses instantaneous `ĥ*` with **no per-symbol 1/Σ|ĥ|² normalisation**
   (a slow or constant common scale is allowed); Searcher re-searches periodically in the background
   on the composite received signal and fingers are (re)assigned from averaged energies.

Background reading (Chinese, human-facing): `docs/tutorial/Rayleigh.md` (sections 3–5), `docs/tutorial/agc.md`.
Current float streaming code: `matlab/syncrake/{run_syncrake_streaming,streaming_batch,streaming_agc,
init_syncrake,syncrake_hwsearch,syncrake_hwdecision,syncrake_step}.m`; its report: `ai_docs/design/r1-streaming-float.md`.

## General rules

- Do not invent constraints. Anything you choose that the user did not decide (path power profile,
  speeds, filter lengths, search period, run length, ...) must be listed as an **assumption** in your report
  with the reason. Prefer making it a cfg parameter.
- Commit after each step (L0, then each coherent piece of L1), with descriptive English commit messages. Never commit `AGENTS.md`, `docs/log.md`, or root `results/`.
  Never push, never merge, never switch branches.
- Documents you write go to `ai_docs/` (register them in `ai_docs/README.md`). Do **not** edit `docs/`.
- MATLAB: `matlab -singleCompThread -batch ...`; at most 14 MATLAB processes at once in total; check free RAM.
- Code comments in English. Keep code compact; no speculative abstraction.
- Results/CSV/MAT go under root `results/link-realism/` (not in git); copy the final concise tables into the
  ai_docs report.

## L0 — delete R2

Remove the R2 hardware fixed-point streaming work (commits dd1ca12, 40c8ecf, f8e46f7), e.g.
`fixed_streaming_batch.m, fixed_hw_config.m, fixed_hw_fir.m, fixed_hw_rake.m, fixed_hw_reciprocal.m,
fixed_streaming_agc.m, collect_fixed_streaming_*.m, export_fixed_streaming_golden.m,
run_fixed_streaming_acceptance.m, merge_fixed_streaming_acceptance.m, verify_fixed_streaming_integer.m,
run_r2_review_*.m, summarize_r2_review*.m, matlab/fixed/review/`, the hw parts of `fixed_search.m`,
the `fixedHw` branch in `streaming_batch.m`, `ai_docs/design/r2-fixed-hw.md`, `ai_docs/archive/r2-fixed-hw/`
and their `ai_docs/README.md` rows. Use `git show --stat` on those commits plus `grep` to find every
reference; only delete what R2 introduced (check `git log` per file). Verify the pre-R2 fixed-point
path still runs (e.g. `verify_fixed_integration`, `verify_fx_lib`, or whatever the existing quick verifiers
are) and report which you ran. Commit: "Remove R2 hardware fixed-point streaming model".

## L1 — realistic continuous float link (implementation + smoke)

New code may live in a new directory `matlab/link/` (reuse `syncrake_step`, PN, Walsh, coder, interleaver,
shaping taps from `init_syncrake`). The old `run_syncrake_streaming` may stay as legacy; do not break it.

Required behaviour:

- **Truly streaming**: one long continuous call per run, processed in blocks (e.g. 20 ms frames or 80 ms
  batches) with *all* state carried across blocks: Tx FIR tail, fading process phase/state, delay line,
  AGC gain, matched filter tail, pilot filter state, Searcher accumulators, finger assignment,
  deinterleaver/Viterbi frame alignment. Traffic frames are continuous; no prefix per block.
- **Startup**: receiver starts with no knowledge; initial acquisition from the composite signal, then demod.
  BER counts only frames after a documented startup interval.
- **Channel**: two independent complex Gaussian paths with Jakes spectrum at fD = v/λ, λ = 0.375 m
  (e.g. sum-of-sinusoids with random phases/angles, or filtered Gaussian; document which). Average path
  powers normalised to sum to 1 (state the profile; the old amplitude ratio 1:0.6 → power 1:0.36 is a
  natural default; consider also equal power). Delay geometries: [2, 7] chips and [2, 7.5] chips at the
  4× oversampled shaping rate. Single-path AWGN mode: h=1, one path. Eb/N0 = average total received
  traffic energy per payload bit over N0.
- **AGC**: same block power detector / VGA step idea as now but running continuously (no hold).
- **Searcher**: periodic background search over the delay window on the composite signal using pilot
  correlation (coherent segments, noncoherent accumulation across segments that span several Tc);
  maintain averaged energy per delay; finger manager assigns 2 fingers to the strongest qualifying
  delays with a lock/unlock rule and hysteresis; reassignment takes effect at a symbol boundary.
- **Channel estimate**: per finger, pilot despread every 64 chips, then filter (moving average and/or
  one-pole IIR; length/α parameters). Causal, or symmetric with a fixed traffic buffering latency —
  your choice, document it.
- **MRC**: `soft = Re(Σ ĥk*·zk)` per traffic symbol, no per-symbol normalisation; deinterleave + Viterbi per
  20 ms frame.
- **Genie reference receiver** on the *same* realisation: true path delays and true h(t) (perfect CSI),
  so estimation/tracking loss can be measured. Also keep a switch to reproduce "frozen h / normalised MRC"
  as an ablation.

Smoke evidence before L2 (stop after this and report, `worker_done`):

1. Fading generator check: measured autocorrelation vs J0(2π fD Δt), envelope CDF vs Rayleigh, average
   path powers, for at least one speed.
2. AWGN single-path: BER at 3–4 Eb/N0 points vs the existing single-path baseline
   (`ai_docs/design/baseline-results.md`) — should be close; quantify.
3. Rayleigh 2-path, one speed (e.g. 30 km/h), a few Eb/N0 points: tracking receiver vs genie receiver vs
   frozen-h ablation; finger assignment trace showing re-search works (e.g. correct delays fraction over
   time, reassignment count).
4. Runtime per simulated second, to size L2.
5. A short design note `ai_docs/design/link-realism.md`: architecture, state carried, parameters,
   assumptions list, smoke tables.

## L2 — sweeps and robustness (approved by coordinator after L1 review)

L1 review notes: genie BER was cross-checked by an independent symbol-level simulation (ideal CSI,
same code/interleaver, 30 km/h, 2000 frames: 6.6e-2 / 2.0e-2 / 4.6e-3 at 4/6/8 dB) — consistent.
Tracking is ~1 dB behind genie in Rayleigh and ~0.35 dB behind in AWGN at 1–2 dB, which L2 must
explain and reduce by parameter choice. The frozen-h ablation only proves phase rotation; it does not
test the no-normalisation rule, so add the ablation in L2.3.

General: Rayleigh runs must be long enough in *coherence times*: per point simulate at least
max(60 s, 1000·Tc) of continuous time (3 km/h → ≥190 s). Report BER with 95% CIs from a block bootstrap
whose block is ≥ 1 s (fades are correlated, do not bootstrap per frame). Also report FER (20 ms frames).
Use paired genie on the same realisation for every Rayleigh point. Parallelise over points with
≤14 MATLAB processes (`-singleCompThread`), check RAM first. Commit code per step; raw data under
`results/link-realism/L2/`, plots as PNG there too (not in docs/).

### L2.1 Pilot filter and search-period tuning

- Speeds 3, 30, 100 km/h, geometry [2,7], power 1:0.36, one Eb/N0 per speed where genie BER ≈ 1e-2.
- Sweep `ma_sym` L ∈ {15, 31, 61, 127, 255} symbols and `iir` α ∈ {1/8, 1/16, 1/32, 1/64, 1/128}.
  Report tracking−genie loss (in dB, converted via the local genie curve slope, or as BER ratio).
- Sweep `searchPeriodFrames` ∈ {1, 2, 5} (keep the averaging memory in seconds roughly constant) at 3 and
  100 km/h; report finger accuracy, reassignment count, BER.
- Recommend **one** default parameter set for all speeds (a fixed-parameter receiver, like real hardware)
  and also report the per-speed best, so the cost of a single setting is visible. No adaptive estimator
  unless you can show it is trivial; if you think it is needed, say so in the report instead.

### L2.2 BER/FER curves with the chosen defaults

- Single-path AWGN: Eb/N0 0:0.25:4 dB, ≥ 3000 frames per point; compare tracking vs genie vs
  `ai_docs/design/baseline-results.md`; report the BER = 1e-3 crossing for each and the tracking loss.
  If the default pilot filter is clearly sub-optimal in AWGN, report the AWGN-best L separately.
- Two-path Rayleigh + AWGN: speeds 3, 30, 100 km/h × geometries [2,7] and [2,7.5], power 1:0.36,
  Eb/N0 grid wide enough to reach BER ≤ 1e-3 for genie (2 dB steps, extend as needed).
  Report tracking and genie BER/FER, BER = 1e-3 (or 1e-2 if 1e-3 is unreachable) crossings, and
  tracking loss. One extra run at 30 km/h with equal path power [0.5,0.5] for [2,7].

### L2.3 Ablations (30 km/h, [2,7], 2–3 Eb/N0 points)

- Tracking ĥ **with** per-symbol 1/Σ|ĥ|² normalisation vs without (everything else identical).
- Frozen-h (existing) — keep, just tabulate.
- Searcher disabled after initial acquisition (fingers frozen at startup) vs periodic re-search, at 3 km/h
  where a path can be in a long deep fade during acquisition (use several seeds so some start in a fade).

### L2.4 AGC under large-scale power change

- AWGN and 30 km/h Rayleigh at a mid Eb/N0, add a deterministic received-power step of +10 dB then −10 dB
  (signal and noise scaled together, i.e. path-loss change, Eb/N0 unchanged) and a slow log-normal
  shadowing trace (state σ and correlation time as assumptions). Report AGC recovery time and BER/FER with
  continuous AGC vs AGC frozen after startup. Use the existing identity `adcHook` (float); optionally also a
  simple 5-bit ADC hook for the frozen-vs-continuous comparison if cheap.

### Deliverables

Update `ai_docs/design/link-realism.md` with an L2 section: concise tables of all of the above, chosen
defaults with justification, the assumption list (updated), and paths to plots/data. `worker_done` with
the key tables and the recommended defaults.
