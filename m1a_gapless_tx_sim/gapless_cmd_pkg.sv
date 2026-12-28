// Unified 128-bit Command Bus Package (M1-a Prototype)
// Eliminates sg_translator: all TX/RX IPs share this exact command format.
`timescale 1ns / 1ps

package gapless_cmd_pkg;

    typedef struct packed {
        logic [31:0] t_start;    // [127:96] Target global timestamp (clock cycles)
        logic [15:0] length;     // [95:80]  Pulse duration in clock cycles
        logic [15:0] gain;       // [79:64]  Amplitude scale (signed 16-bit)
        logic [15:0] phase;      // [63:48]  Phase / Virtual-Z angle (0x4000=90 deg, 0x8000=180 deg)
        logic [15:0] freq;       // [47:32]  NCO frequency word (reserved for DDS/NCO)
        logic [15:0] env_addr;   // [31:16]  Envelope BRAM base address (used as pulse ID tag in sim)
        logic [15:0] flags;      // [15:0]   [0]=gapless (back-to-back), [1]=vz_update, [2]=vz_clear
    } gapless_cmd_t;

    // Flag bit positions
    localparam int FLAG_GAPLESS   = 0;
    localparam int FLAG_VZ_UPDATE = 1;
    localparam int FLAG_VZ_CLEAR  = 2;

    // Helper function to pack a 128-bit command cleanly in testbenches
    function automatic logic [127:0] make_gapless_cmd(
        input logic [31:0] t_start,
        input logic [15:0] length,
        input logic [15:0] gain,
        input logic [15:0] phase,
        input logic [15:0] freq,
        input logic [15:0] env_addr,
        input logic [15:0] flags
    );
        gapless_cmd_t c;
        c.t_start  = t_start;
        c.length   = length;
        c.gain     = gain;
        c.phase    = phase;
        c.freq     = freq;
        c.env_addr = env_addr;
        c.flags    = flags;
        return c;
    endfunction

endpackage
