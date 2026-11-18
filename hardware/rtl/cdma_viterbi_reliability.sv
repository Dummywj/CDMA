`include "cdma_viterbi_widths.svh"

// Convert a signed fixed-point soft sample to unsigned Viterbi confidence.
// Positive samples favor zero. MATLAB uses floor(x + 0.5), including ties.
module cdma_viterbi_reliability #(
  parameter int SOFT_W = `CDMA_SOFT_W,
  parameter int SOFT_F = `CDMA_VITERBI_SOFT_F,
  parameter int Q = `CDMA_VITERBI_Q,
  parameter int SCALE_EXP = `CDMA_VITERBI_SCALE_EXP
) (
  input  logic signed [SOFT_W-1:0] soft_sample,
  output logic [Q-1:0]              reliability,
  output logic                     clipped
);
  localparam int DROP = SOFT_F - SCALE_EXP;
  localparam int LEFT_SHIFT = DROP < 0 ? -DROP : 0;
  localparam int SOFT_EXT_W = SOFT_W + LEFT_SHIFT + 1;
  localparam int CALC_W = (SOFT_EXT_W > Q + 1 ? SOFT_EXT_W : Q + 1) + 1;
  localparam logic signed [CALC_W-1:0] MIDPOINT = CALC_W'(1) << (Q - 1);
  localparam logic signed [CALC_W-1:0] LIMIT = (CALC_W'(1) << Q) - 1;

  logic signed [CALC_W-1:0] negated_sample, scaled_sample, rounded;
  assign negated_sample = -(CALC_W'(soft_sample));
  if (DROP >= 0) begin : g_right_shift
    assign scaled_sample = negated_sample >>> DROP;
  end else begin : g_left_shift
    assign scaled_sample = negated_sample <<< LEFT_SHIFT;
  end

  // Adding the rounding half to (2**Q - 1)/2 gives the integer midpoint.
  assign rounded = MIDPOINT + scaled_sample;
  assign clipped = rounded < 0 || rounded > LIMIT;
  assign reliability = (rounded < 0) ? '0 : (rounded > LIMIT) ? '1 : rounded[Q-1:0];
endmodule
