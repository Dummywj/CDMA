`include "cdma_widths.svh"
`include "cdma_rx_widths.svh"
module tb_receiver;
    localparam CHANNEL = 393311, SAMPLES = 393264;
    reg clk=0, rst=1;
    always #1 clk = !clk;
    reg [39:0] chan_re[CHANNEL], chan_im[CHANNEL];
    reg [`CDMA_MF_OUT_W-1:0] gold_re[SAMPLES], gold_im[SAMPLES], ram_re[SAMPLES], ram_im[SAMPLES];
    reg [`CDMA_SOFT_W-1:0] soft_gold[1536];
    reg bits[768];
    reg [1:0] pn[32768];
    reg [10:0] coeff[48];
    reg input_valid=0, input_last=0, frame_start=0, coeff_we=0, output_ready=0;
    reg [5:0] coeff_addr=0;
    reg [10:0] coeff_value=0;
    reg signed [39:0] input_re=0, input_im=0;
    wire input_ready, mem_we, mem_re, soft_valid, soft_ready, output_valid, decoded_bit, batch_done;
    wire [18:0] mem_waddr, mem_raddr;
    wire [14:0] pn_addr;
    wire signed [`CDMA_MF_OUT_W-1:0] mem_wre, mem_wim;
    reg signed [`CDMA_MF_OUT_W-1:0] mem_rre, mem_rim;
    reg pn_negative_re, pn_negative_im;
    wire signed [`CDMA_SOFT_W-1:0] soft_value;
    cdma_receiver dut(.*);
    string folder;
    integer sent=0, written=0, soft_count=0, decoded=0, cycles=0;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles>7000000) $fatal(1,"timeout sent=%d mf=%d soft=%d bits=%d",sent,written,soft_count,decoded);
        if (input_valid && input_ready) sent <= sent+1;
        if (mem_we) begin
            if (written>=SAMPLES || mem_waddr!==written || mem_wre!==gold_re[written] || mem_wim!==gold_im[written])
                $fatal(1,"MF[%0d] address=%0d RTL=%h,%h MATLAB=%h,%h",written,mem_waddr,mem_wre,mem_wim,gold_re[written],gold_im[written]);
            ram_re[mem_waddr] <= mem_wre;
            ram_im[mem_waddr] <= mem_wim;
            written <= written+1;
        end
        if (mem_re) begin
            if (mem_raddr>=SAMPLES) $fatal(1,"invalid MF address %d",mem_raddr);
            mem_rre <= ram_re[mem_raddr];
            mem_rim <= ram_im[mem_raddr];
            {pn_negative_re,pn_negative_im} <= pn[pn_addr];
        end
        if (soft_valid && soft_ready) begin
            if (soft_count>=1536 || soft_value!==soft_gold[soft_count])
                $fatal(1,"soft[%0d] RTL=%h MATLAB=%h",soft_count,soft_value,soft_gold[soft_count]);
            soft_count <= soft_count+1;
        end
        if (output_valid && output_ready) begin
            if (decoded>=768 || decoded_bit!==bits[decoded] || batch_done!==(decoded==767))
                $fatal(1,"decoded[%0d] RTL=%b MATLAB=%b batch_done=%b",decoded,decoded_bit,bits[decoded],batch_done);
            decoded <= decoded+1;
            if (batch_done) begin
                if (sent!=CHANNEL || written!=SAMPLES || soft_count!=1536) $fatal(1,"incomplete batch");
                $display("PASS %s channel=%0d MF_IQ=%0d soft=%0d decoded=%0d cycles=%0d",folder,sent,written,soft_count,decoded+1,cycles);
                $finish;
            end
        end
    end
    initial begin
        if (!$value$plusargs("VECTORS=%s",folder)) $fatal(1,"missing +VECTORS");
        $readmemh({folder,"/channel_re.hex"},chan_re);
        $readmemh({folder,"/channel_im.hex"},chan_im);
        $readmemh({folder,"/mf_re.hex"},gold_re);
        $readmemh({folder,"/mf_im.hex"},gold_im);
        $readmemh({folder,"/soft.hex"},soft_gold);
        $readmemh({folder,"/decoded.hex"},bits);
        $readmemh({folder,"/pn.hex"},pn);
        $readmemh({folder,"/coeff.hex"},coeff);
        repeat(3) @(negedge clk);
        rst=0;
        for(int i=0;i<48;i++) begin
            coeff_we=1; coeff_addr=i; coeff_value=coeff[i];
            @(negedge clk);
        end
        coeff_we=0;
        while (1) begin
            input_valid=sent<CHANNEL;
            frame_start=sent==0;
            input_last=sent==CHANNEL-1;
            if(input_valid) begin input_re=chan_re[sent]; input_im=chan_im[sent]; end
            output_ready=(cycles%11!=3);
            @(negedge clk);
        end
    end
endmodule
