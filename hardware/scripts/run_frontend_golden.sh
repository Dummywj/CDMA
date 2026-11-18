#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo"
out="${1:-$repo/results/rtl/frontend}"
tx_drop="${TX_DROP:-0}"
mf_drop="${MF_DROP:-0}"
adc_drop="${ADC_DROP:-0}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
mkdir -p "$out/vectors"

CDMA_FRONTEND_VECTOR_DIR="$out/vectors" CDMA_FRONTEND_TX_DROP="$tx_drop" CDMA_FRONTEND_MF_DROP="$mf_drop" \
CDMA_FRONTEND_ADC_DROP="$adc_drop" \
  matlab -batch "addpath('matlab/fixed'); export_frontend_rtl_golden(getenv('CDMA_FRONTEND_VECTOR_DIR'), str2double(getenv('CDMA_FRONTEND_TX_DROP')), str2double(getenv('CDMA_FRONTEND_MF_DROP')), str2double(getenv('CDMA_FRONTEND_ADC_DROP')))" \
  | tee "$out/matlab.log"

verilator --binary --timing -j "${VERILATOR_JOBS:-4}" -Wno-TIMESCALEMOD \
  --Mdir "$out/obj_dir" -Ihardware/rtl "-GEXTERNAL_SCRATCH=1'b${EXTERNAL_SCRATCH:-0}" \
  "-DCDMA_TX_DROP=$tx_drop" "-DCDMA_MF_DROP=$mf_drop" "-DCDMA_ADC_DROP=$adc_drop" --top-module tb_frontend_golden \
  hardware/rtl/cdma_fx_math.sv hardware/rtl/cdma_channel_sum.sv \
  hardware/rtl/cdma_complex_mul.sv hardware/rtl/cdma_fir_complex.sv \
  hardware/rtl/cdma_stage1_core.sv hardware/rtl/cdma_frontend.sv \
  hardware/tb/tb_frontend_golden.sv > "$out/compile.log" 2>&1

"$out/obj_dir/Vtb_frontend_golden" "+vectors=$out/vectors" | tee "$out/sim.log"
