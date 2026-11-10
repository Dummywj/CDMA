# Task: multi-process parallel runner for fixed-point (and float) batch sweeps (step 2, parallel only)

Repo /home/yuweijie/projects/cdma. Read AGENTS.md (docs Chinese; code comments/commits English). Do NOT commit. Do NOT touch docs/. Doc goes to ai_docs/design/fixed-parallel.md + one line in ai_docs/README.md. Read ai_docs/design/fixed-perf.md and ai_docs/design/fixed-integration.md first.

Scope: ONLY multi-process parallelism. No C++/MEX (cancelled by user). No caching of upstream stages. Do not change library numerics.

## Constraints
- No Parallel Computing Toolbox: use independent `matlab -batch -singleCompThread` processes (launched from a shell script or from MATLAB via system()).
- Machine: 8 cores / 16 threads; the user must NOT have the CPU saturated. Default 6 worker processes, hard cap 8 (refuse/clamp above it), each single-threaded, run under `nice`. Make the count a parameter.
- Memory: 28 GB total; measure peak RSS per worker and document; keep the default safe.

## Requirements
1. A generic sweep runner: given a job description (channel/config set, fixed formats/switches, Eb/N0 list, number of batches, output dir), split work into shards (by batch range per Eb/N0 point), run shards in N worker processes, each writing its own result file (atomic write: tmp then rename), then merge into the same result structure/CSV the sequential code produces.
2. Determinism: per-batch seeds must depend only on (point, batch index), not on shard layout or worker count. Merged results must be bit-identical to a sequential single-process run (check with N=1 vs N=6 and a different shard size).
3. Robustness: resume — rerunning skips finished shards; a failed worker is reported with its log (logs per worker under the output dir) and its shards can be rerun; no partial file is ever treated as finished.
4. Wire it into the step-4 workflow entry (the place a layer-by-layer bit-width sweep would call it, e.g. a function `fixed_sweep(job, 'workers', 6)`), and use it for the wide-format 206-batch identity check (re-run it in parallel and confirm the same zero-difference result).
5. Benchmark: wall time for a representative sweep (e.g. C channel, fixed all-on wide formats, 3 Eb/N0 points × 200 batches) with N=1, 4, 6 (and 8 once, for the record); report speedup, per-worker CPU and peak memory, and total machine load (confirm it stays well below 16 threads).

## Doc
ai_docs/design/fixed-parallel.md (Chinese): how to use (command examples), shard/seed design, resume/failure handling, identity evidence, benchmark table, recommended worker count.

## Rules / done
Keep going until all items pass; fix and retry failures; wait for long runs. worker_done only when finished (paste identity results and benchmark table) or genuinely blocked (`ask` for design ambiguity).
