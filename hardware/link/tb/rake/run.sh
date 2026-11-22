#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0

tb=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$tb/../../../.." && pwd)
cd "$repo"
rtl="$repo/hardware/link/rtl"
gen="$repo/hardware/link/scripts/gen_width_pkg.py"
wide="$repo/hardware/link/widths/wide_f1.json"
out=$(realpath -m "${RAKE_OUT:-results/link-rtl/rake}")
area_only=false
if [[ ${1:-} == --area ]]; then
    area_only=true
    shift
fi
mkdir -p "$out"
sources=("$rtl/fx_primitives.sv" "$rtl/rx_fingers.sv" "$rtl/rx_pilot_ma.sv" "$rtl/rx_mrc_deint.sv")

if $area_only; then
    area="$out/area"
    mkdir -p "$area"
    lib=${SKY130_LIBERTY:-/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib}
    python3 "$gen" "$wide" -o "$area/link_width_pkg.svh"
    printf 'module,sky130_area_um2\n' > "$area/summary.csv"
    for mod in rx_fingers rx_pilot_ma rx_mrc_deint; do
        yosys -Q -p "read_verilog -sv -I\"$area\" \"$rtl/fx_primitives.sv\" \"$rtl/$mod.sv\"; hierarchy -check -top $mod; synth -top $mod -flatten; dfflibmap -liberty \"$lib\"; abc -fast -liberty \"$lib\"; opt_clean; stat -liberty \"$lib\"" > "$area/$mod.log" 2>&1
        value=$(awk '/Chip area for module/ { value=$NF } END { if (!value) exit 1; print value }' "$area/$mod.log")
        printf '%s,%s\n' "$mod" "$value" | tee -a "$area/summary.csv"
    done
    exit
fi

cases=(awgn:9600 awgn:4800 awgn:2400 qs:9600 qs:4800 qs:2400)
if [[ ${1:-} == --wide ]]; then
    shift
    set -- "$wide"
elif (( $# == 0 )); then
    mkdir -p "$out/tables"
    python3 "$tb/narrow_tables.py" "$wide" "$out/tables"
    set -- "$wide" "$out"/tables/rake_narrow_*.json
fi

printf 'table,channel,rate,result\n' > "$out/summary.csv"
negative_run=false
table_index=0
for width in "$@"; do
    width=$(realpath "$width")
    name=$(basename "$width" .json)
    table_index=$((table_index + 1))
    build="$out/table-$table_index-$name"
    mkdir -p "$build"
    python3 "$gen" "$width" -o "$build/link_width_pkg.svh"
    verilator --binary -j "${RAKE_BUILD_JOBS:-4}" --timing --top-module tb_rake \
        -I"$build" --Mdir "$build/obj" "${sources[@]}" "$tb/tb_rake.sv" > "$build/build.log" 2>&1 || {
        tail -60 "$build/build.log" >&2
        exit 1
    }

    table_cases=("${cases[@]}")
    if [[ "$width" != "$wide" ]]; then
        # Rotate repetition rates while replaying both channels for every table.
        pair=$(( (table_index + 1) % 3 ))
        table_cases=("${cases[$pair]}" "${cases[$((pair+3))]}")
    fi
    for testcase in "${table_cases[@]}"; do
        channel=${testcase%:*}
        rate=${testcase#*:}
        vectors="$build/$channel-$rate"
        mkdir -p "$vectors"
        RAKE_TB_PATH="$tb" RAKE_VECTOR_PATH="$vectors" RAKE_WIDTH_TABLE="$width" \
            RAKE_CHANNEL="$channel" RAKE_RATE="$rate" matlab -singleCompThread -batch \
            "addpath(getenv('RAKE_TB_PATH')); export_rake(getenv('RAKE_VECTOR_PATH'), getenv('RAKE_WIDTH_TABLE'), getenv('RAKE_CHANNEL'), str2double(getenv('RAKE_RATE')));" \
            > "$vectors/matlab.log" 2>&1 || {
            tail -60 "$vectors/matlab.log" >&2
            printf '%s,%s,%s,FAIL_MATLAB\n' "$name" "$channel" "$rate" >> "$out/summary.csv"
            exit 1
        }
        "$build/obj/Vtb_rake" "+vectors=$vectors" | tee "$vectors/verilator.log" || {
            printf '%s,%s,%s,FAIL_RTL\n' "$name" "$channel" "$rate" >> "$out/summary.csv"
            exit 1
        }
        printf '%s,%s,%s,PASS\n' "$name" "$channel" "$rate" | tee -a "$out/summary.csv"

        if ! $negative_run; then
            if "$build/obj/Vtb_rake" "+vectors=$vectors" +perturb > "$out/negative.log" 2>&1; then
                echo "The comparator accepted a 1-LSB MRC error." >&2
                exit 1
            fi
            rg -q 'mrc mismatch sample=0 lane=0' "$out/negative.log"
            negative_run=true
        fi
    done
done
