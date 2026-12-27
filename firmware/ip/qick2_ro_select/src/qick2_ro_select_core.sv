// Core of qick2_ro_select: see qick2_ro_select.v for the description and the registers.
`timescale 1ns / 1ps
`default_nettype none
module qick2_ro_select_core (
    input  wire         s_axi_aclk, s_axi_aresetn,
    input  wire [3:0]   s_axi_awaddr,               // word address
    input  wire         s_axi_awvalid,
    output reg          s_axi_awready,
    input  wire [31:0]  s_axi_wdata,
    input  wire         s_axi_wvalid,
    output reg          s_axi_wready,
    output reg          s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire [3:0]   s_axi_araddr,
    input  wire         s_axi_arvalid,
    output reg          s_axi_arready,
    output reg  [31:0]  s_axi_rdata,
    output reg          s_axi_rvalid,
    input  wire         s_axi_rready,

    input  wire         a_aclk, a_aresetn,          // ADC A
    input  wire         sa_valid,
    input  wire [255:0] sa_data,
    input  wire         aclk, aresetn,              // ADC B and the readout buffers
    input  wire         sb_valid,
    input  wire [255:0] sb_data,
    output reg  [7:0]   m_valid,
    output reg  [255:0] m_data
);
    localparam [31:0] ID = 32'h524F5301;

    // ---- registers ----------------------------------------------------------------------------------
    reg  [7:0] sel = 0;
    reg        clr = 0;                             // toggles to clear the flags
    wire [1:0] flags;                               // {samples from A seen, overflow}, in the aclk domain
    (* ASYNC_REG = "TRUE" *) reg [1:0] f0 = 0, f1 = 0;
    initial begin s_axi_awready = 0;  s_axi_wready = 0;  s_axi_bvalid = 0;  s_axi_arready = 0;  s_axi_rvalid = 0;  s_axi_rdata = 0; end
    wire wr = s_axi_awvalid && s_axi_wvalid && !s_axi_awready && !s_axi_bvalid;
    wire rd = s_axi_arvalid && !s_axi_arready && !s_axi_rvalid;
    always @(posedge s_axi_aclk) begin
        f0 <= flags;  f1 <= f0;
        if (!s_axi_aresetn) begin
            sel <= 0;  s_axi_awready <= 0;  s_axi_wready <= 0;  s_axi_bvalid <= 0;  s_axi_arready <= 0;  s_axi_rvalid <= 0;
        end else begin
            s_axi_awready <= wr;  s_axi_wready <= wr;
            if (s_axi_awready) begin
                s_axi_bvalid <= 1;
                if (s_axi_awaddr == 0) sel <= s_axi_wdata[7:0];
                if (s_axi_awaddr == 1) clr <= !clr;
            end else if (s_axi_bready) s_axi_bvalid <= 0;
            s_axi_arready <= rd;
            if (s_axi_arready) begin
                s_axi_rvalid <= 1;
                case (s_axi_araddr)
                    4'd0:    s_axi_rdata <= {24'd0, sel};
                    4'd1:    s_axi_rdata <= {30'd0, f1};
                    4'd2:    s_axi_rdata <= ID;
                    default: s_axi_rdata <= 0;
                endcase
            end else if (s_axi_rready) s_axi_rvalid <= 0;
        end
    end

    // ---- ADC A to the buffer clock. All 8 outputs of a filter bank are valid together: one FIFO. ----
    wire         busy_w, full, empty, busy_r;
    wire [255:0] fd;
    reg          va = 0;  reg [255:0] da = 0;
    reg          ovf = 0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] ca = 0;
    always @(posedge a_aclk) begin
        va <= sa_valid;  da <= sa_data;
        ca <= {ca[1:0], clr};
        if (ca[2] != ca[1] || !a_aresetn) ovf <= 0;
        else if (va && full && !busy_w)   ovf <= 1;
    end
    xpm_fifo_async #(
        .FIFO_MEMORY_TYPE("distributed"), .FIFO_WRITE_DEPTH(16), .WRITE_DATA_WIDTH(256), .READ_DATA_WIDTH(256),
        .READ_MODE("fwft"), .FIFO_READ_LATENCY(0), .CDC_SYNC_STAGES(2), .RELATED_CLOCKS(0), .USE_ADV_FEATURES("0000")
    ) u_fifo (
        .rst(!a_aresetn), .wr_clk(a_aclk), .wr_en(va && !full && !busy_w), .din(da), .full(full), .wr_rst_busy(busy_w),
        .rd_clk(aclk), .rd_en(!empty && !busy_r), .dout(fd), .empty(empty), .rd_rst_busy(busy_r),
        .sleep(1'b0), .injectsbiterr(1'b0), .injectdbiterr(1'b0),
        .almost_empty(), .almost_full(), .data_valid(), .dbiterr(), .overflow(), .prog_empty(), .prog_full(),
        .rd_data_count(), .sbiterr(), .underflow(), .wr_ack(), .wr_data_count());

    // ---- one switch per channel ---------------------------------------------------------------------
    (* ASYNC_REG = "TRUE" *) reg [7:0] s0 = 0, s1 = 0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] cb = 0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ov = 0;
    reg          a_v = 0, b_v = 0, seen = 0;
    reg  [255:0] a_d = 0, b_d = 0;
    integer i;
    initial begin m_valid = 0;  m_data = 0; end
    always @(posedge aclk) begin
        s0  <= sel;  s1 <= s0;
        a_v <= !empty && !busy_r;  a_d <= fd;
        b_v <= sb_valid;           b_d <= sb_data;
        for (i = 0; i < 8; i = i + 1) begin
            m_valid[i]        <= s1[i] ? a_v : b_v;
            m_data[32*i +: 32] <= s1[i] ? a_d[32*i +: 32] : b_d[32*i +: 32];
        end
        if (!aresetn) m_valid <= 0;
        ov <= {ov[0], ovf};
        cb <= {cb[1:0], clr};
        if (cb[2] != cb[1] || !aresetn) seen <= 0;
        else if (a_v)                   seen <= 1;
    end
    assign flags = {seen, ov[1]};
endmodule
`default_nettype wire
