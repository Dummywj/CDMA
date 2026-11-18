// Central macro defaults for the fixed-point RTL. Widths include sign bits.
// A synthesis or simulation command may override any macro with -DNAME=value.
`ifndef CDMA_TX_DROP
`define CDMA_TX_DROP 0
`endif
`ifndef CDMA_ADC_DROP
`define CDMA_ADC_DROP 0
`endif
`ifndef CDMA_MF_DROP
`define CDMA_MF_DROP 0
`endif
`ifndef CDMA_TX_SUM_W
`define CDMA_TX_SUM_W 5
`endif
`ifndef CDMA_TX_SUM_F
`define CDMA_TX_SUM_F 2
`endif
`ifndef CDMA_TX_PN_W
`define CDMA_TX_PN_W 11
`endif
`ifndef CDMA_TX_PN_F
`define CDMA_TX_PN_F 10
`endif
`ifndef CDMA_TX_SPREAD_W
`define CDMA_TX_SPREAD_W (9 - `CDMA_TX_DROP)
`endif
`ifndef CDMA_TX_SPREAD_F
`define CDMA_TX_SPREAD_F (6 - `CDMA_TX_DROP)
`endif
`ifndef CDMA_TX_COEF_W
`define CDMA_TX_COEF_W 11
`endif
`ifndef CDMA_TX_COEF_F
`define CDMA_TX_COEF_F 10
`endif
`ifndef CDMA_TX_FIR_ACC_W
`define CDMA_TX_FIR_ACC_W (20 - `CDMA_TX_DROP)
`endif
`ifndef CDMA_TX_FIR_ACC_F
`define CDMA_TX_FIR_ACC_F (16 - `CDMA_TX_DROP)
`endif
`ifndef CDMA_TX_FIR_OUT_W
`define CDMA_TX_FIR_OUT_W 10
`endif
`ifndef CDMA_TX_FIR_OUT_F
`define CDMA_TX_FIR_OUT_F 8
`endif

`ifndef CDMA_FIR_TAPS
`define CDMA_FIR_TAPS 48
`endif
`ifndef CDMA_SAMPLES_PER_CHIP
`define CDMA_SAMPLES_PER_CHIP 4
`endif
`ifndef CDMA_ADC_IN_W
`define CDMA_ADC_IN_W 40
`endif
`ifndef CDMA_ADC_IN_F
`define CDMA_ADC_IN_F 24
`endif
`ifndef CDMA_ADC_CODE_W
`define CDMA_ADC_CODE_W (5 - `CDMA_ADC_DROP)
`endif
`ifndef CDMA_ADC_CODE_F
`define CDMA_ADC_CODE_F (2 - `CDMA_ADC_DROP)
`endif
`ifndef CDMA_ADC_PHYSICAL_W
`define CDMA_ADC_PHYSICAL_W 20
`endif
`ifndef CDMA_ADC_PHYSICAL_F
`define CDMA_ADC_PHYSICAL_F 12
`endif
`ifndef CDMA_ADC_EXP_W
`define CDMA_ADC_EXP_W 6
`endif
`ifndef CDMA_AGC_DETECTOR_W
`define CDMA_AGC_DETECTOR_W 28
`endif
`ifndef CDMA_AGC_DETECTOR_F
`define CDMA_AGC_DETECTOR_F 12
`endif
`ifndef CDMA_AGC_SQUARE_W
`define CDMA_AGC_SQUARE_W 50
`endif
`ifndef CDMA_AGC_ACC_W
`define CDMA_AGC_ACC_W 52
`endif
`ifndef CDMA_AGC_SAMPLES
`define CDMA_AGC_SAMPLES 4096
`endif
`ifndef CDMA_MF_IN_W
`define CDMA_MF_IN_W (12 - `CDMA_MF_DROP)
`endif
`ifndef CDMA_MF_IN_F
`define CDMA_MF_IN_F (4 - `CDMA_MF_DROP)
`endif
`ifndef CDMA_MF_COEF_W
`define CDMA_MF_COEF_W 11
`endif
`ifndef CDMA_MF_COEF_F
`define CDMA_MF_COEF_F 10
`endif
`ifndef CDMA_MF_PRODUCT_W
`define CDMA_MF_PRODUCT_W (21 - `CDMA_MF_DROP)
`endif
`ifndef CDMA_MF_PRODUCT_F
`define CDMA_MF_PRODUCT_F (14 - `CDMA_MF_DROP)
`endif
`ifndef CDMA_MF_ACC_W
`define CDMA_MF_ACC_W (24 - `CDMA_MF_DROP)
`endif
`ifndef CDMA_MF_ACC_F
`define CDMA_MF_ACC_F (14 - `CDMA_MF_DROP)
`endif
`ifndef CDMA_MF_OUT_W
`define CDMA_MF_OUT_W (12 - `CDMA_MF_DROP)
`endif
`ifndef CDMA_MF_OUT_F
`define CDMA_MF_OUT_F (4 - `CDMA_MF_DROP)
`endif
