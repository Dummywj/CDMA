`include "cdma_viterbi_widths.svh"

// Phase 6 rate-1/2, K=9, 753/561 (octal) truncated Viterbi decoder.
// Each transfer carries two deinterleaved soft samples in generator order.
// A pair accepted after reset or frame_done starts a frame. Assert frame_start
// with a pair to restart collection. Hold valid and data until ready.
// frame_done accompanies the last valid output and is held with that bit.
// reliability_clipped accompanies an accepted pair. metric_clipped pulses
// after ACS if the path format saturated any candidate.
module cdma_viterbi_decoder #(
  parameter int SOFT_W = `CDMA_SOFT_W,
  parameter int SOFT_F = `CDMA_VITERBI_SOFT_F,
  parameter int Q = `CDMA_VITERBI_Q,
  parameter int SCALE_EXP = `CDMA_VITERBI_SCALE_EXP,
  parameter int BRANCH_W = `CDMA_VITERBI_BRANCH_W,
  parameter int METRIC_W = `CDMA_VITERBI_ACS_W,
  parameter int FRAME_BITS = 192,
  parameter int TRACEBACK_DEPTH = 40
) (
  input  logic                     clk,
  input  logic                     rst,
  input  logic                     frame_start,
  input  logic                     input_valid,
  output logic                     input_ready,
  input  logic signed [SOFT_W-1:0] soft_a,
  input  logic signed [SOFT_W-1:0] soft_b,
  output logic                     reliability_clipped,
  output logic                     metric_clipped,
  output logic                     output_valid,
  input  logic                     output_ready,
  output logic                     decoded_bit,
  output logic                     frame_done
);
  localparam int STATES = 256;
  localparam int LANES = 8;
  localparam int GROUPS = STATES / LANES;
  localparam int GROUP_W = $clog2(GROUPS);
  localparam int LANE_W = $clog2(LANES);
  localparam int INDEX_W = FRAME_BITS > 1 ? $clog2(FRAME_BITS) : 1;
  localparam int SLOT_W = TRACEBACK_DEPTH > 1 ? $clog2(TRACEBACK_DEPTH) : 1;
  localparam int COUNT_W = $clog2(TRACEBACK_DEPTH + 1);
  localparam int SUM_W = (BRANCH_W > METRIC_W ? BRANCH_W : METRIC_W) + 1;
  localparam logic [INDEX_W-1:0] LAST_INDEX = INDEX_W'(FRAME_BITS - 1);
  localparam logic [INDEX_W:0] PREFIX_START = (INDEX_W+1)'(TRACEBACK_DEPTH);
  localparam logic [SLOT_W-1:0] LAST_SLOT = SLOT_W'(TRACEBACK_DEPTH - 1);
  localparam logic [COUNT_W-1:0] DEPTH_COUNT = COUNT_W'(TRACEBACK_DEPTH);
  localparam logic [METRIC_W-1:0] METRIC_MAX = '1;
  localparam logic [Q-1:0] RELIABILITY_MAX = '1;

  typedef enum logic [2:0] {INPUT_PAIR, ACS, SAVE_HISTORY, TRACE_PREFIX, TRACE_TAIL, OUTPUT_FRAME} phase_t;
  phase_t phase;

  logic [Q-1:0] confidence_a, confidence_b;
  logic clip_a, clip_b;
  logic accept_pair;
  logic [BRANCH_W-1:0] branch [0:3];
  logic [GROUP_W-1:0] group_index, predecessor_group;
  logic [LANES*METRIC_W-1:0] metric_bank_0 [0:GROUPS-1];
  logic [LANES*METRIC_W-1:0] metric_bank_1 [0:GROUPS-1];
  logic [LANES*METRIC_W-1:0] predecessor_row_0, predecessor_row_1, next_metrics;
  logic read_bank;
  logic [7:0] unreachable_mask;
  logic [METRIC_W-1:0] previous_minimum, best_metric, group_best_metric;
  logic [7:0] best_state, group_best_state;
  logic best_valid, group_best_valid, clipped_in_step;
  logic [LANES-1:0] lane_survivor, lane_valid, lane_clipped;

  logic [STATES-1:0] survivor_row;
  logic [STATES-1:0] history [0:TRACEBACK_DEPTH-1];
  logic [SLOT_W-1:0] history_slot, trace_slot;
  logic [COUNT_W-1:0] edges_left;
  logic [7:0] trace_state, trace_predecessor;
  logic [INDEX_W-1:0] step_index, tail_index, output_index;
  logic [FRAME_BITS-1:0] decoded_frame;

  cdma_viterbi_reliability #(.SOFT_W(SOFT_W), .SOFT_F(SOFT_F), .Q(Q), .SCALE_EXP(SCALE_EXP))
    u_soft_a (.soft_sample(soft_a), .reliability(confidence_a), .clipped(clip_a));
  cdma_viterbi_reliability #(.SOFT_W(SOFT_W), .SOFT_F(SOFT_F), .Q(Q), .SCALE_EXP(SCALE_EXP))
    u_soft_b (.soft_sample(soft_b), .reliability(confidence_b), .clipped(clip_b));

  assign input_ready = phase == INPUT_PAIR;
  assign accept_pair = input_ready && input_valid;
  assign reliability_clipped = accept_pair && (clip_a || clip_b);
  assign output_valid = phase == OUTPUT_FRAME;
  assign decoded_bit = output_valid && decoded_frame[output_index];
  assign frame_done = output_valid && output_index == LAST_INDEX;

  // A state's two predecessors differ only in the least significant bit.
  // Eight consecutive destination states therefore read two aligned rows.
  assign predecessor_group = {group_index[GROUP_W-2:0], 1'b0};
  assign predecessor_row_0 = read_bank ? metric_bank_1[predecessor_group]
                                      : metric_bank_0[predecessor_group];
  assign predecessor_row_1 = read_bank ? metric_bank_1[predecessor_group + 1'b1]
                                      : metric_bank_0[predecessor_group + 1'b1];

  for (genvar lane = 0; lane < LANES; lane++) begin : g_acs
    localparam logic [LANE_W-1:0] LANE_INDEX = LANE_W'(lane);
    localparam int PRED_OFFSET = ((2 * lane) % LANES) * METRIC_W;
    logic [7:0] destination, pred_even, pred_odd;
    logic [8:0] encoder;
    logic [1:0] encoder_output_even;
    logic valid_even, valid_odd, pick_odd, clip_even, clip_odd;
    logic [METRIC_W-1:0] stored_even, stored_odd;
    logic [METRIC_W-1:0] previous_even, previous_odd, metric_even, metric_odd;
    logic [SUM_W-1:0] sum_even, sum_odd;

    assign destination = {group_index, LANE_INDEX};
    assign pred_even = {destination[6:0], 1'b0};
    assign pred_odd = {destination[6:0], 1'b1};
    assign encoder = {destination[7], pred_even};
    assign encoder_output_even = {^(encoder & 9'o753), ^(encoder & 9'o561)};
    assign valid_even = (pred_even & unreachable_mask) == 0;
    assign valid_odd = (pred_odd & unreachable_mask) == 0;
    if (lane < LANES / 2) begin : g_first_row
      assign {stored_odd, stored_even} = predecessor_row_0[PRED_OFFSET +: 2*METRIC_W];
    end else begin : g_second_row
      assign {stored_odd, stored_even} = predecessor_row_1[PRED_OFFSET +: 2*METRIC_W];
    end

    // Store ACS results before subtracting the global minimum. Applying the
    // subtraction on the following read gives the same normalized metrics.
    // At step zero, state zero starts at metric zero without clearing RAM.
    assign previous_even = (step_index == 0 || !valid_even) ? '0
      : stored_even - previous_minimum;
    assign previous_odd = (step_index == 0 || !valid_odd) ? '0
      : stored_odd - previous_minimum;
    assign sum_even = SUM_W'(previous_even) + SUM_W'(branch[encoder_output_even]);
    // Both generators tap bit zero, so changing the predecessor flips both outputs.
    assign sum_odd = SUM_W'(previous_odd) + SUM_W'(branch[~encoder_output_even]);
    assign clip_even = |sum_even[SUM_W-1:METRIC_W];
    assign clip_odd = |sum_odd[SUM_W-1:METRIC_W];
    assign metric_even = clip_even ? METRIC_MAX : sum_even[METRIC_W-1:0];
    assign metric_odd = clip_odd ? METRIC_MAX : sum_odd[METRIC_W-1:0];

    // An equal incoming cost keeps the lower numbered predecessor.
    assign pick_odd = valid_odd && (!valid_even || metric_odd < metric_even);
    assign next_metrics[lane*METRIC_W +: METRIC_W] = pick_odd ? metric_odd : metric_even;
    assign lane_survivor[lane] = pick_odd;
    assign lane_valid[lane] = valid_even || valid_odd;
    assign lane_clipped[lane] = clip_even || clip_odd;
  end

  always_comb begin
    group_best_metric = best_metric;
    group_best_state = best_state;
    group_best_valid = best_valid;
    for (int lane = 0; lane < LANES; lane++) begin
      // States are visited in order, so <= gives the highest state on a tie.
      if (lane_valid[lane] &&
          (!group_best_valid || next_metrics[lane*METRIC_W +: METRIC_W] <= group_best_metric)) begin
        group_best_metric = next_metrics[lane*METRIC_W +: METRIC_W];
        group_best_state = {group_index, LANE_W'(lane)};
        group_best_valid = 1'b1;
      end
    end
  end

  assign trace_predecessor = {trace_state[6:0], history[trace_slot][trace_state]};

  function automatic logic [SLOT_W-1:0] next_slot(input logic [SLOT_W-1:0] slot);
    next_slot = slot == LAST_SLOT ? '0 : slot + 1'b1;
  endfunction

  // The RAMs need no reset because frame initialization masks unwritten paths,
  // and traceback starts only after writing the required history rows.
  always_ff @(posedge clk) begin
    if (phase == ACS && !rst) begin
      if (read_bank)
        metric_bank_0[group_index] <= next_metrics;
      else
        metric_bank_1[group_index] <= next_metrics;
      survivor_row[group_index*LANES +: LANES] <= lane_survivor;
    end
    if (phase == SAVE_HISTORY && !rst)
      history[history_slot] <= survivor_row;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      phase <= INPUT_PAIR;
      step_index <= '0;
      metric_clipped <= 1'b0;
    end else begin
      metric_clipped <= 1'b0;
      case (phase)
        INPUT_PAIR: if (accept_pair) begin
          if (frame_start || step_index == 0) begin
            step_index <= '0;
            history_slot <= '0;
            read_bank <= 1'b0;
            unreachable_mask <= '1;
            previous_minimum <= '0;
          end
          branch[0] <= BRANCH_W'(confidence_a) + BRANCH_W'(confidence_b);
          branch[1] <= BRANCH_W'(confidence_a) + BRANCH_W'(RELIABILITY_MAX - confidence_b);
          branch[2] <= BRANCH_W'(RELIABILITY_MAX - confidence_a) + BRANCH_W'(confidence_b);
          branch[3] <= BRANCH_W'(RELIABILITY_MAX - confidence_a)
                     + BRANCH_W'(RELIABILITY_MAX - confidence_b);
          group_index <= '0;
          best_metric <= '0;
          best_state <= '0;
          best_valid <= 1'b0;
          clipped_in_step <= 1'b0;
          phase <= ACS;
        end
        ACS: begin
          best_metric <= group_best_metric;
          best_state <= group_best_state;
          best_valid <= group_best_valid;
          clipped_in_step <= clipped_in_step || (|lane_clipped);
          if (&group_index) begin
            previous_minimum <= group_best_metric;
            unreachable_mask <= {1'b0, unreachable_mask[7:1]};
            read_bank <= !read_bank;
            metric_clipped <= clipped_in_step || (|lane_clipped);
            phase <= SAVE_HISTORY;
          end else begin
            group_index <= group_index + 1'b1;
          end
        end
        SAVE_HISTORY: begin
          if ({1'b0, step_index} >= PREFIX_START || step_index == LAST_INDEX) begin
            trace_state <= best_state;
            trace_slot <= history_slot;
            edges_left <= DEPTH_COUNT;
            tail_index <= LAST_INDEX;
            phase <= {1'b0, step_index} >= PREFIX_START ? TRACE_PREFIX : TRACE_TAIL;
          end else begin
            step_index <= step_index + 1'b1;
            history_slot <= next_slot(history_slot);
            phase <= INPUT_PAIR;
          end
        end
        TRACE_PREFIX: begin
          // Prefix bit k-depth uses the best state at step k and depth edges.
          if (edges_left == 1) begin
            decoded_frame[step_index - PREFIX_START[INDEX_W-1:0]] <= trace_predecessor[7];
            if (step_index == LAST_INDEX) begin
              trace_state <= best_state;
              trace_slot <= history_slot;
              edges_left <= DEPTH_COUNT;
              phase <= TRACE_TAIL;
            end else begin
              step_index <= step_index + 1'b1;
              history_slot <= next_slot(history_slot);
              phase <= INPUT_PAIR;
            end
          end else begin
            trace_state <= trace_predecessor;
            trace_slot <= trace_slot == 0 ? LAST_SLOT : trace_slot - 1'b1;
            edges_left <= edges_left - 1'b1;
          end
        end
        TRACE_TAIL: begin
          // The remaining bits are written backwards from the final best state.
          decoded_frame[tail_index] <= trace_state[7];
          if (edges_left == 1) begin
            output_index <= '0;
            phase <= OUTPUT_FRAME;
          end else begin
            trace_state <= trace_predecessor;
            trace_slot <= trace_slot == 0 ? LAST_SLOT : trace_slot - 1'b1;
            edges_left <= edges_left - 1'b1;
            tail_index <= tail_index - 1'b1;
          end
        end
        OUTPUT_FRAME: if (output_ready) begin
          if (frame_done) begin
            step_index <= '0;
            phase <= INPUT_PAIR;
          end else begin
            output_index <= output_index + 1'b1;
          end
        end
        default: begin
          step_index <= '0;
          phase <= INPUT_PAIR;
        end
      endcase
    end
  end
endmodule
