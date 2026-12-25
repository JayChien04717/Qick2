# Real Vivado 2023.1 Out-of-Context Synthesis for ZCU216 (xczu49dr-ffvf1760-2-e) @ 400 MHz
set script_dir [file dirname [file normalize [info script]]]
set out_dir    "$script_dir/synth_work"
file mkdir $out_dir

read_verilog -sv "$script_dir/qtx_cmd_pkg.sv"
read_verilog -sv "$script_dir/qtx_gapless_xy.sv"
read_verilog -sv "$script_dir/qtx_flux_predistort.sv"
read_verilog -sv "$script_dir/qrx_mux_pipeline.sv"
read_verilog -sv "$script_dir/qsys_m1m2_top.sv"

# Synthesize directly for ZCU216 RFSoC part in OOC mode (ready to package as Vivado IP!)
synth_design -top qsys_m1m2_top -part xczu49dr-ffvf1760-2-e -mode out_of_context

# Constrain clock to 400 MHz (2.5 ns period)
create_clock -name aclk -period 2.500 [get_ports aclk]

report_utilization    -file "$script_dir/utilization_zcu216.rpt"
report_timing_summary -file "$script_dir/timing_zcu216.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "======================================================================"
puts " ZCU216 (xczu49dr) 400 MHz Synthesis Complete! Worst Slack (WNS) = $wns ns"
puts "======================================================================"
exit
