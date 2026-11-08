# Stage 2: BER sweeps for shaped syncrake + comparison with original syncrake and baseline

Repo /home/yuweijie/projects/cdma. Read AGENTS.md (docs Chinese, code comments/commits English). Do NOT commit.
Stage 1 (commit 7528c67) added cfg.shaping to matlab/syncrake. Read its handoff: results/syncrake/shaping-stage1/report.md (entry: `cfg = init_syncrake(struct('shaping',true,'pathDelays',...,'EbNoDb',...)); sim('syncrake','StopTime','0')`; pathDelays in chips; syncMeta delays in rx samples). Existing sweep conventions: matlab/syncrake/run_syncrake.m, docs/design/syncrake-fix.md (grid, per-point independent noise seeds, 1000 batches/point), docs/design/baseline-results.md.

## Do
1. Add a sweep entry (e.g. matlab/syncrake/run_syncrake_shaping.m, or extend run_syncrake with an options struct WITHOUT changing original-mode default behaviour) writing CSV (same columns as results/syncrake/ber.csv) + PNG to results/syncrake-shaping/<case>/.
2. Add a cfg option to force every Finger to the nearest integer-chip phase (no fine timing), for case D-int. Default off; original and shaped modes otherwise unchanged.
3. Run, on the same Eb/N0 grid and seed convention as the existing syncrake 1000-batch sweep:
   - C: shaped, same path delays/gains as original syncrake default;
   - D: shaped, second path moved by +0.5 chip (fractional);
   - D-int: same channel as D, forced integer-chip phase.
   Reuse existing results/baseline and results/syncrake CSVs as A and B (check their parameters match; rerun only if not).
   Run the three cases as parallel MATLAB processes (separate `matlab -batch` processes, each with its own working copy of the model if Simulink file locking requires it, e.g. copy to tempdir). Smoke-test each with a few batches first. Target 1000 batches/point; if total runtime estimate exceeds ~6 hours, reduce batches and state the reduced number and its BER confidence.
4. Make a comparison figure A/B/C/D/D-int + theory curve if compare_ber_theory provides one; save PNG in results/syncrake-shaping/ and an SVG copy in docs/pic/syncrake-shaping-ber.svg.
5. Update docs/design/syncrake-shaping.md (exists from stage 1) with: experiment setup, table of Eb/N0 at BER=1e-3 (interpolated) and BER at a few fixed Eb/N0 for A/B/C/D/D-int, Searcher lock rate/delay accuracy per case, runtime, and analysis in Chinese: why C vs B differs or not (residual ISI -16.4 dB, noise after MF, Eb/N0 normalisation), what D vs D-int shows about 1/4-chip timing, and limitations. Update docs/README.md index if new files are added.

## Rules
- Keep going until all of the above are done; failed edits/tests are to be fixed and retried, not reasons to stop. Wait for long MATLAB jobs (do not end your turn while sweeps run; poll their logs).
- Re-run verify_syncrake and verify_syncrake_shaping at the end; both must pass.
- worker_done only when finished (paste key table + verify output) or genuinely blocked (use `ask` for design ambiguities instead of ending).
