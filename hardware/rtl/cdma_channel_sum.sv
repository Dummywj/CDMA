// Three-channel sum corresponding to fixed_stage('ChannelSum').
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
  logic signed [OUT_W-1:0] first_sum;
  logic sat_first;
  logic sat_second;

  cdma_sat_add #(.IN_W(IN_W), .OUT_W(OUT_W)) u_sum01 (
    .a(ch0), .b(ch1), .y(first_sum), .saturated(sat_first)
  );
  cdma_sat_add #(.IN_W(OUT_W), .OUT_W(OUT_W)) u_sum2 (
    .a(first_sum), .b(ch2), .y(sum), .saturated(sat_second)
  );

  always_comb saturated = sat_first | sat_second;
endmodule
