# Task: add 4x oversampling + IS-95 pulse shaping to matlab/syncrake, then compare with original syncrake and baseline

Repo: /home/yuweijie/projects/cdma (read AGENTS.md first: docs in Chinese, code comments and commit messages in English; consult docs/decisions/ on ambiguity).
Background reading: docs/pic/cdma-link-filter.svg (target link), docs/pic/make_shaping_svg.py (has the 48 IS-95 coefficients and reference math), docs/design/syncrake-plan.md, syncrake-results.md, syncrake-fix.md, baseline-results.md. Standard text for the filter: material/c-p0002-pn-4694/README.md around line 13240-13340.

## Implementation (edit in place under matlab/syncrake/)
1. Add a config switch in init_syncrake.m (e.g. p.osr = 1 or 4, p.shaping = false/true) so the ORIGINAL 1-sample/chip behaviour stays bit-exact reproducible (verify_syncrake must still pass in original mode).
2. Tx: after IQ spreading, 4x zero insertion, then 48-tap IS-95 FIR on I and Q separately (h(k)=h(47-k), Table 2.1.3.1.13.1-1).
3. Power / Eb/N0 consistency (important): normalise h to unit energy (sum h^2 = 1) or equivalent, add AWGN at the 4x sample rate, and use the same unit-energy h as Rx matched filter, so that after MF + correct-phase decimation the chip-domain signal and noise statistics match the 1x model for the same Eb/N0. Derive this, check it numerically (noise variance and peak amplitude after MF), and document it.
4. Channel: keep the existing two-path model; delays expressed in samples at 4x. Support fractional-chip delays (multiples of Tc/4).
5. Rx: matched filter, compensate total group delay 47 samples, Searcher operating on the 4x stream (1/4-chip resolution), each Finger chooses its OWN sampling phase and decimates to chip rate (do not decimate once globally). Then existing pilot estimation / Rake unchanged.
6. Keep the Simulink model (syncrake.slx built by build_syncrake.m) consistent with the MATLAB step function, following how the project currently builds/runs it. Fix the stale `matlab/results/` path references so scripts and docs use the root `results/` directory.
7. Add a verification script (e.g. verify_syncrake_shaping.m): no-noise single/two path cases recover data with zero bit errors; Searcher finds the right delays incl. a fractional-chip case; MF output peak at 47-sample delay; noise-variance check from step 3. Re-run verify_baseline and verify_syncrake (original mode) and confirm they still pass.

## Comparison experiments (BER vs Eb/N0, same grid and per-point independent seeds as existing sweeps)
- A: baseline (existing results in results/baseline, rerun only if params mismatch)
- B: original syncrake (existing results in results/syncrake, rerun only if mismatch)
- C: syncrake + shaping, same integer-chip path delays as B
- D: syncrake + shaping, second path at a fractional-chip delay (e.g. +0.5 Tc); also run D's channel with per-finger phase forced to the nearest integer chip phase to show the loss without fine timing (if cheap).
Use enough batches that BER around 1e-3 is reliable (target 1000 batches/point as in syncrake-fix; reduce only if runtime is prohibitive and state it). Parallelise independent MATLAB runs across processes to save time. Also record: Searcher delay-estimate accuracy, noiseless residual chip error (ISI) after MF, runtime per point.

## Documentation (Chinese)
- docs/design/syncrake-shaping.md: what changed, the Eb/N0 normalisation derivation, verification evidence, comparison table (Eb/N0 needed for BER=1e-3 for A/B/C/D), BER figure(s) (save under results/syncrake-shaping/ and an SVG copy in docs/pic/ for the doc), analysis of why C differs (or not) from B (residual ISI ~ -16 dB, noise colouring, etc.) and what D shows.
- If you make a design choice not covered by docs/decisions, add a short decision record there.
- Update docs/README.md index.

## Constraints / done criteria
- Do NOT git commit; leave changes in the working tree. Coordinator reviews and commits.
- Done = all verify scripts pass (paste their output), sweeps complete with CSVs in results/syncrake-shaping/, doc written. Report: files changed, key numbers (Eb/N0 @1e-3 for A-D), any deviations from this spec and why. A failing verify or unfinished sweep means the task is NOT done—report it honestly rather than marking done.
