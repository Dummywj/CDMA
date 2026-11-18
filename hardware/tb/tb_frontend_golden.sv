`timescale 1ns/1ps
`include "cdma_widths.svh"

module tb_frontend_golden #(parameter bit EXTERNAL_SCRATCH = 1'b0);
  localparam int CHIPS = 98304;
  localparam int TAPS = `CDMA_FIR_TAPS;
  localparam int TX_SAMPLES = CHIPS * `CDMA_SAMPLES_PER_CHIP + TAPS - 1;
  localparam int MF_SAMPLES = CHIPS * `CDMA_SAMPLES_PER_CHIP + 48;
  localparam int CHANNEL_SAMPLES = MF_SAMPLES + TAPS - 1;
  localparam int COEFF_ADDR_W = $clog2(TAPS);

  logic clk, rst, tx_start, tx_input_valid, tx_input_last, tx_input_ready;
  logic tx_chip_valid, tx_chip_sat, tx_output_valid, tx_output_start, tx_output_last, tx_fir_sat;
  logic signed [`CDMA_TX_SUM_W-1:0] traffic, sync, pilot, tx_sum;
  logic signed [`CDMA_TX_PN_W-1:0] pn_re, pn_im;
  logic signed [`CDMA_TX_SPREAD_W-1:0] spread_re, spread_im;
  logic signed [`CDMA_TX_FIR_OUT_W-1:0] tx_re, tx_im;

  logic rx_start, rx_input_valid, rx_input_last, rx_input_ready;
  logic signed [`CDMA_ADC_IN_W-1:0] rx_re, rx_im;
  logic adc_valid, adc_start, adc_last, adc_saturated;
  logic signed [`CDMA_ADC_CODE_W-1:0] adc_code_re, adc_code_im;
  logic signed [`CDMA_ADC_PHYSICAL_W-1:0] adc_physical_re, adc_physical_im;
  logic signed [`CDMA_ADC_EXP_W-1:0] block_exponent;
  logic mf_valid, mf_start, mf_last, mf_saturated;
  logic signed [`CDMA_MF_OUT_W-1:0] mf_re, mf_im;

  logic scratch_write_en, scratch_read_en;
  logic [$clog2(`CDMA_AGC_SAMPLES)-1:0] scratch_addr;
  logic [2*`CDMA_ADC_IN_W-1:0] scratch_write_data, scratch_read_data;

  if (EXTERNAL_SCRATCH) begin : g_test_ram
    logic [2*`CDMA_ADC_IN_W-1:0] scratch [`CDMA_AGC_SAMPLES];
    always @(posedge clk) begin
      if (scratch_write_en) scratch[scratch_addr] <= scratch_write_data;
      if (scratch_read_en) scratch_read_data <= scratch[scratch_addr];
    end
  end else begin : g_no_test_ram
    assign scratch_read_data = '0;
  end

  logic coeff_we;
  logic [COEFF_ADDR_W-1:0] coeff_addr;
  logic signed [`CDMA_TX_COEF_W-1:0] coeff_value;
  logic [`CDMA_TX_COEF_W-1:0] coeff_mem [TAPS];
  logic [127:0] tx_chip_mem [CHIPS];
  logic [31:0] tx_fir_mem [TX_SAMPLES];
  logic [2*`CDMA_ADC_IN_W-1:0] channel_mem [CHANNEL_SAMPLES];
  logic [55:0] adc_mem [CHANNEL_SAMPLES];
  logic [`CDMA_ADC_EXP_W-1:0] exponent_mem [1];
  logic [31:0] mf_mem [MF_SAMPLES];
  string vector_dir;

  cdma_tx_shaper u_tx (
    .clk, .rst, .frame_start(tx_start), .input_valid(tx_input_valid), .input_last(tx_input_last),
    .input_ready(tx_input_ready), .traffic, .sync, .pilot, .pn_re, .pn_im,
    .coeff_we, .coeff_addr, .coeff_value,
    .chip_valid(tx_chip_valid), .channel_sum(tx_sum), .spread_re, .spread_im,
    .chip_saturated(tx_chip_sat), .output_valid(tx_output_valid),
    .output_start(tx_output_start), .output_last(tx_output_last),
    .output_re(tx_re), .output_im(tx_im), .fir_saturated(tx_fir_sat)
  );

  cdma_rx_frontend #(.EXTERNAL_SCRATCH(EXTERNAL_SCRATCH)) u_rx (
    .clk, .rst, .frame_start(rx_start), .input_valid(rx_input_valid), .input_last(rx_input_last),
    .input_ready(rx_input_ready), .input_re(rx_re), .input_im(rx_im),
    .coeff_we, .coeff_addr, .coeff_value,
    .output_valid(mf_valid), .output_start(mf_start), .output_last(mf_last),
    .output_re(mf_re), .output_im(mf_im), .adc_valid, .adc_start, .adc_last,
    .adc_code_re, .adc_code_im, .adc_physical_re, .adc_physical_im,
    .block_exponent, .adc_saturated, .mf_saturated,
    .scratch_write_en, .scratch_read_en, .scratch_addr, .scratch_write_data, .scratch_read_data
  );

  task automatic clock_cycle;
    #1;
    clk = 1'b1;
    #1;
    clk = 1'b0;
  endtask

  task automatic replay_tx;
    int input_index, output_index, cycles;
    logic [127:0] chip;
    input_index = 0;
    output_index = 0;
    cycles = 0;
    // Start before the first chip to exercise an idle frame-start cycle.
    tx_start = 1'b1;
    clock_cycle();
    tx_start = 1'b0;
    while (output_index < TX_SAMPLES && cycles < 2*TX_SAMPLES) begin
      tx_input_valid = (input_index < CHIPS) && (cycles % 41 != 9);
      tx_input_last = input_index == CHIPS-1;
      if (tx_input_valid) begin
        chip = tx_chip_mem[input_index];
        traffic = `CDMA_TX_SUM_W'(chip[127:112]);
        sync = `CDMA_TX_SUM_W'(chip[111:96]);
        pilot = `CDMA_TX_SUM_W'(chip[95:80]);
        pn_re = `CDMA_TX_PN_W'(chip[79:64]);
        pn_im = `CDMA_TX_PN_W'(chip[63:48]);
      end
      #1;
      if (tx_chip_valid !== (tx_input_valid && tx_input_ready))
        $fatal(1, "Tx chip_valid disagrees with ready/valid");
      if (tx_chip_valid) begin
        if (tx_chip_sat || 16'(tx_sum) !== chip[47:32] ||
            16'(spread_re) !== chip[31:16] || 16'(spread_im) !== chip[15:0])
          $fatal(1, "Tx chip mismatch at %0d sum=%0d spread=(%0d,%0d)",
                 input_index, tx_sum, spread_re, spread_im);
        input_index++;
      end
      clock_cycle();
      if (tx_output_valid) begin
        if (tx_fir_sat || {16'(tx_re), 16'(tx_im)} !== tx_fir_mem[output_index])
          $fatal(1, "Tx FIR mismatch at %0d got (%0d,%0d) expected %h",
                 output_index, tx_re, tx_im, tx_fir_mem[output_index]);
        if (tx_output_start !== (output_index == 0) || tx_output_last !== (output_index == TX_SAMPLES-1))
          $fatal(1, "Tx frame marking mismatch at %0d", output_index);
        output_index++;
      end
      cycles++;
    end
    tx_input_valid = 1'b0;
    clock_cycle();
    if (input_index != CHIPS || output_index != TX_SAMPLES || tx_output_valid)
      $fatal(1, "Tx sample count mismatch chips=%0d FIR=%0d", input_index, output_index);
    $display("Tx matched MATLAB: %0d chips and %0d FIR samples", input_index, output_index);
  endtask

  task automatic replay_rx(input string scenario, input int channel_count);
    int input_index, adc_index, output_index, cycles;
    int matched_count;
    matched_count = channel_count - (TAPS-1);
    input_index = 0;
    adc_index = 0;
    output_index = 0;
    cycles = 0;
    $readmemh({vector_dir, "/channel_", scenario, ".mem"}, channel_mem, 0, channel_count-1);
    $readmemh({vector_dir, "/adc_", scenario, ".mem"}, adc_mem, 0, channel_count-1);
    $readmemh({vector_dir, "/exponent_", scenario, ".mem"}, exponent_mem);
    $readmemh({vector_dir, "/mf_", scenario, ".mem"}, mf_mem, 0, matched_count-1);
    // The packet start accompanies the first sample.
    rx_start = 1'b1;
    while (output_index < matched_count && cycles < 3*channel_count + 32) begin
      rx_input_valid = (input_index < channel_count) && (cycles % 53 != 12);
      rx_input_last = input_index == channel_count-1;
      if (rx_input_valid)
        {rx_re, rx_im} = channel_mem[input_index];
      #1;
      if (rx_input_valid && rx_input_ready)
        input_index++;
      if (adc_valid) begin
        if (block_exponent !== exponent_mem[0] ||
            {8'(adc_code_re), 8'(adc_code_im), adc_physical_re, adc_physical_im} !== adc_mem[adc_index])
          $fatal(1, "%s ADC mismatch at %0d e=%0d expected=%h got=%h",
                 scenario, adc_index, block_exponent, adc_mem[adc_index],
                 {8'(adc_code_re), 8'(adc_code_im), adc_physical_re, adc_physical_im});
        if (adc_start !== (adc_index == 0) || adc_last !== (adc_index == channel_count-1))
          $fatal(1, "%s ADC frame marking mismatch at %0d", scenario, adc_index);
        adc_index++;
      end
      clock_cycle();
      rx_start = 1'b0;
      if (mf_valid) begin
        if (mf_saturated || {16'(mf_re), 16'(mf_im)} !== mf_mem[output_index])
          $fatal(1, "%s MF mismatch at %0d got (%0d,%0d) expected %h",
                 scenario, output_index, mf_re, mf_im, mf_mem[output_index]);
        if (mf_start !== (output_index == 0) || mf_last !== (output_index == matched_count-1))
          $fatal(1, "%s MF frame marking mismatch at %0d", scenario, output_index);
        output_index++;
      end
      cycles++;
    end
    rx_input_valid = 1'b0;
    clock_cycle();
    if (input_index != channel_count || adc_index != channel_count ||
        output_index != matched_count || adc_valid || mf_valid)
      $fatal(1, "%s RX sample count mismatch channel=%0d ADC=%0d MF=%0d",
             scenario, input_index, adc_index, output_index);
    $display("%s matched MATLAB: %0d ADC codes and physical samples, %0d matched samples, exponent %0d",
             scenario, adc_index, output_index, $signed(exponent_mem[0]));
  endtask

  initial begin
    if (!$value$plusargs("vectors=%s", vector_dir))
      $fatal(1, "Required +vectors= directory");
    $readmemh({vector_dir, "/coeff.mem"}, coeff_mem);
    $readmemh({vector_dir, "/tx_chips.mem"}, tx_chip_mem);
    $readmemh({vector_dir, "/tx_fir.mem"}, tx_fir_mem);
    clk = 1'b0;
    rst = 1'b1;
    clock_cycle();
    rst = 1'b0;
    coeff_we = 1'b1;
    for (int tap = 0; tap < TAPS; tap++) begin
      coeff_addr = COEFF_ADDR_W'(tap);
      coeff_value = coeff_mem[tap];
      clock_cycle();
    end
    coeff_we = 1'b0;
    replay_tx();
    replay_rx("c", CHANNEL_SAMPLES);
    replay_rx("d", CHANNEL_SAMPLES);
    replay_rx("lower_tie", 64);
    replay_rx("upper_tie", 64);
    replay_rx("gain_limit", 4100);
    $finish;
  end
endmodule
