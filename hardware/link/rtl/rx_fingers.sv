`include "link_width_pkg.svh"

module rx_fingers (
    input  logic clk,
    input  logic rst,
    input  logic chip_strobe,
    input  logic signed [`W_MF_OUT-1:0] mf_i, mf_q,
    output logic mf_finger,
    input  logic pn_i_neg, pn_q_neg,
    input  logic [1:0] finger_active,
    input  logic [31:0] finger_segment,
    input  logic [127:0] cfg_pilot_walsh, cfg_traffic_walsh,
    input  logic [2:0] cfg_rate_rep,
    output logic sym_valid,
    output logic [1:0] sym_active,
    output logic [31:0] sym_segment,
    output logic [2*`W_PIL_SYM-1:0] pilot_i, pilot_q,
    output logic [2*`W_RK_SYM-1:0] traffic_i, traffic_q
);
    localparam int MUL_A = `W_PIL_SH > `W_RK_SH ? `W_PIL_SH : `W_RK_SH;
    localparam int MUL_B = `W_PIL_COEF > `W_RK_COEF ? `W_PIL_COEF : `W_RK_COEF;
    localparam int PROD_W = MUL_A + MUL_B;
    typedef enum logic [3:0] {IDLE, ADDRESS, SAMPLE, DESPREAD, WALSH, ACCUMULATE,
                              SHIFT, MULTIPLY, SCALE} state_t;
    state_t state;

    logic [5:0] chip_index;
    logic finger;
    logic [2:0] scale_index;
    logic [1:0] active;
    logic [31:0] segment;
    logic [2:0] rate_rep;
    logic [127:0] pilot_walsh, traffic_walsh;
    logic sign_i, sign_q;

    logic signed [`W_FNG_IN-1:0] in_i, in_q, sample_i, sample_q;
    logic signed [`W_FNG_IN:0] ext_i, ext_q;
    logic signed [`W_FNG_IN:0] ii, qq, qi, iq;
    logic signed [`W_FNG_IN+1:0] pn_i, pn_q;
    logic signed [`W_FNG_DES-1:0] des_i, des_q, corr_i, corr_q;
    logic signed [`W_FNG_DES:0] pilot_chip_i, pilot_chip_q, traffic_chip_i, traffic_chip_q;
    logic pilot_neg, traffic_neg;

    logic [2*`W_PIL_ACC-1:0] pil_acc_i, pil_acc_q;
    logic [2*`W_RK_ACC-1:0] rk_acc_i, rk_acc_q;
    logic signed [`W_PIL_ACC-1:0] pil_in_i, pil_in_q, pil_sum_i, pil_sum_q, pil_scale_in;
    logic signed [`W_RK_ACC-1:0] rk_in_i, rk_in_q, rk_sum_i, rk_sum_q, rk_scale_in;
    logic signed [`W_PIL_SH-1:0] pil_shift;
    logic signed [`W_RK_SH-1:0] rk_shift;
    logic signed [`W_RK_COEF-1:0] rk_coef;
    logic signed [MUL_A-1:0] mul_signal;
    logic signed [MUL_B-1:0] mul_coef;
    logic signed [PROD_W-1:0] product;
    logic signed [MUL_A-1:0] signal_q;
    logic signed [MUL_B-1:0] coef_q;
    logic signed [`W_PIL_SYM-1:0] pil_scaled;
    logic signed [`W_RK_SYM-1:0] rk_scaled;

    assign mf_finger = finger;

    fx_quant_s #(`W_MF_OUT, `F_MF_OUT, `W_FNG_IN, `F_FNG_IN) u_input_i
        (.in_val(mf_i), .out_val(in_i));
    fx_quant_s #(`W_MF_OUT, `F_MF_OUT, `W_FNG_IN, `F_FNG_IN) u_input_q
        (.in_val(mf_q), .out_val(in_q));

    // Widen before negating so that the most negative signed code can flip exactly.
    assign ext_i = {sample_i[`W_FNG_IN-1], sample_i};
    assign ext_q = {sample_q[`W_FNG_IN-1], sample_q};
    assign ii = sign_i ? -ext_i : ext_i;
    assign qq = sign_q ? -ext_q : ext_q;
    assign qi = sign_i ? -ext_q : ext_q;
    assign iq = sign_q ? -ext_i : ext_i;
    assign pn_i = ii + qq;
    assign pn_q = qi - iq;
    fx_quant_s #(`W_FNG_IN+2, `F_FNG_IN, `W_FNG_DES, `F_FNG_DES) u_despread_i
        (.in_val(pn_i), .out_val(des_i));
    fx_quant_s #(`W_FNG_IN+2, `F_FNG_IN, `W_FNG_DES, `F_FNG_DES) u_despread_q
        (.in_val(pn_q), .out_val(des_q));

    always_ff @(posedge clk) begin
        sample_i <= in_i;
        sample_q <= in_q;
        corr_i <= des_i;
        corr_q <= des_q;
        pilot_neg <= pilot_walsh[{finger, chip_index}];
        traffic_neg <= traffic_walsh[{finger, chip_index}];
        pilot_chip_i <= pilot_neg ? -$signed({corr_i[`W_FNG_DES-1], corr_i}) : $signed({corr_i[`W_FNG_DES-1], corr_i});
        pilot_chip_q <= pilot_neg ? -$signed({corr_q[`W_FNG_DES-1], corr_q}) : $signed({corr_q[`W_FNG_DES-1], corr_q});
        traffic_chip_i <= traffic_neg ? -$signed({corr_i[`W_FNG_DES-1], corr_i}) : $signed({corr_i[`W_FNG_DES-1], corr_i});
        traffic_chip_q <= traffic_neg ? -$signed({corr_q[`W_FNG_DES-1], corr_q}) : $signed({corr_q[`W_FNG_DES-1], corr_q});
    end

    always_ff @(posedge clk) begin
        pil_in_i <= chip_index == 0 ? '0 : pil_acc_i[finger*`W_PIL_ACC +: `W_PIL_ACC];
        pil_in_q <= chip_index == 0 ? '0 : pil_acc_q[finger*`W_PIL_ACC +: `W_PIL_ACC];
        rk_in_i <= chip_index == 0 ? '0 : rk_acc_i[finger*`W_RK_ACC +: `W_RK_ACC];
        rk_in_q <= chip_index == 0 ? '0 : rk_acc_q[finger*`W_RK_ACC +: `W_RK_ACC];

    end

`ifdef FINGER_ROUND_EVEN
    rx_chip_add_even #(`W_PIL_ACC, `F_PIL_ACC)
`else
    fx_add_s #(`W_PIL_ACC, `F_PIL_ACC, `W_FNG_DES+1, `F_FNG_DES, `W_PIL_ACC, `F_PIL_ACC)
`endif
        u_pil_acc_i (.a(pil_in_i), .b(pilot_chip_i), .y(pil_sum_i)),
        u_pil_acc_q (.a(pil_in_q), .b(pilot_chip_q), .y(pil_sum_q));
`ifdef FINGER_ROUND_EVEN
    rx_chip_add_even #(`W_RK_ACC, `F_RK_ACC)
`else
    fx_add_s #(`W_RK_ACC, `F_RK_ACC, `W_FNG_DES+1, `F_FNG_DES, `W_RK_ACC, `F_RK_ACC)
`endif
        u_rk_acc_i (.a(rk_in_i), .b(traffic_chip_i), .y(rk_sum_i)),
        u_rk_acc_q (.a(rk_in_q), .b(traffic_chip_q), .y(rk_sum_q));

    assign pil_scale_in = scale_index[0] ? $signed(pil_acc_q[scale_index[2]*`W_PIL_ACC +: `W_PIL_ACC])
                                         : $signed(pil_acc_i[scale_index[2]*`W_PIL_ACC +: `W_PIL_ACC]);
    assign rk_scale_in = scale_index[0] ? $signed(rk_acc_q[scale_index[2]*`W_RK_ACC +: `W_RK_ACC])
                                        : $signed(rk_acc_i[scale_index[2]*`W_RK_ACC +: `W_RK_ACC]);
    fx_shift_s #(`W_PIL_ACC, `F_PIL_ACC, -6, `W_PIL_SH, `F_PIL_SH) u_pil_shift
        (.a(pil_scale_in), .y(pil_shift));
    fx_shift_s #(`W_RK_ACC, `F_RK_ACC, -6, `W_RK_SH, `F_RK_SH) u_rk_shift
        (.a(rk_scale_in), .y(rk_shift));

    always @* begin
        case (rate_rep)
            3'd2: rk_coef = `RAKE_SCALE_R2_Q;
            3'd4: rk_coef = `RAKE_SCALE_R4_Q;
            default: rk_coef = `RAKE_SCALE_R1_Q;
        endcase
    end

    assign mul_signal = scale_index[1] ? MUL_A'(rk_shift) : MUL_A'(pil_shift);
    assign mul_coef = scale_index[1] ? MUL_B'(rk_coef) : MUL_B'(`PILOT_SCALE_Q);
    always_ff @(posedge clk) begin
        signal_q <= mul_signal;
        coef_q <= mul_coef;
        product <= signal_q * coef_q;
    end
    fx_quant_s #(PROD_W, `F_PIL_SH+`F_PIL_COEF, `W_PIL_SYM, `F_PIL_SYM) u_pil_scale
        (.in_val(product), .out_val(pil_scaled));
    fx_quant_s #(PROD_W, `F_RK_SH+`F_RK_COEF, `W_RK_SYM, `F_RK_SYM) u_rk_scale
        (.in_val(product), .out_val(rk_scaled));

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            chip_index <= '0;
            finger <= 1'b0;
            sym_valid <= 1'b0;
        end else begin
            sym_valid <= 1'b0;
            case (state)
                IDLE: if (chip_strobe) begin
                    sign_i <= pn_i_neg;
                    sign_q <= pn_q_neg;
                    if (chip_index == 0) begin
                        active <= finger_active;
                        segment <= finger_segment;
                        rate_rep <= cfg_rate_rep;
                        pilot_walsh <= cfg_pilot_walsh;
                        traffic_walsh <= cfg_traffic_walsh;
                    end
                    finger <= 1'b0;
                    state <= ADDRESS;
                end
                ADDRESS: state <= SAMPLE;
                SAMPLE: state <= DESPREAD;
                DESPREAD: state <= WALSH;
                WALSH: state <= ACCUMULATE;
                ACCUMULATE: begin
                    pil_acc_i[finger*`W_PIL_ACC +: `W_PIL_ACC] <= active[finger] ? pil_sum_i : '0;
                    pil_acc_q[finger*`W_PIL_ACC +: `W_PIL_ACC] <= active[finger] ? pil_sum_q : '0;
                    rk_acc_i[finger*`W_RK_ACC +: `W_RK_ACC] <= active[finger] ? rk_sum_i : '0;
                    rk_acc_q[finger*`W_RK_ACC +: `W_RK_ACC] <= active[finger] ? rk_sum_q : '0;
                    finger <= 1'b1;
                    state <= ADDRESS;
                    if (finger) begin
                        chip_index <= chip_index + 1'b1;
                        state <= IDLE;
                        if (chip_index == 6'd63) begin
                            scale_index <= '0;
                            state <= SHIFT;
                        end
                    end
                end
                SHIFT: state <= MULTIPLY;
                MULTIPLY: state <= SCALE;
                SCALE: begin
                    state <= SHIFT;
                    case (scale_index[1:0])
                        2'd0: pilot_i[scale_index[2]*`W_PIL_SYM +: `W_PIL_SYM] <= pil_scaled;
                        2'd1: pilot_q[scale_index[2]*`W_PIL_SYM +: `W_PIL_SYM] <= pil_scaled;
                        2'd2: traffic_i[scale_index[2]*`W_RK_SYM +: `W_RK_SYM] <= rk_scaled;
                        2'd3: traffic_q[scale_index[2]*`W_RK_SYM +: `W_RK_SYM] <= rk_scaled;
                    endcase
                    scale_index <= scale_index + 1'b1;
                    if (scale_index == 3'd7) begin
                        sym_active <= active;
                        sym_segment <= segment;
                        sym_valid <= 1'b1;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

`ifdef FINGER_ROUND_EVEN
// Keep the full aligned sum. Only even ties differ from half-up rounding.
module rx_chip_add_even #(parameter int W = 8, F = 2) (
    input  logic signed [W-1:0] a,
    input  logic signed [`W_FNG_DES:0] b,
    output logic signed [W-1:0] y
);
    localparam int SF = F > `F_FNG_DES ? F : `F_FNG_DES;
    localparam int AW = W + SF - F;
    localparam int BW = `W_FNG_DES + 1 + SF - `F_FNG_DES;
    localparam int SW = (AW > BW ? AW : BW) + 1;
    localparam int SH = SF - F;
    logic signed [SW-1:0] sum, corrected;
    fx_add_s #(W, F, `W_FNG_DES+1, `F_FNG_DES, SW, SF) exact_sum (.a(a), .b(b), .y(sum));
    if (SH > 0) begin : gen_tie
        localparam logic [SW-1:0] HALF = SW'(1) << (SH-1);
        assign corrected = sum[SH:0] == HALF[SH:0] ? sum & ~HALF : sum;
    end else begin : gen_exact
        assign corrected = sum;
    end
    fx_quant_s #(SW, SF, W, F) quant (.in_val(corrected), .out_val(y));
endmodule
`endif
