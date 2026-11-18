#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

OUT="$RESULTS_DIR/iverilog/latest"
rm -rf "$OUT"
mkdir -p "$OUT"
write_metadata "$OUT"
tool_version "$OUT"

if (( ${#TB_ARRAY[@]} == 0 )); then
    {
        echo "status=compile_only"
        echo "reason=no testbench files under hardware/tb"
    } > "$OUT/status.txt"
    iverilog -g2012 -Wall -I"$RTL_DIR" -s "$TOP" -o "$OUT/rtl.vvp" "${RTL_ARRAY[@]}" > "$OUT/compile.log" 2>&1
    echo "Icarus compiled RTL only. No testbench was found." | tee "$OUT/summary.txt"
    exit 0
fi

{
    echo "status=simulated"
    echo "tb_top=$TB_TOP"
} > "$OUT/status.txt"
iverilog -g2012 -Wall -I"$RTL_DIR" -s "$TB_TOP" -o "$OUT/sim.vvp" "${RTL_ARRAY[@]}" "${TB_ARRAY[@]}" > "$OUT/compile.log" 2>&1
vvp "$OUT/sim.vvp" > "$OUT/sim.log" 2>&1
echo "Icarus compiled and ran $TB_TOP. See compile.log and sim.log." | tee "$OUT/summary.txt"
