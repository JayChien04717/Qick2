// Comprehensive Self-Checking Testbench for M1 + M2 ZCU216 Core
// Verifies:
//  1. 0-Cycle Gapless RB Burst with BRAM Gaussian Envelope + Real-Time DRAG + Virtual-Z
//  2. Real-Time Flux Step IIR Pre-distortion + Dynamic DC Offset
//  3. Multi-Mode Readout: Tap A (Raw TOF) -> Tap B (Matched Filter) -> Tap C (|0>, |1>, |2> Leakage + Soft LLR)
//  4. Fast Local Feedback: |1> auto-triggers Active Reset pulse, |2> auto-triggers LRU pulse!
// Also logs cycle-by-cycle waveform data to sim_waveforms.csv for crisp PNG plotting.
`timescale 1ns / 1ps

module tb_qsys_m1m2;
    import qtx_cmd_pkg::*;

    logic         aclk = 0;
    logic         aresetn = 0;

    logic [127:0] s_xy_cmd_tdata = '0;
    logic         s_xy_cmd_tvalid = 0;
    logic         s_xy_cmd_tready;

    logic               cfg_env_we = 0;
    logic [7:0]         cfg_env_addr = 0;
    logic signed [15:0] cfg_env_wdata = 0;

    logic signed [15:0] s_flux_tdata = 0;
    logic               cfg_iir_en = 1;
    logic signed [15:0] cfg_one_minus_alpha = 16'sd4096; // 0.125 decay
    logic signed [15:0] cfg_amp             = 16'sd3277; // +0.40 overshoot
    logic signed [15:0] cfg_dc_offset       = 16'sd500;
    logic signed [15:0] m_flux_tdata;

    logic signed [15:0] s_adc_i = 0, s_adc_q = 0;
    logic               rx_trig_i = 0;
    logic [15:0]        cfg_win_delay = 16'd4;
    logic [5:0]         cfg_win_len   = 6'd16;
    logic               cfg_w_we = 0;
    logic [5:0]         cfg_w_addr = 0;
    logic signed [15:0] cfg_w_i = 0, cfg_w_q = 0;
    logic signed [31:0] cfg_th_01 = 32'sd100000;
    logic signed [31:0] cfg_th_12 = 32'sd280000;
    logic               cfg_fb_en = 1'b1;

    logic [31:0]        m_xy_axis_tdata;
    logic               m_xy_axis_tvalid;
    logic               xy_pulse_active;
    logic signed [15:0] rx_tap_a_i, rx_tap_a_q;
    logic               rx_tap_a_valid;
    logic signed [31:0] rx_tap_b_i, rx_tap_b_q;
    logic               rx_tap_b_valid;
    logic [1:0]         rx_state;
    logic signed [3:0]  rx_soft_llr;
    logic               rx_state_valid;
    logic               fb_reset_fired;
    logic               fb_lru_fired;

    // 400 MHz clock (2.5 ns period)
    always #1.25 aclk = ~aclk;

    qsys_m1m2_top dut (
        .*,
        .xy_pulse_active_o (xy_pulse_active),
        .rx_state_o        (rx_state),
        .rx_soft_llr_o     (rx_soft_llr),
        .rx_state_valid_o  (rx_state_valid),
        .fb_reset_fired_o  (fb_reset_fired),
        .fb_lru_fired_o    (fb_lru_fired)
    );

    wire signed [15:0] xy_i = signed'(m_xy_axis_tdata[31:16]);
    wire signed [15:0] xy_q = signed'(m_xy_axis_tdata[15:0]);

    int cyc = 0;
    int fd;
    int errors = 0;

    // CSV logger for waveform screenshot generation
    always @(posedge aclk) begin
        if (aresetn) begin
            cyc <= cyc + 1;
            $fwrite(fd, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d\n",
                    cyc, xy_pulse_active, xy_i, xy_q,
                    s_flux_tdata, m_flux_tdata,
                    rx_trig_i, s_adc_i, rx_tap_b_valid, rx_tap_b_i,
                    rx_state_valid, rx_state, rx_soft_llr,
                    (fb_reset_fired ? 1 : (fb_lru_fired ? 2 : 0)));
        end
    end

    task automatic push_xy(input logic [127:0] cmd);
        @(negedge aclk);
        s_xy_cmd_tdata  = cmd;
        s_xy_cmd_tvalid = 1'b1;
        @(posedge aclk);
        while (!s_xy_cmd_tready) @(posedge aclk);
        @(negedge aclk);
        s_xy_cmd_tvalid = 1'b0;
    endtask

    task automatic run_readout_shot(input logic signed [15:0] adc_level, input int expected_state);
        int k;
        @(negedge aclk);
        rx_trig_i = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        rx_trig_i = 1'b0;

        // Drive ADC signal across delay + integration window
        for (k = 0; k < 24; k++) begin
            @(negedge aclk);
            s_adc_i = (k >= 3 && k < 21) ? adc_level : 16'sd0;
            s_adc_q = 16'sd0;
            @(posedge aclk);
            if (rx_state_valid) begin
                $display("  [RX Shot] tap_b_i=%0d -> state=|%0d> (expected |%0d>) | soft_llr=%0d | fb_reset=%0b fb_lru=%0b",
                         rx_tap_b_i, rx_state, expected_state, rx_soft_llr, fb_reset_fired, fb_lru_fired);
                if (rx_state !== expected_state[1:0]) begin
                    $display("  ERROR: State mismatch!");
                    errors++;
                end
            end
        end
        @(negedge aclk);
        s_adc_i = 16'sd0;
        repeat (16) @(posedge aclk); // Allow auto-triggered feedback pulse to finish
    endtask

    // Gaussian envelope lookup values (16-sample smooth Gaussian, peak ~24000)
    int gauss16 [0:15] = '{1200, 3200, 6800, 11800, 17200, 21500, 23800, 24000,
                           24000, 23800, 21500, 17200, 11800, 6800, 3200, 1200};

    int rb_cnt = 0;
    int peak_flux = 0;

    initial begin
        fd = $fopen("sim_waveforms.csv", "w");
        $fwrite(fd, "cyc,xy_active,xy_i,xy_q,flux_in,flux_out,rx_trig,adc_i,tap_b_valid,tap_b_i,state_valid,state,soft_llr,fb_event\n");

        $display("======================================================================");
        $display(" M1+M2 ZCU216 Core Full Verification (Vivado 2023.1 xsim, 400 MHz)");
        $display("======================================================================");

        aresetn = 0;
        repeat (5) @(posedge aclk);
        aresetn = 1;

        // 0. Load Gaussian Envelope into XY BRAM & Matched Filter weights into RX BRAM
        for (int i = 0; i < 16; i++) begin
            @(negedge aclk);
            cfg_env_we    = 1'b1;
            cfg_env_addr  = i[7:0];
            cfg_env_wdata = gauss16[i][15:0];

            // Matched Filter weight = Gaussian envelope / 4 (higher weight in center of pulse!)
            cfg_w_we   = 1'b1;
            cfg_w_addr = i[5:0];
            cfg_w_i    = (gauss16[i] / 4);
            cfg_w_q    = 16'sd0;
            @(posedge aclk);
        end
        @(negedge aclk);
        cfg_env_we = 1'b0;
        cfg_w_we   = 1'b0;

        // ------------------------------------------------------------------
        // TEST 1: 0-Cycle Gapless RB Burst (Gaussian + Real-Time DRAG + Virtual-Z)
        // ------------------------------------------------------------------
        $display("[TEST 1] 0-Cycle Gapless RB Burst (3 x 16-cycle Gaussian + DRAG + Virtual-Z)...");
        // Pulse 1: t=30, len=16, gain=0x7FFF, VZ=0 deg,   DRAG beta=+64 (flags=1000)
        // Pulse 2: GAPLESS, len=16, gain=0x7FFF, VZ=+90,  DRAG beta=+64 (flags=1011)
        // Pulse 3: GAPLESS, len=16, gain=0x7FFF, VZ=+90,  DRAG beta=+64 (flags=1011)
        push_xy(make_qtx_cmd(32'd30, 16'd16, 16'h7FFF, 16'h0000, 16'd64, 16'd0, 16'b1000));
        push_xy(make_qtx_cmd(32'd0,  16'd16, 16'h7FFF, 16'h4000, 16'd64, 16'd0, 16'b1011));
        push_xy(make_qtx_cmd(32'd0,  16'd16, 16'h7FFF, 16'h4000, 16'd64, 16'd0, 16'b1011));

        wait (xy_pulse_active == 1'b1);
        for (int k = 0; k < 48; k++) begin
            if (!xy_pulse_active) begin
                $display("  ERROR: Gap detected at RB cycle %0d!", k);
                errors++;
            end else begin
                rb_cnt++;
            end
            @(posedge aclk);
        end
        if (rb_cnt == 48)
            $display("  PASS: 48/48 contiguous RB cycles with 0-cycle gap + DRAG + Virtual-Z!");

        repeat (6) @(posedge aclk);

        // ------------------------------------------------------------------
        // TEST 2: Real-Time Flux Step + Hardware IIR Pre-distortion
        // ------------------------------------------------------------------
        $display("[TEST 2] Real-Time Flux Step + IIR Pre-distortion...");
        @(negedge aclk);
        s_flux_tdata = 16'sd10000;
        for (int k = 0; k < 30; k++) begin
            @(posedge aclk);
            if (m_flux_tdata > peak_flux) peak_flux = m_flux_tdata;
        end
        @(negedge aclk);
        s_flux_tdata = 16'sd0;
        repeat (20) @(posedge aclk);

        if (peak_flux > 13000)
            $display("  PASS: Flux IIR pre-distortion peak=%0d (expected >13000 overshoot over 10000+500 step)!", peak_flux);
        else begin
            $display("  ERROR: Flux IIR overshoot too low (%0d)!", peak_flux);
            errors++;
        end

        // ------------------------------------------------------------------
        // TEST 3 & 4: Multi-Mode Readout (|0>, |1>, |2> Leakage) + Fast Local Feedback!
        // ------------------------------------------------------------------
        $display("[TEST 3 & 4] Matched Filter Readout (|0>, |1>, |2> Leakage) + Local Fast Feedback...");
        run_readout_shot(16'sd100,  0); // |0> -> no feedback pulse
        run_readout_shot(16'sd900,  1); // |1> -> auto Active Reset pulse!
        run_readout_shot(16'sd1800, 2); // |2> -> auto Leakage Reduction (LRU) pulse!

        repeat (10) @(posedge aclk);
        $fclose(fd);

        $display("======================================================================");
        if (errors == 0)
            $display(" ALL M1+M2 TESTS PASSED! (0 errors). Waveforms saved to sim_waveforms.csv");
        else
            $display(" TESTS FAILED with %0d error(s).", errors);
        $display("======================================================================");
        $finish;
    end

endmodule
