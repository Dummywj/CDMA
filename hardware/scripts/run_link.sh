#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
variant=${VARIANT:-baseline}
vectors=${VECTORS:-results/hardware/link}
build="results/hardware/link-build/$variant"
mkdir -p "$build"
read -ra defs <<< "${SV_DEFINES:-}"
flags=()
for d in "${defs[@]}"; do flags+=("-D$d"); done
verilator --binary -j 3 --timing -Wno-fatal -Ihardware/rtl --top-module tb_receiver \
    "${flags[@]}" --Mdir "$build" hardware/tb/link/tb_receiver.sv hardware/rtl/*.sv >"$build/build.log" 2>&1
for channel in C D; do
    "$build/Vtb_receiver" "+VECTORS=$vectors/$channel" | tee "$build/$channel.log"
done
