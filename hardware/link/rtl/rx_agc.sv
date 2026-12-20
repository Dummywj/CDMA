`include "link_width_pkg.svh"

`ifdef AGC_SEG_LOG2
// Sum samples at the power detector's binary point, then round the segment mean.
// Keep a separate activity bit because all rounded means can be zero.
module rx_agc_segment (
    input  logic clk,
    input  logic rst,
    input  logic accumulate,
    input  logic segment_end,
    input  logic block_end,
    input  logic signed [`W_AGC_SQ-1:0] sample_power,
    input  logic signed [`W_AGC_ACC-1:0] energy,
    output logic signed [`W_AGC_ACC-1:0] next_energy,
    output logic seen
);
    localparam integer SEG_LOG2 = `AGC_SEG_LOG2;
    logic signed [`W_AGC_ACC-1:0] partial, next_partial, increment;

    fx_add_s #(`W_AGC_ACC, `F_AGC_SQ, `W_AGC_SQ, `F_AGC_SQ, `W_AGC_ACC, `F_AGC_SQ)
    partial_accumulate (
        .a(partial), .b(sample_power), .y(next_partial)
    );
    fx_shift_s #(`W_AGC_ACC, `F_AGC_SQ, -SEG_LOG2, `W_AGC_ACC, `F_AGC_ACC)
    average_segment (
        .a(partial), .y(increment)
    );
    fx_add_s #(`W_AGC_ACC, `F_AGC_ACC, `W_AGC_ACC, `F_AGC_ACC, `W_AGC_ACC, `F_AGC_ACC)
    energy_accumulate (
        .a(energy), .b(increment), .y(next_energy)
    );

    always_ff @(posedge clk) begin
        if (rst || segment_end)
            partial <= '0;
        else if (accumulate)
            partial <= next_partial;

        if (rst || block_end)
            seen <= 1'b0;
        else if (accumulate && sample_power > 0)
            seen <= 1'b1;
    end
endmodule
`endif

// Digital AGC loop. The analog VGA applies gain_idx to the next ADC block.
module rx_agc (
    input  logic                             clk,
    input  logic                             rst,
    input  logic                             sample_strobe,
    input  logic signed [`W_ADC_OUT-1:0]     adc_i,
    input  logic signed [`W_ADC_OUT-1:0]     adc_q,
    input  logic                             freeze,
    output logic signed [6:0]               gain_idx,
    output logic                             gain_valid
);
    localparam integer BLOCK_SAMPLES = `AGC_BLOCK_SAMPLES;
    localparam integer COUNT_W = (BLOCK_SAMPLES > 1) ? $clog2(BLOCK_SAMPLES) : 1;
    localparam logic signed [6:0] MIN_IDX = `AGC_MIN_IDX;
    localparam logic signed [6:0] MAX_IDX = `AGC_MAX_IDX;
    localparam logic signed [`W_AGC_TH_LO-1:0] THRESH_LO = `AGC_THRESH_LO_Q;
    localparam logic signed [`W_AGC_TH_HI-1:0] THRESH_HI = `AGC_THRESH_HI_Q;

    localparam integer SQUARE_W = 2 * `W_AGC_DET;
    localparam integer TH_W = (`W_AGC_TH_LO > `W_AGC_TH_HI) ? `W_AGC_TH_LO : `W_AGC_TH_HI;
    localparam integer CMP_W = (`W_AGC_ACC > TH_W) ? `W_AGC_ACC : TH_W;

`ifdef AGC_SEG_LOG2
    localparam integer SEG_LOG2 = `AGC_SEG_LOG2;
    logic seen;
    typedef enum logic [2:0] {
        IDLE, SQUARE_I, SQUARE_Q, POWER, ACCUMULATE, SEGMENT, DECIDE
    } state_t;
`else
    typedef enum logic [2:0] {
        IDLE, SQUARE_I, SQUARE_Q, POWER, ACCUMULATE, DECIDE
    } state_t;
`endif
    state_t state;
    logic [COUNT_W-1:0] block_count;
    logic block_frozen;
    logic signed [`W_AGC_DET-1:0] adc_det_i, adc_det_q, det_i, det_q, operand;
    logic signed [SQUARE_W-1:0] square, i_squared, q_squared;
    logic signed [SQUARE_W:0] sum_squared;
    logic signed [`W_AGC_SQ-1:0] power, sample_power;
    logic signed [`W_AGC_ACC-1:0] energy, next_energy;

    fx_quant_s #(`W_ADC_OUT, `F_ADC_OUT, `W_AGC_DET, `F_AGC_DET) det_quant_i (
        .in_val(adc_i), .out_val(adc_det_i)
    );
    fx_quant_s #(`W_ADC_OUT, `F_ADC_OUT, `W_AGC_DET, `F_AGC_DET) det_quant_q (
        .in_val(adc_q), .out_val(adc_det_q)
    );

    // The multiplier is shared by I and Q. Register both squares before
    // quantizing their sum so the detector sees one rounding per sample.
    assign operand = (state == SQUARE_I) ? det_i : det_q;
    assign square = operand * operand;
    assign sum_squared = {i_squared[SQUARE_W-1], i_squared} + {q_squared[SQUARE_W-1], q_squared};
    fx_quant_s #(SQUARE_W+1, 2*`F_AGC_DET, `W_AGC_SQ, `F_AGC_SQ) power_quant (
        .in_val(sum_squared), .out_val(power)
    );
`ifdef AGC_SEG_LOG2
    rx_agc_segment u_segment (
        .clk(clk), .rst(rst), .accumulate(state == ACCUMULATE),
        .segment_end(state == SEGMENT), .block_end(state == DECIDE),
        .sample_power(sample_power), .energy(energy), .next_energy(next_energy), .seen(seen)
    );
`else
    fx_add_s #(`W_AGC_ACC, `F_AGC_ACC, `W_AGC_SQ, `F_AGC_SQ, `W_AGC_ACC, `F_AGC_ACC)
    energy_accumulate (.a(energy), .b(sample_power), .y(next_energy));
`endif

    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= IDLE;
            block_count  <= '0;
            block_frozen <= 1'b0;
            gain_idx     <= '0;
            gain_valid   <= 1'b0;
            energy       <= '0;
        end else begin
            gain_valid <= 1'b0;
            case (state)
                IDLE: if (sample_strobe) begin
                    det_i <= adc_det_i;
                    det_q <= adc_det_q;
                    if (block_count == '0)
                        block_frozen <= freeze;
                    state <= SQUARE_I;
                end
                SQUARE_I: begin
                    i_squared <= square;
                    state <= SQUARE_Q;
                end
                SQUARE_Q: begin
                    q_squared <= square;
                    state <= POWER;
                end
                POWER: begin
                    sample_power <= power;
                    state <= ACCUMULATE;
                end
`ifdef AGC_SEG_LOG2
                ACCUMULATE: begin
                    block_count <= block_count + 1'b1;
                    if (&block_count[SEG_LOG2-1:0])
                        state <= SEGMENT;
                    else
                        state <= IDLE;
                end
                SEGMENT: begin
                    energy <= next_energy;
                    if (block_count == 0)
                        state <= DECIDE;
                    else
                        state <= IDLE;
                end
`else
                ACCUMULATE: begin
                    energy <= next_energy;
                    if (block_count == COUNT_W'(BLOCK_SAMPLES-1)) begin
                        block_count <= '0;
                        state <= DECIDE;
                    end else begin
                        block_count <= block_count + 1'b1;
                        state <= IDLE;
                    end
                end
`endif
                DECIDE: begin
                    energy <= '0;
                    gain_valid <= 1'b1;
`ifdef AGC_SEG_LOG2
                    if (!block_frozen && seen) begin
`else
                    if (!block_frozen && energy > '0) begin
`endif
                        if (CMP_W'(energy) <= CMP_W'(THRESH_LO)) begin
                            if (gain_idx < MAX_IDX)
                                gain_idx <= gain_idx + 7'sd1;
                        end else if (CMP_W'(energy) >= CMP_W'(THRESH_HI)) begin
                            if (gain_idx > MIN_IDX)
                                gain_idx <= gain_idx - 7'sd1;
                        end
                    end
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
