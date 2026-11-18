// Complex fixed-point multiply with one MATLAB-compatible output quantizer.
// Inputs are signed integers with binary points A_F and B_F.
module cdma_complex_mul #(
  parameter int A_W = 9,
  parameter int A_F = 6,
  parameter int B_W = 11,
  parameter int B_F = 10,
  parameter int OUT_W = 9,
  parameter int OUT_F = 6
) (
  input  logic signed [A_W-1:0]   a_re,
  input  logic signed [A_W-1:0]   a_im,
  input  logic signed [B_W-1:0]   b_re,
  input  logic signed [B_W-1:0]   b_im,
  output logic signed [OUT_W-1:0] y_re,
  output logic signed [OUT_W-1:0] y_im,
  output logic                    saturated
);
  localparam int PROD_W = A_W + B_W;
  localparam int SUM_W = PROD_W + 1;
  localparam int DROP = A_F + B_F - OUT_F;

  logic signed [PROD_W-1:0] p_ac, p_bd, p_ad, p_bc;
  logic signed [PROD_W-1:0] a_re_ext, a_im_ext, b_re_ext, b_im_ext;
  logic signed [SUM_W-1:0] raw_re, raw_im;
  logic signed [OUT_W-1:0] q_re, q_im;
  logic sat_re, sat_im;

  cdma_quantize #(.IN_W(SUM_W), .OUT_W(OUT_W), .DROP(DROP)) qreal (
    .din(raw_re), .dout(q_re), .saturated(sat_re)
  );
  cdma_quantize #(.IN_W(SUM_W), .OUT_W(OUT_W), .DROP(DROP)) qimag (
    .din(raw_im), .dout(q_im), .saturated(sat_im)
  );

  always_comb begin
    a_re_ext = {{(PROD_W-A_W){a_re[A_W-1]}}, a_re};
    a_im_ext = {{(PROD_W-A_W){a_im[A_W-1]}}, a_im};
    b_re_ext = {{(PROD_W-B_W){b_re[B_W-1]}}, b_re};
    b_im_ext = {{(PROD_W-B_W){b_im[B_W-1]}}, b_im};
    p_ac = a_re_ext * b_re_ext;
    p_bd = a_im_ext * b_im_ext;
    p_ad = a_re_ext * b_im_ext;
    p_bc = a_im_ext * b_re_ext;
    raw_re = {{(SUM_W-PROD_W){p_ac[PROD_W-1]}}, p_ac} -
             {{(SUM_W-PROD_W){p_bd[PROD_W-1]}}, p_bd};
    raw_im = {{(SUM_W-PROD_W){p_ad[PROD_W-1]}}, p_ad} +
             {{(SUM_W-PROD_W){p_bc[PROD_W-1]}}, p_bc};
    y_re = q_re;
    y_im = q_im;
    saturated = sat_re | sat_im;
  end
endmodule
