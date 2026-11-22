#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0

tb_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$tb_dir/../../../.." && pwd)
rtl_dir=$root/hardware/link/rtl
fx_dir=$root/matlab/link_fx
width_base=$root/hardware/link/widths/wide_f1.json
generator=$root/hardware/link/scripts/gen_width_pkg.py
out_dir=${FRONTEND_RUN_DIR:-$root/results/link-rtl/frontend}
mkdir -p "$out_dir"
out_dir=$(realpath "$out_dir")

area=0
crosscheck=0
narrow=0
widths=()
for arg in "$@"; do
    case $arg in
        --area) area=1 ;;
        --crosscheck) crosscheck=1 ;;
        --narrow) narrow=1 ;;
        *.json) widths+=("$(realpath "$arg")") ;;
        *) printf 'Usage: %s [--area] [--crosscheck] [--narrow] [width.json ...]\n' "$0" >&2; exit 2 ;;
    esac
done
if (( ${#widths[@]} == 0 )); then
    widths=("$width_base")
fi
if (( narrow )); then
    python3 "$root/hardware/link/scripts/gen_random_widths.py" --out-dir "$out_dir/narrow_tables" \
        --prefix frontend_h1 --seed 575679 --count 5 --tight-count 2
    widths+=("$out_dir/narrow_tables"/frontend_h1_{01..05}.json)
fi

rtl=("$rtl_dir/fx_primitives.sv" "$rtl_dir/rx_agc.sv" "$rtl_dir/rx_mf.sv"
     "$rtl_dir/rx_pn_gen.sv" "$rtl_dir/rx_delay_buf.sv")
cd "$root"
export FRONTEND_TB_DIR=$tb_dir FRONTEND_FX_DIR=$fx_dir
export FRONTEND_CHANNEL_DIR=$out_dir/channels
mkdir -p "$FRONTEND_CHANNEL_DIR"
free -g
if ! matlab -singleCompThread -batch "addpath(getenv('FRONTEND_TB_DIR')); make_frontend_channels(getenv('FRONTEND_FX_DIR'), getenv('FRONTEND_CHANNEL_DIR'))" > "$FRONTEND_CHANNEL_DIR/matlab.log" 2>&1; then
    cat "$FRONTEND_CHANNEL_DIR/matlab.log" >&2
    exit 1
fi

summary=$out_dir/summary.tsv
printf 'table\tsimulator\tcase\tstatus\tcounts\n' > "$summary"
for width in "${widths[@]}"; do
    name=$(basename "$width" .json)
    work_dir=$out_dir/$name
    mkdir -p "$work_dir"
    python3 "$generator" "$width" -o "$work_dir/link_width_pkg.svh"
    full_length=0
    if [[ $width == "$width_base" ]]; then full_length=1; fi
    export FRONTEND_WIDTH=$width FRONTEND_VECTORS=$work_dir FRONTEND_FULL=$full_length
    if ! matlab -singleCompThread -batch "addpath(getenv('FRONTEND_TB_DIR'), getenv('FRONTEND_FX_DIR')); export_frontend(getenv('FRONTEND_WIDTH'), getenv('FRONTEND_VECTORS'), getenv('FRONTEND_CHANNEL_DIR'), strcmp(getenv('FRONTEND_FULL'), '1'))" > "$work_dir/matlab.log" 2>&1; then
        cat "$work_dir/matlab.log" >&2
        exit 1
    fi

    if ! verilator --binary --timing --timescale 1ns/1ns -j "${FRONTEND_BUILD_JOBS:-2}" \
        --top-module tb_frontend --Mdir "$work_dir/obj_dir" -I"$work_dir" \
        "${rtl[@]}" "$tb_dir/tb_frontend.sv" > "$work_dir/verilator-build.log" 2>&1; then
        cat "$work_dir/verilator-build.log" >&2
        exit 1
    fi
    sim=$work_dir/obj_dir/Vtb_frontend
    for scenario in awgn qs directed; do
        sim_args=("+case=$work_dir/$scenario")
        if [[ $scenario == awgn ]]; then sim_args+=("+pn=$work_dir/pn.txt"); fi
        "$sim" "${sim_args[@]}" | tee "$work_dir/$scenario.log"
        printf '%s\tVerilator\t%s\tPASS\t%s\n' "$name" "$scenario" \
            "$(awk '/^PASS STREAM/{sub(/^PASS STREAM /,"");print}' "$work_dir/$scenario.log")" >> "$summary"
    done
    awk -v name="$name" '/^PASS PN /{sub(/^PASS PN /,""); print name "\tVerilator\tPN\tPASS\t" $0}' "$work_dir/awgn.log" >> "$summary"

    if (( full_length )); then
        if { "$sim" "+case=$work_dir/awgn" +corrupt_mf; } > "$work_dir/negative.log" 2>&1; then
            echo 'MF comparator accepted a corrupted vector.' >&2
            exit 1
        fi
        if ! rg -q 'MF mismatch sample 0' "$work_dir/negative.log"; then
            cat "$work_dir/negative.log" >&2
            exit 1
        fi
        printf '%s\tVerilator\tMF +1 LSB negative check\tPASS\tsample=0\n' "$name" >> "$summary"
    fi

    if (( crosscheck && full_length )); then
        iverilog -g2012 -s tb_frontend -I"$work_dir" -o "$work_dir/frontend.vvp" \
            "${rtl[@]}" "$tb_dir/tb_frontend.sv"
        vvp "$work_dir/frontend.vvp" "+case=$work_dir/awgn" "+pn=$work_dir/pn.txt" +short | tee "$work_dir/iverilog.log"
        printf '%s\tIcarus\tshort AWGN and PN\tPASS\tsamples=%s\n' "$name" "$(
            awk '/^PASS STREAM/{sub(/^samples=/,"",$3);print $3}' "$work_dir/iverilog.log")" >> "$summary"
    fi
done

if (( area )); then
    lib=${SKY130_LIBERTY:-/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib}
    area_dir=$out_dir/area
    mkdir -p "$area_dir"
    python3 "$generator" "$width_base" -o "$area_dir/link_width_pkg.svh"
    printf 'module\tsky130_um2\n' > "$area_dir/summary.tsv"
    for mod in rx_pn_gen rx_agc rx_mf rx_delay_buf; do
        yosys -Q -p "read_verilog -sv -I\"$area_dir\" \"$rtl_dir/fx_primitives.sv\" \"$rtl_dir/$mod.sv\"; hierarchy -check -top $mod; synth -top $mod; dfflibmap -liberty \"$lib\"; abc -fast -liberty \"$lib\"; opt_clean; stat -liberty \"$lib\"" > "$area_dir/$mod.log" 2>&1
        chip_area=$(awk '/Chip area for (module|top module)/{area=$NF} END{print area}' "$area_dir/$mod.log")
        if [[ -z $chip_area ]]; then
            tail -50 "$area_dir/$mod.log" >&2
            exit 1
        fi
        printf '%s\t%s\n' "$mod" "$chip_area" >> "$area_dir/summary.tsv"
    done
    cat "$area_dir/summary.tsv"
fi
cat "$summary"
