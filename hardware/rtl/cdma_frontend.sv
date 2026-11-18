`include "cdma_widths.svh"
// Apply the block gain before code quantization and undo it on the ADC grid.
module cdma_adc_quantizer #(
  parameter int IN_W = `CDMA_ADC_IN_W,
  parameter int IN_F = `CDMA_ADC_IN_F,
  parameter int CODE_W = `CDMA_ADC_CODE_W,
  parameter int CODE_F = `CDMA_ADC_CODE_F,
  parameter int EXP_W = `CDMA_ADC_EXP_W,
  parameter int PHYSICAL_W = `CDMA_ADC_PHYSICAL_W,
  parameter int PHYSICAL_F = `CDMA_ADC_PHYSICAL_F
) (
  input  logic signed [IN_W-1:0]       sample_re, sample_im,
  input  logic signed [EXP_W-1:0]      block_exponent,
  output logic signed [CODE_W-1:0]     code_re, code_im,
  output logic signed [PHYSICAL_W-1:0] physical_re, physical_im,
  output logic                         saturated
);
  localparam int EXP_RANGE = 1 << (EXP_W-1);
  localparam int CODE_MAX_LEFT = (EXP_RANGE + CODE_F > IN_F) ? EXP_RANGE + CODE_F - IN_F : 0;
  localparam int PHYSICAL_MAX_LEFT = (EXP_RANGE + PHYSICAL_F > CODE_F) ?
                                     EXP_RANGE + PHYSICAL_F - CODE_F : 0;
  localparam int SHIFT_W = $clog2(EXP_RANGE + IN_F + CODE_F + PHYSICAL_F + 1) + 1;
  logic signed [SHIFT_W-1:0] code_drop, physical_drop;
  logic code_sat_re, code_sat_im, physical_sat_re, physical_sat_im;

  assign code_drop = SHIFT_W'(IN_F-CODE_F) - SHIFT_W'(block_exponent);
  assign physical_drop = SHIFT_W'(CODE_F-PHYSICAL_F) + SHIFT_W'(block_exponent);
  assign saturated = code_sat_re || code_sat_im || physical_sat_re || physical_sat_im;

  cdma_dynamic_quantize #(
    .IN_W(IN_W), .OUT_W(CODE_W), .SHIFT_W(SHIFT_W), .MAX_LEFT(CODE_MAX_LEFT)
  ) u_code_re (
    .din(sample_re), .drop(code_drop), .dout(code_re), .saturated(code_sat_re)
  );
  cdma_dynamic_quantize #(
    .IN_W(IN_W), .OUT_W(CODE_W), .SHIFT_W(SHIFT_W), .MAX_LEFT(CODE_MAX_LEFT)
  ) u_code_im (
    .din(sample_im), .drop(code_drop), .dout(code_im), .saturated(code_sat_im)
  );
  cdma_dynamic_quantize #(
    .IN_W(CODE_W), .OUT_W(PHYSICAL_W), .SHIFT_W(SHIFT_W), .MAX_LEFT(PHYSICAL_MAX_LEFT)
  ) u_physical_re (
    .din(code_re), .drop(physical_drop), .dout(physical_re), .saturated(physical_sat_re)
  );
  cdma_dynamic_quantize #(
    .IN_W(CODE_W), .OUT_W(PHYSICAL_W), .SHIFT_W(SHIFT_W), .MAX_LEFT(PHYSICAL_MAX_LEFT)
  ) u_physical_im (
    .din(code_im), .drop(physical_drop), .dout(physical_im), .saturated(physical_sat_im)
  );
endmodule

