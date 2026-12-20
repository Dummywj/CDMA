`include "link_width_pkg.svh"
`ifdef LINK_SRAM22
`include "sram22_256x32m4w8.svh"
`endif

// Replay exact MRC symbols through one nonzero product, without resetting between frames.
module tb_rx8_rates;
    logic clk = 0, rst = 1, valid = 0, terminated = 1;
    always #5 clk = !clk;
    logic [2:0] rate;
    logic [7:0] n, payload;
    logic [2*`W_RK_SYM-1:0] zi;
    localparam int UNIT = 1 << (`F_PIL_HHAT + `F_RK_SYM - `F_RK_SOFT);
    logic signed [4:0] mrc_soft, soft_out;
    logic mrc_valid, start, ready, active, soft_valid, soft_ready, code_valid;
    logic bit_valid, bit_out, done;
    logic [3:0] code;
    integer cycles = 0, bit_stalls = 0, soft_stalls = 0;
    wire allow_soft = (cycles % 13) >= 5;
    wire bit_ready = (cycles % 11) >= 6;
`ifdef LINK_SRAM22
    wire ce, we;
    wire [3:0] mask;
    wire [7:0] addr;
    wire [31:0] din, dout;
    sram22_256x32m4w8 mem (clk, !rst, ce, we, mask, addr, din, dout);
`endif

    rx_mrc_deint mrc (
        .clk(clk), .rst(rst), .aligned_valid(valid), .aligned_active(2'b01),
        .hhat_i((2*`W_PIL_HHAT)'(UNIT)), .hhat_q('0), .aligned_i(zi), .aligned_q('0),
        .cfg_rate_rep(rate), .mrc_valid(mrc_valid), .mrc_soft(mrc_soft),
        .frame_start(start), .frame_ready(ready), .frame_any_active(active),
        .soft_valid(soft_valid), .soft_ready(soft_ready && allow_soft), .soft_out(soft_out)
`ifdef LINK_SRAM22
        , .sram_ce(ce), .sram_we(we), .sram_wmask(mask), .sram_addr(addr),
          .sram_din(din), .sram_dout(dout), .sram_grant(1'b1)
`endif
    );
    rx_viterbi vit (
        .clk(clk), .rst_n(!rst), .frame_start(start), .frame_ready(ready),
        .cfg_n_total(n), .cfg_n_payload(payload), .cfg_terminated(terminated),
        .soft_valid(soft_valid && allow_soft), .soft_ready(soft_ready), .soft_in(soft_out),
        .soft_code_valid(code_valid), .soft_code(code), .bit_valid(bit_valid),
        .bit_ready(bit_ready), .bit_out(bit_out), .frame_done(done)
    );

    integer symbols [0:383], combined [0:383], codes [0:383], bits [0:183];
    integer total, rep, depth, nm, ns, nb, wraps;
    logic checking = 0;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles > 2000000) $fatal(1, "Timeout");
        if (!rst && mrc_valid) begin
            if (nm >= 384 || int'(mrc_soft) !== symbols[nm]) $fatal(1, "MRC mismatch %0d", nm);
            nm = nm + 1;
        end
        if (!rst && start && ready) checking <= 1;
        if (checking) begin
            if (int'(vit.depth) !== depth || int'(vit.n_total) !== total)
                $fatal(1, "Depth mismatch R=%0d actual=%0d expected=%0d", rep, vit.depth, depth);
            if (int'(vit.surv_row) >= depth) $fatal(1, "Survivor row overflow");
            if (int'(vit.surv_row) == depth-1) wraps = wraps + 1;
`ifdef LINK_SRAM22
            if ((vit.phase == vit.SOFT_READ || vit.phase == vit.OUTPUT_READ) && vit.gen_unified_sram.read_enable &&
                (rep != 1 && vit.gen_unified_sram.read_addr < 360))
                $fatal(1, "Address alias with survivor rows");
`endif
            if (soft_valid) begin
                if (ns >= 2*total || int'(soft_out) !== combined[ns])
                    $fatal(1, "Scaled soft mismatch R=%0d sample=%0d", rep, ns);
                if (!code_valid) soft_stalls = soft_stalls + 1;
            end
            if (code_valid) begin
                if (int'(code) !== codes[ns]) $fatal(1, "Code mismatch %0d", ns);
                ns = ns + 1;
            end
            if (bit_valid) begin
                if (nb >= total-8 || int'(bit_out) !== bits[nb]) $fatal(1, "Bit mismatch %0d", nb);
                if (bit_ready) nb = nb + 1;
                else bit_stalls = bit_stalls + 1;
            end
            if (done) checking <= 0;
        end
    end

    string path;
    integer fd;
    initial begin
        if (!$value$plusargs("vectors=%s", path)) $fatal(1, "Need +vectors");
        fd = $fopen(path, "r");
        repeat (4) @(negedge clk);
        rst = 0;
        repeat (4) begin
            if ($fscanf(fd, "%d %d", rep, depth) != 2) $fatal(1, "Missing frame");
            total = 192 / rep;
            for (int i=0; i<384; i++)
                if ($fscanf(fd, "%d", symbols[i]) != 1) $fatal(1, "Missing MRC");
            for (int i=0; i<total*2; i++)
                if ($fscanf(fd, "%d %d", combined[i], codes[i]) != 2) $fatal(1, "Missing code");
            for (int i=0; i<total-8; i++)
                if ($fscanf(fd, "%d", bits[i]) != 1) $fatal(1, "Missing bit");
            nm = 0; ns = 0; nb = 0; wraps = 0;
            n = 8'(total); payload = 8'(total-8); terminated = 1; rate = 3'(rep);
            for (int i=0; i<384; i++) begin
                valid = 1;
                zi = {{`W_RK_SYM{1'b0}}, `W_RK_SYM'(symbols[i])};
                @(negedge clk);
                valid = 0;
                rate = rep == 1 ? 3'd4 : 3'd1;
                if (i != 383) repeat (20) @(negedge clk);
            end
            while (!checking) @(negedge clk);
            n = 17; payload = 16; terminated = 0;
            while (checking) @(negedge clk);
            if (nm != 384 || ns != 2*total || nb != total-8 || wraps == 0)
                $fatal(1, "Incomplete frame");
            $display("FRAME,%0d,%0d,%0d,%0d,%0d", rep, depth, nm, ns, nb);
        end
        if (soft_stalls == 0 || bit_stalls == 0) $fatal(1, "No stalls");
        $display("PASS,soft_stalls=%0d,bit_stalls=%0d", soft_stalls, bit_stalls);
        $finish;
    end
endmodule
