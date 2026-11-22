`include "link_width_pkg.svh"

// Trim the Tx/Rx pulse group delay once, then retain 96 aligned MF samples.
module rx_delay_buf (
    input  logic                             clk,
    input  logic                             rst,
    input  logic                             mf_valid,
    input  logic signed [`W_MF_OUT-1:0]      mf_i,
    input  logic signed [`W_MF_OUT-1:0]      mf_q,
    output logic                             aligned_strobe,

    input  logic [6:0]                       search_age,
    output logic                             search_valid,
    output logic signed [`W_MF_OUT-1:0]      search_i,
    output logic signed [`W_MF_OUT-1:0]      search_q,

    input  logic [6:0]                       finger_age,
    output logic                             finger_valid,
    output logic signed [`W_MF_OUT-1:0]      finger_i,
    output logic signed [`W_MF_OUT-1:0]      finger_q
);
    localparam integer SAMPLE_W = 2 * `W_MF_OUT;
    localparam logic [6:0] DEPTH = 7'd96;
    localparam logic [5:0] WARMUP = 6'd47;

    logic [SAMPLE_W-1:0] rx_delay_ram [0:95];
    logic [5:0] trim_left;
    logic [6:0] write_index, newest_index, stored_count;

    function automatic [6:0] index_at_age(input logic [6:0] newest, input logic [6:0] age);
        index_at_age = (newest >= age) ? newest - age : newest + DEPTH - age;
    endfunction

    assign search_valid = search_age < stored_count;
    assign finger_valid = finger_age < stored_count;
    assign {search_i, search_q} = search_valid ? rx_delay_ram[index_at_age(newest_index, search_age)] : '0;
    assign {finger_i, finger_q} = finger_valid ? rx_delay_ram[index_at_age(newest_index, finger_age)] : '0;

    always_ff @(posedge clk) begin
        if (rst) begin
            trim_left      <= WARMUP;
            write_index    <= '0;
            newest_index   <= '0;
            stored_count   <= '0;
            aligned_strobe <= 1'b0;
        end else begin
            aligned_strobe <= 1'b0;
            if (mf_valid) begin
                if (trim_left != 0) begin
                    trim_left <= trim_left - 1'b1;
                end else begin
                    rx_delay_ram[write_index] <= {mf_i, mf_q};
                    newest_index <= write_index;
                    write_index <= (write_index == DEPTH - 1'b1) ? '0 : write_index + 1'b1;
                    if (stored_count < DEPTH)
                        stored_count <= stored_count + 1'b1;
                    aligned_strobe <= 1'b1;
                end
            end
        end
    end
endmodule
