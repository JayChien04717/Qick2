// Pulse player: runs the QICK waveform commands and reads the real envelope memory.
//
// Command (same 160-bit format as axis_signal_gen_v6 / sg_translator OUT_TYPE 0):
//   [148] phrst (ignored) [147] stdysel [146] mode [145:144] outsel [143:128] nsamp (clocks)
//   [111:96] gain [79:64] addr (clocks) [63:0] phase, freq (ignored)
// outsel: 0 = envelope * gain / 2, 1 = constant * gain, 2 = envelope * gain, 3 = zero.
//   0 and 1 have the 2:1 ratio that QICK's "flat_top" style expects, so its ramps join the flat.
// stdysel: 0 = hold the last sample when the queue is empty, 1 = return to zero.
`timescale 1ns / 1ps
`default_nettype none
module fx_pulse #(parameter integer N = 9) (
    input  wire               clk,
    input  wire               rst,
    input  wire       [159:0] cmd_tdata,
    input  wire               cmd_tvalid,
    output wire               cmd_tready,
    output reg        [N-1:0] mem_addr,
    input  wire       [127:0] mem_data,          // valid 2 clocks after mem_addr
    output reg  signed [20:0] x [0:7]            // 4 fractional bits
);
    // Command queue: 16 entries, first word falls through.
    localparam integer CW = 16 + 16 + 16 + 4;
    (* ram_style = "distributed" *) reg [CW-1:0] q [0:15];
    reg [4:0] wp = 0, rp = 0;
    wire empty = (wp == rp);
    wire full  = (wp[3:0] == rp[3:0]) && (wp[4] != rp[4]);
    assign cmd_tready = !full && !rst;
    wire [CW-1:0] head = q[rp[3:0]];
    wire [CW-1:0] cin  = {cmd_tdata[147:144], cmd_tdata[143:128], cmd_tdata[111:96], cmd_tdata[79:64]};
    always @(posedge clk) if (cmd_tvalid && cmd_tready) q[wp[3:0]] <= cin;

    reg         act = 0, stdy = 1, mode = 0;
    reg  [1:0]  osel = 3;
    reg  [15:0] cnt = 0, nsamp = 0, addr0 = 0;
    reg  signed [15:0] gain = 0;
    wire        last = !act || (cnt == 0);
    wire        pop  = last && !empty;
    wire [15:0] h_n  = (head[47:32] == 0) ? 16'd1 : head[47:32];
    always @(posedge clk) begin
        if (rst) begin
            wp <= 0;  rp <= 0;  act <= 0;  stdy <= 1;  mode <= 0;  osel <= 3;  cnt <= 0;  gain <= 0;
            nsamp <= 0;  addr0 <= 0;  mem_addr <= 0;
        end else begin
            if (cmd_tvalid && cmd_tready) wp <= wp + 1'b1;
            if (pop) begin
                rp <= rp + 1'b1;  act <= 1;
                {stdy, mode, osel} <= head[51:48];
                nsamp <= h_n;  cnt <= h_n - 1'b1;
                gain <= head[31:16];  addr0 <= head[15:0];  mem_addr <= head[N-1:0];
            end else if (last) begin
                if (act && mode) begin cnt <= nsamp - 1'b1;  mem_addr <= addr0[N-1:0]; end
                else act <= 0;
            end else begin
                cnt <= cnt - 1'b1;  mem_addr <= mem_addr + 1'b1;
            end
        end
    end

    // Align the controls with the memory output (2 clocks) and the multiplier (4 clocks).
    wire [1:0] osel_2, osel_6;  wire signed [15:0] gain_2;  wire act_6, stdy_6;
    fx_dly #(2, 2)  d1 (.clk(clk), .d(osel), .q(osel_2));
    fx_dly #(16, 2) d2 (.clk(clk), .d(gain), .q(gain_2));
    fx_dly #(2, 4)  d3 (.clk(clk), .d(osel_2), .q(osel_6));
    fx_dly #(2, 6)  d4 (.clk(clk), .d({act & ~rst, stdy}), .q({act_6, stdy_6}));
    genvar j;
    generate for (j = 0; j < 8; j = j + 1) begin : lane
        reg signed [15:0] ev = 0, a = 0;
        reg signed [15:0] g0 = 0, g1 = 0;
        (* use_dsp = "yes" *) reg signed [31:0] m = 0;
        (* use_dsp = "yes" *) reg signed [31:0] p = 0;
        // Round half up while dropping 11 bits, or 12 bits for the half-scale mode.
        wire               half = (osel_6 == 2'd0);
        wire signed [20:0] pt   = half ? {p[31], p[31:12]} : p[31:11];
        wire               pr   = half ? p[11] : p[10];
        initial x[j] = 0;
        always @(posedge clk) begin
            ev <= (osel_2 == 2'd1) ? 16'sd32766 : (osel_2 == 2'd3) ? 16'sd0 : mem_data[16*j +: 16];   // 3
            g0 <= gain_2;
            a  <= ev;  g1 <= g0;                                                                       // 4
            m  <= a * g1;                                                                              // 5
            p  <= m;                                                                                   // 6
            if (act_6)       x[j] <= pt + $signed({1'b0, pr});                                         // 7
            else if (stdy_6) x[j] <= 0;
            else             x[j] <= x[7];
        end
    end endgenerate
endmodule
`default_nettype wire
