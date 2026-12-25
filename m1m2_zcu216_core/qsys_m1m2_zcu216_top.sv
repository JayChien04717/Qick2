// Physical ZCU216 (xczu49dr-ffvf1760-2-e) Wrapper for Full Place, Route & Bitstream Verification
// Uses real ZCU216 differential 300 MHz clock (AR20/AR19), BUFG, and PMOD pins (G15..J14, L17).
// Internal LFSR registers drive all QICK 2.0 core inputs so Vivado routes 100% of all 5 IPs
// without trimming any logic — giving genuine post-route WNS, TNS, WHS, Logic/Route delay & .bit!
`timescale 1ns / 1ps

module qsys_m1m2_zcu216_top (
    input  logic       sysclk_p,
    input  logic       sysclk_n,
    input  logic       rst_trig_in,   // PMOD1_0_LS (L17)
    output logic [7:0] status_out     // PMOD0_0..7_LS (G15..J14)
);
    // Real ZCU216 differential clock input -> global BUFG (307.20 MHz target constraint)
    logic clk_ibuf, aclk;
    IBUFDS u_ibufds (.I(sysclk_p), .IB(sysclk_n), .O(clk_ibuf));
    BUFG   u_bufg   (.I(clk_ibuf), .O(aclk));

    // Synchronize external reset/trigger input
    (* ASYNC_REG = "TRUE" *) logic [1:0] rst_sync;
    always_ff @(posedge aclk) rst_sync <= {rst_sync[0], rst_trig_in};
    wire aresetn = ~rst_sync[1];

    // On-chip LFSR stimulus (keeps 100% of all 5 IPs active & routed inside the FPGA!)
    logic [63:0] lfsr;
    always_ff @(posedge aclk) begin
        if (!aresetn) lfsr <= 64'hACE1_BEEF_1234_5678;
        else          lfsr <= {lfsr[62:0], lfsr[63] ^ lfsr[62] ^ lfsr[60] ^ lfsr[59]};
    end

    // Register Mux tone configs so Vivado routes real registers into qtx_ro_mux_sweep
    logic [31:0]        cfg_mux_f0    [0:3];
    logic [31:0]        cfg_mux_dfreq [0:3];
    logic signed [15:0] cfg_mux_gain  [0:3];
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            for (int i = 0; i < 4; i++) begin
                cfg_mux_f0[i]    <= 32'h0800_0000 + i * 32'h0400_0000;
                cfg_mux_dfreq[i] <= 32'h0040_0000;
                cfg_mux_gain[i]  <= 16'sd4000;
            end
        end else if (lfsr[0]) begin
            cfg_mux_f0[lfsr[2:1]]    <= lfsr[31:0];
            cfg_mux_dfreq[lfsr[4:3]] <= lfsr[63:32];
            cfg_mux_gain[lfsr[6:5]]  <= signed'(lfsr[23:8]);
        end
    end

    logic               xy_tready, xy_tvalid, xy_act;
    logic [31:0]        xy_tdata;
    logic signed [15:0] flux_out, mux_i, mux_q, tapa_i, tapa_q;
    logic               mux_v, tapa_v, tapb_v, st_v, fb_r, fb_l;
    logic signed [31:0] tapb_i, tapb_q;
    logic [1:0]         rx_st;
    logic signed [3:0]  rx_llr;

    qsys_m1m2_top #(.N_MUX_TONES(4)) u_qick2_core (
        .aclk                (aclk),
        .aresetn             (aresetn),
        .s_xy_cmd_tdata      ({lfsr, ~lfsr}),
        .s_xy_cmd_tvalid     (lfsr[7]),
        .s_xy_cmd_tready     (xy_tready),
        .cfg_env_we          (lfsr[8]),
        .cfg_env_addr        (lfsr[16:9]),
        .cfg_env_wdata       (signed'(lfsr[32:17])),
        .s_flux_tdata        (signed'(lfsr[47:32])),
        .cfg_iir_en          (lfsr[48]),
        .cfg_one_minus_alpha (signed'(lfsr[31:16])),
        .cfg_amp             (signed'(lfsr[47:32])),
        .cfg_dc_offset       (signed'(lfsr[63:48])),
        .m_flux_tdata        (flux_out),
        .sweep_reset_i       (lfsr[9]),
        .step_sweep_i        (lfsr[10]),
        .mux_tx_en_i         (lfsr[11]),
        .cfg_mux_tone_en     (lfsr[15:12]),
        .cfg_mux_f0          (cfg_mux_f0),
        .cfg_mux_dfreq       (cfg_mux_dfreq),
        .cfg_mux_gain        (cfg_mux_gain),
        .m_mux_i             (mux_i),
        .m_mux_q             (mux_q),
        .m_mux_valid         (mux_v),
        .cfg_rx_loopback     (lfsr[16]),
        .cfg_ddc_bypass      (lfsr[17]),
        .cfg_rx_f0           (lfsr[49:18]),
        .cfg_rx_dfreq        (lfsr[31:0]),
        .s_adc_i             (signed'(lfsr[15:0])),
        .s_adc_q             (signed'(lfsr[31:16])),
        .rx_trig_i           (lfsr[18]),
        .cfg_win_delay       (lfsr[34:19]),
        .cfg_win_len         (lfsr[40:35]),
        .cfg_w_we            (lfsr[41]),
        .cfg_w_addr          (lfsr[47:42]),
        .cfg_w_i             (signed'(lfsr[15:0])),
        .cfg_w_q             (signed'(lfsr[63:48])),
        .cfg_th_01           (signed'(lfsr[31:0])),
        .cfg_th_12           (signed'(lfsr[63:32])),
        .cfg_fb_en           (lfsr[50]),
        .m_xy_axis_tdata     (xy_tdata),
        .m_xy_axis_tvalid    (xy_tvalid),
        .xy_pulse_active_o   (xy_act),
        .rx_tap_a_i          (tapa_i),
        .rx_tap_a_q          (tapa_q),
        .rx_tap_a_valid      (tapa_v),
        .rx_tap_b_i          (tapb_i),
        .rx_tap_b_q          (tapb_q),
        .rx_tap_b_valid      (tapb_v),
        .rx_state_o          (rx_st),
        .rx_soft_llr_o       (rx_llr),
        .rx_state_valid_o    (st_v),
        .fb_reset_fired_o    (fb_r),
        .fb_lru_fired_o      (fb_l)
    );

    // Fold ALL outputs into registered PMOD0 pins so zero logic is pruned during opt_design
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            status_out <= 8'd0;
        end else begin
            status_out[0] <= ^xy_tdata ^ xy_tvalid ^ xy_tready ^ xy_act;
            status_out[1] <= ^flux_out;
            status_out[2] <= ^mux_i ^ mux_v;
            status_out[3] <= ^mux_q;
            status_out[4] <= ^tapa_i ^ ^tapa_q ^ tapa_v;
            status_out[5] <= ^tapb_i ^ ^tapb_q ^ tapb_v;
            status_out[6] <= ^rx_st ^ ^rx_llr ^ st_v;
            status_out[7] <= fb_r ^ fb_l;
        end
    end

endmodule
