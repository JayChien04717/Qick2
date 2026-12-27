// Chooses, for each of 8 readout channels, between the filter banks of two ADCs that run at different sample rates.
//
//   sa0..sa7   outputs of the filter bank behind ADC A, on a_aclk
//   sb0..sb7   outputs of the filter bank behind ADC B, on aclk
//   m0..m7     to the 8 readout buffers, on aclk: m_k = SEL[k] ? sa_k : sb_k
//
// axis_pfb_readout_v4 delivers one sample every 8 clocks, so either ADC may be the faster one. Only a source with a sample
// on every clock would need a_aclk to be no faster than aclk; losing samples sets STATUS[0].
//
// Registers (word address; byte address = 4 * word)
//    0  SEL     bit k: 0 = channel k from ADC B (default), 1 = from ADC A. Change it only while no readout is running.
//    1  STATUS  bit 0: samples of ADC A were lost, bit 1: samples of ADC A arrived, both since the last write to it
//    2  ID      0x524F5301
`timescale 1ns / 1ps
module qick2_ro_select (
    input  wire         s_axi_aclk,
    input  wire         s_axi_aresetn,
    input  wire [5:0]   s_axi_awaddr,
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
    input  wire [5:0]   s_axi_araddr,
    input  wire [2:0]   s_axi_arprot,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output wire [31:0]  s_axi_rdata,
    output wire [1:0]   s_axi_rresp,
    output wire         s_axi_rvalid,
    input  wire         s_axi_rready,

    input  wire         a_aclk,
    input  wire         a_aresetn,
    input  wire         sa0_axis_tvalid,
    input  wire [31:0]  sa0_axis_tdata,
    input  wire         sa1_axis_tvalid,
    input  wire [31:0]  sa1_axis_tdata,
    input  wire         sa2_axis_tvalid,
    input  wire [31:0]  sa2_axis_tdata,
    input  wire         sa3_axis_tvalid,
    input  wire [31:0]  sa3_axis_tdata,
    input  wire         sa4_axis_tvalid,
    input  wire [31:0]  sa4_axis_tdata,
    input  wire         sa5_axis_tvalid,
    input  wire [31:0]  sa5_axis_tdata,
    input  wire         sa6_axis_tvalid,
    input  wire [31:0]  sa6_axis_tdata,
    input  wire         sa7_axis_tvalid,
    input  wire [31:0]  sa7_axis_tdata,

    input  wire         aclk,
    input  wire         aresetn,
    input  wire         sb0_axis_tvalid,
    input  wire [31:0]  sb0_axis_tdata,
    input  wire         sb1_axis_tvalid,
    input  wire [31:0]  sb1_axis_tdata,
    input  wire         sb2_axis_tvalid,
    input  wire [31:0]  sb2_axis_tdata,
    input  wire         sb3_axis_tvalid,
    input  wire [31:0]  sb3_axis_tdata,
    input  wire         sb4_axis_tvalid,
    input  wire [31:0]  sb4_axis_tdata,
    input  wire         sb5_axis_tvalid,
    input  wire [31:0]  sb5_axis_tdata,
    input  wire         sb6_axis_tvalid,
    input  wire [31:0]  sb6_axis_tdata,
    input  wire         sb7_axis_tvalid,
    input  wire [31:0]  sb7_axis_tdata,
    output wire         m0_axis_tvalid,
    output wire [31:0]  m0_axis_tdata,
    output wire         m1_axis_tvalid,
    output wire [31:0]  m1_axis_tdata,
    output wire         m2_axis_tvalid,
    output wire [31:0]  m2_axis_tdata,
    output wire         m3_axis_tvalid,
    output wire [31:0]  m3_axis_tdata,
    output wire         m4_axis_tvalid,
    output wire [31:0]  m4_axis_tdata,
    output wire         m5_axis_tvalid,
    output wire [31:0]  m5_axis_tdata,
    output wire         m6_axis_tvalid,
    output wire [31:0]  m6_axis_tdata,
    output wire         m7_axis_tvalid,
    output wire [31:0]  m7_axis_tdata
);
    assign s_axi_bresp = 2'b00;
    assign s_axi_rresp = 2'b00;
    qick2_ro_select_core u_core (
        .s_axi_aclk(s_axi_aclk), .s_axi_aresetn(s_axi_aresetn),
        .s_axi_awaddr(s_axi_awaddr[5:2]), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
        .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr[5:2]), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .a_aclk(a_aclk), .a_aresetn(a_aresetn), .sa_valid(sa0_axis_tvalid),
        .sa_data({sa7_axis_tdata, sa6_axis_tdata, sa5_axis_tdata, sa4_axis_tdata, sa3_axis_tdata, sa2_axis_tdata, sa1_axis_tdata, sa0_axis_tdata}),
        .aclk(aclk), .aresetn(aresetn), .sb_valid(sb0_axis_tvalid),
        .sb_data({sb7_axis_tdata, sb6_axis_tdata, sb5_axis_tdata, sb4_axis_tdata, sb3_axis_tdata, sb2_axis_tdata, sb1_axis_tdata, sb0_axis_tdata}),
        .m_valid({m7_axis_tvalid, m6_axis_tvalid, m5_axis_tvalid, m4_axis_tvalid, m3_axis_tvalid, m2_axis_tvalid, m1_axis_tvalid, m0_axis_tvalid}),
        .m_data({m7_axis_tdata, m6_axis_tdata, m5_axis_tdata, m4_axis_tdata, m3_axis_tdata, m2_axis_tdata, m1_axis_tdata, m0_axis_tdata}));
endmodule
