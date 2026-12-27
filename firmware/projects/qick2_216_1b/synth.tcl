# Synthesize the Phase 1b project (no placement or routing):  vivado -mode batch -source synth.tcl -tclargs <jobs>
set here [file dirname [file normalize [info script]]]
set jobs [expr {$argc > 0 ? [lindex $argv 0] : 3}]
set_param general.maxThreads 2
open_project $here/top/top.xpr
generate_target all [get_files d_1.bd]
puts "@@TARGETS_OK"
# This Vivado installation sometimes fails to read one of its own files, so failed runs get two more tries.
for {set try 1} {$try <= 3} {incr try} {
  launch_runs synth_1 -jobs $jobs
  wait_on_run synth_1
  if {[get_property PROGRESS [get_runs synth_1]] eq "100%"} break
  foreach r [get_runs -filter {IS_SYNTHESIS && STATUS =~ "*ERROR*"}] {
    puts "@@FAILED try=$try $r"
    set f [open [get_property DIRECTORY $r]/runme.log]; set n 0
    foreach l [split [read $f] \n] { if {[string match "ERROR*" $l] && [incr n] <= 5} { puts "@@   $l" } }
    close $f
    reset_runs $r
  }
  if {[get_property PROGRESS [get_runs synth_1]] ne "0%"} { reset_runs synth_1 }
}
puts "@@SYNTH [get_property STATUS [get_runs synth_1]] [get_property PROGRESS [get_runs synth_1]]"
set ok [expr {[get_property PROGRESS [get_runs synth_1]] eq "100%"}]
close_project
if {!$ok} { error "synthesis did not finish" }
