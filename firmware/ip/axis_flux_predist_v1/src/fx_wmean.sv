// r = n + w * (o - n), round half up. One DSP48E2, every register used, latency 4.
// n, o and r share one format; w is unsigned Q0.17 held in 18 signed bits.
`timescale 1ns / 1ps
`default_nettype none
(* use_dsp = "yes" *)
module fx_wmean (
    input  wire               clk,
    input  wire signed [24:0] n,
    input  wire signed [24:0] o,
    input  wire signed [17:0] w,
    output wire signed [24:0] r
);
    reg signed [24:0] n1 = 0, o1 = 0, n2 = 0;
    reg signed [17:0] w1 = 0, w2 = 0;
    reg signed [25:0] ad = 0;
    reg signed [43:0] m  = 0;
    reg signed [47:0] c  = 0;
    reg signed [47:0] p  = 0;
    always @(posedge clk) begin
        n1 <= n;  o1 <= o;  w1 <= w;  w2 <= w1;
        ad <= o1 - n1;      n2 <= n1;
        m  <= ad * w2;      c  <= $signed({n2, 17'h10000});
        p  <= m + c;
    end
    assign r = p[41:17];
endmodule
`default_nettype wire
