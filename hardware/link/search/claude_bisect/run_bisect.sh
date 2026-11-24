#!/usr/bin/env bash
# Run Stage 2 bisect shards on local + cherry using existing schedule CSVs.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
run_dir=results/link-noise/bisect
wdir=hardware/link/search/claude_bisect
remote=cherry@192.168.0.100
step=${1:-1}
mkdir -p "$run_dir"/{shards,logs}
ssh "$remote" "mkdir -p cdma/$run_dir/{logs,tables,shards,schedule} cdma/$wdir"
rsync -a "$remote:cdma/$run_dir/shards/" "$run_dir/shards/"
rsync -a --delete matlab/ "$remote:cdma/matlab/"
rsync -a --delete hardware/link/noise/ "$remote:cdma/hardware/link/noise/"
rsync -a --delete hardware/link/widths/ "$remote:cdma/hardware/link/widths/"
rsync -a --exclude='__pycache__' "$wdir/" "$remote:cdma/$wdir/"
rsync -a "$run_dir/manifest.json" "$remote:cdma/$run_dir/manifest.json"
[[ -d "$run_dir/tables" ]] && rsync -a --delete "$run_dir/tables/" "$remote:cdma/$run_dir/tables/"
rsync -a --delete "$run_dir/schedule/" "$remote:cdma/$run_dir/schedule/"
rsync -a --include='*/' --exclude='*' "$run_dir/shards/" "$remote:cdma/$run_dir/shards/"
pids=()
for csv in "$run_dir"/schedule/local*.csv; do
    [[ -s "$csv" ]] || continue
    name=$(basename "$csv" .csv)
    matlab -singleCompThread -batch "addpath('$wdir'); bisect_worker('$name',true)" \
        > "$run_dir/logs/${name}_${step}.log" 2>&1 &
    pids+=("$!")
done
ssh "$remote" bash -s -- "$step" "$run_dir" "$wdir" <<'REMOTE' &
set -euo pipefail
cd "$HOME/cdma"
step=$1; run_dir=$2; wdir=$3
pids=()
for csv in "$run_dir"/schedule/cherry*.csv; do
    [[ -s "$csv" ]] || continue
    name=$(basename "$csv" .csv)
    nice -n 10 matlab -singleCompThread -batch "addpath('$wdir'); bisect_worker('$name',true)" \
        > "$run_dir/logs/${name}_${step}.log" 2>&1 &
    pids+=("$!")
done
result=0
for pid in "${pids[@]}"; do wait "$pid" || result=1; done
exit "$result"
REMOTE
pids+=("$!")
result=0
for pid in "${pids[@]}"; do wait "$pid" || result=1; done
rsync -a "$remote:cdma/$run_dir/shards/" "$run_dir/shards/"
rsync -a "$remote:cdma/$run_dir/logs/" "$run_dir/logs/"
exit "$result"
