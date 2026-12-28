// Readable signals for the waveform window. The test bench is ../ip/qick2_ro_select/tb/tb_ro_select.sv, unchanged: every
// sample carries its converter (A or B), its channel and a running number, so a lost or mixed sample would show.
`timescale 1ps / 1ps
module wave_sel;
    tb_ro_select tb ();
    wire              clk_adc_A = tb.ca, clk_adc_B = tb.cb;
    reg               ch0_wanted_A = 0, ch1_wanted_A = 0;
    always @(tb.sel) {ch1_wanted_A, ch0_wanted_A} = tb.sel[1:0];
    wire              ch0_valid = tb.mv[0], ch1_valid = tb.mv[1];
    reg               ch0_from_A = 0, ch1_from_A = 0;
    reg signed [23:0] ch0_number = 0, ch1_number = 0;
    always @(posedge tb.cb) begin
        if (tb.mv[0]) begin ch0_from_A <= tb.md[0][31:28] == 4'h5;  ch0_number <= tb.md[0][23:0]; end
        if (tb.mv[1]) begin ch1_from_A <= tb.md[1][31:28] == 4'h5;  ch1_number <= tb.md[1][23:0]; end
    end
    always @(tb.t) if (tb.t >= 0) $display("@@MARK set%0d %0.3f", tb.t, $realtime / 1000.0);
    always @(ch0_from_A) $display("@@MARK ch0 %0.3f", $realtime / 1000.0);
    always @(ch1_from_A) $display("@@MARK ch1 %0.3f", $realtime / 1000.0);
endmodule
