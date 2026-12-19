`include "link_width_pkg.svh"

// 48-tap complex matched filter, three consecutive taps per clock.
module rx_mf (
    input  logic                             clk,
    input  logic                             rst,
    input  logic                             sample_strobe,
    input  logic signed [`W_ADC_OUT-1:0]     adc_i,
    input  logic signed [`W_ADC_OUT-1:0]     adc_q,
    output logic                             sample_ready,
    output logic                             mf_valid,
    output logic signed [`W_MF_OUT-1:0]      mf_i,
    output logic signed [`W_MF_OUT-1:0]      mf_q
);
    localparam integer TAPS = 48;
    localparam integer LANES = 3;
    localparam integer GROUPS = TAPS / LANES;
    localparam logic [3:0] LAST_GROUP = 4'd15;
    localparam logic [TAPS*`W_MF_COEF-1:0] COEFFS = {
        `MF_COEF_47, `MF_COEF_46, `MF_COEF_45, `MF_COEF_44, `MF_COEF_43, `MF_COEF_42,
        `MF_COEF_41, `MF_COEF_40, `MF_COEF_39, `MF_COEF_38, `MF_COEF_37, `MF_COEF_36,
        `MF_COEF_35, `MF_COEF_34, `MF_COEF_33, `MF_COEF_32, `MF_COEF_31, `MF_COEF_30,
        `MF_COEF_29, `MF_COEF_28, `MF_COEF_27, `MF_COEF_26, `MF_COEF_25, `MF_COEF_24,
        `MF_COEF_23, `MF_COEF_22, `MF_COEF_21, `MF_COEF_20, `MF_COEF_19, `MF_COEF_18,
        `MF_COEF_17, `MF_COEF_16, `MF_COEF_15, `MF_COEF_14, `MF_COEF_13, `MF_COEF_12,
        `MF_COEF_11, `MF_COEF_10, `MF_COEF_09, `MF_COEF_08, `MF_COEF_07, `MF_COEF_06,
        `MF_COEF_05, `MF_COEF_04, `MF_COEF_03, `MF_COEF_02, `MF_COEF_01, `MF_COEF_00
    };

    logic busy;
    logic [3:0] tap_group;
    logic signed [`W_MF_IN-1:0] input_i, input_q, current_i, current_q;
    logic signed [`W_MF_IN-1:0] delay_i [0:TAPS-2];
    logic signed [`W_MF_IN-1:0] delay_q [0:TAPS-2];
    logic signed [`W_MF_ACC-1:0] acc_i, acc_q;
    logic signed [`W_MF_PROD-1:0] products_i [0:LANES-1], products_q [0:LANES-1];
    logic [6:0] last_pipe;
    logic [4:0] first_pipe;
    logic signed [`W_MF_OUT-1:0] result_i, result_q;

    fx_quant_s #(`W_ADC_OUT, `F_ADC_OUT, `W_MF_IN, `F_MF_IN) input_quant_i (
        .in_val(adc_i), .out_val(input_i)
    );
    fx_quant_s #(`W_ADC_OUT, `F_ADC_OUT, `W_MF_IN, `F_MF_IN) input_quant_q (
        .in_val(adc_q), .out_val(input_q)
    );
    assign sample_ready = !busy || (tap_group == LAST_GROUP);

    for (genvar lane = 0; lane < LANES; lane = lane + 1) begin : g_lane
        wire signed [`W_MF_IN-1:0] samples_i [0:GROUPS-1];
        wire signed [`W_MF_IN-1:0] samples_q [0:GROUPS-1];
        wire signed [`W_MF_COEF-1:0] coefficients [0:GROUPS-1];
        logic signed [`W_MF_PROD-1:0] product_i, product_q;
        for (genvar group_idx = 0; group_idx < GROUPS; group_idx = group_idx + 1) begin : g_tap
            localparam integer TAP = LANES * group_idx + lane;
            assign coefficients[group_idx] = COEFFS[TAP*`W_MF_COEF +: `W_MF_COEF];
            if (TAP == 0) begin : g_current
                assign samples_i[group_idx] = current_i;
                assign samples_q[group_idx] = current_q;
            end else begin : g_history
                assign samples_i[group_idx] = delay_i[TAP-1];
                assign samples_q[group_idx] = delay_q[TAP-1];
            end
        end
        logic signed [`W_MF_IN-1:0] x_i, x_q;
        logic signed [`W_MF_COEF-1:0] coef;
        localparam int PW = `W_MF_IN + `W_MF_COEF;
        logic signed [PW-1:0] raw_i, raw_q;
        always_ff @(posedge clk) begin
            x_i <= samples_i[tap_group];
            x_q <= samples_q[tap_group];
            coef <= coefficients[tap_group];
            raw_i <= x_i * coef;
            raw_q <= x_q * coef;
            products_i[lane] <= product_i;
            products_q[lane] <= product_q;
        end
        fx_quant_s #(PW, `F_MF_IN+`F_MF_COEF, `W_MF_PROD, `F_MF_PROD)
            quant_i (raw_i, product_i), quant_q (raw_q, product_q);
    end

    rx_mf_accum sum_i (clk, first_pipe[4], products_i[0], products_i[1], products_i[2], acc_i);
    rx_mf_accum sum_q (clk, first_pipe[4], products_q[0], products_q[1], products_q[2], acc_q);
    fx_quant_s #(`W_MF_ACC, `F_MF_ACC, `W_MF_OUT, `F_MF_OUT) out_quant_i (
        .in_val(acc_i), .out_val(result_i)
    );
    fx_quant_s #(`W_MF_ACC, `F_MF_ACC, `W_MF_OUT, `F_MF_OUT) out_quant_q (
        .in_val(acc_q), .out_val(result_q)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            busy      <= 1'b0;
            tap_group <= '0;
            first_pipe <= '0;
            last_pipe <= '0;
            mf_valid  <= 1'b0;
            mf_i      <= '0;
            mf_q      <= '0;
            for (integer tap = 0; tap < TAPS-1; tap = tap + 1) begin
                delay_i[tap] <= '0;
                delay_q[tap] <= '0;
            end
        end else begin
            first_pipe <= {first_pipe[3:0], busy && tap_group == 0};
            last_pipe <= {last_pipe[5:0], busy && tap_group == LAST_GROUP};
            mf_valid <= last_pipe[6];
            if (last_pipe[6]) begin
                mf_i <= result_i;
                mf_q <= result_q;
            end
            if (busy) begin
                if (tap_group == LAST_GROUP) begin
                    busy <= 1'b0;
                    delay_i[0] <= current_i;
                    delay_q[0] <= current_q;
                    for (integer tap = 1; tap < TAPS-1; tap = tap + 1) begin
                        delay_i[tap] <= delay_i[tap-1];
                        delay_q[tap] <= delay_q[tap-1];
                    end
                end else begin
                    tap_group <= tap_group + 1'b1;
                end
            end
            if (sample_strobe && sample_ready) begin
                current_i <= input_i;
                current_q <= input_q;
                tap_group <= '0;
                busy <= 1'b1;
            end
        end
    end
