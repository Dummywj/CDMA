`include "cdma_widths.svh"
`include "cdma_rx_widths.svh"

// Chips arrive in Walsh order for one finger, followed by the same symbol
// at the other finger's delay. Quantize the Walsh sign change before the sum.
module cdma_rake_despreader #(
  parameter int SAMPLE_W = `CDMA_MF_OUT_W,
  parameter int SAMPLE_F = `CDMA_MF_OUT_F,
  parameter int ACC_W = `CDMA_RAKE_ACC_W,
  parameter int SYMBOL_W = `CDMA_RAKE_SYMBOL_W,
  parameter int AMPLITUDE_COEF = 1
) (
  input  logic clk, rst,
  input  logic chip_valid, chip_last, finger_id,
  input  logic walsh_negative,
  input  logic signed [SAMPLE_W-1:0] sample_re, sample_im,
  input  logic pn_negative_re, pn_negative_im,
  output logic symbol_valid, symbol_finger,
  output logic signed [SYMBOL_W-1:0] symbol_re, symbol_im
);
  localparam int PILOT_DROP = `CDMA_PILOT_DROP;
  localparam int RAKE_DROP = `CDMA_RAKE_DROP;
  localparam int FINGER_DROP = PILOT_DROP < RAKE_DROP ? PILOT_DROP : RAKE_DROP;
  localparam int PRODUCT_W = 13 - RAKE_DROP;
  localparam int PRODUCT_F = 4 - RAKE_DROP;
  localparam int AVERAGE_W = 10 - RAKE_DROP;
  localparam int AVERAGE_SHIFT = 6;
  logic signed [PRODUCT_W-1:0] product_re, product_im, walsh_re, walsh_im;
  logic signed [PRODUCT_W:0] walsh_raw_re, walsh_raw_im;
  logic signed [ACC_W-1:0] acc_re, acc_im, next_re, next_im;
  logic signed [AVERAGE_W-1:0] average_re, average_im;
  logic signed [SYMBOL_W-1:0] normalized_re, normalized_im;

  cdma_rx_despread #(
    .SAMPLE_W(SAMPLE_W), .SAMPLE_F(SAMPLE_F), .INPUT_W(12-FINGER_DROP), .INPUT_F(4-FINGER_DROP),
    .PN_F(8-FINGER_DROP), .PRODUCT_W(PRODUCT_W), .PRODUCT_F(PRODUCT_F)
  ) despread (
    .sample_re(sample_re), .sample_im(sample_im),
    .pn_negative_re(pn_negative_re), .pn_negative_im(pn_negative_im),
    .product_re(product_re), .product_im(product_im)
  );

  assign walsh_raw_re = walsh_negative ? -((PRODUCT_W+1)'(product_re)) : (PRODUCT_W+1)'(product_re);
  assign walsh_raw_im = walsh_negative ? -((PRODUCT_W+1)'(product_im)) : (PRODUCT_W+1)'(product_im);
  cdma_quantize #(.IN_W(PRODUCT_W+1), .OUT_W(PRODUCT_W)) q_walsh_re (
    .din(walsh_raw_re), .dout(walsh_re), .saturated()
  );
  cdma_quantize #(.IN_W(PRODUCT_W+1), .OUT_W(PRODUCT_W)) q_walsh_im (
    .din(walsh_raw_im), .dout(walsh_im), .saturated()
  );
  cdma_rx_add #(.IN_W(PRODUCT_W), .ACC_W(ACC_W), .IN_F(PRODUCT_F), .ACC_F(PRODUCT_F)) accumulate_re (
    .accum(acc_re), .term(walsh_re), .next_accum(next_re)
  );
  cdma_rx_add #(.IN_W(PRODUCT_W), .ACC_W(ACC_W), .IN_F(PRODUCT_F), .ACC_F(PRODUCT_F)) accumulate_im (
    .accum(acc_im), .term(walsh_im), .next_accum(next_im)
  );
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(AVERAGE_W), .DROP(AVERAGE_SHIFT)) average_real (
    .din(next_re), .dout(average_re), .saturated()
  );
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(AVERAGE_W), .DROP(AVERAGE_SHIFT)) average_imag (
    .din(next_im), .dout(average_im), .saturated()
  );
  cdma_rx_scale #(
    .IN_W(AVERAGE_W), .IN_F(PRODUCT_F), .COEF_W(2), .COEF_F(0), .COEF(AMPLITUDE_COEF),
    .OUT_W(SYMBOL_W), .OUT_F(PRODUCT_F)
  ) normalize_re (.din(average_re), .dout(normalized_re));
  cdma_rx_scale #(
    .IN_W(AVERAGE_W), .IN_F(PRODUCT_F), .COEF_W(2), .COEF_F(0), .COEF(AMPLITUDE_COEF),
    .OUT_W(SYMBOL_W), .OUT_F(PRODUCT_F)
  ) normalize_im (.din(average_im), .dout(normalized_im));

  always_ff @(posedge clk) begin
    if (rst) begin
      acc_re <= '0;
      acc_im <= '0;
      symbol_valid <= 1'b0;
      symbol_finger <= 1'b0;
      symbol_re <= '0;
      symbol_im <= '0;
    end else begin
      symbol_valid <= chip_valid && chip_last;
      if (chip_valid) begin
        acc_re <= chip_last ? '0 : next_re;
        acc_im <= chip_last ? '0 : next_im;
        if (chip_last) begin
          symbol_finger <= finger_id;
          symbol_re <= normalized_re;
          symbol_im <= normalized_im;
        end
      end
    end
  end
