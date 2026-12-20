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
`ifdef VIT_LR_DEPTH
    localparam int PHYSICAL_ROWS = SURV_ROWS > `VIT_LR_DEPTH ? SURV_ROWS : `VIT_LR_DEPTH;
    localparam int ROW_W = PHYSICAL_ROWS > 1 ? $clog2(PHYSICAL_ROWS) : 1;
    logic low_rate;
    wire cfg_low_rate = cfg_terminated &&
        ((cfg_n_total == 96 && cfg_n_payload == 88) || (cfg_n_total == 48 && cfg_n_payload == 40));
`else
    localparam int PHYSICAL_ROWS = SURV_ROWS;
    localparam int ROW_W = SURV_ROWS > 1 ? $clog2(SURV_ROWS) : 1;
`endif
    localparam int SOFT_FRAC = F_RK_SOFT - VIT_SHIFT;
    localparam int PATH_SUM_W = (VIT_BW > VIT_MW ? VIT_BW : VIT_MW) + 1;
    localparam logic [7:0] MAX_DEPTH = 8'(SURV_ROWS);

`ifdef LINK_SRAM22
    localparam bit USE_UNIFIED_SRAM = (SURV_ROWS <= 40) && (VIT_Q <= 4) && (VIT_MW + 1 <= 8);
    localparam bit USE_SRAM22 = USE_UNIFIED_SRAM || (SURV_ROWS <= 64);
    localparam bit USE_SMALL_SRAM = !USE_UNIFIED_SRAM && (VIT_Q <= 8) && (VIT_MW + 1 <= 8);
