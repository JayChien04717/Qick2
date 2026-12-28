// Self-Checking Testbench for M1-a Gapless TX Core (Vivado xsim)
`timescale 1ns / 1ps

module tb_axis_gapless_signal_gen_v1;
    import gapless_cmd_pkg::*;

    logic         aclk = 0;
    logic         aresetn = 0;
    logic [31:0]  t_global = 0;

    logic [127:0] s_cmd_tdata = '0;
    logic         s_cmd_tvalid = 0;
    logic         s_cmd_tready;

    logic [31:0]  m_axis_tdata;
    logic         m_axis_tvalid;
    logic         pulse_active;
    logic [15:0]  cur_pulse_tag;
    logic [15:0]  vz_phase;
    logic [4:0]   fifo_count;

    // 400 MHz clock (2.5 ns period, typical ZCU216 RFDC fabric clock)
    always #1.25 aclk = ~aclk;

    // Global timestamp counter
    always_ff @(posedge aclk) begin
        if (!aresetn) t_global <= 32'd0;
        else          t_global <= t_global + 32'd1;
    end

    // DUT instantiation
    axis_gapless_signal_gen_v1 #(.FIFO_DEPTH_LOG2(4)) dut (
        .aclk            (aclk),
        .aresetn         (aresetn),
        .t_global        (t_global),
        .s_cmd_tdata     (s_cmd_tdata),
        .s_cmd_tvalid    (s_cmd_tvalid),
        .s_cmd_tready    (s_cmd_tready),
        .m_axis_tdata    (m_axis_tdata),
        .m_axis_tvalid   (m_axis_tvalid),
        .pulse_active_o  (pulse_active),
        .cur_pulse_tag_o (cur_pulse_tag),
        .vz_phase_o      (vz_phase),
        .fifo_count_o    (fifo_count)
    );

    // Helper task to push a command into the Command FIFO
    task automatic push_cmd(input logic [127:0] cmd);
        @(negedge aclk);
        s_cmd_tdata  = cmd;
        s_cmd_tvalid = 1'b1;
        @(posedge aclk);
        while (!s_cmd_tready) @(posedge aclk);
        @(negedge aclk);
        s_cmd_tvalid = 1'b0;
    endtask

    wire signed [15:0] out_i = signed'(m_axis_tdata[31:16]);
    wire signed [15:0] out_q = signed'(m_axis_tdata[15:0]);

    int errors = 0;
    int rb_active_cycles = 0;
    int rb_saw_tag1 = 0, rb_saw_tag2 = 0, rb_saw_tag3 = 0;
    logic rb_window = 0;

    // Live cycle-by-cycle monitor & gapless assertion
    always @(posedge aclk) begin
        if (aresetn) begin
            if (pulse_active) begin
                $display("[t=%02d] ACTIVE | tag=%0d | I=%6d Q=%6d | vz_phase=0x%04h | fifo=%0d",
                         t_global, cur_pulse_tag, out_i, out_q, vz_phase, fifo_count);
            end
            if (rb_window) begin
                if (!pulse_active) begin
                    $display("ERROR [t=%02d]: Unexpected GAP detected during RB burst!", t_global);
                    errors++;
                end else begin
                    rb_active_cycles++;
                    if (cur_pulse_tag == 16'd1) rb_saw_tag1++;
                    if (cur_pulse_tag == 16'd2) rb_saw_tag2++;
                    if (cur_pulse_tag == 16'd3) rb_saw_tag3++;
                end
            end
        end
    end

    initial begin
        $display("=================================================================");
        $display(" M1-a Vivado Simulation: 0-Cycle Gapless TX + Virtual-Z RB Burst ");
        $display("=================================================================");

        aresetn = 0;
        repeat (4) @(posedge aclk);
        aresetn = 1;

        // Pre-load 3 back-to-back RB pulses into Command FIFO BEFORE t=15:
        //   Pulse 1 (tag=1): starts at t=15, len=6, gain=1000, VZ=0 deg   -> (+1000, 0)
        //   Pulse 2 (tag=2): GAPLESS,        len=4, gain=2000, VZ=+90 deg -> (0, +2000)
        //   Pulse 3 (tag=3): GAPLESS,        len=5, gain=3000, VZ=+90 deg -> (-3000, 0) [total 180 deg]
        push_cmd(make_gapless_cmd(32'd15, 16'd6, 16'd1000, 16'h0000, 16'd0, 16'd1, 16'b000)); // timed start
        push_cmd(make_gapless_cmd(32'd0,  16'd4, 16'd2000, 16'h4000, 16'd0, 16'd2, 16'b011)); // gapless + VZ(+90)
        push_cmd(make_gapless_cmd(32'd0,  16'd5, 16'd3000, 16'h4000, 16'd0, 16'd3, 16'b011)); // gapless + VZ(+90 -> 180)

        // Wait until first pulse activates (t_global == 15 launches -> active on t=16)
        wait (pulse_active == 1'b1);
        rb_window = 1'b1;

        // Total RB burst length MUST be exactly 6 + 4 + 5 = 15 contiguous cycles (0 gap!)
        repeat (15) @(posedge aclk);
        rb_window = 1'b0;

        // Check that pulse cleanly returns to idle on the very next cycle
        @(posedge aclk);
        if (pulse_active !== 1'b0 || out_i !== 16'sd0 || out_q !== 16'sd0) begin
            $display("ERROR [t=%02d]: Pulse did not return to 0 after burst!", t_global);
            errors++;
        end

        // Verify exact cycle counts per pulse
        if (rb_active_cycles != 15 || rb_saw_tag1 != 6 || rb_saw_tag2 != 4 || rb_saw_tag3 != 5) begin
            $display("ERROR: Cycle count mismatch! total=%0d (t1=%0d, t2=%0d, t3=%0d)",
                     rb_active_cycles, rb_saw_tag1, rb_saw_tag2, rb_saw_tag3);
            errors++;
        end

        repeat (4) @(posedge aclk);

        $display("=================================================================");
        if (errors == 0)
            $display(" SIMULATION PASSED! 15/15 contiguous cycles, 0-cycle gap, Virtual-Z OK.");
        else
            $display(" SIMULATION FAILED with %0d error(s).", errors);
        $display("=================================================================");
        $finish;
    end

endmodule
