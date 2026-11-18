#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

OUT="$RESULTS_DIR/vivado/latest"
rm -rf "$OUT"
mkdir -p "$OUT"
write_metadata "$OUT"
tool_version "$OUT"

if ! command -v vivado >/dev/null 2>&1; then
    echo "status=unsupported" > "$OUT/status.txt"
    echo "Vivado is not installed." | tee "$OUT/summary.txt"
    exit 0
fi

VIVADO_PART=${VIVADO_PART:-}
if [[ -z "$VIVADO_PART" ]]; then
    {
        echo "status=not_run"
        echo "reason=VIVADO_PART was not supplied"
        echo "hint=run with VIVADO_PART=<installed Xilinx part>"
    } > "$OUT/status.txt"
    echo "Vivado is available, but synthesis was not run because VIVADO_PART is unset." | tee "$OUT/summary.txt"
    exit 0
fi

{
    echo "status=measured"
    echo "part=$VIVADO_PART"
} > "$OUT/status.txt"

{
    for source in "${RTL_ARRAY[@]}"; do
        printf 'read_verilog -sv {%s}\n' "$source"
    done
    printf 'synth_design -top {%s} -part {%s}\n' "$TOP" "$VIVADO_PART"
    if [[ -n "$CLOCK_PORT" ]]; then
        printf 'create_clock -name rtl_clock -period %s [get_ports {%s}]\n' "$CLOCK_PERIOD_NS" "$CLOCK_PORT"
    fi
    printf 'report_utilization -file {%s}\n' "$OUT/utilization.rpt"
    printf 'report_timing_summary -file {%s}\n' "$OUT/timing_summary.rpt"
    printf 'write_checkpoint -force {%s}\n' "$OUT/${TOP}.dcp"
} > "$OUT/command.tcl"

set +e
vivado -mode batch -nolog -nojournal -notrace -source "$OUT/command.tcl" > "$OUT/vivado.log" 2>&1
RC=$?
set -e
printf 'exit_code=%d\n' "$RC" >> "$OUT/status.txt"
if (( RC == 0 )); then
    echo "Vivado synthesis completed for $TOP on $VIVADO_PART. See utilization.rpt and timing_summary.rpt." | tee "$OUT/summary.txt"
else
    echo "Vivado synthesis failed with exit code $RC. See vivado.log." | tee "$OUT/summary.txt"
fi
exit "$RC"