endmodule

// Compose three saturated additions as a translation and a clamp. After
// saturating the first tap, translate both rails through taps B and C.
// The accumulator is integral in its own LSBs, so rounding each increment
// before translation preserves round-half-to-positive-infinity exactly.
module rx_mf_accum (
    input logic clk, clear_next,
    input logic signed [`W_MF_PROD-1:0] a, b, c,
    output logic signed [`W_MF_ACC-1:0] acc
);
    localparam int W = `W_MF_ACC;
    localparam int P = `W_MF_PROD + ((`F_MF_ACC > `F_MF_PROD) ? `F_MF_ACC-`F_MF_PROD : 0);
    localparam int S = (P > W ? P : W) + 2;
    localparam logic signed [W-1:0] LO = {1'b1, {(W-1){1'b0}}};
    localparam logic signed [W-1:0] HI = {1'b0, {(W-1){1'b1}}};
    logic signed [P-1:0] da, db, dc, dc_q;
    logic signed [S-1:0] ab, delta, total, addend, base, lower, upper;
    logic signed [W-1:0] low_b, high_b, low_q, high_q, low_c, high_c, low, high, low_d, high_d;

    fx_quant_s #(`W_MF_PROD, `F_MF_PROD, P, `F_MF_ACC)
        qa (a, da), qb (b, db), qc (c, dc);
    fx_add_s #(W, 0, P, 0, W, 0)
        lb (LO, db, low_b), hb (HI, db, high_b),
        lc (low_q, dc_q, low_c), hc (high_q, dc_q, high_c);

    logic signed [W-1:0] feedback, result;
    assign base = S'(feedback);
    assign result = base > upper ? high_d : base < lower ? low_d : total[W-1:0];
    assign total = base + addend;
    always_ff @(posedge clk) begin
        ab <= S'(da) + S'(db);
        low_q <= low_b;
        high_q <= high_b;
        dc_q <= dc;
        delta <= ab + S'(dc_q);
        low <= low_c;
        high <= high_c;
        // Compare against translated rails in parallel with the feedback add.
        lower <= S'(low) - delta;
        upper <= S'(high) - delta;
        low_d <= low;
        high_d <= high;
        addend <= delta;
        feedback <= clear_next ? '0 : result;
        acc <= result;
    end
endmodule
