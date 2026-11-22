# Spec: receiver width search — three isolated methods (S-enum / S-bisect / S-greedy) + verification (V)

Author: Claude (coordinator/reviewer). Date: 2026-11-21. Base: branch `link-rtl` at the commit named in your
dispatch. Read first: `docs/decisions/07-rtl-quant-scope.md` (incl. the 2026-11-21 addendum on the margin),
`docs/results/11-link-rtl-cost-noise.md`, `ai_docs/design/link-rtl.md` §H0/§H1/§H2b, `ai_docs/design/link-noise.md`
(N3 is the final state of the noise model).

## Problem (decided — do not reopen)

Find a receiver width table (same JSON format as `hardware/link/widths/wide_f1.json`) that

- **minimises** total sky130 area `estimate_structural_area(table)` (`hardware/link/cost/link_structural_cost.py`,
  logic + storage, the Rev 3 device-level model with its per-class corrections), subject to
- the noise model `evaluate_noise_model(table)` (`hardware/link/noise/link_noise_model.py`):
  - `feasible == True` (saturation, decision-block bounds, Viterbi metric/branch width bounds, dead zones);
  - predicted loss **AWGN 9600 ≤ 0.28 dB** (0.4 dB minus the 0.12 dB margin decided by the user, because the
    model under-predicts AWGN multi-node tables by up to 0.118 dB);
  - predicted loss **QS [2,7] < 0.4 dB and QS [2,7.5] < 0.4 dB** (no margin: the model is conservative there).
- Search variables: integer and fraction bits of **every** receiver quantisation node in the table, ADC width
  (int/frac), AGC target power, MF coefficient width, Viterbi `q`, `shift`, `branchWidth`, `metricWidth`,
  traceback depth. Architecture, rounding (`floor(x+0.5)`) and saturation modes are fixed. The AGC fields
  `stepDb`, `blockSamples`, `minGainDb`, `maxGainDb` stay at their wide values.
- **No invented constraints.** Do not add rules such as "F_out ≥ F_in", "W ≥ x", monotone widths along the path,
  or the N2 report's DC-bias "design guidance" — the model already prices those effects. Variable ranges must be
  wide enough that the optimum is not on a range boundary (if it is, extend the range and rerun); state the
  ranges and why. Every other choice is an assumption: list it with its reason.
- Use the Python model (≈3 ms/call); the MATLAB twin is identical (parity verified). Cache evaluations. Do not
  edit the cost or noise model; if you believe one is wrong, stop and `ask` the coordinator.

## Three isolated workers

Each works in **its own git worktree** (created by Orca), must not read the others' directories, branches or
reports, and must not look at stage-7 search results (`hardware/optimization/`, `docs/results/07-quant-opt.md`)
for the answer. Only its own method:

| Worker | Method (design the details yourself and justify them) |
| --- | --- |
| S-enum | **Enumeration**: exhaustive search over the discrete space, made tractable only by *exact* reductions (e.g. dominance/branch-and-bound on the separable parts of area and loss, DP over a discretised loss budget with a proven error bound). Report what was enumerated, the pruning argument, and the optimality gap (0 if exact). |
| S-bisect | **Bisection**: per-variable bisection for the narrowest feasible width under a loss allocation, iterated (e.g. bisection on a Lagrange multiplier / budget split between nodes), until no variable can be narrowed. |
| S-greedy | **Greedy**: start from the wide table, repeatedly take the single-step change with the best area saving per unit of predicted loss (marginal greedy), with a documented stopping rule; then a local improvement pass (±1 on each variable, pair swaps). |

Each worker delivers:
1. Code under `hardware/link/search/<enum|bisect|greedy>/` (one entry script, reproducible, seeded if random).
2. The best table `hardware/link/widths/search/<method>_best.json` and the 5 next-best distinct tables.
3. For each: total area, area by module and by device class, predicted loss per scenario, binding constraints.
4. Search effort: model evaluations, wall time, host/processes.
5. An area–budget curve: best area for AWGN budget 0.18/0.23/0.28 dB (QS limit fixed at 0.4) — used later to
   judge how much the margin costs.
6. Report `ai_docs/design/link-search-<method>.md` (register one line in `ai_docs/README.md`).
Compute: model only (no MATLAB/BER needed). Local ≤ 6 processes per worker; S-enum may also use
`ssh cherry@192.168.0.100` (≤ 18 processes; `~/cdma` is a plain copy — rsync your worktree's code to a separate
dir such as `~/cdma-search-enum`, not over `~/cdma`).

## Verification (V, dispatched by the coordinator after all three report)

Not part of the search workers' task. V will: compare the three results; run paired-seed BER (CI half-width
≤ 0.05 dB) of each distinct best table on AWGN 9600, QS [2,7], QS [2,7.5] — acceptance < 0.4 dB vs float; regenerate
the SV width package, run the RTL bit-exact regression on each table, and synthesise flattened `rx_top` with
Yosys/sky130 to compare with the model area; recheck the final table on 4800/2400 bit/s and the ±10 dB step.
If a table fails BER, the coordinator decides whether to tighten the margin and rerun the searches.

## General rules

- Shared rules: English code comments and commit messages ending with
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; commit only your own paths; never commit `AGENTS.md`,
  `docs/log.md` or `results/`; do not edit `docs/`; never push, merge or switch branches (commit on the branch of
  your Orca worktree). Raw outputs under `results/link-search/<method>/` (not committed).
- `worker_done` with: best area (µm²) and predicted losses, binding constraints, the budget curve, effort,
  assumptions, open questions.