`else
    localparam bit USE_UNIFIED_SRAM = 1'b0;
    localparam bit USE_SRAM22 = 1'b0;
    localparam bit USE_SMALL_SRAM = 1'b0;
`endif
    localparam bit USE_WORK_SRAM = USE_UNIFIED_SRAM || USE_SMALL_SRAM;

    typedef enum logic [3:0] {
        IDLE, LOAD, BRANCH, ACS, NORMALIZE, TRACE, OUTPUT_BITS, TRACE_READ, TRACE_CAPTURE,
        SOFT_READ, SOFT_CAPTURE, OUTPUT_READ, OUTPUT_CAPTURE
    } phase_t;
    phase_t phase;
    logic [7:0] n_total, n_payload, depth;
    logic terminated;
    logic [8:0] load_idx;
    logic [7:0] step_idx, state_idx, out_idx;
    logic [1:0] branch_idx;
    logic [ROW_W-1:0] surv_row, trace_row;
    logic [7:0] trace_state, trace_idx, trace_left, best_state;
    logic [VIT_MW-1:0] min_metric;

    logic [7:0] calc_idx, branch_state, compare_idx;
    logic [VIT_BW-1:0] cost_even, cost_odd;
    logic [VIT_MW-1:0] compare_metric;
    logic compare_valid;
    logic do_acs, metric_done, work_write_pending;
    logic write_decision;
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


    logic [VIT_Q-1:0] symbol_a, symbol_b, cost_a, cost_b;
    logic [VIT_BW-1:0] bm_next;
    // Complement is exact in an unsigned VIT_Q-bit word. VIT_BW >= VIT_Q+1.
    assign cost_a = symbol_a ^ {VIT_Q{branch_idx[1]}};
    assign cost_b = symbol_b ^ {VIT_Q{branch_idx[0]}};
    assign bm_next = VIT_BW'(cost_a) + VIT_BW'(cost_b);

    logic [8:0] trellis_reg;
    logic [1:0] outputs_even;
    logic [VIT_MW:0] prev_even, prev_odd, stored_even, stored_odd;
    logic [PATH_SUM_W-1:0] sum_even, sum_odd;
    logic [VIT_MW-1:0] metric_even, metric_odd, acs_metric;
    logic acs_valid, pick_odd;
    logic [VIT_MW:0] raw_metric;
    logic [VIT_MW-1:0] normalized_metric;

    // Predecessors of s are {s[6:0], 0} and {s[6:0], 1}.
    // Both octal polynomials have tap 0 set, so the odd output is the complement.
    assign trellis_reg = {branch_state, 1'b0};
    assign outputs_even = {^(trellis_reg & 9'o753), ^(trellis_reg & 9'o561)};
    assign prev_even = step_idx == 0 ? {calc_idx[6:0] == 0, {VIT_MW{1'b0}}}
                                     : stored_even;
    assign prev_odd = step_idx == 0 ? '0 : stored_odd;
    assign sum_even = PATH_SUM_W'(prev_even[VIT_MW-1:0])
                    + PATH_SUM_W'(cost_even);
    assign sum_odd = PATH_SUM_W'(prev_odd[VIT_MW-1:0])
                   + PATH_SUM_W'(cost_odd);
    assign metric_even = (|sum_even[PATH_SUM_W-1:VIT_MW]) ? '1 : sum_even[VIT_MW-1:0];
    assign metric_odd = (|sum_odd[PATH_SUM_W-1:VIT_MW]) ? '1 : sum_odd[VIT_MW-1:0];
    assign pick_odd = prev_odd[VIT_MW] && (!prev_even[VIT_MW] || metric_odd < metric_even);
    assign acs_metric = pick_odd ? metric_odd : metric_even;
    assign acs_valid = prev_even[VIT_MW] || prev_odd[VIT_MW];
    assign normalized_metric = raw_metric[VIT_MW] ? raw_metric[VIT_MW-1:0] - min_metric : '0;

    logic [ROW_W-1:0] last_row;
    logic last_step, surv_pick;
    assign last_row = ROW_W'(depth - 1'b1);
    assign last_step = step_idx == n_total - 1'b1;

    assign write_decision = rst_n && phase == TRACE &&
        ((trace_left != 0 && last_step) || (trace_left == 0 && step_idx >= depth));

    if (!USE_UNIFIED_SRAM) begin : gen_direct_acs
        assign branch_state = calc_idx;
        assign cost_even = branch_metric[outputs_even];
        assign cost_odd = branch_metric[~outputs_even];
        assign compare_idx = calc_idx;
        assign compare_metric = acs_metric;
        assign compare_valid = do_acs && acs_valid;
    end

    if (USE_UNIFIED_SRAM) begin : gen_unified_sram
        // Single sram22_512x32m4w8 macro holding all Viterbi arrays:
        //   0..319:   survivor bits, 8 words per row (up to 40 rows)
`ifdef VIT_LR_DEPTH
        // Rows 40..44 now occupy 320..359. Move low-rate bytes to 360..383.
        wire [5:0] soft_mask = low_rate ? 6'b111000 : 6'b000000;
`endif
        //   320..367 (full rate): packed 4-bit soft pairs (1 byte/step) and decoded bits
        //   384..511: normalized even/odd metrics (bytes 0..1) and raw metrics (bytes 2..3)
        logic [8:0] issue_idx;
        logic capture_slot, metric_run, metric_compute;
        logic [7:0] result_idx;
        logic [31:0] macro_q, metric_word, write_data, decoded_word;
        logic [30:0] surv_shift;
        logic [31:0] surv_write_word, trace_word;
        logic [8:0] write_addr, read_addr, surv_write_addr;
        logic [3:0] write_mask;
        logic read_enable, write_pending, surv_write_pending;
        logic [VIT_Q-1:0] load_even;
        logic [7:0] soft_byte;

        // Prepare costs alongside the SRAM read. The final comparison lands
        // in the capture slot before NORMALIZE consumes the minimum.
        assign branch_state = issue_idx[7:0];
        always_ff @(posedge clk) begin
            if (capture_slot && metric_run && !issue_idx[8]) begin
                cost_even <= branch_metric[outputs_even];
                cost_odd <= branch_metric[~outputs_even];
            end
            compare_idx <= calc_idx;
            compare_metric <= acs_metric;
            compare_valid <= do_acs && acs_valid;
        end
        assign metric_run = phase == ACS || phase == NORMALIZE;
        assign metric_compute = metric_run && !capture_slot && !surv_write_pending && issue_idx != 0;
        assign work_write_pending = write_pending || surv_write_pending;
        assign calc_idx = result_idx;
        assign do_acs = rst_n && phase == ACS && metric_compute;
        assign metric_done = capture_slot && issue_idx[8];
        assign stored_even = (VIT_MW+1)'(metric_word[7:0]);
        assign stored_odd = (VIT_MW+1)'(metric_word[15:8]);
        assign raw_metric = (VIT_MW+1)'(calc_idx[0] ? metric_word[31:24] : metric_word[23:16]);
        assign symbol_a = VIT_Q'(soft_byte[3:0]);
        assign symbol_b = VIT_Q'(soft_byte[7:4]);
        assign bit_out = decoded_word[{out_idx[1:0], 3'b000}];
        assign surv_pick = trace_word[trace_state[4:0]];

        always @* begin
            read_enable = 1'b0;
            read_addr = '0;
            case (phase)
                SOFT_READ: begin
                    read_enable = !work_write_pending;
`ifdef VIT_LR_DEPTH
                    read_addr = {3'b101, step_idx[7:2] ^ soft_mask};
`else
                    read_addr = {3'b101, step_idx[7:2]};
`endif
                end
                ACS, NORMALIZE: begin
                    read_enable = !capture_slot && !surv_write_pending && !issue_idx[8];
                    read_addr = phase == ACS ? {2'b11, issue_idx[6:0]} : {2'b11, issue_idx[7:1]};
                end
                TRACE_READ: begin
                    read_enable = !work_write_pending;
                    read_addr = {6'(trace_row), trace_state[7:5]};
                end
                OUTPUT_READ: begin
                    read_enable = !work_write_pending;
`ifdef VIT_LR_DEPTH
                    read_addr = {3'b101, out_idx[7:2] ^ soft_mask};
`else
                    read_addr = {3'b101, out_idx[7:2]};
`endif
                end
                default: begin end
            endcase
        end

        always_ff @(posedge clk) begin
            if (!rst_n || !metric_run || metric_done) begin
                issue_idx <= '0;
                capture_slot <= 1'b0;
            end else if (!surv_write_pending) begin
                capture_slot <= !capture_slot;
                if (capture_slot) begin
                    issue_idx <= issue_idx + 1'b1;
                    result_idx <= issue_idx[7:0];
                end
            end
            if (capture_slot && metric_run && !issue_idx[8])
                metric_word <= macro_q;
            if (phase == SOFT_CAPTURE) begin
                case (step_idx[1:0])
                    2'd0: soft_byte <= macro_q[7:0];
                    2'd1: soft_byte <= macro_q[15:8];
                    2'd2: soft_byte <= macro_q[23:16];
                    default: soft_byte <= macro_q[31:24];
                endcase
            end
            if (phase == TRACE_CAPTURE)
                trace_word <= macro_q;
            if (phase == OUTPUT_CAPTURE)
                decoded_word <= macro_q;

            if (!rst_n) begin
                write_pending <= 1'b0;
                surv_write_pending <= 1'b0;
            end else begin
                write_pending <= 1'b0;
                if (!write_pending && surv_write_pending)
                    surv_write_pending <= 1'b0;

                if (do_acs) begin
                    surv_shift <= {pick_odd, surv_shift[30:1]};
                    if (&calc_idx[4:0]) begin
                        surv_write_pending <= 1'b1;
                        surv_write_word <= {pick_odd, surv_shift};
                        surv_write_addr <= {6'(surv_row), calc_idx[7:5]};
                    end
                end

                if (soft_code_valid) begin
                    if (!load_idx[0])
                        load_even <= soft_code;
                    else begin
                        write_pending <= 1'b1;
`ifdef VIT_LR_DEPTH
                        write_addr <= {3'b101, load_idx[8:3] ^ soft_mask};
`else
                        write_addr <= {3'b101, load_idx[8:3]};
`endif
                        write_mask <= 4'b0001 << load_idx[2:1];
                        write_data <= {4{{4'(soft_code), 4'(load_even)}}};
                    end
                end else if (metric_compute) begin
                    write_pending <= 1'b1;
                    write_addr <= {2'b11, calc_idx[7:1]};
                    if (phase == ACS) begin
                        write_mask <= calc_idx[0] ? 4'b1000 : 4'b0100;
                        write_data <= {4{8'({acs_valid, acs_metric})}};
                    end else begin
                        write_mask <= calc_idx[0] ? 4'b0010 : 4'b0001;
                        write_data <= {4{8'({raw_metric[VIT_MW], normalized_metric})}};
                    end
                end else if (write_decision) begin
                    write_pending <= 1'b1;
`ifdef VIT_LR_DEPTH
                    write_addr <= {3'b101, trace_idx[7:2] ^ soft_mask};
`else
                    write_addr <= {3'b101, trace_idx[7:2]};
`endif
                    write_mask <= 4'b0001 << trace_idx[1:0];
                    write_data <= {4{{7'b0, trace_state[7]}}};
                end
            end
        end

        sram22_512x32m4w8 u_viterbi_sram (
            .clk(clk), .rstb(1'b1), .ce(rst_n && (work_write_pending || read_enable)),
            .we(work_write_pending), .wmask(write_pending ? write_mask : 4'b1111),
            .addr(write_pending ? write_addr : (surv_write_pending ? surv_write_addr : read_addr)),
            .din(write_pending ? write_data : surv_write_word), .dout(macro_q)
        );
    end else if (USE_SMALL_SRAM) begin : gen_work_sram
        // Words 0..127 hold two normalized bytes and two raw bytes.
        // Words 128..223 hold two soft pairs. Traceback replaces only bytes
        // from steps already consumed, so the same space holds decoded bits.
        logic [8:0] issue_idx;
        logic capture_slot, metric_run, metric_compute;
        logic [7:0] result_idx;
        logic [31:0] macro_q, metric_word, write_data;
        logic [7:0] write_addr, read_addr;
        logic [3:0] write_mask;
        logic read_enable, write_pending;
        logic [VIT_Q-1:0] load_even;
        logic [15:0] soft_pair;
        logic [31:0] decoded_word;

        assign metric_run = phase == ACS || phase == NORMALIZE;
        assign metric_compute = metric_run && !capture_slot && issue_idx != 0;
        assign work_write_pending = write_pending;
        assign calc_idx = result_idx;
        assign do_acs = rst_n && phase == ACS && metric_compute;
        assign metric_done = capture_slot && issue_idx[8];
        assign stored_even = (VIT_MW+1)'(metric_word[7:0]);
        assign stored_odd = (VIT_MW+1)'(metric_word[15:8]);
        assign raw_metric = (VIT_MW+1)'(calc_idx[0] ? metric_word[31:24] : metric_word[23:16]);
        assign symbol_a = VIT_Q'(soft_pair[7:0]);
        assign symbol_b = VIT_Q'(soft_pair[15:8]);
        assign bit_out = decoded_word[{out_idx[1:0], 3'b000}];

        always @* begin
            read_enable = 1'b0;
            read_addr = '0;
            case (phase)
                SOFT_READ: begin
                    read_enable = 1'b1;
                    read_addr = {1'b1, step_idx[7:1]};
                end
                ACS, NORMALIZE: begin
                    read_enable = !capture_slot && !issue_idx[8];
                    read_addr = phase == ACS ? {1'b0, issue_idx[6:0]} : {1'b0, issue_idx[7:1]};
                end
                OUTPUT_READ: begin
                    read_enable = 1'b1;
                    read_addr = {2'b10, out_idx[7:2]};
                end
                default: begin end
            endcase
        end

        always_ff @(posedge clk) begin
            if (!rst_n || !metric_run || metric_done) begin
                issue_idx <= '0;
                capture_slot <= 1'b0;
            end else begin
                capture_slot <= !capture_slot;
                if (capture_slot) begin
                    issue_idx <= issue_idx + 1'b1;
                    result_idx <= issue_idx[7:0];
                end
            end
            if (capture_slot && metric_run && !issue_idx[8])
                metric_word <= macro_q;
            if (phase == SOFT_CAPTURE)
                soft_pair <= step_idx[0] ? macro_q[31:16] : macro_q[15:0];
            if (phase == OUTPUT_CAPTURE)
                decoded_word <= macro_q;

            write_pending <= 1'b0;
            if (soft_code_valid) begin
                if (!load_idx[0])
                    load_even <= soft_code;
                else begin
                    write_pending <= 1'b1;
                    write_addr <= {1'b1, load_idx[8:2]};
                    write_mask <= load_idx[1] ? 4'b1100 : 4'b0011;
                    write_data <= {2{{8'(soft_code), 8'(load_even)}}};
                end
            end else if (rst_n && metric_compute) begin
                write_pending <= 1'b1;
                write_addr <= {1'b0, calc_idx[7:1]};
                if (phase == ACS) begin
                    write_mask <= calc_idx[0] ? 4'b1000 : 4'b0100;
                    write_data <= {4{8'({acs_valid, acs_metric})}};
                end else begin
                    write_mask <= calc_idx[0] ? 4'b0010 : 4'b0001;
                    write_data <= {4{8'({raw_metric[VIT_MW], normalized_metric})}};
                end
            end else if (write_decision) begin
                write_pending <= 1'b1;
                write_addr <= {2'b10, trace_idx[7:2]};
                write_mask <= 4'b0001 << trace_idx[1:0];
                write_data <= {4{{7'b0, trace_state[7]}}};
            end
        end

        sram22_256x32m4w8 u_work_ram (
            .clk(clk), .rstb(1'b1), .ce(rst_n && (read_enable || write_pending)),
            .we(write_pending), .wmask(write_mask), .addr(write_pending ? write_addr : read_addr),
            .din(write_data), .dout(macro_q)
        );
    end else begin : gen_work_array
        logic [VIT_Q-1:0] vit_in_even [0:MAX_TOTAL-1], vit_in_odd [0:MAX_TOTAL-1];
        logic [VIT_MW:0] pm_raw [0:255], pm_even [0:127], pm_odd [0:127];
        logic dec_buf [0:MAX_TOTAL-1];

        assign work_write_pending = 1'b0;
        assign calc_idx = state_idx;
        assign do_acs = rst_n && phase == ACS;
        assign metric_done = &state_idx;
        assign symbol_a = vit_in_even[step_idx];
        assign symbol_b = vit_in_odd[step_idx];
        assign stored_even = pm_even[state_idx[6:0]];
        assign stored_odd = pm_odd[state_idx[6:0]];
        assign raw_metric = pm_raw[state_idx];
        assign bit_out = dec_buf[out_idx];
        always_ff @(posedge clk) begin
            if (soft_code_valid && !load_idx[0])
                vit_in_even[load_idx[8:1]] <= soft_code;
            if (soft_code_valid && load_idx[0])
                vit_in_odd[load_idx[8:1]] <= soft_code;
            if (do_acs)
                pm_raw[state_idx] <= {acs_valid, acs_metric};
            if (rst_n && phase == NORMALIZE && !state_idx[0])
                pm_even[state_idx[7:1]] <= {raw_metric[VIT_MW], normalized_metric};
            if (rst_n && phase == NORMALIZE && state_idx[0])
                pm_odd[state_idx[7:1]] <= {raw_metric[VIT_MW], normalized_metric};
            if (write_decision)
                dec_buf[trace_idx] <= trace_state[7];
        end
    end

    if (USE_UNIFIED_SRAM) begin : gen_survivor_unified
        // Survivor storage is folded into gen_unified_sram.u_viterbi_sram.
    end else if (USE_SRAM22) begin : gen_survivor_sram
        logic [31:0] write_word, read_word, trace_word;
        logic [8:0] write_addr, read_addr;
        logic write_pending;

        // ACS visits consecutive states. Commit a completed word while the
        // next word starts, including the last word on the first normalize edge.
        always_ff @(posedge clk) begin
            write_pending <= do_acs && (&calc_idx[4:0]);
            if (do_acs) begin
                write_word <= {pick_odd, write_word[31:1]};
                if (&calc_idx[4:0])
                    write_addr <= {6'(surv_row), calc_idx[7:5]};
            end
            if (phase == TRACE_CAPTURE)
                trace_word <= read_word;
        end

        assign read_addr = {6'(trace_row), trace_state[7:5]};
        assign surv_pick = trace_word[trace_state[4:0]];
        link_survivor_sram u_surv_ram (
            .clk(clk), .enable(rst_n && (write_pending || phase == TRACE_READ)),
            .write_enable(write_pending), .addr(write_pending ? write_addr : read_addr),
            .write_data(write_word), .read_data(read_word)
        );
    end else begin : gen_survivor_array
        localparam int SURV_ADDR_W = $clog2(PHYSICAL_ROWS * 256);
        logic surv_ram [0:PHYSICAL_ROWS*256-1];
        assign surv_pick = surv_ram[SURV_ADDR_W'({trace_row, trace_state})];
        always_ff @(posedge clk) begin
            if (do_acs)
                surv_ram[SURV_ADDR_W'({surv_row, calc_idx})] <= pick_odd;
        end
    end

    // A separate register bank provides both branch metrics every ACS cycle.
    always_ff @(posedge clk) begin
        if (rst_n && phase == BRANCH)
            branch_metric[branch_idx] <= bm_next;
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
`ifdef VIT_LR_DEPTH
                    low_rate <= cfg_low_rate;
                    depth <= cfg_low_rate ? 8'(`VIT_LR_DEPTH) :
                             (cfg_n_total < MAX_DEPTH ? cfg_n_total : MAX_DEPTH);
`else
                    depth <= cfg_n_total < MAX_DEPTH ? cfg_n_total : MAX_DEPTH;
`endif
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
                        phase <= USE_WORK_SRAM ? SOFT_READ : BRANCH;
                end
                SOFT_READ: if (!work_write_pending) phase <= SOFT_CAPTURE;
                SOFT_CAPTURE: phase <= BRANCH;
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
                    if (compare_valid && compare_metric <= min_metric) begin
                        min_metric <= compare_metric;
                        best_state <= compare_idx;
                    end
                    if (!USE_WORK_SRAM)
                        state_idx <= state_idx + 1'b1;
                    if (metric_done)
                        phase <= NORMALIZE;
                end
                NORMALIZE: begin
                    if (!USE_WORK_SRAM)
                        state_idx <= state_idx + 1'b1;
                    if (metric_done) begin
                        if (last_step || step_idx >= depth) begin
                            trace_row <= surv_row;
                            trace_state <= (last_step && terminated) ? '0 : best_state;
                            trace_idx <= step_idx;
                            trace_left <= depth;
                            phase <= USE_SRAM22 ? TRACE_READ : TRACE;
                        end else begin
                            step_idx <= step_idx + 1'b1;
                            surv_row <= (surv_row == last_row) ? '0 : surv_row + 1'b1;
                            phase <= USE_WORK_SRAM ? SOFT_READ : BRANCH;
                        end
                    end
                end
                TRACE_READ: if (!USE_UNIFIED_SRAM || !work_write_pending) phase <= TRACE_CAPTURE;
                TRACE_CAPTURE: phase <= TRACE;
                TRACE: begin
                    if (trace_left != 0) begin
                        trace_state <= {trace_state[6:0], surv_pick};
                        trace_row <= (trace_row == 0) ? last_row : trace_row - 1'b1;
                        trace_idx <= trace_idx - 1'b1;
                        trace_left <= trace_left - 1'b1;
                        if (USE_SRAM22 && trace_left != 1)
                            phase <= TRACE_READ;
                    end else if (!last_step) begin
                        step_idx <= step_idx + 1'b1;
                        surv_row <= (surv_row == last_row) ? '0 : surv_row + 1'b1;
                        phase <= USE_WORK_SRAM ? SOFT_READ : BRANCH;
                    end else if (n_payload == 0) begin
                        phase <= IDLE;
                        frame_done <= 1'b1;
                    end else begin
                        out_idx <= '0;
                        phase <= USE_WORK_SRAM ? OUTPUT_READ : OUTPUT_BITS;
                    end
                end
                OUTPUT_READ: if (!work_write_pending) phase <= OUTPUT_CAPTURE;
                OUTPUT_CAPTURE: phase <= OUTPUT_BITS;
                OUTPUT_BITS: if (bit_ready) begin
                    if (out_idx == n_payload - 1'b1) begin
                        phase <= IDLE;
                        frame_done <= 1'b1;
                    end else begin
                        out_idx <= out_idx + 1'b1;
                        if (USE_WORK_SRAM)
                            phase <= OUTPUT_READ;
                    end
                end
                default: phase <= IDLE;
            endcase
        end
    end
endmodule

`ifdef LINK_SRAM22
`include "sram22_256x32m4w8.svh"
module link_survivor_sram (
    input  logic        clk, enable, write_enable,
    input  logic [8:0]  addr,
    input  logic [31:0] write_data,
    output logic [31:0] read_data
);
    sram22_512x32m4w8 u_macro (
        .clk(clk), .rstb(1'b1), .ce(enable), .we(write_enable),
        .wmask(4'b1111), .addr(addr), .din(write_data), .dout(read_data)
    );
endmodule

`ifndef LINK_SRAM22_EXTERNAL
`ifdef SYNTHESIS
(* blackbox *)
`endif
module sram22_512x32m4w8 (
    input  logic        clk, rstb, ce, we,
    input  logic [3:0]  wmask,
    input  logic [8:0]  addr,
    input  logic [31:0] din,
    output logic [31:0] dout
);
`ifndef SYNTHESIS
    // Port behavior from sram22_512x32m4w8/sram22_512x32m4w8.v at de0a9a7.
    logic [31:0] words [0:511];
    always_ff @(posedge clk) begin
        if (ce && rstb) begin
            if (we)
                for (int byte_idx = 0; byte_idx < 4; byte_idx++)
                    if (wmask[byte_idx])
                        words[addr][8*byte_idx +: 8] <= din[8*byte_idx +: 8];
            if (!we)
                dout <= words[addr];
        end
    end
`endif
endmodule
`endif
`endif
