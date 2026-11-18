// Small synthesizable fixed-point primitives. Rounding matches MATLAB
// floor(x + 0.5) for a positive scale, including negative operands.
module cdma_quantize #(
  parameter int IN_W = 32,
  parameter int OUT_W = 16,
  parameter int DROP = 0
) (
  input  logic signed [IN_W-1:0]  din,
  output logic signed [OUT_W-1:0] dout,
  output logic                    saturated
);
  logic signed [IN_W-1:0] floor_q;
  logic signed [IN_W-1:0] remainder_q;
  logic signed [IN_W-1:0] rounded_q;
  logic signed [IN_W-1:0] max_q;
  logic signed [IN_W-1:0] min_q;
  logic signed [IN_W-1:0] half_q;
  integer limit_bit;

  always_comb begin
    max_q = '0;
    min_q = '0;
    max_q[OUT_W-1:0] = {1'b0, {(OUT_W-1){1'b1}}};
    min_q[OUT_W-1] = 1'b1;
    for (limit_bit = OUT_W; limit_bit < IN_W; limit_bit = limit_bit + 1)
      min_q[limit_bit] = 1'b1;
    half_q = '0;

    if (DROP == 0) begin
      floor_q = din;
      remainder_q = '0;
      rounded_q = din;
    end else begin
      // Arithmetic right shift is floor division for a power of two.
      floor_q = din >>> DROP;
      remainder_q = din - (floor_q <<< DROP);
      half_q[DROP-1] = 1'b1;
      rounded_q = floor_q + ((remainder_q >= half_q) ?
                             {{(IN_W-1){1'b0}}, 1'b1} : '0);
    end

    saturated = 1'b0;
    if (rounded_q > max_q) begin
      dout = max_q[OUT_W-1:0];
      saturated = 1'b1;
    end else if (rounded_q < min_q) begin
      dout = min_q[OUT_W-1:0];
      saturated = 1'b1;
    end else begin
      dout = rounded_q[OUT_W-1:0];
    end
  end
endmodule

// Signed saturating addition. Both operands have the same binary point.
module cdma_sat_add #(
  parameter int IN_W = 16,
  parameter int OUT_W = IN_W
) (
  input  logic signed [IN_W-1:0]  a,
  input  logic signed [IN_W-1:0]  b,
  output logic signed [OUT_W-1:0] y,
  output logic                    saturated
);
  localparam int SUM_W = IN_W + 1;
  logic signed [SUM_W-1:0] sum;
  logic signed [SUM_W-1:0] max_q;
  logic signed [SUM_W-1:0] min_q;
  integer limit_bit;
  always_comb begin
    sum = {a[IN_W-1], a} + {b[IN_W-1], b};
    max_q = '0;
    min_q = '0;
    max_q[OUT_W-1:0] = {1'b0, {(OUT_W-1){1'b1}}};
    min_q[OUT_W-1] = 1'b1;
    for (limit_bit = OUT_W; limit_bit < SUM_W; limit_bit = limit_bit + 1)
      min_q[limit_bit] = 1'b1;
    saturated = 1'b0;
    if (sum > max_q) begin
      y = max_q[OUT_W-1:0];
      saturated = 1'b1;
    end else if (sum < min_q) begin
      y = min_q[OUT_W-1:0];
      saturated = 1'b1;
    end else begin
      y = sum[OUT_W-1:0];
    end
  end
endmodule
