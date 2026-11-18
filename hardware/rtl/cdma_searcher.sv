`include "cdma_widths.svh"
`include "cdma_rx_widths.svh"

// One despread chip per cycle, ordered by segment and then by candidate.
// Segment and candidate boundaries include the current valid chip.
module cdma_searcher_correlator #(
  parameter int SAMPLE_W = `CDMA_MF_OUT_W,
  parameter int SAMPLE_F = `CDMA_MF_OUT_F,
  parameter int COHERENT_W = `CDMA_SEARCH_COHERENT_W,
  parameter int ENERGY_W = `CDMA_SEARCH_ACC_W
) (
  input  logic clk, rst,
  input  logic chip_valid, segment_last, candidate_last,
  input  logic signed [SAMPLE_W-1:0] sample_re, sample_im,
  input  logic pn_negative_re, pn_negative_im,
  output logic metric_valid,
  output logic signed [ENERGY_W-1:0] metric
);
  localparam int SEARCH_DROP = `CDMA_SEARCH_DROP;
  localparam int PRODUCT_W = 12 - SEARCH_DROP;
  localparam int PRODUCT_F = 3 - SEARCH_DROP;
  localparam int SCALED_W = 10 - SEARCH_DROP;
  localparam int SCALED_F = 7 - SEARCH_DROP;
  localparam int SQUARE_W = 14 - 2*SEARCH_DROP;
  localparam int ENERGY_F = 10 - 2*SEARCH_DROP;

  logic signed [PRODUCT_W-1:0] product_re, product_im;
  logic signed [COHERENT_W-1:0] acc_re, acc_im, next_re, next_im;
  logic signed [SCALED_W-1:0] scaled_re, scaled_im;
  logic signed [2*SCALED_W-1:0] re_sq, im_sq;
  logic signed [2*SCALED_W:0] magnitude_sq;
  logic signed [SQUARE_W-1:0] energy;
  logic signed [ENERGY_W-1:0] accumulated_energy, next_energy;

  cdma_rx_despread #(
    .SAMPLE_W(SAMPLE_W), .SAMPLE_F(SAMPLE_F), .INPUT_W(11-SEARCH_DROP), .INPUT_F(PRODUCT_F),
    .PN_F(SCALED_F), .PRODUCT_W(PRODUCT_W), .PRODUCT_F(PRODUCT_F)
  ) despread (
    .sample_re(sample_re), .sample_im(sample_im),
    .pn_negative_re(pn_negative_re), .pn_negative_im(pn_negative_im),
    .product_re(product_re), .product_im(product_im)
  );

  cdma_rx_add #(.IN_W(PRODUCT_W), .ACC_W(COHERENT_W), .IN_F(PRODUCT_F), .ACC_F(PRODUCT_F)) coh_re (
    .accum(acc_re), .term(product_re), .next_accum(next_re)
  );
  cdma_rx_add #(.IN_W(PRODUCT_W), .ACC_W(COHERENT_W), .IN_F(PRODUCT_F), .ACC_F(PRODUCT_F)) coh_im (
    .accum(acc_im), .term(product_im), .next_accum(next_im)
  );
  cdma_quantize #(.IN_W(COHERENT_W), .OUT_W(SCALED_W), .DROP(PRODUCT_F+11-SCALED_F)) scale_re (
    .din(next_re), .dout(scaled_re), .saturated()
  );
  cdma_quantize #(.IN_W(COHERENT_W), .OUT_W(SCALED_W), .DROP(PRODUCT_F+11-SCALED_F)) scale_im (
    .din(next_im), .dout(scaled_im), .saturated()
  );

  assign re_sq = scaled_re * scaled_re;
  assign im_sq = scaled_im * scaled_im;
  assign magnitude_sq = {1'b0, re_sq} + {1'b0, im_sq};
  cdma_quantize #(.IN_W(2*SCALED_W+1), .OUT_W(SQUARE_W), .DROP(2*SCALED_F-ENERGY_F)) square (
    .din(magnitude_sq), .dout(energy), .saturated()
  );
  cdma_rx_add #(.IN_W(SQUARE_W), .ACC_W(ENERGY_W), .IN_F(ENERGY_F), .ACC_F(ENERGY_F)) accumulate_energy (
    .accum(accumulated_energy), .term(energy), .next_accum(next_energy)
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      acc_re <= '0;
      acc_im <= '0;
      accumulated_energy <= '0;
      metric <= '0;
      metric_valid <= 1'b0;
    end else begin
      metric_valid <= chip_valid && segment_last && candidate_last;
      if (chip_valid) begin
        acc_re <= segment_last ? '0 : next_re;
        acc_im <= segment_last ? '0 : next_im;
        if (segment_last) begin
          accumulated_energy <= candidate_last ? '0 : next_energy;
          if (candidate_last)
            metric <= next_energy;
        end
      end
    end
  end
endmodule

// Match syncrake_hwdecision: first maximum, then first maximum outside
// its exclusion window, then the first power-of-two count of off-peak bins.
module cdma_searcher_decision #(
  parameter int MIN_DELAY = 0,
  parameter int MAX_DELAY = 48,
  parameter int MIN_SEPARATION = 8,
  parameter int THRESHOLD = 2,
  parameter int ENERGY_W = `CDMA_SEARCH_ACC_W,
  parameter int FLOOR_W = 21 - 2*`CDMA_SEARCH_DROP,
  parameter int COMPARE_W = 22 - 2*`CDMA_SEARCH_DROP,
  parameter int DELAY_W = $clog2(MAX_DELAY+1)
) (
  input  logic clk, rst,
  input  logic metric_valid,
  input  logic signed [ENERGY_W-1:0] metric,
  output logic result_valid, lock,
  output logic [DELAY_W-1:0] path0, path1, strongest
);
  localparam int CANDIDATES = MAX_DELAY-MIN_DELAY+1;
  localparam int INDEX_W = $clog2(CANDIDATES);
  localparam int COUNT_W = $clog2(CANDIDATES+1);
  localparam int PEAK_W = ENERGY_W + COUNT_W;
  localparam int THRESHOLD_W = FLOOR_W + $clog2(THRESHOLD+1);
  localparam logic [INDEX_W-1:0] LAST = INDEX_W'(CANDIDATES-1);
  typedef enum logic [2:0] {COLLECT, FIND_SECOND, COUNT_FLOOR, SUM_FLOOR, DECIDE} phase_t;
  phase_t phase;
  logic signed [ENERGY_W-1:0] metrics [0:CANDIDATES-1];
  logic [INDEX_W-1:0] index, peak_index, second_index;
  logic signed [ENERGY_W-1:0] peak_energy, second_energy;
  logic second_found, away_from_peak, away_from_second, off_peak;
  logic [COUNT_W-1:0] floor_count, count_next, floor_limit, sum_count;
  logic signed [FLOOR_W-1:0] floor_sum, floor_sum_next;
  logic signed [PEAK_W-1:0] peak_raw, second_raw;
  logic signed [THRESHOLD_W-1:0] threshold_raw;
  logic signed [COMPARE_W-1:0] peak_scaled, second_scaled, threshold_scaled;
  logic [INDEX_W-1:0] selected_second;

  function automatic logic separated(
    input logic [INDEX_W-1:0] a,
    input logic [INDEX_W-1:0] b
  );
    logic [INDEX_W-1:0] distance;
    distance = a >= b ? a-b : b-a;
    separated = 32'(distance) >= MIN_SEPARATION;
  endfunction

  function automatic logic [COUNT_W-1:0] floor_power_of_two(
    input logic [COUNT_W-1:0] count
  );
    floor_power_of_two = '0;
    for (int bit_index = 0; bit_index < COUNT_W; bit_index = bit_index+1)
      if (count[bit_index])
        floor_power_of_two = COUNT_W'(1) << bit_index;
  endfunction

  assign away_from_peak = separated(index, peak_index);
  assign away_from_second = separated(index, second_index);
  assign off_peak = away_from_peak && (!second_found || away_from_second);
  assign count_next = floor_count + COUNT_W'(off_peak);
  cdma_rx_add #(.IN_W(ENERGY_W), .ACC_W(FLOOR_W)) accumulate_floor (
    .accum(floor_sum), .term(metrics[index]), .next_accum(floor_sum_next)
  );

  assign peak_raw = peak_energy * $signed({1'b0, floor_limit});
  assign second_raw = second_energy * $signed({1'b0, floor_limit});
  assign threshold_raw = floor_sum * THRESHOLD_W'(THRESHOLD);
  cdma_quantize #(.IN_W(PEAK_W), .OUT_W(COMPARE_W)) q_peak (
    .din(peak_raw), .dout(peak_scaled), .saturated()
  );
  cdma_quantize #(.IN_W(PEAK_W), .OUT_W(COMPARE_W)) q_second (
    .din(second_raw), .dout(second_scaled), .saturated()
  );
  cdma_quantize #(.IN_W(THRESHOLD_W), .OUT_W(COMPARE_W)) q_threshold (
    .din(threshold_raw), .dout(threshold_scaled), .saturated()
  );
  assign selected_second = second_found && second_energy > 0 &&
    second_scaled >= threshold_scaled ? second_index : peak_index;

  always_ff @(posedge clk) begin
    if (rst) begin
      phase <= COLLECT;
      index <= '0;
      peak_index <= '0;
      second_index <= '0;
      peak_energy <= '0;
      second_energy <= '0;
      second_found <= 1'b0;
      floor_count <= '0;
      floor_limit <= '0;
      sum_count <= '0;
      floor_sum <= '0;
      result_valid <= 1'b0;
      lock <= 1'b0;
      path0 <= '0;
      path1 <= '0;
      strongest <= '0;
    end else begin
      result_valid <= 1'b0;
      case (phase)
        COLLECT: if (metric_valid) begin
          metrics[index] <= metric;
          if (index == '0 || metric > peak_energy) begin
            peak_energy <= metric;
            peak_index <= index;
          end
          index <= index+1'b1;
          if (index == LAST) begin
            index <= '0;
            phase <= FIND_SECOND;
            second_found <= 1'b0;
          end
        end
        FIND_SECOND: begin
          if (away_from_peak && (!second_found || metrics[index] > second_energy)) begin
            second_index <= index;
            second_energy <= metrics[index];
            second_found <= 1'b1;
          end
          index <= index+1'b1;
          if (index == LAST) begin
            index <= '0;
            floor_count <= '0;
            phase <= COUNT_FLOOR;
          end
        end
        COUNT_FLOOR: begin
          floor_count <= count_next;
          index <= index+1'b1;
          if (index == LAST) begin
            index <= '0;
            sum_count <= '0;
            floor_sum <= '0;
            floor_limit <= floor_power_of_two(count_next);
            phase <= SUM_FLOOR;
          end
        end
        SUM_FLOOR: begin
          if (off_peak && sum_count < floor_limit) begin
            floor_sum <= floor_sum_next;
            sum_count <= sum_count+1'b1;
          end
          index <= index+1'b1;
          if (index == LAST)
            phase <= DECIDE;
        end
        DECIDE: begin
          result_valid <= 1'b1;
          lock <= peak_energy > 0 && peak_scaled >= threshold_scaled;
          strongest <= DELAY_W'(MIN_DELAY) + DELAY_W'(peak_index);
          path0 <= DELAY_W'(MIN_DELAY) + DELAY_W'(peak_index < selected_second ? peak_index : selected_second);
          path1 <= DELAY_W'(MIN_DELAY) + DELAY_W'(peak_index < selected_second ? selected_second : peak_index);
          index <= '0;
          phase <= COLLECT;
        end
        default: phase <= COLLECT;
      endcase
    end
  end
endmodule
