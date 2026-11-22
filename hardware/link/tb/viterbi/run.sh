#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0
tb_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$tb_dir/../../../.." && pwd)
rtl_dir="$root/hardware/link/rtl"
generator="$root/hardware/link/scripts/gen_width_pkg.py"
wide="$root/hardware/link/widths/wide_f1.json"
output="${CDMA_VIT_RESULTS:-$root/results/link-rtl/viterbi}"
liberty="${SKY130_LIBERTY:-/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib}"
mkdir -p "$output"
output=$(cd "$output" && pwd)
export CDMA_VIT_ROOT="$root"

if [[ "${1:-}" == --synth ]]; then
    python3 "$generator" "$wide" -o "$output/synth/link_width_pkg.svh"
    yosys -Q -T -l "$output/sky130_wide.log" -p "
        read_verilog -sv -I\"$output/synth\" -I\"$rtl_dir\" \"$rtl_dir/rx_viterbi.sv\";
        hierarchy -check -top rx_viterbi;
        synth -top rx_viterbi;
        dfflibmap -liberty \"$liberty\";
        abc -fast -liberty \"$liberty\";
        opt_clean;
        stat -liberty \"$liberty\";
    " > /dev/null
    rg 'Chip area' "$output/sky130_wide.log"
    exit
fi

if (( $# == 0 )); then
    random_dir="$output/random_tables"
    python3 "$root/hardware/link/scripts/gen_random_widths.py" \
        --out-dir "$random_dir" --prefix random --count 5 --tight-count 2 --seed 20261120
    set -- "$wide" "$random_dir"/random_0[1-5].json
fi
printf 'table,host,status,frames,soft_codes,payload_bits,max_cycles_after_load\n' > "$output/summary.csv"
free -g
for table in "$@"; do
    export CDMA_VIT_WIDTHS
    CDMA_VIT_WIDTHS=$(realpath "$table")
    name=$(basename "$table" .json)
    dir="$output/$name"
    mkdir -p "$dir"
    python3 "$generator" "$CDMA_VIT_WIDTHS" -o "$dir/link_width_pkg.svh"
    export CDMA_VIT_VECTORS="$dir/frames.txt"
    (
        cd "$tb_dir"
        matlab -singleCompThread -batch 'generate_vectors'
    ) > "$dir/matlab.log" 2>&1 || { cat "$dir/matlab.log"; exit 1; }
    (
        cd "$dir"
        verilator --binary --timing -j 2 -Wall -Wno-DECLFILENAME -Wno-TIMESCALEMOD \
            -I"$dir" -I"$rtl_dir" --top-module tb_rx_viterbi \
            "$tb_dir/tb_rx_viterbi.sv" "$rtl_dir/rx_viterbi.sv"
    ) > "$dir/build.log" 2>&1 || { cat "$dir/build.log"; exit 1; }
    "$dir/obj_dir/Vtb_rx_viterbi" "+vectors=$CDMA_VIT_VECTORS" | tee "$dir/verilator.log"
    printf '%s,%s,%s\n' "$name" "$(hostname)" "$(rg '^PASS,' "$dir/verilator.log")" >> "$output/summary.csv"

    if [[ "$CDMA_VIT_WIDTHS" == "$wide" ]]; then
        (cd "$dir" && iverilog -g2012 -s tb_rx_viterbi -I"$dir" -I"$rtl_dir" \
            -o sim_iverilog "$tb_dir/tb_rx_viterbi.sv" "$rtl_dir/rx_viterbi.sv")
        vvp "$dir/sim_iverilog" "+vectors=$CDMA_VIT_VECTORS" | tee "$dir/iverilog.log"
        if "$dir/obj_dir/Vtb_rx_viterbi" "+vectors=$CDMA_VIT_VECTORS" +inject-error \
            > "$dir/negative.log" 2>&1; then
            printf 'Expected comparator failure for a 1 LSB perturbation\n' >&2
            exit 1
        fi
        rg 'vit.soft\[0\]' "$dir/negative.log"
    fi
done
cat "$output/summary.csv"
