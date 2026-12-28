// Readable signals for the waveform window. The test bench is ../ip/qick2_rx_pipeline/tb_qick2_rx_pipeline.sv; run.sh only
// replaces its $finish, so that the spectrum can be drawn afterwards.
// Time axis of the spectrum: 1 ns is 1/1000 of the sample rate, 101.000 us is 0 Hz.
`timescale 1ns / 1ps
module wave_rx;
    tb_qick2_rx_pipeline tb ();
    reg finished = 0;
    wire              clk_adc = tb.aclk, step_register = tb.dut.reg_ctrl[3], trigger = tb.trig_i;
    wire       [31:0] frequency_word = tb.cur_freq_o;
    wire signed [15:0] adc_i = tb.s_axis_tdata[31:16];
    wire       [1:0]  mode = tb.dut.reg_ctrl[5:4];
    wire              feedback_on = tb.dut.reg_ctrl[1];
    wire              raw_valid = tb.m_axis_tapa_tvalid, sum_valid = tb.m_axis_tapb_tvalid, state_valid = tb.state_valid_o;
    reg signed [31:0] sum_i = 0;  reg [1:0] state = 0;  reg signed [3:0] soft_llr = 0;
    always @(posedge tb.aclk) begin
        if (sum_valid) sum_i <= $signed(tb.m_axis_tapb_tdata[63:32]);
        if (state_valid) begin state <= tb.state_o;  soft_llr <= $signed(tb.soft_llr_o); end
    end
    spectrum #(11) s ();
    wire signed [15:0] ddc_dBc_x100 = s.dBc_x100;  reg [15:0] sfdr_x10 = 0;  reg signed [15:0] freq_permille = 0;
    always @(posedge tb.aclk) if (tb.log_sfdr) s.put($itor($signed(tb.dut.bb_i)), $itor($signed(tb.dut.bb_q)));
    integer shot = 0, i;
    always @(frequency_word) $display("@@MARK freq %0.3f", $realtime);
    always @(posedge trigger) begin shot = shot + 1;  $display("@@MARK shot%0d %0.3f", shot, $realtime); end
    initial begin
        wait (finished);  if (s.n != s.N) $display("BAD %0d samples", s.n);
        s.run(1, 1);  sfdr_x10 = s.sfdr_x10;  $display("@@VAL sfdr %0d", s.sfdr_x10);
        if ($realtime > 100500) $display("BAD too late");
        #(100500 - $realtime);  $display("@@MARK spectrum %0.3f", $realtime);
        fork s.play(1024, 1000.0, 1, 0);  for (i = -500; i < 500; i = i + 1) begin freq_permille = i;  #1; end join
        #50 $display("TB_DONE");  $finish;
    end
endmodule
