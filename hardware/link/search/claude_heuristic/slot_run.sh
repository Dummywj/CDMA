#!/usr/bin/env bash
# Run a command under one of at most 4 local process slots (flock-based), niced.
# Usage: slot_run.sh <command...>
set -euo pipefail
ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
SLOTDIR="$ROOT/results/claude_heuristic/slots"
mkdir -p "$SLOTDIR"
NSLOT=${NSLOT:-4}
while true; do
  for i in $(seq 0 $((NSLOT-1))); do
    exec {fd}>"$SLOTDIR/slot$i.lock"
    if flock -n "$fd"; then
      nice -n 10 "$@"; rc=$?
      flock -u "$fd"; exit $rc
    fi
    exec {fd}>&-
  done
  sleep 2
done
