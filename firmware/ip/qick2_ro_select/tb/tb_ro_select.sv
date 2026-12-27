// Self-checking test of qick2_ro_select. Every sample carries its source, channel and a counter, so lost, repeated,
// swapped or mixed samples are all visible. tb_cfg.vh sets the half periods of the two sample
// clocks in ps, and DIV: the sources deliver one sample every DIV clocks, like axis_pfb_readout_v4 (DIV = 8).
`timescale 1ps / 1ps
`include "tb_cfg.vh"
module tb_ro_select;
    localparam HA = `TB_HA, HB = `TB_HB, LOSS = `TB_LOSS, DIV = `TB_DIV;
    reg axi = 0, ca = 0, cb = 0, rstn = 0;
    always #5000 axi = ~axi;
    always #HA ca = ~ca;
    always #HB cb = ~cb;
    reg  [5:0] awaddr = 0, araddr = 0;  reg [31:0] wdata = 0;  reg awv = 0, wv = 0, arv = 0;
    wire awr, wrr, bv, arr, rv;  wire [31:0] rdata;
    reg  va = 0, vb = 0;  reg [23:0] na = 0, nb = 0;
    wire [7:0] mv;  wire [31:0] md [0:7];
    function [31:0] w(input src, input [2:0] ch, input [23:0] n);  w = {4'hA ^ {4{src}}, 1'b0, ch, n};  endfunction
    integer da = 0, db = 0;
    always @(posedge ca) begin da <= (da + 1) % DIV;  va <= #1 rstn && da == 0;  if (va) na <= #1 na + 1; end
    always @(posedge cb) begin db <= (db + 1) % DIV;  vb <= #1 rstn && db == 0;  if (vb) nb <= #1 nb + 1; end
`define C(k) .sa``k``_axis_tvalid(va), .sa``k``_axis_tdata(w(1, k, na)), .sb``k``_axis_tvalid(vb), .sb``k``_axis_tdata(w(0, k, nb)), \
             .m``k``_axis_tvalid(mv[k]), .m``k``_axis_tdata(md[k])
    qick2_ro_select dut (.s_axi_aclk(axi), .s_axi_aresetn(rstn), .s_axi_awaddr(awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(awv),
        .s_axi_awready(awr), .s_axi_wdata(wdata), .s_axi_wstrb(4'hf), .s_axi_wvalid(wv), .s_axi_wready(wrr), .s_axi_bresp(), .s_axi_bvalid(bv),
        .s_axi_bready(1'b1), .s_axi_araddr(araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(arv), .s_axi_arready(arr), .s_axi_rdata(rdata),
        .s_axi_rresp(), .s_axi_rvalid(rv), .s_axi_rready(1'b1), .a_aclk(ca), .a_aresetn(rstn), .aclk(cb), .aresetn(rstn),
        `C(0), `C(1), `C(2), `C(3), `C(4), `C(5), `C(6), `C(7));

    reg check = 0;
    integer bad = 0, seen [0:7], gaps [0:7], k;
    reg [7:0] sel = 0;  reg [7:0] started = 0;  reg [23:0] last [0:7];
    always @(posedge cb) for (k = 0; k < 8; k = k + 1) begin
        if (!check) begin started[k] = 0;  seen[k] = 0;  gaps[k] = 0; end
        else if (mv[k]) begin
            if (md[k][31:24] !== {4'hA ^ {4{sel[k]}}, 1'b0, k[2:0]}) begin bad = bad + 1; if (bad < 9) $display("BAD ch %0d source %h", k, md[k]); end
            if (started[k] && md[k][23:0] !== last[k] + 24'd1) begin
                if (!LOSS) begin bad = bad + 1;  if (bad < 9) $display("BAD ch %0d jump %h -> %h", k, last[k], md[k]); end
            end
            started[k] = 1;  last[k] = md[k][23:0];  seen[k] = seen[k] + 1;
        end else gaps[k] = gaps[k] + 1;
    end
    task wr(input [5:0] a, input [31:0] d); begin
        @(posedge axi); #100 awaddr = a << 2;  wdata = d;  awv = 1;  wv = 1;
        @(posedge axi); while (!awr) @(posedge axi);  #100 awv = 0;  wv = 0;  repeat (3) @(posedge axi); end endtask
    task rd(input [5:0] a, input [31:0] want); begin
        @(posedge axi); #100 araddr = a << 2;  arv = 1;  @(posedge axi); while (!arr) @(posedge axi);  #100 arv = 0;
        while (!rv) @(posedge axi);  if (rdata !== want) begin bad = bad + 1;  $display("BAD read %0d: %h, expected %h", a, rdata, want); end
        @(posedge axi); end endtask
    integer t;  real r;
    initial begin
        repeat (20) @(posedge axi);  rstn = 1;  repeat (60) @(posedge axi);
        rd(2, 32'h524F5301);  rd(0, 0);  wr(1, 0);  repeat (20) @(posedge axi);  rd(1, LOSS ? 3 : 2);
        for (t = 0; t < 24; t = t + 1) begin
            check = 0;  sel = t < 8 ? 1 << t : t == 8 ? 8'hff : t == 9 ? 0 : $random;
            wr(0, sel);  rd(0, sel);  repeat (10) @(posedge axi);  @(negedge cb) check = 1;
            repeat (4000) @(posedge cb);
            for (k = 0; k < 8; k = k + 1) begin
                r = (sel[k] && !LOSS ? 4000.0 * HB / HA : 4000.0) / DIV;
                if (seen[k] < r - 4 || seen[k] > r + 4) begin bad = bad + 1;  $display("BAD ch %0d: %0d samples, expected %f", k, seen[k], r); end
            end
        end
        rd(1, LOSS ? 3 : 2);
        $display("%s: A %0.2f MHz, B %0.2f MHz, 24 settings, %0d errors", bad ? "FAIL" : "PASS", 5.0e5 / HA, 5.0e5 / HB, bad);  $finish;
    end
endmodule
