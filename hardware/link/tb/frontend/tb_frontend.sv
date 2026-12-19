`include "link_width_pkg.svh"

module tb_frontend;
    timeunit 1ns;
    timeprecision 1ns;

    localparam int BLOCK_SAMPLES = `AGC_BLOCK_SAMPLES;
    logic clk = 0;
    logic rst, sample_strobe, freeze;
    logic signed [`W_ADC_OUT-1:0] adc_i, adc_q;
    logic signed [6:0] gain_idx;
    logic gain_valid, sample_ready, mf_valid, aligned_strobe;
    logic signed [`W_MF_OUT-1:0] mf_i, mf_q, search_i, search_q, finger_i, finger_q;
    logic [6:0] search_age, finger_age;
    logic search_valid, finger_valid;
    logic cfg_load, chip_strobe, pn_ready, pn_i_neg, pn_q_neg;
    logic [47:0] cfg_init_sys_chip, sys_chip_count;
    logic [14:0] cfg_init_pn_phase, cfg_init_frame_offset, pn_phase, frame_offset_chips;
    logic finger_pn_valid, finger_pn_i_neg, finger_pn_q_neg;

    rx_agc agc (.*);
    rx_mf mf (.*);
    rx_delay_buf delay_buf (.*);
    rx_pn_gen pn (.ready(pn_ready), .*);

    string case_dir, pn_file;
    bit short_run, corrupt_mf;
    logic [1:0] pn_codes [0:32767];
    int mf_file, mf_count, aligned_count, gain_count;
    bit pending_write;
    longint signed expected_i, expected_q;
    longint signed history_i [0:95], history_q [0:95];

    task automatic tick;
        #1 clk = 1'b1;
        #1 clk = 1'b0;
        #1;
    endtask

    task automatic reset;
        rst = 1;
        sample_strobe = 0;
        chip_strobe = 0;
        cfg_load = 0;
        freeze = 0;
        adc_i = '0;
        adc_q = '0;
        search_age = '0;
        finger_age = '0;
        tick();
        rst = 0;
    endtask

    task automatic check_read(
        input int port_id, input int age, input bit valid,
        input longint signed got_i, input longint signed got_q
    );
        int index;
        bit expected_valid;
        expected_valid = age < 96 && age < aligned_count;
        if (valid !== expected_valid)
            $fatal(1, "delay port %0d validity at aligned count %0d age %0d", port_id, aligned_count, age);
        if (expected_valid) begin
            index = (aligned_count - 1 - age) % 96;
            if (got_i !== history_i[index] || got_q !== history_q[index])
                $fatal(1, "delay port %0d mismatch at aligned count %0d age %0d", port_id, aligned_count, age);
        end else if (got_i !== 0 || got_q !== 0) begin
            $fatal(1, "delay port %0d invalid output is nonzero", port_id);
        end
    endtask

    task automatic stream_tick(input bit expect_mf, input bit expect_gain, input int gain);
        bit expect_aligned;
        expect_aligned = pending_write && mf_count > 47;
        tick();

        if (gain_valid !== expect_gain || int'($signed(gain_idx)) !== gain)
            $fatal(1, "AGC block %0d got idx %0d valid %0b expected idx %0d valid %0b",
                gain_count, gain_idx, gain_valid, gain, expect_gain);
        if (expect_gain)
            gain_count++;

        if (aligned_strobe !== expect_aligned)
            $fatal(1, "delay write strobe mismatch at MF sample count %0d", mf_count);
        if (expect_aligned) begin
            history_i[aligned_count % 96] = expected_i;
            history_q[aligned_count % 96] = expected_q;
            aligned_count++;
        end
        check_read(0, int'(search_age), search_valid, longint'($signed(search_i)), longint'($signed(search_q)));
        check_read(1, int'(finger_age), finger_valid, longint'($signed(finger_i)), longint'($signed(finger_q)));

        if (mf_valid !== expect_mf)
            $fatal(1, "MF valid mismatch at sample count %0d", mf_count);
        if (expect_mf) begin
            if ($fscanf(mf_file, "%d %d", expected_i, expected_q) != 2)
                $fatal(1, "Could not read MF sample %0d", mf_count);
            if (corrupt_mf && mf_count == 0)
                expected_i += 64'sd1;
            if (longint'($signed(mf_i)) !== expected_i || longint'($signed(mf_q)) !== expected_q)
                $fatal(1, "MF mismatch sample %0d got (%0d,%0d) expected (%0d,%0d)",
                    mf_count, mf_i, mf_q, expected_i, expected_q);
            mf_count++;
        end
        pending_write = expect_mf;
    endtask

    task automatic test_stream;
        int adc_file, gain_file, fields, sample_count;
        int frozen, applied_gain, decided_gain, active_gain, ignored;
        longint signed raw_i, raw_q;
        bit last_in_block;

        reset();
        pending_write = 0;
        mf_count = 0;
        aligned_count = 0;
        gain_count = 0;
        sample_count = 0;
        active_gain = 0;
        adc_file = $fopen({case_dir, "/adc.txt"}, "r");
        mf_file = $fopen({case_dir, "/mf.txt"}, "r");
        gain_file = $fopen({case_dir, "/gain.txt"}, "r");
        if (adc_file == 0 || mf_file == 0 || gain_file == 0)
            $fatal(1, "Could not open vectors for %s", case_dir);

        fields = $fscanf(adc_file, "%d %d", raw_i, raw_q);
        while (fields == 2 && (!short_run || sample_count < BLOCK_SAMPLES)) begin
            if (sample_count % BLOCK_SAMPLES == 0) begin
                if ($fscanf(gain_file, "%d %d %d", frozen, applied_gain, decided_gain) != 3)
                    $fatal(1, "Could not read AGC block %0d", gain_count);
                if (int'($signed(gain_idx)) !== applied_gain)
                    $fatal(1, "VGA input gain mismatch at block %0d", gain_count);
                freeze = (frozen != 0);
            end
            last_in_block = sample_count % BLOCK_SAMPLES == BLOCK_SAMPLES-1;
            if (!sample_ready)
                $fatal(1, "MF missed sample slot %0d", sample_count);
            adc_i = `W_ADC_OUT'(raw_i);
            adc_q = `W_ADC_OUT'(raw_q);
            sample_strobe = 1;
            stream_tick(0, 0, active_gain);
            sample_strobe = 0;

            for (int subcycle = 1; subcycle < 16; subcycle++) begin
                search_age = 7'((sample_count + subcycle) % 98);
                finger_age = 7'((sample_count + 37*subcycle) % 128);
                if (subcycle == 5 && last_in_block)
                    active_gain = decided_gain;
                stream_tick(sample_count != 0 && subcycle == 7, subcycle == 5 && last_in_block, active_gain);
            end

            sample_count++;
            fields = $fscanf(adc_file, "%d %d", raw_i, raw_q);
        end
        repeat (7) stream_tick(0, 0, active_gain);
        stream_tick(1, 0, active_gain);
        stream_tick(0, 0, active_gain);
        if (mf_count != sample_count || aligned_count != sample_count-47 ||
            gain_count*BLOCK_SAMPLES != sample_count)
            $fatal(1, "Unexpected comparison totals");
        if (!short_run && (!$feof(adc_file) ||
            $fscanf(mf_file, "%d", ignored) == 1 || $fscanf(gain_file, "%d", ignored) == 1))
            $fatal(1, "Unexpected trailing vector data");

        $fclose(adc_file);
        $fclose(mf_file);
        $fclose(gain_file);
        $display("PASS STREAM samples=%0d aligned=%0d gain_blocks=%0d", mf_count, aligned_count, gain_count);
    endtask

    task automatic test_pn(
        input bit load_config, input logic [47:0] start_count,
        input logic [14:0] start_phase, input logic [14:0] offset, input int chip_count
    );
        logic [47:0] count;
        logic [14:0] phase;
        int effective_phase, warmup;
        reset();
        if (load_config) begin
            cfg_init_sys_chip = start_count;
            cfg_init_pn_phase = start_phase;
            cfg_init_frame_offset = offset;
            cfg_load = 1;
            tick();
            cfg_load = 0;
            warmup = 0;
            while (!pn_ready && warmup < 383) begin
                tick();
                warmup++;
            end
            if (!pn_ready)
                $fatal(1, "PN configuration failed to complete within 383 clocks");
        end

        phase = start_phase;
        count = start_count;
        effective_phase = (int'(start_phase) + int'(offset)) % 32768;
        for (int chip = 0; chip < chip_count; chip++) begin
            if (!pn_ready || phase !== pn_phase || count !== sys_chip_count || offset !== frame_offset_chips)
                $fatal(1, "PN timing state mismatch before chip %0d", chip);
            if ({pn_i_neg, pn_q_neg} !== pn_codes[(effective_phase+chip) % 32768])
                $fatal(1, "PN sign mismatch at phase %0d", (effective_phase+chip) % 32768);
            if (chip >= 4) begin
                if (!finger_pn_valid ||
                    {finger_pn_i_neg, finger_pn_q_neg} !== pn_codes[(effective_phase+chip-4) % 32768])
                    $fatal(1, "Finger PN alignment mismatch at chip %0d", chip);
            end else if (finger_pn_valid) begin
                $fatal(1, "Finger PN valid asserted before four strobes");
            end
            chip_strobe = 1;
            tick();
            chip_strobe = 0;
            phase++;
            count++;
            repeat (63) tick();
        end
        $display("PASS PN initial_phase=%0d offset=%0d chips=%0d", start_phase, offset, chip_count);
    endtask

    initial begin
        int input_file, code_i, code_q;
        short_run = $test$plusargs("short");
        corrupt_mf = $test$plusargs("corrupt_mf");
        if (!$value$plusargs("case=%s", case_dir))
            $fatal(1, "Expected +case=<vector directory>");
        test_stream();
        if ($value$plusargs("pn=%s", pn_file)) begin
            input_file = $fopen(pn_file, "r");
            if (input_file == 0)
                $fatal(1, "Could not open PN vectors");
            for (int chip = 0; chip < 32768; chip++) begin
                if ($fscanf(input_file, "%d %d", code_i, code_q) != 2)
                    $fatal(1, "Could not read PN chip %0d", chip);
                pn_codes[chip] = {code_i[0], code_q[0]};
            end
            $fclose(input_file);
            test_pn(0, '0, '0, '0, short_run ? 65 : 32772);
            test_pn(1, 48'hffff_ffff_ffdf, 15'd31532, 15'd1234, 65);
            test_pn(1, 48'd1048560, 15'd32764, 15'd3, 65);
            test_pn(1, 48'd204, 15'd32764, 15'd1028, 65);
            test_pn(1, 48'd204, 15'd32512, 15'd255, 65);
        end
        $finish;
    end
endmodule
