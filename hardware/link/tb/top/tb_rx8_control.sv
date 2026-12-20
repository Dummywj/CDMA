`include "link_width_pkg.svh"

module tb_rx8_control;
    localparam int FRAME = 24576;
    logic clk = 0;
    always #5 clk = !clk;
    logic agc_rst = 1, strobe = 0, freeze = 0;
    logic signed [`W_ADC_OUT-1:0] adc;
    wire signed [6:0] gain;
    wire gain_valid;
    rx_agc agc(clk, agc_rst, strobe, adc, '0, freeze, gain, gain_valid);

    task automatic block_test(input int level, input bit frozen, input int expected);
        for (int k=0; k<`AGC_BLOCK_SAMPLES; k++) begin
            adc = `W_ADC_OUT'((level == 6 && k != 0) ? 0 : level);
            freeze = k == 0 ? frozen : !frozen;
            for (int cycle=0; cycle<16; cycle++) begin
                strobe = cycle == 0;
                @(negedge clk);
                if (gain_valid !== (k == `AGC_BLOCK_SAMPLES-1 && cycle == 6))
                    $fatal(1, "Gain timing k=%0d cycle=%0d", k, cycle);
                if (cycle >= 6 && agc.state != agc.IDLE) $fatal(1, "AGC still busy");
            end
        end
        if (agc.seen || agc.block_count != 0 || agc.u_segment.partial != 0 || agc.energy != 0 || int'(gain) !== expected)
            $fatal(1, "AGC block mismatch level=%0d gain=%0d", level, gain);
        $display("BLOCK,%0d,%0d,%0d", level, frozen, gain);
    endtask

    logic rst = 1, enable = 0, chip = 0, aligned = 0;
    logic [14:0] idx;
    logic [5:0] start;
    logic [6:0] len;
    logic [1:0] published, err, energy;
    wire [5:0] delay_idx[0:1];
    wire [5:0] saved_start[0:1];
    wire [6:0] saved_len[0:1];
    for (genvar p=0; p<2; p++) begin : search
        rx_searcher #(.PIPE_SEARCH(1), .SEARCH_PERIOD_FRAMES(p+1)) dut (
            .clk(clk), .rst(rst), .search_enable(enable), .cfg_search_win_start(start),
            .cfg_search_win_len(len), .cfg_max_delay(6'd63), .srch_chip_valid(chip),
            .srch_chip_idx(idx), .aligned_strobe(aligned), .pn_i_bit(1'b0), .pn_q_bit(1'b0),
            .search_i('0), .search_q('0), .decision_valid(published[p]), .window_error(err[p]),
            .energy_valid(energy[p]), .energy_delay(delay_idx[p]),
            .search_age(), .finger_active(), .finger_changed(), .finger_delay_0(), .finger_delay_1(),
            .inst_energy(), .avg_energy(), .peak_delay_0(), .peak_delay_1(), .floor_sum(), .floor_count()
        );
        assign saved_start[p] = dut.final_start;
        assign saved_len[p] = dut.final_length;
    end
    integer count[0:1], base, size;
    logic [1:0] due;
    initial begin
        repeat (4) @(negedge clk);
        agc_rst = 0;
        adc = 24; freeze = 1;
        for (int k=0; k<(1 << `AGC_SEG_LOG2); k++) begin
            strobe = 1;
            @(negedge clk);
            strobe = 0;
            repeat (k == (1 << `AGC_SEG_LOG2)-1 ? 4 : 15) @(negedge clk);
        end
        if (agc.state != agc.SEGMENT || !agc.seen || !agc.block_frozen) $fatal(1, "Setup");
        agc_rst = 1;
        @(negedge clk);
        if (agc.seen || agc.block_frozen || agc.u_segment.partial != 0 || agc.block_count != 0 || agc.energy != 0 || gain_valid)
            $fatal(1, "Reset in segment");
        agc_rst = 0;
        block_test(6, 0, 1);
        block_test(0, 0, 1);
        block_test(24, 1, 1);
        block_test(24, 0, 0);
        block_test(8, 0, 1);

        rst = 0;
        for (int frame=0; frame<5; frame++) begin
            due[0] = frame != 2;
            due[1] = due[0] && !frame[0];
            base = frame * 3;
            size = frame == 0 ? 64 : 47 - frame;
            count[0] = 0; count[1] = 0;
            for (int k=0; k<FRAME; k++) begin
                idx = 15'(k);
                enable = k < 32 ? due[0] : !due[0];
                start = k < 16 ? 6'(base) : 6'd17;
                len = k < 16 ? 7'(size) : 7'd22;
                for (int c=0; c<64; c++) begin
                    chip = c == 0;
                    aligned = c % 16 == 0;
                    @(negedge clk);
                    if (|err || published !== ((chip && k == FRAME-1) ? due : 2'b00))
                        $fatal(1, "Publication frame=%0d chip=%0d time=%0d", frame, k, c);
                    for (int p=0; p<2; p++) begin
                        if (energy[p]) begin
                            if (!due[p] || int'(delay_idx[p]) !== base + count[p])
                                $fatal(1, "Energy window");
                            count[p]++;
                        end
                        if (published[p] && (int'(saved_start[p]) !== base || int'(saved_len[p]) !== size))
                            $fatal(1, "Publication window");
                    end
                end
            end
            for (int p=0; p<2; p++)
                if (count[p] != (due[p] ? size : 0)) $fatal(1, "Energy count");
            $display("FRAME,%0d,%0d,%0d", frame, count[0], count[1]);
        end
        $display("PASS,AGC,Searcher");
        $finish;
    end
endmodule
