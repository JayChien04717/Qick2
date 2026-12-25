// QICK 2.0: High-SFDR (>90 dBc) Dynamic Frequency-Swept DDC Front-End
// Fully pipelined for 307.20+ MHz POSITIVE timing closure on ZCU216 (xczu49dr):
//   Stage 1  : Quarter-wave 1024-pt ROM read (sin_q / dsin_q)
//   Stage 1b : Registered linear-interpolation multiply (breaks DSP->CARRY8->DSP path!)
//   Stage 2  : Add + saturate + quadrant sign reconstruction
//   Stage 3  : 4-multiplier complex mixer (DSP48E2)
//   Stage 4  : Down-conversion sum + saturate (Q1.15 -> >>> 15)
`timescale 1ns / 1ps

module qrx_dyn_ddc (
    input  logic         aclk,
    input  logic         aresetn,

    // Hardware Sweep Controls (lockstep with qtx_ro_mux_sweep or single-pulse AXI)
    input  logic         sweep_reset_i,  // Reload freq <= cfg_f0
    input  logic         step_sweep_i,   // Increment freq <= freq + cfg_dfreq (1-clk pulse)
    input  logic         cfg_ddc_bypass, // 1 = bypass mixer (pass raw I/Q straight through)
    input  logic [31:0]  cfg_f0,
    input  logic [31:0]  cfg_dfreq,

    // Input from ADC / PFB sub-channel
    input  logic signed [15:0] s_in_i,
    input  logic signed [15:0] s_in_q,

    // Demodulated Baseband Output -> feeds directly into qrx_mux_pipeline!
    output logic signed [15:0] m_bb_i,
    output logic signed [15:0] m_bb_q,
    output logic [31:0]        cur_freq_o
);
    // Quarter-wave sine ROM: sin_q[k] = round(32767 * sin((pi/2) * k / 1024))
    logic signed [15:0] sin_q  [0:1023];
    logic signed [15:0] dsin_q [0:1023];

    initial begin
        real pi_over_2;
        int  v0, v1;
        pi_over_2 = 1.5707963267948966;
        for (int i = 0; i < 1024; i++) begin
            v0 = $rtoi(32767.0 * $sin(pi_over_2 * i / 1024.0) + 0.5);
            v1 = $rtoi(32767.0 * $sin(pi_over_2 * (i + 1) / 1024.0) + 0.5);
            if (v0 > 32767) v0 = 32767;
            if (v1 > 32767) v1 = 32767;
            sin_q[i]  = v0[15:0];
            dsin_q[i] = 16'(v1 - v0);
        end
    end

    logic [31:0] freq_acc, phase_acc;

    wire [1:0]  quad   = phase_acc[31:30];
    wire [9:0]  addr_s = phase_acc[29:20];
    wire [9:0]  addr_c = 10'd1023 - phase_acc[29:20];
    wire [9:0]  frac_s = phase_acc[19:10];
    wire [10:0] frac_c = 11'd1024 - {1'b0, phase_acc[19:10]};

    // Stage 1: ROM read
    logic [1:0]         s1_quad;
    logic signed [15:0] s1_sy, s1_ds, s1_cy, s1_dc;
    logic [9:0]         s1_frac_s;
    logic [10:0]        s1_frac_c;
    logic signed [15:0] s1_in_i, s1_in_q;
    logic               s1_bypass;

    // Stage 1b: Registered interpolation products (dedicated DSP P-register stage!)
    logic [1:0]         s1b_quad;
    logic signed [15:0] s1b_sy, s1b_cy;
    logic signed [27:0] s1b_interp_s, s1b_interp_c;
    logic signed [15:0] s1b_in_i, s1b_in_q;
    logic               s1b_bypass;

    // Stage 2: Reconstructed sin/cos (registered clean before DSP mixer B-input!)
    logic signed [15:0] s2_cos, s2_sin;
    logic signed [15:0] s2_in_i, s2_in_q;
    logic               s2_bypass;

    // Stage 3: DSP48E2 complex multiply
    logic signed [31:0] p_ic, p_qs, p_qc, p_is;
    logic signed [15:0] s3_in_i, s3_in_q;
    logic               s3_bypass;

    // Small combinational slices (each isolated by registers on both sides)
    logic signed [16:0] s_mag, c_mag;
    logic signed [15:0] s_mag_sat, c_mag_sat;
    logic signed [32:0] sum_i, sum_q;

    always_comb begin
        s_mag     = 17'(s1b_sy) + 17'(s1b_interp_s >>> 10);
        c_mag     = 17'(s1b_cy) + 17'(s1b_interp_c >>> 10);
        s_mag_sat = (s_mag > 17'sd32767) ? 16'sd32767 : s_mag[15:0];
        c_mag_sat = (c_mag > 17'sd32767) ? 16'sd32767 : c_mag[15:0];
        sum_i     = (33'(p_ic) + 33'(p_qs)) >>> 15;
        sum_q     = (33'(p_qc) - 33'(p_is)) >>> 15;
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            freq_acc     <= 32'd0;
            phase_acc    <= 32'd0;

            s1_quad      <= 2'd0;
            s1_sy        <= 16'sd0; s1_ds <= 16'sd0;
            s1_cy        <= 16'sd0; s1_dc <= 16'sd0;
            s1_frac_s    <= 10'd0;  s1_frac_c <= 11'd0;
            s1_in_i      <= 16'sd0; s1_in_q <= 16'sd0;
            s1_bypass    <= 1'b0;

            s1b_quad     <= 2'd0;
            s1b_sy       <= 16'sd0; s1b_cy <= 16'sd0;
            s1b_interp_s <= 28'sd0; s1b_interp_c <= 28'sd0;
            s1b_in_i     <= 16'sd0; s1b_in_q <= 16'sd0;
            s1b_bypass   <= 1'b0;

            s2_cos       <= 16'sd0; s2_sin <= 16'sd0;
            s2_in_i      <= 16'sd0; s2_in_q <= 16'sd0;
            s2_bypass    <= 1'b0;

            p_ic         <= 32'sd0; p_qs <= 32'sd0;
            p_qc         <= 32'sd0; p_is <= 32'sd0;
            s3_in_i      <= 16'sd0; s3_in_q <= 16'sd0;
            s3_bypass    <= 1'b0;

            m_bb_i       <= 16'sd0;
            m_bb_q       <= 16'sd0;
        end else begin
            // NCO frequency & phase update
            if (sweep_reset_i) begin
                freq_acc  <= cfg_f0;
                phase_acc <= 32'd0;
            end else begin
                if (step_sweep_i)
                    freq_acc <= freq_acc + cfg_dfreq;
                phase_acc <= phase_acc + freq_acc;
            end

            // Stage 1: ROM read
            s1_quad   <= quad;
            s1_sy     <= sin_q[addr_s];
            s1_ds     <= dsin_q[addr_s];
            s1_cy     <= sin_q[addr_c];
            s1_dc     <= dsin_q[addr_c];
            s1_frac_s <= frac_s;
            s1_frac_c <= frac_c;
            s1_in_i   <= s_in_i;
            s1_in_q   <= s_in_q;
            s1_bypass <= cfg_ddc_bypass;

            // Stage 1b: Registered linear-interp multiply
            s1b_quad     <= s1_quad;
            s1b_sy       <= s1_sy;
            s1b_cy       <= s1_cy;
            s1b_interp_s <= 28'(s1_ds) * 28'($signed({1'b0, s1_frac_s}));
            s1b_interp_c <= 28'(s1_dc) * 28'($signed({1'b0, s1_frac_c}));
            s1b_in_i     <= s1_in_i;
            s1b_in_q     <= s1_in_q;
            s1b_bypass   <= s1_bypass;

            // Stage 2: Add + saturate + quadrant sign mapping
            case (s1b_quad)
                2'd0: begin s2_sin <=  s_mag_sat; s2_cos <=  c_mag_sat; end
                2'd1: begin s2_sin <=  c_mag_sat; s2_cos <= -s_mag_sat; end
                2'd2: begin s2_sin <= -s_mag_sat; s2_cos <= -c_mag_sat; end
                2'd3: begin s2_sin <= -c_mag_sat; s2_cos <=  s_mag_sat; end
            endcase
            s2_in_i   <= s1b_in_i;
            s2_in_q   <= s1b_in_q;
            s2_bypass <= s1b_bypass;

            // Stage 3: DSP48E2 complex multiply
            p_ic      <= 32'(s2_in_i) * 32'(s2_cos);
            p_qs      <= 32'(s2_in_q) * 32'(s2_sin);
            p_qc      <= 32'(s2_in_q) * 32'(s2_cos);
            p_is      <= 32'(s2_in_i) * 32'(s2_sin);
            s3_in_i   <= s2_in_i;
            s3_in_q   <= s2_in_q;
            s3_bypass <= s2_bypass;

            // Stage 4: Down-conversion output (Q1.15 -> >>> 15) with saturation
            if (s3_bypass) begin
                m_bb_i <= s3_in_i;
                m_bb_q <= s3_in_q;
            end else begin
                if (sum_i > 33'sd32767)       m_bb_i <=  16'sd32767;
                else if (sum_i < -33'sd32768) m_bb_i <= -16'sd32768;
                else                          m_bb_i <= sum_i[15:0];

                if (sum_q > 33'sd32767)       m_bb_q <=  16'sd32767;
                else if (sum_q < -33'sd32768) m_bb_q <= -16'sd32768;
                else                          m_bb_q <= sum_q[15:0];
            end
        end
    end

    assign cur_freq_o = freq_acc;

endmodule
