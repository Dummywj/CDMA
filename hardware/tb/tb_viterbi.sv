`timescale 1ns/1ps
module viterbi_frame_check #(
  parameter int SOFT_F = 8,
  parameter int Q = 8,
  parameter int SCALE_EXP = 5,
  parameter int METRIC_W = 13,
  parameter int DEPTH = 40,
  parameter int FRAME_BITS = 192,
  parameter int FRAMES = 24,
  parameter bit EXPECT_METRIC_CLIPPING = 0,
  parameter FIXTURE = "selected"
) (
  input logic clk,
  input logic rst,
  output logic done = 1'b0
);
  localparam int VECTORS = FRAME_BITS * FRAMES;
  logic [51:0] vectors [0:VECTORS-1];
  logic frame_start = 1'b0;
  logic input_valid = 1'b0, input_ready;
  logic signed [13:0] soft_a = '0, soft_b = '0;
  logic reliability_clipped, metric_clipped;
  logic output_ready = 1'b0, output_valid, decoded_bit, frame_done;
  logic was_stalled = 1'b0;
  logic stalled_bit, stalled_last;
  int accepted = 0;
  int clip_pairs = 0;
  int clip_steps = 0;
  int stalls = 0;
  int last_stalls = 0;

  cdma_viterbi_decoder #(
    .SOFT_W(14), .SOFT_F(SOFT_F), .Q(Q), .SCALE_EXP(SCALE_EXP), .METRIC_W(METRIC_W),
    .FRAME_BITS(FRAME_BITS), .TRACEBACK_DEPTH(DEPTH)
  ) dut (.*);

  always @(posedge clk) begin
    if (!rst) begin
      if (output_valid && accepted != FRAME_BITS)
        $fatal(1, "%s produced output after only %0d input pairs", FIXTURE, accepted);
      if (!output_valid && frame_done)
        $fatal(1, "%s frame_done without output_valid", FIXTURE);
      if (was_stalled && (!output_valid || {decoded_bit, frame_done} !== {stalled_bit, stalled_last}))
        $fatal(1, "%s output changed under backpressure", FIXTURE);
      was_stalled <= output_valid && !output_ready;
      stalled_bit <= decoded_bit;
      stalled_last <= frame_done;
      if (output_valid && !output_ready)
        stalls <= stalls + 1;
      if (frame_done && !output_ready)
        last_stalls <= last_stalls + 1;
      if (metric_clipped)
        clip_steps <= clip_steps + 1;
    end
  end

  task automatic send_pair(input int index, input bit first);
    logic [51:0] entry;
    int cycles;
    entry = vectors[index];
    @(negedge clk);
    frame_start = first;
    input_valid = 1'b1;
    soft_a = entry[49:36];
    soft_b = entry[33:20];
    cycles = 0;
    do begin
      @(posedge clk);
      cycles++;
      if (cycles > 2*FRAME_BITS + 50)
        $fatal(1, "%s timed out waiting for input ready", FIXTURE);
    end while (!input_ready);
    if (dut.confidence_a !== entry[19:12] || dut.confidence_b !== entry[11:4] ||
        {dut.clip_a, dut.clip_b} !== entry[2:1] || reliability_clipped !== (|entry[2:1]))
      $fatal(1, "%s input pair %0d quantized to (%0d,%0d) with clips (%b,%b), expected (%0d,%0d) with clips %b",
             FIXTURE, index, dut.confidence_a, dut.confidence_b, dut.clip_a, dut.clip_b,
             entry[19:12], entry[11:4], entry[2:1]);
    if (reliability_clipped)
      clip_pairs++;
    @(negedge clk);
    accepted = first ? 1 : accepted + 1;
    input_valid = 1'b0;
    frame_start = 1'b0;
  endtask

  task automatic receive_frame(input int frame);
    int bits;
    int cycles;
    bit held_last;
    bits = 0;
    cycles = 0;
    held_last = 0;
    while (bits < FRAME_BITS) begin
      @(negedge clk);
      if (bits == FRAME_BITS-1) begin
        output_ready = held_last;
        held_last = output_valid;
      end else begin
        output_ready = cycles % 7 < 4;
      end
      @(posedge clk);
      cycles++;
      if (cycles > 5*FRAME_BITS + 150)
        $fatal(1, "%s timed out waiting for frame %0d bit %0d", FIXTURE, frame, bits);
      if (output_valid && output_ready) begin
        if (decoded_bit !== vectors[frame*FRAME_BITS+bits][0] || frame_done !== (bits == FRAME_BITS-1))
          $fatal(1, "%s frame %0d bit %0d = %b, expected %b, frame_done=%b",
                 FIXTURE, frame, bits, decoded_bit, vectors[frame*FRAME_BITS+bits][0], frame_done);
        bits++;
      end
    end
    @(negedge clk);
    output_ready = 1'b0;
    if (output_valid || !input_ready)
      $fatal(1, "%s interface did not return to input after the last bit", FIXTURE);
  endtask

  initial begin
    $readmemh({"hardware/tb/viterbi/", FIXTURE, ".mem"}, vectors);
    @(negedge rst);
    // Leave partial traceback and metric history in the RAM before starting over.
    for (int part = 0; part < (DEPTH+2 < FRAME_BITS ? DEPTH+2 : FRAME_BITS-1); part++)
      send_pair((FRAMES-1)*FRAME_BITS+part, part == 0);
    for (int frame = 0; frame < FRAMES; frame++) begin
      for (int idx = 0; idx < FRAME_BITS; idx++) begin
        if ((idx + frame) % 23 == 0)
          repeat (4) @(negedge clk);
        send_pair(frame*FRAME_BITS+idx, idx == 0);
      end
      receive_frame(frame);
    end
    if (clip_pairs == 0 || (clip_steps > 0) != EXPECT_METRIC_CLIPPING || stalls == 0 || last_stalls == 0)
      $fatal(1, "%s missing coverage: soft clips=%0d, metric clips=%0d, stalls=%0d, last-bit stalls=%0d",
             FIXTURE, clip_pairs, clip_steps, stalls, last_stalls);
    $display("%s PASS: %0d frames, %0d bits, %0d soft-clipped transfers, %0d saturated ACS steps, %0d stalled output cycles",
             FIXTURE, FRAMES, VECTORS, clip_pairs, clip_steps, stalls);
    done = 1'b1;
  end
endmodule

module tb_viterbi;
  logic clk = 1'b0;
  logic rst = 1'b1;
  logic [3:0] done;
  logic signed [13:0] sweep_soft;
  logic [7:0] sweep_value;
  logic sweep_clipped;
  logic [27:0] runs [0:257];
  always #5 clk = !clk;

  viterbi_frame_check selected (.clk(clk), .rst(rst), .done(done[0]));
  viterbi_frame_check #(
    .SOFT_F(6), .Q(4), .SCALE_EXP(1), .METRIC_W(4), .DEPTH(12),
    .FRAME_BITS(53), .FRAMES(6), .EXPECT_METRIC_CLIPPING(1), .FIXTURE("narrow_metric")
  ) narrow_metric (.clk(clk), .rst(rst), .done(done[1]));
  viterbi_frame_check #(
    .SOFT_F(6), .Q(4), .SCALE_EXP(7), .METRIC_W(9), .DEPTH(8),
    .FRAME_BITS(8), .FRAMES(6), .FIXTURE("full_trace")
  ) full_trace (.clk(clk), .rst(rst), .done(done[2]));
  viterbi_frame_check #(
    .SOFT_F(6), .Q(4), .SCALE_EXP(1), .METRIC_W(9), .DEPTH(1),
    .FRAME_BITS(12), .FRAMES(6), .FIXTURE("depth_one")
  ) depth_one (.clk(clk), .rst(rst), .done(done[3]));

  cdma_viterbi_reliability reliability (
    .soft_sample(sweep_soft), .reliability(sweep_value), .clipped(sweep_clipped)
  );

  initial begin
    repeat (3) @(negedge clk);
    rst = 1'b0;
  end

  initial begin : check_all_soft_codes
    int row;
    $readmemh("hardware/tb/viterbi/reliability_runs.mem", runs);
    row = 0;
    for (int index = 0; index < 16384; index++) begin
      if (row < 257 && index == int'(runs[row+1][27:12]))
        row++;
      sweep_soft = 14'(index - 8192);
      #1;
      if ({sweep_clipped, sweep_value} !== runs[row][8:0])
        $fatal(1, "Soft code %0d: reliability %0d clip %b, expected %0d clip %b",
               sweep_soft, sweep_value, sweep_clipped, runs[row][7:0], runs[row][8]);
    end
    if (row != 257)
      $fatal(1, "Reliability fixtures have %0d transitions, expected 257", row);
    $display("reliability PASS: all 16384 signed input codes");
  end

  initial begin
    wait (&done);
    $display("Viterbi MATLAB golden replay PASS");
    $finish;
  end
endmodule
