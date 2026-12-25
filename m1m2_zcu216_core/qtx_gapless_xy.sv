// M1-a + M2-a: 0-Cycle Gapless XY Drive IP
// Features:
//  - 16-entry FWFT Look-Ahead Command FIFO (0-cycle back-to-back RB pulses)
//  - 256-sample Programmable Envelope BRAM
//  - Real-time Hardware DRAG Differentiator (Q_drag = beta * (env[n] - env[n-1]))
//  - Hardware Virtual-Z Phase Accumulator & Rotation
//  - Fully pipelined for 400 MHz+ timing closure on ZCU216 (xczu49dr)
`timescale 1ns / 1ps

module qtx_gapless_xy #(
    parameter int FIFO_DEPTH_LOG2 = 4,
    parameter int ENV_ADDR_BITS   = 8   // 256 samples
)(
    input  logic         aclk,
    input  logic         aresetn,
    input  logic [31:0]  t_global,

    // Envelope BRAM write port (from AXI-Lite / DMA)
    input  logic                     cfg_env_we,
    input  logic [ENV_ADDR_BITS-1:0] cfg_env_addr,
    input  logic signed [15:0]       cfg_env_wdata,

    // Unified 128-bit Command Input (AXI-Stream Slave)
    input  logic [127:0] s_cmd_tdata,
    input  logic         s_cmd_tvalid,
    output logic         s_cmd_tready,

    // Continuous IQ Output (AXI-Stream Master to RFDC DAC, {I[15:0], Q[15:0]})
    output logic [31:0]  m_axis_tdata,
    output logic         m_axis_tvalid,

    // Status / debug
    output logic         pulse_active_o,
    output logic [15:0]  vz_phase_o,
    output logic [FIFO_DEPTH_LOG2:0] fifo_count_o
);
    import qtx_cmd_pkg::*;

    localparam int FIFO_DEPTH = (1 << FIFO_DEPTH_LOG2);
    localparam int ENV_DEPTH  = (1 << ENV_ADDR_BITS);

    // -------------------------------------------------------------------------
    // 1. FWFT Command FIFO
    // -------------------------------------------------------------------------
    logic [127:0] fifo_mem [0:FIFO_DEPTH-1];
    logic [FIFO_DEPTH_LOG2:0] wr_ptr, rd_ptr;

    wire fifo_empty = (wr_ptr == rd_ptr);
    wire fifo_full  = (wr_ptr[FIFO_DEPTH_LOG2] != rd_ptr[FIFO_DEPTH_LOG2]) &&
                      (wr_ptr[FIFO_DEPTH_LOG2-1:0] == rd_ptr[FIFO_DEPTH_LOG2-1:0]);

    assign s_cmd_tready = ~fifo_full;
    assign fifo_count_o = wr_ptr - rd_ptr;
    wire   fifo_wr_en   = s_cmd_tvalid && s_cmd_tready;

    qtx_cmd_t head_cmd;
    assign head_cmd = qtx_cmd_t'(fifo_mem[rd_ptr[FIFO_DEPTH_LOG2-1:0]]);

    // -------------------------------------------------------------------------
    // 2. Programmable Envelope Memory (BRAM / LUTRAM)
    // -------------------------------------------------------------------------
    logic signed [15:0] env_mem [0:ENV_DEPTH-1];
    always_ff @(posedge aclk) begin
        if (cfg_env_we)
            env_mem[cfg_env_addr] <= cfg_env_wdata;
    end

    // -------------------------------------------------------------------------
    // 3. Stage 0: 0-Cycle Gapless Scheduler + Virtual-Z Accumulator
    // -------------------------------------------------------------------------
    logic                     s0_active;
    logic [15:0]              s0_rem_cnt;
    logic [ENV_ADDR_BITS-1:0] s0_env_ptr;
    logic signed [15:0]       s0_gain;
    logic [15:0]              s0_phase;
    logic signed [7:0]        s0_drag_beta;
    logic                     s0_drag_en;
    logic                     s0_first_sample;
    logic [15:0]              vz_phase_acc;

    wire slot_available = (~s0_active) || (s0_rem_cnt == 16'd1);
    wire time_reached   = head_cmd.flags[FLAG_GAPLESS] || (t_global >= head_cmd.t_start);
    wire fifo_rd_en     = (~fifo_empty) && slot_available && time_reached;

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
            wr_ptr          <= '0;
            rd_ptr          <= '0;
            s0_active       <= 1'b0;
            s0_rem_cnt      <= 16'd0;
            s0_env_ptr      <= '0;
            s0_gain         <= 16'sd0;
            s0_phase        <= 16'd0;
            s0_drag_beta    <= 8'sd0;
            s0_drag_en      <= 1'b0;
            s0_first_sample <= 1'b0;
            vz_phase_acc    <= 16'd0;
        end else begin
            if (fifo_wr_en) begin
                fifo_mem[wr_ptr[FIFO_DEPTH_LOG2-1:0]] <= s_cmd_tdata;
                wr_ptr <= wr_ptr + 1'b1;
            end

            if (fifo_rd_en) begin
                rd_ptr       <= rd_ptr + 1'b1;
                vz_phase_acc <= next_vz_phase;
                if (head_cmd.length != 16'd0) begin
                    s0_active       <= 1'b1;
                    s0_rem_cnt      <= head_cmd.length;
                    s0_env_ptr      <= head_cmd.env_addr[ENV_ADDR_BITS-1:0];
                    s0_gain         <= signed'(head_cmd.gain);
                    s0_phase        <= next_vz_phase;
                    s0_drag_beta    <= signed'(head_cmd.freq[7:0]);
                    s0_drag_en      <= head_cmd.flags[FLAG_DRAG_EN];
                    s0_first_sample <= 1'b1;
                end else begin
                    s0_active       <= 1'b0;
                    s0_rem_cnt      <= 16'd0;
                    s0_first_sample <= 1'b0;
                end
            end else if (s0_active) begin
                s0_first_sample <= 1'b0;
                if (s0_rem_cnt == 16'd1) begin
                    s0_active  <= 1'b0;
                    s0_rem_cnt <= 16'd0;
                end else begin
                    s0_rem_cnt <= s0_rem_cnt - 16'd1;
                    s0_env_ptr <= s0_env_ptr + 1'b1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 4. Stage 1 & 1b: Envelope BRAM Read + Output Register (DOA_REG for 400 MHz!)
    // -------------------------------------------------------------------------
    logic               s1_active;
    logic signed [15:0] s1_env_raw;
    logic signed [15:0] s1_gain;
    logic [15:0]        s1_phase;
    logic signed [7:0]  s1_drag_beta;
    logic               s1_drag_en;
    logic               s1_first_sample;

    logic               s1b_active;
    logic signed [15:0] s1b_env_cur, s1b_env_prev;
    logic signed [15:0] s1b_gain;
    logic [15:0]        s1b_phase;
    logic signed [7:0]  s1b_drag_beta;
    logic               s1b_drag_en;
    logic               s1b_first_sample;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            s1_active        <= 1'b0;
            s1_env_raw       <= 16'sd0;
            s1_gain          <= 16'sd0;
            s1_phase         <= 16'd0;
            s1_drag_beta     <= 8'sd0;
            s1_drag_en       <= 1'b0;
            s1_first_sample  <= 1'b0;
            s1b_active       <= 1'b0;
            s1b_env_cur      <= 16'sd0;
            s1b_env_prev     <= 16'sd0;
            s1b_gain         <= 16'sd0;
            s1b_phase        <= 16'd0;
            s1b_drag_beta    <= 8'sd0;
            s1b_drag_en      <= 1'b0;
            s1b_first_sample <= 1'b0;
        end else begin
            // Stage 1: BRAM array read
            s1_active       <= s0_active;
            s1_env_raw      <= env_mem[s0_env_ptr];
            s1_gain         <= s0_gain;
            s1_phase        <= s0_phase;
            s1_drag_beta    <= s0_drag_beta;
            s1_drag_en      <= s0_drag_en;
            s1_first_sample <= s0_first_sample;

            // Stage 1b: BRAM DOA_REG output register (breaks RAMB18 -> DSP critical path!)
            s1b_active       <= s1_active;
            s1b_env_cur      <= s1_env_raw;
            s1b_env_prev     <= (s1_active && !s1_first_sample) ? s1b_env_cur : 16'sd0;
            s1b_gain         <= s1_gain;
            s1b_phase        <= s1_phase;
            s1b_drag_beta    <= s1_drag_beta;
            s1b_drag_en      <= s1_drag_en;
            s1b_first_sample <= s1_first_sample;
        end
    end

    // -------------------------------------------------------------------------
    // 5. Stage 2: DRAG Differentiator + Beta Multiply (DSP #1, own cycle)
    // -------------------------------------------------------------------------
    logic               s2_active;
    logic signed [15:0] s2_base_i, s2_base_q;
    logic signed [15:0] s2_gain;
    logic [15:0]        s2_phase;

    logic signed [16:0] env_diff;
    logic signed [24:0] drag_prod;

    always_comb begin
        env_diff  = s1b_first_sample ? 17'sd0 : (17'(s1b_env_cur) - 17'(s1b_env_prev));
        drag_prod = env_diff * s1b_drag_beta; // Q1.7 beta
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            s2_active <= 1'b0;
            s2_base_i <= 16'sd0;
            s2_base_q <= 16'sd0;
            s2_gain   <= 16'sd0;
            s2_phase  <= 16'd0;
        end else begin
            s2_active <= s1b_active;
            s2_base_i <= s1b_env_cur;
            s2_base_q <= s1b_drag_en ? 16'(drag_prod >>> 5) : 16'sd0;
            s2_gain   <= s1b_gain;
            s2_phase  <= s1b_phase;
        end
    end

    // -------------------------------------------------------------------------
    // 6. Stage 3: Gain Scaling Multiply (DSP #2, own 2.5 ns cycle)
    // -------------------------------------------------------------------------
    logic               s3_active;
    logic signed [31:0] s3_scaled_i, s3_scaled_q;
    logic [15:0]        s3_phase;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            s3_active   <= 1'b0;
            s3_scaled_i <= 32'sd0;
            s3_scaled_q <= 32'sd0;
            s3_phase    <= 16'd0;
        end else begin
            s3_active   <= s2_active;
            s3_scaled_i <= (32'(s2_base_i) * 32'(s2_gain)) >>> 15;
            s3_scaled_q <= (32'(s2_base_q) * 32'(s2_gain)) >>> 15;
            s3_phase    <= s2_phase;
        end
    end

    // -------------------------------------------------------------------------
    // 7. Stage 4: Virtual-Z Quadrant Rotation Output (clean 400 MHz+ Fmax)
    // -------------------------------------------------------------------------
    logic               s4_active;
    logic signed [15:0] s4_i, s4_q;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            s4_active <= 1'b0;
            s4_i      <= 16'sd0;
            s4_q      <= 16'sd0;
        end else begin
            s4_active <= s3_active;
            if (!s3_active) begin
                s4_i <= 16'sd0;
                s4_q <= 16'sd0;
            end else begin
                case (s3_phase[15:14])
                    2'b00: begin s4_i <=  s3_scaled_i[15:0]; s4_q <=  s3_scaled_q[15:0]; end
                    2'b01: begin s4_i <= -s3_scaled_q[15:0]; s4_q <=  s3_scaled_i[15:0]; end
                    2'b10: begin s4_i <= -s3_scaled_i[15:0]; s4_q <= -s3_scaled_q[15:0]; end
                    2'b11: begin s4_i <=  s3_scaled_q[15:0]; s4_q <= -s3_scaled_i[15:0]; end
                endcase
            end
        end
    end

    assign m_axis_tdata   = {s4_i, s4_q};
    assign m_axis_tvalid  = 1'b1;
    assign pulse_active_o = s4_active;
    assign vz_phase_o     = vz_phase_acc;

endmodule
