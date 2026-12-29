// Readable signals for the waveform window. The test bench itself is ../ip/axis_flux_predist_v1/tb/tb_axis_flux_predist_v1.sv, unchanged.
// A line model behind the RTL output shows what arrives at the chip. It is the test line of docs/DESIGN_PLAN.md, section 5.3.
`timescale 1ns / 1ps
module wave_flux;
    tb_axis_flux_predist_v1 tb ();
    localparam integer LAT = 35 + tb.N_FAST;                    // x to output, in clocks
    localparam real    TS = 1.0 / 1.96608;                      // ns per sample
    wire              clk_245M76     = tb.clk;
    wire              command_accept = tb.cv && tb.cr;
    reg               correction_on  = 0;                       // last enable written to CTRL
    reg signed [15:0] ideal = 0, dac_sample = 0, at_chip = 0;   // LSB of the 16-bit DAC word
    reg signed [31:0] error_ppm = 0;                            // at_chip against ideal, in ppm of the pulse height
    real amp [0:3], tau [0:3], a [0:3], s [0:3], xi, yo, l;
    reg signed [20:0] pipe [0:LAT][0:7];  integer i, k;
    initial begin
        amp[0] = -0.05;  tau[0] = 8;  amp[1] = 0.03;  tau[1] = 60;  amp[2] = -0.02;  tau[2] = 1000;  amp[3] = 0.015;  tau[3] = 30000;
        for (k = 0; k < 4; k = k + 1) begin a[k] = $exp(-TS / tau[k]);  s[k] = 0; end
        for (k = 0; k <= LAT; k = k + 1) for (i = 0; i < 8; i = i + 1) pipe[k][i] = 0;
    end
    // Every test starts with a line at rest: the CTRL write that clears the poles of the IP also clears the line model.
    always @(posedge tb.axi_clk) if (tb.awvalid && tb.awready && tb.awaddr == 0) begin
        correction_on <= tb.wdata[0];
        if (tb.wdata[1]) for (k = 0; k < 4; k = k + 1) s[k] = 0;
    end
    reg [127:0] w;  integer j, n;
    always @(posedge tb.clk) if (tb.rstn && ^tb.m !== 1'bx) begin
        #0.1 w = tb.m;
        for (n = LAT; n > 0; n = n - 1) for (j = 0; j < 8; j = j + 1) pipe[n][j] = pipe[n-1][j];
        for (j = 0; j < 8; j = j + 1) pipe[0][j] = tb.dut.u_core.x[j];
        for (j = 0; j < 8; j = j + 1) begin
            dac_sample = w[16*j +: 16];  yo = dac_sample;  l = yo;
            for (n = 0; n < 4; n = n + 1) begin s[n] = a[n] * s[n] + (1 - a[n]) * yo;  l = l + amp[n] * (yo - s[n]); end
            xi = pipe[LAT][j] / 16.0;  ideal = $rtoi(xi);  at_chip = $rtoi(l);  error_ppm = $rtoi((l - xi) / `PULSE_LSB * 1.0e6);
            if (j < 7) #0.508;
        end
    end
    always @(tb.phase) $display("@@MARK phase%0d %0.3f", tb.phase, $realtime);
    always @(posedge command_accept) $display("@@MARK cmd%0d %0.3f", tb.phase, $realtime);
endmodule
