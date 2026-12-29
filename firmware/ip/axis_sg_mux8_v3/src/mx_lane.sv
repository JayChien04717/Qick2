// One output sample per clock: 16-stage multiply-add cascade (8 tones, cos and sin), window, rounding.
// Inputs of tone t arrive 2t (cos) and 2t+1 (sin) clocks later than those of tone 0.
`timescale 1ns / 1ps
`default_nettype none
module mx_lane #(parameter integer LANE = 0) (
    input  wire               clk,
    input  wire signed [19:0] c [0:7], s [0:7],
    input  wire        [7:0]  tc, ts,           // first clock that needs the new coefficient
    input  wire               cv,               // coefficient write bus and its registered copy
    input  wire        [2:0]  ct,
    input  wire        [3:0]  cl,
    input  wire signed [17:0] cc, cs,
    input  wire        [16:0] w,                // window, 16 fractional bits
    output reg  signed [15:0] y,
    output reg                sat
);
    genvar t;
    reg  [7:0] ce1 = 0;
    (* keep = "true" *) reg signed [17:0] cc_d = 0, cs_d = 0;
    wire signed [47:0] p [0:16];
    assign p[0] = 48'sd0;
    integer i;
    always @(posedge clk) begin
        cc_d <= cc;  cs_d <= cs;
        for (i = 0; i < 8; i = i + 1) ce1[i] <= cv && (cl == LANE) && (ct == i);
    end
    generate for (t = 0; t < 8; t = t + 1) begin : g
        // registers next to the DSPs: the four lanes of a group can be far apart
        (* keep = "true" *) reg signed [19:0] cl_r = 0, sl_r = 0;
        (* keep = "true" *) reg tc_r = 0, ts_r = 0;
        always @(posedge clk) begin cl_r <= c[t];  sl_r <= s[t];  tc_r <= tc[t];  ts_r <= ts[t]; end
        mx_mac #(.FIRST(t == 0)) u_c (.clk(clk), .a(cl_r), .t(tc_r), .b(cc_d), .ce1(ce1[t]), .pi(p[2*t]),   .p(p[2*t+1]));
        mx_mac #(.FIRST(0))      u_s (.clk(clk), .a(sl_r), .t(ts_r), .b(cs_d), .ce1(ce1[t]), .pi(p[2*t+1]), .p(p[2*t+2]));
    end endgenerate

    // 20 fractional bits after the cascade, 8 full-scale tones fit
    reg  signed [24:0] ta = 0;
    reg  signed [17:0] wb = 0;
    reg  signed [42:0] m = 0;
    (* use_dsp = "yes" *) reg signed [42:0] pw = 0;
    reg  signed [21:0] r = 0;
    wire signed [20:0] v = r[21:1];
    wire ovf = (v[20:15] != {6{v[15]}});
    initial begin y = 0;  sat = 0; end
    always @(posedge clk) begin
        ta  <= p[16][39:15];
        wb  <= {1'b0, w};
        m   <= ta * wb;
        pw  <= m;
        r   <= $signed(pw[41:20]) + 22'sd1;     // round half up
        y   <= ovf ? {v[20], {15{~v[20]}}} : v[15:0];
        sat <= ovf;
    end
endmodule

// p = pi + a * b. The coefficient is loaded into B1 while B2 is in use, and moves to B2 together with
// the first sample that needs it.
module mx_mac #(parameter integer FIRST = 0) (
    input  wire               clk,
    input  wire signed [19:0] a,
    input  wire               t,
    input  wire signed [17:0] b,
    input  wire               ce1,
    input  wire signed [47:0] pi,
    output wire signed [47:0] p
);
    reg signed [19:0] a1 = 0, a2 = 0;
    reg signed [17:0] b1 = 0, b2 = 0;
    reg signed [37:0] m = 0;
    reg ce2 = 0;
    (* use_dsp = "yes" *) reg signed [47:0] pr = 0;
    always @(posedge clk) begin
        ce2 <= t;
        a1  <= a;  a2 <= a1;
        if (ce1) b1 <= b;
        if (ce2) b2 <= b1;
        m   <= a2 * b2;
        if (FIRST) pr <= m;
        else       pr <= pi + m;
    end
    assign p = pr;
endmodule
`default_nettype wire
