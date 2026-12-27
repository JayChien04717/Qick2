// Plays converter samples into the stock 8-channel filter bank readout, with the channel and frequency registers of cfg.txt.
`timescale 1ns / 1ps
module tb_pfb;
    reg clk = 0, rstn = 0, tv = 0;  always #1.6 clk = ~clk;
    reg  [127:0] td = 0;  wire v;  wire [31:0] m [0:7];
    reg  [15:0] id [0:7];  reg [31:0] p [0:7];
    pfb_readout #(.N(64), .L(4)) dut (.aresetn(rstn), .aclk(clk), .s_axis_tvalid(tv), .s_axis_tdata(td), .m_axis_tvalid(v),
        .m0_axis_tdata(m[0]), .m1_axis_tdata(m[1]), .m2_axis_tdata(m[2]), .m3_axis_tdata(m[3]),
        .m4_axis_tdata(m[4]), .m5_axis_tdata(m[5]), .m6_axis_tdata(m[6]), .m7_axis_tdata(m[7]),
        .ID0_REG(id[0]), .ID1_REG(id[1]), .ID2_REG(id[2]), .ID3_REG(id[3]), .ID4_REG(id[4]), .ID5_REG(id[5]), .ID6_REG(id[6]), .ID7_REG(id[7]),
        .PINC0_REG(p[0]), .PINC1_REG(p[1]), .PINC2_REG(p[2]), .PINC3_REG(p[3]), .PINC4_REG(p[4]), .PINC5_REG(p[5]), .PINC6_REG(p[6]), .PINC7_REG(p[7]),
        .POFF0_REG(0), .POFF1_REG(0), .POFF2_REG(0), .POFF3_REG(0), .POFF4_REG(0), .POFF5_REG(0), .POFF6_REG(0), .POFF7_REG(0));
    integer f, h, i, r;  reg [31:0] a, b;  reg [127:0] w;
    initial begin
        f = $fopen("cfg.txt", "r");
        for (i = 0; i < 8; i = i + 1) begin r = $fscanf(f, "%h %h", a, b);  id[i] = a[15:0];  p[i] = b; end
        $fclose(f);  f = $fopen("in.txt", "r");  h = $fopen("out.txt", "w");
        repeat (50) @(negedge clk);  rstn = 1;  repeat (50) @(negedge clk);
        while ($fscanf(f, "%h", w) == 1) begin
            td = w;  tv = 1;  @(negedge clk);
            if (v === 1) $fdisplay(h, "%h", {m[7], m[6], m[5], m[4], m[3], m[2], m[1], m[0]});
        end
        $fclose(h);  $display("TB_DONE");  $finish;
    end
endmodule
