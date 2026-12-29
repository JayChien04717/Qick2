// Readable signals for the waveform window. The test bench itself is ../ip/axis_sg_mux8_v3/tb/tb_axis_sg_mux8_v3.sv, unchanged.
`timescale 1ns / 1ps
module wave_mux;
    tb_axis_sg_mux8_v3 tb ();
    wire              clk_491M52     = tb.clk;
    wire              command_accept = tb.cv && tb.cr;
    wire       [7:0]  command_mask   = tb.cd[39:32];            // bit t = 1: tone t is on
    wire              output_valid   = tb.mv;
    reg        [7:0]  mask_d [0:26];                            // mask inside the IP, 27 clocks before the output
    reg        [3:0]  tones_on       = 0;                       // number of tones in the output
    reg signed [15:0] dac_sample     = 0;                       // the 16 samples of each clock one after another (7.86432 GSPS)
    reg        [255:0] w;  integer i, k;
    initial for (k = 0; k < 27; k = k + 1) mask_d[k] = 0;
    always @(posedge tb.clk) begin
        mask_d[0] <= tb.dut.u_core.mask;
        for (k = 1; k < 27; k = k + 1) mask_d[k] <= mask_d[k-1];
        #0.1 w = tb.m;
        for (i = 0; i < 16; i = i + 1) begin
            dac_sample = w[16*i +: 16];
            if (i == 0) tones_on = $countones(mask_d[26]);
            if (i < 15) #0.127;
        end
    end
    always @(tb.phase) $display("@@MARK phase%0d %0.3f", tb.phase, $realtime);
    always @(posedge command_accept) $display("@@MARK cmd%0d %0.3f", tb.phase, $realtime);
    always @(output_valid) if ($realtime > 0) $display("@@MARK valid%0d_%0d %0.3f", output_valid, tb.phase, $realtime);
endmodule
