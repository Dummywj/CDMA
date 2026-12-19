`include "link_width_pkg.svh"

module rx_pilot_ma (
    input  logic clk,
    input  logic rst,
    input  logic sym_valid,
    input  logic [1:0] sym_active,
    input  logic [31:0] sym_segment,
    input  logic [2*`W_PIL_SYM-1:0] pilot_i, pilot_q,
    input  logic [2*`W_RK_SYM-1:0] traffic_i, traffic_q,
    output logic aligned_valid,
    output logic [1:0] aligned_active,
    output logic [2*`W_PIL_HHAT-1:0] hhat_i, hhat_q,
    output logic [2*`W_RK_SYM-1:0] aligned_i, aligned_q
`ifdef LINK_SRAM22
    ,
    output logic        sram_ce,
    output logic        sram_we,
    output logic [3:0]  sram_wmask,
    output logic [7:0]  sram_addr,
    output logic [31:0] sram_din,
    input  logic [31:0] sram_dout
`endif
);
`ifdef LINK_SRAM22
    localparam bit USE_SHARED_RAKE_SRAM =
        (`W_PIL_SYM <= 6) && ((2 * `W_RK_SYM + 1) <= 16) && (`W_RK_SOFT <= 5);
`else
    localparam bit USE_SHARED_RAKE_SRAM = 1'b0;
`endif
    localparam int TAG_W = USE_SHARED_RAKE_SRAM ? (16 - 2 * `W_PIL_SYM) : 17;
    localparam int SEG_W = TAG_W - 1;
    localparam int PIL_W = 2*`W_PIL_SYM + TAG_W;
    localparam int TRAFFIC_W = 2*`W_RK_SYM + 1;
`ifdef LINK_SRAM22
    localparam bit USE_SRAM22 = !USE_SHARED_RAKE_SRAM && (PIL_W <= 32);
    localparam bit USE_TRAFFIC_SRAM = !USE_SHARED_RAKE_SRAM && (TRAFFIC_W <= 16);
`else
    localparam bit USE_SRAM22 = 1'b0;
    localparam bit USE_TRAFFIC_SRAM = 1'b0;
