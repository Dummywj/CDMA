// Align the input to the accumulator's binary point before adding, using
// enough guard bits to represent the rounded input and the full sum.
module cdma_rx_add #(
  parameter int IN_W = 13,
  parameter int ACC_W = 16,
  parameter int IN_F = 4,
  parameter int ACC_F = 4
) (
  input  logic signed [ACC_W-1:0] accum,
  input  logic signed [IN_W-1:0]  term,
  output logic signed [ACC_W-1:0] next_accum
);
  localparam int EXTRA_BITS = ACC_F > IN_F ? ACC_F - IN_F : 0;
  localparam int TERM_W = IN_W + EXTRA_BITS + 1;
  localparam int SUM_W = (ACC_W > TERM_W ? ACC_W : TERM_W) + 1;
  logic signed [TERM_W-1:0] aligned;
  logic signed [SUM_W-1:0] sum;

  cdma_quantize #(.IN_W(IN_W), .OUT_W(TERM_W), .DROP(IN_F-ACC_F)) align (
    .din(term), .dout(aligned), .saturated()
  );
  assign sum = SUM_W'(accum) + SUM_W'(aligned);
  cdma_quantize #(.IN_W(SUM_W), .OUT_W(ACC_W)) clamp_sum (
    .din(sum), .dout(next_accum), .saturated()
  );
endmodule

// PN inputs are signs of the conjugated reference. The magnitudes are
// the separately quantized 1/sqrt(2) from each MATLAB PN format.
module cdma_rx_despread #(
  parameter int SAMPLE_W = 12,
  parameter int SAMPLE_F = 4,
  parameter int INPUT_W = 12,
  parameter int INPUT_F = 4,
  parameter int PN_F = 8,
  parameter int PN_MAGNITUDE = (23170 + (1 << (14-PN_F))) >> (15-PN_F),
  parameter int PRODUCT_W = 13,
  parameter int PRODUCT_F = 4
) (
  input  logic signed [SAMPLE_W-1:0] sample_re, sample_im,
  input  logic pn_negative_re, pn_negative_im,
  output logic signed [PRODUCT_W-1:0] product_re, product_im
);
  localparam int PN_W = PN_F + 1;
  logic signed [INPUT_W-1:0] input_re, input_im;
  logic signed [PN_W-1:0] pn_re, pn_im;

  assign pn_re = pn_negative_re ? -PN_W'(PN_MAGNITUDE) : PN_W'(PN_MAGNITUDE);
  assign pn_im = pn_negative_im ? -PN_W'(PN_MAGNITUDE) : PN_W'(PN_MAGNITUDE);
  cdma_quantize #(.IN_W(SAMPLE_W), .OUT_W(INPUT_W), .DROP(SAMPLE_F-INPUT_F)) q_re (
    .din(sample_re), .dout(input_re), .saturated()
  );
  cdma_quantize #(.IN_W(SAMPLE_W), .OUT_W(INPUT_W), .DROP(SAMPLE_F-INPUT_F)) q_im (
    .din(sample_im), .dout(input_im), .saturated()
  );
  cdma_complex_mul #(
    .A_W(INPUT_W), .A_F(INPUT_F), .B_W(PN_W), .B_F(PN_F),
    .OUT_W(PRODUCT_W), .OUT_F(PRODUCT_F)
  ) despread (
    .a_re(input_re), .a_im(input_im), .b_re(pn_re), .b_im(pn_im),
    .y_re(product_re), .y_im(product_im), .saturated()
  );
endmodule

// Apply a real fixed-point coefficient to one I or Q component.
module cdma_rx_scale #(
  parameter int IN_W = 14,
  parameter int IN_F = 12,
  parameter int COEF_W = 10,
  parameter int COEF_F = 8,
  parameter int COEF = 341,
  parameter int OUT_W = 7,
  parameter int OUT_F = 4
) (
  input  logic signed [IN_W-1:0] din,
  output logic signed [OUT_W-1:0] dout
);
  localparam int PROD_W = IN_W + COEF_W;
  localparam logic signed [COEF_W-1:0] COEFFICIENT = COEF_W'(COEF);
  logic signed [PROD_W-1:0] product;
  assign product = din * COEFFICIENT;
  cdma_quantize #(.IN_W(PROD_W), .OUT_W(OUT_W), .DROP(IN_F+COEF_F-OUT_F)) q (
    .din(product), .dout(dout), .saturated()
  );
endmodule
