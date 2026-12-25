// QICK 2.0 Packaged Vivado IP Top: qick2_rx_pipeline
// VLNV: QICK2:QICK2:qick2_rx_pipeline:1.0
// Interfaces:
//  - S_AXI (AXI4-Lite Slave, s_axi_aclk) -> matches qickv2.drivers.qick2_drivers.QrxMuxPipeline (0x00..0x28)
//  - S_AXIS (32-bit {I[15:0], Q[15:0]} from ADC / PFB, aclk)
//  - M_AXIS_TAP_A (32-bit Raw/Decimated TOF trace, aclk)
//  - M_AXIS_TAP_B (64-bit {I[31:0], Q[31:0]} Boxcar / Matched Filter result, aclk)
//  - Tap C fast local feedback ports (state_o[1:0], soft_llr_o[3:0], state_valid_o)
`timescale 1ns / 1ps

module qick2_rx_pipeline #(
    parameter int WIN_ADDR_BITS = 6
)(
    // AXI4-Lite Slave Control Interface (PS clock domain)
    input  logic        s_axi_aclk,
    input  logic        s_axi_aresetn,
    input  logic [5:0]  s_axi_awaddr,
    input  logic [2:0]  s_axi_awprot,
    input  logic        s_axi_awvalid,
    output logic        s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0]  s_axi_wstrb,
    input  logic        s_axi_wvalid,
    output logic        s_axi_wready,
    output logic [1:0]  s_axi_bresp,
    output logic        s_axi_bvalid,
    input  logic        s_axi_bready,
    input  logic [5:0]  s_axi_araddr,
    input  logic [2:0]  s_axi_arprot,
    input  logic        s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0]  s_axi_rresp,
    output logic        s_axi_rvalid,
    input  logic        s_axi_rready,

    // Fast Data Clock Domain (307.20 MHz ZCU216 unified clock)
    input  logic        aclk,
    input  logic        aresetn,
    input  logic        trig_i,
    input  logic        step_sweep_i,

    // S_AXIS Input ({I[15:0], Q[15:0]})
    input  logic [31:0] s_axis_tdata,
    input  logic        s_axis_tvalid,
    output logic        s_axis_tready,

    // M_AXIS_TAP_A (Raw/Decimated TOF Trace)
    output logic [31:0] m_axis_tapa_tdata,
    output logic        m_axis_tapa_tvalid,
    input  logic        m_axis_tapa_tready,

    // M_AXIS_TAP_B (Integrated IQ: {I[31:0], Q[31:0]})
    output logic [63:0] m_axis_tapb_tdata,
    output logic        m_axis_tapb_tvalid,
    input  logic        m_axis_tapb_tready,

    // Tap C Fast Local Feedback (< 20 ns)
    output logic [1:0]  state_o,
    output logic [3:0]  soft_llr_o,
    output logic        state_valid_o
);
    // -------------------------------------------------------------------------
    // 1. Lightweight AXI4-Lite Slave Register File (matches QrxMuxPipeline!)
    // -------------------------------------------------------------------------
    logic [31:0] reg_ctrl, reg_win_cfg, reg_rx_f0, reg_rx_dfreq;
    logic [31:0] reg_th_01, reg_th_12, reg_w_addr, reg_w_data;
    logic        w_write_pulse_axi;

    logic [31:0] last_i_sync, last_q_sync, last_stat_sync;

    // Simple AXI-Lite write channel
    logic aw_en;
    always_ff @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            s_axi_awready     <= 1'b0;
            s_axi_wready      <= 1'b0;
            s_axi_bvalid      <= 1'b0;
            s_axi_bresp       <= 2'b00;
            aw_en             <= 1'b1;
            reg_ctrl          <= 32'd0;
            reg_win_cfg       <= {10'd0, 6'd16, 16'd4};
            reg_rx_f0         <= 32'd0;
            reg_rx_dfreq      <= 32'd0;
            reg_th_01         <= 32'd100000;
            reg_th_12         <= 32'd280000;
            reg_w_addr        <= 32'd0;
            reg_w_data        <= 32'd0;
            w_write_pulse_axi <= 1'b0;
        end else begin
            w_write_pulse_axi <= 1'b0;

            if (!s_axi_awready && s_axi_awvalid && s_axi_wvalid && aw_en) begin
                s_axi_awready <= 1'b1;
                s_axi_wready  <= 1'b1;
                aw_en         <= 1'b0;
                case (s_axi_awaddr[5:2])
                    4'h0: reg_ctrl     <= s_axi_wdata;
                    4'h1: reg_win_cfg  <= s_axi_wdata;
                    4'h2: reg_rx_f0    <= s_axi_wdata;
                    4'h3: reg_rx_dfreq <= s_axi_wdata;
                    4'h4: reg_th_01    <= s_axi_wdata;
                    4'h5: reg_th_12    <= s_axi_wdata;
                    4'h6: reg_w_addr   <= s_axi_wdata;
                    4'h7: begin
                        reg_w_data        <= s_axi_wdata;
                        w_write_pulse_axi <= 1'b1;
                    end
                    default: ;
                endcase
            end else begin
                s_axi_awready <= 1'b0;
                s_axi_wready  <= 1'b0;
                if (s_axi_bready && s_axi_bvalid)
                    aw_en <= 1'b1;
            end

            if (s_axi_awready && s_axi_awvalid && s_axi_wready && s_axi_wvalid && !s_axi_bvalid) begin
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;
            end else if (s_axi_bready && s_axi_bvalid) begin
                s_axi_bvalid <= 1'b0;
            end
        end
    end

    // Simple AXI-Lite read channel
    always_ff @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rresp   <= 2'b00;
            s_axi_rdata   <= 32'd0;
        end else begin
            if (!s_axi_arready && s_axi_arvalid) begin
                s_axi_arready <= 1'b1;
                s_axi_rvalid  <= 1'b1;
                s_axi_rresp   <= 2'b00;
                case (s_axi_araddr[5:2])
                    4'h0: s_axi_rdata <= reg_ctrl;
                    4'h1: s_axi_rdata <= reg_win_cfg;
                    4'h2: s_axi_rdata <= reg_rx_f0;
                    4'h3: s_axi_rdata <= reg_rx_dfreq;
                    4'h4: s_axi_rdata <= reg_th_01;
                    4'h5: s_axi_rdata <= reg_th_12;
                    4'h6: s_axi_rdata <= reg_w_addr;
                    4'h7: s_axi_rdata <= reg_w_data;
                    4'h8: s_axi_rdata <= last_i_sync;
                    4'h9: s_axi_rdata <= last_q_sync;
                    4'hA: s_axi_rdata <= last_stat_sync;
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else begin
                s_axi_arready <= 1'b0;
                if (s_axi_rvalid && s_axi_rready)
                    s_axi_rvalid <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 2. 2-FF CDC Sync for Weight Write Toggle & Sweep Reset (AXI -> Fast Clk)
    // -------------------------------------------------------------------------
    logic w_tgl_axi;
    always_ff @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) w_tgl_axi <= 1'b0;
        else if (w_write_pulse_axi) w_tgl_axi <= ~w_tgl_axi;
    end

    (* ASYNC_REG = "TRUE" *) logic [2:0] w_tgl_sync;
    (* ASYNC_REG = "TRUE" *) logic [1:0] swp_rst_sync, swp_step_sync;
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            w_tgl_sync    <= 3'b000;
            swp_rst_sync  <= 2'b00;
            swp_step_sync <= 2'b00;
        end else begin
            w_tgl_sync    <= {w_tgl_sync[1:0], w_tgl_axi};
            swp_rst_sync  <= {swp_rst_sync[0], reg_ctrl[2]};
            swp_step_sync <= {swp_step_sync[0], reg_ctrl[3]};
        end
    end
    wire cfg_w_we_fast = w_tgl_sync[2] ^ w_tgl_sync[1];

    // -------------------------------------------------------------------------
    // 3. Instantiate Dynamic DDC + 4-Tap Multi-Mode Readout Pipeline
    // -------------------------------------------------------------------------
    logic signed [15:0] bb_i, bb_q;
    logic signed [15:0] tapa_i, tapa_q;
    logic               tapa_v;
    logic signed [31:0] tapb_i, tapb_q;
    logic               tapb_v;
    logic signed [3:0]  soft_llr_s;

    qrx_dyn_ddc u_ddc (
        .aclk           (aclk),
        .aresetn        (aresetn),
        .sweep_reset_i  (swp_rst_sync[1]),
        .step_sweep_i   (step_sweep_i | swp_step_sync[1]),
        .cfg_ddc_bypass (reg_ctrl[0]),
        .cfg_f0         (reg_rx_f0),
        .cfg_dfreq      (reg_rx_dfreq),
        .s_in_i         (signed'(s_axis_tdata[31:16])),
        .s_in_q         (signed'(s_axis_tdata[15:0])),
        .m_bb_i         (bb_i),
        .m_bb_q         (bb_q),
        .cur_freq_o     ()
    );

    qrx_mux_pipeline #(.WIN_ADDR_BITS(WIN_ADDR_BITS)) u_pipe (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_adc_i       (bb_i),
        .s_adc_q       (bb_q),
        .trig_i        (trig_i),
        .cfg_win_delay (reg_win_cfg[15:0]),
        .cfg_win_len   (reg_win_cfg[21:16]),
        .cfg_w_we      (cfg_w_we_fast),
        .cfg_w_addr    (reg_w_addr[WIN_ADDR_BITS-1:0]),
        .cfg_w_i       (signed'(reg_w_data[31:16])),
        .cfg_w_q       (signed'(reg_w_data[15:0])),
        .cfg_th_01     (signed'(reg_th_01)),
        .cfg_th_12     (signed'(reg_th_12)),
        .tap_a_i       (tapa_i),
        .tap_a_q       (tapa_q),
        .tap_a_valid   (tapa_v),
        .tap_b_i       (tapb_i),
        .tap_b_q       (tapb_q),
        .tap_b_valid   (tapb_v),
        .state_o       (state_o),
        .soft_llr_o    (soft_llr_s),
        .state_valid_o (state_valid_o)
    );

    // Latch last readout result for AXI-Lite quick inspection
    logic [31:0] last_i_fast, last_q_fast, last_stat_fast;
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            last_i_fast    <= 32'd0;
            last_q_fast    <= 32'd0;
            last_stat_fast <= 32'd0;
        end else begin
            if (tapb_v) begin
                last_i_fast <= tapb_i;
                last_q_fast <= tapb_q;
            end
            if (state_valid_o) begin
                last_stat_fast <= {24'd0, soft_llr_s, 2'd0, state_o};
            end
        end
    end

    always_ff @(posedge s_axi_aclk) begin
        last_i_sync    <= last_i_fast;
        last_q_sync    <= last_q_fast;
        last_stat_sync <= last_stat_fast;
    end

    assign s_axis_tready      = 1'b1;
    assign m_axis_tapa_tdata  = {tapa_i, tapa_q};
    assign m_axis_tapa_tvalid = tapa_v;
    assign m_axis_tapb_tdata  = {tapb_i, tapb_q};
    assign m_axis_tapb_tvalid = tapb_v;
    assign soft_llr_o         = soft_llr_s;

endmodule
