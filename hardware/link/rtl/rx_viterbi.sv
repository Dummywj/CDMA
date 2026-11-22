// Serial K=9, rate-1/2 decoder matching matlab/fixed/vit_decode.m.
`include "link_width_pkg.svh"
`include "fx_primitives.sv"

module rx_viterbi #(
    parameter int W_RK_SOFT = `W_RK_SOFT,
    parameter int F_RK_SOFT = `F_RK_SOFT,
    parameter int VIT_Q = `VIT_Q,
    parameter int VIT_SHIFT = `VIT_SHIFT,
    parameter int VIT_BW = `VIT_BW,
    parameter int VIT_MW = `VIT_MW,
    parameter int VIT_TB_DEPTH = `VIT_TB_DEPTH
) (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic                            frame_start,
    output logic                            frame_ready,
    input  logic [7:0]                      cfg_n_total,
    input  logic [7:0]                      cfg_n_payload,
    input  logic                            cfg_terminated,
    input  logic                            soft_valid,
    output logic                            soft_ready,
    input  logic signed [W_RK_SOFT-1:0]      soft_in,
    output logic                            soft_code_valid,
    output logic [VIT_Q-1:0]                soft_code,
    output logic                            bit_valid,
    input  logic                            bit_ready,
    output logic                            bit_out,
    output logic                            frame_done
);
    localparam int MAX_TOTAL = 192;
    localparam int SURV_ROWS = VIT_TB_DEPTH < MAX_TOTAL ? VIT_TB_DEPTH : MAX_TOTAL;
    localparam int ROW_W = SURV_ROWS > 1 ? $clog2(SURV_ROWS) : 1;
    localparam int SURV_ADDR_W = $clog2(SURV_ROWS * 256);
    localparam int SOFT_FRAC = F_RK_SOFT - VIT_SHIFT;
    localparam int PATH_SUM_W = (VIT_BW > VIT_MW ? VIT_BW : VIT_MW) + 1;
    localparam logic [7:0] MAX_DEPTH = 8'(SURV_ROWS);

    typedef enum logic [2:0] {IDLE, LOAD, BRANCH, ACS, NORMALIZE, TRACE, OUTPUT_BITS} phase_t;
    phase_t phase;
    logic [7:0] n_total, n_payload, depth;
    logic terminated;
    logic [8:0] load_idx;
    logic [7:0] step_idx, state_idx, out_idx;
    logic [1:0] branch_idx;
    logic [ROW_W-1:0] surv_row, trace_row;
    logic [7:0] trace_state, trace_idx, trace_left, best_state;
    logic [VIT_MW-1:0] min_metric;

    logic [VIT_Q-1:0] vit_in_even [0:MAX_TOTAL-1];
    logic [VIT_Q-1:0] vit_in_odd [0:MAX_TOTAL-1];
    // The two path banks alternate writes between the ACS and normalization phases.
    logic [VIT_MW:0] pm_raw [0:255];
    logic [VIT_MW:0] pm_even [0:127];
    logic [VIT_MW:0] pm_odd [0:127];
    logic surv_ram [0:SURV_ROWS*256-1];
    logic dec_buf [0:MAX_TOTAL-1];
    logic [VIT_BW-1:0] branch_metric [0:3];

    logic signed [W_RK_SOFT:0] neg_soft;
    logic signed [W_RK_SOFT:0] centered;
    logic signed [VIT_Q-1:0] signed_code;
    assign neg_soft = -$signed({soft_in[W_RK_SOFT-1], soft_in});

    // floor((2^q - 1)/2 - x + 1/2) = 2^(q-1) + floor(-x).
    if (SOFT_FRAC + VIT_Q >= 54) begin : gen_soft_double_ties
        // Very fine inputs can land just below a half-integer threshold that
        // MATLAB's binary64 midpoint subtraction rounds up to the threshold.
        // At n-0.5 with n >= 2^e+1 the half-ULP reaches 2^(e-53).
        // At n=1 the lower binade gives a half-ULP of 2^-55.
        localparam int TEST_W = (W_RK_SOFT > VIT_Q ? W_RK_SOFT : VIT_Q) + 2;
        logic signed [W_RK_SOFT:0] floor_code;
        logic signed [TEST_W-1:0] next_code;
        logic [SOFT_FRAC-1:0] remainder;
        logic [VIT_Q:0] close_to_threshold;
        assign floor_code = neg_soft >>> SOFT_FRAC;
        assign next_code = TEST_W'(floor_code) + (TEST_W'(1) <<< (VIT_Q-1)) + TEST_W'(1);
        assign remainder = SOFT_FRAC'(soft_in);
        for (genvar e = 0; e < VIT_Q; e = e + 1) begin : gen_binade
            if (SOFT_FRAC + e >= 53) begin : gen_reachable
                assign close_to_threshold[e] =
                    next_code >= ((TEST_W'(1) <<< e) + TEST_W'(1)) &&
                    remainder <= (SOFT_FRAC'(1) << (SOFT_FRAC + e - 53));
            end else begin : gen_unreachable
                assign close_to_threshold[e] = 1'b0;
            end
        end
        if (SOFT_FRAC >= 55) begin : gen_half
            assign close_to_threshold[VIT_Q] =
                next_code == 1 && remainder <= (SOFT_FRAC'(1) << (SOFT_FRAC - 55));
        end else begin : gen_no_half
            assign close_to_threshold[VIT_Q] = 1'b0;
        end
        assign centered = floor_code + (W_RK_SOFT + 1)'((|remainder) && (|close_to_threshold));
    end else if (SOFT_FRAC > 0) begin : gen_soft_floor
        assign centered = neg_soft >>> SOFT_FRAC;
    end else begin : gen_soft_integer
        assign centered = neg_soft;
    end
    fx_quant_s #(
        .IN_W(W_RK_SOFT + 1), .IN_F(SOFT_FRAC < 0 ? SOFT_FRAC : 0),
        .OUT_W(VIT_Q), .OUT_F(0)
    ) u_soft_clip (
        .in_val(centered), .out_val(signed_code)
    );
    assign soft_code = signed_code ^ {1'b1, {(VIT_Q-1){1'b0}}};

    assign frame_ready = rst_n && phase == IDLE;
    assign soft_ready = rst_n && phase == LOAD;
    assign soft_code_valid = soft_ready && soft_valid;
    assign bit_valid = rst_n && phase == OUTPUT_BITS;
    assign bit_out = dec_buf[out_idx];

    logic [VIT_Q-1:0] symbol_a, symbol_b, cost_a, cost_b;
    logic [VIT_BW-1:0] bm_next;
    // Complement is exact in an unsigned VIT_Q-bit word. VIT_BW >= VIT_Q+1.
    assign symbol_a = vit_in_even[step_idx];
    assign symbol_b = vit_in_odd[step_idx];
    assign cost_a = symbol_a ^ {VIT_Q{branch_idx[1]}};
    assign cost_b = symbol_b ^ {VIT_Q{branch_idx[0]}};
    assign bm_next = VIT_BW'(cost_a) + VIT_BW'(cost_b);

    logic [8:0] trellis_reg;
    logic [1:0] outputs_even;
    logic [VIT_MW:0] prev_even, prev_odd;
    logic [PATH_SUM_W-1:0] sum_even, sum_odd;
    logic [VIT_MW-1:0] metric_even, metric_odd, acs_metric;
    logic acs_valid, pick_odd;
    logic [VIT_MW:0] raw_metric;
    logic [VIT_MW-1:0] normalized_metric;

    // Predecessors of s are {s[6:0], 0} and {s[6:0], 1}.
    // Both octal polynomials have tap 0 set, so the odd output is the complement.
    assign trellis_reg = {state_idx, 1'b0};
    assign outputs_even = {^(trellis_reg & 9'o753), ^(trellis_reg & 9'o561)};
    assign prev_even = step_idx == 0 ? {state_idx[6:0] == 0, {VIT_MW{1'b0}}}
                                     : pm_even[state_idx[6:0]];
    assign prev_odd = step_idx == 0 ? '0 : pm_odd[state_idx[6:0]];
    assign sum_even = PATH_SUM_W'(prev_even[VIT_MW-1:0])
                    + PATH_SUM_W'(branch_metric[outputs_even]);
    assign sum_odd = PATH_SUM_W'(prev_odd[VIT_MW-1:0])
                   + PATH_SUM_W'(branch_metric[~outputs_even]);
    assign metric_even = (|sum_even[PATH_SUM_W-1:VIT_MW]) ? '1 : sum_even[VIT_MW-1:0];
    assign metric_odd = (|sum_odd[PATH_SUM_W-1:VIT_MW]) ? '1 : sum_odd[VIT_MW-1:0];
    assign pick_odd = prev_odd[VIT_MW] && (!prev_even[VIT_MW] || metric_odd < metric_even);
    assign acs_metric = pick_odd ? metric_odd : metric_even;
    assign acs_valid = prev_even[VIT_MW] || prev_odd[VIT_MW];
    assign raw_metric = pm_raw[state_idx];
    assign normalized_metric = raw_metric[VIT_MW] ? raw_metric[VIT_MW-1:0] - min_metric : '0;

    logic [ROW_W-1:0] last_row;
    logic last_step, surv_pick;
    assign last_row = ROW_W'(depth - 1'b1);
    assign last_step = step_idx == n_total - 1'b1;
    assign surv_pick = surv_ram[SURV_ADDR_W'({trace_row, trace_state})];

    // Memories have no resets. Each live entry is written before its first read.
    always_ff @(posedge clk) begin
        if (soft_code_valid && !load_idx[0])
            vit_in_even[load_idx[8:1]] <= soft_code;
        if (soft_code_valid && load_idx[0])
            vit_in_odd[load_idx[8:1]] <= soft_code;
        if (rst_n && phase == BRANCH)
            branch_metric[branch_idx] <= bm_next;
        if (rst_n && phase == ACS) begin
            pm_raw[state_idx] <= {acs_valid, acs_metric};
            surv_ram[SURV_ADDR_W'({surv_row, state_idx})] <= pick_odd;
        end
        if (rst_n && phase == NORMALIZE && !state_idx[0])
            pm_even[state_idx[7:1]] <= {raw_metric[VIT_MW], normalized_metric};
        if (rst_n && phase == NORMALIZE && state_idx[0])
            pm_odd[state_idx[7:1]] <= {raw_metric[VIT_MW], normalized_metric};
        if (rst_n && phase == TRACE) begin
            // Final traceback emits each visited bit, including the window-edge
            // bit when a final sliding decision is due.
            if ((trace_left != 0 && last_step) || (trace_left == 0 && step_idx >= depth))
                dec_buf[trace_idx] <= trace_state[7];
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            phase <= IDLE;
            frame_done <= 1'b0;
        end else begin
            frame_done <= 1'b0;
            case (phase)
                IDLE: if (frame_start) begin
                    n_total <= cfg_n_total;
                    n_payload <= cfg_n_payload;
                    depth <= cfg_n_total < MAX_DEPTH ? cfg_n_total : MAX_DEPTH;
                    terminated <= cfg_terminated;
                    step_idx <= '0;
                    load_idx <= '0;
                    surv_row <= '0;
                    branch_idx <= '0;
                    phase <= LOAD;
                end
                LOAD: if (soft_valid) begin
                    load_idx <= load_idx + 1'b1;
                    if (load_idx == {n_total, 1'b0} - 1'b1)
                        phase <= BRANCH;
                end
                BRANCH: begin
                    branch_idx <= branch_idx + 1'b1;
                    if (&branch_idx) begin
                        state_idx <= '0;
                        min_metric <= '1;
                        phase <= ACS;
                    end
                end
                ACS: begin
                    // Visit states in ascending order, replacing the best on a tie.
                    if (acs_valid && acs_metric <= min_metric) begin
                        min_metric <= acs_metric;
                        best_state <= state_idx;
                    end
                    state_idx <= state_idx + 1'b1;
                    if (&state_idx)
                        phase <= NORMALIZE;
                end
                NORMALIZE: begin
                    state_idx <= state_idx + 1'b1;
                    if (&state_idx) begin
                        if (last_step || step_idx >= depth) begin
                            trace_row <= surv_row;
                            trace_state <= (last_step && terminated) ? '0 : best_state;
                            trace_idx <= step_idx;
                            trace_left <= depth;
                            phase <= TRACE;
                        end else begin
                            step_idx <= step_idx + 1'b1;
                            surv_row <= (surv_row == last_row) ? '0 : surv_row + 1'b1;
                            phase <= BRANCH;
                        end
                    end
                end
                TRACE: begin
                    if (trace_left != 0) begin
                        trace_state <= {trace_state[6:0], surv_pick};
                        trace_row <= (trace_row == 0) ? last_row : trace_row - 1'b1;
                        trace_idx <= trace_idx - 1'b1;
                        trace_left <= trace_left - 1'b1;
                    end else if (!last_step) begin
                        step_idx <= step_idx + 1'b1;
                        surv_row <= (surv_row == last_row) ? '0 : surv_row + 1'b1;
                        phase <= BRANCH;
                    end else if (n_payload == 0) begin
                        phase <= IDLE;
                        frame_done <= 1'b1;
                    end else begin
                        out_idx <= '0;
                        phase <= OUTPUT_BITS;
                    end
                end
                OUTPUT_BITS: if (bit_ready) begin
                    if (out_idx == n_payload - 1'b1) begin
                        phase <= IDLE;
                        frame_done <= 1'b1;
                    end else begin
                        out_idx <= out_idx + 1'b1;
                    end
                end
                default: phase <= IDLE;
            endcase
        end
    end
endmodule
