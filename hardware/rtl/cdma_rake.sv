// 64-chip Walsh despreader. Samples are presented in chip order. The PN
// product is accumulated independently for two fingers and divided by 64 by
// an arithmetic shift at chip_last.
module cdma_rake_despreader #(
  parameter int SAMPLE_W = 12,
  parameter int SAMPLE_F = 4,
  parameter int PN_W = 8,
  parameter int PN_F = 8,
  parameter int PRODUCT_W = 13,
  parameter int PRODUCT_F = 4,
  parameter int ACC_W = 19,
  parameter int ACC_F = 4,
  parameter int SYMBOL_W = 12,
  parameter int SYMBOL_F = 4,
  parameter int AVG_SHIFT = 6,
  parameter int WALSH_LEN = 64
) (
  input  logic                         clk,
  input  logic                         rst,
  input  logic                         chip_valid,
  input  logic                         chip_last,
  input  logic                         finger_id,
  input  logic                         walsh_sign,
  input  logic signed [SAMPLE_W-1:0]   sample_re,
  input  logic signed [SAMPLE_W-1:0]   sample_im,
  input  logic signed [PN_W-1:0]       pn_re,
  input  logic signed [PN_W-1:0]       pn_im,
  output logic                         symbol_valid,
  output logic                         symbol_finger,
  output logic signed [SYMBOL_W-1:0]   symbol_re,
  output logic signed [SYMBOL_W-1:0]   symbol_im,
  output logic                         saturated
);
  localparam int PROD_FULL_W = SAMPLE_W + PN_W + 1;
  localparam int PRODUCT_DROP = SAMPLE_F + PN_F - PRODUCT_F;
  localparam int ACC_DROP = PRODUCT_F - ACC_F;
  localparam int OUT_DROP = ACC_F - SYMBOL_F + AVG_SHIFT;

  logic signed [SAMPLE_W+PN_W-1:0] ac, bd, ad, bc;
  logic signed [SAMPLE_W+PN_W-1:0] sample_re_ext, sample_im_ext, pn_re_ext, pn_im_ext;
  logic signed [PROD_FULL_W-1:0] raw_re, raw_im;
  logic signed [PRODUCT_W-1:0] product_re, product_im;
  logic sat_product_re, sat_product_im;
  logic signed [ACC_W-1:0] product_acc_re, product_acc_im;
  logic sat_acc_re, sat_acc_im;
  logic signed [ACC_W-1:0] accum0_re, accum0_im, accum1_re, accum1_im;
  logic signed [ACC_W-1:0] accum_next_re, accum_next_im;
  logic signed [SYMBOL_W-1:0] quant_re, quant_im;
  logic sat_out_re, sat_out_im;

  always_comb begin
    sample_re_ext = {{PN_W{sample_re[SAMPLE_W-1]}}, sample_re};
    sample_im_ext = {{PN_W{sample_im[SAMPLE_W-1]}}, sample_im};
    pn_re_ext = {{SAMPLE_W{pn_re[PN_W-1]}}, pn_re};
    pn_im_ext = {{SAMPLE_W{pn_im[PN_W-1]}}, pn_im};
    ac = sample_re_ext * pn_re_ext;
    bd = sample_im_ext * pn_im_ext;
    ad = sample_im_ext * pn_re_ext;
    bc = sample_re_ext * pn_im_ext;
    raw_re = {{(PROD_FULL_W-(SAMPLE_W+PN_W)){ac[SAMPLE_W+PN_W-1]}}, ac} +
             {{(PROD_FULL_W-(SAMPLE_W+PN_W)){bd[SAMPLE_W+PN_W-1]}}, bd};
    raw_im = {{(PROD_FULL_W-(SAMPLE_W+PN_W)){ad[SAMPLE_W+PN_W-1]}}, ad} -
             {{(PROD_FULL_W-(SAMPLE_W+PN_W)){bc[SAMPLE_W+PN_W-1]}}, bc};
  end

  cdma_quantize #(.IN_W(PROD_FULL_W), .OUT_W(PRODUCT_W), .DROP(PRODUCT_DROP)) qprod_re (
    .din(raw_re), .dout(product_re), .saturated(sat_product_re)
  );
  cdma_quantize #(.IN_W(PROD_FULL_W), .OUT_W(PRODUCT_W), .DROP(PRODUCT_DROP)) qprod_im (
    .din(raw_im), .dout(product_im), .saturated(sat_product_im)
  );
  cdma_quantize #(.IN_W(PRODUCT_W), .OUT_W(ACC_W), .DROP(ACC_DROP)) qacc_re (
    .din(product_re), .dout(product_acc_re), .saturated(sat_acc_re)
  );
  cdma_quantize #(.IN_W(PRODUCT_W), .OUT_W(ACC_W), .DROP(ACC_DROP)) qacc_im (
    .din(product_im), .dout(product_acc_im), .saturated(sat_acc_im)
  );

  always_comb begin
    // walsh_sign=1 represents +1, walsh_sign=0 represents -1.
    if (walsh_sign) begin
      accum_next_re = (finger_id ? accum1_re : accum0_re) + product_acc_re;
      accum_next_im = (finger_id ? accum1_im : accum0_im) + product_acc_im;
    end else begin
      accum_next_re = (finger_id ? accum1_re : accum0_re) - product_acc_re;
      accum_next_im = (finger_id ? accum1_im : accum0_im) - product_acc_im;
    end
  end

  // OUT_DROP includes the 6-bit average shift. The quantizer's floor+half
  // rule provides the same nearest rounding as fx_shift/fx_quant.
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(SYMBOL_W), .DROP(OUT_DROP)) qout_re (
    .din(accum_next_re), .dout(quant_re), .saturated(sat_out_re)
  );
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(SYMBOL_W), .DROP(OUT_DROP)) qout_im (
    .din(accum_next_im), .dout(quant_im), .saturated(sat_out_im)
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      accum0_re <= '0;
      accum0_im <= '0;
      accum1_re <= '0;
      accum1_im <= '0;
      symbol_valid <= 1'b0;
      symbol_finger <= 1'b0;
      symbol_re <= '0;
      symbol_im <= '0;
      saturated <= 1'b0;
    end else begin
      symbol_valid <= 1'b0;
      saturated <= 1'b0;
      if (chip_valid) begin
        if (finger_id) begin
          accum1_re <= accum_next_re;
          accum1_im <= accum_next_im;
        end else begin
          accum0_re <= accum_next_re;
          accum0_im <= accum_next_im;
        end
        if (chip_last) begin
          symbol_valid <= 1'b1;
          symbol_finger <= finger_id;
          symbol_re <= quant_re;
          symbol_im <= quant_im;
          saturated <= sat_product_re | sat_product_im | sat_acc_re | sat_acc_im |
                       sat_out_re | sat_out_im;
          if (finger_id) begin
            accum1_re <= '0;
            accum1_im <= '0;
          end else begin
            accum0_re <= '0;
            accum0_im <= '0;
          end
        end
      end
    end
  end
endmodule

// Combine two despread symbols with conj(h), matching the production Rake
// weighting. Division by sum(abs(h)^2) is deliberately omitted, as in the
// fixed MATLAB path. The positive common scale does not affect Viterbi order.
module cdma_rake_combiner #(
  parameter int SYMBOL_W = 12,
  parameter int SYMBOL_F = 4,
  parameter int H_W = 9,
  parameter int H_F = 4,
  parameter int PRODUCT_W = 18,
  parameter int PRODUCT_F = 8,
  parameter int ACC_W = 20,
  parameter int ACC_F = 8,
  parameter int OUT_W = 14,
  parameter int OUT_F = 8
) (
  input  logic signed [SYMBOL_W-1:0] z0_re,
  input  logic signed [SYMBOL_W-1:0] z0_im,
  input  logic signed [SYMBOL_W-1:0] z1_re,
  input  logic signed [SYMBOL_W-1:0] z1_im,
  input  logic signed [H_W-1:0]      h0_re,
  input  logic signed [H_W-1:0]      h0_im,
  input  logic signed [H_W-1:0]      h1_re,
  input  logic signed [H_W-1:0]      h1_im,
  output logic signed [OUT_W-1:0]    soft_out,
  output logic                       saturated
);
  localparam int PROD_FULL_W = SYMBOL_W + H_W + 1;
  localparam int PRODUCT_DROP = SYMBOL_F + H_F - PRODUCT_F;
  localparam int ACC_DROP = PRODUCT_F - ACC_F;
  localparam int OUT_DROP = ACC_F - OUT_F;
  logic signed [SYMBOL_W+H_W-1:0] p0a,p0b,p0c,p0d,p1a,p1b,p1c,p1d;
  logic signed [SYMBOL_W+H_W-1:0] z0_re_ext,z0_im_ext,z1_re_ext,z1_im_ext;
  logic signed [SYMBOL_W+H_W-1:0] h0_re_ext,h0_im_ext,h1_re_ext,h1_im_ext;
  logic signed [PROD_FULL_W-1:0] r0raw,i0raw,r1raw,i1raw;
  logic signed [PRODUCT_W-1:0] r0,i0,r1,i1;
  logic signed [ACC_W-1:0] r0a,i0a,r1a,i1a,real_sum;
  logic sat0,sat1,sat2,sat3,sat4;
  logic signed [OUT_W-1:0] qout;

  always_comb begin
    // z * conj(h) = (zr*hr + zi*hi) + j(zi*hr - zr*hi)
    z0_re_ext = {{H_W{z0_re[SYMBOL_W-1]}},z0_re};
    z0_im_ext = {{H_W{z0_im[SYMBOL_W-1]}},z0_im};
    z1_re_ext = {{H_W{z1_re[SYMBOL_W-1]}},z1_re};
    z1_im_ext = {{H_W{z1_im[SYMBOL_W-1]}},z1_im};
    h0_re_ext = {{SYMBOL_W{h0_re[H_W-1]}},h0_re};
    h0_im_ext = {{SYMBOL_W{h0_im[H_W-1]}},h0_im};
    h1_re_ext = {{SYMBOL_W{h1_re[H_W-1]}},h1_re};
    h1_im_ext = {{SYMBOL_W{h1_im[H_W-1]}},h1_im};
    p0a = z0_re_ext * h0_re_ext; p0b = z0_im_ext * h0_im_ext;
    p0c = z0_im_ext * h0_re_ext; p0d = z0_re_ext * h0_im_ext;
    p1a = z1_re_ext * h1_re_ext; p1b = z1_im_ext * h1_im_ext;
    p1c = z1_im_ext * h1_re_ext; p1d = z1_re_ext * h1_im_ext;
    r0raw = {{(PROD_FULL_W-(SYMBOL_W+H_W)){p0a[SYMBOL_W+H_W-1]}},p0a} +
            {{(PROD_FULL_W-(SYMBOL_W+H_W)){p0b[SYMBOL_W+H_W-1]}},p0b};
    i0raw = {{(PROD_FULL_W-(SYMBOL_W+H_W)){p0c[SYMBOL_W+H_W-1]}},p0c} -
            {{(PROD_FULL_W-(SYMBOL_W+H_W)){p0d[SYMBOL_W+H_W-1]}},p0d};
    r1raw = {{(PROD_FULL_W-(SYMBOL_W+H_W)){p1a[SYMBOL_W+H_W-1]}},p1a} +
            {{(PROD_FULL_W-(SYMBOL_W+H_W)){p1b[SYMBOL_W+H_W-1]}},p1b};
    i1raw = {{(PROD_FULL_W-(SYMBOL_W+H_W)){p1c[SYMBOL_W+H_W-1]}},p1c} -
            {{(PROD_FULL_W-(SYMBOL_W+H_W)){p1d[SYMBOL_W+H_W-1]}},p1d};
  end
  cdma_quantize #(.IN_W(PROD_FULL_W),.OUT_W(PRODUCT_W),.DROP(PRODUCT_DROP)) q0r(.din(r0raw),.dout(r0),.saturated(sat0));
  cdma_quantize #(.IN_W(PROD_FULL_W),.OUT_W(PRODUCT_W),.DROP(PRODUCT_DROP)) q0i(.din(i0raw),.dout(i0),.saturated(sat1));
  cdma_quantize #(.IN_W(PROD_FULL_W),.OUT_W(PRODUCT_W),.DROP(PRODUCT_DROP)) q1r(.din(r1raw),.dout(r1),.saturated(sat2));
  cdma_quantize #(.IN_W(PROD_FULL_W),.OUT_W(PRODUCT_W),.DROP(PRODUCT_DROP)) q1i(.din(i1raw),.dout(i1),.saturated(sat3));
  cdma_quantize #(.IN_W(PRODUCT_W),.OUT_W(ACC_W),.DROP(ACC_DROP)) q0ra(.din(r0),.dout(r0a),.saturated());
  cdma_quantize #(.IN_W(PRODUCT_W),.OUT_W(ACC_W),.DROP(ACC_DROP)) q1ra(.din(r1),.dout(r1a),.saturated());
  always_comb real_sum = r0a + r1a;
  cdma_quantize #(.IN_W(ACC_W),.OUT_W(OUT_W),.DROP(OUT_DROP)) qo(.din(real_sum),.dout(qout),.saturated(sat4));
  always_comb begin
    soft_out = qout;
    saturated = sat0|sat1|sat2|sat3|sat4;
  end
endmodule
