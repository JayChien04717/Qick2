// 32-bit phase -> cos and sin, 20 bit signed with 18 fractional bits, 9 clocks.
// Quarter-wave table of 1024 points plus a first-order correction: 1 RAMB18 and 2 DSP.
`timescale 1ns / 1ps
`default_nettype none
module mx_sincos (
    input  wire               clk,
    input  wire        [31:0] ph,
    output reg  signed [19:0] co, si
);
    reg [31:0] ph1 = 0;
    wire [17:0] cr, sr;
    reg  [17:0] c3 = 0, s3 = 0;
    mx_rom u_rom (.clk(clk), .k(ph1[29:20]), .c(cr), .s(sr));

    // distance to the table point times pi/2: r * 201 / 16
    reg signed [13:0] r1 = 0;
    reg signed [21:0] pa2 = 0, pb2 = 0, d2 = 0, d3 = 0;
    wire [1:0] q6;
    mx_dly #(.W(2), .N(6)) u_q (.clk(clk), .d(ph1[31:30]), .q(q6));

    wire signed [47:0] pc, ps;
    mx_corr #(.SUB(1)) u_c (.clk(clk), .a(s3), .b(d3[21:4]), .c(c3), .p(pc));
    mx_corr #(.SUB(0)) u_s (.clk(clk), .a(c3), .b(d3[21:4]), .c(s3), .p(ps));
    wire signed [19:0] c6 = pc[46:27], s6 = ps[46:27];
    reg  signed [19:0] x7 = 0, y7 = 0;
    reg  nx7 = 0, ny7 = 0;
    initial begin co = 0;  si = 0; end
    always @(posedge clk) begin
        ph1 <= ph;
        r1  <= {~ph[19], ph[18:6]};
        pa2 <= (22'(r1) <<< 7) + (22'(r1) <<< 6);
        pb2 <= (22'(r1) <<< 3) + 22'(r1);
        d2  <= pa2 + pb2;
        d3  <= d2;  c3 <= cr;  s3 <= sr;
        x7  <= q6[0] ? s6 : c6;
        y7  <= q6[0] ? c6 : s6;
        nx7 <= q6[0] ^ q6[1];
        ny7 <= q6[1];
        co  <= nx7 ? -x7 : x7;
        si  <= ny7 ? -y7 : y7;
    end
endmodule

// p = c * 2**27 + 2**26 -/+ a * b, 3 clocks, one DSP.
module mx_corr #(parameter integer SUB = 0) (
    input  wire               clk,
    input  wire        [17:0] a, c,
    input  wire signed [17:0] b,
    output wire signed [47:0] p
);
    reg signed [18:0] ar = 0;
    reg signed [17:0] br = 0;
    reg        [17:0] c1 = 0;
    reg signed [47:0] cr = 0;
    reg signed [36:0] m = 0;
    (* use_dsp = "yes" *) reg signed [47:0] pr = 0;
    always @(posedge clk) begin
        ar <= {1'b0, a};  br <= b;  c1 <= c;
        m  <= ar * br;    cr <= {3'b000, c1, 1'b1, 26'd0};
        if (SUB) pr <= cr - m;
        else     pr <= cr + m;
    end
    assign p = pr;
endmodule
`default_nettype wire
