// Readable signals for the waveform window. The test bench is ../../m1m2_zcu216_core/tb_qsys_m1m2.sv, unchanged.
`timescale 1ns / 1ps
module wave_m1m2;
    tb_qsys_m1m2 tb ();
    wire               clk = tb.aclk, xy_command = tb.s_xy_cmd_tvalid && tb.s_xy_cmd_tready, xy_active = tb.xy_pulse_active;
    wire signed [15:0] xy_i = tb.xy_i, xy_q = tb.xy_q, flux_in = tb.s_flux_tdata, flux_out = tb.m_flux_tdata;
    wire               frequency_step = tb.step_sweep_i, trigger = tb.rx_trig_i, sum_valid = tb.rx_tap_b_valid, state_valid = tb.rx_state_valid;
    wire signed [15:0] readout_in = tb.cfg_rx_loopback ? tb.m_mux_i : tb.s_adc_i;
    reg  signed [31:0] sum_i = 0;  reg [1:0] state = 0;
    wire               reset_pulse = tb.fb_reset_fired;
    always @(posedge clk) begin if (sum_valid) sum_i <= tb.rx_tap_b_i;  if (state_valid) state <= tb.rx_state; end
    integer shots = 0;
    always @(posedge xy_active) $display("@@MARK xy %0.3f", $realtime);
    always @(negedge xy_active) if ($realtime > 0) $display("@@MARK xy_end %0.3f", $realtime);
    always @(flux_in) $display("@@MARK flux %0.3f", $realtime);
    always @(posedge trigger) begin shots = shots + 1;  $display("@@MARK shot%0d %0.3f", shots, $realtime); end
endmodule
