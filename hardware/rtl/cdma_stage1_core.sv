`include "cdma_widths.svh"
// Sample-rate transmit path. Drive zeros on non-chip samples and through the tail.
module cdma_stage1_core #(
  parameter int SUM_W = `CDMA_TX_SUM_W,
  parameter int SUM_F = `CDMA_TX_SUM_F,
  parameter int PN_W = `CDMA_TX_PN_W,
  parameter int PN_F = `CDMA_TX_PN_F,
  parameter int SPREAD_W = `CDMA_TX_SPREAD_W,
  parameter int SPREAD_F = `CDMA_TX_SPREAD_F,
  parameter int FIR_TAPS = `CDMA_FIR_TAPS,
  parameter int FIR_COEF_W = `CDMA_TX_COEF_W,
  parameter int FIR_COEF_F = `CDMA_TX_COEF_F,
  parameter int FIR_ACC_W = `CDMA_TX_FIR_ACC_W,
  parameter int FIR_ACC_F = `CDMA_TX_FIR_ACC_F,
  parameter int FIR_OUT_W = `CDMA_TX_FIR_OUT_W,
  parameter int FIR_OUT_F = `CDMA_TX_FIR_OUT_F,
  parameter int FIR_PRODUCT_W = SPREAD_W + FIR_COEF_W - 2,
  parameter int FIR_PRODUCT_F = SPREAD_F + FIR_COEF_F,
  parameter int COEFF_ADDR_W = (FIR_TAPS > 1) ? $clog2(FIR_TAPS) : 1
) (
  input  logic                         clk,
  input  logic                         rst,
  input  logic                         frame_start,
  input  logic                         sample_valid,
  input  logic signed [SUM_W-1:0]      traffic,
  input  logic signed [SUM_W-1:0]      sync,
  input  logic signed [SUM_W-1:0]      pilot,
  input  logic signed [PN_W-1:0]       pn_re,
  input  logic signed [PN_W-1:0]       pn_im,
  input  logic                         coeff_we,
  input  logic [COEFF_ADDR_W-1:0]      coeff_addr,
  input  logic signed [FIR_COEF_W-1:0] coeff_value,
  output logic                         tx_valid,
  output logic signed [SPREAD_W-1:0]   spread_re,
  output logic signed [SPREAD_W-1:0]   spread_im,
  output logic                         fir_valid,
  output logic signed [FIR_OUT_W-1:0]  fir_re,
  output logic signed [FIR_OUT_W-1:0]  fir_im,
  output logic                         saturated,
  output logic                         fir_saturated,
  output logic signed [SUM_W-1:0]     channel_sum
);
  logic sum_saturated, mul_saturated;

  cdma_channel_sum #(.IN_W(SUM_W), .OUT_W(SUM_W)) u_channel_sum (
    .ch0(traffic), .ch1(sync), .ch2(pilot),
    .sum(channel_sum), .saturated(sum_saturated)
  );
  cdma_complex_mul #(
    .A_W(SUM_W), .A_F(SUM_F), .B_W(PN_W), .B_F(PN_F),
    .OUT_W(SPREAD_W), .OUT_F(SPREAD_F)
  ) u_spread (
    .a_re(channel_sum), .a_im({SUM_W{1'b0}}), .b_re(pn_re), .b_im(pn_im),
    .y_re(spread_re), .y_im(spread_im), .saturated(mul_saturated)
  );
  assign tx_valid = sample_valid && !rst;

  cdma_fir_complex #(
    .NTAPS(FIR_TAPS), .IN_W(SPREAD_W), .IN_F(SPREAD_F),
    .COEF_W(FIR_COEF_W), .COEF_F(FIR_COEF_F),
    .ACC_W(FIR_ACC_W), .ACC_F(FIR_ACC_F),
    .OUT_W(FIR_OUT_W), .OUT_F(FIR_OUT_F),
    .PRODUCT_W(FIR_PRODUCT_W), .PRODUCT_F(FIR_PRODUCT_F), .ADDR_W(COEFF_ADDR_W)
  ) u_tx_fir (
    .clk, .rst, .frame_start,
    .sample_valid, .sample_re(spread_re), .sample_im(spread_im),
    .coeff_we, .coeff_addr, .coeff_value,
    .output_valid(fir_valid), .output_re(fir_re), .output_im(fir_im),
    .saturated(fir_saturated)
  );
  assign saturated = tx_valid && (sum_saturated || mul_saturated);
endmodule

// Chip-rate entry point for shaped production frames. Input ready is asserted
// once per chip. The stream retains SAMPLES_PER_CHIP-1 zero samples per chip
// plus FIR_TAPS-1 tail samples, for a total of N*SAMPLES_PER_CHIP+FIR_TAPS-1.
module cdma_tx_shaper #(
  parameter int SUM_W = `CDMA_TX_SUM_W,
  parameter int PN_W = `CDMA_TX_PN_W,
  parameter int SPREAD_W = `CDMA_TX_SPREAD_W,
  parameter int FIR_TAPS = `CDMA_FIR_TAPS,
  parameter int FIR_COEF_W = `CDMA_TX_COEF_W,
  parameter int FIR_OUT_W = `CDMA_TX_FIR_OUT_W,
  parameter int SAMPLES_PER_CHIP = `CDMA_SAMPLES_PER_CHIP,
  parameter int COEFF_ADDR_W = (FIR_TAPS > 1) ? $clog2(FIR_TAPS) : 1
) (
  input logic clk, rst, frame_start, input_valid, input_last,
  output logic input_ready,
  input logic signed [SUM_W-1:0] traffic, sync, pilot,
  input logic signed [PN_W-1:0] pn_re, pn_im,
  input logic coeff_we,
  input logic [COEFF_ADDR_W-1:0] coeff_addr,
  input logic signed [FIR_COEF_W-1:0] coeff_value,
  output logic chip_valid,
  output logic signed [SUM_W-1:0] channel_sum,
  output logic signed [SPREAD_W-1:0] spread_re, spread_im,
  output logic chip_saturated,
  output logic output_valid, output_start, output_last,
  output logic signed [FIR_OUT_W-1:0] output_re, output_im,
  output logic fir_saturated
);
  localparam int ZERO_COUNT_W = $clog2(SAMPLES_PER_CHIP + FIR_TAPS + 1);
  localparam logic [ZERO_COUNT_W-1:0] CHIP_ZEROS = ZERO_COUNT_W'(SAMPLES_PER_CHIP-1);
  localparam logic [ZERO_COUNT_W-1:0] FINAL_ZEROS = ZERO_COUNT_W'(SAMPLES_PER_CHIP+FIR_TAPS-2);

  logic in_frame, first_chip, flushing;
  logic [ZERO_COUNT_W-1:0] zeros_remaining;
  logic take_chip, sample_valid, start_sample, last_sample;

  assign input_ready = !rst && (in_frame || frame_start) && zeros_remaining == 0;
  assign take_chip = input_ready && input_valid;
  assign chip_valid = take_chip;
  assign sample_valid = take_chip || zeros_remaining != 0;
  assign start_sample = take_chip && (first_chip || !in_frame);
  assign last_sample = (flushing && zeros_remaining == 1) ||
                       (take_chip && input_last && FINAL_ZEROS == 0);

  cdma_stage1_core #(
    .SUM_W(SUM_W), .PN_W(PN_W), .SPREAD_W(SPREAD_W), .FIR_TAPS(FIR_TAPS),
    .FIR_COEF_W(FIR_COEF_W), .FIR_OUT_W(FIR_OUT_W), .COEFF_ADDR_W(COEFF_ADDR_W)
  ) u_tx (
    .clk, .rst, .frame_start(start_sample), .sample_valid,
    .traffic(take_chip ? traffic : '0), .sync(take_chip ? sync : '0),
    .pilot(take_chip ? pilot : '0), .pn_re, .pn_im, .coeff_we, .coeff_addr, .coeff_value,
    .tx_valid(), .spread_re, .spread_im, .fir_valid(output_valid),
    .fir_re(output_re), .fir_im(output_im), .saturated(chip_saturated),
    .fir_saturated, .channel_sum
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      in_frame <= 1'b0;
      first_chip <= 1'b0;
      flushing <= 1'b0;
      zeros_remaining <= '0;
      output_start <= 1'b0;
      output_last <= 1'b0;
    end else begin
      output_start <= start_sample;
      output_last <= last_sample;
      if (frame_start && !in_frame) begin
        in_frame <= 1'b1;
        first_chip <= !take_chip;
      end
      if (take_chip) begin
        first_chip <= 1'b0;
        flushing <= input_last;
        zeros_remaining <= input_last ? FINAL_ZEROS : CHIP_ZEROS;
      end else if (zeros_remaining != 0) begin
        zeros_remaining <= zeros_remaining - 1'b1;
      end
      if (last_sample) begin
        in_frame <= 1'b0;
        flushing <= 1'b0;
      end
    end
  end
endmodule
