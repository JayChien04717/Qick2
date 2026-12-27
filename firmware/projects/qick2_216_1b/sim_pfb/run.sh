#!/bin/bash
# Eight tones on both sides of a Nyquist zone edge, received by the one ADC of the design (plan, section 7.1).
# Usage: run.sh <design.hwh> [work_dir]        needs VIVADO_BIN and PYTHON (with numpy). The first run builds the IP models.
set -e
m() { cygpath -m "$1" 2>/dev/null || echo "$1"; }
H="$(m "$(cd "$(dirname "$0")" && pwd)")"; HWH="$(m "$(realpath "$1")")"; W="$(m "$(realpath -m "${2:-$H/work}")")"
B=${VIVADO_BIN:-/c/Xilinx/Vivado/2023.1/bin}; PYTHON=${PYTHON:-python}; R="$(m "$(realpath "$H/../../../../../firmware/ip/axis_pfb_readout_v4/src")")"
mkdir -p "$W/build"; cd "$W/build"
if [ ! -d xsim.dir/s0 ]; then
  I=p/p.gen/sources_1/ip
  [ -f $I/dds_0/sim/dds_0.vhd ] || "$B/vivado.bat" -mode batch -nojournal -log gen_ip.log -source "$H/gen_ip.tcl" > gen_ip.out 2>&1
  grep -q "@@IP_OK 9" gen_ip.out
  # xsim insists on the full width of two register ports that Vivado extends by itself
  sed -E 's/(\.SCALE_REG[[:space:]]*\()0[[:space:]]*\)/\132'"'"'d0)/; s/(\.QOUT_REG[[:space:]]*\()QOUT_REG[[:space:]]*\)/\1{24'"'"'d0, QOUT_REG})/' "$R/pfb/pfb.sv" > pfb_sim.sv
  F=$R/pfb/fft/ssr_fft_8x64; L="-nolog -work xil_defaultlib"
  "$B/xvhdl.bat" $L $R/fifo/{bin2gray,gray2bin,synchronizer_vect,bram_dp,bram_simple_dp,fifo,rd2axi,fifo_axi}.vhd $F/{conv_pkg,synth_reg,synth_reg_reg,synth_reg_w_init,single_reg_w_init,srl17e,srl33e,xlclockdriver_rd,ssr_8x64_entity_declarations,ssr_8x64}.vhd \
    $R/pfb/fft/{tlast_gen,framing,ssrfft_8x64_sync}.vhd $R/pfb/{pfb_ctrl_pkg,pfb_cfg,pfb_framing,pfb_ctrl,zn_nb,pimod_pfb}.vhd $I/fir_?/sim/fir_?.vhd $I/dds_0/sim/dds_0.vhd > xvhdl.out 2>&1
  "$B/xvlog.bat" $L -sv $R/pfb_readout.v $R/ddsprod.sv $R/ddsprod_v.sv $R/latency_reg.v $R/dds/{cmult_16x16,cmult_sub}.v $R/dds/{dds_ctrl,dds_top}.sv $R/dds/mult_32x32.v \
    $R/pfb/firs.sv pfb_sim.sv $R/pfb/{pfb_chsel,pfb_reorder,pfb_swap}.sv $R/pfb/pfb_switch.v $R/pfb/pfb_top.sv "$H/tb_pfb.sv" > xvlog.out 2>&1
  cp $I/fir_?/fir_?.mif .            # the FIR models read their coefficients during elaboration
  "$B/xelab.bat" -nolog -timescale 1ns/1ps -L xil_defaultlib -L fir_compiler_v7_2_19 -L dds_compiler_v6_0_22 -L xbip_utils_v3_0_10 -L axi_utils_v2_0_6 -L unisims_ver -L unisim -L xpm xil_defaultlib.tb_pfb -s s0 > xelab.out 2>&1
  if grep -hiE "unbound|black ?box" xvhdl.out xvlog.out xelab.out; then rm -rf xsim.dir; echo "a module is missing"; exit 1; fi
fi
cd "$W"; "$PYTHON" "$H/tones.py" prep "$HWH" . > prep.txt; cat prep.txt
for c in fs_*; do
  ( cd "$c"; rm -rf xsim.dir out.txt; cp -r ../build/xsim.dir ../build/fir_?.mif .; "$B/xsim.bat" s0 -nolog -R > xsim.out 2>&1; rm -rf xsim.dir ) &
done; wait
"$PYTHON" "$H/tones.py" check .
