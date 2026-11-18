`include "cdma_widths.svh"
`include "cdma_rx_widths.svh"

// Buffered receive processing. At every rising edge with rd_valid asserted,
// the external sample RAM and conjugated PN sign ROM accept their addresses.
// Their registered responses are sampled on the following rising edge.
// Assert start for one cycle when idle, after the complete MF batch is stored.
module cdma_rx_batch #(
  parameter int SAMPLE_W = `CDMA_MF_OUT_W,
  parameter int SAMPLE_F = `CDMA_MF_OUT_F,
  parameter int CHIPS = 98304,
  parameter int NC = 2048,
  parameter int SEGMENTS = 48,
  parameter int OSR = 4,
  parameter int MIN_DELAY = 0,
  parameter int MAX_DELAY = 48,
  parameter int MIN_SEPARATION = 8,
  parameter int THRESHOLD = 2,
  parameter bit FORCE_INTEGER_CHIP_TIMING = 1'b0,
  parameter int PILOT_COEF = ((1 << (25-`CDMA_PILOT_DROP)) + CHIPS/2)/CHIPS,
  parameter int AMPLITUDE_COEF = 1,
  parameter int CHIP_ADDR_W = $clog2(CHIPS),
  parameter int SAMPLE_ADDR_W = $clog2(CHIPS*OSR+MAX_DELAY),
  parameter int DELAY_W = $clog2(MAX_DELAY+1),
  parameter int ENERGY_W = `CDMA_SEARCH_ACC_W,
  parameter int PILOT_W = `CDMA_PILOT_OUT_W,
  parameter int SOFT_W = `CDMA_SOFT_W
) (
  input  logic clk, rst, start,
  output logic busy, done,
  output logic rd_valid,
  output logic [SAMPLE_ADDR_W-1:0] rd_sample_addr,
  output logic [CHIP_ADDR_W-1:0] rd_chip_addr,
  input  logic signed [SAMPLE_W-1:0] rd_sample_re, rd_sample_im,
  input  logic rd_pn_negative_re, rd_pn_negative_im,
  output logic metric_valid,
  output logic [DELAY_W-1:0] metric_delay,
  output logic signed [ENERGY_W-1:0] metric,
  output logic search_valid, lock,
  output logic [DELAY_W-1:0] path0, path1, strongest,
  output logic h_valid,
  output logic signed [PILOT_W-1:0] h0_re, h0_im, h1_re, h1_im,
  input  logic soft_ready,
  output logic soft_valid, soft_last,
  output logic signed [SOFT_W-1:0] soft_out
);
  localparam int WALSH_CHIPS = 64;
  localparam int SEARCH_CHIPS = NC*SEGMENTS;
  localparam int SYMBOL_W = `CDMA_RAKE_SYMBOL_W;
  localparam int SYMBOL_COUNT_W = CHIPS > WALSH_CHIPS ? $clog2(CHIPS/WALSH_CHIPS) : 1;
  localparam int SEGMENT_COUNT_W = NC > 1 ? $clog2(NC) : 1;
  localparam logic [CHIP_ADDR_W-1:0] LAST_CHIP = CHIP_ADDR_W'(CHIPS-1);
  localparam logic [CHIP_ADDR_W-1:0] LAST_SEARCH_CHIP = CHIP_ADDR_W'(SEARCH_CHIPS-1);
  localparam logic [CHIP_ADDR_W-1:0] LAST_SYMBOL_BASE = CHIP_ADDR_W'(CHIPS-WALSH_CHIPS);
  localparam logic [SEGMENT_COUNT_W-1:0] LAST_SEGMENT_CHIP = SEGMENT_COUNT_W'(NC-1);

  typedef enum logic [3:0] {
    IDLE, SEARCH, WAIT_SEARCH, PILOT, WAIT_PILOT, RAKE, WAIT_RAKE, EMIT, ZERO_SOFT
  } phase_t;
  phase_t phase, response_phase;

  logic [CHIP_ADDR_W-1:0] chip_index, symbol_base;
  logic [SEGMENT_COUNT_W-1:0] segment_chip;
  logic [DELAY_W-1:0] delay_index, selected_delay;
  logic finger, segment_last, candidate_last, finger_last, walsh_last;
  logic response_segment_last, response_candidate_last, response_finger_last;
  logic response_walsh_last, response_finger, response_walsh_negative;
  logic [DELAY_W-1:0] response_delay;
  logic signed [SYMBOL_W-1:0] symbol_re, symbol_im, z0_re, z0_im;
  logic symbol_valid, symbol_finger;
  logic signed [SOFT_W-1:0] rake_soft, soft_reg;
  logic [SYMBOL_COUNT_W-1:0] zero_symbols;

  function automatic logic [DELAY_W-1:0] finger_delay(input logic [DELAY_W-1:0] delay_samples);
    int unsigned rounded;
    if (FORCE_INTEGER_CHIP_TIMING) begin
      rounded = ((2*32'(delay_samples)+OSR)/(2*OSR))*OSR;
      if (rounded > (MAX_DELAY/OSR)*OSR)
        rounded = (MAX_DELAY/OSR)*OSR;
      finger_delay = DELAY_W'(rounded);
    end else begin
      finger_delay = delay_samples;
    end
  endfunction

  assign busy = phase != IDLE;
  assign rd_valid = phase == SEARCH || phase == PILOT || phase == RAKE;
  assign rd_chip_addr = chip_index;
  assign selected_delay = phase == SEARCH ? delay_index : finger_delay(finger ? path1 : path0);
  assign rd_sample_addr = SAMPLE_ADDR_W'(chip_index)*SAMPLE_ADDR_W'(OSR) +
                          SAMPLE_ADDR_W'(selected_delay);
  assign segment_last = segment_chip == LAST_SEGMENT_CHIP;
  assign candidate_last = chip_index == LAST_SEARCH_CHIP;
  assign finger_last = chip_index == LAST_CHIP;
  assign walsh_last = &chip_index[5:0];

  cdma_searcher_correlator #(.SAMPLE_W(SAMPLE_W), .SAMPLE_F(SAMPLE_F), .ENERGY_W(ENERGY_W)) correlate (
    .clk(clk), .rst(rst), .chip_valid(response_phase == SEARCH),
    .segment_last(response_segment_last), .candidate_last(response_candidate_last),
    .sample_re(rd_sample_re), .sample_im(rd_sample_im),
    .pn_negative_re(rd_pn_negative_re), .pn_negative_im(rd_pn_negative_im),
    .metric_valid(metric_valid), .metric(metric)
  );
  cdma_searcher_decision #(
    .MIN_DELAY(MIN_DELAY), .MAX_DELAY(MAX_DELAY), .MIN_SEPARATION(MIN_SEPARATION),
    .THRESHOLD(THRESHOLD), .ENERGY_W(ENERGY_W), .DELAY_W(DELAY_W)
  ) decide_path (
    .clk(clk), .rst(rst), .metric_valid(metric_valid), .metric(metric),
    .result_valid(search_valid), .lock(lock), .path0(path0), .path1(path1), .strongest(strongest)
  );
  cdma_pilot_estimator #(
    .SAMPLE_W(SAMPLE_W), .SAMPLE_F(SAMPLE_F), .OUT_W(PILOT_W), .PILOT_COEF(PILOT_COEF)
  ) pilot (
    .clk(clk), .rst(rst), .chip_valid(response_phase == PILOT),
    .finger_last(response_finger_last), .finger_id(response_finger),
    .sample_re(rd_sample_re), .sample_im(rd_sample_im),
    .pn_negative_re(rd_pn_negative_re), .pn_negative_im(rd_pn_negative_im),
    .h_valid(h_valid), .h0_re(h0_re), .h0_im(h0_im), .h1_re(h1_re), .h1_im(h1_im)
  );
  cdma_rake_despreader #(
    .SAMPLE_W(SAMPLE_W), .SAMPLE_F(SAMPLE_F), .AMPLITUDE_COEF(AMPLITUDE_COEF), .SYMBOL_W(SYMBOL_W)
  ) rake (
    .clk(clk), .rst(rst), .chip_valid(response_phase == RAKE), .chip_last(response_walsh_last),
    .finger_id(response_finger), .walsh_negative(response_walsh_negative),
    .sample_re(rd_sample_re), .sample_im(rd_sample_im),
    .pn_negative_re(rd_pn_negative_re), .pn_negative_im(rd_pn_negative_im),
    .symbol_valid(symbol_valid), .symbol_finger(symbol_finger), .symbol_re(symbol_re), .symbol_im(symbol_im)
  );
  cdma_rake_combiner #(.SYMBOL_W(SYMBOL_W), .PILOT_W(PILOT_W), .SOFT_W(SOFT_W)) combine (
    .z0_re(z0_re), .z0_im(z0_im), .z1_re(symbol_re), .z1_im(symbol_im),
    .h0_re(h0_re), .h0_im(h0_im), .h1_re(h1_re), .h1_im(h1_im), .soft_out(rake_soft)
  );

  assign soft_valid = phase == EMIT || phase == ZERO_SOFT;
  assign soft_last = (phase == EMIT && symbol_base == LAST_SYMBOL_BASE) ||
                     (phase == ZERO_SOFT && zero_symbols == SYMBOL_COUNT_W'(CHIPS/WALSH_CHIPS-1));
  assign soft_out = phase == ZERO_SOFT ? '0 : soft_reg;

  always_ff @(posedge clk) begin
    if (rst) begin
      response_phase <= IDLE;
      response_segment_last <= 1'b0;
      response_candidate_last <= 1'b0;
      response_finger_last <= 1'b0;
      response_walsh_last <= 1'b0;
      response_walsh_negative <= 1'b0;
      response_finger <= 1'b0;
      response_delay <= '0;
      metric_delay <= '0;
      z0_re <= '0;
      z0_im <= '0;
    end else begin
      response_phase <= phase;
      response_segment_last <= segment_last;
      response_candidate_last <= candidate_last;
      response_finger_last <= finger_last;
      response_walsh_last <= walsh_last;
      response_walsh_negative <= chip_index[0];
      response_finger <= finger;
      response_delay <= delay_index;
      if (response_phase == SEARCH && response_candidate_last)
        metric_delay <= response_delay;
      if (symbol_valid && !symbol_finger) begin
        z0_re <= symbol_re;
        z0_im <= symbol_im;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      phase <= IDLE;
      done <= 1'b0;
      chip_index <= '0;
      delay_index <= DELAY_W'(MIN_DELAY);
      segment_chip <= '0;
      finger <= 1'b0;
      symbol_base <= '0;
      zero_symbols <= '0;
      soft_reg <= '0;
    end else begin
      done <= 1'b0;
      case (phase)
        IDLE: if (start) begin
          phase <= SEARCH;
          chip_index <= '0;
          segment_chip <= '0;
          delay_index <= DELAY_W'(MIN_DELAY);
        end
        SEARCH: begin
          chip_index <= candidate_last ? '0 : chip_index + 1'b1;
          segment_chip <= segment_last ? '0 : segment_chip + 1'b1;
          if (candidate_last) begin
            if (delay_index == DELAY_W'(MAX_DELAY))
              phase <= WAIT_SEARCH;
            else
              delay_index <= delay_index + 1'b1;
          end
        end
        WAIT_SEARCH: if (search_valid) begin
          chip_index <= '0;
          finger <= 1'b0;
          phase <= PILOT;
        end
        PILOT: begin
          chip_index <= finger_last ? '0 : chip_index + 1'b1;
          if (finger_last) begin
            if (finger)
              phase <= WAIT_PILOT;
            finger <= ~finger;
          end
        end
        WAIT_PILOT: if (h_valid) begin
          symbol_base <= '0;
          zero_symbols <= '0;
          phase <= lock ? RAKE : ZERO_SOFT;
        end
        RAKE: begin
          chip_index <= walsh_last ? symbol_base : chip_index + 1'b1;
          if (walsh_last) begin
            if (finger)
              phase <= WAIT_RAKE;
            finger <= ~finger;
          end
        end
        WAIT_RAKE: if (symbol_valid && symbol_finger) begin
          soft_reg <= rake_soft;
          phase <= EMIT;
        end
        EMIT: if (soft_ready) begin
          if (soft_last) begin
            done <= 1'b1;
            phase <= IDLE;
          end else begin
            chip_index <= symbol_base + CHIP_ADDR_W'(WALSH_CHIPS);
            symbol_base <= symbol_base + CHIP_ADDR_W'(WALSH_CHIPS);
            phase <= RAKE;
          end
        end
        ZERO_SOFT: if (soft_ready) begin
          if (soft_last) begin
            done <= 1'b1;
            phase <= IDLE;
          end else begin
            zero_symbols <= zero_symbols + 1'b1;
          end
        end
        default: phase <= IDLE;
      endcase
    end
  end
endmodule
