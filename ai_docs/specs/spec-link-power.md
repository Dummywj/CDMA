# Spec: realistic channel power ratios + quasi-static Rayleigh (P1–P3)

Author: Claude (coordinator/reviewer). Branch: `link-power` (already checked out). Date: 2026-11-20 (rev 2).

## Background and decisions (made by the user — do not reopen)

Stage 8 (`matlab/link/`, report `ai_docs/design/link-realism.md`, spec `ai_docs/specs/spec-link-realism.md`)
built the streaming float link with time-varying (Jakes) two-path Rayleigh at 3/30/100 km/h. Two user decisions
change it:

1. **Channel power ratios** (`docs/decisions/04-channel-power.md`). Replace pilot:sync:traffic amplitudes
   0.5 : 0.25 : 1 with IS-98 relative ratios (Ec/Ior pilot −7 dB, sync −16 dB, traffic −15.6 dB):
   pilot amplitude `10^(8.6/20)` = 2.6915, sync `10^(-0.4/20)` = 0.95499, traffic 1. Single user: **no paging,
   no OCNS**. Eb/N0 definition unchanged (traffic energy per payload bit; existing
   `noiseVar = (trafficAmp·txScale)²·128/10^(EbNo/10)` form stays). Amplitudes become `link_config` cfg
   parameters. Do not touch `matlab/syncrake/init_syncrake.m` defaults or anything under `matlab/fixed/`
   (legacy s(38,22) baseline must stay bit-exact).
2. **No user mobility → quasi-static Rayleigh** (`docs/decisions/05-quasi-static-channel.md`).
   - Each call draws independent complex Gaussian h1, h2 (mean powers 1 : 0.36, normalised to sum 1),
     **constant for the whole call**. BER/FER are averaged over many calls.
   - No speeds, no Doppler spread, no Doppler shift. The 3/30/100 km/h scenarios are dropped as test cases
     (keep the time-varying generator code only as an existing option; do not delete it, do not extend it).
   - Delay geometries unchanged: [2,7] and [2,7.5] chips. Single-path AWGN unchanged.
   - Receiver structure unchanged: continuous AGC, periodic Searcher re-search, continuous pilot filtering,
     MRC without per-symbol normalisation, deinterleave + Viterbi per 20 ms frame. Each call starts with the
     receiver knowing nothing (acquisition from scratch); BER counts only after the documented startup interval.

## General rules

No invented constraints (list every choice as an assumption with reason). Commit after each coherent step with
English messages; never commit `AGENTS.md`, `docs/log.md`, root `results/`; never push/merge/switch branches.
Documents go to `ai_docs/` only (register in `ai_docs/README.md`); do **not** edit `docs/`.
`matlab -singleCompThread -batch`, ≤14 MATLAB processes in total, check free RAM. English code comments,
compact code. Raw data under `results/link-power/`.

## P1 — power ratios + quasi-static channel mode (stop and report after P1)

- Power ratios as above; check genie BER in AWGN is unchanged within CI (2–3 points);
  rerun `verify_link`; confirm `addpath matlab/fixed; verify_fixed_integration(3)` still passes.
- Add the quasi-static two-path mode (per-call h draw, constant within the call), with genie = true delays +
  true h (× AGC gain) on the same call as before.
- **Statistics design** (this is the main design work of P1): average BER at 1e-3 is dominated by rare
  deep-fade calls (rough estimate: needs ~18–20 dB Eb/N0 and outage-level events with probability ~1e-3).
  Choose call length (startup + measured frames) and a sampling method that gives a usable CI at BER 1e-3
  within a reasonable runtime — plain Monte Carlo over calls, or stratified/importance sampling over
  (|h1|², |h2|²) with correct weights, or a conditional approach (simulate the receiver on a grid of channel
  realisations, then integrate over the Rayleigh distribution). Whatever you choose must still run the full
  streaming receiver (Searcher/AGC/pilot filter) per call — do not replace the receiver by an analytic curve.
  Validate the method on genie against a plain Monte Carlo at a moderate BER (~1e-2). Report the estimator,
  its weights, and how CIs are computed (calls are independent, so per-call bootstrap is fine).
