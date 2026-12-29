#!/bin/bash
# Usage: run_sim.sh [work_dir]     needs VIVADO_BIN and PYTHON (with numpy)
set -e
H="$(cd "$(dirname "$0")" && pwd)"; W=${1:-$H/work}
VIVADO_BIN=${VIVADO_BIN:-/c/Xilinx/Vivado/2023.1/bin}; PYTHON=${PYTHON:-python}
R="${SRC:-$(cd "$H/.." && pwd)/src}"; mkdir -p "$W"; cd "$W"; rm -f dump.txt
P="$(cygpath -m "$H" 2>/dev/null || echo "$H")/run_test.py"
"$PYTHON" "$P" gen .
F=(); for f in "$R"/*.sv "$R"/*.v "$H"/tb_axis_sg_mux8_v3.sv; do F+=("$(cygpath -m "$f" 2>/dev/null || echo "$f")"); done
"$VIVADO_BIN/xvlog.bat" -sv "${F[@]}" > xvlog.out 2>&1 || { grep ERROR xvlog.out; exit 1; }
"$VIVADO_BIN/xelab.bat" tb_axis_sg_mux8_v3 -s sim > xelab.out 2>&1 || { grep ERROR xelab.out; exit 1; }
"$VIVADO_BIN/xsim.bat" sim -R > xsim.out 2>&1
grep -q TB_DONE xsim.out || { tail -5 xsim.out; exit 1; }
echo "register reads: $(grep -c ' ok' xsim.out) ok, $(grep -c BAD xsim.out || true) bad"; if grep BAD xsim.out; then exit 1; fi
"$PYTHON" "$P" check .
