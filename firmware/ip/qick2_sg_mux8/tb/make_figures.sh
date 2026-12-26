#!/bin/bash
# Usage: make_figures.sh [work_dir]     simulates the RTL and writes doc/fig*.png
# needs VIVADO_BIN, PYTHON (with numpy) and BROWSER (Chrome or Edge, converts SVG to PNG)
set -e
H="$(cd "$(dirname "$0")" && pwd)"; R="$(cd "$H/.." && pwd)"; W=${1:-$H/work_fig}; m(){ cygpath -m "$1" 2>/dev/null || echo "$1"; }
VIVADO_BIN=${VIVADO_BIN:-/c/Xilinx/Vivado/2023.1/bin}; PYTHON=${PYTHON:-python}
BROWSER=${BROWSER:-/c/Program Files/Google/Chrome/Application/chrome.exe}
mkdir -p "$W" "$R/doc"; cd "$W"
if [ -z "$DRAW_ONLY" ]; then
  rm -f dump.txt; "$PYTHON" "$(m "$H")/make_figures.py" gen .
  F=(); for f in "$R"/src/*.sv "$R"/src/*.v "$H"/tb_sg_mux8.sv; do F+=("$(m "$f")"); done
  "$VIVADO_BIN/xvlog.bat" -sv "${F[@]}" > xvlog.out 2>&1; "$VIVADO_BIN/xelab.bat" tb_sg_mux8 -s sim > xelab.out 2>&1
  "$VIVADO_BIN/xsim.bat" sim -R > xsim.out 2>&1; grep -q TB_DONE xsim.out
fi
"$PYTHON" "$(m "$H")/make_figures.py" draw . svg
for f in svg/*.svg; do
  b=$(basename "$f" .svg); s=$(grep -o -m1 'width="[0-9]*" height="[0-9]*"' "$f" | head -1 | grep -o '[0-9]*' | paste -sd,)
  "$BROWSER" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 --user-data-dir="$(m "$W")/profile" \
    --window-size="$s" --screenshot="$(m "$R")/doc/$b.png" "file:///$(m "$W")/$f" > /dev/null 2>&1
  [ -s "$R/doc/$b.png" ] || { echo "PNG failed: $b"; exit 1; }
done
ls -la "$R/doc"
