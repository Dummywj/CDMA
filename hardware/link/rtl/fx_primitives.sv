// Bit-exact signed fixed-point arithmetic primitives matching matlab/fixed/
// Rounding: round-half-to-+infinity (floor(x + 0.5))
// Overflow: symmetric/asymmetric two's complement saturation [-2^(W-1), 2^(W-1)-1]
`ifndef FX_PRIMITIVES_SV
`define FX_PRIMITIVES_SV

module fx_quant_s #(
    parameter int IN_W  = 38,
    parameter int IN_F  = 22,
    parameter int OUT_W = 38,
    parameter int OUT_F = 22
) (
    input  logic signed [IN_W-1:0]  in_val,
    output logic signed [OUT_W-1:0] out_val
);
    localparam int SH = IN_F - OUT_F;
    localparam int LSH = (SH < 0) ? (-SH) : 0;
    localparam int RSH = (SH > 0) ? SH : 0;

    // Work width guarantees zero intermediate overflow before saturation
    localparam int RAW_W = (IN_W + LSH > OUT_W + RSH ? IN_W + LSH : OUT_W + RSH) + 2;

    logic signed [RAW_W-1:0] ext_in;
    logic signed [RAW_W-1:0] rounded;
    logic signed [RAW_W-1:0] max_val;
    logic signed [RAW_W-1:0] min_val;

    assign ext_in  = {{(RAW_W - IN_W){in_val[IN_W-1]}}, in_val};
    assign max_val = ({{(RAW_W-1){1'b0}}, 1'b1} <<< (OUT_W - 1)) - {{(RAW_W-1){1'b0}}, 1'b1};
    assign min_val = -({{(RAW_W-1){1'b0}}, 1'b1} <<< (OUT_W - 1));

    generate
        if (SH > 0) begin : gen_rsh
            logic signed [RAW_W-1:0] half;
            assign half    = {{(RAW_W-1){1'b0}}, 1'b1} <<< (SH - 1);
            assign rounded = (ext_in + half) >>> SH;
        end else if (SH < 0) begin : gen_lsh
            assign rounded = ext_in <<< LSH;
        end else begin : gen_eq
            assign rounded = ext_in;
        end
    endgenerate

    always @* begin
        if (rounded > max_val)
            out_val = max_val[OUT_W-1:0];
        else if (rounded < min_val)
            out_val = min_val[OUT_W-1:0];
        else
            out_val = rounded[OUT_W-1:0];
    end
endmodule

module fx_add_s #(
    parameter int AW = 38,
    parameter int AF = 22,
    parameter int BW = 38,
    parameter int BF = 22,
    parameter int OW = 38,
    parameter int OF = 22
) (
    input  logic signed [AW-1:0] a,
    input  logic signed [BW-1:0] b,
    output logic signed [OW-1:0] y
);
    localparam int MAX_F  = (AF > BF) ? AF : BF;
    localparam int SH_A   = MAX_F - AF;
    localparam int SH_B   = MAX_F - BF;
    localparam int A_EXT  = AW + SH_A;
    localparam int B_EXT  = BW + SH_B;
    localparam int SUM_W  = (A_EXT > B_EXT ? A_EXT : B_EXT) + 1;

    logic signed [SUM_W-1:0] a_aligned;
    logic signed [SUM_W-1:0] b_aligned;
    logic signed [SUM_W-1:0] sum_exact;

    assign a_aligned = ({{(SUM_W - AW){a[AW-1]}}, a}) <<< SH_A;
    assign b_aligned = ({{(SUM_W - BW){b[BW-1]}}, b}) <<< SH_B;
    assign sum_exact = a_aligned + b_aligned;

    fx_quant_s #(
        .IN_W(SUM_W), .IN_F(MAX_F), .OUT_W(OW), .OUT_F(OF)
    ) u_q (
        .in_val(sum_exact),
        .out_val(y)
    );
endmodule

module fx_sub_s #(
    parameter int AW = 38,
    parameter int AF = 22,
    parameter int BW = 38,
    parameter int BF = 22,
    parameter int OW = 38,
    parameter int OF = 22
) (
    input  logic signed [AW-1:0] a,
    input  logic signed [BW-1:0] b,
    output logic signed [OW-1:0] y
);
    localparam int MAX_F  = (AF > BF) ? AF : BF;
    localparam int SH_A   = MAX_F - AF;
    localparam int SH_B   = MAX_F - BF;
    localparam int A_EXT  = AW + SH_A;
    localparam int B_EXT  = BW + SH_B;
    localparam int DIFF_W = (A_EXT > B_EXT ? A_EXT : B_EXT) + 1;

    logic signed [DIFF_W-1:0] a_aligned;
    logic signed [DIFF_W-1:0] b_aligned;
    logic signed [DIFF_W-1:0] diff_exact;

    assign a_aligned  = ({{(DIFF_W - AW){a[AW-1]}}, a}) <<< SH_A;
    assign b_aligned  = ({{(DIFF_W - BW){b[BW-1]}}, b}) <<< SH_B;
    assign diff_exact = a_aligned - b_aligned;

    fx_quant_s #(
        .IN_W(DIFF_W), .IN_F(MAX_F), .OUT_W(OW), .OUT_F(OF)
    ) u_q (
        .in_val(diff_exact),
        .out_val(y)
    );
endmodule

module fx_mul_s #(
    parameter int AW = 38,
    parameter int AF = 22,
    parameter int BW = 25,
    parameter int BF = 23,
    parameter int OW = 38,
    parameter int OF = 22
) (
    input  logic signed [AW-1:0] a,
    input  logic signed [BW-1:0] b,
    output logic signed [OW-1:0] y
);
    localparam int PROD_W = AW + BW;
    logic signed [PROD_W-1:0] prod_exact;
    assign prod_exact = $signed(a) * $signed(b);

    fx_quant_s #(
        .IN_W(PROD_W), .IN_F(AF + BF), .OUT_W(OW), .OUT_F(OF)
    ) u_q (
        .in_val(prod_exact),
        .out_val(y)
    );
endmodule

module fx_abs2_s #(
    parameter int IW = 38,
    parameter int IF = 22,
    parameter int OW = 50,
    parameter int OF = 22
) (
    input  logic signed [IW-1:0] re,
    input  logic signed [IW-1:0] im,
    output logic signed [OW-1:0] y
);
    localparam int SQ_W = 2 * IW + 1;
    logic signed [2*IW-1:0] re2;
    logic signed [2*IW-1:0] im2;
    logic signed [SQ_W-1:0] sum_sq;

    assign re2    = $signed(re) * $signed(re);
    assign im2    = $signed(im) * $signed(im);
    assign sum_sq = {re2[2*IW-1], re2} + {im2[2*IW-1], im2};

    fx_quant_s #(
        .IN_W(SQ_W), .IN_F(2 * IF), .OUT_W(OW), .OUT_F(OF)
    ) u_q (
        .in_val(sum_sq),
        .out_val(y)
    );
endmodule

module fx_shift_s #(
    parameter int IW      = 50,
    parameter int IF      = 22,
    parameter int SH_BITS = -6, // negative = right shift, positive = left shift
    parameter int OW      = 38,
    parameter int OF      = 22
) (
    input  logic signed [IW-1:0] a,
    output logic signed [OW-1:0] y
);
    fx_quant_s #(
        .IN_W(IW), .IN_F(IF - SH_BITS), .OUT_W(OW), .OUT_F(OF)
    ) u_q (
        .in_val(a),
        .out_val(y)
    );
endmodule

`endif // FX_PRIMITIVES_SV
