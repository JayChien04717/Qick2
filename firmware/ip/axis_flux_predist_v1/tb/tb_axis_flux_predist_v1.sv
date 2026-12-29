// Plays a stimulus file into the IP and dumps x and y on every fabric clock.
// The bit-exact comparison is done by run_test.py.
`timescale 1ns / 1ps
`include "tb_cfg.vh"
module tb_axis_flux_predist_v1;
    parameter integer N_FAST = `TB_N_FAST, N_SLOW = `TB_N_SLOW;
    reg axi_clk = 0, clk = 0, rstn = 0, run = 1;
    always #5 axi_clk = ~axi_clk;
    always #2.0345 if (run) clk = ~clk;

    reg  [8:0] awaddr = 0, araddr = 0;  reg [31:0] wdata = 0;
    reg  awvalid = 0, wvalid = 0, arvalid = 0;
    wire awready, wready, bvalid, arready, rvalid;  wire [31:0] rdata;
    reg  [31:0] ed = 0;  reg ev = 0;  wire er;
    reg  [159:0] cd = 0;  reg cv = 0;  wire cr;
    wire [127:0] m;  wire mv;
    axis_flux_predist_v1 #(.N(`TB_N), .N_FAST(N_FAST), .N_SLOW(N_SLOW)) dut (
        .s_axi_aclk(axi_clk), .s_axi_aresetn(rstn), .s_axi_awaddr(awaddr), .s_axi_awprot(3'd0),
        .s_axi_awvalid(awvalid), .s_axi_awready(awready), .s_axi_wdata(wdata), .s_axi_wstrb(4'hf),
        .s_axi_wvalid(wvalid), .s_axi_wready(wready), .s_axi_bresp(), .s_axi_bvalid(bvalid), .s_axi_bready(1'b1),
        .s_axi_araddr(araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(), .s_axi_rvalid(rvalid), .s_axi_rready(1'b1),
        .s0_axis_aclk(axi_clk), .s0_axis_aresetn(rstn), .s0_axis_tdata(ed), .s0_axis_tvalid(ev), .s0_axis_tready(er),
        .aclk(clk), .aresetn(rstn), .s1_axis_tdata(cd), .s1_axis_tvalid(cv), .s1_axis_tready(cr),
        .m_axis_tdata(m), .m_axis_tvalid(mv), .m_axis_tready(1'b1));

    integer fi, fo, fe, r, n, k, phase = 0, w = 0, wmax = 0;
    reg [7:0] op;  reg [159:0] val;  reg [31:0] a;
    always @(posedge clk) if (rstn)
        $fwrite(fo, "%0d %b %h%h%h%h%h%h%h%h %h\n", phase, cv && cr, {3'b0, dut.u_core.x[7]}, {3'b0, dut.u_core.x[6]},
                {3'b0, dut.u_core.x[5]}, {3'b0, dut.u_core.x[4]}, {3'b0, dut.u_core.x[3]}, {3'b0, dut.u_core.x[2]},
                {3'b0, dut.u_core.x[1]}, {3'b0, dut.u_core.x[0]}, m);
    initial begin
        fi = $fopen("stim.txt", "r");  fo = $fopen("dump.txt", "w");
        repeat (20) @(posedge axi_clk);  rstn = 1;  repeat (60) @(posedge axi_clk);
        while (!$feof(fi)) begin
            r = $fscanf(fi, "%c %h %h\n", op, a, val);
            if (r == 3) case (op)
                "W": begin @(posedge axi_clk); #1 awaddr = a << 2;  wdata = val;  awvalid = 1;  wvalid = 1;
                           @(posedge axi_clk); while (!awready) @(posedge axi_clk);  #1 awvalid = 0;  wvalid = 0;  @(posedge axi_clk); end
                // the same without idle clocks, so it follows the previous write as closely as the bus allows
                "Q": begin awaddr = a << 2;  wdata = val;  awvalid = 1;  wvalid = 1;  w = 0;
                           @(negedge axi_clk); while (!awready) begin w = w + 1;  @(negedge axi_clk); end
                           if (w > wmax) wmax = w;  @(posedge axi_clk); #1 awvalid = 0;  wvalid = 0; end
                "Y": $display("DC %h expect %h %s", m[15:0], a[15:0], m[15:0] === a[15:0] ? "ok" : "BAD");
                "S": run = a[0];                                   // stop or restart the fabric clock
                "M": begin $display("WAIT longest %0d AXI clocks, limit %0d %s", wmax, a, wmax <= a ? "ok" : "BAD");  wmax = 0; end
                "R": begin @(posedge axi_clk); #1 araddr = a << 2;  arvalid = 1;  @(posedge axi_clk); while (!arready) @(posedge axi_clk);
                           #1 arvalid = 0;  while (!rvalid) @(posedge axi_clk);
                           $display("READ %0d %h expect %h %s", a, rdata, val[31:0], rdata === val[31:0] ? "ok" : "BAD");  @(posedge axi_clk); end
                "E": begin @(posedge axi_clk); #1 ed = val;  ev = 1;  @(posedge axi_clk); while (!er) @(posedge axi_clk);  #1 ev = 0; end
                "C": begin @(posedge clk); #0.5 cd = val;  cv = 1;  @(posedge clk); while (!cr) @(posedge clk);  #0.5 cv = 0; end
                "D": repeat (a) @(posedge clk);
                "P": begin @(posedge clk); #0.5 phase = a; end
            endcase
        end
        repeat (100) @(posedge clk);
        $display("TB_DONE");  $fclose(fo);  $finish;
    end
endmodule
