`include "link_width_pkg.svh"

// Streaming receiver on the 64x chip clock. The ADC supplies a sample every
// 16 clocks after startup. Gain decisions drive the external analog VGA.
module rx_top #(
    parameter integer SEARCH_PERIOD_FRAMES = 1
) (
    input  logic clk,
    input  logic rst,
    input  logic sample_strobe,
    input  logic signed [`W_ADC_OUT-1:0] adc_i, adc_q,
    output logic sample_ready,
    input  logic agc_freeze,
    output logic signed [6:0] gain_idx,
    output logic gain_valid,

    input  logic [47:0] cfg_init_sys_chip,
    input  logic [14:0] cfg_init_pn_phase, cfg_init_frame_offset,
    output logic [47:0] sys_chip_count,
    output logic [14:0] pn_phase, frame_offset_chips,
    input  logic search_enable,
    input  logic [5:0] cfg_search_win_start,
    input  logic [6:0] cfg_search_win_len,
    output logic window_error,
    input  logic [127:0] cfg_pilot_walsh, cfg_traffic_walsh,
    input  logic [2:0] cfg_rate_rep,
    input  logic [7:0] cfg_n_total, cfg_n_payload,
    input  logic cfg_terminated,

    output logic bit_valid,
    input  logic bit_ready,
    output logic bit_out,
    output logic frame_done
);
    localparam integer FRAME_CHIPS = 24576;
    localparam integer FRAME_SYMBOLS = 384;
    localparam logic [5:0] SEARCH_LOOKAHEAD = 6'd63;
    localparam logic [6:0] FINGER_LOOKAHEAD = 7'd79;

    logic cfg_load, pn_ready, pn_i_neg, pn_q_neg;
    logic finger_pn_valid, finger_pn_i_neg, finger_pn_q_neg;
    logic mf_ready, mf_valid, aligned_strobe, sample_accept;
    logic signed [`W_MF_OUT-1:0] mf_i, mf_q, search_i, search_q, finger_i, finger_q;
    logic [6:0] search_age, finger_age;

    logic [5:0] startup_samples;
    logic [1:0] sample_phase;
    logic chip_strobe, finger_strobe, finger_frame_start;
    logic [14:0] chip_index;

    logic decision_valid;
    logic [1:0] finger_active, finger_changed, frame_finger_active;
    logic [5:0] finger_delay_0, finger_delay_1, frame_delay_0, frame_delay_1;
    logic [15:0] segment_0, segment_1;
    logic mf_finger;

    // These registers carry the frame settings across the four-chip and
    // 63-symbol delays. Walsh codes only travel as far as the finger input.
    logic [19:0] search_frame_cfg, finger_frame_cfg, aligned_frame_cfg;
    logic [127:0] search_pilot_walsh, search_traffic_walsh;
    logic [127:0] frame_pilot_walsh, frame_traffic_walsh;
    logic [8:0] aligned_index;
    logic [2:0] finger_rate, aligned_rate;
    logic [7:0] vit_total, vit_payload;
    logic vit_terminated;

    logic sym_valid, aligned_valid;
    logic [1:0] sym_active, aligned_active;
    logic [31:0] sym_segment;
    logic [2*`W_PIL_SYM-1:0] pilot_i, pilot_q;
    logic [2*`W_RK_SYM-1:0] traffic_i, traffic_q, aligned_i, aligned_q;
    logic [2*`W_PIL_HHAT-1:0] hhat_i, hhat_q;

    logic mrc_valid, viterbi_start, viterbi_ready, frame_any_active, payload_active;
    logic soft_valid, soft_ready, soft_code_valid, decoded_bit;
    logic signed [`W_RK_SOFT-1:0] mrc_soft, soft_out;
    logic [`VIT_Q-1:0] soft_code;

    // Index zero sees aligned sample 63. Subsequent chip strobes track each
    // fourth aligned sample. Both finger reads complete before the next write.
    assign chip_strobe = aligned_strobe && startup_samples == SEARCH_LOOKAHEAD &&
                         sample_phase == 2'd0;
    assign finger_strobe = chip_strobe && finger_pn_valid;
    assign finger_frame_start = finger_strobe && chip_index == 15'd4;
    assign finger_age = FINGER_LOOKAHEAD - {1'b0, mf_finger ? frame_delay_1 : frame_delay_0};
    assign sample_ready = !rst && !cfg_load && pn_ready && mf_ready;
    assign sample_accept = sample_strobe && sample_ready;

    assign finger_rate = finger_frame_start ? search_frame_cfg[19:17] : finger_frame_cfg[19:17];
    assign aligned_rate = aligned_index == 0 ? finger_frame_cfg[19:17] : aligned_frame_cfg[19:17];
    assign {vit_total, vit_payload, vit_terminated} = aligned_frame_cfg[16:0];
    assign bit_out = payload_active && decoded_bit;

    always_ff @(posedge clk) begin
        if (rst) begin
            cfg_load <= 1'b1;
            startup_samples <= '0;
            sample_phase <= '0;
            chip_index <= '0;
            segment_0 <= '0;
            segment_1 <= '0;
            frame_finger_active <= '0;
            frame_delay_0 <= '0;
            frame_delay_1 <= '0;
            search_frame_cfg <= '0;
            search_pilot_walsh <= '0;
            search_traffic_walsh <= '0;
            frame_pilot_walsh <= '0;
            frame_traffic_walsh <= '0;
            finger_frame_cfg <= '0;
            aligned_frame_cfg <= '0;
            aligned_index <= '0;
            payload_active <= 1'b0;
        end else begin
            cfg_load <= 1'b0;
            if (aligned_strobe) begin
                if (startup_samples != SEARCH_LOOKAHEAD)
                    startup_samples <= startup_samples + 1'b1;
                else
                    sample_phase <= sample_phase + 1'b1;
            end
            if (chip_strobe) begin
                chip_index <= (chip_index == 15'(FRAME_CHIPS - 1)) ? 15'd0 : chip_index + 1'b1;
                if (chip_index == 0) begin
                    search_frame_cfg <= {cfg_rate_rep, cfg_n_total, cfg_n_payload, cfg_terminated};
                    search_pilot_walsh <= cfg_pilot_walsh;
                    search_traffic_walsh <= cfg_traffic_walsh;
                end
            end
            if (decision_valid) begin
                segment_0 <= segment_0 + {15'd0, finger_changed[0]};
                segment_1 <= segment_1 + {15'd0, finger_changed[1]};
            end
            // A Searcher result can arrive before the last four chips of the
            // old finger frame. Publish the new assignment at the finger boundary.
            if (finger_frame_start) begin
                frame_finger_active <= finger_active;
                frame_delay_0 <= finger_delay_0;
                frame_delay_1 <= finger_delay_1;
                finger_frame_cfg <= search_frame_cfg;
                frame_pilot_walsh <= search_pilot_walsh;
                frame_traffic_walsh <= search_traffic_walsh;
            end
            if (aligned_valid) begin
                if (aligned_index == 0)
                    aligned_frame_cfg <= finger_frame_cfg;
                aligned_index <= (aligned_index == 9'(FRAME_SYMBOLS - 1)) ? 9'd0 : aligned_index + 1'b1;
            end
            if (viterbi_start && viterbi_ready)
                payload_active <= frame_any_active;
        end
    end

    rx_pn_gen u_pn (
        .clk(clk), .rst(rst), .cfg_load(cfg_load), .cfg_init_sys_chip(cfg_init_sys_chip),
        .cfg_init_pn_phase(cfg_init_pn_phase), .cfg_init_frame_offset(cfg_init_frame_offset),
        .chip_strobe(chip_strobe), .ready(pn_ready), .sys_chip_count(sys_chip_count),
        .pn_phase(pn_phase), .frame_offset_chips(frame_offset_chips),
        .pn_i_neg(pn_i_neg), .pn_q_neg(pn_q_neg), .finger_pn_valid(finger_pn_valid),
        .finger_pn_i_neg(finger_pn_i_neg), .finger_pn_q_neg(finger_pn_q_neg)
    );

    rx_agc u_agc (
        .clk(clk), .rst(rst), .sample_strobe(sample_accept), .adc_i(adc_i), .adc_q(adc_q),
        .freeze(agc_freeze), .gain_idx(gain_idx), .gain_valid(gain_valid)
    );

    rx_mf u_mf (
        .clk(clk), .rst(rst), .sample_strobe(sample_accept), .adc_i(adc_i), .adc_q(adc_q),
        .sample_ready(mf_ready), .mf_valid(mf_valid), .mf_i(mf_i), .mf_q(mf_q)
    );

    rx_delay_buf #(.PIPE_FINGER(1), .PIPE_SEARCH(1)) u_delay (
        .clk(clk), .rst(rst), .mf_valid(mf_valid), .mf_i(mf_i), .mf_q(mf_q),
        .aligned_strobe(aligned_strobe), .search_age(search_age), .search_valid(),
        .search_i(search_i), .search_q(search_q), .finger_age(finger_age),
        .finger_valid(), .finger_i(finger_i), .finger_q(finger_q)
    );

    rx_searcher #(.PIPE_SEARCH(1), .SEARCH_PERIOD_FRAMES(SEARCH_PERIOD_FRAMES)
`ifdef SEARCH_COH_LOG2
                  , .FRAME_CHIPS(FRAME_CHIPS)
`endif
    ) u_search (
        .clk(clk), .rst(rst), .search_enable(search_enable),
        .cfg_search_win_start(cfg_search_win_start), .cfg_search_win_len(cfg_search_win_len),
        .cfg_max_delay(SEARCH_LOOKAHEAD), .srch_chip_valid(chip_strobe), .srch_chip_idx(chip_index),
        .aligned_strobe(aligned_strobe), .pn_i_bit(pn_i_neg), .pn_q_bit(pn_q_neg),
        .search_age(search_age), .search_i(search_i), .search_q(search_q),
        .decision_valid(decision_valid), .window_error(window_error),
        .finger_active(finger_active), .finger_changed(finger_changed),
        .finger_delay_0(finger_delay_0), .finger_delay_1(finger_delay_1),
        .energy_valid(), .energy_delay(), .inst_energy(), .avg_energy(),
        .peak_delay_0(), .peak_delay_1(), .floor_sum(), .floor_count()
    );

    rx_fingers u_fingers (
        .clk(clk), .rst(rst), .chip_strobe(finger_strobe), .mf_i(finger_i), .mf_q(finger_q),
        .mf_finger(mf_finger), .pn_i_neg(finger_pn_i_neg), .pn_q_neg(finger_pn_q_neg),
        .finger_active(finger_frame_start ? finger_active : frame_finger_active),
        .finger_segment({segment_1, segment_0}),
        .cfg_pilot_walsh(finger_frame_start ? search_pilot_walsh : frame_pilot_walsh),
        .cfg_traffic_walsh(finger_frame_start ? search_traffic_walsh : frame_traffic_walsh),
        .cfg_rate_rep(finger_rate), .sym_valid(sym_valid), .sym_active(sym_active),
        .sym_segment(sym_segment), .pilot_i(pilot_i), .pilot_q(pilot_q),
        .traffic_i(traffic_i), .traffic_q(traffic_q)
    );

`ifdef LINK_SRAM22
    localparam bit USE_SHARED_RAKE_SRAM =
        (`W_PIL_SYM <= 6) && ((2 * `W_RK_SYM + 1) <= 16) && (`W_RK_SOFT <= 5);
    logic ma_sram_ce, ma_sram_we;
    logic [3:0] ma_sram_wmask;
    logic [7:0] ma_sram_addr;
    logic [31:0] ma_sram_din;
    logic mrc_sram_ce, mrc_sram_we;
    logic [3:0] mrc_sram_wmask;
    logic [7:0] mrc_sram_addr;
    logic [31:0] mrc_sram_din;
    logic [31:0] rake_sram_dout;

    if (USE_SHARED_RAKE_SRAM) begin : gen_shared_rake_sram
        sram22_256x32m4w8 u_rake_sram (
            .clk(clk), .rstb(1'b1),
            .ce(!rst && (ma_sram_ce || mrc_sram_ce)),
            .we(ma_sram_ce ? ma_sram_we : mrc_sram_we),
            .wmask(ma_sram_ce ? ma_sram_wmask : mrc_sram_wmask),
            .addr(ma_sram_ce ? ma_sram_addr : mrc_sram_addr),
            .din(ma_sram_ce ? ma_sram_din : mrc_sram_din),
            .dout(rake_sram_dout)
        );
    end else begin : gen_no_shared_rake_sram
        assign rake_sram_dout = 32'd0;
    end
`endif

    rx_pilot_ma u_ma (
        .clk(clk), .rst(rst), .sym_valid(sym_valid), .sym_active(sym_active),
        .sym_segment(sym_segment), .pilot_i(pilot_i), .pilot_q(pilot_q),
        .traffic_i(traffic_i), .traffic_q(traffic_q), .aligned_valid(aligned_valid),
        .aligned_active(aligned_active), .hhat_i(hhat_i), .hhat_q(hhat_q),
        .aligned_i(aligned_i), .aligned_q(aligned_q)
`ifdef LINK_SRAM22
        ,
        .sram_ce(ma_sram_ce), .sram_we(ma_sram_we), .sram_wmask(ma_sram_wmask),
        .sram_addr(ma_sram_addr), .sram_din(ma_sram_din), .sram_dout(rake_sram_dout)
`endif
    );

    rx_mrc_deint u_mrc (
        .clk(clk), .rst(rst), .aligned_valid(aligned_valid), .aligned_active(aligned_active),
        .hhat_i(hhat_i), .hhat_q(hhat_q), .aligned_i(aligned_i), .aligned_q(aligned_q),
        .cfg_rate_rep(aligned_rate), .mrc_valid(mrc_valid), .mrc_soft(mrc_soft),
        .frame_start(viterbi_start), .frame_ready(viterbi_ready), .frame_any_active(frame_any_active),
        .soft_valid(soft_valid), .soft_ready(soft_ready), .soft_out(soft_out)
`ifdef LINK_SRAM22
        ,
        .sram_ce(mrc_sram_ce), .sram_we(mrc_sram_we), .sram_wmask(mrc_sram_wmask),
        .sram_addr(mrc_sram_addr), .sram_din(mrc_sram_din),
        .sram_grant(!ma_sram_ce), .sram_dout(rake_sram_dout)
`endif
    );

    rx_viterbi u_viterbi (
        .clk(clk), .rst_n(!rst), .frame_start(viterbi_start), .frame_ready(viterbi_ready),
        .cfg_n_total(vit_total), .cfg_n_payload(vit_payload), .cfg_terminated(vit_terminated),
        .soft_valid(soft_valid), .soft_ready(soft_ready), .soft_in(soft_out),
        .soft_code_valid(soft_code_valid), .soft_code(soft_code), .bit_valid(bit_valid),
        .bit_ready(bit_ready), .bit_out(decoded_bit), .frame_done(frame_done)
    );
endmodule
