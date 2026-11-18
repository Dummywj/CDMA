// Complex product with a single output quantizer for each component.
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
  logic signed [SUM_W-1:0] raw_re, raw_im;
  logic sat_re, sat_im;

  assign p_ac = PROD_W'(a_re) * PROD_W'(b_re);
  assign p_bd = PROD_W'(a_im) * PROD_W'(b_im);
  assign p_ad = PROD_W'(a_re) * PROD_W'(b_im);
  assign p_bc = PROD_W'(a_im) * PROD_W'(b_re);
  assign raw_re = SUM_W'(p_ac) - SUM_W'(p_bd);
  assign raw_im = SUM_W'(p_ad) + SUM_W'(p_bc);
  assign saturated = sat_re | sat_im;

  cdma_quantize #(.IN_W(SUM_W), .OUT_W(OUT_W), .DROP(DROP)) u_re (
    .din(raw_re), .dout(y_re), .saturated(sat_re)
  );
  cdma_quantize #(.IN_W(SUM_W), .OUT_W(OUT_W), .DROP(DROP)) u_im (
    .din(raw_im), .dout(y_im), .saturated(sat_im)
  );
endmodule
