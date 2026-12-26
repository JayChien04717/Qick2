// Pole state per block with a 4-block look-ahead:
//   u2[m] = wmean(u[m],  u[m-1],  la1)
//   u4[m] = wmean(u2[m], u2[m-2], la2)
//   S[m]  = S[m-4] + (u4[m] - trunc(S[m-4])) * g * 2^-e
// The averaging weights always sum to 1, so a constant input settles exactly on that input.
// u at clock t gives S (25 bits, 8 fractional) at clock t + 13. 3 DSP48E2.
`timescale 1ns / 1ps
`default_nettype none
module fx_state (
    input  wire               clk,
    input  wire               clr,      // holds the state at zero
    input  wire signed [24:0] u,
    input  wire signed [17:0] la1,
    input  wire signed [17:0] la2,
    input  wire signed [17:0] g,        // loop gain mantissa, unsigned Q0.17
    input  wire        [3:0]  e,        // extra right shift of the loop gain
    output wire signed [24:0] s
);
    wire signed [24:0] ud1, u2, u2d2, u4;
    fx_dly   #(25, 1) d_u  (.clk(clk), .d(u),  .q(ud1));
    fx_wmean          a_1  (.clk(clk), .n(u),  .o(ud1),  .w(la1), .r(u2));
    fx_dly   #(25, 2) d_u2 (.clk(clk), .d(u2), .q(u2d2));
    fx_wmean          a_2  (.clk(clk), .n(u2), .o(u2d2), .w(la2), .r(u4));

    (* use_dsp = "yes" *) reg signed [42:0] m = 0;
    (* use_dsp = "yes" *) reg signed [42:0] p = 0;
    reg signed [24:0] ud = 0;
    reg signed [25:0] ad = 0;
    reg signed [17:0] g1 = 0, g2 = 0;
    reg        [3:0]  e1 = 0;
    reg signed [47:0] st = 0, st1 = 0, st2 = 0, st3 = 0;
    (* equivalent_register_removal = "no" *) reg signed [24:0] sa = 0;   // copy of st inside the DSP
    wire signed [47:0] inc = $signed({p, 5'b0}) >>> e1;
    wire signed [47:0] nxt = st3 + inc;
    always @(posedge clk) begin
        ud <= u4;  g1 <= g;  g2 <= g1;  e1 <= e;
        ad <= ud - sa;
        m  <= ad * g2;
        p  <= m;
        st1 <= st;  st2 <= st1;  st3 <= st2;
        if (clr) begin st <= 0;   sa <= 0;           end
        else     begin st <= nxt; sa <= nxt[46:22];  end
    end
    assign s = st[46:22];
endmodule
`default_nettype wire
