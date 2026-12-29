// Registers, clock crossings, phase accumulators, tone distribution and window for axis_sg_mux8_v3.
// Register map: see the top file.
`timescale 1ns / 1ps
`default_nettype none
module mx_core (
    input  wire         s_axi_aclk, s_axi_aresetn,
    input  wire [5:0]   s_axi_awaddr,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,
    input  wire [31:0]  s_axi_wdata,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,
    output reg          s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire [5:0]   s_axi_araddr,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output reg  [31:0]  s_axi_rdata,
    output reg          s_axi_rvalid,
    input  wire         s_axi_rready,
    input  wire         aclk, aresetn,
    input  wire [39:0]  s_axis_tdata,
    input  wire         s_axis_tvalid,
    output wire         s_axis_tready,
    output wire [255:0] m_axis_tdata,
    output wire         m_axis_tvalid
);
    genvar i, j;
    integer k;

    // ---- AXI4-Lite ---------------------------------------------------------------------------
    reg  [31:0] r_pinc [0:7], r_poff [0:7];
    reg  [15:0] r_gain [0:7];
    reg  [6:0]  r_ramp = 0;
    reg  [8:0]  r_wa = 0;
    reg  [31:0] r_wd = 0;
    reg         r_we = 0, r_we_d = 0, pend = 0, upd_t = 0, wr_win = 0;
    wire        ack_s, sat_s;
    initial begin
        s_axi_bvalid = 0;  s_axi_rvalid = 0;  s_axi_rdata = 0;
        for (k = 0; k < 8; k = k + 1) begin r_pinc[k] = 0;  r_poff[k] = 0;  r_gain[k] = 0; end
    end
    wire wr = s_axi_awvalid && s_axi_wvalid && !s_axi_bvalid;
    assign s_axi_awready = wr;
    assign s_axi_wready  = wr;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            s_axi_bvalid <= 0;  r_we <= 0;  r_we_d <= 0;  pend <= 0;  upd_t <= 0;  r_ramp <= 0;  r_wa <= 0;  wr_win <= 0;
            for (k = 0; k < 8; k = k + 1) begin r_pinc[k] <= 0;  r_poff[k] <= 0;  r_gain[k] <= 0; end
        end else begin
            if (s_axi_bready) s_axi_bvalid <= 0;
            r_we_d <= r_we;
            // a rising edge of WE requests an update; it waits until the previous one is done
            if (r_we && !r_we_d) pend <= 1;
            else if (pend && ack_s == upd_t) begin upd_t <= ~upd_t;  pend <= 0; end
            wr_win <= wr && (s_axi_awaddr == 6'd27);
            if (wr_win) r_wa <= r_wa + 1'b1;
            if (wr) begin
                s_axi_bvalid <= 1;
                casez (s_axi_awaddr)
                    6'b000???: r_pinc[s_axi_awaddr[2:0]] <= s_axi_wdata;
                    6'b001???: r_poff[s_axi_awaddr[2:0]] <= s_axi_wdata;
                    6'b010???: r_gain[s_axi_awaddr[2:0]] <= s_axi_wdata[15:0];
                    6'd24: r_we   <= s_axi_wdata[0];
                    6'd25: r_ramp <= (s_axi_wdata > 64) ? 7'd64 : s_axi_wdata[6:0];
                    6'd26: r_wa   <= s_axi_wdata[8:0];
                    6'd27: r_wd   <= s_axi_wdata;
                    default: ;
                endcase
            end
        end
    end
    assign s_axi_arready = s_axi_arvalid && !s_axi_rvalid;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) s_axi_rvalid <= 0;
        else if (s_axi_arready) s_axi_rvalid <= 1;
        else if (s_axi_rready)  s_axi_rvalid <= 0;
        if (s_axi_arready)
            casez (s_axi_araddr)
                6'b000???: s_axi_rdata <= r_pinc[s_axi_araddr[2:0]];
                6'b001???: s_axi_rdata <= r_poff[s_axi_araddr[2:0]];
                6'b010???: s_axi_rdata <= {{16{r_gain[s_axi_araddr[2:0]][15]}}, r_gain[s_axi_araddr[2:0]]};
                6'd24: s_axi_rdata <= {31'd0, r_we};
                6'd25: s_axi_rdata <= {25'd0, r_ramp};
                6'd26: s_axi_rdata <= {23'd0, r_wa};
                6'd28: s_axi_rdata <= {30'd0, (ack_s == upd_t) && !pend && (r_we == r_we_d), sat_s};
                6'd29: s_axi_rdata <= 32'h4D583810;
                default: s_axi_rdata <= 32'd0;
            endcase
    end

    // ---- to the fabric clock: only the toggle is synchronised; the registers it covers are stable -----
    wire upd_s, busy, swap;
    reg  rst = 1, upd_d = 0, ack_t = 0, start = 0;
    reg  [6:0]  ramp = 0;
    reg  [27:0] m_cnt = 0;                      // never reset: tones stay phase coherent
    mx_sync u_upd (.clk(aclk), .d(upd_t), .q(upd_s));
    mx_sync u_ack (.clk(s_axi_aclk), .d(ack_t), .q(ack_s));
    always @(posedge aclk) begin
        rst   <= !aresetn;
        m_cnt <= m_cnt + 1'b1;
        start <= !rst && !busy && !start && (upd_s != upd_d);
        if (start) begin upd_d <= upd_s;  ramp <= r_ramp; end
        if (!busy && !start) ack_t <= upd_d;
    end
    wire [27:0] inc [0:7];
    wire [31:0] base [0:7];
    wire        cv0;
    wire [2:0]  ct0;
    wire [3:0]  cl0;
    wire signed [17:0] cc0, cs0;
    mx_update u_upd_eng (.clk(aclk), .rst(rst), .start(start), .busy(busy), .m_cnt(m_cnt), .pinc(r_pinc), .poff(r_poff),
        .gain(r_gain), .inc(inc), .base(base), .swap(swap), .cv(cv0), .ct(ct0), .cl(cl0), .cc(cc0), .cs(cs0));

    // ---- pulse timing ------------------------------------------------------------------------------
    wire [7:0] mask;
    wire       en, rev, flat;
    wire [5:0] addr;
    mx_player u_play (.clk(aclk), .rst(rst), .tdata(s_axis_tdata), .tvalid(s_axis_tvalid), .tready(s_axis_tready),
        .ramp(ramp), .mask(mask), .en(en), .addr(addr), .rev(rev), .flat(flat));
    mx_dly #(.W(1), .N(27)) u_en (.clk(aclk), .d(en), .q(m_axis_tvalid));

    // ---- tones: phase, sin/cos, on/off, distribution to 4 groups of 4 lanes ----------------------------
    wire signed [19:0] fc [0:3][0:7], fs [0:3][0:7];
    wire [7:0] tc [0:3], ts [0:3];
    (* keep = "true" *) reg [7:0] sw = 0;
    always @(posedge aclk) sw <= {8{swap}};
    generate for (i = 0; i < 8; i = i + 1) begin : g_tone
        reg  [31:0] acc = 0;
        reg  [27:0] step = 0;
        always @(posedge aclk)
            if (sw[i]) begin acc <= base[i];  step <= inc[i]; end
            else       acc[31:4] <= acc[31:4] + step;
        wire signed [19:0] co, si;
        reg  signed [19:0] cg = 0, sg = 0;
        wire [20:0] cd, sd;
        wire tok8;
        reg  tok9 = 0;
        mx_sincos u_sc (.clk(aclk), .ph(acc), .co(co), .si(si));
        mx_dly #(.W(1), .N(10)) u_tok (.clk(aclk), .d(sw[i]), .q(tok8));
        always @(posedge aclk) begin
            cg <= mask[i] ? co : 20'sd0;
            sg <= mask[i] ? si : 20'sd0;
            tok9 <= tok8;
        end
        mx_dly #(.W(21), .N(2*i))     u_dc (.clk(aclk), .d({tok9, cg}), .q(cd));
        mx_dly #(.W(21), .N(2*i + 1)) u_ds (.clk(aclk), .d({tok9, sg}), .q(sd));
        for (j = 0; j < 4; j = j + 1) begin : g_fan
            (* keep = "true" *) reg signed [19:0] c = 0, s = 0;
            (* keep = "true" *) reg tkc = 0, tks = 0;
            always @(posedge aclk) begin {tkc, c} <= cd;  {tks, s} <= sd; end
            assign fc[j][i] = c;    assign fs[j][i] = s;
            assign tc[j][i] = tkc;  assign ts[j][i] = tks;
        end
    end endgenerate

    // ---- window table: written two samples at a time, read 16 at a time ---------------------------------
    wire [5:0]   ad;
    wire         rev27, flat27;
    reg  [255:0] wq = 0;
    (* keep = "true" *) reg [3:0] rev28 = 0, flat28 = 0;
    mx_dly #(.W(8), .N(20)) u_win (.clk(aclk), .d({flat, rev, addr}), .q({flat27, rev27, ad}));
    always @(posedge aclk) begin rev28 <= {4{rev27}};  flat28 <= {4{flat27}}; end
    generate for (i = 0; i < 8; i = i + 1) begin : g_wm
        (* ram_style = "distributed" *) reg [31:0] mem [0:63];
        initial for (k = 0; k < 64; k = k + 1) mem[k] = 0;
        always @(posedge s_axi_aclk) if (wr_win && r_wa[2:0] == i) mem[r_wa[8:3]] <= r_wd;
        always @(posedge aclk) wq[32*i +: 32] <= mem[ad];
    end endgenerate

    // ---- lanes; the coefficient bus moves down the lanes, two registers per lane ---------------------------
    reg  [7:0] bv [0:30];                       // {cv, tone, lane}
    reg  signed [17:0] bc [0:30], bs [0:30];
    wire [15:0] sat;
    reg  sat_a = 0, sat_r = 0;
    initial for (k = 0; k < 31; k = k + 1) begin bv[k] = 0;  bc[k] = 0;  bs[k] = 0; end
    always @(posedge aclk) begin
        bv[0] <= {cv0, ct0, cl0};  bc[0] <= cc0;  bs[0] <= cs0;
        for (k = 1; k < 31; k = k + 1) begin bv[k] <= bv[k-1];  bc[k] <= bc[k-1];  bs[k] <= bs[k-1]; end
        sat_a <= |sat;
        if (rst || start) sat_r <= 0;
        else if (sat_a)   sat_r <= 1;
    end
    mx_sync u_sat (.clk(s_axi_aclk), .d(sat_r), .q(sat_s));
    generate for (j = 0; j < 16; j = j + 1) begin : g_lane
        reg [16:0] w = 0;
        always @(posedge aclk)
            w <= flat28[j/4] ? 17'h10000 : {1'b0, rev28[j/4] ? wq[16*(15-j) +: 16] : wq[16*j +: 16]};
        mx_lane #(.LANE(j)) u_lane (.clk(aclk), .c(fc[j/4]), .s(fs[j/4]), .tc(tc[j/4]), .ts(ts[j/4]),
            .cv(bv[2*j][7]), .ct(bv[2*j][6:4]), .cl(bv[2*j][3:0]), .cc(bc[2*j]), .cs(bs[2*j]),
            .w(w), .y(m_axis_tdata[16*j +: 16]), .sat(sat[j]));
    end endgenerate
endmodule

// Two-flop synchroniser for a single bit.
module mx_sync (input wire clk, input wire d, output wire q);
    (* ASYNC_REG = "TRUE" *) reg [1:0] s = 0;
    always @(posedge clk) s <= {s[0], d};
    assign q = s[1];
endmodule
`default_nettype wire
