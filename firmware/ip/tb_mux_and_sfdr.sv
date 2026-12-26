// Vivado 2023.1 xsim Verification:
//  1) Real Old 256-pt truncated ROM vs NEW 1024-pt linear-interpolated qrx_dyn_ddc (SFDR proof!)
//  2) Real qick2_ro_mux (8 IQ/clk): 1-tone, 2-tone, 8-tone spectra + lockstep HW frequency sweep!
//  3) Real TX -> RX loopback check (qick2_ro_mux tone -> qick2_rx_pipeline Tap B integrated IQ!)
`timescale 1ns / 1ps

module tb_mux_and_sfdr;
    logic s_axi_aclk = 0, aclk = 0;
    always #5.000 s_axi_aclk = ~s_axi_aclk; // 100 MHz AXI
    always #2.035 aclk       = ~aclk;       // 245.76 MHz fabric clock
    logic s_axi_aresetn = 0, aresetn = 0;

    // ------------------------------------------------------------------
    // DUT 1: NEW 1024-pt Quarter-Wave Linear-Interpolated DDC (qrx_dyn_ddc)
    // ------------------------------------------------------------------
    localparam logic [31:0] TEST_F0 = 32'h0507_1400; // Fractional non-grid freq!
    localparam logic [31:0] TEST_DF = 32'h0200_0000;

    logic swp_rst = 0, swp_step = 0;
    logic signed [15:0] new_i, new_q;
    logic [31:0] new_freq;

    qrx_dyn_ddc u_new_ddc (
        .aclk(aclk), .aresetn(aresetn),
        .sweep_reset_i(swp_rst), .step_sweep_i(swp_step),
        .cfg_ddc_bypass(1'b0), .cfg_f0(TEST_F0), .cfg_dfreq(TEST_DF),
        .s_in_i(16'sd28000), .s_in_q(16'sd0),
        .m_bb_i(new_i), .m_bb_q(new_q), .cur_freq_o(new_freq)
    );

    // ------------------------------------------------------------------
    // Reference: OLD 256-pt Direct Quarter-Wave ROM (NO interpolation!)
    // ------------------------------------------------------------------
    logic signed [15:0] old_sin [0:255];
    initial begin
        for (int i = 0; i < 256; i++)
            old_sin[i] = $rtoi(32767.0 * $sin(1.5707963267948966 * i / 256.0) + 0.5);
    end
    function automatic logic signed [15:0] old_lut_sin(input logic [9:0] ph);
        case (ph[9:8])
            2'd0: return  old_sin[ph[7:0]];
            2'd1: return  old_sin[8'd255 - ph[7:0]];
            2'd2: return -old_sin[ph[7:0]];
            2'd3: return -old_sin[8'd255 - ph[7:0]];
        endcase
    endfunction

    logic [31:0] old_ph = 0;
    logic signed [15:0] old_i = 0, old_q = 0;
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            old_ph <= 0; old_i <= 0; old_q <= 0;
        end else begin
            old_ph <= old_ph + TEST_F0;
            // Complex mix of (28000 + j0) * (cos - j*sin)
            old_i <= ($signed(32'sd28000) * old_lut_sin(old_ph[31:22] + 10'd256)) >>> 15;
            old_q <= (-$signed(32'sd28000) * old_lut_sin(old_ph[31:22])) >>> 15;
        end
    end

    // ------------------------------------------------------------------
    // DUT 2: qick2_ro_mux (8 IQ/clk, runtime 1 / 2 / 8 tones + HW sweep)
    // ------------------------------------------------------------------
    logic [5:0]  m_awaddr = 0;
    logic [31:0] m_wdata = 0;
    logic        m_awv = 0, m_wv = 0, m_awr, m_wr, m_bv;
    logic        m_tx_en = 0, m_step = 0;
    logic [255:0] m_mout;

    qick2_ro_mux #(.N_TONES(8)) u_mux (
        .s_axi_aclk(s_axi_aclk), .s_axi_aresetn(s_axi_aresetn),
        .s_axi_awaddr(m_awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(m_awv), .s_axi_awready(m_awr),
        .s_axi_wdata(m_wdata), .s_axi_wstrb(4'hF), .s_axi_wvalid(m_wv), .s_axi_wready(m_wr),
        .s_axi_bresp(), .s_axi_bvalid(m_bv), .s_axi_bready(1'b1),
        .s_axi_araddr(6'd0), .s_axi_arprot(3'd0), .s_axi_arvalid(1'b0), .s_axi_arready(),
        .s_axi_rdata(), .s_axi_rresp(), .s_axi_rvalid(), .s_axi_rready(1'b1),
        .aclk(aclk), .aresetn(aresetn),
        .tx_en_i(m_tx_en), .step_sweep_i(m_step),
        .m_axis_tdata(m_mout), .m_axis_tvalid(), .m_axis_tready(1'b1)
    );

    // ------------------------------------------------------------------
    // DUT 3: qick2_rx_pipeline (loopback target: receives lane 0 from Mux!)
    // ------------------------------------------------------------------
    logic [5:0]  r_awaddr = 0;
    logic [31:0] r_wdata = 0;
    logic        r_awv = 0, r_wv = 0, r_awr, r_wr, r_bv;
    logic        r_trig = 0, r_step = 0;
    logic [31:0] r_tapa;
    logic        r_tapa_v, r_tapb_v, r_st_v;
    logic [63:0] r_tapb;
    logic [1:0]  r_state;
    logic [3:0]  r_llr;
    logic [31:0] r_freq;
    // Feed Mux lane 0 ({Q, I}) -> RX pipeline ({I, Q})
    wire [31:0] loopback_iq = {m_mout[15:0], m_mout[31:16]};

    qick2_rx_pipeline u_rx (
        .s_axi_aclk(s_axi_aclk), .s_axi_aresetn(s_axi_aresetn),
        .s_axi_awaddr(r_awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(r_awv), .s_axi_awready(r_awr),
        .s_axi_wdata(r_wdata), .s_axi_wstrb(4'hF), .s_axi_wvalid(r_wv), .s_axi_wready(r_wr),
        .s_axi_bresp(), .s_axi_bvalid(r_bv), .s_axi_bready(1'b1),
        .s_axi_araddr(6'd0), .s_axi_arprot(3'd0), .s_axi_arvalid(1'b0), .s_axi_arready(),
        .s_axi_rdata(), .s_axi_rresp(), .s_axi_rvalid(), .s_axi_rready(1'b1),
        .aclk(aclk), .aresetn(aresetn),
        .trig_i(r_trig), .step_sweep_i(r_step),
        .s_axis_tdata(loopback_iq), .s_axis_tvalid(1'b1), .s_axis_tready(),
        .m_axis_tapa_tdata(r_tapa), .m_axis_tapa_tvalid(r_tapa_v), .m_axis_tapa_tready(1'b1),
        .m_axis_tapb_tdata(r_tapb), .m_axis_tapb_tvalid(r_tapb_v), .m_axis_tapb_tready(1'b1),
        .state_o(r_state), .soft_llr_o(r_llr), .state_valid_o(r_st_v), .cur_freq_o(r_freq)
    );

    task automatic wr_m(input [5:0] a, input [31:0] d);
        @(negedge s_axi_aclk); m_awaddr=a; m_wdata=d; m_awv=1; m_wv=1;
        @(posedge s_axi_aclk); while(!(m_awr && m_wr)) @(posedge s_axi_aclk);
        @(negedge s_axi_aclk); m_awv=0; m_wv=0; wait(m_bv); @(posedge s_axi_aclk);
    endtask

    task automatic wr_r(input [5:0] a, input [31:0] d);
        @(negedge s_axi_aclk); r_awaddr=a; r_wdata=d; r_awv=1; r_wv=1;
        @(posedge s_axi_aclk); while(!(r_awr && r_wr)) @(posedge s_axi_aclk);
        @(negedge s_axi_aclk); r_awv=0; r_wv=0; wait(r_bv); @(posedge s_axi_aclk);
    endtask

    int fd_sfdr, fd_m1, fd_m2, fd_m8, fd_mswp, fd_loop;
    task automatic dump_mux_lanes(input int fd, input int n_beats);
        for (int b = 0; b < n_beats; b++) begin
            @(posedge aclk);
            for (int l = 0; l < 8; l++) begin
                int signed li, lq;
                li = $signed(m_mout[l*32 +: 16]);
                lq = $signed(m_mout[l*32 + 16 +: 16]);
                $fwrite(fd, "%0d,%0d\n", li, lq);
            end
        end
    endtask

    int cyc = 0;
    initial begin
        fd_sfdr = $fopen("sfdr_compare.csv", "w");
        $fwrite(fd_sfdr, "n,old_i,old_q,new_i,new_q\n");
        fd_m1 = $fopen("mux_1tone.csv", "w"); $fwrite(fd_m1, "i,q\n");
        fd_m2 = $fopen("mux_2tone.csv", "w"); $fwrite(fd_m2, "i,q\n");
        fd_m8 = $fopen("mux_8tone.csv", "w"); $fwrite(fd_m8, "i,q\n");
        fd_mswp = $fopen("mux_sweep.csv", "w"); $fwrite(fd_mswp, "i,q\n");
        fd_loop = $fopen("mux_rx_loopback.csv", "w");
        $fwrite(fd_loop, "cyc,tx_i,rx_bb_i,rx_bb_q,tapb_v,tapb_i,tapb_q,state_v,state\n");

        // Reset
        s_axi_aresetn = 0; aresetn = 0;
        repeat (8) @(posedge s_axi_aclk);
        s_axi_aresetn = 1; aresetn = 1;
        repeat (4) @(posedge aclk);

        // 1) SFDR comparison: 2048 samples of OLD 256-pt vs NEW 1024-pt interp @ F0=0x0507_1400
        @(negedge aclk); swp_rst = 1; @(posedge aclk); @(negedge aclk); swp_rst = 0;
        repeat (16) @(posedge aclk);
        for (int n = 0; n < 2048; n++) begin
            @(posedge aclk);
            $fwrite(fd_sfdr, "%0d,%0d,%0d,%0d,%0d\n", n, old_i, old_q, new_i, new_q);
        end
        $fclose(fd_sfdr);

        // 2) Configure qick2_ro_mux with 8 distinct tones spanning the 1.966 GHz DUC band
        for (int t = 0; t < 8; t++) begin
            wr_m(6'h08, t);
            // Spaced cleanly across [-0.4, +0.4] * fs_complex
            wr_m(6'h0C, 32'h0C00_0000 + t * 32'h1400_0000);
            wr_m(6'h10, 32'h0800_0000); // sweep step = +fs/32 per trigger
            wr_m(6'h14, 32'd3500);
        end
        wr_m(6'h00, 32'h0000_0002); // sweep_reset rising edge
        repeat (4) @(posedge s_axi_aclk);
        wr_m(6'h00, 32'h0000_0000);

        // 1-tone mode (mask = 0x01)
        wr_m(6'h04, 32'h0000_0001);
        m_tx_en = 1;
        repeat (8) @(posedge aclk);
        dump_mux_lanes(fd_m1, 256); // 256 * 8 = 2048 samples!
        $fclose(fd_m1);

        // 2-tone mode (mask = 0x03)
        wr_m(6'h04, 32'h0000_0003);
        repeat (8) @(posedge aclk);
        dump_mux_lanes(fd_m2, 256);
        $fclose(fd_m2);

        // 8-tone mode (mask = 0xFF)
        wr_m(6'h04, 32'h0000_00FF);
        repeat (8) @(posedge aclk);
        dump_mux_lanes(fd_m8, 256);
        $fclose(fd_m8);

        // 1-tone AFTER 1 HW sweep trigger pulse (verifies frequency actually shifted!)
        wr_m(6'h04, 32'h0000_0001);
        repeat (6) @(posedge aclk);
        @(negedge aclk); m_step = 1'b1; @(posedge aclk); @(negedge aclk); m_step = 1'b0;
        repeat (10) @(posedge aclk);
        dump_mux_lanes(fd_mswp, 256);
        $fclose(fd_mswp);

        // 3) Real TX -> RX Loopback!
        //    RX DDC is configured to EXACT tone-0 swept frequency * 8 (because lane 0 decimates by 8)!
        //    Wait: better set tone 0 f0 = 0x0200_0000 (so lane-0 step = 8 * 0x0200_0000 = 0x1000_0000)
        //    and match RX DDC to 0x1000_0000 so RX demodulates tone 0 right down to DC!
        wr_m(6'h08, 0);
        wr_m(6'h0C, 32'h0200_0000);
        wr_m(6'h14, 32'd18000);
        wr_m(6'h04, 32'h0000_0001);
        wr_m(6'h00, 32'h0000_0002); // reset mux freq to f0
        repeat (4) @(posedge s_axi_aclk);
        wr_m(6'h00, 32'h0000_0000);

        wr_r(6'h08, 32'h1000_0000); // exact demod freq matching mux lane 0!
        wr_r(6'h0C, 32'h0000_0000);
        wr_r(6'h04, (16 << 16) | 4); // delay=4, len=16
        wr_r(6'h10, 32'd100000);     // th_01
        wr_r(6'h14, 32'd280000);     // th_12
        // Load boxcar weights = 1.0 (Q1.14 = 16383)
        for (int k = 0; k < 16; k++) begin
            wr_r(6'h18, k);
            wr_r(6'h1C, (16383 << 16) | 0);
        end
        // mode=state(3), fb_en=1, ddc_bypass=0, sweep_reset rising edge
        wr_r(6'h00, (3 << 4) | (1 << 2) | (1 << 1));
        repeat (4) @(posedge s_axi_aclk);
        wr_r(6'h00, (3 << 4) | (1 << 1));
        repeat (16) @(posedge aclk);

        // Fire trigger while Mux TX is ON -> expect strong DC demod & Tap B & Tap C pulse!
        for (int c = 0; c < 140; c++) begin
            if (c == 10) r_trig = 1;
            else         r_trig = 0;
            // Turn TX off after cycle 70 to show clean gate & baseline shot
            if (c == 70) m_tx_en = 0;
            if (c == 85) r_trig = 1;
            @(posedge aclk);
            $fwrite(fd_loop, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d\n",
                c, $signed(m_mout[15:0]), $signed(r_tapa[31:16]), $signed(r_tapa[15:0]),
                r_tapb_v, $signed(r_tapb[63:32]), $signed(r_tapb[31:0]), r_st_v, r_state);
            if (r_tapb_v)
                $display("  LOOPBACK TAP-B @ cyc %0d: I=%0d Q=%0d", c, $signed(r_tapb[63:32]), $signed(r_tapb[31:0]));
            if (r_st_v)
                $display("  LOOPBACK TAP-C @ cyc %0d: state=|%0d> llr=%0d", c, r_state, $signed(r_llr));
        end
        $fclose(fd_loop);
        $display("MUX + SFDR + LOOPBACK SIMULATION COMPLETE!");
        $finish;
    end
endmodule
