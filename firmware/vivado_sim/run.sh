#!/bin/bash
# Runs the recorded simulations in xsim, checks the outputs and writes the waveform databases and views to work/ (or to $WORK).
# Usage: run.sh [mux] [flux] [pfb] [spec] [sel] [rx] [early] [m1m2] [drv_mux] [drv_flux]      needs VIVADO_BIN and PYTHON (with numpy)
#   spec compares with the stock mux (the first run builds its DDS model); sel, rx, early and m1m2 are IPs that qick2_216_1b does not use
#   early needs ../ip/qick2_ro_mux, which is not in the repository
#   pfb needs one earlier run of ../projects/qick2_216_1b/sim_pfb/run.sh, drv_* need ../projects/qick2_216_1b/release/qick2_216_1b.hwh
#   drv_* play what qickv2 writes for the released design through the stock sg_translator into the IP; they have no waveform view
H="$(cd "$(dirname "$0")" && pwd)"; m() { cygpath -m "$1" 2>/dev/null || echo "$1"; }
B=${VIVADO_BIN:-/c/Xilinx/Vivado/2023.1/bin}; PYTHON=${PYTHON:-python}; R="$(m "$H/record.py")"; IP="$(m "$H/../ip")"; P="$H/../projects/qick2_216_1b/sim_pfb/work/build"
WK=${WORK:-$H/work}
one() (
  set -e; k=$1; W="$WK/$k"; mkdir -p "$W"; cd "$W"; rm -rf xsim.dir dump.txt out.txt ./*.wdb ./*.wcfg
  L=""; t=${k#drv_}; [ $k = $t ] || R="$(m "$H/replay.py")"
  "$PYTHON" "$R" gen $t .;  X="$B/../data/ip/xpm"; G=""
  case $k in
    mux)  F=("$IP"/axis_sg_mux8_v3/src/*.sv "$IP"/axis_sg_mux8_v3/src/*.v "$IP/axis_sg_mux8_v3/tb/tb_axis_sg_mux8_v3.sv") ;;
    flux) F=("$IP"/axis_flux_predist_v1/src/*.sv "$IP"/axis_flux_predist_v1/src/*.v "$IP/axis_flux_predist_v1/tb/tb_axis_flux_predist_v1.sv")
          printf '`define TB_N 11\n`define TB_N_FAST 1\n`define TB_N_SLOW 3\n`define PULSE_LSB 15999.0\n' > tb_cfg.vh ;;
    pfb)  mkdir xsim.dir; cp -r "$P/xsim.dir/xil_defaultlib" xsim.dir/; cp "$P"/fir_?.mif .; F=()
          L="-L xil_defaultlib -L fir_compiler_v7_2_19 -L dds_compiler_v6_0_22 -L xbip_utils_v3_0_10 -L axi_utils_v2_0_6 -L unisims_ver -L unisim -L xpm" ;;
    spec) O=$H/work/old_mux; mkdir -p "$O"
          [ -f "$O/dds_compiler_0/sim/dds_compiler_0.vhd" ] || ( cd "$O"; "$B/vivado.bat" -mode batch -nojournal -log gen.log -source "$(m "$H/gen_old_mux.tcl")" > gen.out 2>&1; grep -q "^@@IP_OK" gen.out )
          Q="$(m "$H/../../../firmware/ip/axis_sg_mux8_v1/src")"; F=("$IP"/axis_sg_mux8_v3/src/*.sv "$IP"/axis_sg_mux8_v3/src/*.v "$H/spectrum.sv")
          "$B/xvhdl.bat" -nolog -work xil_defaultlib "$Q"/fifo/{bin2gray,gray2bin,synchronizer_vect,bram_dp,bram_simple_dp,fifo,rd2axi,fifo_axi,fifo_dc}.vhd "$Q/synchronizer_n.vhd" "$(m "$O")/dds_compiler_0/sim/dds_compiler_0.vhd" > xvhdl.out 2>&1
          "$B/xvlog.bat" -nolog -work xil_defaultlib -sv "$Q"/{sg_mux8,dds_top,latency_reg,mult_32x32}.v "$Q"/{ctrl,phase_ctrl}.sv > xvlog_old.out 2>&1
          L="-L xil_defaultlib -L dds_compiler_v6_0_22 -L xbip_utils_v3_0_10 -L axi_utils_v2_0_6 -L unisims_ver -L unisim" ;;
    sel)  printf '`define TB_HA 1860\n`define TB_HB 1628\n`define TB_LOSS 0\n`define TB_DIV 8\n' > tb_cfg.vh; G=xil_defaultlib.glbl
          F=("$X/xpm_cdc/hdl/xpm_cdc.sv" "$X/xpm_memory/hdl/xpm_memory.sv" "$X/xpm_fifo/hdl/xpm_fifo.sv" "$B/../data/verilog/src/glbl.v" "$IP"/qick2_ro_select/src/*.sv "$IP"/qick2_ro_select/src/*.v "$IP/qick2_ro_select/tb/tb_ro_select.sv") ;;
    rx)   sed 's/\$finish;/wave_rx.finished = 1;/' "$IP/qick2_rx_pipeline/tb_qick2_rx_pipeline.sv" > tb.sv
          F=("$IP"/qick2_rx_pipeline/src/{qrx_dyn_ddc,qrx_mux_pipeline,qick2_rx_pipeline}.sv "$H/spectrum.sv" tb.sv) ;;
    early) sed -E 's/\$finish;/wave_early.finished = 1;/; s/\$fclose\((fd_[a-z0-9]+)\);/begin wave_early.snap("\1"); $fclose(\1); end/' "$IP/tb_mux_and_sfdr.sv" > tb.sv; [ "$(grep -c 'snap("fd' tb.sv)" = 6 ]
          F=("$IP"/qick2_rx_pipeline/src/{qrx_dyn_ddc,qrx_mux_pipeline,qick2_rx_pipeline}.sv "$IP/qick2_ro_mux/src/qick2_ro_mux.v" "$H/spectrum.sv" tb.sv) ;;
    m1m2) C="$(m "$H/../../m1m2_zcu216_core")"; F=("$C"/{qtx_cmd_pkg,qtx_gapless_xy,qtx_flux_predistort,qtx_ro_mux_sweep,qrx_dyn_ddc,qrx_mux_pipeline,qsys_m1m2_top,tb_qsys_m1m2}.sv) ;;
    drv_mux|drv_flux)
          if [ $k = drv_mux ]; then D=axis_sg_mux8_v3; T=tb_axis_sg_mux8_v3; O=2; N=39; Q=mux4; A=s; else D=axis_flux_predist_v1; T=tb_axis_flux_predist_v1; O=0; N=159; Q=gen_v6; A=s1; fi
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
  "$B/xelab.bat" -nolog -debug wave -timescale 1ns/1ps $L xil_defaultlib.$TOP $G -s sim > xelab.out 2>&1 || { grep ERROR xelab.out; exit 1; }
  { [ $k = $t ] && echo "log_wave /$TOP/*"; echo "run all"; echo quit; } > run.tcl
  "$B/xsim.bat" sim -nolog -wdb wave_$k.wdb -tclbatch run.tcl > xsim.out 2>&1
  grep -qE 'TB_DONE|^PASS: A |ALL 5 QICK 2.0 CORE TESTS PASSED' xsim.out || { tail -5 xsim.out; exit 1; }
  if grep -E 'BAD|FAILED|ERROR:' xsim.out; then exit 1; fi
  "$PYTHON" "$R" check $t . | tee check.out; [ $k != $t ] || "$PYTHON" "$R" views $k .
)
mkdir -p "$WK"; [ $# -gt 0 ] || set -- mux flux pfb spec sel rx m1m2 drv_mux drv_flux
for k in "$@"; do one $k > "$WK/$k.txt" 2>&1 & done; wait
r=0; for k in "$@"; do echo "== $k"; cat "$WK/$k.txt"; grep -q "RESULT PASS" "$WK/$k.txt" || r=1; done; exit $r