endmodule

module cdma_rake_combiner #(
  parameter int SYMBOL_W = `CDMA_RAKE_SYMBOL_W,
  parameter int PILOT_W = `CDMA_PILOT_OUT_W,
  parameter int H_W = `CDMA_RAKE_H_W,
  parameter int COMBINE_W = `CDMA_RAKE_OUT_W,
  parameter int SOFT_W = `CDMA_SOFT_W
) (
  input  logic signed [SYMBOL_W-1:0] z0_re, z0_im, z1_re, z1_im,
  input  logic signed [PILOT_W-1:0] h0_re, h0_im, h1_re, h1_im,
  output logic signed [SOFT_W-1:0] soft_out
);
  localparam int SYMBOL_F = 4 - `CDMA_RAKE_DROP;
  localparam int PILOT_F = 4 - `CDMA_PILOT_DROP;
  localparam int H_F = 6 - `CDMA_RAKE_DROP;
  localparam int WEIGHT_W = 10 - `CDMA_RAKE_DROP;
  localparam int WEIGHT_F = SYMBOL_F;
  localparam int SOFT_F = `CDMA_SOFT_F;
  logic signed [H_W-1:0] h_re [0:1], h_im [0:1];
  logic signed [PILOT_W-1:0] pilot_re [0:1], pilot_im [0:1];
  logic signed [SYMBOL_W-1:0] z_re [0:1], z_im [0:1];
  logic signed [SYMBOL_W+H_W-1:0] real_product [0:1], imag_product [0:1];
  logic signed [SYMBOL_W+H_W:0] raw_weight [0:1];
  logic signed [WEIGHT_W-1:0] weighted [0:1];
  logic signed [COMBINE_W-1:0] first, combined;

  assign pilot_re[0] = h0_re;
  assign pilot_im[0] = h0_im;
  assign pilot_re[1] = h1_re;
  assign pilot_im[1] = h1_im;
  assign z_re[0] = z0_re;
  assign z_im[0] = z0_im;
  assign z_re[1] = z1_re;
  assign z_im[1] = z1_im;

  for (genvar finger = 0; finger < 2; finger = finger+1) begin : weight
    cdma_quantize #(.IN_W(PILOT_W), .OUT_W(H_W), .DROP(PILOT_F-H_F)) q_h_re (
      .din(pilot_re[finger]), .dout(h_re[finger]), .saturated()
    );
    cdma_quantize #(.IN_W(PILOT_W), .OUT_W(H_W), .DROP(PILOT_F-H_F)) q_h_im (
      .din(pilot_im[finger]), .dout(h_im[finger]), .saturated()
    );
    // The real part of z*conj(h) is zr*hr + zi*hi. MATLAB drops the
    // imaginary part after independent component quantization.
    assign real_product[finger] = z_re[finger] * h_re[finger];
    assign imag_product[finger] = z_im[finger] * h_im[finger];
    assign raw_weight[finger] = (SYMBOL_W+H_W+1)'(real_product[finger]) +
                                (SYMBOL_W+H_W+1)'(imag_product[finger]);
    cdma_quantize #(.IN_W(SYMBOL_W+H_W+1), .OUT_W(WEIGHT_W), .DROP(SYMBOL_F+H_F-WEIGHT_F)) q_weight (
      .din(raw_weight[finger]), .dout(weighted[finger]), .saturated()
    );
  end

  cdma_quantize #(.IN_W(WEIGHT_W), .OUT_W(COMBINE_W)) q_first (
    .din(weighted[0]), .dout(first), .saturated()
  );
  cdma_rx_add #(.IN_W(WEIGHT_W), .ACC_W(COMBINE_W), .IN_F(WEIGHT_F), .ACC_F(WEIGHT_F)) add_second (
    .accum(first), .term(weighted[1]), .next_accum(combined)
  );
  cdma_quantize #(.IN_W(COMBINE_W), .OUT_W(SOFT_W), .DROP(WEIGHT_F-SOFT_F)) q_soft (
    .din(combined), .dout(soft_out), .saturated()
  );
endmodule
