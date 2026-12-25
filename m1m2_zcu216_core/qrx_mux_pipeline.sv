// M1-b + M2-b: Multi-Mode Readout Pipeline IP
// Supports ALL calibration & QEC stages without re-flashing the bitstream:
//  - Tap A: Pre-calibration Raw / Decimated Trace (TOF alignment)
//  - Stage 2 -> Tap B: Programmable Weighted Integration Window
//      * Fill weights=1 -> Boxcar Integration Window (calibration)
//      * Fill optimal weights -> Complex Matched Filter (high-SNR single-shot)
//  - Stage 3 -> Tap C: 3-State (|0>, |1>, |2> Leakage) + 4-bit Soft LLR Discriminator
`timescale 1ns / 1ps

module qrx_mux_pipeline #(
    parameter int WIN_ADDR_BITS = 6  // Up to 64-cycle programmable weight table
)(
    input  logic         aclk,
    input  logic         aresetn,

    // Demodulated ADC channel input (from PFB / DDC)
    input  logic signed [15:0] s_adc_i,
    input  logic signed [15:0] s_adc_q,
    input  logic               trig_i,

    // Configuration (from AXI-Lite)
    input  logic [15:0]                cfg_win_delay, // Cycles after trig before integration
    input  logic [WIN_ADDR_BITS-1:0]   cfg_win_len,   // Integration window length (1..63)
    input  logic                       cfg_w_we,
    input  logic [WIN_ADDR_BITS-1:0]   cfg_w_addr,
    input  logic signed [15:0]         cfg_w_i,       // Complex weight real part (Q1.14)
    input  logic signed [15:0]         cfg_w_q,       // Complex weight imag part (Q1.14)
    input  logic signed [31:0]         cfg_th_01,     // |0> / |1> decision threshold
    input  logic signed [31:0]         cfg_th_12,     // |1> / |2> leakage threshold

    // Tap A: Pre-calibration Raw/Decimated Trace
    output logic signed [15:0] tap_a_i,
    output logic signed [15:0] tap_a_q,
    output logic               tap_a_valid,

    // Tap B: Integrated IQ Result (Boxcar or Matched Filter)
    output logic signed [31:0] tap_b_i,
    output logic signed [31:0] tap_b_q,
    output logic               tap_b_valid,

    // Tap C: 3-State Discriminator + 4-bit Soft LLR (for Fast Feedback / QEC)
    output logic [1:0]         state_o,       // 0=|0>, 1=|1>, 2=|2> (Leakage)
    output logic signed [3:0]  soft_llr_o,    // 4-bit signed confidence for QEC decoder
    output logic               state_valid_o
);
    localparam int WIN_DEPTH = (1 << WIN_ADDR_BITS);

    // Complex weight BRAM
    logic signed [15:0] w_mem_i [0:WIN_DEPTH-1];
    logic signed [15:0] w_mem_q [0:WIN_DEPTH-1];

    always_ff @(posedge aclk) begin
        if (cfg_w_we) begin
            w_mem_i[cfg_w_addr] <= cfg_w_i;
            w_mem_q[cfg_w_addr] <= cfg_w_q;
        end
    end

    // Window state machine
    typedef enum logic [1:0] {IDLE, WAIT_DELAY, INTEGRATE} rx_state_e;
    rx_state_e rx_st;

    logic [15:0]              delay_cnt;
    logic [WIN_ADDR_BITS-1:0] win_idx;

    // Pipeline Stage 1 (registered ADC + weights for 400 MHz DSP timing)
    logic               p1_en, p1_last;
    logic signed [15:0] p1_adc_i, p1_adc_q;
    logic signed [15:0] p1_wi, p1_wq;

    // Tap A raw trace pass-through during active capture
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            rx_st       <= IDLE;
            delay_cnt   <= 16'd0;
            win_idx     <= '0;
            tap_a_i     <= 16'sd0;
            tap_a_q     <= 16'sd0;
            tap_a_valid <= 1'b0;
            p1_en       <= 1'b0;
            p1_last     <= 1'b0;
            p1_adc_i    <= 16'sd0;
            p1_adc_q    <= 16'sd0;
            p1_wi       <= 16'sd0;
            p1_wq       <= 16'sd0;
        end else begin
            tap_a_i     <= s_adc_i;
            tap_a_q     <= s_adc_q;
            tap_a_valid <= (rx_st != IDLE) || trig_i;

            p1_en       <= 1'b0;
            p1_last     <= 1'b0;

            case (rx_st)
                IDLE: begin
                    if (trig_i) begin
                        if (cfg_win_delay == 16'd0) begin
                            rx_st   <= INTEGRATE;
                            win_idx <= '0;
                        end else begin
                            rx_st     <= WAIT_DELAY;
                            delay_cnt <= cfg_win_delay - 16'd1;
                        end
                    end
                end

                WAIT_DELAY: begin
                    if (delay_cnt == 16'd0) begin
                        rx_st   <= INTEGRATE;
                        win_idx <= '0;
                    end else begin
                        delay_cnt <= delay_cnt - 16'd1;
                    end
                end

                INTEGRATE: begin
                    p1_en    <= 1'b1;
                    p1_adc_i <= s_adc_i;
                    p1_adc_q <= s_adc_q;
                    p1_wi    <= w_mem_i[win_idx];
                    p1_wq    <= w_mem_q[win_idx];

                    if (win_idx == cfg_win_len - 1'b1) begin
                        p1_last <= 1'b1;
                        rx_st   <= IDLE;
                    end else begin
                        win_idx <= win_idx + 1'b1;
                    end
                end

                default: rx_st <= IDLE;
            endcase
        end
    end

    // Pipeline Stage 2: Complex Multiply (DSP48E2)
    logic               p2_en, p2_last;
    logic signed [31:0] prod_ii, prod_qq, prod_iq, prod_qi;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            p2_en   <= 1'b0;
            p2_last <= 1'b0;
            prod_ii <= 32'sd0;
            prod_qq <= 32'sd0;
            prod_iq <= 32'sd0;
            prod_qi <= 32'sd0;
        end else begin
            p2_en   <= p1_en;
            p2_last <= p1_last;
            prod_ii <= 32'(p1_adc_i) * 32'(p1_wi);
            prod_qq <= 32'(p1_adc_q) * 32'(p1_wq);
            prod_iq <= 32'(p1_adc_i) * 32'(p1_wq);
            prod_qi <= 32'(p1_adc_q) * 32'(p1_wi);
        end
    end

    // Pipeline Stage 3: Accumulate -> Tap B
    logic signed [39:0] acc_i, acc_q;
    logic signed [39:0] next_acc_i, next_acc_q;

    always_comb begin
        next_acc_i = acc_i + 40'(prod_ii - prod_qq);
        next_acc_q = acc_q + 40'(prod_iq + prod_qi);
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            acc_i       <= 40'sd0;
            acc_q       <= 40'sd0;
            tap_b_i     <= 32'sd0;
            tap_b_q     <= 32'sd0;
            tap_b_valid <= 1'b0;
        end else begin
            tap_b_valid <= 1'b0;
            if (p2_en) begin
                if (p2_last) begin
                    tap_b_i     <= next_acc_i[39:8]; // Scale down cleanly
                    tap_b_q     <= next_acc_q[39:8];
                    tap_b_valid <= 1'b1;
                    acc_i       <= 40'sd0;
                    acc_q       <= 40'sd0;
                end else begin
                    acc_i <= next_acc_i;
                    acc_q <= next_acc_q;
                end
            end
        end
    end

    // Pipeline Stage 4: 3-State Discriminator (|0>, |1>, |2> Leakage) + 4-bit Soft LLR -> Tap C
    logic signed [31:0] dist_01;
    logic signed [31:0] llr_scaled;

    always_comb begin
        dist_01    = tap_b_i - cfg_th_01;
        llr_scaled = dist_01 >>> 14; // Quantize distance to 4-bit soft confidence
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            state_o       <= 2'd0;
            soft_llr_o    <= 4'sd0;
            state_valid_o <= 1'b0;
        end else begin
            state_valid_o <= tap_b_valid;
            if (tap_b_valid) begin
                if (tap_b_i < cfg_th_01)
                    state_o <= 2'd0; // |0>
                else if (tap_b_i < cfg_th_12)
                    state_o <= 2'd1; // |1>
                else
                    state_o <= 2'd2; // |2> Leakage!

                // Saturate Soft LLR to signed 4-bit [-8, +7]
                if (llr_scaled > 32'sd7)       soft_llr_o <=  4'sd7;
                else if (llr_scaled < -32'sd8) soft_llr_o <= -4'sd8;
                else                           soft_llr_o <= llr_scaled[3:0];
            end
        end
    end

endmodule
