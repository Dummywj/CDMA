`include "link_width_pkg.svh"

module tb_rake;
    logic clk = 0;
    always #1 clk = ~clk;
    logic rst = 1;
    int cycle = 0;
    always @(posedge clk)
        cycle <= cycle + 1;

    logic chip_strobe, pn_i_neg, pn_q_neg, mf_finger;
    logic signed [`W_MF_OUT-1:0] mf_i, mf_q;
    logic [1:0] finger_active, sym_active, aligned_active;
    logic [31:0] finger_segment, sym_segment;
    logic [127:0] cfg_traffic_walsh;
    logic [2:0] cfg_rate_rep;
    logic sym_valid, aligned_valid, mrc_valid, frame_start, frame_ready, soft_valid, soft_ready;
    logic frame_any_active;
    bit frame_active_seen;
    logic [2*`W_PIL_SYM-1:0] pilot_i, pilot_q;
    logic [2*`W_PIL_HHAT-1:0] hhat_i, hhat_q;
    logic [2*`W_RK_SYM-1:0] traffic_i, traffic_q, aligned_i, aligned_q;
    logic signed [`W_RK_SOFT-1:0] mrc_soft, soft_out;
    longint signed chip_samples [4];
    assign mf_i = `W_MF_OUT'(chip_samples[mf_finger ? 2 : 0]);
    assign mf_q = `W_MF_OUT'(chip_samples[mf_finger ? 3 : 1]);
    assign frame_ready = cycle[2:0] > 3;
    assign soft_ready = cycle[1:0] != 1;

    rx_fingers u_fingers (
        .clk, .rst, .chip_strobe, .mf_i, .mf_q, .mf_finger, .pn_i_neg, .pn_q_neg,
        .finger_active, .finger_segment, .cfg_pilot_walsh(128'b0), .cfg_traffic_walsh,
        .cfg_rate_rep, .sym_valid, .sym_active, .sym_segment, .pilot_i, .pilot_q,
        .traffic_i, .traffic_q
    );
    rx_pilot_ma u_ma (
        .clk, .rst, .sym_valid, .sym_active, .sym_segment, .pilot_i, .pilot_q,
        .traffic_i, .traffic_q, .aligned_valid, .aligned_active, .hhat_i, .hhat_q,
        .aligned_i, .aligned_q
    );
    rx_mrc_deint u_mrc (
        .clk, .rst, .aligned_valid, .aligned_active, .hhat_i, .hhat_q, .aligned_i,
        .aligned_q, .cfg_rate_rep, .mrc_valid, .mrc_soft, .frame_start, .frame_ready, .frame_any_active,
        .soft_valid, .soft_ready, .soft_out
    );

    string vec_path;
    int symbols, aligned, mrc, combined, frames;
    int n_symbols, n_aligned, n_combined, rate;
    int seen_symbols = 0, seen_aligned = 0, seen_mrc = 0, seen_combined = 0, seen_frames = 0;
    bit perturb;

    task automatic compare(input string stage, input int sample, lane,
                           input longint signed actual, expected);
        if (actual !== expected)
            $fatal(1, "%s mismatch sample=%0d lane=%0d actual=%0d expected=%0d",
                   stage, sample, lane, actual, expected);
    endtask

    always @(posedge clk) begin
        automatic longint signed a, b, c, d, e, f, g, h, mask;
        if (!rst) begin
            if (sym_valid) begin
                if ($fscanf(symbols, "%d %d %d %d %d %d %d %d", a, b, c, d, e, f, g, h) != 8)
                    $fatal(1, "Unexpected finger symbol %0d", seen_symbols);
                compare("pilot.i", seen_symbols, 0, longint'($signed(pilot_i[0 +: `W_PIL_SYM])), a);
                compare("pilot.q", seen_symbols, 0, longint'($signed(pilot_q[0 +: `W_PIL_SYM])), b);
                compare("pilot.i", seen_symbols, 1, longint'($signed(pilot_i[`W_PIL_SYM +: `W_PIL_SYM])), c);
                compare("pilot.q", seen_symbols, 1, longint'($signed(pilot_q[`W_PIL_SYM +: `W_PIL_SYM])), d);
                compare("traffic.i", seen_symbols, 0, longint'($signed(traffic_i[0 +: `W_RK_SYM])), e);
                compare("traffic.q", seen_symbols, 0, longint'($signed(traffic_q[0 +: `W_RK_SYM])), f);
                compare("traffic.i", seen_symbols, 1, longint'($signed(traffic_i[`W_RK_SYM +: `W_RK_SYM])), g);
                compare("traffic.q", seen_symbols, 1, longint'($signed(traffic_q[`W_RK_SYM +: `W_RK_SYM])), h);
                compare("sym_active", seen_symbols, 0, longint'(sym_active), longint'(finger_active));
                compare("sym_segment", seen_symbols, 0, longint'(sym_segment), longint'(finger_segment));
                seen_symbols++;
            end
            if (aligned_valid) begin
                if ($fscanf(aligned, "%d %d %d %d %d %d %d %d %d", a, b, c, d, e, f, g, h, mask) != 9)
                    $fatal(1, "Unexpected aligned symbol %0d", seen_aligned);
                compare("hHat.i", seen_aligned, 0, longint'($signed(hhat_i[0 +: `W_PIL_HHAT])), a);
                compare("hHat.q", seen_aligned, 0, longint'($signed(hhat_q[0 +: `W_PIL_HHAT])), b);
                compare("hHat.i", seen_aligned, 1, longint'($signed(hhat_i[`W_PIL_HHAT +: `W_PIL_HHAT])), c);
                compare("hHat.q", seen_aligned, 1, longint'($signed(hhat_q[`W_PIL_HHAT +: `W_PIL_HHAT])), d);
                compare("aligned.i", seen_aligned, 0, longint'($signed(aligned_i[0 +: `W_RK_SYM])), e);
                compare("aligned.q", seen_aligned, 0, longint'($signed(aligned_q[0 +: `W_RK_SYM])), f);
                compare("aligned.i", seen_aligned, 1, longint'($signed(aligned_i[`W_RK_SYM +: `W_RK_SYM])), g);
                compare("aligned.q", seen_aligned, 1, longint'($signed(aligned_q[`W_RK_SYM +: `W_RK_SYM])), h);
                compare("aligned_active", seen_aligned, 0, longint'(aligned_active), mask);
                frame_active_seen = frame_active_seen || (|aligned_active);
                seen_aligned++;
            end
            if (mrc_valid) begin
                if ($fscanf(mrc, "%d", a) != 1)
                    $fatal(1, "Unexpected MRC symbol %0d", seen_mrc);
                if (perturb && seen_mrc == 0)
                    a ^= 1;
                compare("mrc", seen_mrc, 0, longint'(mrc_soft), a);
                seen_mrc++;
            end
            if (frame_start && frame_ready) begin
                if (seen_combined != seen_frames * (384 / rate) || seen_mrc != (seen_frames + 1) * 384)
                    $fatal(1, "Frame start out of order at symbol %0d", seen_mrc);
                compare("frame_any_active", seen_frames, 0, longint'(frame_any_active), longint'(frame_active_seen));
                frame_active_seen = 0;
                seen_frames++;
            end
            if (soft_valid && soft_ready) begin
                if (seen_combined >= seen_frames * (384 / rate) || $fscanf(combined, "%d", a) != 1)
                    $fatal(1, "Unexpected combined symbol %0d", seen_combined);
                compare("combined", seen_combined, 0, longint'(soft_out), a);
                seen_combined++;
            end
        end
    end

    initial begin
        int config_fd, chips_fd, n_chips, pi_neg, pq_neg, mask, seg0, seg1;
        logic [63:0] walsh0, walsh1;
        if (!$value$plusargs("vectors=%s", vec_path))
            $fatal(1, "Provide +vectors=<directory>");
        perturb = $test$plusargs("perturb");
        config_fd = $fopen({vec_path, "/config.txt"}, "r");
        chips_fd = $fopen({vec_path, "/chips.txt"}, "r");
        symbols = $fopen({vec_path, "/symbols.txt"}, "r");
        aligned = $fopen({vec_path, "/aligned.txt"}, "r");
        mrc = $fopen({vec_path, "/mrc.txt"}, "r");
        combined = $fopen({vec_path, "/combined.txt"}, "r");
        if (config_fd == 0 || chips_fd == 0 || symbols == 0 || aligned == 0 || mrc == 0 || combined == 0)
            $fatal(1, "Cannot open vectors under %s", vec_path);
        if ($fscanf(config_fd, "%d %d %d %d %h %h", rate, n_chips, n_symbols, n_aligned, walsh0, walsh1) != 6)
            $fatal(1, "Malformed config vector");
        $fclose(config_fd);
        n_combined = n_aligned / rate;
        frames = n_aligned / 384;
        cfg_rate_rep = 3'(rate);
        cfg_traffic_walsh = {walsh1, walsh0};

        repeat (3) @(negedge clk);
        rst = 0;
        for (int n = 0; n < n_chips; n++) begin
            if ($fscanf(chips_fd, "%d %d %d %d %d %d %d %d %d", pi_neg, pq_neg, chip_samples[0],
                        chip_samples[1], chip_samples[2], chip_samples[3], mask, seg0, seg1) != 9)
                $fatal(1, "Malformed input at chip %0d", n);
            pn_i_neg = 1'(pi_neg);
            pn_q_neg = 1'(pq_neg);
            finger_active = 2'(mask);
            finger_segment = {16'(seg1), 16'(seg0)};
            chip_strobe = 1;
            @(negedge clk);
            chip_strobe = 0;
            repeat (63) @(negedge clk);
        end
        repeat (4096) @(negedge clk);
        if (seen_symbols != n_symbols || seen_aligned != n_aligned || seen_mrc != n_aligned ||
            seen_combined != n_combined || seen_frames != frames)
            $fatal(1, "Counts differ: symbols=%0d aligned=%0d mrc=%0d combined=%0d frames=%0d",
                   seen_symbols, seen_aligned, seen_mrc, seen_combined, seen_frames);
        $display("PASS R=%0d frames=%0d symbols=%0d aligned=%0d mrc=%0d combined=%0d mismatches=0",
                 rate, seen_frames, seen_symbols, seen_aligned, seen_mrc, seen_combined);
        $finish;
    end
endmodule
