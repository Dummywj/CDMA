`include "link_width_pkg.svh"

module tb_rx_searcher #(
    parameter int COH_LOG2 = 10,
    parameter int SEGMENTS = 24
);
    logic clk = 0, rst = 1;
    logic search_enable = 0;
    logic [5:0] cfg_search_win_start = 0, cfg_max_delay = 0;
    logic [6:0] cfg_search_win_len = 0;
    logic srch_chip_valid = 0;
    logic [14:0] srch_chip_idx = 0;
    logic aligned_strobe = 0;
    logic [6:0] newest_addr = 0;
    logic pn_i_bit = 0, pn_q_bit = 0;
    wire [6:0] search_age;
    wire [6:0] read_addr = newest_addr >= search_age ?
        newest_addr - search_age : newest_addr + 7'd96 - search_age;
    logic signed [`W_MF_OUT-1:0] mem_re [0:95], mem_im [0:95];
    wire signed [`W_MF_OUT-1:0] search_i = mem_re[read_addr];
    wire signed [`W_MF_OUT-1:0] search_q = mem_im[read_addr];
    wire decision_valid, window_error, energy_valid;
    wire [1:0] finger_active, finger_changed;
    wire [5:0] finger_delay_0, finger_delay_1, peak_delay_0, peak_delay_1, energy_delay;
    wire [6:0] floor_count;
    wire signed [`W_SRCH_INST-1:0] inst_energy;
    wire signed [`W_SRCH_AVG-1:0] avg_energy;
    wire signed [`W_SRCH_FLR-1:0] floor_sum;

    rx_searcher #(.COH_LOG2(COH_LOG2), .SEGMENTS(SEGMENTS)) dut (.*);

    string vector_path;
    integer sample_file, pn_file, frame_file, meta_file, energy_file, decision_file;
    integer frames, frame_chips, samples, max_delay, energy_checks, decision_checks;
    integer cycle_count, reference_frame, last_chip_cycle, frame_idx, chip_idx;
    integer pending_frames[$], decision_frame;
    bit perturb;

    function automatic integer open_vector(input string suffix);
        integer fid;
        fid = $fopen({vector_path, suffix}, "r");
        if (fid == 0)
            $fatal(1, "Cannot open %s%s", vector_path, suffix);
        return fid;
    endfunction

    task automatic check_energy;
        integer f, delay_sample;
        longint expected_inst, expected_avg;
        if ($fscanf(energy_file, "%d %d %d %d", f, delay_sample, expected_inst, expected_avg) != 4)
            $fatal(1, "Unexpected energy output");
        if (perturb && energy_checks == 0)
            expected_avg = expected_avg + 1;
        if (f != reference_frame || delay_sample != int'(energy_delay) ||
            expected_inst !== longint'(inst_energy) || expected_avg !== longint'(avg_energy))
            $fatal(1, "energy mismatch frame=%0d delay=%0d inst=%0d expected=%0d avg=%0d expected=%0d",
                f, delay_sample, inst_energy, expected_inst, avg_energy, expected_avg);
        energy_checks++;
    endtask

    task automatic check_decision;
        integer f, d0, d1, act, changed, p0, p1, count;
        longint expected_floor;
        if ($fscanf(decision_file, "%d %d %d %d %d %d %d %d %d",
                    f, d0, d1, act, changed, p0, p1, expected_floor, count) != 9)
            $fatal(1, "Unexpected decision");
        if (pending_frames.size() == 0)
            $fatal(1, "Decision before final chip");
        decision_frame = pending_frames.pop_front();
        if (cycle_count - last_chip_cycle > 256)
            $fatal(1, "Decision missed four-chip slack");
        if (f != decision_frame || d0 !== int'(finger_delay_0) || d1 !== int'(finger_delay_1) ||
            act !== int'(finger_active) || changed !== int'(finger_changed) ||
            p0 !== int'(peak_delay_0) || p1 !== int'(peak_delay_1) ||
            expected_floor !== longint'(floor_sum) || count !== int'(floor_count))
            $fatal(1, "decision mismatch frame=%0d got delays=%0d,%0d active=%0d changed=%0d peaks=%0d,%0d floor=%0d/%0d expected %0d,%0d %0d %0d %0d,%0d %0d/%0d",
                f, finger_delay_0, finger_delay_1, finger_active, finger_changed,
                peak_delay_0, peak_delay_1, floor_sum, floor_count,
                d0, d1, act, changed, p0, p1, expected_floor, count);
        decision_checks++;
    endtask

    task automatic tick;
        #1;
        if (!rst && energy_valid)
            check_energy();
        clk = 1;
        #1;
        if (!rst) begin
            if (window_error)
                $fatal(1, "Unexpected window error at clock %0d", cycle_count);
            if (decision_valid)
                check_decision();
        end
        clk = 0;
        cycle_count++;
    endtask

    initial begin
        if (!$value$plusargs("vectors=%s", vector_path))
            $fatal(1, "Pass +vectors=<vector-prefix>");
        perturb = $test$plusargs("perturb");
        sample_file = open_vector(".samples");
        pn_file = open_vector(".pn");
        frame_file = open_vector(".frames");
        meta_file = open_vector(".meta");
        energy_file = open_vector(".energy");
        decision_file = open_vector(".decision");
        if ($fscanf(meta_file, "%d %d %d %d", frames, frame_chips, samples, max_delay) != 4)
            $fatal(1, "Invalid metadata");
        cfg_max_delay = 6'(max_delay);
        cycle_count = 0;
        energy_checks = 0;
        decision_checks = 0;
        repeat (2) tick();
        rst = 0;
        for (integer s = 0; s < samples; s++) begin
            longint sample_re, sample_im;
            integer addr;
            addr = s % 96;
            if ($fscanf(sample_file, "%d %d", sample_re, sample_im) != 2)
                $fatal(1, "Invalid MF sample %0d", s);
            mem_re[addr] = `W_MF_OUT'(sample_re);
            mem_im[addr] = `W_MF_OUT'(sample_im);
            newest_addr = 7'(addr);
            aligned_strobe = 1;
            if (s >= max_delay && (s - max_delay) % 4 == 0) begin
                integer i_bit, q_bit;
                chip_idx = (s - max_delay) / 4;
                frame_idx = chip_idx / frame_chips + 1;
                chip_idx = chip_idx % frame_chips;
                if (frame_idx > frames)
                    $fatal(1, "Extra chip vector");
                if (chip_idx == 0) begin
                    integer start_sample, length_samples, enable;
                    if ($fscanf(frame_file, "%d %d %d", start_sample, length_samples, enable) != 3)
                        $fatal(1, "Invalid frame vector");
                    cfg_search_win_start = 6'(start_sample);
                    cfg_search_win_len = 7'(length_samples);
                    search_enable = enable != 0;
                end
                if ($fscanf(pn_file, "%d %d", i_bit, q_bit) != 2)
                    $fatal(1, "Invalid PN chip %0d", chip_idx);
                pn_i_bit = i_bit[0];
                pn_q_bit = q_bit[0];
                srch_chip_idx = 15'(chip_idx);
                srch_chip_valid = 1;
                if (search_enable && chip_idx == (1 << COH_LOG2) * SEGMENTS - 1) begin
                    reference_frame = frame_idx;
                    last_chip_cycle = cycle_count;
                    pending_frames.push_back(frame_idx);
                end
            end
            tick();
            srch_chip_valid = 0;
            aligned_strobe = 0;
            repeat (15) tick();
        end
        repeat (256) tick();
        begin
            integer extra;
            if ($fscanf(energy_file, "%d", extra) == 1 || $fscanf(decision_file, "%d", extra) == 1 ||
                pending_frames.size() != 0)
                $fatal(1, "Missing energy or decision output");
        end
        $display("PASS %s decisions=%0d energies=%0d mismatches=0", vector_path, decision_checks, energy_checks);
        $finish;
    end
endmodule
