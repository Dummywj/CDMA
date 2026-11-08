# Task: custom Viterbi decoder (float-equivalent + fixed-point), standalone with tests

Repo /home/yuweijie/projects/cdma. Read AGENTS.md (docs Chinese; code comments/commits English). Do NOT commit. Do NOT edit docs/README.md. A parallel worker is editing matlab/syncrake/ and adding golden/range scripts in matlab/fixed/ — do NOT edit matlab/syncrake/ or existing matlab/fixed/fx_* files; put your files in matlab/fixed/ with a `vit_` prefix (e.g. vit_decode.m, vit_trellis_tables.m, verify_vit.m).
Read: docs/tutorial/quant.md section 3.13 (design to follow), docs/decisions/03-fixed-point-scope.md, docs/decisions/02-baseline-payload.md (192-bit frames, zero start state, no tail, truncated decoding), docs/design/fixed-lib.md (fx library API), and the current usage in matlab/syncrake/syncrake_step.m case 'Viterbi' (vitdec(..., cfg.trellis, 40, 'trunc', 'unquant') per 384-symbol frame; trellis from init_syncrake: K=9, R=1/2, generators 753/561 octal).

## Implement
1. Float-equivalent mode: input real soft values exactly as vitdec 'unquant' expects (+1 = bit 0 convention — verify), 256 states, branch metrics, ACS, path metric handling, start state 0, truncated decoding (best final state) with traceback consistent with vitdec 'trunc' semantics incl. the 40 traceback-depth parameter as vitdec uses it for 'trunc'. Define and document an explicit tie-breaking rule.
2. Fixed-point mode using the fx library: soft-input quantisation to q bits (with a scale/shift parameter), branch metrics with add/sub only, path metric width and normalisation (implement both: subtract-minimum each step, and modulo/wrap arithmetic with sufficient width), all formats configurable; overflow counted via fx logging.
3. Tests verify_vit.m:
   - float mode vs vitdec 'unquant' 'trunc': identical decoded bits on >= 2000 random noisy frames across Eb/N0 -2..6 dB (generate frames with convenc + AWGN); if ties cause rare differences, quantify, explain, and show they are tie cases;
   - quantised soft input: compare against vitdec 'soft' mode with nsdec=q (mapping conventions documented) for q=3,4 on >= 2000 frames; identical or explained tie cases;
   - noiseless: 0 errors; path-metric normalisation variants give identical decisions;
   - small BER-vs-q study (q = 2..6 and float) on frames at 1, 2, 3 dB, >= 2000 frames per point, showing the "waterfall/plateau" effect in quant.md 1.6; also path-metric width sweep.
4. Short Chinese doc docs/design/fixed-viterbi.md: algorithm, conventions, tie rule, normalisation, verification results, BER-vs-q table and recommended starting q / metric width (to be re-tuned in the link). Code Analyzer 0 issues.

## Rules / done
Keep going until tests pass; failed edits/tests are fixed and retried. worker_done with file list and actual verify output; `ask` only for genuine design ambiguity.
