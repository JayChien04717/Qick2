# Stand-alone place and route of qick2_ro_select at 307.2 MHz for both ADCs, the fastest clock it can see.
# vivado -mode batch -source ooc_route.tcl     (reports go to the current folder)
set here [file dirname [file normalize [info script]]]
set_param general.maxThreads 2
read_verilog -sv $here/../src/qick2_ro_select_core.sv
read_verilog $here/../src/qick2_ro_select.v
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
synth_design -top qick2_ro_select -part xczu49dr-ffvf1760-2-e -mode out_of_context
create_clock -period 3.255 -name aclk [get_ports aclk]
create_clock -period 3.255 -name a_aclk [get_ports a_aclk]
create_clock -period 10.000 -name s_axi_aclk [get_ports s_axi_aclk]
set_clock_groups -asynchronous -group aclk -group a_aclk -group s_axi_aclk
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -max_paths 5 -file ./timing.rpt
report_utilization -file ./util.rpt
report_cdc -details -file ./cdc.rpt
set f [all_registers]
set bad 0
foreach c {aclk a_aclk s_axi_aclk} {
  set wns [get_property SLACK [get_timing_paths -from $f -to $f -group $c -delay_type max]]
  set whs [get_property SLACK [get_timing_paths -from $f -to $f -group $c -delay_type min]]
  puts "@@$c WNS $wns WHS $whs"
  if {$wns < 0.2 || $whs < 0} { set bad 1 }
}
puts "@@LUT [llength [get_cells -hier -filter {REF_NAME =~ LUT* || REF_NAME =~ SRL* || REF_NAME =~ RAM*}]] FF [llength [get_cells -hier -filter {REF_NAME =~ FD*}]]"
if {$bad} { puts "@@GATE FAIL"; exit 1 }
puts "@@GATE PASS"
exit 0
