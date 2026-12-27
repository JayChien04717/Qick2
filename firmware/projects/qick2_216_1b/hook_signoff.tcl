# Runs before write_bitstream, on the routed design: writes every report, then stops the run if timing or routing failed.
source [file join [file dirname [info script]] hook_close_timing.tcl]
set out [file normalize [file join [file dirname [info script]] reports]]
if {![file isdirectory $out]} { file mkdir $out }
report_timing_summary -max_paths 20 -report_unconstrained -file $out/routed_timing_summary.rpt
report_timing -delay_type min_max -max_paths 25 -nworst 1 -file $out/routed_critical_paths.rpt
report_utilization               -file $out/routed_utilization.rpt
report_utilization -hierarchical -hierarchical_depth 3 -file $out/routed_utilization_hier.rpt
report_clock_interaction         -file $out/routed_clock_interaction.rpt
report_cdc                       -file $out/routed_cdc.rpt
report_cdc -details -severity Critical -file $out/routed_cdc_critical.rpt
report_drc                       -file $out/routed_drc.rpt
report_route_status              -file $out/routed_route_status.rpt

set h [open $out/routed_timing_summary.rpt]; set t [read $h]; close $h
if {![regexp {WNS\(ns\)[^\n]*\n[^\n]*\n([^\n]+)} $t -> line]} { error "timing summary not understood" }
lassign $line wns tns nsetup nall whs ths nhold nall2 wpws tpws npulse
set h [open $out/routed_route_status.rpt]; set t [read $h]; close $h
if {![regexp {nets with routing errors[ .]*:\s*(\d+)} $t -> nroute]} { error "route status not understood" }
set s "WNS $wns ($nsetup failing)  WHS $whs ($nhold failing)  WPWS $wpws ($npulse failing)  routing errors $nroute"
puts "@@ROUTED $s"
set h [open $out/routed_result.txt w]; puts $h $s; close $h
if {$wns < 0 || $whs < 0 || $wpws < 0 || $nsetup > 0 || $nhold > 0 || $npulse > 0 || $nroute > 0} { error "@@GATE FAIL: $s. No bitstream is written." }
puts "@@GATE PASS"
