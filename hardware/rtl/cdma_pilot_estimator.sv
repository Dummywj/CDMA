`include "cdma_widths.svh"
`include "cdma_rx_widths.svh"

// One batch-length pilot correlation per selected delay.
module cdma_pilot_estimator #(
  parameter int SAMPLE_W = `CDMA_MF_OUT_W,
  parameter int SAMPLE_F = `CDMA_MF_OUT_F,
  parameter int PRODUCT_W = `CDMA_PILOT_PRODUCT_W,
  parameter int ACC_W = `CDMA_PILOT_ACC_W,
  parameter int OUT_W = `CDMA_PILOT_OUT_W,
  parameter int PILOT_COEF = ((4 << (8-`CDMA_PILOT_DROP)) + 1)/3
) (
  input  logic clk, rst,
  input  logic chip_valid, finger_last, finger_id,
  input  logic signed [SAMPLE_W-1:0] sample_re, sample_im,
  input  logic pn_negative_re, pn_negative_im,
  output logic h_valid,
  output logic signed [OUT_W-1:0] h0_re, h0_im, h1_re, h1_im
);
  localparam int PILOT_DROP = `CDMA_PILOT_DROP;
  localparam int RAKE_DROP = `CDMA_RAKE_DROP;
  localparam int FINGER_DROP = PILOT_DROP < RAKE_DROP ? PILOT_DROP : RAKE_DROP;
  localparam int PRODUCT_F = 4 - PILOT_DROP;
  localparam int SCALED_W = 14 - PILOT_DROP;
  localparam int SCALED_F = 12 - PILOT_DROP;
  logic signed [PRODUCT_W-1:0] product_re, product_im;
  logic signed [ACC_W-1:0] acc_re, acc_im, next_re, next_im;
  logic signed [SCALED_W-1:0] scaled_re, scaled_im;
  logic signed [OUT_W-1:0] estimate_re, estimate_im;

  cdma_rx_despread #(
    .SAMPLE_W(SAMPLE_W), .SAMPLE_F(SAMPLE_F), .INPUT_W(12-FINGER_DROP), .INPUT_F(4-FINGER_DROP),
    .PN_F(8-FINGER_DROP), .PRODUCT_W(PRODUCT_W), .PRODUCT_F(PRODUCT_F)
  ) despread (
    .sample_re(sample_re), .sample_im(sample_im),
    .pn_negative_re(pn_negative_re), .pn_negative_im(pn_negative_im),
    .product_re(product_re), .product_im(product_im)
  );

  cdma_rx_add #(.IN_W(PRODUCT_W), .ACC_W(ACC_W), .IN_F(PRODUCT_F), .ACC_F(PRODUCT_F)) accumulate_re (
    .accum(acc_re), .term(product_re), .next_accum(next_re)
  );
  cdma_rx_add #(.IN_W(PRODUCT_W), .ACC_W(ACC_W), .IN_F(PRODUCT_F), .ACC_F(PRODUCT_F)) accumulate_im (
    .accum(acc_im), .term(product_im), .next_accum(next_im)
  );
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(SCALED_W), .DROP(PRODUCT_F+16-SCALED_F)) scale_re (
    .din(next_re), .dout(scaled_re), .saturated()
  );
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(SCALED_W), .DROP(PRODUCT_F+16-SCALED_F)) scale_im (
    .din(next_im), .dout(scaled_im), .saturated()
  );
  cdma_rx_scale #(
    .IN_W(SCALED_W), .IN_F(SCALED_F), .COEF(PILOT_COEF), .COEF_W(10-PILOT_DROP),
    .COEF_F(8-PILOT_DROP), .OUT_W(OUT_W), .OUT_F(PRODUCT_F)
  ) normalize_re (
    .din(scaled_re), .dout(estimate_re)
  );
  cdma_rx_scale #(
    .IN_W(SCALED_W), .IN_F(SCALED_F), .COEF(PILOT_COEF), .COEF_W(10-PILOT_DROP),
    .COEF_F(8-PILOT_DROP), .OUT_W(OUT_W), .OUT_F(PRODUCT_F)
  ) normalize_im (
    .din(scaled_im), .dout(estimate_im)
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      acc_re <= '0;
      acc_im <= '0;
      h0_re <= '0;
      h0_im <= '0;
      h1_re <= '0;
      h1_im <= '0;
      h_valid <= 1'b0;
    end else begin
      h_valid <= chip_valid && finger_last && finger_id;
      if (chip_valid) begin
        acc_re <= finger_last ? '0 : next_re;
        acc_im <= finger_last ? '0 : next_im;
        if (finger_last) begin
          if (finger_id) begin
            h1_re <= estimate_re;
            h1_im <= estimate_im;
          end else begin
            h0_re <= estimate_re;
            h0_im <= estimate_im;
          end
        end
      end
    end
  end
endmodule
