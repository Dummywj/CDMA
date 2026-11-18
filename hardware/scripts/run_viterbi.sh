#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
cd "$repo_root"

iverilog -g2012 -I hardware/rtl -s tb_viterbi -o "$build_dir/test.vvp" \
    hardware/rtl/cdma_viterbi_reliability.sv hardware/rtl/cdma_viterbi_decoder.sv \
    hardware/tb/tb_viterbi.sv
vvp "$build_dir/test.vvp"
