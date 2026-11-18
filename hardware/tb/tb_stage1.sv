`timescale 1ns/1ps
// Bit-exact smoke/golden test. The expected ChannelSum words are kept in a
// mem file so a MATLAB exporter can replace them without changing this TB.
module tb_stage1;
  logic signed [4:0] ch0, ch1, ch2, sum;
  logic sum_sat;
  logic [4:0] expected_sum [0:2];
  integer errors;

  cdma_channel_sum #(.IN_W(5), .OUT_W(5)) dut_sum (
    .ch0(ch0), .ch1(ch1), .ch2(ch2), .sum(sum), .saturated(sum_sat)
  );

  logic signed [4:0] a_re, a_im;
  logic signed [10:0] b_re, b_im;
  logic signed [8:0] product_re, product_im;
  logic product_sat;
  cdma_complex_mul #(
    .A_W(5), .A_F(2), .B_W(11), .B_F(10), .OUT_W(9), .OUT_F(6)
  ) dut_mul (
    .a_re(a_re), .a_im(a_im), .b_re(b_re), .b_im(b_im),
    .y_re(product_re), .y_im(product_im), .saturated(product_sat)
  );

  logic clk, rst, frame_start, sample_valid, coeff_we;
  logic [0:0] coeff_addr;
  logic signed [10:0] coeff_value;
  logic signed [8:0] fir_in_re, fir_in_im;
  logic fir_valid;
  logic signed [9:0] fir_out_re, fir_out_im;
  logic fir_sat;
  cdma_fir_complex #(
    .NTAPS(2), .IN_W(9), .IN_F(6), .COEF_W(11), .COEF_F(10),
    .ACC_W(20), .ACC_F(16), .OUT_W(10), .OUT_F(8)
  ) dut_fir (
    .clk(clk), .rst(rst), .frame_start(frame_start),
    .sample_valid(sample_valid), .sample_re(fir_in_re), .sample_im(fir_in_im),
    .coeff_we(coeff_we), .coeff_addr(coeff_addr), .coeff_value(coeff_value),
    .output_valid(fir_valid), .output_re(fir_out_re), .output_im(fir_out_im),
    .saturated(fir_sat)
  );

  always #5 clk = ~clk;

  task check_sum;
    input integer index;
    input signed [4:0] v0;
    input signed [4:0] v1;
    input signed [4:0] v2;
    begin
      ch0 = v0; ch1 = v1; ch2 = v2;
      #1;
      if (sum !== $signed(expected_sum[index])) begin
        $display("ChannelSum mismatch %0d got %0d expected %0d", index, sum,
                 $signed(expected_sum[index]));
        errors = errors + 1;
      end
    end
  endtask

  initial begin
    $readmemh("hardware/tb/golden_channel_sum.mem", expected_sum);
    errors = 0;
    ch0 = 0; ch1 = 0; ch2 = 0;
    a_re = 4; a_im = 2; b_re = 11'sd512; b_im = -11'sd256;
    #1;
    if (product_re !== 9'sd40 || product_im !== 9'sd0 || product_sat) begin
      $display("complex multiply mismatch got (%0d,%0d)", product_re, product_im);
      errors = errors + 1;
    end
    a_re = -4; a_im = 2; b_re = 11'sd512; b_im = 11'sd256;
    #1;
    if (product_re !== -9'sd40 || product_im !== 9'sd0 || product_sat) begin
      $display("negative complex multiply mismatch got (%0d,%0d)", product_re, product_im);
      errors = errors + 1;
    end
    check_sum(0, 5'sd4, 5'sd2, -5'sd4);
    check_sum(1, 5'sd15, 5'sd15, 5'sd15);
    check_sum(2, -5'sd16, -5'sd16, -5'sd16);

    clk = 0; rst = 1; frame_start = 0; sample_valid = 0;
    coeff_we = 0; coeff_addr = 0; coeff_value = 0;
    fir_in_re = 0; fir_in_im = 0;
    repeat (2) @(posedge clk);
    rst = 0;
    // h[0] = 1.0 and h[1] = 0.0 in s(11,10).
    // s(11,10) tops out at 1023, so 1023 is the representable value nearest 1.
    @(negedge clk); coeff_we = 1; coeff_addr = 0; coeff_value = 11'sd1023;
    @(negedge clk); coeff_addr = 1; coeff_value = 11'sd0;
    @(negedge clk); coeff_we = 0; frame_start = 1; sample_valid = 1;
      fir_in_re = 9'sd32; fir_in_im = -9'sd16; // 0.5 - 0.25j
    @(posedge clk); #1;
    if (!fir_valid || fir_out_re !== 10'sd128 || fir_out_im !== -10'sd64) begin
      $display("FIR mismatch valid=%b output=(%0d,%0d)", fir_valid, fir_out_re, fir_out_im);
      errors = errors + 1;
    end
    @(negedge clk); frame_start = 0; sample_valid = 0;
    if (errors == 0)
      $display("TB PASS: ChannelSum, complex multiply and FIR match golden bits");
    else
      $display("TB FAIL: %0d mismatches", errors);
    $finish;
  end
endmodule

// Default script name is tb_<TOP>. Keep an alias so the generic hardware
// runner executes this golden test without a TOP-specific override.
module tb_cdma_stage1_core;
  tb_stage1 test_instance();
endmodule
