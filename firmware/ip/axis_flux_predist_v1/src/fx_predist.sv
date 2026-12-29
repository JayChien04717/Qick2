// y = x + sum_i B_i * (x - s_i) + dc, 8 samples per clock.
// x (21 bit, 4 fractional) at clock t gives y (16 bit) at clock t + 35 + N_FAST.
`timescale 1ns / 1ps
`default_nettype none
module fx_predist #(
    parameter integer N_FAST = 1,
    parameter integer N_SLOW = 3
) (
    input  wire               clk,
    input  wire               clr,
    input  wire signed [20:0] x  [0:7],
    input  wire signed [17:0] cf [0:N_FAST-1][0:18],   // see the register map in axis_flux_predist_v1.v
    input  wire signed [17:0] cs [0:N_SLOW-1][0:3],
    input  wire        [3:0]  ef [0:N_FAST-1],
    input  wire        [3:0]  es [0:N_SLOW-1],
    input  wire signed [17:0] bs,                      // sum of the slow amplitudes
    input  wire signed [15:0] dc,
    output reg  signed [15:0] y  [0:7],
    output reg                sat
);
    localparam integer T_FAST = 28;                    // latency of fx_fast
    genvar i, j;

    wire signed [24:0] x8 [0:7], x8a [0:7];
    generate for (j = 0; j < 8; j = j + 1) begin : g_x
        assign x8[j] = {x[j], 4'b0};
        fx_dly #(25, T_FAST) d (.clk(clk), .d(x8[j]), .q(x8a[j]));
    end endgenerate

    // ---- fast poles ------------------------------------------------------------------------
    wire signed [24:0] sf [0:N_FAST-1][0:7];
    generate for (i = 0; i < N_FAST; i = i + 1) begin : g_fast
        fx_fast u (.clk(clk), .clr(clr), .x(x8), .w11(cf[i][0]), .w21(cf[i][1]), .w22(cf[i][2]),
                   .w4(cf[i][3:6]), .a(cf[i][7:14]), .la1(cf[i][15]), .la2(cf[i][16]), .g(cf[i][17]),
                   .e(ef[i]), .s(sf[i]));
    end endgenerate

    // Multiply-accumulate chain per lane: x + sum_fast B (x - s) + bs * x, 25 fractional bits.
    // Stage i of the chain starts one clock after stage i-1 so the DSP cascade can be used.
    wire signed [47:0] acc [0:7];
    generate for (j = 0; j < 8; j = j + 1) begin : g_mac
        wire signed [47:0] pc [0:N_FAST];
        wire signed [24:0] xs [0:N_FAST];
        assign xs[0] = x8a[j];
        for (i = 0; i < N_FAST; i = i + 1) begin : g_f
            wire signed [24:0] sd;
            fx_dly #(25, i) ds (.clk(clk), .d(sf[i][j]), .q(sd));
            fx_dly #(25, 1) dx (.clk(clk), .d(xs[i]),    .q(xs[i+1]));
            fx_mac #(.FIRST(i == 0)) u (.clk(clk), .d(xs[i]), .a(sd), .b(cf[i][18]), .c(xs[i]), .pi(pc[i]), .p(pc[i+1]));
        end
        assign pc[0] = 48'sd0;
        fx_mac #(.FIRST(0)) u_s (.clk(clk), .d(xs[N_FAST]), .a(25'sd0), .b(bs), .c(25'sd0), .pi(pc[N_FAST]), .p(acc[j]));
    end endgenerate
    // acc is valid at T_FAST + 4 + N_FAST

    // ---- slow poles ------------------------------------------------------------------------
    // Block mean of x (exact), one state loop per pole, one multiplier per pole.
    reg signed [21:0] t1 [0:3];
    reg signed [22:0] t2 [0:1];
    reg signed [23:0] t3;
    initial begin t1[0]=0; t1[1]=0; t1[2]=0; t1[3]=0; t2[0]=0; t2[1]=0; t3=0; end
    integer k;
    always @(posedge clk) begin
        for (k = 0; k < 4; k = k + 1) t1[k] <= x[2*k] + x[2*k+1];
        t2[0] <= t1[0] + t1[1];  t2[1] <= t1[2] + t1[3];
        t3 <= t2[0] + t2[1];                            // 7 fractional bits after dividing by 8
    end
    wire signed [24:0] mean = {t3, 1'b0};
    wire signed [42:0] bq [0:N_SLOW-1];
    generate for (i = 0; i < N_SLOW; i = i + 1) begin : g_slow
        wire signed [24:0] ss;
        fx_state u (.clk(clk), .clr(clr), .u(mean), .la1(cs[i][0]), .la2(cs[i][1]), .g(cs[i][2]), .e(es[i]), .s(ss));
        reg signed [24:0] s1 = 0;
        reg signed [17:0] b1 = 0;
        (* use_dsp = "yes" *) reg signed [42:0] m = 0, p = 0;
        always @(posedge clk) begin s1 <= ss;  b1 <= cs[i][3];  m <= s1 * b1;  p <= m; end
        assign bq[i] = p;
    end endgenerate
    // mean at 3, state at 16, bq at 19
    (* use_dsp = "no" *) reg signed [47:0] qs = 0;
    reg signed [47:0] qsum;
    always @* begin qsum = 0; for (k = 0; k < N_SLOW; k = k + 1) qsum = qsum + bq[k]; end
    always @(posedge clk) qs <= qsum;                   // 20
    wire signed [31:0] qn = qs[44:13];                  // 12 fractional bits
    reg signed [31:0] q0 = 0, q1 = 0, d = 0;            // q[m-1], and q[m] - q[m-1]
    reg signed [34:0] base = 0;
    reg signed [35:0] kd [0:7];
    reg signed [36:0] cor [0:7];
    reg signed [36:0] dcx = 0;
    initial for (k = 0; k < 8; k = k + 1) begin kd[k] = 0; cor[k] = 0; end
    always @(posedge clk) begin
        q1 <= qn;  q0 <= q1;  d <= qn - q1;             // 21
        base <= $signed({q0, 3'b0});                    // 22 : 8 * q[m-1]
        kd[0] <= d;               kd[1] <= $signed({d, 1'b0});
        kd[2] <= $signed({d, 1'b0}) + d;                kd[3] <= $signed({d, 2'b0});
        kd[4] <= $signed({d, 2'b0}) + d;                kd[5] <= $signed({d, 2'b0}) + $signed({d, 1'b0});
        kd[6] <= $signed({d, 3'b0}) - d;                kd[7] <= $signed({d, 3'b0});
        dcx <= $signed({dc, 15'b0});
        for (k = 0; k < 8; k = k + 1) cor[k] <= base + kd[k] - dcx;
    end

    // ---- output ----------------------------------------------------------------------------
    localparam integer T_ACC = T_FAST + 4 + N_FAST;
    localparam integer T_COR = 23;
    wire signed [36:0] cora [0:7];
    reg  [7:0] ov;
    generate for (j = 0; j < 8; j = j + 1) begin : g_out
        fx_dly #(37, T_ACC - T_COR) d (.clk(clk), .d(cor[j]), .q(cora[j]));
        reg signed [37:0] z = 0;
        reg signed [22:0] r = 0;
        wire tie = (z[14:0] == 15'h4000);
        always @(posedge clk) begin
            z <= $signed(acc[j][47:10]) - cora[j];      // 15 fractional bits
            r <= $signed(z[37:15]) + $signed({1'b0, z[14] & ~(tie & ~z[15])});   // nearest, ties to even
            ov[j] <= (r > 32767) || (r < -32768);
            y[j]  <= (r > 32767) ? 16'sh7fff : (r < -32768) ? 16'sh8000 : r[15:0];
        end
    end endgenerate
    always @(posedge clk) sat <= |ov;
endmodule

// p = pi + (d - a) * b + c * 2^17. FIRST uses the C port; the others use the cascade. Latency 4.
module fx_mac #(parameter integer FIRST = 1) (
    input  wire               clk,
    input  wire signed [24:0] d, a, c,
    input  wire signed [17:0] b,
    input  wire signed [47:0] pi,
    output wire signed [47:0] p
);
    (* use_dsp = "yes" *) reg signed [47:0] pr = 0;
    (* use_dsp = "yes" *) reg signed [43:0] m = 0;
    reg signed [24:0] d1 = 0, a1 = 0;
    reg signed [17:0] b1 = 0, b2 = 0;
    reg signed [25:0] ad = 0;
    always @(posedge clk) begin
        d1 <= d;  a1 <= a;  b1 <= b;  b2 <= b1;
        ad <= d1 - a1;
        m  <= ad * b2;
    end
    generate if (FIRST) begin : g_c
        reg signed [24:0] c1 = 0, c2 = 0;
        reg signed [47:0] c3 = 0;
        always @(posedge clk) begin c1 <= c;  c2 <= c1;  c3 <= $signed({c2, 17'b0});  pr <= m + c3; end
    end else begin : g_p
        always @(posedge clk) pr <= m + pi;
    end endgenerate
    assign p = pr;
endmodule
`default_nettype wire
