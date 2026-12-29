#!/bin/bash
# Usage: run_sim.sh <n_fast> <n_slow> [work_dir] [n]     needs VIVADO_BIN and PYTHON (with numpy)
set -e
H="$(cd "$(dirname "$0")" && pwd)"; NF=${1:-1}; NS=${2:-3}; N=${4:-11}; W=${3:-$H/work_${NF}_${NS}_$N}
VIVADO_BIN=${VIVADO_BIN:-/c/Xilinx/Vivado/2023.1/bin}; PYTHON=${PYTHON:-python}
R="$(cd "$H/.." && pwd)"; mkdir -p "$W"; cd "$W"
"$PYTHON" "$(cygpath -m "$H" 2>/dev/null || echo "$H")/run_test.py" gen . $NF $NS $N
F=(); for f in "$R"/src/*.sv "$R"/src/*.v "$H"/tb_axis_flux_predist_v1.sv; do F+=("$(cygpath -m "$f" 2>/dev/null || echo "$f")"); done
echo "\`define TB_N $N
\`define TB_N_FAST $NF
\`define TB_N_SLOW $NS" > tb_cfg.vh        # xelab.bat splits "name=value" arguments on Windows
"$VIVADO_BIN/xvlog.bat" -sv -i . "${F[@]}" > xvlog.out 2>&1 || { grep ERROR xvlog.out; exit 1; }
"$VIVADO_BIN/xelab.bat" tb_axis_flux_predist_v1 -s sim > xelab.out 2>&1 || { grep ERROR xelab.out; exit 1; }
"$VIVADO_BIN/xsim.bat" sim -R > xsim.out 2>&1
grep -q TB_DONE xsim.out || { tail -5 xsim.out; exit 1; }
echo "register reads: $(grep -c ' ok' xsim.out) ok, $(grep -c BAD xsim.out || true) bad"; if grep BAD xsim.out; then exit 1; fi
"$PYTHON" "$(cygpath -m "$H" 2>/dev/null || echo "$H")/run_test.py" check . $NF $NS $N
