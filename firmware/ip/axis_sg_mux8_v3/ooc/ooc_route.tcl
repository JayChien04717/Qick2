# Stand-alone place and route of axis_sg_mux8_v3 at 491.52 MHz (plan gate: WNS >= +0.2 ns).
# vivado -mode batch -source ooc_route.tcl     (reports go to the current folder)
set here [file dirname [file normalize [info script]]]
set_param general.maxThreads 4
read_verilog -sv [glob $here/../src/*.sv]
read_verilog [glob $here/../src/*.v]
synth_design -top axis_sg_mux8_v3 -part xczu49dr-ffvf1760-2-e -mode out_of_context
create_clock -period 2.034 -name aclk [get_ports aclk]
create_clock -period 10.000 -name s_axi_aclk [get_ports s_axi_aclk]
set_clock_groups -asynchronous -group aclk -group s_axi_aclk
report_utilization -hierarchical -file ./synth_util.rpt
# The placer stops improving once timing is met, so ask for 0.25 ns more than needed while placing and
# routing. It is removed again before the reports: the gate is measured at the real clock period.
set_clock_uncertainty -setup 0.25 [get_clocks aclk]
opt_design
place_design
phys_opt_design
route_design
set_clock_uncertainty -setup 0 [get_clocks aclk]
report_timing_summary -max_paths 5 -file ./timing.rpt
report_timing -from [all_registers] -to [all_registers] -group aclk -max_paths 400 -nworst 1 -unique_pins -file ./paths.rpt
report_utilization -file ./util.rpt
report_drc -file ./drc.rpt
report_cdc -details -file ./cdc.rpt
set f [all_registers]
set wns [get_property SLACK [get_timing_paths -from $f -to $f -group aclk -delay_type max]]
set whs [get_property SLACK [get_timing_paths -from $f -to $f -group aclk -delay_type min]]
set pw  [get_property SLACK [get_timing_paths -from $f -to $f -group s_axi_aclk -delay_type max]]
set v {}
foreach r {DPIP-2 DPOP-3 DPOP-4} { lappend v "$r=[llength [get_drc_violations -quiet -filter "NAME =~ $r*"]]" }
puts "@@WNS $wns WHS $whs AXI $pw LUT [llength [get_cells -hier -filter {REF_NAME =~ LUT* || REF_NAME =~ SRL*}]] FF [llength [get_cells -hier -filter {REF_NAME =~ FD*}]] DSP [llength [get_cells -hier -filter {REF_NAME == DSP48E2}]] RAMB36 [llength [get_cells -hier -filter {REF_NAME =~ RAMB36*}]] RAMB18 [llength [get_cells -hier -filter {REF_NAME =~ RAMB18*}]] $v"
if {$wns < 0.2 || $whs < 0} { puts "@@GATE FAIL"; exit 1 }
puts "@@GATE PASS"
exit 0
