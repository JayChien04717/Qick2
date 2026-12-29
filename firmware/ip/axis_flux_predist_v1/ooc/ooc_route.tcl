# Stand-alone place and route of axis_flux_predist_v1 at 245.76 MHz (plan gate: WNS >= +0.2 ns).
# vivado -mode batch -source ooc_route.tcl -tclargs <n_fast> <n_slow> <n>     (reports go to the current folder)
# <n>: envelope memory of 2^n clocks, 11 in the full design (8.33 us)
set nf [lindex $argv 0]; set ns [lindex $argv 1]; set n [lindex $argv 2]
if {$nf eq ""} {set nf 1}; if {$ns eq ""} {set ns 3}; if {$n eq ""} {set n 11}
set here [file dirname [file normalize [info script]]]
set tag "f${nf}s${ns}n${n}"
set_param general.maxThreads 4
read_verilog -sv [glob $here/../src/*.sv]
read_verilog [glob $here/../src/*.v]
synth_design -top axis_flux_predist_v1 -part xczu49dr-ffvf1760-2-e -mode out_of_context -generic N=$n -generic N_FAST=$nf -generic N_SLOW=$ns
create_clock -period 4.069 -name aclk [get_ports aclk]
create_clock -period 10.000 -name s_axi_aclk [get_ports s_axi_aclk]
create_clock -period 10.000 -name s0_axis_aclk [get_ports s0_axis_aclk]
set_clock_groups -asynchronous -group aclk -group {s_axi_aclk s0_axis_aclk}
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -max_paths 5 -file ./${tag}_timing.rpt
report_timing -from [all_registers] -to [all_registers] -group aclk -max_paths 10 -file ./${tag}_paths.rpt
report_utilization -file ./${tag}_util.rpt
report_drc -file ./${tag}_drc.rpt
report_cdc -details -file ./${tag}_cdc.rpt
set f [all_registers]
set wns [get_property SLACK [get_timing_paths -from $f -to $f -group aclk -delay_type max]]
set whs [get_property SLACK [get_timing_paths -from $f -to $f -group aclk -delay_type min]]
set v {}
foreach r {DPIP-2 DPOP-3 DPOP-4} { lappend v "$r=[llength [get_drc_violations -quiet -filter "NAME =~ $r*"]]" }
puts "@@$tag WNS $wns WHS $whs LUT [llength [get_cells -hier -filter {REF_NAME =~ LUT* || REF_NAME =~ SRL*}]] FF [llength [get_cells -hier -filter {REF_NAME =~ FD*}]] DSP [llength [get_cells -hier -filter {REF_NAME == DSP48E2}]] RAMB36 [llength [get_cells -hier -filter {REF_NAME =~ RAMB36*}]] RAMB18 [llength [get_cells -hier -filter {REF_NAME =~ RAMB18*}]] $v"
if {$wns < 0.2 || $whs < 0} { puts "@@GATE FAIL"; exit 1 }
puts "@@GATE PASS"
exit 0
