# Task: fixed-point library performance, step 1 — integer representation + static exactness proofs (MATLAB only)

Repo /home/yuweijie/projects/cdma. Read AGENTS.md (docs Chinese; code comments/commits English). Do NOT commit. Do NOT touch docs/ (human docs). Your doc goes to ai_docs/design/fixed-perf.md and gets one line in ai_docs/README.md. No C++/MEX, no parfor, no caching of upstream stages — those are later steps, not approved.

Must read: ai_docs/design/fixed-lib.md (library API/semantics), ai_docs/design/fixed-integration.md (integration, wide formats, golden data, acceptance), matlab/fixed/*.m incl. private/.

## Problem (measured)
benchmark_fixed (single thread, channel C, 2 dB): float 0.134 s/batch, all-fixed 14.85 s/batch. Profile of fixed_batch: fixed_fir ≈12.8 s of 15.3 s (48-tap loop of fx_mul + fx_add over ~393k samples, Tx FIR and MF). Most time is in private/fx_exact (dyadic decomposition: log2 / uint64 lowest-set-bit / pow2 / restore assert) and private/fx_guard — i.e. the per-element dynamic exactness checks of the double-stored representation (~84%), not the arithmetic itself.

## Goal
1. Internal representation: each node holds integers (double-valued integers are fine) with the node format's fixed fractional count F; physical value = q * 2^-F. Conversion only at quantisation in/out boundaries. Public API, node names, rounding/overflow semantics, overflow logging (fx_report/fx_log) must stay the same, so all callers in matlab/syncrake and matlab/fixed keep working unchanged (or with minimal mechanical edits).
2. Exactness becomes a static proof from the formats when the op is set up: e.g. mul exact if Wa+Wb <= 53; add/sub exact if max aligned width + 1 <= 53; accumulate of N terms exact if width + ceil(log2 N) <= 53; shifts/rounding by integer arithmetic. When a bound cannot be proven statically, fall back to a correct (possibly slower) path — never silently lose exactness. Decide and document per op.
3. A global `strict` switch (e.g. cfg.fx.strict or a library-level setter) that re-enables the old dynamic per-element checks, for regression runs. Default off.
4. fixed_fir: when statically exact, compute with integer vector ops (per-tap vectorised or a single conv/filter on integers, whichever is bit-identical and faster) and apply product/acc rounding/saturation semantics exactly as the current code does per tap. If the current per-tap product rounding makes a single conv not equivalent, keep per-tap semantics but drop the dynamic checks. Bit-identity to the current library wins over speed.
5. Remove other hot spots you find in the profile the same way (fx_quant, fx_acc, fx_cmul, Searcher, Viterbi metrics) as long as results stay bit-identical.

## Acceptance (all required)
- Keep a frozen copy of the current library (e.g. matlab/fixed/legacy/ or a git-stash-based harness) to compare against; remove or clearly mark it at the end.
- verify_fx_lib passes (existing 4.8M integer reference tests), plus new tests: old vs new library bit-for-bit on random inputs across all ops × formats (narrow and wide, signed/unsigned) × rounding × overflow modes, including saturating/wrapping overflow cases and overflow counts.
- All existing verify scripts pass (verify_fixed_integration, Viterbi verify, syncrake verify scripts with cfg.fixed all false must stay float bit-exact).
- Wide-format identity re-run (same as fixed-integration: noiseless C/D 0 errors and Searcher decisions = float; noisy C/D at 0 and 2 dB, the same 206 batches total): decoded bits identical to float, 0 overflows.
- Old vs new library on the full fixed chain: every node value and every per-node overflow count identical, both for the wide formats AND for at least one narrower format set that actually saturates (so the static path and the overflow path are exercised).
- strict mode on: same results, and it actually runs the dynamic checks (show it).
- benchmark_fixed: report float / old fixed / new fixed s/batch (single thread), and a profile top-10 after the change.

## Doc
ai_docs/design/fixed-perf.md (Chinese): representation change, static exactness rules per op, fallback cases, strict switch usage, FIR implementation, verification evidence (tables), runtime before/after, remaining hot spots and what step 2/3 (parallel/cache, MEX) could still gain.

## Rules / done
Keep going until all acceptance items pass; fix and retry failures; wait for long MATLAB runs (use matlab -batch; you may run independent verifications in parallel processes). worker_done only when finished (paste verify outputs, identity results, benchmark table, profile) or genuinely blocked (`ask` for design ambiguity).
