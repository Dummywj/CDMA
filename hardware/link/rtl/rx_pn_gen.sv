// IS-95 short PN and receiver chip timing.
module rx_pn_gen (
    input  logic        clk,
    input  logic        rst,
    input  logic        cfg_load,
    input  logic [47:0] cfg_init_sys_chip,
    input  logic [14:0] cfg_init_pn_phase,
    input  logic [14:0] cfg_init_frame_offset,
    input  logic        chip_strobe,
    output logic        ready,
    output logic [47:0] sys_chip_count,
    output logic [14:0] pn_phase,
    output logic [14:0] frame_offset_chips,
    output logic        pn_i_neg,
    output logic        pn_q_neg,
    output logic        finger_pn_valid,
    output logic        finger_pn_i_neg,
    output logic        finger_pn_q_neg
);
    // State bit k holds the chip at lag k+1 relative to the next raw chip.
    localparam logic [14:0] I_MASK = 15'h42e2;
    localparam logic [14:0] Q_MASK = 15'h4f1c;

    function automatic [14:0] lfsr_step(
        input logic [14:0] state, input logic [14:0] mask
    );
        lfsr_step = {state[13:0], ^(state & mask)};
    endfunction

    // Elaborate the input parity mask for one bit after a 256-chip jump.
    function automatic [14:0] jump_row(
        input logic [14:0] mask, input integer bit_idx
    );
        logic [14:0] row;
        row = 15'd1 << bit_idx;
        for (integer k = 0; k < 256; k = k + 1)
            row = (row >> 1) ^ (row[0] ? mask : 15'd0);
        jump_row = row;
    endfunction

    logic [14:0] lfsr_i, lfsr_q, jumped_i, jumped_q;
    for (genvar bit_idx = 0; bit_idx < 15; bit_idx = bit_idx + 1) begin : g_jump
        localparam logic [14:0] ROW_I = jump_row(I_MASK, bit_idx);
        localparam logic [14:0] ROW_Q = jump_row(Q_MASK, bit_idx);
        assign jumped_i[bit_idx] = ^(lfsr_i & ROW_I);
        assign jumped_q[bit_idx] = ^(lfsr_q & ROW_Q);
    end

    logic [14:0] phase_to_load, effective_phase, steps_left;
    logic [3:0] finger_valid, finger_i, finger_q;
    logic load_pending;
    logic [8:0] phase_lo;
    logic [6:0] phase_hi;
    assign phase_to_load = {phase_hi + {6'd0, phase_lo[8]}, phase_lo[7:0]};
    logic [47:0] sys_next;
    // Precompute carry into each byte for the next accepted chip.
    assign sys_next[7:0] = sys_chip_count[7:0] + 1'b1;
    for (genvar k = 8; k < 48; k = k + 8) begin : g_byte
        logic carry;
        always_ff @(posedge clk) begin
            if (rst)
                carry <= 1'b0;
            else if (cfg_load)
                carry <= &cfg_init_sys_chip[k-1:0];
            else if (ready && chip_strobe)
                carry <= (&sys_chip_count[k-1:1]) && !sys_chip_count[0];
        end
        assign sys_next[k +: 8] = sys_chip_count[k +: 8] + {7'd0, carry};
    end
    always_ff @(posedge clk) begin
        load_pending <= !rst && cfg_load;
        phase_lo <= {1'b0, cfg_init_pn_phase[7:0]} + {1'b0, cfg_init_frame_offset[7:0]};
        phase_hi <= cfg_init_pn_phase[14:8] + cfg_init_frame_offset[14:8];
    end

    // MATLAB rotates both sequences to the one following the inserted zero.
    // At phase 32767 emit that zero while holding the last raw LFSR state.
    assign pn_i_neg = ready && (effective_phase != 15'd32767) && lfsr_i[0];
    assign pn_q_neg = ready && (effective_phase != 15'd32767) && lfsr_q[0];
    assign finger_pn_valid = finger_valid[3];
    assign finger_pn_i_neg = finger_i[3];
    assign finger_pn_q_neg = finger_q[3];

    always_ff @(posedge clk) begin
        if (rst) begin
            sys_chip_count    <= '0;
            pn_phase          <= '0;
            frame_offset_chips <= '0;
            effective_phase   <= '0;
            steps_left        <= '0;
            lfsr_i            <= 15'd1;
            lfsr_q            <= 15'd1;
            ready             <= 1'b1;
            finger_valid      <= '0;
            finger_i          <= '0;
            finger_q          <= '0;
        end else if (cfg_load) begin
            sys_chip_count    <= cfg_init_sys_chip;
            pn_phase          <= cfg_init_pn_phase;
            frame_offset_chips <= cfg_init_frame_offset;
            lfsr_i            <= 15'd1;
            lfsr_q            <= 15'd1;
            ready             <= 1'b0;
            finger_valid      <= '0;
            finger_i          <= '0;
            finger_q          <= '0;
        end else if (load_pending) begin
            effective_phase <= phase_to_load;
            steps_left <= (phase_to_load == 15'd32767) ? 15'd32766 : phase_to_load;
            ready <= phase_to_load == 0;
        end else if (!ready) begin
            if (steps_left[14:8] != 0) begin
                steps_left <= steps_left - 15'd256;
                lfsr_i <= jumped_i;
                lfsr_q <= jumped_q;
            end else begin
                steps_left <= steps_left - 1'b1;
                lfsr_i <= lfsr_step(lfsr_i, I_MASK);
                lfsr_q <= lfsr_step(lfsr_q, Q_MASK);
            end
            ready <= (steps_left == 15'd1) || (steps_left == 15'd256);
        end else if (chip_strobe) begin
            finger_valid <= {finger_valid[2:0], 1'b1};
            finger_i <= {finger_i[2:0], pn_i_neg};
            finger_q <= {finger_q[2:0], pn_q_neg};
            sys_chip_count <= sys_next;
            pn_phase <= pn_phase + 1'b1;
            effective_phase <= effective_phase + 1'b1;
            if (effective_phase != 15'd32766) begin
                lfsr_i <= lfsr_step(lfsr_i, I_MASK);
                lfsr_q <= lfsr_step(lfsr_q, Q_MASK);
            end
        end
    end
endmodule
