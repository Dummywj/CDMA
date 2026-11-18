// Streaming complex FIR. Coefficients are real and loaded through the small
// register interface before a frame starts. This models fixed_fir for Tx/MF.
module cdma_fir_complex #(
  parameter int NTAPS = 48,
  parameter int IN_W = 9,
  parameter int IN_F = 6,
  parameter int COEF_W = 11,
  parameter int COEF_F = 10,
  parameter int ACC_W = 20,
  parameter int ACC_F = 16,
  parameter int OUT_W = 10,
  parameter int OUT_F = 8
) (
  input  logic                         clk,
  input  logic                         rst,
  input  logic                         frame_start,
  input  logic                         sample_valid,
  input  logic signed [IN_W-1:0]       sample_re,
  input  logic signed [IN_W-1:0]       sample_im,
  input  logic                         coeff_we,
  input  logic [$clog2(NTAPS)-1:0]     coeff_addr,
  input  logic signed [COEF_W-1:0]     coeff_value,
  output logic                         output_valid,
  output logic signed [OUT_W-1:0]      output_re,
  output logic signed [OUT_W-1:0]      output_im,
  output logic                         saturated
);
  localparam int PROD_W = IN_W + COEF_W;
  localparam int DROP = IN_F + COEF_F - OUT_F;

  logic signed [COEF_W-1:0] coeff_mem [0:NTAPS-1];
  logic signed [IN_W-1:0] delay_re [0:NTAPS-2];
  logic signed [IN_W-1:0] delay_im [0:NTAPS-2];
  logic signed [ACC_W-1:0] acc_re_comb;
  logic signed [ACC_W-1:0] acc_im_comb;
  logic signed [PROD_W-1:0] sample_re_ext, sample_im_ext;
  logic signed [PROD_W-1:0] coeff_ext;
  logic signed [PROD_W-1:0] product_re_tmp, product_im_tmp;
  logic signed [OUT_W-1:0] quant_re;
  logic signed [OUT_W-1:0] quant_im;
  logic sat_re, sat_im;
  integer k;

  cdma_quantize #(.IN_W(ACC_W), .OUT_W(OUT_W), .DROP(DROP)) q_re (
    .din(acc_re_comb), .dout(quant_re), .saturated(sat_re)
  );
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(OUT_W), .DROP(DROP)) q_im (
    .din(acc_im_comb), .dout(quant_im), .saturated(sat_im)
  );

  always @* begin
    acc_re_comb = '0;
    acc_im_comb = '0;
    sample_re_ext = {{(PROD_W-IN_W){sample_re[IN_W-1]}}, sample_re};
    sample_im_ext = {{(PROD_W-IN_W){sample_im[IN_W-1]}}, sample_im};
    coeff_ext = {{(PROD_W-COEF_W){coeff_mem[0][COEF_W-1]}}, coeff_mem[0]};
    product_re_tmp = sample_re_ext * coeff_ext;
    product_im_tmp = sample_im_ext * coeff_ext;
    acc_re_comb = acc_re_comb + product_re_tmp;
    acc_im_comb = acc_im_comb + product_im_tmp;
    if (!frame_start) begin
      for (k = 1; k < NTAPS; k = k + 1) begin
        sample_re_ext = {{(PROD_W-IN_W){delay_re[k-1][IN_W-1]}}, delay_re[k-1]};
        sample_im_ext = {{(PROD_W-IN_W){delay_im[k-1][IN_W-1]}}, delay_im[k-1]};
        coeff_ext = {{(PROD_W-COEF_W){coeff_mem[k][COEF_W-1]}}, coeff_mem[k]};
        product_re_tmp = sample_re_ext * coeff_ext;
        product_im_tmp = sample_im_ext * coeff_ext;
        acc_re_comb = acc_re_comb + product_re_tmp;
        acc_im_comb = acc_im_comb + product_im_tmp;
      end
    end
  end

  integer i;
  always_ff @(posedge clk) begin
    if (rst) begin
      output_valid <= 1'b0;
      output_re <= '0;
      output_im <= '0;
      saturated <= 1'b0;
      for (i = 0; i < NTAPS-1; i = i + 1) begin
        delay_re[i] <= '0;
        delay_im[i] <= '0;
      end
    end else begin
      if (coeff_we)
        coeff_mem[coeff_addr] <= coeff_value;
      output_valid <= sample_valid;
      saturated <= sample_valid & (sat_re | sat_im);
      if (sample_valid) begin
        output_re <= quant_re;
        output_im <= quant_im;
        if (frame_start) begin
          for (i = 0; i < NTAPS-1; i = i + 1) begin
            delay_re[i] <= '0;
            delay_im[i] <= '0;
          end
        end else begin
          for (i = NTAPS-2; i > 0; i = i - 1) begin
            delay_re[i] <= delay_re[i-1];
            delay_im[i] <= delay_im[i-1];
          end
          if (NTAPS > 1) begin
            delay_re[0] <= sample_re;
            delay_im[0] <= sample_im;
          end
        end
      end
    end
  end
endmodule
