// Pilot correlator used by the two Finger estimates. One chip is accepted per
// cycle. start_finger selects a fresh accumulator and chip_last commits h.
module cdma_pilot_estimator #(
  parameter int SAMPLE_W = 12,
  parameter int SAMPLE_F = 4,
  parameter int PN_W = 8,
  parameter int PN_F = 8,
  parameter int PRODUCT_W = 13,
  parameter int PRODUCT_F = 4,
  parameter int ACC_W = 22,
  parameter int ACC_F = 4,
  parameter int OUT_W = 12,
  parameter int OUT_F = 4
) (
  input  logic                       clk,
  input  logic                       rst,
  input  logic                       start_finger,
  input  logic                       chip_valid,
  input  logic                       chip_last,
  input  logic                       finger_id,
  input  logic signed [SAMPLE_W-1:0] sample_re,
  input  logic signed [SAMPLE_W-1:0] sample_im,
  input  logic signed [PN_W-1:0]     pn_re,
  input  logic signed [PN_W-1:0]     pn_im,
  output logic                       h_valid,
  output logic signed [OUT_W-1:0]    h0_re,
  output logic signed [OUT_W-1:0]    h0_im,
  output logic signed [OUT_W-1:0]    h1_re,
  output logic signed [OUT_W-1:0]    h1_im,
  output logic                       saturated
);
  localparam int PROD_FULL_W = SAMPLE_W + PN_W + 1;
  localparam int PRODUCT_DROP = SAMPLE_F + PN_F - PRODUCT_F;
  localparam int ACC_DROP = PRODUCT_F - ACC_F;
  localparam int OUT_DROP = ACC_F - OUT_F;

  logic signed [SAMPLE_W+PN_W-1:0] ac, bd, ad, bc;
  logic signed [SAMPLE_W+PN_W-1:0] sample_re_ext, sample_im_ext, pn_re_ext, pn_im_ext;
  logic signed [PROD_FULL_W-1:0] product_re_raw, product_im_raw;
  logic signed [PRODUCT_W-1:0] product_re, product_im;
  logic sat_product_re, sat_product_im;
  logic sat_acc_re, sat_acc_im;
  logic signed [ACC_W-1:0] product_re_acc, product_im_acc;
  logic signed [ACC_W-1:0] accum_re, accum_im;
  logic signed [ACC_W-1:0] accum_next_re, accum_next_im;
  logic signed [OUT_W-1:0] output_re, output_im;
  logic sat_out_re, sat_out_im;

  // sample * conjugate(pn)
  always_comb begin
    sample_re_ext = {{PN_W{sample_re[SAMPLE_W-1]}}, sample_re};
    sample_im_ext = {{PN_W{sample_im[SAMPLE_W-1]}}, sample_im};
    pn_re_ext = {{SAMPLE_W{pn_re[PN_W-1]}}, pn_re};
    pn_im_ext = {{SAMPLE_W{pn_im[PN_W-1]}}, pn_im};
    ac = sample_re_ext * pn_re_ext;
    bd = sample_im_ext * pn_im_ext;
    ad = sample_im_ext * pn_re_ext;
    bc = sample_re_ext * pn_im_ext;
    product_re_raw = {{(PROD_FULL_W-(SAMPLE_W+PN_W)){ac[SAMPLE_W+PN_W-1]}}, ac} +
                     {{(PROD_FULL_W-(SAMPLE_W+PN_W)){bd[SAMPLE_W+PN_W-1]}}, bd};
    product_im_raw = {{(PROD_FULL_W-(SAMPLE_W+PN_W)){ad[SAMPLE_W+PN_W-1]}}, ad} -
                     {{(PROD_FULL_W-(SAMPLE_W+PN_W)){bc[SAMPLE_W+PN_W-1]}}, bc};
  end

  cdma_quantize #(.IN_W(PROD_FULL_W), .OUT_W(PRODUCT_W), .DROP(PRODUCT_DROP)) qprod_re (
    .din(product_re_raw), .dout(product_re), .saturated(sat_product_re)
  );
  cdma_quantize #(.IN_W(PROD_FULL_W), .OUT_W(PRODUCT_W), .DROP(PRODUCT_DROP)) qprod_im (
    .din(product_im_raw), .dout(product_im), .saturated(sat_product_im)
  );

  cdma_quantize #(.IN_W(PRODUCT_W), .OUT_W(ACC_W), .DROP(ACC_DROP)) qacc_re (
    .din(product_re), .dout(product_re_acc), .saturated(sat_acc_re)
  );
  cdma_quantize #(.IN_W(PRODUCT_W), .OUT_W(ACC_W), .DROP(ACC_DROP)) qacc_im (
    .din(product_im), .dout(product_im_acc), .saturated(sat_acc_im)
  );

  always_comb begin
    if (start_finger) begin
      accum_next_re = product_re_acc;
      accum_next_im = product_im_acc;
    end else begin
      accum_next_re = accum_re + product_re_acc;
      accum_next_im = accum_im + product_im_acc;
    end
  end

  cdma_quantize #(.IN_W(ACC_W), .OUT_W(OUT_W), .DROP(OUT_DROP)) qout_re (
    .din(accum_next_re), .dout(output_re), .saturated(sat_out_re)
  );
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(OUT_W), .DROP(OUT_DROP)) qout_im (
    .din(accum_next_im), .dout(output_im), .saturated(sat_out_im)
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      accum_re <= '0;
      accum_im <= '0;
      h0_re <= '0;
      h0_im <= '0;
      h1_re <= '0;
      h1_im <= '0;
      h_valid <= 1'b0;
      saturated <= 1'b0;
    end else begin
      h_valid <= 1'b0;
      saturated <= 1'b0;
      if (chip_valid) begin
        accum_re <= accum_next_re;
        accum_im <= accum_next_im;
        if (chip_last) begin
          if (finger_id == 1'b0) begin
            h0_re <= output_re;
            h0_im <= output_im;
          end else begin
            h1_re <= output_re;
            h1_im <= output_im;
          end
          h_valid <= 1'b1;
          saturated <= sat_product_re | sat_product_im | sat_acc_re | sat_acc_im |
                       sat_out_re | sat_out_im;
        end
      end
    end
  end
endmodule
