// Sequential saturation matches tx.sum12 and tx.sum in fixed_stage.
module cdma_channel_sum #(
  parameter int IN_W = 5,
  parameter int OUT_W = 5
) (
  input  logic signed [IN_W-1:0]  ch0,
  input  logic signed [IN_W-1:0]  ch1,
  input  logic signed [IN_W-1:0]  ch2,
  output logic signed [OUT_W-1:0] sum,
  output logic                    saturated
);
  localparam int ADD_W = (IN_W > OUT_W) ? IN_W : OUT_W;
  logic signed [OUT_W-1:0] first_sum;
  logic sat_first, sat_second;

  cdma_sat_add #(.IN_W(IN_W), .OUT_W(OUT_W)) u_sum01 (
    .a(ch0), .b(ch1), .y(first_sum), .saturated(sat_first)
  );
  cdma_sat_add #(.IN_W(ADD_W), .OUT_W(OUT_W)) u_sum2 (
    .a(ADD_W'(first_sum)), .b(ADD_W'(ch2)), .y(sum), .saturated(sat_second)
  );

  assign saturated = sat_first | sat_second;
endmodule
