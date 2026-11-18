`include "cdma_widths.svh"
`include "cdma_rx_widths.svh"

// One channel batch at a time. The MF batch store and fixed PN ROM are
// synchronous external memories. Sample address zero is the first MF output
// after removal of the combined 47-sample group delay.
module cdma_receiver (
    input wire clk, rst, frame_start, input_valid, input_last,
    output wire input_ready,
    input wire signed [`CDMA_ADC_IN_W-1:0] input_re, input_im,
    input wire coeff_we, input wire [5:0] coeff_addr,
    input wire signed [`CDMA_MF_COEF_W-1:0] coeff_value,
    output wire mem_we, output wire [18:0] mem_waddr,
    output wire signed [`CDMA_MF_OUT_W-1:0] mem_wre, mem_wim,
    output wire mem_re, output wire [18:0] mem_raddr,
    output wire [14:0] pn_addr,
    input wire signed [`CDMA_MF_OUT_W-1:0] mem_rre, mem_rim,
    input wire pn_negative_re, pn_negative_im,
    output wire soft_valid, soft_ready, output wire signed [`CDMA_SOFT_W-1:0] soft_value,
    output wire output_valid, input wire output_ready,
    output wire decoded_bit, batch_done
);
    wire mf_last, frontend_ready, decode_frame_done;
    reg [18:0] write_address;
    reg decoding, start_backend;
    reg [1:0] frame_count;
    wire [16:0] chip_index;
    assign pn_addr = chip_index[14:0];
    assign mem_waddr = write_address;
    assign input_ready = frontend_ready && !decoding;
    assign batch_done = output_valid && output_ready && decode_frame_done && frame_count == 3;
    always @(posedge clk) begin
        if (rst) begin
            start_backend <= 0;
            decoding <= 0;
            write_address <= 0;
            frame_count <= 0;
        end else begin
            start_backend <= mem_we && mf_last;
            if (input_ready && input_valid && input_last) decoding <= 1;
            if (mem_we) write_address <= mf_last ? 19'd0 : write_address + 1'b1;
            if (output_valid && output_ready && decode_frame_done)
                frame_count <= frame_count + 1'b1;
            if (batch_done) decoding <= 0;
        end
    end
    cdma_rx_frontend frontend (
        .clk(clk), .rst(rst), .frame_start(frame_start && !decoding),
        .input_valid(input_valid && !decoding), .input_ready(frontend_ready), .input_last(input_last),
        .input_re(input_re), .input_im(input_im), .coeff_we(coeff_we), .coeff_addr(coeff_addr),
        .coeff_value(coeff_value), .output_valid(mem_we), .output_start(), .output_last(mf_last),
        .output_re(mem_wre), .output_im(mem_wim)
    );
    cdma_rx_batch #(.SAMPLE_W(`CDMA_MF_OUT_W), .SAMPLE_F(`CDMA_MF_OUT_F)) backend (
        .clk(clk), .rst(rst), .start(start_backend), .rd_valid(mem_re),
        .rd_sample_addr(mem_raddr), .rd_chip_addr(chip_index), .rd_sample_re(mem_rre),
        .rd_sample_im(mem_rim), .rd_pn_negative_re(pn_negative_re),
        .rd_pn_negative_im(!pn_negative_im), .soft_ready(soft_ready),
        .soft_valid(soft_valid), .soft_out(soft_value)
    );
    cdma_traffic_decoder traffic (
        .clk(clk), .rst(rst), .soft_valid(soft_valid), .soft_ready(soft_ready),
        .soft_value(soft_value), .output_valid(output_valid), .output_ready(output_ready),
        .decoded_bit(decoded_bit), .frame_done(decode_frame_done)
    );
endmodule
