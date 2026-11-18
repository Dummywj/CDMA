// Stage-1 stream wrapper. It covers the production transmit arithmetic path
// used by fixed_batch: three-channel sum -> complex PN spread -> Tx FIR.
// Channel and coefficient widths are parameters so a MATLAB preset can be
// replayed without editing datapath source.
module cdma_stage1_core #(
  parameter int SUM_W = 5,
  parameter int SUM_F = 2,
  parameter int PN_W = 11,
  parameter int PN_F = 10,
  parameter int SPREAD_W = 9,
  parameter int SPREAD_F = 6,
  parameter int FIR_TAPS = 48,
  parameter int FIR_COEF_W = 11,
  parameter int FIR_COEF_F = 10,
  parameter int FIR_ACC_W = 20,
  parameter int FIR_ACC_F = 16,
  parameter int FIR_OUT_W = 10,
  parameter int FIR_OUT_F = 8
) (
  input  logic                         clk,
  input  logic                         rst,
  input  logic                         frame_start,
  input  logic                         sample_valid,
  input  logic signed [SUM_W-1:0]      traffic,
  input  logic signed [SUM_W-1:0]      sync,
  input  logic signed [SUM_W-1:0]      pilot,
  input  logic signed [PN_W-1:0]        pn_re,
  input  logic signed [PN_W-1:0]        pn_im,
  input  logic                         coeff_we,
  input  logic [$clog2(FIR_TAPS)-1:0]  coeff_addr,
  input  logic signed [FIR_COEF_W-1:0] coeff_value,
  output logic                         tx_valid,
  output logic signed [SPREAD_W-1:0]   spread_re,
  output logic signed [SPREAD_W-1:0]   spread_im,
  output logic                         fir_valid,
  output logic signed [FIR_OUT_W-1:0]  fir_re,
  output logic signed [FIR_OUT_W-1:0]  fir_im,
  output logic                         saturated
);
  logic signed [SUM_W-1:0] channel_sum;
  logic sum_saturated;
  logic mul_saturated;
  logic signed [SPREAD_W-1:0] spread_im_unused;

  cdma_channel_sum #(.IN_W(SUM_W), .OUT_W(SUM_W)) u_channel_sum (
    .ch0(traffic), .ch1(sync), .ch2(pilot),
    .sum(channel_sum), .saturated(sum_saturated)
  );
  cdma_complex_mul #(
    .A_W(SUM_W), .A_F(SUM_F), .B_W(PN_W), .B_F(PN_F),
    .OUT_W(SPREAD_W), .OUT_F(SPREAD_F)
  ) u_spread (
    .a_re(channel_sum), .a_im('0), .b_re(pn_re), .b_im(pn_im),
    .y_re(spread_re), .y_im(spread_im), .saturated(mul_saturated)
  );
  assign tx_valid = sample_valid;

  cdma_fir_complex #(
    .NTAPS(FIR_TAPS), .IN_W(SPREAD_W), .IN_F(SPREAD_F),
    .COEF_W(FIR_COEF_W), .COEF_F(FIR_COEF_F),
    .ACC_W(FIR_ACC_W), .ACC_F(FIR_ACC_F),
    .OUT_W(FIR_OUT_W), .OUT_F(FIR_OUT_F)
  ) u_tx_fir (
    .clk(clk), .rst(rst), .frame_start(frame_start),
    .sample_valid(sample_valid), .sample_re(spread_re), .sample_im(spread_im),
    .coeff_we(coeff_we), .coeff_addr(coeff_addr), .coeff_value(coeff_value),
    .output_valid(fir_valid), .output_re(fir_re), .output_im(fir_im),
    .saturated()
  );
  always_comb saturated = sum_saturated | mul_saturated;
endmodule
