// Command queue and pulse timing. A command is {mask[7:0], nsamp[31:0]}, nsamp in clocks (16 samples).
// Queued commands play back to back without a gap for nsamp >= 2.
// All comparisons with the 32-bit length are done as sign bits of down counters.
`timescale 1ns / 1ps
`default_nettype none
module mx_player (
    input  wire        clk, rst,
    input  wire [39:0] tdata,
    input  wire        tvalid,
    output reg         tready,
    input  wire [6:0]  ramp,            // window length in clocks, 0..64
    output reg  [7:0]  mask,            // zero between pulses
    output reg         en,
    output reg  [5:0]  addr,            // window table address
    output reg         rev, flat        // rev: read backwards (falling edge); flat: window = 1
);
    initial begin tready = 0;  mask = 0;  en = 0;  addr = 0;  rev = 0;  flat = 1; end

    // ---- queue ---------------------------------------------------------------------------------
    (* ram_style = "distributed" *) reg [39:0] mem [0:31];
    reg  [4:0]  wp = 0, rp = 0;
    reg  [5:0]  cnt = 0;
    reg         ne = 0, q_v = 0, p_v = 0;
    reg  [39:0] q = 0;
    wire push = tvalid && tready;
    wire pop  = ne && !q_v;
    wire [5:0] cnt_n = cnt + 6'(push) - 6'(pop);
    always @(posedge clk) begin
        if (push) mem[wp] <= tdata;
        if (pop)  q <= mem[rp];
        if (rst) begin
            wp <= 0;  rp <= 0;  cnt <= 0;  ne <= 0;  tready <= 0;
        end else begin
            wp  <= wp + 5'(push);
            rp  <= rp + 5'(pop);
            cnt <= cnt_n;
            ne  <= (cnt_n != 0);
            tready <= (cnt < 6'd28);
        end
    end

    // ---- start values of the counters ------------------------------------------------------------
    reg signed [32:0] p_rem = 0, p_rf = 0, p_rk = 0;
    reg signed [7:0]  p_kr = 0;
    reg        [7:0]  p_mask = 0;
    reg run = 0;
    reg signed [32:0] rem = 0, rf = 0, rk = 0;
    reg signed [7:0]  kr = 0;
    reg        [5:0]  k6 = 0, r6 = 0;
    reg        [7:0]  mk = 0;
    wire q_take = q_v && !p_v;
    wire take   = p_v && (!run || rem[32]);
    always @(posedge clk) begin
        if (rst) q_v <= 0;
        else if (pop) q_v <= 1;
        else if (q_take) q_v <= 0;
        if (rst) p_v <= 0;
        else if (q_take) p_v <= 1;
        else if (take) p_v <= 0;
        if (q_take) begin
            p_rem  <= $signed({1'b0, q[31:0]}) - 33'sd2;                 // negative on the last clock
            p_rf   <= $signed({1'b0, q[31:0]}) + $signed({26'h3FFFFFF, ~ramp});   // (clocks left) - ramp
            p_rk   <= $signed({1'b0, q[31:0]}) - 33'sd1;                 // (clocks left) - (clocks played)
            p_kr   <= -$signed({1'b0, ramp});                            // (clocks played) - ramp
            p_mask <= q[39:32];
        end
    end

    // ---- running pulse ---------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) run <= 0;
        else if (take) run <= 1;
        else if (rem[32]) run <= 0;
        if (take) begin
            rem <= p_rem;  rf <= p_rf;  rk <= p_rk;  kr <= p_kr;  k6 <= 0;  r6 <= p_rk[5:0];  mk <= p_mask;
        end else begin
            rem <= rem - 33'sd1;  rf <= rf - 33'sd1;  rk <= rk - 33'sd2;
            if (kr[7]) kr <= kr + 8'sd1;
            k6 <= k6 + 1'b1;  r6 <= r6 - 1'b1;
        end
        en   <= run;
        mask <= run ? mk : 8'd0;
        rev  <= rk[32];
        flat <= !(rk[32] ? rf[32] : kr[7]);
        addr <= rk[32] ? r6 : k6;
    end
endmodule
`default_nettype wire