- Pilot filter: channel is static, so longer is better; sweep ma_sym L ∈ {127, 255, 383, 767} (and anything
  else you justify) in AWGN and quasi-static Rayleigh; report tracking−genie loss and startup/latency/buffer
  cost of each L; recommend one default.
- Report (ai_docs/design/link-power.md): tables, chosen method, recommended L, runtime per call, assumptions.
  `worker_done`.

## P2 — curves (after coordinator approval)

- AWGN: Eb/N0 0:0.25:4 dB, tracking vs genie vs baseline (`ai_docs/design/baseline-results.md`), BER=1e-3 crossing.
- Quasi-static two-path Rayleigh, [2,7] and [2,7.5], power 1:0.36, plus one equal-power [0.5,0.5] run for [2,7]:
  tracking and genie BER/FER, 1 dB steps around BER=1e-3, crossings, tracking−genie loss with paired CI.
- Ablations: normalised MRC vs not; AGC frozen vs continuous with the 5-bit ADC hook under a ±10 dB
  received-power step (path-loss change, Eb/N0 unchanged). Drop the frozen-h and frozen-Searcher ablations
  (meaningless for a static channel) unless you find a reason to keep them.

## P3 — finger statistics (with P2)

Report per call: whether both paths were found, exact / ±1-sample lock fraction, reassignment count, time to
first lock of each path; split by geometry ([2,7] vs [2,7.5]). Stage 8 saw frequent finger hopping at 3 km/h
for [2,7] only (83–93 % exact lock vs ≥99.5 % for [2,7.5]); check whether toggling between adjacent ¼-chip
hypotheses also happens in the static channel and, if so, diagnose it (traces of avgEnergy, finger delays,
reassignment reason; effect of the same-cluster refine factor 1.05 and of the pilot-filter reset on
reassignment) and test the minimal fix with before/after BER.

## Deliverables

`ai_docs/design/link-power.md` (P1–P3 sections), registered in `ai_docs/README.md`. `worker_done` at the end
of P1 and again at the end of P2+P3.

---

## Rev 3 (2026-11-20) — coordinator review of P1 and amendments for P2/P3

P1 accepted (commits 915b16b, afcfe1d) with the decisions and additions below. They override the P2/P3 text above
where they conflict.

### Decisions from P1 review

1. **Pilot filter default stays `ma_sym L=127`** (not 255). Reason: with pilot +8.6 dB the noisy-reference
   loss predicted by SNR_eff = γ/(1+1/ρ+1/(ργ)), ρ = L·Ep/Es ≈ 127·7.24 ≈ 920, is ≈0.005 dB; measured differences
   between L=61…767 (AWGN 0.004–0.026 dB, QS 0.051–0.070 dB) are all inside crossing/CI noise, so a longer
   window buys nothing measurable while doubling the per-finger pilot+traffic buffer. (Also note 255 is not a
   power of two; the "shift normalisation" argument in §1.3 is wrong — correct it in the report.) Keep L=127 in
   `link_config.m` and state this decision in the report.
2. Stratified estimator design (8 strata on G, allocation 210 calls/pt, 5+25 frames/call) accepted.

### Additional P1-style checks to run at the start of P2 (cheap, must pass before curves)

- **Sampler check**: draw ≥1e6 G values from plain `CN(0,P_k)` and compare stratum frequencies with the exact
  w_s (both 1:0.36 and 0.5:0.5, at 12 and 18 dB); and within 2 strata compare the empirical g1 | G distribution of
  `qs_strat_sample` against plain rejection samples (KS test). No receiver runs needed.
- **Tighter estimator validation**: the 12 dB check (plain MC ±61 %) is weak. Repeat stratified vs plain MC on
  genie at a lower Eb/N0 where plain MC is efficient (e.g. 6 dB, BER ~1e-2…3e-2), with enough plain calls for
  ≤ ±15 % CI. Report whether the two CIs overlap.

### Rate adaptation (new, part of P2)

