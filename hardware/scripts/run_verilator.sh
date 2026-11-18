#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

OUT="$RESULTS_DIR/verilator/latest"
rm -rf "$OUT"
mkdir -p "$OUT"
write_metadata "$OUT"
tool_version "$OUT"

if ! command -v verilator >/dev/null 2>&1; then
    echo "status=unsupported" > "$OUT/status.txt"
    echo "Verilator is not installed." | tee "$OUT/summary.txt"
    exit 0
fi

echo "status=lint_only" > "$OUT/status.txt"
set +e
verilator --lint-only --language 1800-2012 --Wall -Wno-fatal --timing -I"$RTL_DIR" --top-module "$TOP" "${RTL_ARRAY[@]}" > "$OUT/lint.log" 2>&1
RC=$?
set -e
printf 'exit_code=%d\n' "$RC" >> "$OUT/status.txt"
if (( RC != 0 )); then
    echo "Verilator lint failed with exit code $RC. See lint.log." | tee "$OUT/summary.txt"
    exit "$RC"
fi
echo "Verilator lint passed for $TOP. See lint.log." | tee "$OUT/summary.txt"
