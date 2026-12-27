#!/bin/bash
# Usage: run_sim.sh [work_dir]     needs VIVADO_BIN
# Runs at the same time, each in its own folder: settings L (268.8 / 307.2 MHz) and H (291.84 / 276.48 MHz) with one sample
# every 8 clocks like the filter bank, then a sample on every clock with A slower, equal, and faster (must report the loss).
H="$(cd "$(dirname "$0")" && pwd)"; W=${1:-$H/work}; export VIVADO_BIN=${VIVADO_BIN:-/c/Xilinx/Vivado/2023.1/bin}
R="${SRC:-$H/../src}"; mkdir -p "$W"; cd "$W" || exit 1; p() { cygpath -m "$1" 2>/dev/null || echo "$1"; }
XPM="$(p "$VIVADO_BIN/../data/ip/xpm")"; G="$(p "$VIVADO_BIN/../data/verilog/src/glbl.v")"; T="$(p "$H")"; R="$(p "$R")"
one() (
  mkdir -p "$1"; cd "$1" || exit 1; rm -f run.out
  printf '`define TB_HA %s\n`define TB_HB %s\n`define TB_LOSS %s\n`define TB_DIV %s\n' $2 $3 $4 $5 > tb_cfg.vh
  "$VIVADO_BIN/xvlog.bat" -sv -i . "$XPM/xpm_cdc/hdl/xpm_cdc.sv" "$XPM/xpm_memory/hdl/xpm_memory.sv" "$XPM/xpm_fifo/hdl/xpm_fifo.sv" \
    "$R/qick2_ro_select_core.sv" "$R/qick2_ro_select.v" "$T/tb_ro_select.sv" "$G" > xvlog.out 2>&1 || { grep ERROR xvlog.out; exit 1; }
  "$VIVADO_BIN/xelab.bat" tb_ro_select glbl -s sim > xelab.out 2>&1 || { grep ERROR xelab.out; exit 1; }
  "$VIVADO_BIN/xsim.bat" sim -R > run.out 2>&1
  grep -hE "BAD|PASS|FAIL|ERROR|LATENCY" run.out | sed "s/^/$1: /" || tail -3 run.out
)
one L 1860 1628 0 8 &  one H 1713 1808 0 8 &  one slower 1860 1628 0 1 &  one same 1628 1628 0 1 &  one loss 1628 1808 1 1 &  wait
[ "$(cat L/run.out H/run.out slower/run.out same/run.out loss/run.out 2>/dev/null | grep -c '^PASS')" = 5 ]
