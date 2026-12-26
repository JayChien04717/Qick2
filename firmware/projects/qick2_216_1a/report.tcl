# Reports and checks on the synthesized design:  vivado -mode batch -source report.tcl
# Timing here is a pre-placement estimate. It shows missing constraints, not whether the design closes.
set here [file dirname [file normalize [info script]]]
set_param general.maxThreads 4
file mkdir $here/reports
# The project's own checkpoint holds the IP as black boxes, so link the complete design instead.
open_project -read_only $here/top/top.xpr
open_run synth_1 -name synth_1
set bb [get_cells -quiet -hier -filter {IS_BLACKBOX == 1}]
puts "@@BLACKBOX [llength $bb] $bb"
if {[llength [get_timing_paths -quiet -max_paths 1]] == 0} { error "no timing paths: the design was not linked" }
report_utilization               -file $here/reports/synth_utilization.rpt
report_utilization -hierarchical -hierarchical_depth 3 -file $here/reports/synth_utilization_hier.rpt
report_clocks                    -file $here/reports/synth_clocks.rpt
report_clock_interaction         -file $here/reports/synth_clock_interaction.rpt
report_timing_summary -max_paths 10 -file $here/reports/synth_timing.rpt
check_timing                     -file $here/reports/synth_check_timing.rpt
report_cdc                       -file $here/reports/synth_cdc.rpt
report_cdc -details -severity Critical -file $here/reports/synth_cdc_critical.rpt
report_drc -checks {DPIP-2 DPOP-3 DPOP-4} -file $here/reports/synth_drc_dsp.rpt

set n {}
foreach {k f} {LUT "REF_NAME =~ LUT*" FF "REF_NAME =~ FD*" DSP "REF_NAME == DSP48E2" RAMB36 "REF_NAME =~ RAMB36*" RAMB18 "REF_NAME =~ RAMB18*" URAM "REF_NAME =~ URAM*"} {
  lappend n "$k=[llength [get_cells -quiet -hier -filter $f]]"
}
puts "@@CELLS $n"
puts "@@FLUX DSP [llength [get_cells -quiet -hier -filter {REF_NAME == DSP48E2 && NAME =~ *qick2_flux_predist*}]]"
proc read_file {f} { set h [open $f]; set t [read $h]; close $h; return $t }
set drc [read_file $here/reports/synth_drc_dsp.rpt]
foreach r {DPIP-2 DPOP-3 DPOP-4} { puts "@@$r [regexp -all -line "^$r#" $drc]" }
puts "@@FLUX DRC lines [regexp -all {qick2_flux_predist} $drc]"

# Paths between different clocks that are still timed. Every one must be intended.
foreach l [split [read_file $here/reports/synth_clock_interaction.rpt] \n] {
  if {[regexp {^(\S+)\s+(\S+)\s+(rise|fall) - (rise|fall)\s+(\S+)} $l -> a b e1 e2 wns] && $a ne $b} { puts "@@TIMED_CROSSING $a -> $b slack $wns" }
}
# Registers without a clock. Expected after synthesis: the DDR4 calibration debug registers (clocked by dbg_hub,
# still a black box) and the unused EMIO clock outputs of the PS. Anything else must be explained.
check_timing -verbose -override_defaults no_clock -file $here/reports/synth_no_clock.rpt
foreach l [split [read_file $here/reports/synth_no_clock.rpt] \n] {
  if {[regexp {^\s*(\S+/\S+)\s*$} $l -> pin] && ![string match */ddr4_0/inst/*/u_ddr_cal_top/* $pin] && ![string match */PS8_i/EMIO* $pin]} { lappend nc $pin }
}
puts "@@NO_CLOCK_UNEXPECTED [expr {[info exists nc] ? [llength $nc] : 0}]"
puts "@@REPORT_OK"
