// Tap order, per-product saturation and per-add saturation match fixed_fir.
module cdma_fir_complex #(
  parameter int NTAPS = 48,
  parameter int IN_W = 9,
  parameter int IN_F = 6,
  parameter int COEF_W = 11,
  parameter int COEF_F = 10,
  parameter int ACC_W = 20,
  parameter int ACC_F = 16,
  parameter int OUT_W = 10,
  parameter int OUT_F = 8,
  parameter int PRODUCT_W = IN_W + COEF_W - 1,
  parameter int PRODUCT_F = IN_F + COEF_F,
  parameter int ADDR_W = (NTAPS > 1) ? $clog2(NTAPS) : 1
) (
  input  logic                         clk,
  input  logic                         rst,
  input  logic                         frame_start,
  input  logic                         sample_valid,
  input  logic signed [IN_W-1:0]       sample_re,
  input  logic signed [IN_W-1:0]       sample_im,
  input  logic                         coeff_we,
  input  logic [ADDR_W-1:0]           coeff_addr,
  input  logic signed [COEF_W-1:0]    coeff_value,
  output logic                         output_valid,
  output logic signed [OUT_W-1:0]     output_re,
  output logic signed [OUT_W-1:0]     output_im,
  output logic                         saturated
);
  localparam int RAW_W = IN_W + COEF_W;
  localparam int ALIGN_W = PRODUCT_W + ((ACC_F > PRODUCT_F) ? ACC_F - PRODUCT_F : 0);
  localparam int ADD_W = ((ACC_W > ALIGN_W) ? ACC_W : ALIGN_W) + 1;

  logic signed [COEF_W-1:0] coeff_mem [0:NTAPS-1];
  logic signed [IN_W-1:0] delay_re [0:NTAPS-1];
  logic signed [IN_W-1:0] delay_im [0:NTAPS-1];
  logic signed [ACC_W-1:0] acc_re [0:NTAPS];
  logic signed [ACC_W-1:0] acc_im [0:NTAPS];
  logic [NTAPS-1:0] tap_saturation;
  logic signed [OUT_W-1:0] quant_re, quant_im;
  logic out_sat_re, out_sat_im;

  assign acc_re[0] = '0;
  assign acc_im[0] = '0;

  for (genvar tap = 0; tap < NTAPS; tap = tap + 1) begin : g_tap
    logic signed [IN_W-1:0] tap_re, tap_im;
    logic signed [RAW_W-1:0] raw_re, raw_im;
    logic signed [PRODUCT_W-1:0] product_re, product_im;
    logic signed [ALIGN_W-1:0] aligned_re, aligned_im;
    logic signed [ADD_W-1:0] sum_re, sum_im;
    logic product_sat_re, product_sat_im, sum_sat_re, sum_sat_im;

    if (tap == 0) begin : g_input
      assign tap_re = sample_re;
      assign tap_im = sample_im;
    end else begin : g_history
      assign tap_re = frame_start ? '0 : delay_re[tap-1];
      assign tap_im = frame_start ? '0 : delay_im[tap-1];
    end
    if (tap < NTAPS-1) begin : g_delay
      always_ff @(posedge clk) begin
        if (rst || (frame_start && !sample_valid)) begin
          delay_re[tap] <= '0;
          delay_im[tap] <= '0;
        end else if (sample_valid) begin
          delay_re[tap] <= tap_re;
          delay_im[tap] <= tap_im;
        end
      end
    end

    assign raw_re = RAW_W'(tap_re) * RAW_W'(coeff_mem[tap]);
    assign raw_im = RAW_W'(tap_im) * RAW_W'(coeff_mem[tap]);
    assign sum_re = ADD_W'(acc_re[tap]) + ADD_W'(aligned_re);
    assign sum_im = ADD_W'(acc_im[tap]) + ADD_W'(aligned_im);
    assign tap_saturation[tap] = product_sat_re | product_sat_im | sum_sat_re | sum_sat_im;

    cdma_quantize #(.IN_W(RAW_W), .OUT_W(PRODUCT_W), .DROP(IN_F + COEF_F - PRODUCT_F)) u_product_re (
      .din(raw_re), .dout(product_re), .saturated(product_sat_re)
    );
    cdma_quantize #(.IN_W(RAW_W), .OUT_W(PRODUCT_W), .DROP(IN_F + COEF_F - PRODUCT_F)) u_product_im (
      .din(raw_im), .dout(product_im), .saturated(product_sat_im)
    );
    cdma_quantize #(.IN_W(PRODUCT_W), .OUT_W(ALIGN_W), .DROP(PRODUCT_F - ACC_F)) u_align_re (
      .din(product_re), .dout(aligned_re), .saturated()
    );
    cdma_quantize #(.IN_W(PRODUCT_W), .OUT_W(ALIGN_W), .DROP(PRODUCT_F - ACC_F)) u_align_im (
      .din(product_im), .dout(aligned_im), .saturated()
    );
    cdma_saturate #(.IN_W(ADD_W), .OUT_W(ACC_W)) u_acc_re (
      .din(sum_re), .dout(acc_re[tap+1]), .saturated(sum_sat_re)
    );
    cdma_saturate #(.IN_W(ADD_W), .OUT_W(ACC_W)) u_acc_im (
      .din(sum_im), .dout(acc_im[tap+1]), .saturated(sum_sat_im)
    );
  end

  cdma_quantize #(.IN_W(ACC_W), .OUT_W(OUT_W), .DROP(ACC_F - OUT_F)) u_output_re (
    .din(acc_re[NTAPS]), .dout(quant_re), .saturated(out_sat_re)
  );
  cdma_quantize #(.IN_W(ACC_W), .OUT_W(OUT_W), .DROP(ACC_F - OUT_F)) u_output_im (
    .din(acc_im[NTAPS]), .dout(quant_im), .saturated(out_sat_im)
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      output_valid <= 1'b0;
      output_re <= '0;
      output_im <= '0;
      saturated <= 1'b0;
    end else begin
      if (coeff_we && (ADDR_W+1)'(coeff_addr) < (ADDR_W+1)'(NTAPS))
        coeff_mem[coeff_addr] <= coeff_value;
      output_valid <= sample_valid;
      saturated <= sample_valid && ((|tap_saturation) || out_sat_re || out_sat_im);
      if (sample_valid) begin
        output_re <= quant_re;
        output_im <= quant_im;
      end
    end
  end
endmodule
