#!/bin/bash
# Runs the recorded simulations in xsim, checks the outputs and writes the waveform databases and views to work/.
# Usage: run.sh [mux] [flux] [pfb] [drv_mux] [drv_flux]      needs VIVADO_BIN and PYTHON (with numpy)
#   pfb needs one earlier run of ../projects/qick2_216_1b/sim_pfb/run.sh, drv_* need ../projects/qick2_216_1b/release/qick2_216_1b.hwh
#   drv_* play what qickv2 writes for the released design through the stock sg_translator into the IP; they have no waveform view
H="$(cd "$(dirname "$0")" && pwd)"; m() { cygpath -m "$1" 2>/dev/null || echo "$1"; }
B=${VIVADO_BIN:-/c/Xilinx/Vivado/2023.1/bin}; PYTHON=${PYTHON:-python}; R="$(m "$H/record.py")"; IP="$(m "$H/../ip")"; P="$H/../projects/qick2_216_1b/sim_pfb/work/build"
one() (
  set -e; k=$1; W="$H/work/$k"; mkdir -p "$W"; cd "$W"; rm -rf xsim.dir dump.txt out.txt ./*.wdb ./*.wcfg
  L=""; t=${k#drv_}; [ $k = $t ] || R="$(m "$H/replay.py")"
  "$PYTHON" "$R" gen $t .
  case $k in
    mux)  F=("$IP"/qick2_sg_mux8/src/*.sv "$IP"/qick2_sg_mux8/src/*.v "$IP/qick2_sg_mux8/tb/tb_sg_mux8.sv") ;;
    flux) F=("$IP"/qick2_flux_predist/src/*.sv "$IP"/qick2_flux_predist/src/*.v "$IP/qick2_flux_predist/tb/tb_flux_predist.sv")
          printf '`define TB_N 11\n`define TB_N_FAST 1\n`define TB_N_SLOW 3\n`define PULSE_LSB 15999.0\n' > tb_cfg.vh ;;
    pfb)  mkdir xsim.dir; cp -r "$P/xsim.dir/xil_defaultlib" xsim.dir/; cp "$P"/fir_?.mif .; F=()
          L="-L xil_defaultlib -L fir_compiler_v7_2_19 -L dds_compiler_v6_0_22 -L xbip_utils_v3_0_10 -L axi_utils_v2_0_6 -L unisims_ver -L unisim -L xpm" ;;
    drv_mux|drv_flux)
          if [ $k = drv_mux ]; then D=qick2_sg_mux8; T=tb_sg_mux8; O=2; N=39; Q=mux4; A=s; else D=qick2_flux_predist; T=tb_flux_predist; O=0; N=159; Q=gen_v6; A=s1; fi
          printf '`define TB_N 11\n`define TB_N_FAST 1\n`define TB_N_SLOW 3\n' > tb_cfg.vh
          { echo '`timescale 1ns / 1ps'; cat "$H/../../../firmware/ip/qick_sg_translator/src/sg_translator.v"; } > sg_translator_ts.v
          o=""; for q in gen_v6 int4 mux4 readout; do [ $q = $Q ] || o="$o, .m_${q}_axis_tready(1'b1)"; done
          sed -e "s/reg  \[$N:0\] cd = 0;/reg [167:0] cd = 0;  wire [$N:0] cm;  wire cmv, cmr;/" -e "s/reg \[$N:0\] val;/reg [167:0] val;/" \
              -e "s/\.${A}_axis_tdata(cd), \.${A}_axis_tvalid(cv), \.${A}_axis_tready(cr)/.${A}_axis_tdata(cm), .${A}_axis_tvalid(cmv), .${A}_axis_tready(cmr)/" \
              -e "s/^    integer fi, fo/    sg_translator #(.OUT_TYPE($O)) tr (.aresetn(rstn), .aclk(clk), .s_axis_tdata(cd), .s_axis_tvalid(cv), .s_axis_tready(cr), .m_${Q}_axis_tdata(cm), .m_${Q}_axis_tvalid(cmv), .m_${Q}_axis_tready(cmr)$o);\n&/" \
              "$IP/$D/tb/$T.sv" > tb.sv
          grep -c "axis_tdata(cm)" tb.sv | grep -qx 2
          F=("$IP/$D"/src/*.sv "$IP/$D"/src/*.v sg_translator_ts.v tb.sv) ;;
  esac
  TOP=wave_$k; W=("$(m "$H/wave_$k.sv")"); [ $k = $t ] || { TOP=$T; W=(); }
  "$B/xvlog.bat" -nolog -work xil_defaultlib -sv -i . "${F[@]}" "${W[@]}" > xvlog.out 2>&1 || { grep ERROR xvlog.out; exit 1; }
  "$B/xelab.bat" -nolog -debug wave -timescale 1ns/1ps $L xil_defaultlib.$TOP -s sim > xelab.out 2>&1 || { grep ERROR xelab.out; exit 1; }
  { [ $k = $t ] && echo "log_wave /$TOP/*"; echo "run all"; echo quit; } > run.tcl
  "$B/xsim.bat" sim -nolog -wdb wave_$k.wdb -tclbatch run.tcl > xsim.out 2>&1
  grep -q TB_DONE xsim.out || { tail -5 xsim.out; exit 1; }
  if grep BAD xsim.out; then exit 1; fi
  "$PYTHON" "$R" check $t . | tee check.out; [ $k != $t ] || "$PYTHON" "$R" views $k .
)
mkdir -p "$H/work"; [ $# -gt 0 ] || set -- mux flux pfb drv_mux drv_flux
for k in "$@"; do one $k > "$H/work/$k.txt" 2>&1 & done; wait
r=0; for k in "$@"; do echo "== $k"; cat "$H/work/$k.txt"; grep -q "RESULT PASS" "$H/work/$k.txt" || r=1; done; exit $r
