`include "cdma_widths.svh"
`include "cdma_rx_widths.svh"

module tb_rx_batch #(parameter bit FORCE_INTEGER_TIMING = 1'b0);
  localparam int SAMPLE_W = `CDMA_MF_OUT_W;
  localparam int PILOT_W = `CDMA_PILOT_OUT_W;
  localparam int SOFT_W = `CDMA_SOFT_W;
  localparam int ENERGY_W = `CDMA_SEARCH_ACC_W;
  localparam int SAMPLES = 98304*4+48;
  localparam int SYMBOLS = 1536;
  localparam int CANDIDATES = 49;
  logic clk = 0;
  always #5 clk = ~clk;
  logic rst = 1;
  logic start = 0;
  logic busy, done;
  logic rd_valid, metric_valid, search_valid, lock, h_valid;
  logic [18:0] rd_sample_addr;
  logic [16:0] rd_chip_addr;
  logic signed [SAMPLE_W-1:0] rd_sample_re, rd_sample_im;
  logic rd_pn_negative_re, rd_pn_negative_im;
  logic [5:0] metric_delay, path0, path1, strongest;
  logic signed [ENERGY_W-1:0] metric;
  logic signed [PILOT_W-1:0] h0_re, h0_im, h1_re, h1_im;
  logic soft_valid, soft_last, soft_ready, stalled;
  logic stalled_last;
  logic signed [SOFT_W-1:0] stalled_soft;
  logic signed [SOFT_W-1:0] soft_out;
  logic signed [SAMPLE_W-1:0] mem_re [0:SAMPLES-1], mem_im [0:SAMPLES-1];
  logic [1:0] pn [0:32767];
  logic signed [ENERGY_W-1:0] golden_metric [0:CANDIDATES-1];
  logic [5:0] golden_decision [0:3];
  logic signed [PILOT_W-1:0] golden_h [0:3];
  logic signed [SOFT_W-1:0] golden_soft [0:SYMBOLS-1];
  int cycle = 0;
  int metrics_seen, soft_seen, decisions_seen, pilots_seen;
  string vector_root, current_case;

  cdma_rx_batch #(.FORCE_INTEGER_CHIP_TIMING(FORCE_INTEGER_TIMING)) dut (.*);

  assign soft_ready = cycle[3:1] != 3'b000;

  always @(posedge clk) begin
    cycle <= cycle+1;
    if (rd_valid) begin
      rd_sample_re <= mem_re[rd_sample_addr];
      rd_sample_im <= mem_im[rd_sample_addr];
      {rd_pn_negative_re, rd_pn_negative_im} <= pn[rd_chip_addr[14:0]];
    end
  end

  always @(posedge clk) begin
    if (!rst && stalled && (!soft_valid || soft_last !== stalled_last || soft_out !== stalled_soft))
      $fatal(1, "%s soft output changed while stalled", current_case);
    stalled <= !rst && soft_valid && !soft_ready;
    stalled_last <= soft_last;
    stalled_soft <= soft_out;
    if (metric_valid) begin
      if (metrics_seen >= CANDIDATES || int'(metric_delay) != metrics_seen ||
          metric !== golden_metric[metrics_seen])
        $fatal(1, "%s metric %0d got %0d expected %0d", current_case, metrics_seen,
          metric, golden_metric[metrics_seen]);
      metrics_seen = metrics_seen+1;
    end
    if (search_valid) begin
      if ({5'b0, lock} !== golden_decision[0] || path0 !== golden_decision[1] ||
          path1 !== golden_decision[2] || strongest !== golden_decision[3])
        $fatal(1, "%s search got %0d/%0d/%0d/%0d expected %0d/%0d/%0d/%0d", current_case,
          lock, path0, path1, strongest,
          golden_decision[0], golden_decision[1], golden_decision[2], golden_decision[3]);
      decisions_seen = decisions_seen+1;
    end
    if (h_valid) begin
      if ({h0_re, h0_im, h1_re, h1_im} !== {golden_h[0], golden_h[1], golden_h[2], golden_h[3]})
        $fatal(1, "%s h got %0d/%0d/%0d/%0d expected %0d/%0d/%0d/%0d", current_case,
          h0_re, h0_im, h1_re, h1_im, golden_h[0], golden_h[1], golden_h[2], golden_h[3]);
      pilots_seen = pilots_seen+1;
    end
    if (soft_valid && soft_ready) begin
      if (soft_seen >= SYMBOLS || soft_last !== (soft_seen == SYMBOLS-1) ||
          soft_out !== golden_soft[soft_seen])
        $fatal(1, "%s soft %0d got %0d expected %0d", current_case, soft_seen,
          soft_out, golden_soft[soft_seen]);
      soft_seen = soft_seen+1;
    end
  end

  task automatic replay(input string case_name);
    string directory;
    current_case = case_name;
    directory = {vector_root, "/", case_name, "/"};
    $readmemh({directory, "mf_re.hex"}, mem_re);
    $readmemh({directory, "mf_im.hex"}, mem_im);
    $readmemh({directory, "pn.hex"}, pn);
    $readmemh({directory, "metric.hex"}, golden_metric);
    $readmemh({directory, "decision.hex"}, golden_decision);
    $readmemh({directory, "h.hex"}, golden_h);
    $readmemh({directory, "soft.hex"}, golden_soft);
    metrics_seen = 0;
    decisions_seen = 0;
    pilots_seen = 0;
    soft_seen = 0;
    @(negedge clk);
    if (busy)
      $fatal(1, "Receiver still busy");
    start = 1;
    @(negedge clk);
    start = 0;
    wait(done);
    @(negedge clk);
    if (metrics_seen != CANDIDATES || decisions_seen != 1 || pilots_seen != 1 || soft_seen != SYMBOLS)
      $fatal(1, "%s incomplete RX output", current_case);
    $display("%s PASS metrics=%0d lock=%0d paths=%0d/%0d strongest=%0d pilot_codes=%0d/%0d/%0d/%0d soft=%0d",
      current_case, metrics_seen, lock, path0, path1, strongest, h0_re, h0_im, h1_re, h1_im, soft_seen);
  endtask

  initial begin
    if (!$value$plusargs("vectors=%s", vector_root))
      $fatal(1, "Supply +vectors=<folder from export_rx>");
    repeat (3) @(negedge clk);
    rst = 0;
    replay("C");
    replay("D");
    replay("unlocked");
    replay("one_path");
    $display("RX MATLAB replay PASS");
    $finish;
  end

  initial begin
    repeat (23000000) @(posedge clk);
    $fatal(1, "RX replay timeout");
  end
endmodule
