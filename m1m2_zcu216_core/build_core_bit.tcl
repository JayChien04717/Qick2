# Full Vivado 2023.1 Implementation Flow -> Real Routed ZCU216 Core Bitstream (.bit)!
# Runs: synth_design -> opt_design -> place_design -> phys_opt_design -> route_design -> write_bitstream
set script_dir [file dirname [file normalize [info script]]]
set build_dir  "$script_dir/bit_work"
file delete -force $build_dir
file mkdir $build_dir

set_param general.maxThreads 6

read_verilog -sv "$script_dir/qtx_cmd_pkg.sv"
read_verilog -sv "$script_dir/qtx_gapless_xy.sv"
read_verilog -sv "$script_dir/qtx_flux_predistort.sv"
read_verilog -sv "$script_dir/qtx_ro_mux_sweep.sv"
read_verilog -sv "$script_dir/qrx_dyn_ddc.sv"
read_verilog -sv "$script_dir/qrx_mux_pipeline.sv"
read_verilog -sv "$script_dir/qsys_m1m2_top.sv"
read_verilog -sv "$script_dir/qsys_m1m2_zcu216_top.sv"
read_xdc         "$script_dir/zcu216_core.xdc"

# 1. Synthesis
synth_design -top qsys_m1m2_zcu216_top -part xczu49dr-ffvf1760-2-e -directive PerformanceOptimized

# 2. Optimization, Placement, Physical Optimization, Routing
opt_design      -directive Explore
place_design    -directive Explore
phys_opt_design -directive Explore
route_design    -directive Explore

# If setup slack is still negative, run post-route phys_opt
set wns_pre [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
if {$wns_pre < 0.0} {
    phys_opt_design -directive AggressiveExplore
}

# 3. Export ALL real post-route reports
report_timing_summary -delay_type min_max -max_paths 10 -file "$script_dir/routed_timing_307m.rpt"
report_timing         -delay_type max -max_paths 5 -sort_by slack -file "$script_dir/routed_critical_paths.rpt"
report_utilization    -file "$script_dir/routed_utilization_307m.rpt"
report_route_status   -file "$script_dir/routed_status_307m.rpt"
report_drc            -file "$script_dir/routed_drc_307m.rpt"
report_clock_utilization -file "$script_dir/routed_clock_util.rpt"

# 4. Write checkpoint & REAL ZCU216 .bit bitstream!
write_checkpoint -force "$build_dir/qick2_core_307m_routed.dcp"
write_bitstream  -force "$script_dir/qick2_core_307m.bit"

# Print exact summary numbers
set p_setup [get_timing_paths -delay_type max -max_paths 1 -nworst 1]
set p_hold  [get_timing_paths -delay_type min -max_paths 1 -nworst 1]
set wns [get_property SLACK $p_setup]
set whs [get_property SLACK $p_hold]
set dly [get_property DATAPATH_DELAY $p_setup]
set skw [get_property SKEW $p_setup]
set fmax [expr {1000.0 / (3.255 - $wns)}]

puts "=========================================================================="
puts " FULL ZCU216 PLACE & ROUTE + BITSTREAM COMPLETE!"
puts " Bitstream     : $script_dir/qick2_core_307m.bit"
puts " Target Clock  : 307.20 MHz (period = 3.255 ns)"
puts " Routed WNS    : $wns ns"
puts " Routed WHS    : $whs ns"
puts " Critical Path : datapath=$dly ns, skew=$skw ns (see routed_critical_paths.rpt)"
puts [format " Est. Fmax     : %.2f MHz" $fmax]
puts "=========================================================================="
exit
