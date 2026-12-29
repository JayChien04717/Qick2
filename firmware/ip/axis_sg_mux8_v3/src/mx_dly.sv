// Plain shift-register delay of N clocks.
`timescale 1ns / 1ps
`default_nettype none
module mx_dly #(parameter integer W = 1, parameter integer N = 1) (
    input  wire         clk,
    input  wire [W-1:0] d,
    output wire [W-1:0] q
);
    generate if (N == 0) begin : g0
        assign q = d;
    end else begin : gn
        (* srl_style = "srl_reg" *) reg [W-1:0] sr [0:N-1];
        integer i;
        initial for (i = 0; i < N; i = i + 1) sr[i] = 0;
        always @(posedge clk) begin
            sr[0] <= d;
            for (i = 1; i < N; i = i + 1) sr[i] <= sr[i-1];
        end
        assign q = sr[N-1];
    end endgenerate
endmodule
`default_nettype wire
