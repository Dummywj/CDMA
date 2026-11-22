#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0

cd "$(dirname "$0")/../../../.."
tb=hardware/link/tb/searcher
rtl=hardware/link/rtl
scripts=hardware/link/scripts
wide=hardware/link/widths/wide_f1.json
out=results/link-rtl/searcher
reuse=0
if [[ ${1:-} == --reuse-vectors ]]; then
    reuse=1
    shift
fi
if (( $# > 1 )); then
    echo "Usage: $0 [--reuse-vectors] [output-dir]" >&2
    exit 2
fi
out=${1:-$out}
mkdir -p "$out"
out=$(realpath "$out")
sources=("$rtl/fx_primitives.sv" "$rtl/rx_searcher.sv" "$tb/tb_rx_searcher.sv")
lib=${SKY130_LIB:-/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib}
pids=()

start_matlab() {
    local width=$1 target=$2 suite=$3
    mkdir -p "$target"
    MATLAB_SEARCH_WIDTH=$width MATLAB_SEARCH_OUT=$target MATLAB_SEARCH_SUITE=$suite \
        matlab -singleCompThread -batch \
        "addpath('matlab/link_fx','$tb'); generate_searcher_vectors(getenv('MATLAB_SEARCH_WIDTH'), getenv('MATLAB_SEARCH_OUT'), getenv('MATLAB_SEARCH_SUITE'))" \
        > "$target/matlab.log" 2>&1 &
    pids+=("$!")
}

wait_matlab() {
    local pid status=0
    for pid in "${pids[@]}"; do
        wait "$pid" || status=1
    done
    pids=()
    if (( status != 0 )); then
        echo "MATLAB vector generation failed. See $out/*/matlab.log." >&2
        exit 1
    fi
}

build() {
    local target=$1 table=$2
    mkdir -p "$target"
    python3 "$scripts/gen_width_pkg.py" "$table" -o "$target/link_width_pkg.svh"
    verilator --binary --timing -j 2 --top-module tb_rx_searcher \
        "-I$target" "-I$rtl" --Mdir "$target/obj" "${sources[@]}" > "$target/build.log" 2>&1
}

compare() {
    local target=$1 case_name=$2
    "$target/obj/Vtb_rx_searcher" "+vectors=$target/$case_name" | tee "$target/$case_name.sim.log"
    sed -nE "s/^PASS .* decisions=([0-9]+) energies=([0-9]+) mismatches=([0-9]+)$/$(basename "$target"),$case_name,\1,\2,\3/p" \
        "$target/$case_name.sim.log" >> "$out/summary.csv"
}

python3 "$scripts/gen_random_widths.py" --out-dir "$out/tables" --count 5 --tight-count 2 \
    --seed 20261120 --prefix searcher

if (( ! reuse )); then
    free -g
    start_matlab "$wide" "$out/wide" wide
    start_matlab "$wide" "$out/smoke" short
    start_matlab "$out/tables/searcher_01.json" "$out/narrow_01" narrow
    wait_matlab
    for number in 02 03 04; do
        start_matlab "$out/tables/searcher_$number.json" "$out/narrow_$number" narrow
    done
    wait_matlab
    start_matlab "$out/tables/searcher_05.json" "$out/narrow_05" narrow
    wait_matlab
fi

printf '%s\n' 'table,case,decisions,energy_pairs,mismatches' > "$out/summary.csv"
build "$out/wide" "$wide"
for case_name in awgn qs directed; do
    compare "$out/wide" "$case_name"
done
for number in 01 02 03 04 05; do
    build "$out/narrow_$number" "$out/tables/searcher_$number.json"
    compare "$out/narrow_$number" awgn
    compare "$out/narrow_$number" qs
done

iverilog -g2012 -I"$out/wide" -I"$rtl" -s tb_rx_searcher \
    -Ptb_rx_searcher.COH_LOG2=6 -Ptb_rx_searcher.SEGMENTS=3 \
    -o "$out/smoke/run.vvp" "${sources[@]}"
vvp "$out/smoke/run.vvp" "+vectors=$out/smoke/directed" | tee "$out/smoke/iverilog.log"

if vvp "$out/smoke/run.vvp" "+vectors=$out/smoke/directed" +perturb > "$out/smoke/negative.log" 2>&1; then
    echo 'One-LSB negative test unexpectedly passed' >&2
    exit 1
fi
rg -q 'energy mismatch frame=1 delay=0' "$out/smoke/negative.log"

yosys -Q -T -p "read_verilog -sv -I\"$out/wide\" -I$rtl $rtl/fx_primitives.sv $rtl/rx_searcher.sv; hierarchy -check -top rx_searcher; synth -flatten -top rx_searcher; dfflibmap -liberty \"$lib\"; abc -fast -liberty \"$lib\"; opt_clean; stat -liberty \"$lib\"" > "$out/area.log"
rg 'Chip area for module' "$out/area.log"
cat "$out/summary.csv"
