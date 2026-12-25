// Thin Verilog-2001 top wrapper for clean Vivado IP Packaging (clears IP_Flow 19-5101 warning)
`timescale 1ns / 1ps

module qick2_rx_pipeline_top #(
    parameter integer WIN_ADDR_BITS = 6
)(
    input  wire        s_axi_aclk,
    input  wire        s_axi_aresetn,
    input  wire [5:0]  s_axi_awaddr,
    input  wire [2:0]  s_axi_awprot,
    input  wire        s_axi_awvalid,
    output wire        s_axi_awready,
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output wire        s_axi_wready,
    output wire [1:0]  s_axi_bresp,
    output wire        s_axi_bvalid,
    input  wire        s_axi_bready,
    input  wire [5:0]  s_axi_araddr,
    input  wire [2:0]  s_axi_arprot,
    input  wire        s_axi_arvalid,
    output wire        s_axi_arready,
    output wire [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output wire        s_axi_rvalid,
    input  wire        s_axi_rready,

    input  wire        aclk,
    input  wire        aresetn,
    input  wire        trig_i,
    input  wire        step_sweep_i,

    input  wire [31:0] s_axis_tdata,
    input  wire        s_axis_tvalid,
    output wire        s_axis_tready,

    output wire [31:0] m_axis_tapa_tdata,
    output wire        m_axis_tapa_tvalid,
    input  wire        m_axis_tapa_tready,

    output wire [63:0] m_axis_tapb_tdata,
    output wire        m_axis_tapb_tvalid,
    input  wire        m_axis_tapb_tready,

    output wire [1:0]  state_o,
    output wire [3:0]  soft_llr_o,
    output wire        state_valid_o
);

    qick2_rx_pipeline #(
        .WIN_ADDR_BITS(WIN_ADDR_BITS)
    ) u_core (
        .s_axi_aclk        (s_axi_aclk),
        .s_axi_aresetn     (s_axi_aresetn),
        .s_axi_awaddr      (s_axi_awaddr),
        .s_axi_awprot      (s_axi_awprot),
        .s_axi_awvalid     (s_axi_awvalid),
        .s_axi_awready     (s_axi_awready),
        .s_axi_wdata       (s_axi_wdata),
        .s_axi_wstrb       (s_axi_wstrb),
        .s_axi_wvalid      (s_axi_wvalid),
        .s_axi_wready      (s_axi_wready),
        .s_axi_bresp       (s_axi_bresp),
        .s_axi_bvalid      (s_axi_bvalid),
        .s_axi_bready      (s_axi_bready),
        .s_axi_araddr      (s_axi_araddr),
        .s_axi_arprot      (s_axi_arprot),
        .s_axi_arvalid     (s_axi_arvalid),
        .s_axi_arready     (s_axi_arready),
        .s_axi_rdata       (s_axi_rdata),
        .s_axi_rresp       (s_axi_rresp),
        .s_axi_rvalid      (s_axi_rvalid),
        .s_axi_rready      (s_axi_rready),
        .aclk              (aclk),
        .aresetn           (aresetn),
        .trig_i            (trig_i),
        .step_sweep_i      (step_sweep_i),
        .s_axis_tdata      (s_axis_tdata),
        .s_axis_tvalid     (s_axis_tvalid),
        .s_axis_tready     (s_axis_tready),
        .m_axis_tapa_tdata (m_axis_tapa_tdata),
        .m_axis_tapa_tvalid(m_axis_tapa_tvalid),
        .m_axis_tapa_tready(m_axis_tapa_tready),
        .m_axis_tapb_tdata (m_axis_tapb_tdata),
        .m_axis_tapb_tvalid(m_axis_tapb_tvalid),
        .m_axis_tapb_tready(m_axis_tapb_tready),
        .state_o           (state_o),
        .soft_llr_o        (soft_llr_o),
        .state_valid_o     (state_valid_o),
        .cur_freq_o        ()
    );

endmodule
