// QICK 2.0 flux generator with high-resolution pre-distortion. One output, 8 real samples per clock.
//
//   tProc command -> pulse player (envelope memory, gain) -> pre-distortion -> dc bias -> RFDC
//
// Register map, word addresses, 32 bit. Coefficients take effect together when CTRL is written.
//   0  CTRL        [0] enable pre-distortion  [1] clear pole states  [2] clear the saturation flag
//   1  START_ADDR  first envelope sample to load        2  WE  [0] envelope load enable
//   3  DC          signed 16 bit bias, added after the pre-distortion
//   4  STATUS (RO) [0] output saturated since last clear [1] last CTRL write is active
//   5  ID (RO)     0x46580100 | N_FAST << 4 | N_SLOW    6  BS  sum of the slow amplitudes
//   16+20*i  fast pole i: w11 w21 w22 w41 w42 w43 w44 a1..a8 la1 la2 g(+e) b
//   64+4*i   slow pole i: la1 la2 g(+e) b
//   A write that follows CTRL waits on the bus until the update is taken, normally a few AXI clocks.
//   Coefficients are signed Q0.17 in [17:0]. For g the extra right shift e is in [23:20].
`timescale 1ns / 1ps
`default_nettype none
module qick2_flux_predist #(
    parameter integer N      = 9,      // envelope memory: 2^N clocks (8 samples each)
    parameter integer N_FAST = 1,      // 1..2
    parameter integer N_SLOW = 3       // 1..8
) (
    input  wire         s_axi_aclk,
    input  wire         s_axi_aresetn,
    input  wire [8:0]   s_axi_awaddr,
    input  wire [2:0]   s_axi_awprot,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,
    input  wire [31:0]  s_axi_wdata,
    input  wire [3:0]   s_axi_wstrb,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,
    output wire [1:0]   s_axi_bresp,
    output wire         s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire [8:0]   s_axi_araddr,
    input  wire [2:0]   s_axi_arprot,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output wire [31:0]  s_axi_rdata,
    output wire [1:0]   s_axi_rresp,
    output wire         s_axi_rvalid,
    input  wire         s_axi_rready,

    // Envelope load (DMA): one sample per beat, low 16 bits used.
    input  wire         s0_axis_aclk,
    input  wire         s0_axis_aresetn,
    input  wire [31:0]  s0_axis_tdata,
    input  wire         s0_axis_tvalid,
    output wire         s0_axis_tready,

    // Fabric clock of the DAC tile.
    input  wire         aclk,
    input  wire         aresetn,
    input  wire [159:0] s1_axis_tdata,
    input  wire         s1_axis_tvalid,
    output wire         s1_axis_tready,
    output wire [127:0] m_axis_tdata,
    output wire         m_axis_tvalid,
    input  wire         m_axis_tready
);
    qick2_flux_core #(.N(N), .N_FAST(N_FAST), .N_SLOW(N_SLOW)) u_core (
        .s_axi_aclk(s_axi_aclk), .s_axi_aresetn(s_axi_aresetn),
        .s_axi_awaddr(s_axi_awaddr[8:2]), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
        .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr[8:2]), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .s0_axis_aclk(s0_axis_aclk), .s0_axis_aresetn(s0_axis_aresetn), .s0_axis_tdata(s0_axis_tdata[15:0]),
        .s0_axis_tvalid(s0_axis_tvalid), .s0_axis_tready(s0_axis_tready),
        .aclk(aclk), .aresetn(aresetn),
        .s1_axis_tdata(s1_axis_tdata), .s1_axis_tvalid(s1_axis_tvalid), .s1_axis_tready(s1_axis_tready),
        .m_axis_tdata(m_axis_tdata));
    assign s_axi_bresp   = 2'b00;
    assign s_axi_rresp   = 2'b00;
    assign m_axis_tvalid = 1'b1;       // the RFDC takes a word on every clock
endmodule
`default_nettype wire
