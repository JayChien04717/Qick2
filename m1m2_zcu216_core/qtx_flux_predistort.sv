// M2-a: Real-Time Flux Z Pre-distortion IP (Hardware Exponential IIR + Dynamic DC Offset)
// Compensates cryogenic cable / Bias-T droop in real time without pre-computing long waveforms:
//   s[n+1] = s[n] + (1 - alpha) * (x[n] - s[n])
//   y[n]   = x[n] + amp * (x[n] - s[n]) + dc_offset
`timescale 1ns / 1ps

module qtx_flux_predistort (
    input  logic               aclk,
    input  logic               aresetn,

    // Real-time Flux input & programmable filter parameters
    input  logic signed [15:0] s_flux_tdata,
    input  logic               cfg_iir_en,
    input  logic signed [15:0] cfg_one_minus_alpha, // Q0.15 decay rate (e.g. 0.125 -> 4096)
    input  logic signed [15:0] cfg_amp,             // Q2.13 overshoot gain (e.g. +0.35 -> 2867)
    input  logic signed [15:0] cfg_dc_offset,       // Dynamic DC flux bias

    // Pre-distorted Flux output to DAC
    output logic signed [15:0] m_flux_tdata
);
    // Internal state s[n] in Q16.15 fixed point for high precision without limit cycles
    logic signed [31:0] state_q15;
    logic signed [16:0] err_x_minus_s;
    logic signed [31:0] state_step;
    logic signed [31:0] comp_term;

    // Stage 1: Error & IIR state update
    logic signed [15:0] x_d1;
    logic signed [16:0] err_d1;

    always_comb begin
        err_x_minus_s = 17'(s_flux_tdata) - 17'(state_q15[30:15]);
        state_step    = 32'(err_x_minus_s) * 32'(cfg_one_minus_alpha); // Q16.15
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            state_q15 <= 32'sd0;
            x_d1      <= 16'sd0;
            err_d1    <= 17'sd0;
        end else begin
            state_q15 <= state_q15 + state_step;
            x_d1      <= s_flux_tdata;
            err_d1    <= err_x_minus_s;
        end
    end

    // Stage 2: Overshoot compensation + DC offset + saturation (pipelined for 400 MHz)
    logic signed [31:0] y_sum;
    always_comb begin
        comp_term = (32'(err_d1) * 32'(cfg_amp)) >>> 13; // Q2.13 -> Q16.0
        if (cfg_iir_en)
            y_sum = 32'(x_d1) + comp_term + 32'(cfg_dc_offset);
        else
            y_sum = 32'(x_d1) + 32'(cfg_dc_offset);
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            m_flux_tdata <= 16'sd0;
        end else begin
            // Saturate to 16-bit signed DAC range
            if (y_sum > 32'sd32767)       m_flux_tdata <=  16'sd32767;
            else if (y_sum < -32'sd32768) m_flux_tdata <= -16'sd32768;
            else                          m_flux_tdata <= y_sum[15:0];
        end
    end

endmodule
