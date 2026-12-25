// Unified 128-bit Command Bus Package (M1+M2 Core)
`timescale 1ns / 1ps

package qtx_cmd_pkg;

    typedef struct packed {
        logic [31:0] t_start;    // [127:96] Target global timestamp
        logic [15:0] length;     // [95:80]  Pulse duration in clock cycles
        logic [15:0] gain;       // [79:64]  Amplitude scale (signed Q1.15, 0x7FFF = +1.0)
        logic [15:0] phase;      // [63:48]  Phase / Virtual-Z increment (0x4000=90 deg, 0x8000=180 deg)
        logic [15:0] freq;       // [47:32]  NCO frequency word / DRAG beta [7:0]
        logic [15:0] env_addr;   // [31:16]  Envelope BRAM start address
        logic [15:0] flags;      // [15:0]   [0]=gapless, [1]=vz_update, [2]=vz_clear, [3]=drag_en
    } qtx_cmd_t;

    localparam int FLAG_GAPLESS   = 0;
    localparam int FLAG_VZ_UPDATE = 1;
    localparam int FLAG_VZ_CLEAR  = 2;
    localparam int FLAG_DRAG_EN   = 3;

    function automatic logic [127:0] make_qtx_cmd(
        input logic [31:0] t_start,
        input logic [15:0] length,
        input logic [15:0] gain,
        input logic [15:0] phase,
        input logic [15:0] freq,
        input logic [15:0] env_addr,
        input logic [15:0] flags
    );
        qtx_cmd_t c;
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
