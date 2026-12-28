// M1-a Prototype: 0-Cycle Gapless TX Pulse Core with Look-Ahead Command FIFO & Virtual-Z
// Synthesizable SystemVerilog
`timescale 1ns / 1ps

module axis_gapless_signal_gen_v1 #(
    parameter int FIFO_DEPTH_LOG2 = 4  // 16-entry Command FIFO
)(
    input  logic         aclk,
    input  logic         aresetn,

    // Global timestamp from qctrl_sync_hub
    input  logic [31:0]  t_global,

    // Unified 128-bit Command Input (AXI-Stream Slave from qctrl_local_seq)
    input  logic [127:0] s_cmd_tdata,
    input  logic         s_cmd_tvalid,
    output logic         s_cmd_tready,

    // Continuous IQ Output (AXI-Stream Master to RFDC DAC, {I[15:0], Q[15:0]})
    output logic [31:0]  m_axis_tdata,
    output logic         m_axis_tvalid,

    // Debug / status outputs
    output logic         pulse_active_o,
    output logic [15:0]  cur_pulse_tag_o,
    output logic [15:0]  vz_phase_o,
    output logic [FIFO_DEPTH_LOG2:0] fifo_count_o
);
    import gapless_cmd_pkg::*;

    localparam int FIFO_DEPTH = (1 << FIFO_DEPTH_LOG2);

    // -------------------------------------------------------------------------
    // 1. Synchronous First-Word Fall-Through (FWFT) Command FIFO
    // -------------------------------------------------------------------------
    logic [127:0] fifo_mem [0:FIFO_DEPTH-1];
    logic [FIFO_DEPTH_LOG2:0] wr_ptr, rd_ptr;

    wire fifo_empty = (wr_ptr == rd_ptr);
    wire fifo_full  = (wr_ptr[FIFO_DEPTH_LOG2] != rd_ptr[FIFO_DEPTH_LOG2]) &&
                      (wr_ptr[FIFO_DEPTH_LOG2-1:0] == rd_ptr[FIFO_DEPTH_LOG2-1:0]);

    assign s_cmd_tready = ~fifo_full;
    assign fifo_count_o = wr_ptr - rd_ptr;

    wire fifo_wr_en = s_cmd_tvalid && s_cmd_tready;

    // FWFT head command (look-ahead available combinationally)
    gapless_cmd_t head_cmd;
    assign head_cmd = gapless_cmd_t'(fifo_mem[rd_ptr[FIFO_DEPTH_LOG2-1:0]]);

    // -------------------------------------------------------------------------
    // 2. 0-Cycle Gapless Pulse Scheduler + Virtual-Z Phase Accumulator
    // -------------------------------------------------------------------------
    logic        active;
    logic [15:0] rem_cnt;
    logic [15:0] cur_gain;
    logic [15:0] cur_phase;
    logic [15:0] cur_tag;
    logic [15:0] vz_phase_acc;

    // Can we pop & launch head_cmd on THIS clock edge so it appears on the NEXT clock?
    // If active & rem_cnt == 1, this is the LAST cycle of the current pulse:
    // popping now achieves true 0-cycle gapless transition!
    wire slot_available = (~active) || (rem_cnt == 16'd1);
    wire time_reached   = head_cmd.flags[FLAG_GAPLESS] || (t_global >= head_cmd.t_start);
    wire fifo_rd_en     = (~fifo_empty) && slot_available && time_reached;

    // Compute next Virtual-Z phase combinationally for the incoming command
    logic [15:0] next_vz_phase;
    always_comb begin
        if (head_cmd.flags[FLAG_VZ_CLEAR])
            next_vz_phase = 16'd0;
        else if (head_cmd.flags[FLAG_VZ_UPDATE])
            next_vz_phase = vz_phase_acc + head_cmd.phase;
        else
            next_vz_phase = vz_phase_acc;
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            wr_ptr       <= '0;
            rd_ptr       <= '0;
            active       <= 1'b0;
            rem_cnt      <= 16'd0;
            cur_gain     <= 16'd0;
            cur_phase    <= 16'd0;
            cur_tag      <= 16'd0;
            vz_phase_acc <= 16'd0;
        end else begin
            // FIFO write
            if (fifo_wr_en) begin
                fifo_mem[wr_ptr[FIFO_DEPTH_LOG2-1:0]] <= s_cmd_tdata;
                wr_ptr <= wr_ptr + 1'b1;
            end

            // FIFO read & 0-cycle launch
            if (fifo_rd_en) begin
                rd_ptr       <= rd_ptr + 1'b1;
                vz_phase_acc <= next_vz_phase;

                if (head_cmd.length != 16'd0) begin
                    active    <= 1'b1;
                    rem_cnt   <= head_cmd.length;
                    cur_gain  <= head_cmd.gain;
                    cur_phase <= next_vz_phase;
                    cur_tag   <= head_cmd.env_addr;
                end else begin
                    // 0-length pure Virtual-Z update
                    active  <= 1'b0;
                    rem_cnt <= 16'd0;
                    cur_tag <= 16'd0;
                end
            end else if (active) begin
                if (rem_cnt == 16'd1) begin
                    active  <= 1'b0;
                    rem_cnt <= 16'd0;
                    cur_tag <= 16'd0;
                end else begin
                    rem_cnt <= rem_cnt - 16'd1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 3. Baseband IQ Output with Virtual-Z Quadrant Rotation (0/90/180/270 deg)
    //    (In full RFSoC build, replace with full CORDIC/sine-cos multiplier)
    // -------------------------------------------------------------------------
    logic signed [15:0] i_out, q_out;
    wire  signed [15:0] gain_s = signed'(cur_gain);

    always_comb begin
        if (!active) begin
            i_out = 16'sd0;
            q_out = 16'sd0;
        end else begin
            case (cur_phase[15:14])
                2'b00: begin i_out =  gain_s; q_out =  16'sd0; end // 0 deg   (+X)
                2'b01: begin i_out =  16'sd0; q_out =  gain_s; end // 90 deg  (+Y)
                2'b10: begin i_out = -gain_s; q_out =  16'sd0; end // 180 deg (-X)
                2'b11: begin i_out =  16'sd0; q_out = -gain_s; end // 270 deg (-Y)
            endcase
        end
    end

    assign m_axis_tdata    = {i_out, q_out};
    assign m_axis_tvalid   = 1'b1; // Continuous DAC stream
    assign pulse_active_o  = active;
    assign cur_pulse_tag_o = cur_tag;
    assign vz_phase_o      = vz_phase_acc;

endmodule
