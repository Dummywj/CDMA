`ifndef CDMA_VITERBI_WIDTHS_SVH
`define CDMA_VITERBI_WIDTHS_SVH

// Phase 6 selected format. The reliability scale is 2**CDMA_VITERBI_SCALE_EXP.
`include "cdma_rx_widths.svh"
`ifndef CDMA_VITERBI_SOFT_F
`define CDMA_VITERBI_SOFT_F `CDMA_SOFT_F
`endif
`ifndef CDMA_VITERBI_ACS_W
`define CDMA_VITERBI_ACS_W 13
`endif
`ifndef CDMA_VITERBI_Q
`define CDMA_VITERBI_Q 8
`endif
`ifndef CDMA_VITERBI_SCALE_EXP
`define CDMA_VITERBI_SCALE_EXP (Q - 3)
`endif
`ifndef CDMA_VITERBI_BRANCH_W
`define CDMA_VITERBI_BRANCH_W (Q + 1)
`endif

`endif
