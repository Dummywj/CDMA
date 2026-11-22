`timescale 1ns/1ps
`include "link_width_pkg.svh"

module tb_rx_viterbi;
    bit clk = 0;
    always #5 clk <= ~clk;

    logic rst_n, frame_start, frame_ready, cfg_terminated;
    logic [7:0] cfg_n_total, cfg_n_payload;
    logic soft_valid, soft_ready, soft_code_valid;
    logic signed [`W_RK_SOFT-1:0] soft_in;
    logic [`VIT_Q-1:0] soft_code;
    logic bit_valid, bit_ready, bit_out, frame_done;
    rx_viterbi dut (.*);

    string vector_file, label;
    int fd, status, n_total, n_payload, terminated;
    int frames, symbols, bits, max_cycles, cycles, received;
    logic signed [`W_RK_SOFT-1:0] source;
    logic [`VIT_Q-1:0] expected_code;
    logic expected_bits [0:191];
    logic inject_error;

    initial begin
        if (!$value$plusargs("vectors=%s", vector_file))
            $fatal(1, "Missing +vectors=<path>");
        fd = $fopen(vector_file, "r");
        if (fd == 0)
            $fatal(1, "Cannot open %s", vector_file);
        inject_error = $test$plusargs("inject-error");
        frames = 0;
        symbols = 0;
        bits = 0;
        max_cycles = 0;
        rst_n = 0;
        frame_start = 0;
        cfg_n_total = 0;
        cfg_n_payload = 0;
        cfg_terminated = 0;
        soft_valid = 0;
        soft_in = 0;
        bit_ready = 0;
        repeat (2) @(negedge clk);
        rst_n = 1;

        status = $fscanf(fd, "%s %d %d %d", label, n_total, n_payload, terminated);
        while (status == 4) begin
            if (n_total < 1 || n_total > 192 || n_payload < 0 || n_payload > n_total)
                $fatal(1, "%s: invalid vector frame header", label);
            #1;
            if (frame_ready !== 1 || bit_valid !== 0)
                $fatal(1, "%s: decoder not idle", label);
            frame_start = 1;
            cfg_n_total = n_total[7:0];
            cfg_n_payload = n_payload[7:0];
            cfg_terminated = terminated != 0;
            @(negedge clk);
            frame_start = 0;
            // Configuration belongs to the accepted frame start.
            cfg_n_total = 0;
            cfg_n_payload = 0;
            cfg_terminated = !cfg_terminated;

            for (int i = 0; i < 2*n_total; i++) begin
                if ($fscanf(fd, "%d %d", source, expected_code) != 2)
                    $fatal(1, "%s: invalid soft vector at %0d", label, i);
                if (i % 17 == 0) begin
                    #1;
                    if (soft_code_valid !== 0)
                        $fatal(1, "%s: soft code valid on a bubble", label);
                    @(negedge clk);
                end
                soft_in = source;
                soft_valid = 1;
                #1;
                if (inject_error && symbols == 0)
                    expected_code = expected_code ^ `VIT_Q'(1);
                if (soft_ready !== 1 || soft_code_valid !== 1 || soft_code !== expected_code)
                    $fatal(1, "%s: vit.soft[%0d] got %0d expected %0d", label, i, soft_code, expected_code);
                symbols++;
                @(negedge clk);
                soft_valid = 0;
            end
            for (int i = 0; i < n_payload; i++) begin
                if ($fscanf(fd, "%d", expected_bits[i]) != 1)
                    $fatal(1, "%s: invalid decoded vector at %0d", label, i);
            end

            cycles = 0;
            received = 0;
            while (frame_done !== 1) begin
                bit_ready = (cycles % 5 != 0);
                #1;
                if (soft_ready !== 0 || frame_ready !== 0)
                    $fatal(1, "%s: decoder accepted data while busy", label);
                if (bit_valid) begin
                    if (received >= n_payload || bit_out !== expected_bits[received])
                        $fatal(1, "%s: decoded[%0d] got %0b expected %0b",
                            label, received, bit_out, expected_bits[received]);
                    if (bit_ready)
                        received++;
                end
                cycles++;
                if (cycles > 4096 * 384)
                    $fatal(1, "%s: decoder timeout", label);
                @(negedge clk);
            end
            if (received != n_payload)
                $fatal(1, "%s: got %0d payload bits expected %0d", label, received, n_payload);
            bits += received;
            frames++;
            if (cycles > max_cycles)
                max_cycles = cycles;
            status = $fscanf(fd, "%s %d %d %d", label, n_total, n_payload, terminated);
        end
        if (frames == 0 || status > 0 || !$feof(fd))
            $fatal(1, "Vector file empty or malformed: %s", vector_file);
        $fclose(fd);
        $display("PASS,%0d,%0d,%0d,%0d", frames, symbols, bits, max_cycles);
        $finish;
    end
endmodule
