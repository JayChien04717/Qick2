// QICK 2.0: Dynamic Frequency-Swept DDC Front-End (supports both Wideband Dyn-DDC & PFB Fine-DDC)
// Mixes incoming complex/real signal down to baseband DC using a lockstep 32-bit NCO:
//   (I_in + j*Q_in) * exp(-j*phi) = (I*cos + Q*sin) + j*(Q*cos - I*sin)
// Fully pipelined for 307.2+ MHz timing closure on ZCU216 (xczu49dr).
`timescale 1ns / 1ps

module qrx_dyn_ddc (
    input  logic         aclk,
    input  logic         aresetn,

    // Hardware Sweep Controls (lockstep with qtx_ro_mux_sweep or dynamic per-shot load)
    input  logic         sweep_reset_i,  // Reload freq <= cfg_f0
    input  logic         step_sweep_i,   // Increment freq <= freq + cfg_dfreq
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
    // 256-entry signed 16-bit cos/sin ROM (Q1.14)
    logic signed [15:0] sin_lut [0:255];
    logic signed [15:0] cos_lut [0:255];

    initial begin
        for (int i = 0; i < 256; i++) begin
            sin_lut[i] = $rtoi(16383.0 * $sin(2.0 * 3.141592653589793 * i / 256.0));
            cos_lut[i] = $rtoi(16383.0 * $cos(2.0 * 3.141592653589793 * i / 256.0));
        end
    end

    logic [31:0] freq_acc, phase_acc;

    // Stage 1: Registered LUT & input alignment
    logic signed [15:0] s1_in_i, s1_in_q;
    logic signed [15:0] s1_cos, s1_sin;
    logic               s1_bypass;

    // Stage 2: Registered 4-multiplier complex mixer (DSP48E2)
    logic signed [31:0] p_ic, p_qs, p_qc, p_is;
    logic signed [15:0] s2_in_i, s2_in_q;
    logic               s2_bypass;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            freq_acc  <= 32'd0;
            phase_acc <= 32'd0;
            s1_in_i   <= 16'sd0;
            s1_in_q   <= 16'sd0;
            s1_cos    <= 16'sd0;
            s1_sin    <= 16'sd0;
            s1_bypass <= 1'b0;
            p_ic      <= 32'sd0;
            p_qs      <= 32'sd0;
            p_qc      <= 32'sd0;
            p_is      <= 32'sd0;
            s2_in_i   <= 16'sd0;
            s2_in_q   <= 16'sd0;
            s2_bypass <= 1'b0;
            m_bb_i    <= 16'sd0;
            m_bb_q    <= 16'sd0;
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

            // Stage 1
            s1_in_i   <= s_in_i;
            s1_in_q   <= s_in_q;
            s1_cos    <= cos_lut[phase_acc[31:24]];
            s1_sin    <= sin_lut[phase_acc[31:24]];
            s1_bypass <= cfg_ddc_bypass;

            // Stage 2: DSP multiplies
            p_ic      <= 32'(s1_in_i) * 32'(s1_cos);
            p_qs      <= 32'(s1_in_q) * 32'(s1_sin);
            p_qc      <= 32'(s1_in_q) * 32'(s1_cos);
            p_is      <= 32'(s1_in_i) * 32'(s1_sin);
            s2_in_i   <= s1_in_i;
            s2_in_q   <= s1_in_q;
            s2_bypass <= s1_bypass;

            // Stage 3: Complex down-conversion sum (Q1.14 -> >>> 14)
            if (s2_bypass) begin
                m_bb_i <= s2_in_i;
                m_bb_q <= s2_in_q;
            end else begin
                m_bb_i <= 16'((p_ic + p_qs) >>> 14);
                m_bb_q <= 16'((p_qc - p_is) >>> 14);
            end
        end
    end

    assign cur_freq_o = freq_acc;

endmodule
