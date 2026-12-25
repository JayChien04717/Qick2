# Real Vivado 2023.1 Out-of-Context Synthesis for ZCU216 (xczu49dr-ffvf1760-2-e) @ 307.20 MHz Unified Clock
set script_dir [file dirname [file normalize [info script]]]
set out_dir    "$script_dir/synth_work"
file mkdir $out_dir

read_verilog -sv "$script_dir/qtx_cmd_pkg.sv"
read_verilog -sv "$script_dir/qtx_gapless_xy.sv"
read_verilog -sv "$script_dir/qtx_flux_predistort.sv"
read_verilog -sv "$script_dir/qtx_ro_mux_sweep.sv"
read_verilog -sv "$script_dir/qrx_dyn_ddc.sv"
read_verilog -sv "$script_dir/qrx_mux_pipeline.sv"
read_verilog -sv "$script_dir/qsys_m1m2_top.sv"

# Synthesize directly for ZCU216 RFSoC part in OOC mode
synth_design -top qsys_m1m2_top -part xczu49dr-ffvf1760-2-e -mode out_of_context

# Constrain clock to QICK 2.0 Unified Fabric Clock: 307.20 MHz (3.255 ns period)
create_clock -name aclk -period 3.255 [get_ports aclk]

report_utilization    -file "$script_dir/utilization_zcu216.rpt"
report_timing_summary -file "$script_dir/timing_zcu216.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "=========================================================================="
puts " ZCU216 (xczu49dr) 307.20 MHz Synthesis Complete! WNS = $wns ns, WHS = $whs ns"
puts "=========================================================================="
exit
