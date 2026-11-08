# Task: write beginner tutorial docs/tutorial/quant.md on fixed-point conversion of the CDMA link

Repo /home/yuweijie/projects/cdma. Read AGENTS.md (docs in Chinese). Do NOT commit. Write only docs (no MATLAB implementation), but DO read the code so the doc refers to real modules/signals.

Read first: docs/pic/cdma-link-filter.svg (the target link), matlab/syncrake/{init_syncrake.m,syncrake_step.m,build_syncrake.m}, matlab/baseline/baseline_step.m, docs/design/syncrake-shaping.md, docs/tutorial/route.md and docs/tutorial/filter-like style of existing tutorials (background.md, route.md) for tone. Check whether MATLAB Fixed-Point Designer is licensed: `matlab -batch "disp(license('test','Fixed_Point_Toolbox')); ver"` and mention the result.

## Required structure (headings must be EXACTLY these three H2 strings, in this order; one H1 doc title above them, e.g. "# CDMA 链路定点化入门"):
## 1. 定点化的意义和基本做法？
## 2. 参考 docs/pic/cdma-link-filter.svg 看看哪些部分需要做定点化。
## 3. 定点化的基本调试手段

Audience: beginners. Explain with plain language, small numeric examples, tables; avoid jargon or define it on first use.

### Section 1 content
Why fixed point (FPGA/ASIC cost, power, area; float is the reference); Q format / word length / fraction length / signed; quantisation error, rounding modes (floor/round/convergent), overflow (wrap vs saturate); bit growth in add/multiply/accumulate; dynamic range vs precision trade-off; SQNR rule of thumb (~6 dB/bit); what the loss budget means (e.g. total BER loss <= 0.1-0.2 dB vs float at BER 1e-3); worked example quantising one IS-95 FIR coefficient.

### Section 2 content
Walk the link diagram block by block and classify into a table: (a) already integer/binary, no quantisation needed (bits, CRC, conv encoder, interleaver, Walsh, PN, scrambling...) but note their bit-level representation; (b) Tx blocks needing fixed point (channel gains/power allocation, IQ spread sum, 4x upsample, shaping FIR coefficients and output, DAC width); (c) channel + AWGN stay floating (they model the physical world) — explain why; (d) Rx blocks: ADC quantisation + AGC/scaling, matched FIR, group-delay buffers, Searcher correlation/accumulation and peak compare, per-finger decimation, despreading/Walsh accumulation, pilot channel estimate and averaging, complex derotation with conj(H), Rake combining, soft-decision quantisation into Viterbi (typ. 3-4 bit), Viterbi branch/path metrics and normalisation, deinterleaver memory width. For each: input/output signals (use names from syncrake_step.m), operations, main risk (overflow / precision / bit growth), and an indicative starting word length with reasoning (clearly labelled as starting points to be tuned, not final). Mark priority / suggested order.

### Section 3 content (complete executable path)
Combine common industry practice with the advisor's advice: "first write fixed-point simulation functions for adder and multiplier, supporting arbitrary word length and fraction length; replace every add/multiply in the code with calls to these functions; then tune the link layer by layer".
Include:
- Design of a small fixed-point library: e.g. fx_quant(x, wl, fl, roundMode, ovfMode), fx_add, fx_mul (complex variants), fx_acc; overflow counting/logging; a cfg struct holding per-block formats; show MATLAB function signatures and short reference code (illustrative, concise). Relation to fi objects if Fixed-Point Designer is available (use as cross-check, own functions keep bit-true control and portability to C/RTL).
- Strategy: keep float reference path; per-block switch float/fixed; insert quantisation one block at a time following signal flow (Tx -> ADC -> MF -> Searcher -> Finger -> estimate -> Rake -> Viterbi); range statistics (min/max/histogram) to set integer bits; then reduce fraction bits until block SQNR / BER loss hits budget; record decisions in a table.
- Debug tools: per-node error vs float (max abs, RMS, SQNR), overflow counters, histogram plots, bit-exact golden vectors dumped to files for later RTL/C cross-verification, fixed seeds, noiseless test first then BER sweep at a few Eb/N0 points, regression scripts.
- A step-by-step executable plan mapped onto this repo (suggested new folder e.g. matlab/fixed/ or a cfg.fixed mode in syncrake; which files; milestone per step; acceptance criterion per step, e.g. noiseless zero errors, BER loss <= X dB at 1e-3). State clearly these are proposals; design choices that need user decision should be listed as open questions (e.g. target platform, ADC bits, whether shaped or 1x mode is the fixed-point baseline).
- Common pitfalls (forgetting saturation in accumulators, rounding bias, Searcher threshold scaling, scaling after FIR, mismatch between MATLAB and RTL rounding).

Also: add an entry for quant.md in docs/README.md under 教程. Keep the doc focused (roughly 600-900 lines max), with tables and short code blocks; references to repo files as relative links.

Report worker_done with the file list and a 5-line summary. Failed edits are to be fixed and retried, not reasons to stop.
