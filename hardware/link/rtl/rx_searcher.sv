// Periodic unscaled pilot correlation, energy IIR and two-finger management.
`include "link_width_pkg.svh"

module rx_searcher #(
    parameter bit PIPE_SEARCH = 0,
    parameter int SEARCH_PERIOD_FRAMES = 1,
`ifdef SEARCH_COH_LOG2
    parameter int FRAME_CHIPS = 24576,
    parameter int COH_LOG2 = `SEARCH_COH_LOG2,
    parameter int SEGMENTS = `SEARCH_SEGMENTS,
`else
    parameter int COH_LOG2 = 10,
    parameter int SEGMENTS = 24,
`endif
    parameter int MIN_SEPARATION = 8,
    parameter int W_MF_OUT = `W_MF_OUT, parameter int F_MF_OUT = `F_MF_OUT,
    parameter int W_SRCH_IN = `W_SRCH_IN, parameter int F_SRCH_IN = `F_SRCH_IN,
    parameter int W_SRCH_DES = `W_SRCH_DES, parameter int F_SRCH_DES = `F_SRCH_DES,
    parameter int W_SRCH_COH = `W_SRCH_COH, parameter int F_SRCH_COH = `F_SRCH_COH,
    parameter int W_SRCH_SCL = `W_SRCH_SCL, parameter int F_SRCH_SCL = `F_SRCH_SCL,
    parameter int W_SRCH_SQ = `W_SRCH_SQ, parameter int F_SRCH_SQ = `F_SRCH_SQ,
    parameter int W_SRCH_INST = `W_SRCH_INST, parameter int F_SRCH_INST = `F_SRCH_INST,
    parameter int W_SRCH_DIFF = `W_SRCH_DIFF, parameter int F_SRCH_DIFF = `F_SRCH_DIFF,
    parameter int W_SRCH_STEP = `W_SRCH_STEP, parameter int F_SRCH_STEP = `F_SRCH_STEP,
    parameter int W_SRCH_AVG = `W_SRCH_AVG, parameter int F_SRCH_AVG = `F_SRCH_AVG,
    parameter int W_SRCH_FLR = `W_SRCH_FLR, parameter int F_SRCH_FLR = `F_SRCH_FLR
) (
    input  logic clk,
    input  logic rst,
    input  logic search_enable,
    input  logic [5:0] cfg_search_win_start,
    input  logic [6:0] cfg_search_win_len,
    input  logic [5:0] cfg_max_delay,

    input  logic srch_chip_valid,
    input  logic [14:0] srch_chip_idx,
    input  logic aligned_strobe,
    input  logic pn_i_bit,
    input  logic pn_q_bit,
    output logic [6:0] search_age,
    input  logic signed [W_MF_OUT-1:0] search_i,
    input  logic signed [W_MF_OUT-1:0] search_q,

    output logic decision_valid,
    output logic window_error,
    output logic [1:0] finger_active,
    output logic [1:0] finger_changed,
    output logic [5:0] finger_delay_0,
    output logic [5:0] finger_delay_1,

    output logic energy_valid,
    output logic [5:0] energy_delay,
    output logic signed [W_SRCH_INST-1:0] inst_energy,
    output logic signed [W_SRCH_AVG-1:0] avg_energy,
    output logic [5:0] peak_delay_0,
    output logic [5:0] peak_delay_1,
    output logic signed [W_SRCH_FLR-1:0] floor_sum,
    output logic [6:0] floor_count
);
    localparam int PERIOD_W = (SEARCH_PERIOD_FRAMES > 1) ? $clog2(SEARCH_PERIOD_FRAMES) : 1;
    localparam int COH_CHIPS = 1 << COH_LOG2;
    localparam int SWEEP_CHIPS = COH_CHIPS * SEGMENTS;
    localparam int CMP_F = (F_SRCH_AVG > F_SRCH_FLR) ? F_SRCH_AVG : F_SRCH_FLR;
    localparam int CMP_AW = W_SRCH_AVG + CMP_F - F_SRCH_AVG + 10;
    localparam int CMP_FW = W_SRCH_FLR + CMP_F - F_SRCH_FLR + 4;
    localparam int CMP_W = (CMP_AW > CMP_FW) ? CMP_AW : CMP_FW;

    // First-use controls initialize the three RAMs when their entries are written.
    logic signed [W_SRCH_COH-1:0] coh_re_ram [0:63], coh_im_ram [0:63];
    logic signed [W_SRCH_INST-1:0] inst_e_ram [0:63];
    logic signed [W_SRCH_AVG-1:0] avg_e_ram [0:63];

    logic [PERIOD_W-1:0] period_count;
    logic [5:0] win_start;
    logic [6:0] win_length;
    logic [2:0] sweep_age;
    logic sweep_enabled, scan_valid;
    logic [5:0] scan_idx;
    logic signed [W_SRCH_AVG-1:0] peak0_e, peak1_e;
    logic [5:0] peak0_idx, peak1_idx;
    logic pn_i, pn_q;
    logic coh_first, coh_last, inst_first, inst_last;
    logic start_frame, start_sweep, valid_window, scan_last;
    logic [6:0] delay_from_base;
    logic accept_chip;

    assign start_frame = srch_chip_valid && srch_chip_idx == 0;
    assign valid_window = cfg_search_win_len != 0 &&
        ({2'b0, cfg_search_win_start} + {1'b0, cfg_search_win_len} <=
         {2'b0, cfg_max_delay} + 8'd1);
    assign start_sweep = start_frame && period_count == 0 && search_enable && valid_window;
    assign scan_last = {1'b0, scan_idx} + 7'd1 == win_length;

    assign accept_chip = srch_chip_valid && (start_sweep ||
        (!start_frame && sweep_enabled && srch_chip_idx < 15'(SWEEP_CHIPS)));
    // The buffer advances while the search scans a chip. Account for a sample
    // already visible on the current strobe, including the next chip boundary.
    assign search_age = delay_from_base + {6'd0, aligned_strobe};

    always_ff @(posedge clk) begin
        if (rst) begin
            period_count <= '0;
            win_start <= '0;
            win_length <= '0;
            sweep_age <= '0;
            sweep_enabled <= 1'b0;
            scan_valid <= 1'b0;
            scan_idx <= '0;
            delay_from_base <= '0;
            pn_i <= 1'b0;
            pn_q <= 1'b0;
            coh_first <= 1'b0;
            coh_last <= 1'b0;
            inst_first <= 1'b0;
            inst_last <= 1'b0;
        end else begin
            if (start_frame) begin
                if (period_count == PERIOD_W'(SEARCH_PERIOD_FRAMES - 1))
                    period_count <= '0;
                else
                    period_count <= period_count + 1'b1;
                sweep_enabled <= start_sweep;
            end
            if (start_sweep) begin
                win_start <= cfg_search_win_start;
                win_length <= cfg_search_win_len;
                if (win_start != cfg_search_win_start || win_length != cfg_search_win_len)
                    sweep_age <= 3'd1;
                else if (sweep_age < 3'd5)
                    sweep_age <= sweep_age + 1'b1;
            end
            if (scan_valid) begin
                scan_valid <= !scan_last;
                scan_idx <= scan_idx + 1'b1;
                if (!scan_last && !aligned_strobe)
                    delay_from_base <= delay_from_base - 1'b1;
            end
            // A 64-entry scan consumes its last sample on the next chip strobe.
            if (accept_chip) begin
                scan_valid <= 1'b1;
                scan_idx <= '0;
                delay_from_base <= {1'b0, cfg_max_delay} -
                    {1'b0, (start_frame ? cfg_search_win_start : win_start)};
                pn_i <= pn_i_bit;
                pn_q <= pn_q_bit;
                coh_first <= srch_chip_idx[COH_LOG2-1:0] == 0;
                coh_last <= srch_chip_idx[COH_LOG2-1:0] == COH_LOG2'(COH_CHIPS-1);
                inst_first <= srch_chip_idx < 15'(COH_CHIPS);
                inst_last <= srch_chip_idx == 15'(SWEEP_CHIPS-1);
            end
        end
    end

    typedef struct packed {
        logic [5:0] idx;
        logic first_segment;
        logic last_segment;
        logic last_hypothesis;
    } energy_tag_t;

    typedef struct packed {
        energy_tag_t energy;
        logic first_chip, last_chip;
        logic neg_i, neg_q;
        logic valid;
    } scan_tag_t;
    scan_tag_t addr_tag, sample_tag, input_tag, des_tag, write_tag;
    logic signed [W_MF_OUT-1:0] read_i, read_q, sample_i, sample_q;
    logic signed [W_SRCH_IN-1:0] quant_re, quant_im;
    logic signed [W_SRCH_DES-1:0] corr_re, corr_im;
    logic signed [W_SRCH_COH-1:0] sum_re, sum_im;

    if (PIPE_SEARCH) begin : g_registered_addr
        assign read_i = search_i;
        assign read_q = search_q;
    end else begin : g_async_read
        always_ff @(posedge clk) begin
            read_i <= search_i;
            read_q <= search_q;
        end
    end

    logic signed [W_SRCH_IN-1:0] input_re, input_im;
    logic signed [W_SRCH_IN:0] input_re_ext, input_im_ext;
    logic signed [W_SRCH_IN:0] des_a_re, des_b_re, des_a_im, des_b_im;
    logic signed [W_SRCH_DES-1:0] des_re, des_im;
    logic signed [W_SRCH_COH-1:0] coh_prev_re, coh_prev_im, coh_next_re, coh_next_im;
    logic signed [W_SRCH_SCL-1:0] scl_next_re, scl_next_im, scl_re, scl_im;

    fx_quant_s #(W_MF_OUT, F_MF_OUT, W_SRCH_IN, F_SRCH_IN) u_input_re (sample_i, quant_re);
    fx_quant_s #(W_MF_OUT, F_MF_OUT, W_SRCH_IN, F_SRCH_IN) u_input_im (sample_q, quant_im);
    // Sign extension before negation preserves -MIN as an exact operand.
    assign input_re_ext = {input_re[W_SRCH_IN-1], input_re};
    assign input_im_ext = {input_im[W_SRCH_IN-1], input_im};
    assign des_a_re = input_tag.neg_i ? -input_re_ext : input_re_ext;
    assign des_b_re = input_tag.neg_q ? -input_im_ext : input_im_ext;
    assign des_a_im = input_tag.neg_i ? -input_im_ext : input_im_ext;
    assign des_b_im = input_tag.neg_q ? -input_re_ext : input_re_ext;
    fx_add_s #(W_SRCH_IN+1, F_SRCH_IN, W_SRCH_IN+1, F_SRCH_IN, W_SRCH_DES, F_SRCH_DES)
        u_despread_re (des_a_re, des_b_re, des_re);
    fx_sub_s #(W_SRCH_IN+1, F_SRCH_IN, W_SRCH_IN+1, F_SRCH_IN, W_SRCH_DES, F_SRCH_DES)
        u_despread_im (des_a_im, des_b_im, des_im);

    // Snapshot the outgoing scan even when the next chip starts on this edge.
    always_ff @(posedge clk) begin
        if (rst) begin
            addr_tag <= '0;
            sample_tag <= '0;
            input_tag <= '0;
            des_tag <= '0;
            write_tag <= '0;
        end else begin
            addr_tag <= {scan_idx, inst_first, inst_last, scan_last, coh_first, coh_last, pn_i, pn_q, scan_valid};
            sample_tag <= addr_tag;
            input_tag <= sample_tag;
            des_tag <= input_tag;
            write_tag <= des_tag;
        end
        sample_i <= read_i;
        sample_q <= read_q;
        input_re <= quant_re;
        input_im <= quant_im;
        corr_re <= des_re;
        corr_im <= des_im;
        coh_prev_re <= input_tag.first_chip ? '0 : coh_re_ram[input_tag.energy.idx];
        coh_prev_im <= input_tag.first_chip ? '0 : coh_im_ram[input_tag.energy.idx];
        sum_re <= coh_next_re;
        sum_im <= coh_next_im;
    end

    fx_add_s #(W_SRCH_COH, F_SRCH_COH, W_SRCH_DES, F_SRCH_DES, W_SRCH_COH, F_SRCH_COH)
        u_coh_re (coh_prev_re, corr_re, coh_next_re);
    fx_add_s #(W_SRCH_COH, F_SRCH_COH, W_SRCH_DES, F_SRCH_DES, W_SRCH_COH, F_SRCH_COH)
        u_coh_im (coh_prev_im, corr_im, coh_next_im);
    fx_shift_s #(W_SRCH_COH, F_SRCH_COH, -COH_LOG2, W_SRCH_SCL, F_SRCH_SCL)
        u_scale_re (sum_re, scl_next_re);
    fx_shift_s #(W_SRCH_COH, F_SRCH_COH, -COH_LOG2, W_SRCH_SCL, F_SRCH_SCL)
        u_scale_im (sum_im, scl_next_im);

    energy_tag_t scl_tag, sq_tag, inst_tag, diff_tag, step_tag, result_tag;
    logic inst_valid, diff_valid, step_valid;
    logic signed [W_SRCH_INST-1:0] inst_next, inst_q, inst_diff, inst_step;
    logic signed [W_SRCH_AVG-1:0] avg_diff, avg_step;
    logic signed [W_SRCH_DIFF-1:0] diff_q;
    logic signed [W_SRCH_STEP-1:0] step_q;
    logic [5:0] mgr_addr;
    logic scl_valid, sq_valid;
    logic signed [W_SRCH_SQ-1:0] sq_next, sq_value;
    logic signed [W_SRCH_INST-1:0] inst_prev;
    logic signed [W_SRCH_AVG-1:0] avg_prev, avg_seed, avg_updated;
    logic signed [W_SRCH_DIFF-1:0] iir_diff;
    logic signed [W_SRCH_STEP-1:0] iir_step;
    logic [1:0] iir_shift;
    logic [5:0] final_start;
    logic [6:0] final_length;
    logic [2:0] final_age;
    logic [5:0] mgr_idx;

    // Window metadata is held until the energy and manager stages drain.
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_valid <= 1'b0;
            sq_valid <= 1'b0;
        end else begin
            scl_valid <= write_tag.valid && write_tag.last_chip;
            sq_valid <= scl_valid;
        end
    end

    always_ff @(posedge clk) begin
        if (scan_valid && coh_last && inst_last && scan_idx == 0) begin
            final_start <= win_start;
            final_length <= win_length;
            final_age <= sweep_age;
        end
        if (write_tag.valid && write_tag.last_chip) begin
            scl_re <= scl_next_re;
            scl_im <= scl_next_im;
            scl_tag <= write_tag.energy;
        end
        if (scl_valid) begin
            sq_value <= sq_next;
            sq_tag <= scl_tag;
        end
    end

    fx_abs2_s #(W_SRCH_SCL, F_SRCH_SCL, W_SRCH_SQ, F_SRCH_SQ) u_sq (scl_re, scl_im, sq_next);
    fx_add_s #(W_SRCH_INST, F_SRCH_INST, W_SRCH_SQ, F_SRCH_SQ, W_SRCH_INST, F_SRCH_INST)
        u_inst (inst_prev, sq_value, inst_next);

    always_ff @(posedge clk) begin
        inst_prev <= scl_tag.first_segment ? '0 : inst_e_ram[scl_tag.idx];
        avg_prev <= avg_e_ram[sq_valid && sq_tag.last_segment ? sq_tag.idx : mgr_addr];
        inst_valid <= !rst && sq_valid && sq_tag.last_segment;
        diff_valid <= !rst && inst_valid;
        step_valid <= !rst && diff_valid;
        energy_valid <= !rst && step_valid;
        inst_tag <= sq_tag;
        diff_tag <= inst_tag;
        step_tag <= diff_tag;
        result_tag <= step_tag;
        inst_q <= inst_next;
        inst_diff <= inst_q;
        inst_step <= inst_diff;
        inst_energy <= inst_step;
        avg_diff <= avg_prev;
        avg_step <= avg_diff;
        diff_q <= iir_diff;
        step_q <= iir_step;
        avg_energy <= final_age <= 1 ? avg_seed : avg_updated;
    end
    assign energy_delay = final_start + result_tag.idx;
    fx_quant_s #(W_SRCH_INST, F_SRCH_INST, W_SRCH_AVG, F_SRCH_AVG) u_avg_seed (inst_step, avg_seed);
    fx_sub_s #(W_SRCH_INST, F_SRCH_INST, W_SRCH_AVG, F_SRCH_AVG, W_SRCH_DIFF, F_SRCH_DIFF)
        u_diff (inst_q, avg_prev, iir_diff);

    always_comb begin
        case (final_age)
            3'd2: iir_shift = 2'd1;
            3'd3, 3'd4: iir_shift = 2'd2;
            default: iir_shift = 2'd3;
        endcase
    end

    // Align all three schedules at F_DIFF+3 and round only at the step output.
    logic signed [W_SRCH_DIFF+1:0] step_raw;
    assign step_raw = $signed({{2{diff_q[W_SRCH_DIFF-1]}}, diff_q}) <<< (2'd3 - iir_shift);
    fx_quant_s #(W_SRCH_DIFF+2, F_SRCH_DIFF+3, W_SRCH_STEP, F_SRCH_STEP) u_step (step_raw, iir_step);
    fx_add_s #(W_SRCH_AVG, F_SRCH_AVG, W_SRCH_STEP, F_SRCH_STEP, W_SRCH_AVG, F_SRCH_AVG)
        u_iir (avg_step, step_q, avg_updated);

    always_ff @(posedge clk) begin
        if (!rst && write_tag.valid && !write_tag.last_chip) begin
            coh_re_ram[write_tag.energy.idx] <= sum_re;
            coh_im_ram[write_tag.energy.idx] <= sum_im;
        end
        if (!rst && sq_valid && !sq_tag.last_segment)
            inst_e_ram[sq_tag.idx] <= inst_next;
        if (!rst && energy_valid)
            avg_e_ram[result_tag.idx] <= avg_energy;
    end

    typedef enum logic [3:0] {
        IDLE, SECOND_PEAK, FLOOR_SUM, REFINE_0, REFINE_1, DROP_CLOSE,
        ASSIGN_0, ASSIGN_1, PUBLISH
    } manager_state_t;

    manager_state_t manager_state;
    logic [5:0] committed_start;
    logic [6:0] committed_length;
    logic [1:0] work_active;
    logic [5:0] work_idx0, work_idx1;
    logic signed [W_SRCH_AVG-1:0] work_e0, work_e1;
    logic second_found, off_peak, mgr_last;
    logic signed [W_SRCH_FLR-1:0] floor_next;

    function automatic logic nearby(input logic [5:0] a, input logic [5:0] b);
        nearby = (a >= b ? a - b : b - a) < 6'(MIN_SEPARATION);
    endfunction

    assign off_peak = !nearby(mgr_idx, peak0_idx) && !nearby(mgr_idx, peak1_idx);
    assign mgr_last = {1'b0, mgr_idx} + 7'd1 == final_length;
    // Prefetch the next manager entry while consuming the current one.
    assign mgr_addr = (manager_state == SECOND_PEAK || manager_state == FLOOR_SUM) && !mgr_last
                      ? mgr_idx + 1'b1 : 6'd0;
    assign peak_delay_0 = final_start + peak0_idx;
    assign peak_delay_1 = final_start + peak1_idx;
    fx_add_s #(W_SRCH_FLR, F_SRCH_FLR, W_SRCH_AVG, F_SRCH_AVG, W_SRCH_FLR, F_SRCH_FLR)
        u_floor (floor_sum, avg_prev, floor_next);

    logic selected_finger, refining;
    logic [5:0] current_idx, candidate_idx;
    logic signed [W_SRCH_AVG-1:0] current_e, candidate_e, weaker_e, threshold_e;
    logic candidate_covered, weaker_slot, refine0, unlock, refine, lock, reassign;
    logic signed [W_SRCH_AVG+6:0] counted_energy;
    logic signed [CMP_W-1:0] scaled_counted_energy, scaled_floor;
    localparam int RATIO_W = W_SRCH_AVG + 5;
    logic signed [RATIO_W-1:0] ref_peak, ref_cur, reass_peak, reass_min;

    assign refining = manager_state == REFINE_0 || manager_state == REFINE_1;
    assign selected_finger = manager_state == REFINE_1;
    assign current_idx = selected_finger ? work_idx1 : work_idx0;
    assign current_e = selected_finger ? work_e1 : work_e0;
    // Keep the work slots stable through candidate selection, multiplication
    // and comparison. Only the commit edge updates the next decision's inputs.
    logic [2:0] decision_phase;
    logic commit_slot;
    assign commit_slot = decision_phase == 5;
    always_ff @(posedge clk) begin
        if (rst || commit_slot || !(refining || manager_state == ASSIGN_0 || manager_state == ASSIGN_1))
            decision_phase <= '0;
        else
            decision_phase <= decision_phase + 1'b1;
        refine0 <= current_idx != peak0_idx && nearby(current_idx, peak0_idx);
        candidate_idx <= (refining ? refine0 : manager_state == ASSIGN_0) ? peak0_idx : peak1_idx;
        candidate_e <= (refining ? refine0 : manager_state == ASSIGN_0) ? peak0_e : peak1_e;
        candidate_covered <= (work_active[0] && nearby(work_idx0, candidate_idx)) ||
                               (work_active[1] && nearby(work_idx1, candidate_idx));
        threshold_e <= refining ? current_e : candidate_e;
        counted_energy <= threshold_e * $signed({1'b0, floor_count});
        unlock <= scaled_counted_energy < ((scaled_floor <<< 3) + (scaled_floor <<< 1) + scaled_floor);
        lock <= (floor_sum <= 0) ? (candidate_e > 0) :
                (scaled_counted_energy >= ((scaled_floor <<< 3) + (scaled_floor <<< 2) + scaled_floor));
        refine <= current_idx != candidate_idx && nearby(current_idx, candidate_idx) && ref_peak > ref_cur;
        weaker_e <= work_e0 > work_e1 ? work_e1 : work_e0;
        reassign <= reass_peak > reass_min;
    end

    assign weaker_slot = work_e0 > work_e1;

    assign scaled_counted_energy = CMP_W'(counted_energy) <<< (CMP_F-F_SRCH_AVG+3);
    assign scaled_floor = CMP_W'(floor_sum) <<< (CMP_F-F_SRCH_FLR);
    assign ref_peak = RATIO_W'(candidate_e) <<< 4;
    assign ref_cur = (RATIO_W'(current_e) <<< 4) + RATIO_W'(current_e);
    assign reass_peak = RATIO_W'(candidate_e) <<< 2;
    assign reass_min = (RATIO_W'(weaker_e) <<< 2) + RATIO_W'(weaker_e);

    logic assign_slot;
    assign assign_slot = work_active[0] && (!work_active[1] || weaker_slot);

    always_ff @(posedge clk) begin
        if (rst) begin
            manager_state <= IDLE;
            mgr_idx <= '0;
            committed_start <= '0;
            committed_length <= '0;
            peak0_idx <= '0;
            peak1_idx <= '0;
            peak0_e <= '0;
            peak1_e <= '0;
            second_found <= 1'b0;
            floor_sum <= '0;
            floor_count <= '0;
            work_active <= '0;
            work_idx0 <= '0;
            work_idx1 <= '0;
            work_e0 <= '0;
            work_e1 <= '0;
            finger_active <= '0;
            finger_delay_0 <= '0;
            finger_delay_1 <= '0;
            decision_valid <= 1'b0;
            window_error <= 1'b0;
            finger_changed <= '0;
        end else begin
            decision_valid <= 1'b0;
            window_error <= start_frame && period_count == 0 && search_enable && !valid_window;
            finger_changed <= '0;
            case (manager_state)
                IDLE: if (energy_valid) begin
                    if (result_tag.idx == 0 || avg_energy > peak0_e) begin
                        peak0_idx <= result_tag.idx;
                        peak0_e <= avg_energy;
                    end
                    if (result_tag.last_hypothesis) begin
                        mgr_idx <= '0;
                        second_found <= 1'b0;
                        work_active <= (committed_start == final_start && committed_length == final_length)
                            ? finger_active : 2'b00;
                        work_idx0 <= finger_delay_0 - final_start;
                        work_idx1 <= finger_delay_1 - final_start;
                        manager_state <= SECOND_PEAK;
                    end
                end
                SECOND_PEAK: begin
                    if (!nearby(mgr_idx, peak0_idx) && (!second_found || avg_prev > peak1_e)) begin
                        second_found <= 1'b1;
                        peak1_idx <= mgr_idx;
                        peak1_e <= avg_prev;
                    end
                    if (mgr_idx == work_idx0)
                        work_e0 <= avg_prev;
                    if (mgr_idx == work_idx1)
                        work_e1 <= avg_prev;
                    mgr_idx <= mgr_idx + 1'b1;
                    if (mgr_last) begin
                        floor_sum <= '0;
                        floor_count <= '0;
                        if (!second_found && nearby(mgr_idx, peak0_idx)) begin
                            // There are no delays outside the first peak cluster.
                            window_error <= 1'b1;
                            manager_state <= IDLE;
                        end else begin
                            mgr_idx <= '0;
                            manager_state <= FLOOR_SUM;
                        end
                    end
                end
                FLOOR_SUM: begin
                    if (off_peak) begin
                        floor_sum <= floor_next;
                        floor_count <= floor_count + 1'b1;
                    end
                    mgr_idx <= mgr_idx + 1'b1;
                    if (mgr_last) begin
                        if (floor_count == 0 && !off_peak) begin
                            window_error <= 1'b1;
                            manager_state <= IDLE;
                        end else begin
                            manager_state <= REFINE_0;
                        end
                    end
                end
                REFINE_0: if (commit_slot) begin
                    if (work_active[0]) begin
                        if (unlock)
                            work_active[0] <= 1'b0;
                        else if (refine) begin
                            work_idx0 <= candidate_idx;
                            work_e0 <= candidate_e;
                        end
                    end
                    manager_state <= REFINE_1;
                end
                REFINE_1: if (commit_slot) begin
                    if (work_active[1]) begin
                        if (unlock)
                            work_active[1] <= 1'b0;
                        else if (refine) begin
                            work_idx1 <= candidate_idx;
                            work_e1 <= candidate_e;
                        end
                    end
                    manager_state <= DROP_CLOSE;
                end
                DROP_CLOSE: begin
                    if (&work_active && nearby(work_idx0, work_idx1))
                        work_active[work_e0 >= work_e1] <= 1'b0;
                    manager_state <= ASSIGN_0;
                end
                ASSIGN_0, ASSIGN_1: if (commit_slot) begin
                    if (lock && !candidate_covered && (!(&work_active) || reassign)) begin
                        work_active[assign_slot] <= 1'b1;
                        if (assign_slot) begin
                            work_idx1 <= candidate_idx;
                            work_e1 <= candidate_e;
                        end else begin
                            work_idx0 <= candidate_idx;
                            work_e0 <= candidate_e;
                        end
                    end
                    manager_state <= (manager_state == ASSIGN_0) ? ASSIGN_1 : PUBLISH;
                end
`ifdef SEARCH_COH_LOG2
                // A short sweep must still update the fingers at the frame boundary.
                PUBLISH: if (SWEEP_CHIPS == FRAME_CHIPS ||
                             (srch_chip_valid && srch_chip_idx == 15'(FRAME_CHIPS-1))) begin
`else
                PUBLISH: begin
`endif
                    decision_valid <= 1'b1;
                    committed_start <= final_start;
                    committed_length <= final_length;
                    finger_active <= work_active;
                    finger_changed[0] <= (work_active[0] != finger_active[0]) ||
                        (work_active[0] && finger_delay_0 != final_start + work_idx0);
                    finger_changed[1] <= (work_active[1] != finger_active[1]) ||
                        (work_active[1] && finger_delay_1 != final_start + work_idx1);
                    if (committed_start == final_start && committed_length == final_length || work_active[0])
                        finger_delay_0 <= final_start + work_idx0;
                    else
                        finger_delay_0 <= '0;
                    if (committed_start == final_start && committed_length == final_length || work_active[1])
                        finger_delay_1 <= final_start + work_idx1;
                    else
                        finger_delay_1 <= '0;
                    manager_state <= IDLE;
                end
                default: manager_state <= IDLE;
            endcase
        end
    end
endmodule
