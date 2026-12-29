// Register update. One request reads the tone registers, computes the 256 rotation coefficients and the
// start phases, and then switches all tones to the new values on the same sample, about 0.55 us later.
//   start phase of a tone at block m1 = pinc * 16 * m1 + poff      (m1 is known in advance: fixed schedule)
//   coefficients of lane i            = gain * cos(i * pinc), -gain * sin(i * pinc)
`timescale 1ns / 1ps
`default_nettype none
module mx_update (
    input  wire         clk, rst,
    input  wire         start,                  // pulse, only while not busy
    output reg          busy,
    input  wire [27:0]  m_cnt,                  // block number that the phase accumulators hold now
    input  wire [31:0]  pinc [0:7], poff [0:7],
    input  wire [15:0]  gain [0:7],
    output reg  [27:0]  inc  [0:7],             // new step and start phase, stable while swap is high
    output reg  [31:0]  base [0:7],
    output reg          swap,                   // one clock before the accumulators must load
    output wire         cv,                     // coefficient write
    output wire [2:0]   ct,                     //   tone
    output wire [3:0]   cl,                     //   lane
    output reg  signed [17:0] cc, cs
);
    localparam [8:0] Q_SWAP = 9'd259, Q_END = 9'd300;
    integer i;
    reg  [8:0]  q = 0;
    reg  [27:0] m1 = 0;
    reg  [31:0] pinc_q [0:7], poff_q [0:7];
    reg  signed [15:0] gain_q [0:7];
    initial begin
        busy = 0;  swap = 0;  cc = 0;  cs = 0;
        for (i = 0; i < 8; i = i + 1) begin inc[i] = 0;  base[i] = 0;  pinc_q[i] = 0;  poff_q[i] = 0;  gain_q[i] = 0; end
    end
    always @(posedge clk) begin
        if (rst)                            busy <= 0;
        else if (start)                     busy <= 1;
        else if (q == Q_END)                busy <= 0;
        q    <= start ? 9'd0 : q + 9'(busy);
        swap <= busy && (q == Q_SWAP);
        if (start) begin
            m1 <= m_cnt + 28'(Q_SWAP) + 28'd4;
            for (i = 0; i < 8; i = i + 1) begin
                pinc_q[i] <= pinc[i];  poff_q[i] <= poff[i];
                gain_q[i] <= (gain[i] == 16'h8000) ? 16'h8001 : gain[i];
            end
        end
    end

    // ---- start phases: one shift-and-add multiplier, 32 clocks per tone -----------------------------
    wire [4:0]  step = q[4:0];
    wire [2:0]  tone = q[7:5];
    reg  [27:0] sh = 0, mc = 0, pa = 0;
    reg  [31:0] po = 0, b0 = 0, px = 0, ox = 0;
    always @(posedge clk) begin
        px <= pinc_q[tone];  ox <= poff_q[tone];
        if (step == 1) begin
            sh <= m1;  mc <= px[27:0];  po <= ox;  pa <= 0;
        end else begin
            sh <= {sh[26:0], 1'b0};
            if (step >= 2 && step <= 29) pa <= {pa[26:0], 1'b0} + (sh[27] ? mc : 28'd0);
        end
        if (step == 30) b0 <= {pa, 4'd0} + po;
        for (i = 0; i < 8; i = i + 1)
            if (busy && !q[8] && step == 31 && tone == i) begin base[i] <= b0;  inc[i] <= mc; end
    end

    // ---- rotation coefficients: phase, sin/cos, gain; one lane per clock ----------------------------
    reg         v0 = 0, first = 0;
    reg  [6:0]  i0 = 0;
    reg  [31:0] ps = 0, ph = 0;
    wire signed [19:0] co, si;
    wire [2:0]  tg;
    reg  signed [15:0] g9 = 0, gc = 0, gs = 0;
    always @(posedge clk) begin
        v0    <= busy && (q >= 32) && (q < 160);
        i0    <= q[6:0] - 7'd32;
        ps    <= pinc_q[i0[6:4]];
        first <= (i0[3:0] == 0);
        ph    <= first ? 32'd0 : ph + ps;
        g9    <= gain_q[tg];
        gc    <= g9;
        gs    <= -g9;
    end
    mx_sincos u_sc (.clk(clk), .ph(ph), .co(co), .si(si));
    mx_dly #(.W(3), .N(9)) u_tg (.clk(clk), .d(i0[6:4]), .q(tg));
    mx_dly #(.W(8), .N(15)) u_tag (.clk(clk), .d({v0, i0}), .q({cv, ct, cl}));

    reg signed [19:0] ca = 0, sa = 0;
    reg signed [15:0] cb = 0, sb = 0;
    reg signed [35:0] cm = 0, sm = 0;
    (* use_dsp = "yes" *) reg signed [35:0] cp = 0, sp = 0;
    always @(posedge clk) begin
        ca <= co;       sa <= si;       cb <= gc;  sb <= gs;
        cm <= ca * cb;  sm <= sa * sb;
        cp <= cm;       sp <= sm;
        cc <= 18'(($signed(cp[34:15]) + 20'sd1) >>> 1);          // round half up at bit 16
        cs <= 18'(($signed(sp[34:15]) + 20'sd1) >>> 1);
    end
endmodule
`default_nettype wire
