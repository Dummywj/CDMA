`include "link_width_pkg.svh"

module rx_mrc_deint (
    input  logic clk,
    input  logic rst,
    input  logic aligned_valid,
    input  logic [1:0] aligned_active,
    input  logic [2*`W_PIL_HHAT-1:0] hhat_i, hhat_q,
    input  logic [2*`W_RK_SYM-1:0] aligned_i, aligned_q,
    input  logic [2:0] cfg_rate_rep,
    output logic mrc_valid,
    output logic signed [`W_RK_SOFT-1:0] mrc_soft,
    output logic frame_start,
    input  logic frame_ready,
    output logic frame_any_active,
    output logic soft_valid,
    input  logic soft_ready,
    output logic signed [`W_RK_SOFT-1:0] soft_out
`ifdef LINK_SRAM22
    ,
    output logic        sram_ce,
    output logic        sram_we,
    output logic [3:0]  sram_wmask,
    output logic [7:0]  sram_addr,
    output logic [31:0] sram_din,
    input  logic        sram_grant,
    input  logic [31:0] sram_dout
`endif
);
    function automatic integer max2(input integer a, b);
        max2 = a > b ? a : b;
    endfunction

    localparam int PROD_W = `W_PIL_HHAT + `W_RK_SYM;
    localparam int PROD_F = `F_PIL_HHAT + `F_RK_SYM;
    localparam int ACC_F = max2(max2(`F_RK_MRC, `F_RK_WGT), max2(`F_RK_REP, `F_RK_SOFT));
    localparam int ACC_A_W = max2(`W_RK_MRC + ACC_F-`F_RK_MRC, `W_RK_REP + ACC_F-`F_RK_REP);
    localparam int ACC_B_W = max2(`W_RK_WGT + ACC_F-`F_RK_WGT, `W_RK_SOFT + ACC_F-`F_RK_SOFT);
    localparam int ACC_W = max2(ACC_A_W, ACC_B_W) + 1;
`ifdef LINK_SRAM22
    localparam bit USE_SHARED_RAKE_SRAM =
        (`W_PIL_SYM <= 6) && ((2 * `W_RK_SYM + 1) <= 16) && (`W_RK_SOFT <= 5);
    localparam bit USE_DEINT_SRAM = !USE_SHARED_RAKE_SRAM && (`W_RK_SOFT <= 8);