`endif
    typedef enum logic [3:0] {
        IDLE, READ_CENTER, READ_OUTGOING, READ_TRAFFIC, CAPTURE_OUTGOING,
        PRE_SUB, SUBTRACT, PRE_ADD, ADD_CURRENT
    } state_t;
    state_t state;

    logic finger;
    logic [6:0] pilot_ptr, center_ptr, filled;
    logic [5:0] traffic_ptr;
    logic [1:0] current_active;
    logic [31:0] current_segment;
    logic [2*`W_PIL_SYM-1:0] current_i, current_q;
    logic [2*`W_RK_SYM-1:0] current_traffic_i, current_traffic_q;

    logic [7:0] pilot_addr;
    logic [PIL_W-1:0] pilot_write, pilot_read;
    logic [TRAFFIC_W-1:0] traffic_write, traffic_read;
    logic [TAG_W-1:0] center_tag, outgoing_tag, current_tag, shared_center_tag;

    logic [2*TAG_W-1:0] active_tags, next_tags;
    logic [2*`W_PIL_MA-1:0] active_i, active_q, next_i, next_q;
    logic [TAG_W-1:0] active_tag, next_tag;
    logic center_changed, promote_next, subtract_old, add_to_active, same_next;
    logic signed [`W_PIL_MA-1:0] staged_i, staged_q;
    logic signed [`W_PIL_MA-1:0] add_a_i, add_a_q, sum_i, sum_q, output_i, output_q;
    logic signed [`W_PIL_SYM:0] add_b_i, add_b_q;
    logic signed [`W_PIL_HHAT-1:0] scaled_i, scaled_q;

    // Tags encode MATLAB's inactive sentinel separately from active segment IDs.
    // In shared-SRAM mode, SEG_W >= 3 bits (9 bits for W_PIL_SYM=3) covers far
    // more frames than the 127-symbol (< 1 frame) moving-average window.
    assign current_tag = {current_active[finger], current_segment[finger*16 +: SEG_W]};
    assign outgoing_tag = pilot_read[2*`W_PIL_SYM +: TAG_W];
    assign active_tag = active_tags[finger*TAG_W +: TAG_W];
    assign next_tag = next_tags[finger*TAG_W +: TAG_W];
    assign center_changed = center_tag != active_tag;
    assign promote_next = center_tag[TAG_W-1] && center_tag == next_tag;
    assign subtract_old = filled == 7'd127 && center_tag[TAG_W-1] && outgoing_tag == center_tag;
    assign add_to_active = current_tag[TAG_W-1] && current_tag == center_tag;
    assign same_next = !center_changed && current_tag == next_tag;

    assign pilot_addr = {state == READ_CENTER ? center_ptr : pilot_ptr, finger};
    assign pilot_write = {
        current_active[finger] ? current_tag : {TAG_W{1'b0}},
        current_q[finger*`W_PIL_SYM +: `W_PIL_SYM],
        current_i[finger*`W_PIL_SYM +: `W_PIL_SYM]
    };
    assign traffic_write = {
        current_active[finger],
        current_traffic_q[finger*`W_RK_SYM +: `W_RK_SYM],
        current_traffic_i[finger*`W_RK_SYM +: `W_RK_SYM]
    };

    if (USE_SHARED_RAKE_SRAM) begin : gen_shared_sram
`ifdef LINK_SRAM22
        logic [15:0] shared_half;
        assign shared_half = finger ? sram_dout[31:16] : sram_dout[15:0];
        assign shared_center_tag = shared_half[2*`W_PIL_SYM +: TAG_W];
        assign sram_ce = !rst && (state == READ_CENTER || state == READ_OUTGOING ||
                                  state == READ_TRAFFIC || state == SUBTRACT || state == ADD_CURRENT);
        assign sram_we = state == SUBTRACT || state == ADD_CURRENT;
        assign sram_wmask = finger ? 4'b1100 : 4'b0011;
        always @* begin
            case (state)
                READ_CENTER:  sram_addr = {1'b0, center_ptr};
                READ_OUTGOING,
                SUBTRACT:     sram_addr = {1'b0, pilot_ptr};
                default:      sram_addr = {2'b10, traffic_ptr};
            endcase
        end
        assign sram_din = state == SUBTRACT ? {2{16'(pilot_write)}} : {2{16'(traffic_write)}};

        always_ff @(posedge clk) begin
            if (state == READ_TRAFFIC)
                pilot_read <= shared_half[PIL_W-1:0];
            if (state == CAPTURE_OUTGOING)
                traffic_read <= shared_half[TRAFFIC_W-1:0];
        end
`else
        assign shared_center_tag = '0;
`endif
    end else begin : gen_local_storage
        assign shared_center_tag = '0;
`ifdef LINK_SRAM22
        assign sram_ce = 1'b0;
        assign sram_we = 1'b0;
        assign sram_wmask = 4'b0000;
        assign sram_addr = 8'd0;
        assign sram_din = 32'd0;
`endif
    if (USE_SRAM22) begin : gen_pilot_sram
        logic [31:0] read_word;
        logic [PIL_W-1:0] write_word, next_write_word;
        logic [7:0] macro_addr;

        // Queue the two writes when accepting the symbol. SRAM address and
        // data are driven by dedicated registers near the macro.
        always_ff @(posedge clk) begin
            if (state == IDLE && sym_valid) begin
                macro_addr <= {center_ptr, 1'b0};
                write_word <= {
                    sym_active[0] ? {1'b1, sym_segment[15:0]} : 17'b0,
                    pilot_q[0 +: `W_PIL_SYM], pilot_i[0 +: `W_PIL_SYM]
                };
                next_write_word <= {
                    sym_active[1] ? {1'b1, sym_segment[31:16]} : 17'b0,
                    pilot_q[`W_PIL_SYM +: `W_PIL_SYM], pilot_i[`W_PIL_SYM +: `W_PIL_SYM]
                };
            end else if (state == READ_CENTER) begin
                macro_addr[7:1] <= pilot_ptr;
            end else if (state == SUBTRACT) begin
                macro_addr <= {center_ptr, 1'b1};
                write_word <= next_write_word;
            end
        end
        link_pilot_sram u_pilot_ram (
            .clk(clk), .enable(!rst && (state == READ_CENTER || state == READ_OUTGOING || state == SUBTRACT)),
            .write_enable(state == SUBTRACT), .addr(macro_addr),
            .write_data(32'(write_word)), .read_data(read_word)
        );
        // Capture center and outgoing reads on successive edges. Arithmetic
        // then uses the registered outgoing sample in SUBTRACT.
        always_ff @(posedge clk)
            pilot_read <= read_word[PIL_W-1:0];
    end else begin : gen_pilot_array
        logic [PIL_W-1:0] pilot_ram [0:253];
        always_ff @(posedge clk) begin
            if (state == READ_CENTER || state == READ_OUTGOING)
                pilot_read <= pilot_ram[pilot_addr];
            if (state == SUBTRACT)
                pilot_ram[pilot_addr] <= pilot_write;
        end
    end

    if (USE_TRAFFIC_SRAM) begin : gen_traffic_sram
        logic [6:0] macro_addr;
        logic [TRAFFIC_W-1:0] write_word, next_write_word;
        logic [15:0] macro_q;

        always_ff @(posedge clk) begin
            if (state == IDLE && sym_valid) begin
                macro_addr <= {traffic_ptr, 1'b0};
                write_word <= {
                    sym_active[0], traffic_q[0 +: `W_RK_SYM], traffic_i[0 +: `W_RK_SYM]
                };
                next_write_word <= {
                    sym_active[1], traffic_q[`W_RK_SYM +: `W_RK_SYM],
                    traffic_i[`W_RK_SYM +: `W_RK_SYM]
                };
            end else if (state == SUBTRACT) begin
                macro_addr[0] <= 1'b1;
                write_word <= next_write_word;
            end
            if (state == CAPTURE_OUTGOING)
                traffic_read <= macro_q[TRAFFIC_W-1:0];
        end

        sram22_128x16m4w8 u_traffic_ram (
            .clk(clk), .rstb(1'b1), .ce(!rst && (state == READ_OUTGOING || state == SUBTRACT)),
            .we(state == SUBTRACT), .wmask(2'b11), .addr(macro_addr),
            .din(16'(write_word)), .dout(macro_q)
        );
    end else begin : gen_traffic_array
        logic [TRAFFIC_W-1:0] traffic_ram [0:125];
        always_ff @(posedge clk) begin
            if (state == READ_OUTGOING)
                traffic_read <= traffic_ram[{traffic_ptr, finger}];
            if (state == SUBTRACT) begin
                traffic_ram[{traffic_ptr, finger}] <= traffic_write;
            end
        end
    end
    end

    // The same two adders handle the outgoing subtraction and incoming addition.
    always_ff @(posedge clk) begin
        add_a_i <= '0;
        add_a_q <= '0;
        add_b_i <= '0;
        add_b_q <= '0;

        if (state == PRE_SUB) begin
            if (!center_changed) begin
                add_a_i <= $signed(active_i[finger*`W_PIL_MA +: `W_PIL_MA]);
                add_a_q <= $signed(active_q[finger*`W_PIL_MA +: `W_PIL_MA]);
            end else if (promote_next) begin
                add_a_i <= $signed(next_i[finger*`W_PIL_MA +: `W_PIL_MA]);
                add_a_q <= $signed(next_q[finger*`W_PIL_MA +: `W_PIL_MA]);
            end
            if (subtract_old) begin
                add_b_i <= -$signed({pilot_read[`W_PIL_SYM-1], pilot_read[`W_PIL_SYM-1:0]});
                add_b_q <= -$signed({pilot_read[2*`W_PIL_SYM-1], pilot_read[2*`W_PIL_SYM-1:`W_PIL_SYM]});
            end
        end else if (state == PRE_ADD) begin
            if (add_to_active) begin
                add_a_i <= staged_i;
                add_a_q <= staged_q;
            end else if (same_next) begin
                add_a_i <= $signed(next_i[finger*`W_PIL_MA +: `W_PIL_MA]);
                add_a_q <= $signed(next_q[finger*`W_PIL_MA +: `W_PIL_MA]);
            end
            add_b_i <= (`W_PIL_SYM+1)'($signed(current_i[finger*`W_PIL_SYM +: `W_PIL_SYM]));
            add_b_q <= (`W_PIL_SYM+1)'($signed(current_q[finger*`W_PIL_SYM +: `W_PIL_SYM]));
        end
    end

    fx_add_s #(`W_PIL_MA, `F_PIL_MA, `W_PIL_SYM+1, `F_PIL_SYM, `W_PIL_MA, `F_PIL_MA)
        u_sum_i (.a(add_a_i), .b(add_b_i), .y(sum_i)),
        u_sum_q (.a(add_a_q), .b(add_b_q), .y(sum_q));

    assign output_i = add_to_active ? sum_i : staged_i;
    assign output_q = add_to_active ? sum_q : staged_q;

    fx_shift_s #(`W_PIL_MA, `F_PIL_MA, -7, `W_PIL_HHAT, `F_PIL_HHAT)
        u_hhat_i (.a(output_i), .y(scaled_i)),
        u_hhat_q (.a(output_q), .y(scaled_q));

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            pilot_ptr <= '0;
            center_ptr <= 7'd64;
            traffic_ptr <= '0;
            filled <= '0;
            active_tags <= '0;
            next_tags <= '0;
            active_i <= '0;
            active_q <= '0;
            next_i <= '0;
            next_q <= '0;
            aligned_valid <= 1'b0;
        end else begin
            aligned_valid <= 1'b0;
            case (state)
                IDLE: if (sym_valid) begin
                    current_i <= pilot_i;
                    current_q <= pilot_q;
                    current_active <= sym_active;
                    current_segment <= sym_segment;
                    current_traffic_i <= traffic_i;
                    current_traffic_q <= traffic_q;
                    finger <= 1'b0;
                    state <= READ_CENTER;
                end
                READ_CENTER: state <= READ_OUTGOING;
                READ_OUTGOING: begin
                    if (USE_SHARED_RAKE_SRAM) begin
                        center_tag <= filled >= 7'd63 ? shared_center_tag : '0;
                        state <= READ_TRAFFIC;
                    end else begin
                        if (!USE_SRAM22)
                            center_tag <= filled >= 7'd63 ? pilot_read[2*`W_PIL_SYM +: TAG_W] : '0;
                        state <= (USE_SRAM22 || USE_TRAFFIC_SRAM) ? CAPTURE_OUTGOING : PRE_SUB;
                    end
                end
                READ_TRAFFIC: state <= CAPTURE_OUTGOING;
                CAPTURE_OUTGOING: begin
                    if (USE_SRAM22)
                        center_tag <= filled >= 7'd63 ? pilot_read[2*`W_PIL_SYM +: TAG_W] : '0;
                    state <= PRE_SUB;
                end
                PRE_SUB: state <= SUBTRACT;
                SUBTRACT: begin
                    staged_i <= sum_i;
                    staged_q <= sum_q;
                    state <= PRE_ADD;
                end
                PRE_ADD: state <= ADD_CURRENT;
                ADD_CURRENT: begin
                    active_tags[finger*TAG_W +: TAG_W] <= center_tag;
                    active_i[finger*`W_PIL_MA +: `W_PIL_MA] <= output_i;
                    active_q[finger*`W_PIL_MA +: `W_PIL_MA] <= output_q;
                    if (current_tag[TAG_W-1] && !add_to_active) begin
                        next_tags[finger*TAG_W +: TAG_W] <= current_tag;
                        next_i[finger*`W_PIL_MA +: `W_PIL_MA] <= sum_i;
                        next_q[finger*`W_PIL_MA +: `W_PIL_MA] <= sum_q;
                    end else if (center_changed) begin
                        next_tags[finger*TAG_W +: TAG_W] <= '0;
                    end

                    if (filled >= 7'd63) begin
                        hhat_i[finger*`W_PIL_HHAT +: `W_PIL_HHAT] <= center_tag[TAG_W-1] ? scaled_i : '0;
                        hhat_q[finger*`W_PIL_HHAT +: `W_PIL_HHAT] <= center_tag[TAG_W-1] ? scaled_q : '0;
                        aligned_active[finger] <= traffic_read[2*`W_RK_SYM];
                        aligned_i[finger*`W_RK_SYM +: `W_RK_SYM] <= traffic_read[`W_RK_SYM-1:0];
                        aligned_q[finger*`W_RK_SYM +: `W_RK_SYM] <= traffic_read[2*`W_RK_SYM-1:`W_RK_SYM];
                    end
                    finger <= 1'b1;
                    state <= READ_CENTER;
                    if (finger) begin
                        if (filled != 7'd127)
                            filled <= filled + 1'b1;
                        pilot_ptr <= pilot_ptr == 7'd126 ? '0 : pilot_ptr + 1'b1;
                        center_ptr <= center_ptr == 7'd126 ? '0 : center_ptr + 1'b1;
                        traffic_ptr <= traffic_ptr == 6'd62 ? '0 : traffic_ptr + 1'b1;
                        aligned_valid <= filled >= 7'd63;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

`ifdef LINK_SRAM22
module link_pilot_sram (
    input  logic        clk, enable, write_enable,
    input  logic [7:0]  addr,
    input  logic [31:0] write_data,
    output logic [31:0] read_data
);
    sram22_256x32m4w8 u_macro (
        .clk(clk), .rstb(1'b1), .ce(enable), .we(write_enable),
        .wmask(4'b1111), .addr(addr), .din(write_data), .dout(read_data)
    );
endmodule

`include "sram22_256x32m4w8.svh"

`ifndef LINK_SRAM22_EXTERNAL
`ifdef SYNTHESIS
(* blackbox *)
`endif
module sram22_128x16m4w8 (
    input  logic        clk, rstb, ce, we,
    input  logic [1:0]  wmask,
    input  logic [6:0]  addr,
    input  logic [15:0] din,
    output logic [15:0] dout
);
`ifndef SYNTHESIS
    // Port behavior from sram22_128x16m4w8/sram22_128x16m4w8.v at de0a9a7.
    logic [15:0] words [0:127];
    always_ff @(posedge clk) begin
        if (ce && rstb) begin
            if (we)
                for (int byte_idx = 0; byte_idx < 2; byte_idx++)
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
