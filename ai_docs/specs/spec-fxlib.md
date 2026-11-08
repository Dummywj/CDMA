# Task: fixed-point arithmetic library (MATLAB) + unit tests

Repo /home/yuweijie/projects/cdma. Read AGENTS.md (docs Chinese; code comments/commits English). Do NOT commit. Do NOT edit docs/README.md (coordinator updates the index). Another worker is editing matlab/syncrake/ in parallel — do not touch that folder.
Design reference (written by coordinator, follow it): docs/tutorial/quant.md sections 1.2-1.4 and 3.2; scope decision docs/decisions/03-fixed-point-scope.md. Fixed-Point Designer is NOT installed (license only), so `fi` is unavailable; pure MATLAB only.

## Deliverables in new folder matlab/fixed/
- Format struct: fields W, F, signed (logical), round ('floor'|'round'|'convergent'), overflow ('sat'|'wrap'). Helper `fx_fmt(W,F,...)` constructor with validation.
- `fx_quant(x, fmt, name)`: quantise real or complex x (I/Q independently) onto the grid; 'round' = hardware style floor(x*2^F + 0.5); convergent = round-half-even; saturate or two's-complement wrap; count overflows per node name.
- `fx_add`, `fx_sub`, `fx_mul`, `fx_cmul` (complex multiply, per tutorial: form exact real/imag parts, then quantise each), `fx_acc` (sequential accumulator that checks overflow after EVERY addition, modelling a hardware register, vectorised where possible but semantically equal; also support a fast mode that is proven equal when no intermediate overflow can happen), `fx_shift` (arithmetic left/right shift with the chosen rounding), optional `fx_abs2` (I^2+Q^2).
- Overflow logging: `fx_log_reset`, `fx_report` (table: node name, count, total samples, first occurrence), no global state leaking between runs without reset.
- Exactness guard: assert that intermediate integer magnitudes stay below 2^53 (error with node name otherwise).
- `verify_fx_lib.m`: must include at least the hand-computed cases from quant.md 3.2 table (0.785875640->s(8,6)=0.78125; 2.5 sat ->1.984375 with overflow count; -3 -> -2; wrap 2.5 -> -1.5; round 2.5/-2.5 -> 3/-2; convergent 2.5/3.5 -> 2/4; 0.5*0.75 -> 0.375), complex cases, accumulator overflow mid-sequence (sat vs wrap), unsigned formats, and a randomized cross-check (>=1e5 cases) against an independent int64-based reference implementation written inside the test. Print a pass summary.
- Make the library easy to call from syncrake_step later: document function signatures in a short Chinese design doc docs/design/fixed-lib.md (API table, rounding/overflow semantics exactly as implemented, exactness limit, usage example). Code Analyzer (checkcode) must report 0 issues for all new files.

## Rules / done
Keep going until verify_fx_lib passes and checkcode is clean; failed edits/tests are to be fixed, not reasons to stop. worker_done with the file list and the actual verify output. Use `ask` only for genuine design ambiguity.
