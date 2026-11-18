`ifndef CDMA_RX_WIDTHS_SVH
`define CDMA_RX_WIDTHS_SVH

// Phase 6 selected preset. Widths include the sign. Stage precision
// changes retain integer bits and match fixed_quant_config('selected').
`ifndef CDMA_SEARCH_DROP
`define CDMA_SEARCH_DROP 0
`endif
`ifndef CDMA_PILOT_DROP
`define CDMA_PILOT_DROP 0
`endif
`ifndef CDMA_RAKE_DROP
`define CDMA_RAKE_DROP 0
`endif
`ifndef CDMA_SOFT_F
`define CDMA_SOFT_F 8
`endif
`ifndef CDMA_SEARCH_COHERENT_W
`define CDMA_SEARCH_COHERENT_W (17 - `CDMA_SEARCH_DROP)
`endif
`ifndef CDMA_SEARCH_ACC_W
`define CDMA_SEARCH_ACC_W (17 - 2 * `CDMA_SEARCH_DROP)
`endif
`ifndef CDMA_PILOT_PRODUCT_W
`define CDMA_PILOT_PRODUCT_W (13 - `CDMA_PILOT_DROP)
`endif
`ifndef CDMA_PILOT_ACC_W
`define CDMA_PILOT_ACC_W (22 - `CDMA_PILOT_DROP)
`endif
`ifndef CDMA_PILOT_OUT_W
`define CDMA_PILOT_OUT_W (7 - `CDMA_PILOT_DROP)
`endif
`ifndef CDMA_RAKE_SYMBOL_W
`define CDMA_RAKE_SYMBOL_W (10 - `CDMA_RAKE_DROP)
`endif
`ifndef CDMA_RAKE_H_W
`define CDMA_RAKE_H_W (9 - `CDMA_RAKE_DROP)
`endif
`ifndef CDMA_RAKE_ACC_W
`define CDMA_RAKE_ACC_W (16 - `CDMA_RAKE_DROP)
`endif
`ifndef CDMA_RAKE_OUT_W
`define CDMA_RAKE_OUT_W (11 - `CDMA_RAKE_DROP)
`endif
`ifndef CDMA_SOFT_W
`define CDMA_SOFT_W (6 + `CDMA_SOFT_F)
`endif

`endif
