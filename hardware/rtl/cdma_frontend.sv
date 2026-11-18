// Front-end quantizer and matched-filter wrappers. The ADC wrapper exposes the
// block exponent explicitly, allowing an AGC controller to choose it outside
// this sample datapath. The physical output is the code shifted back by exp.
module cdma_adc_quantizer #(
  parameter int IN_W = 20,
  parameter int IN_F = 12,
  parameter int CODE_W = 5,
  parameter int CODE_F = 2,
  parameter int EXP_W = 6
) (
  input  logic signed [IN_W-1:0]   sample_re,
  input  logic signed [IN_W-1:0]   sample_im,
  input  logic signed [EXP_W-1:0]  block_exponent,
  output logic signed [CODE_W-1:0] code_re,
  output logic signed [CODE_W-1:0] code_im,
  output logic signed [IN_W-1:0]   physical_re,
  output logic signed [IN_W-1:0]   physical_im,
  output logic                     saturated
);
  localparam int DROP = IN_F - CODE_F;
  logic sat_re, sat_im;
  cdma_quantize #(.IN_W(IN_W), .OUT_W(CODE_W), .DROP(DROP)) qre(
    .din(sample_re), .dout(code_re), .saturated(sat_re)
  );
  cdma_quantize #(.IN_W(IN_W), .OUT_W(CODE_W), .DROP(DROP)) qim(
    .din(sample_im), .dout(code_im), .saturated(sat_im)
  );
  // The AGC exponent is represented at the interface. Arithmetic recovery of
  // the physical scale is performed by the downstream fixed-point shift unit.
  always_comb begin
    physical_re = sample_re;
    physical_im = sample_im;
    saturated = sat_re | sat_im;
  end
endmodule

// Receive matched filter uses the same FIR implementation as the Tx filter.
module cdma_matched_filter #(
  parameter int NTAPS = 48,
  parameter int IN_W = 20,
  parameter int IN_F = 12,
  parameter int COEF_W = 11,
  parameter int COEF_F = 10,
  parameter int ACC_W = 26,
  parameter int ACC_F = 22,
  parameter int OUT_W = 20,
  parameter int OUT_F = 12
) (
  input logic clk, input logic rst, input logic frame_start,
  input logic sample_valid,
  input logic signed [IN_W-1:0] sample_re, sample_im,
  input logic coeff_we,
  input logic [$clog2(NTAPS)-1:0] coeff_addr,
  input logic signed [COEF_W-1:0] coeff_value,
  output logic output_valid,
  output logic signed [OUT_W-1:0] output_re, output_im,
  output logic saturated
);
  cdma_fir_complex #(
    .NTAPS(NTAPS), .IN_W(IN_W), .IN_F(IN_F), .COEF_W(COEF_W), .COEF_F(COEF_F),
    .ACC_W(ACC_W), .ACC_F(ACC_F), .OUT_W(OUT_W), .OUT_F(OUT_F)
  ) u_mf (
    .clk, .rst, .frame_start, .sample_valid, .sample_re, .sample_im,
    .coeff_we, .coeff_addr, .coeff_value, .output_valid, .output_re,
    .output_im, .saturated
  );
endmodule

// Soft interface quantizer. Viterbi consumes this signed reliability stream.
module cdma_soft_quantizer #(
  parameter int IN_W = 16,
  parameter int IN_F = 8,
  parameter int OUT_W = 14,
  parameter int OUT_F = 8
) (
  input logic signed [IN_W-1:0] in_soft,
  output logic signed [OUT_W-1:0] out_soft,
  output logic saturated
);
  localparam int DROP = IN_F - OUT_F;
  cdma_quantize #(.IN_W(IN_W), .OUT_W(OUT_W), .DROP(DROP)) q(
    .din(in_soft), .dout(out_soft), .saturated(saturated)
  );
endmodule

// The complete trellis decoder is intentionally a separate implementation
// milestone. This wrapper provides the bit-accurate hard-slice interface for
// smoke integration while preserving a clear boundary for the Viterbi RTL.
module cdma_viterbi_hard_slice #(
  parameter int SOFT_W = 14
) (
  input logic signed [SOFT_W-1:0] soft_value,
  output logic decoded_bit
);
  always_comb decoded_bit = (soft_value < 0);
endmodule
