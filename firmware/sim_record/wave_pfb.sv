// Readable signals for the waveform window. The test bench ../projects/qick2_216_1b/sim_pfb/tb_pfb.sv, unchanged, plays the
// ADC samples into the stock filter bank (axis_pfb_readout_v4).
`timescale 1ns / 1ps
module wave_pfb;
    tb_pfb tb ();
    wire              clk_adc = tb.clk;
    wire              output_valid = tb.v;
    reg signed [15:0] adc_i = 0;  integer i;                    // four complex samples per clock, real part
    always @(posedge tb.clk) for (i = 0; i < 4; i = i + 1) begin adc_i = tb.td[32*i +: 16];  if (i < 3) #0.8; end
`define OUT(k) reg signed [15:0] ch``k``_i = 0, ch``k``_q = 0; always @(posedge tb.clk) if (tb.v) begin ch``k``_i <= tb.m[k][15:0];  ch``k``_q <= tb.m[k][31:16]; end
    `OUT(0) `OUT(1) `OUT(2) `OUT(3) `OUT(4) `OUT(5) `OUT(6) `OUT(7)
    reg seen = 0;
    always @(posedge tb.tv) $display("@@MARK in %0.3f", $realtime);
    always @(posedge tb.clk) if (tb.v === 1'b1 && !seen) begin seen <= 1;  $display("@@MARK out %0.3f", $realtime); end
endmodule
