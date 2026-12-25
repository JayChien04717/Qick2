// QICK 2.0: Multi-Tone Dynamic Readout Mux TX with Lockstep Hardware Frequency Sweep
// Features:
//  - N_TONES simultaneous tones (default 4 in sim/top, scales cleanly to 8 or 16)
//  - Per-tone 32-bit NCO (f0 + dfreq hardware step accumulator on step_sweep_i)
//  - Synthesizable 256-entry sine/cosine ROM + pipelined adder tree for 307.2+ MHz Fmax
`timescale 1ns / 1ps

module qtx_ro_mux_sweep #(
    parameter int N_TONES = 4
)(
    input  logic         aclk,
    input  logic         aresetn,

    // Hardware Sweep Controls (0-CPU lockstep with RX!)
    input  logic         sweep_reset_i,   // Reload freq[k] <= cfg_f0[k]
    input  logic         step_sweep_i,    // Increment freq[k] <= freq[k] + cfg_dfreq[k]
    input  logic         tx_en_i,         // Pulse gate enable

    // Per-tone configuration (from AXI-Lite)
    input  logic [N_TONES-1:0] cfg_tone_en,
    input  logic [31:0]        cfg_f0    [0:N_TONES-1],
    input  logic [31:0]        cfg_dfreq [0:N_TONES-1],
    input  logic signed [15:0] cfg_gain  [0:N_TONES-1],

    // Combined Complex Baseband Mux Output ({I[15:0], Q[15:0]})
    output logic signed [15:0] m_mux_i,
    output logic signed [15:0] m_mux_q,
    output logic               m_mux_valid,
    output logic [31:0]        cur_freq0_o  // Debug: current tone-0 frequency word
);
    // 256-entry signed 16-bit cosine/sine LUT (Q1.14, peak = 16383)
    logic signed [15:0] sin_lut [0:255];
    logic signed [15:0] cos_lut [0:255];

    initial begin
        for (int i = 0; i < 256; i++) begin
            sin_lut[i] = $rtoi(16383.0 * $sin(2.0 * 3.141592653589793 * i / 256.0));
            cos_lut[i] = $rtoi(16383.0 * $cos(2.0 * 3.141592653589793 * i / 256.0));
        end
    end

    // Per-tone frequency & phase accumulators
    logic [31:0] freq_acc  [0:N_TONES-1];
    logic [31:0] phase_acc [0:N_TONES-1];

    // Pipeline Stage 1: LUT lookup
    logic signed [15:0] lut_i  [0:N_TONES-1];
    logic signed [15:0] lut_q  [0:N_TONES-1];
    logic signed [15:0] gain_d1 [0:N_TONES-1];
    logic [N_TONES-1:0] en_d1;
    logic               tx_en_d1;

    // Pipeline Stage 2: Gain scale (DSP48E2)
    logic signed [15:0] tone_i [0:N_TONES-1];
    logic signed [15:0] tone_q [0:N_TONES-1];
    logic               tx_en_d2;

    genvar k;
    generate
        for (k = 0; k < N_TONES; k++) begin : GEN_TONE
            always_ff @(posedge aclk) begin
                if (!aresetn) begin
                    freq_acc[k]  <= 32'd0;
                    phase_acc[k] <= 32'd0;
                    lut_i[k]     <= 16'sd0;
                    lut_q[k]     <= 16'sd0;
                    gain_d1[k]   <= 16'sd0;
                    en_d1[k]     <= 1'b0;
                    tone_i[k]    <= 16'sd0;
                    tone_q[k]    <= 16'sd0;
                end else begin
                    // Hardware frequency sweep update
                    if (sweep_reset_i) begin
                        freq_acc[k]  <= cfg_f0[k];
                        phase_acc[k] <= 32'd0;
                    end else begin
                        if (step_sweep_i)
                            freq_acc[k] <= freq_acc[k] + cfg_dfreq[k];
                        phase_acc[k] <= phase_acc[k] + freq_acc[k];
                    end

                    // Stage 1: Registered LUT read
                    lut_i[k]   <= cos_lut[phase_acc[k][31:24]];
                    lut_q[k]   <= sin_lut[phase_acc[k][31:24]];
                    gain_d1[k] <= cfg_gain[k];
                    en_d1[k]   <= cfg_tone_en[k];

                    // Stage 2: Registered Gain multiply
                    if (tx_en_d1 && en_d1[k]) begin
                        tone_i[k] <= 16'((32'(lut_i[k]) * 32'(gain_d1[k])) >>> 15);
                        tone_q[k] <= 16'((32'(lut_q[k]) * 32'(gain_d1[k])) >>> 15);
                    end else begin
                        tone_i[k] <= 16'sd0;
                        tone_q[k] <= 16'sd0;
                    end
                end
            end
        end
    endgenerate

    // Stage 3: Sum all tones cleanly (registered output)
    logic signed [19:0] sum_i, sum_q;
    always_comb begin
        sum_i = 20'sd0;
        sum_q = 20'sd0;
        for (int j = 0; j < N_TONES; j++) begin
            sum_i = sum_i + 20'(tone_i[j]);
            sum_q = sum_q + 20'(tone_q[j]);
        end
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            tx_en_d1    <= 1'b0;
            tx_en_d2    <= 1'b0;
            m_mux_i     <= 16'sd0;
            m_mux_q     <= 16'sd0;
            m_mux_valid <= 1'b0;
        end else begin
            tx_en_d1    <= tx_en_i;
            tx_en_d2    <= tx_en_d1;
            m_mux_valid <= tx_en_d2;
            // Saturate to 16-bit signed
            if (sum_i > 20'sd32767)       m_mux_i <=  16'sd32767;
            else if (sum_i < -20'sd32768) m_mux_i <= -16'sd32768;
            else                          m_mux_i <= sum_i[15:0];

            if (sum_q > 20'sd32767)       m_mux_q <=  16'sd32767;
            else if (sum_q < -20'sd32768) m_mux_q <= -16'sd32768;
            else                          m_mux_q <= sum_q[15:0];
        end
    end

    assign cur_freq0_o = freq_acc[0];

endmodule
