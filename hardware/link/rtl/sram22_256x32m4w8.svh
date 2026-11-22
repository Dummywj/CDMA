`ifndef LINK_SRAM22_256X32M4W8_SVH
`define LINK_SRAM22_256X32M4W8_SVH
`ifndef LINK_SRAM22_EXTERNAL
`ifdef SYNTHESIS
(* blackbox *)
`endif
module sram22_256x32m4w8 (
    input  logic        clk, rstb, ce, we,
    input  logic [3:0]  wmask,
    input  logic [7:0]  addr,
    input  logic [31:0] din,
    output logic [31:0] dout
);
`ifndef SYNTHESIS
    // Port behavior from sram22_256x32m4w8/sram22_256x32m4w8.v at de0a9a7.
    logic [31:0] words [0:255];
    always_ff @(posedge clk) begin
        if (ce && rstb) begin
            if (we)
                for (int byte_idx = 0; byte_idx < 4; byte_idx++)
                    if (wmask[byte_idx])
                        words[addr][8*byte_idx +: 8] <= din[8*byte_idx +: 8];
            if (!we)
                dout <= words[addr];
        end
    end
`endif
endmodule
`endif
`endif
