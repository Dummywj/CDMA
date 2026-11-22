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
    wire signed [`W_MF_ACC-1:0] running_i [0:LANES];
    wire signed [`W_MF_ACC-1:0] running_q [0:LANES];
    logic signed [`W_MF_OUT-1:0] result_i, result_q;

    fx_quant_s #(`W_ADC_OUT, `F_ADC_OUT, `W_MF_IN, `F_MF_IN) input_quant_i (
        .in_val(adc_i), .out_val(input_i)
    );
    fx_quant_s #(`W_ADC_OUT, `F_ADC_OUT, `W_MF_IN, `F_MF_IN) input_quant_q (
        .in_val(adc_q), .out_val(input_q)
    );
    assign sample_ready = !busy || (tap_group == LAST_GROUP);
    assign running_i[0] = acc_i;
    assign running_q[0] = acc_q;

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
        fx_mul_s #(`W_MF_IN, `F_MF_IN, `W_MF_COEF, `F_MF_COEF, `W_MF_PROD, `F_MF_PROD)
        mul_i (.a(samples_i[tap_group]), .b(coefficients[tap_group]), .y(product_i));
        fx_mul_s #(`W_MF_IN, `F_MF_IN, `W_MF_COEF, `F_MF_COEF, `W_MF_PROD, `F_MF_PROD)
        mul_q (.a(samples_q[tap_group]), .b(coefficients[tap_group]), .y(product_q));

        // Each addition requantizes in the same tap order as link_fx_fir.
        fx_add_s #(`W_MF_ACC, `F_MF_ACC, `W_MF_PROD, `F_MF_PROD, `W_MF_ACC, `F_MF_ACC)
        add_i (.a(running_i[lane]), .b(product_i), .y(running_i[lane+1]));
        fx_add_s #(`W_MF_ACC, `F_MF_ACC, `W_MF_PROD, `F_MF_PROD, `W_MF_ACC, `F_MF_ACC)
        add_q (.a(running_q[lane]), .b(product_q), .y(running_q[lane+1]));
    end
    fx_quant_s #(`W_MF_ACC, `F_MF_ACC, `W_MF_OUT, `F_MF_OUT) out_quant_i (
        .in_val(running_i[LANES]), .out_val(result_i)
    );
    fx_quant_s #(`W_MF_ACC, `F_MF_ACC, `W_MF_OUT, `F_MF_OUT) out_quant_q (
        .in_val(running_q[LANES]), .out_val(result_q)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            busy      <= 1'b0;
            tap_group <= '0;
            acc_i     <= '0;
            acc_q     <= '0;
            mf_valid  <= 1'b0;
            mf_i      <= '0;
            mf_q      <= '0;
            for (integer tap = 0; tap < TAPS-1; tap = tap + 1) begin
                delay_i[tap] <= '0;
                delay_q[tap] <= '0;
            end
        end else begin
            mf_valid <= 1'b0;
            if (busy) begin
                if (tap_group == LAST_GROUP) begin
                    mf_valid <= 1'b1;
                    mf_i <= result_i;
                    mf_q <= result_q;
                    acc_i <= '0;
                    acc_q <= '0;
                    busy <= 1'b0;
                    delay_i[0] <= current_i;
                    delay_q[0] <= current_q;
                    for (integer tap = 1; tap < TAPS-1; tap = tap + 1) begin
                        delay_i[tap] <= delay_i[tap-1];
                        delay_q[tap] <= delay_q[tap-1];
                    end
                end else begin
                    acc_i <= running_i[LANES];
                    acc_q <= running_q[LANES];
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
