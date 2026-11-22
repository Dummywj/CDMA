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
);
    localparam int PIL_W = 2*`W_PIL_SYM + 17;
    localparam int TRAFFIC_W = 2*`W_RK_SYM + 1;
    typedef enum logic [2:0] {IDLE, READ_CENTER, READ_OUTGOING, SUBTRACT, ADD_CURRENT} state_t;
    state_t state;

    logic finger;
    logic [6:0] pilot_ptr, center_ptr, filled;
    logic [5:0] traffic_ptr;
    logic [1:0] current_active;
    logic [31:0] current_segment;
    logic [2*`W_PIL_SYM-1:0] current_i, current_q;
    logic [2*`W_RK_SYM-1:0] current_traffic_i, current_traffic_q;

    logic [PIL_W-1:0] pilot_ram [0:253];
    logic [TRAFFIC_W-1:0] traffic_ram [0:125];
    logic [7:0] pilot_read_addr;
    logic [PIL_W-1:0] pilot_read;
    logic [TRAFFIC_W-1:0] traffic_read;
    logic [16:0] center_tag, outgoing_tag, current_tag;

    logic [33:0] active_tags, next_tags;
    logic [2*`W_PIL_MA-1:0] active_i, active_q, next_i, next_q;
    logic [16:0] active_tag, next_tag;
    logic center_changed, promote_next, subtract_old, add_to_active, same_next;
    logic signed [`W_PIL_MA-1:0] staged_i, staged_q;
    logic signed [`W_PIL_MA-1:0] add_a_i, add_a_q, sum_i, sum_q, output_i, output_q;
    logic signed [`W_PIL_SYM:0] add_b_i, add_b_q;
    logic signed [`W_PIL_HHAT-1:0] scaled_i, scaled_q;

    // Tags encode MATLAB's inactive sentinel separately from all 16-bit segment IDs.
    assign current_tag = {current_active[finger], current_segment[finger*16 +: 16]};
    assign outgoing_tag = pilot_read[2*`W_PIL_SYM +: 17];
    assign active_tag = active_tags[finger*17 +: 17];
    assign next_tag = next_tags[finger*17 +: 17];
    assign center_changed = center_tag != active_tag;
    assign promote_next = center_tag[16] && center_tag == next_tag;
    assign subtract_old = filled == 7'd127 && center_tag[16] && outgoing_tag == center_tag;
    assign add_to_active = current_tag[16] && current_tag == center_tag;
    assign same_next = !center_changed && current_tag == next_tag;

    assign pilot_read_addr = {state == READ_CENTER ? center_ptr : pilot_ptr, finger};

    always_ff @(posedge clk) begin
        if (state == READ_CENTER || state == READ_OUTGOING)
            pilot_read <= pilot_ram[pilot_read_addr];
        if (state == READ_OUTGOING)
            traffic_read <= traffic_ram[{traffic_ptr, finger}];
        if (state == SUBTRACT) begin
            pilot_ram[{pilot_ptr, finger}] <= {
                current_active[finger] ? current_tag : 17'b0,
                current_q[finger*`W_PIL_SYM +: `W_PIL_SYM],
                current_i[finger*`W_PIL_SYM +: `W_PIL_SYM]
            };
            traffic_ram[{traffic_ptr, finger}] <= {
                current_active[finger],
                current_traffic_q[finger*`W_RK_SYM +: `W_RK_SYM],
                current_traffic_i[finger*`W_RK_SYM +: `W_RK_SYM]
            };
        end
    end

    // The same two adders handle the outgoing subtraction and incoming addition.
    always @* begin
        add_a_i = '0;
        add_a_q = '0;
        add_b_i = '0;
        add_b_q = '0;

        if (state == SUBTRACT) begin
            if (!center_changed) begin
                add_a_i = $signed(active_i[finger*`W_PIL_MA +: `W_PIL_MA]);
                add_a_q = $signed(active_q[finger*`W_PIL_MA +: `W_PIL_MA]);
            end else if (promote_next) begin
                add_a_i = $signed(next_i[finger*`W_PIL_MA +: `W_PIL_MA]);
                add_a_q = $signed(next_q[finger*`W_PIL_MA +: `W_PIL_MA]);
            end
            if (subtract_old) begin
                add_b_i = -$signed({pilot_read[`W_PIL_SYM-1], pilot_read[`W_PIL_SYM-1:0]});
                add_b_q = -$signed({pilot_read[2*`W_PIL_SYM-1], pilot_read[2*`W_PIL_SYM-1:`W_PIL_SYM]});
            end
        end else if (state == ADD_CURRENT) begin
            if (add_to_active) begin
                add_a_i = staged_i;
                add_a_q = staged_q;
            end else if (same_next) begin
                add_a_i = $signed(next_i[finger*`W_PIL_MA +: `W_PIL_MA]);
                add_a_q = $signed(next_q[finger*`W_PIL_MA +: `W_PIL_MA]);
            end
            add_b_i = (`W_PIL_SYM+1)'($signed(current_i[finger*`W_PIL_SYM +: `W_PIL_SYM]));
            add_b_q = (`W_PIL_SYM+1)'($signed(current_q[finger*`W_PIL_SYM +: `W_PIL_SYM]));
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
                    center_tag <= filled >= 7'd63 ? pilot_read[2*`W_PIL_SYM +: 17] : '0;
                    state <= SUBTRACT;
                end
                SUBTRACT: begin
                    staged_i <= sum_i;
                    staged_q <= sum_q;
                    state <= ADD_CURRENT;
                end
                ADD_CURRENT: begin
                    active_tags[finger*17 +: 17] <= center_tag;
                    active_i[finger*`W_PIL_MA +: `W_PIL_MA] <= output_i;
                    active_q[finger*`W_PIL_MA +: `W_PIL_MA] <= output_q;
                    if (current_tag[16] && !add_to_active) begin
                        next_tags[finger*17 +: 17] <= current_tag;
                        next_i[finger*`W_PIL_MA +: `W_PIL_MA] <= sum_i;
                        next_q[finger*`W_PIL_MA +: `W_PIL_MA] <= sum_q;
                    end else if (center_changed) begin
                        next_tags[finger*17 +: 17] <= '0;
                    end

                    if (filled >= 7'd63) begin
                        hhat_i[finger*`W_PIL_HHAT +: `W_PIL_HHAT] <= center_tag[16] ? scaled_i : '0;
                        hhat_q[finger*`W_PIL_HHAT +: `W_PIL_HHAT] <= center_tag[16] ? scaled_q : '0;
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
