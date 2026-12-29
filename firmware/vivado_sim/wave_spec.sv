// The new mux (axis_sg_mux8_v3) next to the stock one (sg_mux8 inside axis_sg_mux8_v1): the same 1 to 8 tones, then their spectra.
// Time axis of the spectra: 1 ns is 1 MHz, so 105.550 us shows 5,550 MHz.
`timescale 1ns / 1ps
module wave_spec;
    localparam int BLOCKS = 256;                                // 16 samples each: 4,096 samples per spectrum, 1.92 MHz per bin
    reg clk = 0, axi = 0, rstn = 0;
    always #1.017 clk = ~clk;
    always #1 axi = ~axi;
    reg run_old = 1;  wire clk_old = clk & run_old;             // the DDS models of the stock mux are slow: they stop while nothing happens
    reg [31:0] pinc [0:7], poff [0:7];  reg [15:0] g_old [0:7];
    reg [39:0] cmd = 0;  reg cv_new = 0, cv_old = 0, we = 0;  wire cr_new, cr_old, v_new, v_old;  wire [255:0] d_new, d_old;
    reg [7:0] aw = 0;  reg [31:0] wd = 0;  reg av = 0;  wire ar;
    axis_sg_mux8_v3 dut_new (.s_axi_aclk(axi), .s_axi_aresetn(rstn), .s_axi_awaddr(aw), .s_axi_awprot(3'd0), .s_axi_awvalid(av), .s_axi_awready(ar),
        .s_axi_wdata(wd), .s_axi_wstrb(4'hf), .s_axi_wvalid(av), .s_axi_wready(), .s_axi_bresp(), .s_axi_bvalid(), .s_axi_bready(1'b1),
        .s_axi_araddr(8'd0), .s_axi_arprot(3'd0), .s_axi_arvalid(1'b0), .s_axi_arready(), .s_axi_rdata(), .s_axi_rresp(), .s_axi_rvalid(), .s_axi_rready(1'b1),
        .aclk(clk), .aresetn(rstn), .s_axis_tdata(cmd), .s_axis_tvalid(cv_new), .s_axis_tready(cr_new), .m_axis_tdata(d_new), .m_axis_tvalid(v_new), .m_axis_tready(1'b1));
`define R(n, a) .``n``0_REG(a[0]), .``n``1_REG(a[1]), .``n``2_REG(a[2]), .``n``3_REG(a[3]), .``n``4_REG(a[4]), .``n``5_REG(a[5]), .``n``6_REG(a[6]), .``n``7_REG(a[7])
    sg_mux8 #(.N_DDS(16)) dut_old (.aresetn(rstn), .aclk(clk_old), .s_axis_tdata_i(cmd), .s_axis_tvalid_i(cv_old), .s_axis_tready_o(cr_old),
        .m_axis_tready_i(1'b1), .m_axis_tvalid_o(v_old), .m_axis_tdata_o(d_old), `R(PINC, pinc), `R(POFF, poff), `R(GAIN, g_old), .WE_REG(we));

    spectrum #(12) s_new ();
    spectrum #(12) s_old ();
    // signals for the waveform window
    reg         [3:0]  tones = 0;
    reg         [12:0] rf_MHz = 0;
    wire signed [15:0] new_dBc_x100 = s_new.dBc_x100, old_dBc_x100 = s_old.dBc_x100;
    reg         [15:0] new_sfdr_x10 = 0, old_sfdr_x10 = 0, new_snr_x10 = 0, old_snr_x10 = 0;
    int f_new [1:8], f_old [1:8], r_new [1:8], r_old [1:8];

    task wr(input [7:0] a, input [31:0] d); begin
        @(posedge axi); #1 aw = a << 2;  wd = d;  av = 1;  @(posedge axi); while (!ar) @(posedge axi);  #1 av = 0;  @(posedge axi); end endtask
    integer fi, fo, n, t, i, k;  reg [31:0] a, b, c;
    initial begin
        fi = $fopen("tones.txt", "r");
        for (t = 0; t < 8; t = t + 1) begin k = $fscanf(fi, "%h %h", pinc[t], poff[t]);  g_old[t] = 0; end
        fo = $fopen("samples.txt", "w");  repeat (40) @(posedge axi);  rstn = 1;  repeat (40) @(posedge axi);  @(negedge clk) run_old = 0;
        for (n = 1; n <= 8; n = n + 1) begin
            // the stock mux scales by itself, so its gains stay at full scale; the gains of the new one add up to 1
            for (t = 0; t < 8; t = t + 1) begin wr(t, pinc[t]);  wr(8 + t, poff[t]);  wr(16 + t, t < n ? 32767 / n : 0);  g_old[t] = t < n ? 32767 : 0; end
            wr(25, 0);  wr(24, 1);  wr(24, 0);  repeat (20) @(posedge axi);          // the new mux needs about 260 clocks to take over the tones
            while (dut_new.u_core.pend || dut_new.u_core.ack_s != dut_new.u_core.upd_t) @(posedge axi);
            repeat (40) @(posedge axi);  @(negedge clk) run_old = 1;  we = 1;  repeat (4) @(negedge clk);  we = 0;  repeat (60) @(negedge clk);
            cmd = {8'((1 << n) - 1), 32'(BLOCKS)};  cv_new = 1;  cv_old = 1;
            fork begin @(posedge clk); while (!cr_new) @(posedge clk);  #0.3 cv_new = 0; end
                 begin @(posedge clk); while (!cr_old) @(posedge clk);  #0.3 cv_old = 0; end
                 while (s_new.n < s_new.N) begin @(negedge clk); if (v_new) for (int l = 0; l < 16; l++) begin s_new.put($itor($signed(d_new[16*l +: 16])), 0.0);  $fdisplay(fo, "%0d 1 %0d", n, $signed(d_new[16*l +: 16])); end end
                 while (s_old.n < s_old.N) begin @(negedge clk); if (v_old) for (int l = 0; l < 16; l++) begin s_old.put($itor($signed(d_old[16*l +: 16])), 0.0);  $fdisplay(fo, "%0d 0 %0d", n, $signed(d_old[16*l +: 16])); end end
            join
            s_new.run(n, 0);  s_old.run(n, 0);  repeat (12) @(negedge clk);  run_old = 0;
            f_new[n] = s_new.sfdr_x10;  f_old[n] = s_old.sfdr_x10;  r_new[n] = s_new.snr_x10;  r_old[n] = s_old.snr_x10;
            $display("@@VAL %0d %0d %0d %0d %0d", n, f_new[n], f_old[n], r_new[n], r_old[n]);
        end
        $fclose(fo);  if ($realtime > 90000) $display("BAD the spectra must start after the samples");
        #(103932.16 - $realtime);  $display("@@MARK spectrum 100000");
        tones = 8;  new_sfdr_x10 = f_new[8];  old_sfdr_x10 = f_old[8];  new_snr_x10 = r_new[8];  old_snr_x10 = r_old[8];
        fork s_new.play(1024, 3932.16, 0, 1);  s_old.play(1024, 3932.16, 0, 1);  for (i = 3932; i < 7864; i = i + 1) begin rf_MHz = i;  #1; end join
        {new_sfdr_x10, old_sfdr_x10, new_snr_x10, old_snr_x10} = 0;  tones = 0;
        #(120000 - $realtime);  $display("@@MARK bars %0.3f", $realtime);
        for (n = 1; n <= 8; n = n + 1) begin
            tones = n;  new_sfdr_x10 = f_new[n];  old_sfdr_x10 = f_old[n];  new_snr_x10 = r_new[n];  old_snr_x10 = r_old[n];  #80;
            {new_sfdr_x10, old_sfdr_x10, new_snr_x10, old_snr_x10} = 0;  #20;
        end
        tones = 0;  #100;  $display("TB_DONE");  $finish;
    end
endmodule
