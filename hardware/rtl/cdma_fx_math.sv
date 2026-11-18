// Signed quantizer with MATLAB round-half-toward-positive-infinity and saturation.
module cdma_quantize #(
  parameter int IN_W = 32,
  parameter int OUT_W = 16,
  parameter int DROP = 0
) (
  input  logic signed [IN_W-1:0]  din,
  output logic signed [OUT_W-1:0] dout,
  output logic                    saturated
);
  localparam int SHIFTED_W = IN_W + ((DROP < 0) ? -DROP : 0);
  localparam int WORK_W = (SHIFTED_W > OUT_W) ? SHIFTED_W : OUT_W;
  logic signed [WORK_W-1:0] extended_in, rounded;

  assign extended_in = WORK_W'(din);
  generate
    if (DROP > IN_W) begin : g_underflow
      assign rounded = '0;
    end else if (DROP > 0) begin : g_reduce_fraction
      assign rounded = (extended_in >>> DROP) + $signed({{(WORK_W-1){1'b0}}, din[DROP-1]});
    end else begin : g_increase_fraction
      assign rounded = extended_in <<< -DROP;
    end
  endgenerate

  cdma_saturate #(.IN_W(WORK_W), .OUT_W(OUT_W)) u_limit (
    .din(rounded), .dout, .saturated
  );
endmodule

// The configured work width covers every permitted left shift.
module cdma_dynamic_quantize #(
  parameter int IN_W = 32,
  parameter int OUT_W = 16,
  parameter int SHIFT_W = 7,
  parameter int MAX_LEFT = 16
) (
  input  logic signed [IN_W-1:0] din,
  input  logic signed [SHIFT_W-1:0] drop,
  output logic signed [OUT_W-1:0] dout,
  output logic saturated
);
  localparam int SHIFTED_W = IN_W + MAX_LEFT;
  localparam int WORK_W = (SHIFTED_W > OUT_W) ? SHIFTED_W : OUT_W;
  logic signed [WORK_W-1:0] extended_in, rounded;
  logic [SHIFT_W-1:0] right_shift, round_shift;
  logic signed [WORK_W-1:0] round_word;

  assign extended_in = WORK_W'(din);
  assign right_shift = $unsigned(drop);
  assign round_shift = right_shift - 1'b1;
  assign round_word = extended_in >>> round_shift;
  assign rounded = (drop < 0) ? extended_in <<< $unsigned(-drop) :
                   (drop == 0) ? extended_in :
                   (extended_in >>> right_shift) + $signed({{(WORK_W-1){1'b0}}, round_word[0]});

  cdma_saturate #(.IN_W(WORK_W), .OUT_W(OUT_W)) u_limit (
    .din(rounded), .dout, .saturated
  );
endmodule

module cdma_saturate #(
  parameter int IN_W = 32,
  parameter int OUT_W = 16
) (
  input logic signed [IN_W-1:0] din,
  output logic signed [OUT_W-1:0] dout,
  output logic saturated
);
  generate
    if (IN_W <= OUT_W) begin : g_extend
      assign dout = OUT_W'(din);
      assign saturated = 1'b0;
    end else begin : g_limit
      localparam logic signed [OUT_W-1:0] MAX_OUT = {1'b0, {(OUT_W-1){1'b1}}};
      localparam logic signed [OUT_W-1:0] MIN_OUT = {1'b1, {(OUT_W-1){1'b0}}};
      logic above_max, below_min;

      assign above_max = din > IN_W'(MAX_OUT);
      assign below_min = din < IN_W'(MIN_OUT);
      assign dout = above_max ? MAX_OUT : below_min ? MIN_OUT : din[OUT_W-1:0];
      assign saturated = above_max | below_min;
    end
  endgenerate
endmodule

module cdma_sat_add #(
  parameter int IN_W = 16,
  parameter int OUT_W = IN_W
) (
  input  logic signed [IN_W-1:0]  a,
  input  logic signed [IN_W-1:0]  b,
  output logic signed [OUT_W-1:0] y,
  output logic                    saturated
);
  localparam int SUM_W = IN_W + 1;
  logic signed [SUM_W-1:0] sum;

  assign sum = SUM_W'(a) + SUM_W'(b);
  cdma_saturate #(.IN_W(SUM_W), .OUT_W(OUT_W)) u_limit (
    .din(sum), .dout(y), .saturated
  );
endmodule
