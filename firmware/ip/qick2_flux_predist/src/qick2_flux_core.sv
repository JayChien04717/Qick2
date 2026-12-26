// Registers, clock crossings, envelope memory; connects the pulse player to the pre-distortion.
`timescale 1ns / 1ps
`default_nettype none
module qick2_flux_core #(
    parameter integer N = 9, parameter integer N_FAST = 1, parameter integer N_SLOW = 3
) (
    input  wire         s_axi_aclk, s_axi_aresetn,
    input  wire [6:0]   s_axi_awaddr,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,
    input  wire [31:0]  s_axi_wdata,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,
    output reg          s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire [6:0]   s_axi_araddr,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output reg  [31:0]  s_axi_rdata,
    output reg          s_axi_rvalid,
    input  wire         s_axi_rready,
    input  wire         s0_axis_aclk, s0_axis_aresetn,
    input  wire [15:0]  s0_axis_tdata,
    input  wire         s0_axis_tvalid,
    output wire         s0_axis_tready,
    input  wire         aclk, aresetn,
    input  wire [159:0] s1_axis_tdata,
    input  wire         s1_axis_tvalid,
    output wire         s1_axis_tready,
    output wire [127:0] m_axis_tdata
);
    localparam integer FB = 16, FS = 20, SB = 64;       // coefficient map, see the top file
    genvar i, j;
    integer k;

    // ---- AXI4-Lite ---------------------------------------------------------------------------
    reg  [23:0] cfg [0:127];                            // plain registers, unused ones are trimmed
    reg  [31:0] r_start = 0;
    reg  [2:0]  r_ctrl = 0;
    reg         r_we = 0, upd_t = 0, pend = 0;
    reg  [15:0] r_dc = 0;
    reg  [17:0] r_bs = 0;
    wire        ack_s, sat_s;
    initial for (k = 0; k < 128; k = k + 1) cfg[k] = 0;

    // The fabric clock reads these registers directly, so they must not change until it has taken them.
    // Writes therefore wait while an update is on its way (a few clocks). If the fabric clock is
    // stopped the wait ends after 64 clocks, so the bus never hangs; the update then stays pending.
    wire        busy = pend || (ack_s != upd_t);
    wire        aw   = s_axi_awvalid && s_axi_wvalid && !s_axi_bvalid;
    reg  [6:0]  hold = 0;
    wire        wr   = aw && (!busy || hold[6]);
    always @(posedge s_axi_aclk) hold <= (!s_axi_aresetn || !aw || wr) ? 7'd0 : hold + 1'b1;
    assign s_axi_awready = wr;
    assign s_axi_wready  = wr;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            s_axi_bvalid <= 0;  r_start <= 0;  r_ctrl <= 0;  r_we <= 0;  r_dc <= 0;  r_bs <= 0;  upd_t <= 0;  pend <= 0;
        end else begin
            if (s_axi_bready) s_axi_bvalid <= 0;
            // one clock after CTRL, so CTRL is already stable; a second request waits for the first
            if (wr && s_axi_awaddr == 7'd0)  pend <= 1;
            else if (pend && ack_s == upd_t) begin upd_t <= ~upd_t;  pend <= 0; end
            if (wr) begin
                s_axi_bvalid <= 1;
                case (s_axi_awaddr)
                    7'd0: begin r_ctrl <= s_axi_wdata[2:0]; end
                    7'd1: r_start <= s_axi_wdata;
                    7'd2: r_we    <= s_axi_wdata[0];
                    7'd3: r_dc    <= s_axi_wdata[15:0];
                    7'd6: r_bs    <= s_axi_wdata[17:0];
                    default: ;
                endcase
            end
        end
        if (wr && s_axi_awaddr >= FB) cfg[s_axi_awaddr] <= s_axi_wdata[23:0];
    end
    assign s_axi_arready = s_axi_arvalid && !s_axi_rvalid;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) s_axi_rvalid <= 0;
        else if (s_axi_arready) s_axi_rvalid <= 1;
        else if (s_axi_rready)  s_axi_rvalid <= 0;
        if (s_axi_arready)
            case (s_axi_araddr)
                7'd0: s_axi_rdata <= {31'd0, r_ctrl[0]};
                7'd1: s_axi_rdata <= r_start;
                7'd2: s_axi_rdata <= {31'd0, r_we};
                7'd3: s_axi_rdata <= {{16{r_dc[15]}}, r_dc};
                7'd4: s_axi_rdata <= {30'd0, !busy, sat_s};
                7'd5: s_axi_rdata <= 32'h46580100 | (N_FAST << 4) | N_SLOW;
                7'd6: s_axi_rdata <= {{14{r_bs[17]}}, r_bs};
                default: s_axi_rdata <= {8'd0, cfg[s_axi_araddr]};
            endcase
    end

    // ---- to the fabric clock: only the toggle is synchronised; the values it covers are stable ---
    wire upd_s;
    reg  upd_d = 0;
    fx_sync u_upd (.clk(aclk), .d(upd_t), .q(upd_s));
    fx_sync u_ack (.clk(s_axi_aclk), .d(upd_d), .q(ack_s));
    wire load = upd_s ^ upd_d;
    reg  signed [17:0] cf [0:N_FAST-1][0:18];
    reg  signed [17:0] cs [0:N_SLOW-1][0:3];
    reg  [3:0]         ef [0:N_FAST-1];
    reg  [3:0]         es [0:N_SLOW-1];
    reg  signed [17:0] bs = 0;
    reg  signed [15:0] dc = 0;
    generate
        for (i = 0; i < N_FAST; i = i + 1) begin : g_cf
            for (j = 0; j < 19; j = j + 1) begin : r
                initial cf[i][j] = 0;
                always @(posedge aclk) if (!aresetn) cf[i][j] <= 0;
                    else if (load) cf[i][j] <= (j == 18 && !r_ctrl[0]) ? 18'd0 : cfg[FB + FS*i + j][17:0];
            end
            initial ef[i] = 0;
            always @(posedge aclk) if (load) ef[i] <= cfg[FB + FS*i + 17][23:20];
        end
        for (i = 0; i < N_SLOW; i = i + 1) begin : g_cs
            for (j = 0; j < 4; j = j + 1) begin : r
                initial cs[i][j] = 0;
                always @(posedge aclk) if (!aresetn) cs[i][j] <= 0;
                    else if (load) cs[i][j] <= (j == 3 && !r_ctrl[0]) ? 18'd0 : cfg[SB + 4*i + j][17:0];
            end
            initial es[i] = 0;
            always @(posedge aclk) if (load) es[i] <= cfg[SB + 4*i + 2][23:20];
        end
    endgenerate

    // Clearing holds the states at zero until every averaging register has been flushed.
    reg  [6:0] clr_cnt = 7'd127;
    reg        clr = 1, sat_r = 0;
    wire       sat;
    always @(posedge aclk) begin
        if (!aresetn) begin
            upd_d <= 0;  bs <= 0;  dc <= 0;  clr_cnt <= 7'd127;  clr <= 1;  sat_r <= 0;
        end else begin
            upd_d <= upd_s;
            if (load) begin bs <= r_ctrl[0] ? r_bs : 18'd0;  dc <= r_dc; end
            if (load && r_ctrl[1])  clr_cnt <= 7'd127;
            else if (clr_cnt != 0)  clr_cnt <= clr_cnt - 1'b1;
            clr <= (clr_cnt != 0);
            if ((load && r_ctrl[2]) || clr) sat_r <= 0;
            else if (sat)                   sat_r <= 1;
        end
    end
    fx_sync u_sat (.clk(s_axi_aclk), .d(sat_r), .q(sat_s));

    // ---- envelope memory: written one sample at a time, read 8 at a time --------------------------
    wire we_s;
    reg  we_d = 0;
    reg  [N+2:0] wa = 0;
    fx_sync u_we (.clk(s0_axis_aclk), .d(r_we), .q(we_s));
    assign s0_axis_tready = we_d;
    always @(posedge s0_axis_aclk) begin
        we_d <= we_s & s0_axis_aresetn;
        if (!we_d)               wa <= r_start[N+2:0];
        else if (s0_axis_tvalid) wa <= wa + 1'b1;
    end
    wire [N-1:0]  ra;
    wire [127:0]  rd;
    reg  [127:0]  rq0 = 0, rq1 = 0;
    (* ram_style = "block" *) reg [127:0] mem [0:2**N-1];
    always @(posedge s0_axis_aclk)
        for (k = 0; k < 8; k = k + 1)
            if (we_d && s0_axis_tvalid && wa[2:0] == k) mem[wa[N+2:3]][16*k +: 16] <= s0_axis_tdata;
    always @(posedge aclk) begin rq0 <= mem[ra];  rq1 <= rq0; end
    assign rd = rq1;

    // ---- datapath -----------------------------------------------------------------------------
    reg rst = 1;
    always @(posedge aclk) rst <= !aresetn;
    wire signed [20:0] x [0:7];
    wire signed [15:0] y [0:7];
    fx_pulse #(.N(N)) u_pulse (.clk(aclk), .rst(rst), .cmd_tdata(s1_axis_tdata), .cmd_tvalid(s1_axis_tvalid),
        .cmd_tready(s1_axis_tready), .mem_addr(ra), .mem_data(rd), .x(x));
    fx_predist #(.N_FAST(N_FAST), .N_SLOW(N_SLOW)) u_pre (.clk(aclk), .clr(clr), .x(x), .cf(cf), .cs(cs),
        .ef(ef), .es(es), .bs(bs), .dc(dc), .y(y), .sat(sat));
    generate for (j = 0; j < 8; j = j + 1) assign m_axis_tdata[16*j +: 16] = y[j]; endgenerate
endmodule

// Two-flop synchroniser for a single bit.
module fx_sync (input wire clk, input wire d, output wire q);
    (* ASYNC_REG = "TRUE" *) reg [1:0] s = 0;
    always @(posedge clk) s <= {s[0], d};
    assign q = s[1];
endmodule
`default_nettype wire
