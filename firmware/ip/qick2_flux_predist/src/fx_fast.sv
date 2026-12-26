// Fast pole: exact s[n] on each of the 8 lanes.
// Weighted running means inside the block (12 DSP) + state loop (3 DSP) + merge (8 DSP).
// x at clock t gives s at clock t + 28.
`timescale 1ns / 1ps
`default_nettype none
module fx_fast (
    input  wire               clk,
    input  wire               clr,
    input  wire signed [24:0] x   [0:7],
    input  wire signed [17:0] w11, w21, w22,
    input  wire signed [17:0] w4  [0:3],
    input  wire signed [17:0] a   [0:7],
    input  wire signed [17:0] la1, la2, g,
    input  wire        [3:0]  e,
    output wire signed [24:0] s   [0:7]
);
    wire signed [24:0] l1 [0:7], l2 [0:7], l3 [0:7], l3d [0:7], st;
    genvar j;
    generate for (j = 0; j < 8; j = j + 1) begin : lane
        if (j % 2 == 1) fx_wmean        u1 (.clk(clk), .n(x[j]), .o(x[j-1]), .w(w11), .r(l1[j]));
        else            fx_dly #(25, 4) u1 (.clk(clk), .d(x[j]), .q(l1[j]));
        if (j % 4 >= 2) fx_wmean        u2 (.clk(clk), .n(l1[j]), .o(l1[(j/4)*4+1]), .w((j % 4 == 2) ? w21 : w22), .r(l2[j]));
        else            fx_dly #(25, 4) u2 (.clk(clk), .d(l1[j]), .q(l2[j]));
        if (j >= 4)     fx_wmean        u3 (.clk(clk), .n(l2[j]), .o(l2[3]), .w(w4[j%4]), .r(l3[j]));
        else            fx_dly #(25, 4) u3 (.clk(clk), .d(l2[j]), .q(l3[j]));
        fx_dly #(25, 12) u4 (.clk(clk), .d(l3[j]), .q(l3d[j]));
        fx_wmean         u5 (.clk(clk), .n(l3d[j]), .o(st), .w(a[j]), .r(s[j]));   // st = S[m-1] here
    end endgenerate
    fx_state u_state (.clk(clk), .clr(clr), .u(l3[7]), .la1(la1), .la2(la2), .g(g), .e(e), .s(st));
endmodule
`default_nettype wire