User decision: 2.4 kbit/s and 4.8 kbit/s are made by **repeating the traffic data 4× and 2×**. Implement as in
IS-95 rate sets: lower-rate frame carries 48 / 96 information bits (incl. tail as appropriate; state your
framing assumption), convolutional encode, then **repeat each code symbol** 4× / 2× to fill 384 symbols before
interleaving. Traffic amplitude scaled by 1/sqrt(R) (R = repetition factor), so energy per information bit is
unchanged and the Eb/N0 axis keeps its meaning. Receiver knows the rate (no rate detection): after deinterleave,
sum the R repeated soft values per code symbol, then Viterbi on the shorter frame. Make rate a cfg parameter
(`trafficRate` 9600/4800/2400; keep 9600 default and bit-exact with current output). Pilot/sync unchanged.
Run AWGN genie+tracking for 4.8 and 2.4 at a few points around BER 1e-3 and one QS point; expected result:
curves coincide with 9.6 kbit/s within CI (check, do not assume). Note frame size/tail bits used.

### Compute resources

A second machine is available: `ssh cherry@192.168.0.100` (20 logical cores, 31 GB, MATLAB R2025b at
`/usr/local/bin/matlab`). `~/cdma` there is a plain copy, **not** git and possibly stale: `rsync -a --delete`
`matlab/` (and anything else needed) from local before each batch, run with `matlab -singleCompThread -batch`,
≤18 processes there (check `free -g`), then rsync results back into local `results/link-power/`. Local limit
stays ≤14 processes. Record which host produced each data file. Use both hosts for the P2 curves.

### P2/P3 scope reminder

Everything in the original P2/P3 sections still applies (AWGN 0:0.25:4; QS [2,7], [2,7.5], equal-power [2,7];
1 dB steps around BER 1e-3; paired CIs; ablations normalised MRC and AGC freeze under ±10 dB step with 5-bit
ADC; P3 finger statistics and ¼-chip toggling diagnosis). Write results into `ai_docs/design/link-power.md`
(P2/P3 sections, plus the §1.3 correction). Commit per coherent step. `worker_done` at the end.

---

## Rev 4 (2026-11-20) — P2/P3 review, tail bits, rerun (P4)

P2/P3 accepted (commits 7badb59, 7eefae1): sampler/6 dB validation, AWGN/QS curves, ablations, rate-adaptation
mechanics and the P3 diagnosis (weak-path ±¼-chip peak shift from R_pp slope at 5 chips; no toggling in the
static channel; no Searcher change) are fine. The truncation finding led to a **user decision**:
`docs/decisions/06-tail-bits.md`.

### P4 tasks

1. Implement tail bits in the streaming link only (`matlab/link/`; do not touch `matlab/syncrake/` defaults
   used by the legacy baseline, nor `matlab/fixed/`): per 20 ms frame 184 / 88 / 40 payload bits + 8 zero tail
   bits for 9600 / 4800 / 2400; encoder starts at zero and ends at zero; decode with Viterbi terminated mode
   (`vitdec(...,'term',...)` or equivalent); BER/FER count payload bits only. Eb/N0 is **per payload bit**:
   adjust the noise variance so that E_b = (traffic energy per frame)/N_payload (state the formula in the
   report). Make tail on/off a cfg flag (`tailBits`, default on for the new link) so that old behaviour stays
   reproducible; with it off the output must be bit-exact with commit 7eefae1.
2. Sanity checks: noiseless zero errors for all three rates; with tail on, the per-position error profile is
   flat at the frame end (no last-12-bit concentration) — show the profile at AWGN 3 dB.
3. Rerun with tail on (L=127, same estimator, both hosts, same limits as Rev 3):
   - AWGN 9600 0:0.25:4 dB genie/track, BER=1e-3 crossing, paired loss; also 4800 and 2400 on enough points to
     get their crossings. Expected (check, don't assume): the three rates' curves coincide within CI, and the
     9600 crossing moves by (truncation gain − 0.18 dB overhead) relative to the no-tail result.
   - QS [2,7] and [2,7.5] (1:0.36) and equal-power [2,7]: curves, crossings, paired tracking loss.
   - Rate adaptation one QS point (4800 / 2400 vs 9600).
   Do not rerun the MRC/AGC ablations or the P3 finger statistics (frame structure does not affect them).
4. Report: add a P4 section to `ai_docs/design/link-power.md` with a table comparing no-tail vs tail
   crossings; keep previous sections as history. Commit per step. `worker_done`.
