// 8-tone readout generator for direct RF synthesis: 16 real samples per clock (7.86432 GSPS at 491.52 MHz).
// Ports, command format and registers 0-24 are those of axis_sg_mux8_v1.
//
//   y[n] = window[n] * sum of enabled tones  gain_t * cos(2 pi (pinc_t * n + poff_t) / 2**32)
//
// n counts samples since configuration, so a tone keeps its phase between pulses and across updates.
// The sum has full precision; it saturates when the gains of the enabled tones add up to more than 1.
//
// Command (s_axis): {mask[39:32], nsamp[31:0]}, nsamp in clocks, 2 or more (QICK uses 3 or more).
// The first sample leaves 32 clocks (65 ns) after the command is accepted.
//
// Registers (word address; byte address = 4 * word)
//    0- 7 PINC   frequency, 2**32 = sample rate
//    8-15 POFF   phase, 2**32 = 360 degrees
//   16-23 GAIN   signed 16 bit, 32767 = full scale
//   24    WE     0 -> 1 applies PINC, POFF, GAIN and RAMP together, 0.55 us later, on one sample
//   25    RAMP   length of each window edge in clocks, 0 (rectangular, default) to 64
//   26    WIN_ADDR  0-511; WIN_DATA increments it
//   27    WIN_DATA  two window samples, 65536 = 1; word = 8 * clock + pair. Write only while idle.
//   28    STATUS (read) bit 0: output saturated since the last update; bit 1: last update is active
//   29    ID     (read) 0x4D583810
`timescale 1ns / 1ps
module axis_sg_mux8_v3 #(parameter N_DDS = 16) (           // N_DDS is fixed; QICK reads it from the HWH
    input  wire         s_axi_aclk,
    input  wire         s_axi_aresetn,
    input  wire [7:0]   s_axi_awaddr,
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
    input  wire [7:0]   s_axi_araddr,
    input  wire [2:0]   s_axi_arprot,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output wire [31:0]  s_axi_rdata,
    output wire [1:0]   s_axi_rresp,
    output wire         s_axi_rvalid,
    input  wire         s_axi_rready,

    input  wire         aclk,
    input  wire         aresetn,
    output wire         s_axis_tready,
    input  wire         s_axis_tvalid,
    input  wire [39:0]  s_axis_tdata,
    input  wire         m_axis_tready,                    // ignored, the DAC never waits
    output wire         m_axis_tvalid,                    // high during pulses, as in axis_sg_mux8_v1
    output wire [255:0] m_axis_tdata
);
    assign s_axi_bresp = 2'b00;
    assign s_axi_rresp = 2'b00;
    mx_core u_core (
        .s_axi_aclk(s_axi_aclk), .s_axi_aresetn(s_axi_aresetn),
        .s_axi_awaddr(s_axi_awaddr[7:2]), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
        .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr[7:2]), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .aclk(aclk), .aresetn(aresetn),
        .s_axis_tdata(s_axis_tdata), .s_axis_tvalid(s_axis_tvalid), .s_axis_tready(s_axis_tready),
        .m_axis_tdata(m_axis_tdata), .m_axis_tvalid(m_axis_tvalid));
endmodule