// Buffer the detector window and replay it with the resulting block exponent.
// External scratch RAM uses a single port and one cycle of read latency.
module cdma_block_agc #(
  parameter int IN_W = `CDMA_ADC_IN_W,
  parameter int IN_F = `CDMA_ADC_IN_F,
  parameter int EXP_W = `CDMA_ADC_EXP_W,
  parameter int DETECTOR_W = `CDMA_AGC_DETECTOR_W,
  parameter int DETECTOR_F = `CDMA_AGC_DETECTOR_F,
  parameter int SQUARE_W = `CDMA_AGC_SQUARE_W,
  parameter int ACC_W = `CDMA_AGC_ACC_W,
  parameter int DETECTOR_SAMPLES = `CDMA_AGC_SAMPLES,
  parameter int SCRATCH_ADDR_W = (DETECTOR_SAMPLES > 1) ? $clog2(DETECTOR_SAMPLES) : 1,
  parameter bit EXTERNAL_SCRATCH = 1'b0
) (
  input logic clk, rst, frame_start, input_valid, input_last,
  output logic input_ready,
  input logic signed [IN_W-1:0] input_re, input_im,
  output logic output_valid, output_start, output_last,
  output logic signed [IN_W-1:0] output_re, output_im,
  output logic signed [EXP_W-1:0] block_exponent,
  output logic scratch_write_en, scratch_read_en,
  output logic [SCRATCH_ADDR_W-1:0] scratch_addr,
  output logic [2*IN_W-1:0] scratch_write_data,
  input logic [2*IN_W-1:0] scratch_read_data
);
  localparam int EXP_LIMIT = 16;
  localparam int COUNT_W = $clog2(DETECTOR_SAMPLES + 1);
  localparam int SQUARE_FULL_W = 2*DETECTOR_W;
  localparam int THRESH_EXTRA_F = (2*EXP_LIMIT + 1 > 2*DETECTOR_F) ?
                                   2*EXP_LIMIT + 1 - 2*DETECTOR_F : 0;
  localparam int HIGH_SHIFT_MAX = 2*DETECTOR_F + 2*EXP_LIMIT + 1 + THRESH_EXTRA_F;
  localparam int THRESH_W = (HIGH_SHIFT_MAX + COUNT_W > ACC_W + THRESH_EXTRA_F) ?
                            HIGH_SHIFT_MAX + COUNT_W : ACC_W + THRESH_EXTRA_F;
  localparam int THRESH_SHIFT_W = $clog2(HIGH_SHIFT_MAX + 1);

  typedef enum logic [2:0] {IDLE, COLLECT, FIND_GAIN, REPLAY, LIVE} state_t;
  state_t state;
  logic [COUNT_W-1:0] captured_count, read_index;
  logic captured_last, replay_valid, replay_first, replay_last;
  logic [2*IN_W-1:0] read_word;
  logic accept_input, capture_input, last_capture, last_read;
  logic signed [DETECTOR_W-1:0] detected_re, detected_im;
  logic signed [SQUARE_FULL_W-1:0] square_re, square_im;
  logic signed [SQUARE_FULL_W:0] square_sum;
  logic signed [SQUARE_W-1:0] sample_power;
  logic signed [ACC_W-1:0] power_accum, next_power;
  logic [THRESH_SHIFT_W-1:0] low_shift;
  logic [THRESH_W-1:0] scaled_power, threshold_high, threshold_low;

  assign input_ready = !rst && ((state == IDLE && frame_start) || state == COLLECT ||
                                 (state == LIVE && !replay_valid && !captured_last));
  assign accept_input = input_ready && input_valid;
  assign capture_input = accept_input && (state == IDLE || state == COLLECT);
  assign last_capture = (captured_count == COUNT_W'(DETECTOR_SAMPLES-1)) || input_last;
  assign last_read = read_index == captured_count - 1'b1;

  assign scratch_write_en = capture_input;
  assign scratch_read_en = state == REPLAY && !rst;
  assign scratch_addr = (state == REPLAY) ? SCRATCH_ADDR_W'(read_index) : SCRATCH_ADDR_W'(captured_count);
  assign scratch_write_data = {input_re, input_im};

  generate
    if (EXTERNAL_SCRATCH) begin : g_external_scratch
      assign read_word = scratch_read_data;
    end else begin : g_internal_scratch
      logic [2*IN_W-1:0] samples [0:DETECTOR_SAMPLES-1];
      always_ff @(posedge clk) begin
        if (scratch_write_en)
          samples[scratch_addr] <= scratch_write_data;
        if (scratch_read_en)
          read_word <= samples[scratch_addr];
      end
    end
  endgenerate

  assign output_valid = !rst && (replay_valid || (state == LIVE && accept_input));
  assign output_start = output_valid && replay_valid && replay_first;
  assign output_last = output_valid && (replay_valid ? replay_last : input_last);
  assign output_re = replay_valid ? $signed(read_word[2*IN_W-1:IN_W]) : input_re;
  assign output_im = replay_valid ? $signed(read_word[IN_W-1:0]) : input_im;

  cdma_quantize #(.IN_W(IN_W), .OUT_W(DETECTOR_W), .DROP(IN_F - DETECTOR_F)) u_detector_re (
    .din(input_re), .dout(detected_re), .saturated()
  );
  cdma_quantize #(.IN_W(IN_W), .OUT_W(DETECTOR_W), .DROP(IN_F - DETECTOR_F)) u_detector_im (
    .din(input_im), .dout(detected_im), .saturated()
  );
  assign square_re = SQUARE_FULL_W'(detected_re) * SQUARE_FULL_W'(detected_re);
  assign square_im = SQUARE_FULL_W'(detected_im) * SQUARE_FULL_W'(detected_im);
  assign square_sum = (SQUARE_FULL_W+1)'(square_re) + (SQUARE_FULL_W+1)'(square_im);
  cdma_saturate #(.IN_W(SQUARE_FULL_W+1), .OUT_W(SQUARE_W)) u_square (
    .din(square_sum), .dout(sample_power), .saturated()
  );
  cdma_sat_add #(.IN_W(ACC_W), .OUT_W(ACC_W)) u_power (
    .a(power_accum), .b(ACC_W'(sample_power)), .y(next_power), .saturated()
  );

  // MATLAB compares s with n * 2^(-2*e ± 1). Scale the thresholds
  // and power to a common integer grid, even when e is at its limit.
  assign low_shift = THRESH_SHIFT_W'(2*DETECTOR_F - 1 + THRESH_EXTRA_F) -
                     (THRESH_SHIFT_W'(block_exponent) <<< 1);
  assign scaled_power = THRESH_W'($unsigned(power_accum)) << THRESH_EXTRA_F;
  assign threshold_low = THRESH_W'(captured_count) << low_shift;
  assign threshold_high = threshold_low << 2;

  always_ff @(posedge clk) begin
    if (rst) begin
      state <= IDLE;
      captured_count <= '0;
      read_index <= '0;
      captured_last <= 1'b0;
      replay_valid <= 1'b0;
      replay_first <= 1'b0;
      replay_last <= 1'b0;
      power_accum <= '0;
      block_exponent <= '0;
    end else begin
      replay_valid <= scratch_read_en;
      if (capture_input) begin
        captured_count <= captured_count + 1'b1;
        power_accum <= next_power;
        if (last_capture) begin
          captured_last <= input_last;
          read_index <= '0;
          state <= FIND_GAIN;
        end else begin
          state <= COLLECT;
        end
      end else begin
        case (state)
          IDLE: if (frame_start) state <= COLLECT;
          FIND_GAIN: begin
            if (scaled_power > threshold_high && block_exponent > -EXP_W'(EXP_LIMIT))
              block_exponent <= block_exponent - 1'b1;
            else if (scaled_power < threshold_low && block_exponent < EXP_W'(EXP_LIMIT))
              block_exponent <= block_exponent + 1'b1;
            else
              state <= REPLAY;
          end
          REPLAY: begin
            replay_first <= read_index == 0;
            replay_last <= last_read && captured_last;
            read_index <= read_index + 1'b1;
            if (last_read)
              state <= LIVE;
          end
          LIVE: begin
            if (captured_last || (accept_input && input_last)) begin
              state <= IDLE;
              captured_count <= '0;
              power_accum <= '0;
              block_exponent <= '0;
            end
          end
          default: begin end
        endcase
      end
    end
  end
endmodule

module cdma_matched_filter #(
  parameter int NTAPS = `CDMA_FIR_TAPS,
  parameter int IN_W = `CDMA_MF_IN_W,
  parameter int IN_F = `CDMA_MF_IN_F,
  parameter int COEF_W = `CDMA_MF_COEF_W,
  parameter int COEF_F = `CDMA_MF_COEF_F,
  parameter int ACC_W = `CDMA_MF_ACC_W,
  parameter int ACC_F = `CDMA_MF_ACC_F,
  parameter int OUT_W = `CDMA_MF_OUT_W,
  parameter int OUT_F = `CDMA_MF_OUT_F,
  parameter int PRODUCT_W = `CDMA_MF_PRODUCT_W,
  parameter int PRODUCT_F = `CDMA_MF_PRODUCT_F,
  parameter int ADDR_W = (NTAPS > 1) ? $clog2(NTAPS) : 1
) (
  input logic clk, rst, frame_start, sample_valid,
  input logic signed [IN_W-1:0] sample_re, sample_im,
  input logic coeff_we,
  input logic [ADDR_W-1:0] coeff_addr,
  input logic signed [COEF_W-1:0] coeff_value,
  output logic output_valid,
  output logic signed [OUT_W-1:0] output_re, output_im,
  output logic saturated
);
  cdma_fir_complex #(
    .NTAPS(NTAPS), .IN_W(IN_W), .IN_F(IN_F), .COEF_W(COEF_W), .COEF_F(COEF_F),
    .ACC_W(ACC_W), .ACC_F(ACC_F), .OUT_W(OUT_W), .OUT_F(OUT_F),
    .PRODUCT_W(PRODUCT_W), .PRODUCT_F(PRODUCT_F), .ADDR_W(ADDR_W)
  ) u_mf (
    .clk, .rst, .frame_start, .sample_valid, .sample_re, .sample_im,
    .coeff_we, .coeff_addr, .coeff_value, .output_valid, .output_re,
    .output_im, .saturated
  );
endmodule

// Treat channel words as signed samples floored on the input grid. Use at
// least CODE_F + 17 fractional bits to preserve every ADC decision boundary.
// Drop the combined Tx/Rx FIR delay to match syncrake_step('MatchFilter').
module cdma_rx_frontend #(
  parameter int CHANNEL_W = `CDMA_ADC_IN_W,
  parameter int CHANNEL_F = `CDMA_ADC_IN_F,
  parameter int CODE_W = `CDMA_ADC_CODE_W,
  parameter int CODE_F = `CDMA_ADC_CODE_F,
  parameter int PHYSICAL_W = `CDMA_ADC_PHYSICAL_W,
  parameter int PHYSICAL_F = `CDMA_ADC_PHYSICAL_F,
  parameter int EXP_W = `CDMA_ADC_EXP_W,
  parameter int FIR_TAPS = `CDMA_FIR_TAPS,
  parameter int MF_IN_W = `CDMA_MF_IN_W,
  parameter int MF_IN_F = `CDMA_MF_IN_F,
  parameter int MF_OUT_W = `CDMA_MF_OUT_W,
  parameter int MF_COEF_W = `CDMA_MF_COEF_W,
  parameter int GROUP_DELAY = FIR_TAPS-1,
  parameter int COEFF_ADDR_W = (FIR_TAPS > 1) ? $clog2(FIR_TAPS) : 1,
  parameter int AGC_SAMPLES = `CDMA_AGC_SAMPLES,
  parameter int SCRATCH_ADDR_W = (AGC_SAMPLES > 1) ? $clog2(AGC_SAMPLES) : 1,
  parameter bit EXTERNAL_SCRATCH = 1'b0
) (
  input logic clk, rst, frame_start, input_valid, input_last,
  output logic input_ready,
  input logic signed [CHANNEL_W-1:0] input_re, input_im,
  input logic coeff_we,
  input logic [COEFF_ADDR_W-1:0] coeff_addr,
  input logic signed [MF_COEF_W-1:0] coeff_value,
  output logic output_valid, output_start, output_last,
  output logic signed [MF_OUT_W-1:0] output_re, output_im,
  output logic adc_valid, adc_start, adc_last,
  output logic signed [CODE_W-1:0] adc_code_re, adc_code_im,
  output logic signed [PHYSICAL_W-1:0] adc_physical_re, adc_physical_im,
  output logic signed [EXP_W-1:0] block_exponent,
  output logic adc_saturated, mf_saturated,
  output logic scratch_write_en, scratch_read_en,
  output logic [SCRATCH_ADDR_W-1:0] scratch_addr,
  output logic [2*CHANNEL_W-1:0] scratch_write_data,
  input logic [2*CHANNEL_W-1:0] scratch_read_data
);
  localparam int DISCARD_W = (GROUP_DELAY > 0) ? $clog2(GROUP_DELAY+1) : 1;
  logic signed [CHANNEL_W-1:0] held_re, held_im;
  logic signed [MF_IN_W-1:0] mf_input_re, mf_input_im;
  logic raw_mf_valid, raw_mf_sat, keep_output, first_kept;
  logic keep_sample;
  logic [DISCARD_W-1:0] discard_count;

  cdma_block_agc #(
    .IN_W(CHANNEL_W), .IN_F(CHANNEL_F), .EXP_W(EXP_W),
    .DETECTOR_SAMPLES(AGC_SAMPLES), .SCRATCH_ADDR_W(SCRATCH_ADDR_W),
    .EXTERNAL_SCRATCH(EXTERNAL_SCRATCH)
  ) u_agc (
    .clk, .rst, .frame_start, .input_valid, .input_last, .input_ready, .input_re, .input_im,
    .output_valid(adc_valid), .output_start(adc_start), .output_last(adc_last),
    .output_re(held_re), .output_im(held_im), .block_exponent,
    .scratch_write_en, .scratch_read_en, .scratch_addr, .scratch_write_data, .scratch_read_data
  );
  cdma_adc_quantizer #(
    .IN_W(CHANNEL_W), .IN_F(CHANNEL_F), .CODE_W(CODE_W), .CODE_F(CODE_F),
    .EXP_W(EXP_W), .PHYSICAL_W(PHYSICAL_W), .PHYSICAL_F(PHYSICAL_F)
  ) u_adc (
    .sample_re(held_re), .sample_im(held_im), .block_exponent,
    .code_re(adc_code_re), .code_im(adc_code_im),
    .physical_re(adc_physical_re), .physical_im(adc_physical_im), .saturated(adc_saturated)
  );
  cdma_quantize #(.IN_W(PHYSICAL_W), .OUT_W(MF_IN_W), .DROP(PHYSICAL_F - MF_IN_F)) u_mf_input_re (
    .din(adc_physical_re), .dout(mf_input_re), .saturated()
  );
  cdma_quantize #(.IN_W(PHYSICAL_W), .OUT_W(MF_IN_W), .DROP(PHYSICAL_F - MF_IN_F)) u_mf_input_im (
    .din(adc_physical_im), .dout(mf_input_im), .saturated()
  );
  cdma_matched_filter #(
    .NTAPS(FIR_TAPS), .IN_W(MF_IN_W), .IN_F(MF_IN_F),
    .COEF_W(MF_COEF_W), .OUT_W(MF_OUT_W), .ADDR_W(COEFF_ADDR_W)
  ) u_mf (
    .clk, .rst, .frame_start(adc_start), .sample_valid(adc_valid),
    .sample_re(mf_input_re), .sample_im(mf_input_im), .coeff_we, .coeff_addr, .coeff_value,
    .output_valid(raw_mf_valid), .output_re, .output_im, .saturated(raw_mf_sat)
  );

  assign keep_sample = adc_start ? GROUP_DELAY == 0 : discard_count == 0;
  assign output_valid = raw_mf_valid && keep_output;
  assign mf_saturated = output_valid && raw_mf_sat;

  always_ff @(posedge clk) begin
    if (rst) begin
      discard_count <= '0;
      first_kept <= 1'b0;
      keep_output <= 1'b0;
      output_start <= 1'b0;
      output_last <= 1'b0;
    end else begin
      keep_output <= adc_valid && keep_sample;
      output_start <= adc_valid && keep_sample && (adc_start || first_kept);
      output_last <= adc_valid && keep_sample && adc_last;
      if (adc_valid) begin
        if (adc_start) begin
          discard_count <= (GROUP_DELAY > 0) ? DISCARD_W'(GROUP_DELAY - 1) : '0;
          first_kept <= GROUP_DELAY > 0;
        end else if (discard_count != 0) begin
          discard_count <= discard_count - 1'b1;
        end else begin
          first_kept <= 1'b0;
        end
      end
    end
  end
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
