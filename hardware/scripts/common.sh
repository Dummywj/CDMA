#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
RTL_DIR="$PROJECT_ROOT/hardware/rtl"
TB_DIR="$PROJECT_ROOT/hardware/tb"
RESULTS_DIR="$PROJECT_ROOT/hardware/results"

TOP=${TOP:-cdma_stage1_core}
TB_TOP=${TB_TOP:-tb_${TOP}}
CLOCK_PORT=${CLOCK_PORT:-}
CLOCK_PERIOD_NS=${CLOCK_PERIOD_NS:-10}

collect_files() {
    local dir=$1
    find "$dir" -maxdepth 1 -type f \( -name '*.v' -o -name '*.sv' -o -name '*.vh' \) -print | sort
}

if [[ -n "${RTL_FILES:-}" ]]; then
    read -r -a RTL_ARRAY <<< "$RTL_FILES"
else
    mapfile -t RTL_ARRAY < <(collect_files "$RTL_DIR")
fi

if [[ -n "${TB_FILES:-}" ]]; then
    read -r -a TB_ARRAY <<< "$TB_FILES"
else
    mapfile -t TB_ARRAY < <(collect_files "$TB_DIR")
fi

if (( ${#RTL_ARRAY[@]} == 0 )); then
    echo "No Verilog/SystemVerilog files found under $RTL_DIR" >&2
    exit 2
fi

rtl_has_top() {
    local source
    for source in "${RTL_ARRAY[@]}"; do
        [[ -f "$source" ]] || continue
        if rg -q "^[[:space:]]*module[[:space:]]+${TOP}([[:space:]#(]|$)" "$source"; then
            return 0
        fi
    done
    return 1
}

if ! rtl_has_top; then
    echo "Top module '$TOP' was not found in RTL_FILES" >&2
    printf 'Available module declarations:\n' >&2
    rg -n "^[[:space:]]*module[[:space:]]+[A-Za-z_][A-Za-z0-9_$]*" "${RTL_ARRAY[@]}" >&2 || true
    exit 2
fi

write_metadata() {
    local output_dir=$1
    mkdir -p "$output_dir"
    {
        printf 'project_root=%s\n' "$PROJECT_ROOT"
        printf 'top=%s\n' "$TOP"
        printf 'tb_top=%s\n' "$TB_TOP"
        printf 'clock_port=%s\n' "$CLOCK_PORT"
        printf 'clock_period_ns=%s\n' "$CLOCK_PERIOD_NS"
        printf 'rtl_files:\n'
        printf '  %s\n' "${RTL_ARRAY[@]}"
        printf 'tb_files:\n'
        printf '  %s\n' "${TB_ARRAY[@]}"
    } > "$output_dir/inputs.txt"
}

tool_version() {
    local output_dir=$1
    {
        command -v iverilog >/dev/null 2>&1 && iverilog -V 2>&1 | sed -n '1,4p' || true
        command -v verilator >/dev/null 2>&1 && verilator --version 2>&1 || true
        command -v yosys >/dev/null 2>&1 && yosys -V 2>&1 || true
        command -v vivado >/dev/null 2>&1 && vivado -version 2>&1 | sed -n '1,5p' || true
    } > "$output_dir/tool_versions.txt"
}
