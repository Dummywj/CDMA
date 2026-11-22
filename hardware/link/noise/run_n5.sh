#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
run_dir=results/link-noise/n5
remote=cherry@192.168.0.100
step=${1:-1}
mkdir -p "$run_dir"/{shards,logs}
ssh "$remote" "mkdir -p cdma/$run_dir/{logs,tables,shards,schedule}"
rsync -a "$remote:cdma/$run_dir/shards/" "$run_dir/shards/"
local_count=$({ ps -C MATLAB -o pid= || true; } | wc -l)
remote_count=$(ssh "$remote" '{ ps -C MATLAB -o pid= || true; } | wc -l')
local_slots=$((14 - local_count - ${N5_RESERVED_LOCAL:-2}))
remote_slots=$((18 - remote_count))
if (( local_slots < 0 || remote_slots < 0 )); then
    printf 'MATLAB process limit leaves no available slots on one host\n' >&2
    exit 1
fi
python3 hardware/link/noise/dispatch_n3.py --phase n5 --local "$local_slots" \
    --cherry "$remote_slots" --local-cost 22 113 --cherry-cost 35 232
rsync -a --delete matlab/ "$remote:cdma/matlab/"
rsync -a --delete hardware/link/noise/ "$remote:cdma/hardware/link/noise/"
rsync -a --delete hardware/link/widths/ "$remote:cdma/hardware/link/widths/"
rsync -a "$run_dir/manifest.json" "$remote:cdma/$run_dir/manifest.json"
rsync -a --delete "$run_dir/tables/" "$remote:cdma/$run_dir/tables/"
rsync -a --delete "$run_dir/schedule/" "$remote:cdma/$run_dir/schedule/"
rsync -a --include='*/' --exclude='*' "$run_dir/shards/" "$remote:cdma/$run_dir/shards/"
free -g
pids=()
for ((slot=1; slot<=local_slots; slot++)); do
    printf -v name 'local%02d' "$slot"
    if [[ -s "$run_dir/schedule/$name.csv" ]]; then
        matlab -singleCompThread -batch "addpath('matlab/link_noise'); n3_worker('$name',true,'n5')" \
            > "$run_dir/logs/${name}_${step}.log" 2>&1 &
        pids+=("$!")
    fi
done
ssh "$remote" bash -s -- "$step" "$remote_slots" <<'REMOTE' &
set -euo pipefail
cd "$HOME/cdma"
step=$1
slots=$2
run_dir=results/link-noise/n5
free -g
pids=()
for ((slot=1; slot<=slots; slot++)); do
    printf -v name 'cherry%02d' "$slot"
    if [[ -s "$run_dir/schedule/$name.csv" ]]; then
        matlab -singleCompThread -batch "addpath('matlab/link_noise'); n3_worker('$name',true,'n5')" \
            > "$run_dir/logs/${name}_${step}.log" 2>&1 &
        pids+=("$!")
    fi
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
