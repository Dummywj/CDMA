`include "link_width_pkg.svh"

module tb_rx_top;
    logic clk = 0;
    always #5 clk = !clk;
    logic rst = 1;
    logic sample_strobe = 0;
    logic signed [`W_ADC_OUT-1:0] adc_i = '0, adc_q = '0;
    wire sample_ready, gain_valid;
    wire signed [6:0] gain_idx;
    logic [47:0] cfg_init_sys_chip;
    logic [14:0] cfg_init_pn_phase, cfg_init_frame_offset;
    wire [47:0] sys_chip_count;
    wire [14:0] pn_phase, frame_offset_chips;
    logic [5:0] cfg_search_win_start;
    logic [6:0] cfg_search_win_len;
    wire window_error;
    logic [127:0] cfg_traffic_walsh;
    logic [2:0] cfg_rate_rep;
    logic [7:0] cfg_n_total, cfg_n_payload;
    logic cfg_terminated;
    wire bit_valid, bit_out, frame_done;

    rx_top dut (
        .clk(clk), .rst(rst), .sample_strobe(sample_strobe), .adc_i(adc_i), .adc_q(adc_q),
        .sample_ready(sample_ready), .agc_freeze(1'b0), .gain_idx(gain_idx), .gain_valid(gain_valid),
        .cfg_init_sys_chip(cfg_init_sys_chip), .cfg_init_pn_phase(cfg_init_pn_phase),
        .cfg_init_frame_offset(cfg_init_frame_offset), .sys_chip_count(sys_chip_count),
        .pn_phase(pn_phase), .frame_offset_chips(frame_offset_chips), .search_enable(1'b1),
        .cfg_search_win_start(cfg_search_win_start), .cfg_search_win_len(cfg_search_win_len),
        .window_error(window_error), .cfg_pilot_walsh(128'd0), .cfg_traffic_walsh(cfg_traffic_walsh),
        .cfg_rate_rep(cfg_rate_rep), .cfg_n_total(cfg_n_total), .cfg_n_payload(cfg_n_payload),
        .cfg_terminated(cfg_terminated), .bit_valid(bit_valid), .bit_ready(1'b1), .bit_out(bit_out),
        .frame_done(frame_done)
    );

    string case_dir;
    integer samples_file, mf_file, gain_file, decision_file, energy_file, assign_file;
    integer hhat_file, mrc_file, vit_file, bit_file, frame_active_file, config_file;
    integer samples, blocks, frames, symbols, finger_chips, reconfig_frame;
    integer cycle = 0, scan_end = 0;
    integer mf_count = 0, gain_count = 0, decisions = 0, energy_count = 0, assignments = 0;
    integer hhats = 0, mrcs = 0, codes = 0, bits = 0, done = 0, frame_starts = 0;
    integer search_chips = 0, max_decision_latency = 0;
    integer symbol_start = 0, decoder_start = 0, last_soft = 0;
    integer max_pilot_cycles = 0, max_decoder_cycles = 0, max_decode_after_load = 0;
    integer sample_index, next_gain, expected_energy, sweeps;
    bit negative;
    logic [63:0] walsh_0, walsh_1;
    longint signed drive_i, drive_q, unused_i, unused_q;

    function automatic integer open_vector(input string name);
        open_vector = $fopen({case_dir, "/", name, ".txt"}, "r");
        if (open_vector == 0)
            $fatal(1, "Cannot open %s in %s", name, case_dir);
    endfunction

    initial begin
        if (!$value$plusargs("case=%s", case_dir))
            $fatal(1, "Supply +case=<vector directory>");
        negative = $test$plusargs("negative");
        samples_file = open_vector("samples");
        mf_file = open_vector("samples");
        gain_file = open_vector("gain");
        decision_file = open_vector("decisions");
        energy_file = open_vector("energy");
        assign_file = open_vector("assignments");
        hhat_file = open_vector("hhat");
        mrc_file = open_vector("mrc");
        vit_file = open_vector("vit");
        bit_file = open_vector("bits");
        frame_active_file = open_vector("frame_active");
        config_file = open_vector("config");
        if ($fscanf(config_file, "%d %d %d %d %d %d %d %d %d %d %d %d",
                    samples, blocks, frames, cfg_n_total, cfg_n_payload, cfg_terminated,
                    cfg_rate_rep, cfg_search_win_start, cfg_search_win_len, reconfig_frame,
                    symbols, finger_chips) != 12 ||
            $fscanf(config_file, "%d %d %d", cfg_init_sys_chip,
                    cfg_init_pn_phase, cfg_init_frame_offset) != 3 ||
            $fscanf(config_file, "%h %h", walsh_0, walsh_1) != 2)
            $fatal(1, "Malformed config");
        $fclose(config_file);
        cfg_traffic_walsh = {walsh_1, walsh_0};
        sweeps = frames;
`ifdef SEARCH_COH_LOG2
        if ((1 << `SEARCH_COH_LOG2) * `SEARCH_SEGMENTS <= finger_chips - 64 * symbols)
            sweeps = sweeps + 1;
`endif
        expected_energy = sweeps * int'(cfg_search_win_len);
        if (reconfig_frame > 0)
            expected_energy = (reconfig_frame - 1)*int'(cfg_search_win_len) + (sweeps-reconfig_frame+1)*64;

        repeat (3) @(negedge clk);
        rst = 0;
        @(posedge clk);
        @(negedge clk);
        while (!sample_ready) @(negedge clk);

        for (sample_index = 0; sample_index < samples; sample_index++) begin
            if (!sample_ready)
                $fatal(1, "ADC sample %0d was backpressured", sample_index);
            if (sample_index % 1024 == 0 && sample_index / 1024 < blocks) begin
                if ($fscanf(gain_file, "%d %d", drive_i, next_gain) != 2)
                    $fatal(1, "Missing gain record at block %0d", sample_index / 1024);
                if (longint'(gain_idx) !== drive_i)
                    $fatal(1, "AGC applied block %0d actual=%0d expected=%0d", sample_index/1024, gain_idx, drive_i);
            end
            if (reconfig_frame > 0 && sample_index == (reconfig_frame-1)*98304) begin
                cfg_search_win_start = 0;
                cfg_search_win_len = 64;
            end
            if ($fscanf(samples_file, "%d %d %d %d", drive_i, drive_q, unused_i, unused_q) != 4)
                $fatal(1, "Missing ADC sample %0d", sample_index);
            adc_i = `W_ADC_OUT'(drive_i);
            adc_q = `W_ADC_OUT'(drive_q);
            sample_strobe = 1;
            @(negedge clk);
            sample_strobe = 0;
            repeat (15) @(negedge clk);
        end

        // The last sample has already entered the MF. Allow the last frame
        // to drain, then check that every reference record was consumed.
        for (integer drain = 0; drain < 4096 * 384 && done < frames; drain++)
            @(negedge clk);
        repeat (16) @(negedge clk);
        if (mf_count != samples || gain_count != blocks || decisions != frames ||
            energy_count != expected_energy || assignments != frames+1 ||
            hhats != symbols || mrcs != symbols || codes != 2*int'(cfg_n_total)*frames ||
            bits != int'(cfg_n_payload)*frames || done != frames || frame_starts != frames ||
            search_chips != finger_chips+4)
            $fatal(1, "Count mismatch MF=%0d AGC=%0d decisions=%0d energy=%0d assignments=%0d hHat=%0d MRC=%0d vit=%0d bits=%0d done=%0d starts=%0d chips=%0d",
                mf_count, gain_count, decisions, energy_count, assignments, hhats, mrcs, codes, bits,
                done, frame_starts, search_chips);
        $display("PASS,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d", mf_count, gain_count, decisions,
            energy_count, assignments, hhats, mrcs, codes, bits, done, max_decision_latency);
        $display("CYCLES,%0d,%0d,%0d", max_pilot_cycles, max_decoder_cycles, max_decode_after_load);
        $finish;
    end

    always @(posedge clk) begin : compare
        longint signed i0, q0, i1, q1, discard0, discard1, expected_soft, expected_floor;
        integer d0, d1, active, changed, peak0, peak1, floor_count, seg0, seg1, code, delay_index;
        if (!rst) begin
            cycle = cycle + 1;
            if (dut.sym_valid)
                symbol_start = cycle;
            if (window_error)
                $fatal(1, "Searcher window error at sweep %0d", decisions);
            if (gain_valid) begin
                if (gain_count >= blocks || int'(gain_idx) !== next_gain)
                    $fatal(1, "AGC decided block %0d actual=%0d expected=%0d", gain_count, gain_idx, next_gain);
                gain_count = gain_count + 1;
            end
            if (dut.mf_valid) begin
                if ($fscanf(mf_file, "%d %d %d %d", discard0, discard1, i0, q0) != 4)
                    $fatal(1, "Unexpected MF sample %0d", mf_count);
                if (negative && mf_count == 0)
                    i0 = i0 + 1;
                if (longint'(dut.mf_i) !== i0 || longint'(dut.mf_q) !== q0)
                    $fatal(1, "MF sample %0d actual=(%0d,%0d) expected=(%0d,%0d)",
                        mf_count, dut.mf_i, dut.mf_q, i0, q0);
                mf_count = mf_count + 1;
            end
            if (dut.chip_strobe) begin
                if (sys_chip_count !== (cfg_init_sys_chip + 48'(search_chips)) ||
                    pn_phase !== (cfg_init_pn_phase + 15'(search_chips)) ||
                    frame_offset_chips !== cfg_init_frame_offset)
                    $fatal(1, "Timing state differs at logical chip %0d", search_chips);
                if (dut.chip_index == 24575)
                    scan_end = cycle;
                search_chips = search_chips + 1;
            end
            if (dut.u_search.energy_valid) begin
                if ($fscanf(energy_file, "%d %d %d", delay_index, i0, q0) != 3)
                    $fatal(1, "Unexpected Searcher energy record %0d", energy_count);
                if (int'(dut.u_search.energy_delay) !== delay_index ||
                    longint'(dut.u_search.inst_energy) !== i0 || longint'(dut.u_search.avg_energy) !== q0)
                    $fatal(1, "Searcher energy sweep %0d delay %0d actual=(%0d,%0d) expected=(%0d,%0d)",
                        decisions, delay_index, dut.u_search.inst_energy, dut.u_search.avg_energy, i0, q0);
                energy_count = energy_count + 1;
            end
            if (dut.decision_valid) begin
                if ($fscanf(decision_file, "%d %d %d %d %d %d %d %d", d0, d1, active,
                            changed, peak0, peak1, expected_floor, floor_count) != 8)
                    $fatal(1, "Unexpected Searcher decision %0d", decisions);
                if (int'(dut.finger_delay_0) !== d0 || int'(dut.finger_delay_1) !== d1 ||
                    int'(dut.finger_active) !== active || int'(dut.finger_changed) !== changed ||
                    int'(dut.u_search.peak_delay_0) !== peak0 || int'(dut.u_search.peak_delay_1) !== peak1 ||
                    longint'(dut.u_search.floor_sum) !== expected_floor || int'(dut.u_search.floor_count) !== floor_count)
                    $fatal(1, "Searcher decision %0d actual=(%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d) expected=(%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d)",
                        decisions, dut.finger_delay_0, dut.finger_delay_1, dut.finger_active, dut.finger_changed,
                        dut.u_search.peak_delay_0, dut.u_search.peak_delay_1, dut.u_search.floor_sum, dut.u_search.floor_count,
                        d0, d1, active, changed, peak0, peak1, expected_floor, floor_count);
                if (scan_end == 0 || cycle-scan_end-1 > 256)
                    $fatal(1, "Searcher decision %0d exceeded 256 clocks", decisions);
                if (cycle-scan_end-1 > max_decision_latency)
                    max_decision_latency = cycle-scan_end-1;
                decisions = decisions + 1;
            end
            if (dut.finger_frame_start) begin
                if ($fscanf(assign_file, "%d %d %d %d %d", d0, d1, active, seg0, seg1) != 5)
                    $fatal(1, "Unexpected finger frame %0d", assignments);
                if (int'(dut.finger_delay_0) !== d0 || int'(dut.finger_delay_1) !== d1 ||
                    int'(dut.finger_active) !== active ||
                    int'(dut.segment_0) !== seg0 || int'(dut.segment_1) !== seg1)
                    $fatal(1, "Finger assignment frame %0d actual=(%0d,%0d,%0d,%0d,%0d) expected=(%0d,%0d,%0d,%0d,%0d)",
                        assignments, dut.finger_delay_0, dut.finger_delay_1, dut.finger_active,
                        dut.segment_0, dut.segment_1, d0, d1, active, seg0, seg1);
                assignments = assignments + 1;
            end
            if (dut.aligned_valid) begin
                // These registered pulses are sampled one edge after assertion.
                if (cycle - symbol_start - 1 > max_pilot_cycles)
                    max_pilot_cycles = cycle - symbol_start - 1;
                if ($fscanf(hhat_file, "%d %d %d %d", i0, q0, i1, q1) != 4)
                    $fatal(1, "Unexpected hHat symbol %0d", hhats);
                if (longint'($signed(dut.hhat_i[0+:`W_PIL_HHAT])) !== i0 ||
                    longint'($signed(dut.hhat_q[0+:`W_PIL_HHAT])) !== q0 ||
                    longint'($signed(dut.hhat_i[`W_PIL_HHAT+:`W_PIL_HHAT])) !== i1 ||
                    longint'($signed(dut.hhat_q[`W_PIL_HHAT+:`W_PIL_HHAT])) !== q1)
                    $fatal(1, "hHat symbol %0d actual=(%0d,%0d,%0d,%0d) expected=(%0d,%0d,%0d,%0d)", hhats,
                        $signed(dut.hhat_i[0+:`W_PIL_HHAT]), $signed(dut.hhat_q[0+:`W_PIL_HHAT]),
                        $signed(dut.hhat_i[`W_PIL_HHAT+:`W_PIL_HHAT]), $signed(dut.hhat_q[`W_PIL_HHAT+:`W_PIL_HHAT]),
                        i0, q0, i1, q1);
                hhats = hhats + 1;
            end
            if (dut.mrc_valid) begin
                if ($fscanf(mrc_file, "%d", expected_soft) != 1 || longint'(dut.mrc_soft) !== expected_soft)
                    $fatal(1, "MRC symbol %0d actual=%0d expected=%0d", mrcs, dut.mrc_soft, expected_soft);
                mrcs = mrcs + 1;
            end
            if (dut.viterbi_start && dut.viterbi_ready) begin
                decoder_start = cycle;
                if ($fscanf(frame_active_file, "%d", active) != 1 || int'(dut.frame_any_active) !== active)
                    $fatal(1, "MRC active frame %0d actual=%0d expected=%0d", frame_starts, dut.frame_any_active, active);
                frame_starts = frame_starts + 1;
            end
            if (dut.soft_code_valid) begin
                last_soft = cycle;
                if ($fscanf(vit_file, "%d %d", expected_soft, code) != 2 ||
                    longint'(dut.soft_out) !== expected_soft || int'(dut.soft_code) !== code)
                    $fatal(1, "Viterbi input %0d actual=(%0d,%0d) expected=(%0d,%0d)",
                        codes, dut.soft_out, dut.soft_code, expected_soft, code);
                codes = codes + 1;
            end
            if (bit_valid) begin
                if ($fscanf(bit_file, "%d", code) != 1 || int'(bit_out) !== code)
                    $fatal(1, "Decoded payload bit %0d actual=%0d expected=%0d", bits, bit_out, code);
                bits = bits + 1;
            end
            if (frame_done) begin
                if (cycle - decoder_start - 1 > max_decoder_cycles)
                    max_decoder_cycles = cycle - decoder_start - 1;
                if (cycle - last_soft - 1 > max_decode_after_load)
                    max_decode_after_load = cycle - last_soft - 1;
                done = done + 1;
            end
        end
    end
endmodule