`else
    localparam bit USE_SHARED_RAKE_SRAM = 1'b0;
    localparam bit USE_DEINT_SRAM = 1'b0;
`endif
    localparam bit USE_ANY_SRAM = USE_SHARED_RAKE_SRAM || USE_DEINT_SRAM;
    typedef enum logic [3:0] {
        IDLE, REAL_PRODUCT, IMAG_PRODUCT, SAVE_REAL, SAVE_IMAG, WEIGHT, ACCUMULATE, STORE, STORE_READ, STORE_CAPTURE, STORE_WRITE,
        DRAIN_START, DRAIN, DRAIN_READ, DRAIN_CAPTURE
    } state_t;
    state_t state;

    logic [1:0] active;
    logic [2*`W_PIL_HHAT-1:0] saved_hi, saved_hq;
    logic [2*`W_RK_SYM-1:0] saved_zi, saved_zq;
    logic finger;
    logic [2:0] rate_rep;
    logic signed [`W_PIL_HHAT-1:0] mul_h;
    logic signed [`W_RK_SYM-1:0] mul_z;
    logic signed [PROD_W-1:0] product, real_product, imag_product;
    logic signed [PROD_W:0] product_sum;
    logic signed [`W_RK_WGT-1:0] weighted, weighted_q;

    logic signed [`W_RK_MRC-1:0] mrc_acc, mrc_next;
    logic signed [`W_RK_REP-1:0] rep_acc, rep_next;
    logic signed [ACC_W-1:0] acc_a, acc_b, acc_sum;
    logic signed [`W_RK_SOFT-1:0] symbol_soft, combined_soft;
    logic signed [`W_RK_SOFT-1:0] deint_read;
    logic [8:0] read_index, read_addr;
    logic read_enable, group_end;
    logic [2:0] perm_row;
    logic [5:0] perm_col;
    logic [8:0] write_addr;

    assign mul_h = state == REAL_PRODUCT ? $signed(saved_hi[finger*`W_PIL_HHAT +: `W_PIL_HHAT])
                                         : $signed(saved_hq[finger*`W_PIL_HHAT +: `W_PIL_HHAT]);
    assign mul_z = state == REAL_PRODUCT ? $signed(saved_zi[finger*`W_RK_SYM +: `W_RK_SYM])
                                         : $signed(saved_zq[finger*`W_RK_SYM +: `W_RK_SYM]);
    logic signed [`W_PIL_HHAT-1:0] h_q;
    logic signed [`W_RK_SYM-1:0] z_q;
    always_ff @(posedge clk) begin
        h_q <= mul_h;
        z_q <= mul_z;
        product <= h_q * z_q;
        weighted_q <= active[finger] ? weighted : '0;
    end
    assign product_sum = $signed(real_product) + $signed(imag_product);
    fx_quant_s #(PROD_W+1, PROD_F, `W_RK_WGT, `F_RK_WGT) u_weighted
        (.in_val(product_sum), .out_val(weighted));

    // Align the operands exactly before the shared accumulation and node-specific rounding.
    assign acc_a = state == DRAIN ? (ACC_W'(rep_acc) <<< (ACC_F-`F_RK_REP))
                                  : (ACC_W'(mrc_acc) <<< (ACC_F-`F_RK_MRC));
    assign acc_b = state == DRAIN ? (ACC_W'(deint_read) <<< (ACC_F-`F_RK_SOFT))
                                  : (ACC_W'(weighted_q) <<< (ACC_F-`F_RK_WGT));
    assign acc_sum = acc_a + acc_b;
    fx_quant_s #(ACC_W, ACC_F, `W_RK_MRC, `F_RK_MRC) u_mrc_acc
        (.in_val(acc_sum), .out_val(mrc_next));
    fx_quant_s #(ACC_W, ACC_F, `W_RK_REP, `F_RK_REP) u_rep_acc
        (.in_val(acc_sum), .out_val(rep_next));
    fx_quant_s #(`W_RK_MRC, `F_RK_MRC, `W_RK_SOFT, `F_RK_SOFT) u_mrc_soft
        (.in_val(mrc_acc), .out_val(symbol_soft));
`ifdef LOW_RATE_FIVE_EIGHTHS
    // The first shift removes only alignment zeros. Round once, after mixing.
    logic signed [7:0] sum_q9, held_q9, mix_q10;
    logic held_valid, bypass;
    assign sum_q9 = $signed(rep_next) >>> (`F_RK_REP - `F_RK_SOFT);
    assign mix_q10 = held_q9 + (held_q9 >>> 2);
    fx_quant_s #(8, `F_RK_SOFT+1, `W_RK_SOFT, `F_RK_SOFT) u_rep_soft
        (.in_val(mix_q10), .out_val(combined_soft));
`else
    fx_quant_s #(`W_RK_REP, `F_RK_REP, `W_RK_SOFT, `F_RK_SOFT) u_rep_soft
        (.in_val(rep_next), .out_val(combined_soft));

`endif
    // MATLAB bro(384,6,6), converted to zero-based addresses.
    assign write_addr = {perm_row, perm_col[0], perm_col[1], perm_col[2],
                         perm_col[3], perm_col[4], perm_col[5]};
    always @* begin
        case (rate_rep)
            3'd2: group_end = read_index[0];
            3'd4: group_end = &read_index[1:0];
            default: group_end = 1'b1;
        endcase
    end

    assign frame_start = state == DRAIN_START;
    // Hold a completed group until the decoder accepts it.
    logic advance;
`ifdef LOW_RATE_FIVE_EIGHTHS
    // One elastic register between the accumulator and the output quantizer.
    wire held_ready = !held_valid || !soft_valid || soft_ready;
    assign advance = !group_end || held_ready;
    always_ff @(posedge clk) begin
        if (rst) begin
            held_valid <= 1'b0;
            soft_valid <= 1'b0;
        end else begin
            if (held_ready) begin
                held_valid <= state == DRAIN && group_end;
                bypass <= rate_rep == 3'd1;
                held_q9 <= rate_rep == 3'd1 ? 8'(deint_read) : sum_q9;
            end
            if (!soft_valid || soft_ready) begin
                soft_valid <= held_valid;
                soft_out <= bypass ? held_q9[`W_RK_SOFT-1:0] : combined_soft;
            end
        end
    end
`else
    assign advance = !group_end || !soft_valid || soft_ready;
    always_ff @(posedge clk) begin
        if (rst)
            soft_valid <= 1'b0;
        else if (!soft_valid || soft_ready) begin
            soft_valid <= state == DRAIN && group_end;
            soft_out <= rate_rep == 3'd1 ? deint_read : combined_soft;
        end
    end
`endif
    assign read_enable = (frame_start && frame_ready)
                      || (state == DRAIN && advance && read_index != 9'd383);
    assign read_addr = frame_start ? 9'd0 : read_index + 1'b1;

    logic [5:0] store_word_addr;
    logic [2:0] store_slot;
    logic store_last;
    logic signed [`W_RK_SOFT-1:0] store_val;

    if (USE_SHARED_RAKE_SRAM) begin : gen_shared_deint_sram
`ifdef LINK_SRAM22
        // Words 192..255 of the shared 256x32 macro pack 6 soft symbols
        // (<= 5 bits each) per 32-bit word: word = idx[5:0], slot = idx[8:6].
        logic [31:0] rmw_word, rmw_next;
        logic [`W_RK_SOFT-1:0] drain_slot_val;

        always @* begin
            rmw_next = sram_dout;
            case (store_slot)
                3'd0: rmw_next[ 0 +: `W_RK_SOFT] = store_val;
                3'd1: rmw_next[ 5 +: `W_RK_SOFT] = store_val;
                3'd2: rmw_next[10 +: `W_RK_SOFT] = store_val;
                3'd3: rmw_next[15 +: `W_RK_SOFT] = store_val;
                3'd4: rmw_next[20 +: `W_RK_SOFT] = store_val;
                default: rmw_next[25 +: `W_RK_SOFT] = store_val;
            endcase
            case (read_index[8:6])
                3'd0: drain_slot_val = sram_dout[ 0 +: `W_RK_SOFT];
                3'd1: drain_slot_val = sram_dout[ 5 +: `W_RK_SOFT];
                3'd2: drain_slot_val = sram_dout[10 +: `W_RK_SOFT];
                3'd3: drain_slot_val = sram_dout[15 +: `W_RK_SOFT];
                3'd4: drain_slot_val = sram_dout[20 +: `W_RK_SOFT];
                default: drain_slot_val = sram_dout[25 +: `W_RK_SOFT];
            endcase
        end

        assign sram_ce = !rst && (state == STORE_READ || state == STORE_WRITE || state == DRAIN_READ);
        assign sram_we = state == STORE_WRITE;
        assign sram_wmask = 4'b1111;
        assign sram_addr = (state == DRAIN_READ) ? {2'b11, read_index[5:0]} : {2'b11, store_word_addr};
        assign sram_din = rmw_word;

        always_ff @(posedge clk) begin
            if (state == STORE_CAPTURE)
                rmw_word <= rmw_next;
            if (state == DRAIN_CAPTURE)
                deint_read <= $signed(drain_slot_val);
        end
`endif
    end else if (USE_DEINT_SRAM) begin : gen_deint_sram
`ifdef LINK_SRAM22
        assign sram_ce = 1'b0;
        assign sram_we = 1'b0;
        assign sram_wmask = 4'b0000;
        assign sram_addr = 8'd0;
        assign sram_din = 32'd0;
`endif
        logic write_pending;
        logic [8:0] macro_write_addr;
        logic [7:0] macro_write_data, macro_q;

        always_ff @(posedge clk) begin
            write_pending <= !rst && state == STORE;
            if (state == STORE) begin
                macro_write_addr <= write_addr;
                macro_write_data <= 8'(symbol_soft);
            end
            if (state == DRAIN_CAPTURE)
                deint_read <= `W_RK_SOFT'(macro_q);
        end

        sram22_512x8m8w1 u_deint_ram (
            .clk(clk), .rstb(1'b1), .ce(!rst && (write_pending || state == DRAIN_READ)),
            .we(write_pending), .wmask(8'hff), .addr(write_pending ? macro_write_addr : read_index),
            .din(macro_write_data), .dout(macro_q)
        );
    end else begin : gen_deint_array
`ifdef LINK_SRAM22
        assign sram_ce = 1'b0;
        assign sram_we = 1'b0;
        assign sram_wmask = 4'b0000;
        assign sram_addr = 8'd0;
        assign sram_din = 32'd0;
`endif
        logic signed [`W_RK_SOFT-1:0] deint_ram [0:383];
        always_ff @(posedge clk) begin
            if (state == STORE)
                deint_ram[write_addr] <= symbol_soft;
            if (read_enable)
                deint_read <= deint_ram[read_addr];
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            perm_row <= '0;
            perm_col <= '0;
            mrc_valid <= 1'b0;
            frame_any_active <= 1'b0;
        end else begin
            mrc_valid <= 1'b0;
            case (state)
                IDLE: if (aligned_valid) begin
                    saved_hi <= hhat_i;
                    saved_hq <= hhat_q;
                    saved_zi <= aligned_i;
                    saved_zq <= aligned_q;
                    active <= aligned_active;
                    finger <= 1'b0;
                    mrc_acc <= '0;
                    if (perm_row == 0 && perm_col == 0) begin
                        rate_rep <= cfg_rate_rep;
                        frame_any_active <= |aligned_active;
                    end else begin
                        frame_any_active <= frame_any_active || (|aligned_active);
                    end
                    state <= REAL_PRODUCT;
                end
                REAL_PRODUCT: state <= IMAG_PRODUCT;
                IMAG_PRODUCT: state <= SAVE_REAL;
                SAVE_REAL: begin
                    real_product <= product;
                    state <= SAVE_IMAG;
                end
                SAVE_IMAG: begin
                    imag_product <= product;
                    state <= WEIGHT;
                end
                WEIGHT: state <= ACCUMULATE;
                ACCUMULATE: begin
                    mrc_acc <= mrc_next;
                    finger <= 1'b1;
                    state <= finger ? STORE : REAL_PRODUCT;
                end
                STORE: begin
                    mrc_valid <= 1'b1;
                    mrc_soft <= symbol_soft;
                    store_word_addr <= write_addr[5:0];
                    store_slot <= write_addr[8:6];
                    store_val <= symbol_soft;
                    store_last <= (perm_row == 3'd5 && perm_col == 6'd63);
                    if (USE_SHARED_RAKE_SRAM)
                        state <= STORE_READ;
                    else
                        state <= (perm_row == 3'd5 && perm_col == 6'd63) ? DRAIN_START : IDLE;
                    if (perm_row == 3'd5) begin
                        perm_row <= '0;
                        perm_col <= perm_col + 1'b1;
                    end else begin
                        perm_row <= perm_row + 1'b1;
                    end
                end
                STORE_READ: begin
`ifdef LINK_SRAM22
                    if (sram_grant)
                        state <= STORE_CAPTURE;
`else
                    state <= STORE_CAPTURE;
`endif
                end
                STORE_CAPTURE: state <= STORE_WRITE;
                STORE_WRITE: begin
`ifdef LINK_SRAM22
                    if (sram_grant)
                        state <= store_last ? DRAIN_START : IDLE;
`else
                    state <= store_last ? DRAIN_START : IDLE;
`endif
                end
                DRAIN_START: if (frame_ready) begin
                    read_index <= '0;
                    rep_acc <= '0;
                    state <= USE_ANY_SRAM ? DRAIN_READ : DRAIN;
                end
                DRAIN_READ: begin
`ifdef LINK_SRAM22
                    if (!USE_SHARED_RAKE_SRAM || sram_grant)
                        state <= DRAIN_CAPTURE;
`else
                    state <= DRAIN_CAPTURE;
`endif
                end
                DRAIN_CAPTURE: state <= DRAIN;
                DRAIN: if (advance) begin
                    read_index <= read_index + 1'b1;
                    rep_acc <= group_end ? '0 : rep_next;
                    if (read_index == 9'd383)
                        state <= IDLE;
                    else if (USE_ANY_SRAM)
                        state <= DRAIN_READ;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

`ifdef LINK_SRAM22
`ifndef LINK_SRAM22_EXTERNAL
`ifdef SYNTHESIS
(* blackbox *)
`endif
module sram22_512x8m8w1 (
    input  logic       clk, rstb, ce, we,
    input  logic [7:0] wmask,
    input  logic [8:0] addr,
    input  logic [7:0] din,
    output logic [7:0] dout
);
`ifndef SYNTHESIS
    // Port behavior from sram22_512x8m8w1/sram22_512x8m8w1.v at de0a9a7.
    logic [7:0] words [0:511];
    always_ff @(posedge clk) begin
        if (ce && rstb) begin
            if (we)
                for (int bit_idx = 0; bit_idx < 8; bit_idx++)
                    if (wmask[bit_idx])
                        words[addr][bit_idx] <= din[bit_idx];
            if (!we)
                dout <= words[addr];
        end
    end
`endif
endmodule
`endif
`endif
