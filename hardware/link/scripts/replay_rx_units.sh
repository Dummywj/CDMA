#!/usr/bin/env bash
# Replay the cached unit vectors from the repository root, without MATLAB.
set -euo pipefail
ulimit -c 0
r=${2:-results/link-timing/units}
old=results/link-rtl
rtl=hardware/link/rtl
tb=hardware/link/tb
mkdir -p "$r"
build_unit() {
  local unit=$1
  local vectors=$2
  shift 2
  dir=$r/$unit/$(basename "$vectors")
  mkdir -p "$dir"
  cp "$vectors/link_width_pkg.svh" "$dir/"
  sim=$dir/obj/V$unit
  src=(-I"$dir" -I"$rtl" "$@")
  verilator --binary --timing --timescale 1ns/1ns -j 1 --top-module "$unit" --Mdir "$dir/obj" "${src[@]}" > "$dir/build.log" 2>&1
}
check_negative() {
  local signature=$1
  shift
  if "$@" > "$dir/negative.log" 2>&1; then exit 1; fi
  grep -F "$signature" "$dir/negative.log"
}
case ${1:-} in
frontend)
for v in $old/frontend/{wide_f1,frontend_narrow_0?}; do
  build_unit tb_frontend "$v" $rtl/{fx_primitives,rx_agc,rx_mf,rx_pn_gen,rx_delay_buf}.sv "$tb/frontend/tb_frontend.sv"
  for c in awgn qs directed; do
    opts=()
    if [ "$c" = awgn ]; then opts=("+pn=$v/pn.txt"); fi
    "$sim" "+case=$v/$c" "${opts[@]}" | tee "$dir/$c.log"
  done
  if [[ $v == */wide_f1 ]]; then
    check_negative 'MF mismatch sample 0' "$sim" "+case=$v/awgn" +corrupt_mf
    iverilog -g2012 -s tb_frontend -o "$dir/cross.vvp" "${src[@]}"
    vvp "$dir/cross.vvp" "+case=$v/awgn" "+pn=$v/pn.txt" +short | tee "$dir/cross.log"
  fi
done ;;
search)
for v in $old/searcher/{wide,narrow_0?}; do
  build_unit tb_rx_searcher "$v" $rtl/{fx_primitives,rx_searcher}.sv "$tb/searcher/tb_rx_searcher.sv"
  for c in awgn qs directed; do
    if [ -e "$v/$c.meta" ]; then "$sim" "+vectors=$v/$c" | tee "$dir/$c.log"; fi
  done
  if [[ $v == */wide ]]; then
    iverilog -g2012 -s tb_rx_searcher -Ptb_rx_searcher.COH_LOG2=6 -Ptb_rx_searcher.SEGMENTS=3 -o "$dir/cross.vvp" "${src[@]}"
    vvp "$dir/cross.vvp" "+vectors=$old/searcher/smoke/directed" | tee "$dir/cross.log"
    check_negative 'energy mismatch frame=1 delay=0' vvp "$dir/cross.vvp" "+vectors=$old/searcher/smoke/directed" +perturb
  fi
done ;;
rake)
for v in results/link-sram2/rake_unit/table-1-final_rx $old/rake/table-?-*; do
  build_unit tb_rake "$v" $rtl/{fx_primitives,rx_fingers,rx_pilot_ma,rx_mrc_deint}.sv "$tb/rake/tb_rake.sv"
  for c in "$v"/{awgn,qs}-*; do
    if [ -d "$c" ]; then "$sim" "+vectors=$c" | tee "$dir/$(basename "$c").log"; fi
  done
  if [[ $v == */table-1-* ]]; then
    awgn=("$v"/awgn-*)
    check_negative 'mrc mismatch sample=0 lane=0' "$sim" "+vectors=${awgn[0]}" +perturb
  fi
done ;;
vit)
for v in results/link-sram2/vit_unit $old/viterbi/final/{wide_f1,random_0?}; do
  opts=()
  if [[ $v == */vit_unit ]]; then opts=(-DLINK_SRAM22); fi
  build_unit tb_rx_viterbi "$v" "${opts[@]}" "$tb/viterbi/tb_rx_viterbi.sv" "$rtl/rx_viterbi.sv"
  "$sim" "+vectors=$v/frames.txt" | tee "$dir/verilator.log"
  if [[ $v != */random* ]]; then
    iverilog -g2012 -s tb_rx_viterbi -o "$dir/cross.vvp" "${src[@]}"
    vvp "$dir/cross.vvp" "+vectors=$v/frames.txt" | tee "$dir/cross.log"
    check_negative 'vit.soft[0]' "$sim" "+vectors=$v/frames.txt" +inject-error
  fi
done ;;
*)
  echo "Usage: $0 frontend|search|rake|vit [output-directory]" >&2
  exit 2 ;;
esac
echo PASSED
