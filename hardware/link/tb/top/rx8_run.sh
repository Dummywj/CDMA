#!/usr/bin/env bash
# From the repo root: nice -n 10 bash hardware/link/tb/top/rx8_run.sh <stage>
set -euo pipefail
ulimit -c 0
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1 PYTHONDONTWRITEBYTECODE=1
r=results/link-rx8
h=hardware/link
t=$h/tb/top
a=$h/sta
w=$h/widths
mkdir -p "$r/logs"

model() {
    matlab -singleCompThread -batch "addpath('$t');$1" >"$r/logs/$2.log" 2>&1
}

models() {
    local ref=f0d243c9bc059ab5667650d031ca060f94e280eb
    mkdir -p "$r/original"
    git archive "$ref" matlab/link_fx hardware/link/rtl | tar -x -C "$r/original" \
        --transform='s,^matlab/,,' --transform='s,^hardware/link/,,'
    echo "$ref" >"$r/original/base-commit"
    for module in link fixed syncrake; do
        ln -s "$PWD/matlab/$module" "$r/original/"
    done
    for stage in gold check; do
        pids=()
        for name in final_rx8 final_rx_lr final_rx wide_f1 bisect_best; do
            model "rx8_model('$name','$stage')" "$stage-$name" &
            pids+=($!)
        done
        for pid in "${pids[@]}"; do wait "$pid"; done
    done
    model rx8_replay_codes replay-codes
    for rate in 4800 2400; do
        for name in final_rx8 wide_f1; do
            model "rx8_step('$name',$rate)" "step-$name-$rate"
        done
    done
}

vectors() {
    for name in final_rx8 final_rx_lr; do
        opt=--low-rate
        if [[ $name == final_rx_lr ]]; then opt=--low-only; fi
        python3 "$t/regression.py" --vectors-only --jobs 3 --output "$r/vectors" \
            --full-table "$w/$name.json" "$opt" >"$r/logs/$name-vectors.log"
    done
    python3 -c "import sys; sys.path.insert(0,'$t'); import regression as x
assert x.generate(x.LINK/'widths/final_rx_lr.json',x.SHORT,x.ROOT/'$r/vectors/final_rx_lr'/x.SHORT)"
}

regression() {
    for mode in sram22 dff; do
        for name in final_rx final_rx8 final_rx_lr wide_f1 bisect_best; do
            opts=()
            if [[ $mode == sram22 ]]; then opts=(--sram22); fi
            d=$r/reg/$mode/$name
            mkdir -p "$d/$name"
            case "$name" in
                final_rx)
                    cp -r results/link-sram2/reg_"$mode"/final_rx/{awgn*,qs*,hooks,step} "$d/$name/"
                    opts+=(--full-table "$w/$name.json");;
                wide_f1)
                    cp -r results/link-rtl/top/regression/wide_f1/awgn_9600_2_1 "$d/$name/"
                    opts+=(--quick);;
                bisect_best)
                    cp -r results/link-verify/round2/rtl/bisect_best/{awgn_9600_2_2,qs_7.5_4} "$d/$name/"
                    opts+=(--table "$w/search/qs015/bisect_best.json");;
                final_rx8|final_rx_lr)
                    cp -r "$r/vectors/$name/"* "$d/$name/"
                    opts+=(--full-table "$w/$name.json")
                    if [[ $name == final_rx8 ]]; then opts+=(--low-rate); else opts+=(--low-only); fi;;
            esac
            python3 "$t/regression.py" --reuse-vectors --jobs 1 --build-jobs 1 --output "$d" \
                "${opts[@]}" >"$r/logs/$mode-$name.log" 2>&1
        done
    done
    for suite in frontend search rake vit; do
        bash "$h/scripts/replay_rx_units.sh" "$suite" "$r/units" >"$r/logs/unit-$suite.log" 2>&1
    done
    python3 "$t/rx8_directed.py" >"$r/logs/directed.log" 2>&1
    python3 "$h/scripts/rx8_audit.py"
    model rx8_invalid invalid-model
    mkdir -p "$r/agc-smoke"
    iverilog -g2012 -Wall -I"$r/width/sram22" -I"$h/rtl" -s tb_rx8_control \
        -o "$r/agc-smoke/control.vvp" "$h"/rtl/{fx_primitives,rx_agc,rx_searcher}.sv \
        "$t/tb_rx8_control.sv" >"$r/agc-smoke/compile.log" 2>&1
    vvp "$r/agc-smoke/control.vvp" >"$r/agc-smoke/log" 2>&1
}

timing() {
    python3 "$t/rx8_controls.py"
    for name in final_rx final_rx8 final_rx_lr rx8_base no_pipe_final_rx8 no_pipe_final_rx_lr; do
        opts=()
        widths=$w/${name#no_pipe_}.json
        if [[ $name == final_rx ]]; then opts=(--reference results/link-timing/s2); fi
        if [[ $name == rx8_base ]]; then widths=$r/rx8_base.json; fi
        if [[ $name == no_pipe_* ]]; then opts=(--rtl-dir "$r/no_pipe_rtl"); fi
        python3 "$a/run.py" --mapping timing --lib-dir results/link-rx-sta-78mhz/verified/libs \
            --widths "$widths" --output "$r/$name" "${opts[@]}" >"$r/logs/$name.log" 2>&1
    done
    bash "$a/check_equiv.sh" "$r/final_rx8" "$r/equiv" 10 >"$r/logs/equiv.log" 2>&1
}

layout() {
    local cache=results/link-timing/s3
    local tools=$PWD/$cache/local
    export RX_STA_DESIGN="$PWD/$r/final_rx8" RX_STA_SDC="$PWD/$a/rx_top.sdc"
    export LD_LIBRARY_PATH="$tools/usr/lib/x86_64-linux-gnu:$tools/opt/or-tools/lib"
    export TCLLIBPATH="$tools/usr/lib/tcltk/x86_64-linux-gnu/tclreadline2.3.8"
    for run in placement placement_audit margin10; do
        d=$r/$run
        mkdir -p "$d"
        cp "$cache"/{sky130_fd_sc_hd.tlef,sky130_fd_sc_hd_merged.lef,setRC.tcl} "$d/"
        script=$PWD/$a/place.tcl
        if [[ $run == margin10 ]]; then
            sed 's/^repair_design$/repair_design -slew_margin 10/;s/-violators >/-violators -digits 6 >/' \
                "$script" >"$d/place.tcl"
            script=$PWD/$d/place.tcl
        elif [[ $run == placement_audit ]]; then
            sed -e 's/-violators >/-violators -digits 6 >/' \
                -e '/^report_design_area/i report_check_types -max_delay -min_delay -violators -digits 6 > delay.rpt' \
                "$script" | sed '0,/delay.rpt/s//before.rpt/;s/delay.rpt/after.rpt/' >"$d/place.tcl"
            script=$PWD/$d/place.tcl
        fi
        (cd "$d" && "$tools/usr/bin/openroad" -threads 1 -no_init -exit "$script") \
            >"$r/logs/${run/placement/place}.log" 2>&1
    done
    cmp "$r"/{placement,placement_audit}/placed.def
}

case "${1:-}" in
    models|vectors|regression|timing|layout) "$1";;
    summary) python3 "$t/rx8_results.py";;
    *) echo "Choose models, vectors, regression, timing, layout or summary." >&2; exit 2;;
esac
