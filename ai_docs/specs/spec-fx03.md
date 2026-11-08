# Task: fixed-point steps 0-3 on shaped syncrake with hw Searcher (golden data, library integration, wide-format identity, range statistics)

Repo /home/yuweijie/projects/cdma. Read AGENTS.md (docs Chinese; code comments/commits English). Do NOT commit. Do NOT edit docs/README.md. A parallel worker is writing a custom Viterbi as standalone files (matlab/fixed/viterbi_* or similar) — do not touch Viterbi; keep the `Viterbi` stage on vitdec for now.
Must read: docs/tutorial/quant.md (sections 2.4, 3.0-3.6 are the plan you implement), docs/decisions/03-fixed-point-scope.md, docs/design/fixed-lib.md (library API in matlab/fixed/), docs/design/searcher-hw.md, docs/design/syncrake-shaping.md.

Float reference configuration: cfg.shaping=true, cfg.searcherMode='hw' (Nc=2048, M=48, T=2); channels C [2;7] chips and D [2;7.5] chips with the existing gains.

## Step 0 – freeze golden float data
Script (e.g. matlab/fixed/make_golden.m) that, for fixed seeds, saves every numeric node (Tx chips, Tx FIR output, channel output, MF output, Searcher metrics/decision, per-finger decimated samples, pilot h, Rake soft outputs, decoded bits) for: noiseless C and D, and noisy C/D at 0 and 2 dB (a few batches each), into results/fixed/golden/. Re-running must reproduce bit-identical files (check it).

## Step 1-2 – integrate the library
- Add cfg.fixed (struct of per-stage logical switches, all false by default => existing float behaviour bit-exact; all existing verify scripts must still pass) and cfg.fx (per-node formats via fx_fmt).
- Add an explicit ADC point at the matched-filter input with AGC: a gain that brings the received samples to a target RMS before quantisation. Choose a hardware-plausible AGC (e.g. block RMS measured over a window, gain quantised to a power of two or to an fx format), document the choice; ask via `ask` if you think the choice changes the experiment materially.
- Route every add/multiply/accumulate in numeric stages through matlab/fixed functions when that stage's switch is on: Walsh amplitude sum + IQ spread, Tx FIR (polyphase is fine), ADC/AGC, MF, hw Searcher (syncrake_hwsearch / syncrake_hwdecision), PilotEstimate, RakeTraffic incl. the conj(h) complex multiply and replacing the division by sum|h|^2 with a scaling that does not change Viterbi decisions (document), soft output. Name every node so fx_report shows per-node overflow counts.
- Keep it vectorised; measure runtime per batch float vs all-fixed and report.
- Keep the Simulink model consistent (stage widths etc.) and rebuild if needed.

## Step 2 acceptance – wide-format identity
With all switches on and wide formats (as wide as possible while keeping integers < 2^53; state the formats), against the golden data:
- noiseless C and D: 0 bit errors, Searcher decisions identical to float;
- noisy C/D at 0 and 2 dB, >= 50 batches each: decoded bits identical to float in every batch, per-node max abs error and SQNR reported (should be tiny), 0 overflows.
If exact decoded-bit identity fails anywhere, find and fix the cause (it means a replacement bug), do not just report it.

## Step 3 – range statistics
Script (e.g. matlab/fixed/collect_ranges.m) running FLOAT reference with probes on every node: C and D channels, Eb/N0 in {-4,0,2,4,6}, >= 200 batches each. Per node: max abs, std, 99.9% and 99.99% abs percentiles, histogram saved; suggested integer bits (rule from quant.md 3.4) and, for Gaussian-like nodes (ADC/MF), the clip-level reasoning instead of max. Output CSV under results/fixed/ranges/ and a table in the doc.

## Doc
docs/design/fixed-integration.md (Chinese): what was integrated, switch/format layout, AGC design, wide-format identity evidence, runtime, range table with suggested integer bits, open issues for step 4 (layer-by-layer bit tuning).

## Rules / done
Keep going until all acceptance items pass; failed edits/tests are to be fixed and retried; wait for long MATLAB runs. worker_done only when finished (paste verify outputs, identity results, range table) or genuinely blocked (`ask` for design ambiguity).
