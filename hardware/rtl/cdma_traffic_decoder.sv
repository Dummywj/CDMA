// One traffic frame contains 384 interleaved soft values (192 trellis steps).
// Write the incoming symbol to the same restored address as MATLAB's
// restored(cfg.trafficPermutation,:) = data. Backpressure reaches the Rake.
`include "cdma_viterbi_widths.svh"
module cdma_traffic_decoder #(
  parameter integer SOFT_W = `CDMA_SOFT_W
) (
  input wire clk, rst,
  input wire soft_valid,
  output wire soft_ready,
  input wire signed [SOFT_W-1:0] soft_value,
  output wire output_valid,
  input wire output_ready,
  output wire decoded_bit,
  output wire frame_done
);
  reg signed [SOFT_W-1:0] first [0:191], second [0:191];
  reg [5:0] row_index;
  reg [2:0] column_index;
  reg [7:0] pair_index;
  reg sending;
  wire [5:0] reversed_row = {row_index[0], row_index[1], row_index[2],
                             row_index[3], row_index[4], row_index[5]};
  wire [7:0] pair_address = {column_index,reversed_row[5:1]};
  wire pair_ready;
  assign soft_ready = !sending;
  always @(posedge clk) begin
    if (rst) begin
      row_index <= 0;
      column_index <= 0;
      pair_index <= 0;
      sending <= 0;
    end else if (soft_valid && soft_ready) begin
      if (reversed_row[0]) second[pair_address] <= soft_value;
      else first[pair_address] <= soft_value;
      if (column_index == 5) begin
        column_index <= 0;
        row_index <= row_index + 1'b1;
        if (row_index == 63) sending <= 1;
      end else column_index <= column_index + 1'b1;
    end else if (sending && pair_ready) begin
      if (pair_index == 191) begin
        pair_index <= 0;
        sending <= 0;
      end else pair_index <= pair_index + 1'b1;
    end
  end

  cdma_viterbi_decoder decoder (
    .clk(clk), .rst(rst), .input_valid(sending), .input_ready(pair_ready),
    .frame_start(pair_index == 0), .soft_a(first[pair_index]), .soft_b(second[pair_index]),
    .output_valid(output_valid), .output_ready(output_ready), .decoded_bit(decoded_bit),
    .frame_done(frame_done)
  );
endmodule
