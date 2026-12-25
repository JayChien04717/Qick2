// M1 + M2 Integrated Single-Board Top Module (ZCU216 xczu49dr target, 400 MHz)
// Combines:
//  1. qtx_gapless_xy      (0-cycle Gapless RB + BRAM Envelope + Real-Time DRAG + Virtual-Z)
//  2. qtx_flux_predistort (Real-Time Hardware IIR Pre-distortion + Dynamic DC Bias)
//  3. qrx_mux_pipeline    (Tap A Raw TOF -> Tap B Boxcar/Matched Filter -> Tap C 3-State + Soft LLR)
//  4. Fast Local Feedback (|1> -> Active Reset pulse, |2> -> Leakage Reduction pulse, < 20 ns!)
`timescale 1ns / 1ps

module qsys_m1m2_top (
    input  logic         aclk,
    input  logic         aresetn,

    // External Command Stream into XY Drive
    input  logic [127:0] s_xy_cmd_tdata,
    input  logic         s_xy_cmd_tvalid,
    output logic         s_xy_cmd_tready,

    // XY Envelope BRAM Write Port
    input  logic               cfg_env_we,
    input  logic [7:0]         cfg_env_addr,
    input  logic signed [15:0] cfg_env_wdata,

    // Flux Drive Input & IIR Config
    input  logic signed [15:0] s_flux_tdata,
    input  logic               cfg_iir_en,
    input  logic signed [15:0] cfg_one_minus_alpha,
    input  logic signed [15:0] cfg_amp,
    input  logic signed [15:0] cfg_dc_offset,
    output logic signed [15:0] m_flux_tdata,

    // RX ADC Input & Config
    input  logic signed [15:0] s_adc_i,
    input  logic signed [15:0] s_adc_q,
    input  logic               rx_trig_i,
    input  logic [15:0]        cfg_win_delay,
    input  logic [5:0]         cfg_win_len,
    input  logic               cfg_w_we,
    input  logic [5:0]         cfg_w_addr,
    input  logic signed [15:0] cfg_w_i,
    input  logic signed [15:0] cfg_w_q,
    input  logic signed [31:0] cfg_th_01,
    input  logic signed [31:0] cfg_th_12,
    input  logic               cfg_fb_en,         // Enable fast local feedback

    // Outputs
    output logic [31:0]        m_xy_axis_tdata,
    output logic               m_xy_axis_tvalid,
    output logic               xy_pulse_active_o,
    output logic signed [15:0] rx_tap_a_i,
    output logic signed [15:0] rx_tap_a_q,
    output logic               rx_tap_a_valid,
    output logic signed [31:0] rx_tap_b_i,
    output logic signed [31:0] rx_tap_b_q,
    output logic               rx_tap_b_valid,
    output logic [1:0]         rx_state_o,
    output logic signed [3:0]  rx_soft_llr_o,
    output logic               rx_state_valid_o,
    output logic               fb_reset_fired_o,  // Fired Active Reset (|1>)
    output logic               fb_lru_fired_o     // Fired Leakage Reduction (|2>)
);
    import qtx_cmd_pkg::*;

    // Global 32-bit timestamp counter (qctrl_sync_hub role)
    logic [31:0] t_global;
    always_ff @(posedge aclk) begin
        if (!aresetn) t_global <= 32'd0;
        else          t_global <= t_global + 32'd1;
    end

    // Fast Local Feedback Multiplexer (Priority: Local Feedback > External Cmd)
    logic [127:0] mux_cmd_tdata;
    logic         mux_cmd_tvalid;
    logic         mux_cmd_tready;

    wire fb_is_1 = cfg_fb_en && rx_state_valid_o && (rx_state_o == 2'd1);
    wire fb_is_2 = cfg_fb_en && rx_state_valid_o && (rx_state_o == 2'd2);

    // Auto-generated feedback pulses (0-cycle immediate gapless launch!)
    //  |1> -> Active Reset pi-pulse (env_addr=0, len=8, gain=0x6000)
    //  |2> -> Leakage Reduction pulse (env_addr=0, len=10, gain=0x7FFF, phase=90 deg)
    wire [127:0] fb_cmd_1 = make_qtx_cmd(32'd0, 16'd8,  16'h6000, 16'h0000, 16'd0, 16'd0, 16'b0001);
    wire [127:0] fb_cmd_2 = make_qtx_cmd(32'd0, 16'd10, 16'h7FFF, 16'h4000, 16'd0, 16'd0, 16'b0011);

    always_comb begin
        if (fb_is_2) begin
            mux_cmd_tdata   = fb_cmd_2;
            mux_cmd_tvalid  = 1'b1;
            s_xy_cmd_tready = 1'b0;
        end else if (fb_is_1) begin
            mux_cmd_tdata   = fb_cmd_1;
            mux_cmd_tvalid  = 1'b1;
            s_xy_cmd_tready = 1'b0;
        end else begin
            mux_cmd_tdata   = s_xy_cmd_tdata;
            mux_cmd_tvalid  = s_xy_cmd_tvalid;
            s_xy_cmd_tready = mux_cmd_tready;
        end
    end

    assign fb_reset_fired_o = fb_is_1;
    assign fb_lru_fired_o   = fb_is_2;

    // 1. XY Gapless Drive + DRAG + Virtual-Z
    qtx_gapless_xy u_xy (
        .aclk           (aclk),
        .aresetn        (aresetn),
        .t_global       (t_global),
        .cfg_env_we     (cfg_env_we),
        .cfg_env_addr   (cfg_env_addr),
        .cfg_env_wdata  (cfg_env_wdata),
        .s_cmd_tdata    (mux_cmd_tdata),
        .s_cmd_tvalid   (mux_cmd_tvalid),
        .s_cmd_tready   (mux_cmd_tready),
        .m_axis_tdata   (m_xy_axis_tdata),
        .m_axis_tvalid  (m_xy_axis_tvalid),
        .pulse_active_o (xy_pulse_active_o),
        .vz_phase_o     (),
        .fifo_count_o   ()
    );

    // 2. Flux Pre-distortion Engine
    qtx_flux_predistort u_flux (
        .aclk                (aclk),
        .aresetn             (aresetn),
        .s_flux_tdata        (s_flux_tdata),
        .cfg_iir_en          (cfg_iir_en),
        .cfg_one_minus_alpha (cfg_one_minus_alpha),
        .cfg_amp             (cfg_amp),
        .cfg_dc_offset       (cfg_dc_offset),
        .m_flux_tdata        (m_flux_tdata)
    );

    // 3. Multi-Mode Readout Pipeline
    qrx_mux_pipeline u_rx (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_adc_i       (s_adc_i),
        .s_adc_q       (s_adc_q),
        .trig_i        (rx_trig_i),
        .cfg_win_delay (cfg_win_delay),
        .cfg_win_len   (cfg_win_len),
        .cfg_w_we      (cfg_w_we),
        .cfg_w_addr    (cfg_w_addr),
        .cfg_w_i       (cfg_w_i),
        .cfg_w_q       (cfg_w_q),
        .cfg_th_01     (cfg_th_01),
        .cfg_th_12     (cfg_th_12),
        .tap_a_i       (rx_tap_a_i),
        .tap_a_q       (rx_tap_a_q),
        .tap_a_valid   (rx_tap_a_valid),
        .tap_b_i       (rx_tap_b_i),
        .tap_b_q       (rx_tap_b_q),
        .tap_b_valid   (rx_tap_b_valid),
        .state_o       (rx_state_o),
        .soft_llr_o    (rx_soft_llr_o),
        .state_valid_o (rx_state_valid_o)
    );

endmodule
