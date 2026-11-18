// Calibration operators use variable operands and live outputs.
module cost_add(input [11:0] a,b, output [12:0] y);
  assign y = a + b;
endmodule
module cost_mul(input signed [8:0] a, input signed [10:0] b, output signed [19:0] y);
  assign y = a * b;
endmodule
module cost_reg(input clk, input [15:0] d, output reg [15:0] q);
  always @(posedge clk) q <= d;
endmodule
