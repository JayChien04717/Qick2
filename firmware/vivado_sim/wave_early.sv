// Readable signals and spectra for the waveform window. The test bench is ../ip/tb_mux_and_sfdr.sv; run.sh replaces its $finish and
// adds one call of snap() where it closes a file. Time axis of the spectra: 1 ns is 1/1000 of the sample rate, the middle is 0 Hz.
`timescale 1ns / 1ps
module wave_early;
    tb_mux_and_sfdr tb ();
    reg finished = 0;
    // --- signals of the loopback test
    wire               mux_on = tb.m_tx_en, trigger = tb.r_trig, sum_valid = tb.r_tapb_v, state_valid = tb.r_st_v;
    wire signed [15:0] mux_i = tb.m_mout[15:0], mixed_i = tb.r_tapa[31:16];
    reg  signed [31:0] sum_i = 0;  reg [1:0] state = 0;
    always @(posedge tb.aclk) begin if (sum_valid) sum_i <= $signed(tb.r_tapb[63:32]);  if (state_valid) state <= tb.r_state; end
    // --- the last 2,048 samples of each kind, as in the files of the test bench
    spectrum #(11) s_old ();  spectrum #(11) s_new ();  spectrum #(11) s_m1 ();  spectrum #(11) s_m2 ();  spectrum #(11) s_m8 ();  spectrum #(11) s_sw ();
    int oi [2048], oq [2048], ni [2048], nq [2048], mi [2048], mq [2048];  int pd = 0, pm = 0;
    always @(posedge tb.aclk) begin
        oi[pd % 2048] = tb.old_i;  oq[pd % 2048] = tb.old_q;  ni[pd % 2048] = tb.new_i;  nq[pd % 2048] = tb.new_q;  pd = pd + 1;
        for (int l = 0; l < 8; l++) begin mi[pm % 2048] = $signed(tb.m_mout[32*l +: 16]);  mq[pm % 2048] = $signed(tb.m_mout[32*l+16 +: 16]);  pm = pm + 1; end
    end
`define TAKE(s, a, b, p) for (int i = 0; i < 2048; i++) s.put($itor(a[(p + i) % 2048]), $itor(b[(p + i) % 2048]))
    task snap(input string f);
        #0.01;
        if (f == "fd_sfdr") begin `TAKE(s_old, oi, oq, pd);  `TAKE(s_new, ni, nq, pd); end
        if (f == "fd_m1")   begin `TAKE(s_m1, mi, mq, pm); end
        if (f == "fd_m2")   begin `TAKE(s_m2, mi, mq, pm); end
        if (f == "fd_m8")   begin `TAKE(s_m8, mi, mq, pm); end
        if (f == "fd_mswp") begin `TAKE(s_sw, mi, mq, pm); end
        if (f == "fd_loop") $display("@@MARK loop_end %0.3f", $realtime);
    endtask
    wire signed [15:0] old_dBc_x100 = s_old.dBc_x100, new_dBc_x100 = s_new.dBc_x100, tones1_dBc_x100 = s_m1.dBc_x100, tones1_stepped_dBc_x100 = s_sw.dBc_x100, tones2_dBc_x100 = s_m2.dBc_x100, tones8_dBc_x100 = s_m8.dBc_x100;
    reg [15:0] old_sfdr_x10 = 0, new_sfdr_x10 = 0;  reg signed [15:0] freq_permille = 0;  integer i, shots = 0;
    always @(posedge trigger) begin shots = shots + 1;  $display("@@MARK shot%0d %0.3f", shots, $realtime); end
    initial begin
        wait (finished);
        s_old.run(1, 1);  s_new.run(1, 1);  s_m1.run(1, 1);  s_sw.run(1, 1);  s_m2.run(2, 1);  s_m8.run(8, 1);
        old_sfdr_x10 = s_old.sfdr_x10;  new_sfdr_x10 = s_new.sfdr_x10;
        $display("@@VAL ddc_old %0d ddc_new %0d mux1 %0d mux2 %0d mux8 %0d", s_old.sfdr_x10, s_new.sfdr_x10, s_m1.sfdr_x10, s_m2.sfdr_x10, s_m8.sfdr_x10);
        if ($realtime > 100500) $display("BAD too late");
        #(100500 - $realtime);  $display("@@MARK spectrum %0.3f", $realtime);
        fork s_old.play(1024, 1000.0, 1, 0);  s_new.play(1024, 1000.0, 1, 0);  s_m1.play(1024, 1000.0, 1, 0);  s_sw.play(1024, 1000.0, 1, 0);
             s_m2.play(1024, 1000.0, 1, 0);  s_m8.play(1024, 1000.0, 1, 0);  for (i = -500; i < 500; i = i + 1) begin freq_permille = i;  #1; end join
        #50 $display("TB_DONE");  $finish;
    end
endmodule
