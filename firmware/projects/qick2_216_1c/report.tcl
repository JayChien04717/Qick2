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
puts "@@FLUX DSP [llength [get_cells -quiet -hier -filter {REF_NAME == DSP48E2 && NAME =~ *axis_flux_predist_v1*}]]"
proc read_file {f} { set h [open $f]; set t [read $h]; close $h; return $t }
set drc [read_file $here/reports/synth_drc_dsp.rpt]
foreach r {DPIP-2 DPOP-3 DPOP-4} { puts "@@$r [regexp -all -line "^$r#" $drc]" }
puts "@@MUX DSP [llength [get_cells -quiet -hier -filter {REF_NAME == DSP48E2 && NAME =~ *axis_sg_mux8_v3*}]]"
puts "@@NEW IP DRC lines [regexp -all {(axis_flux_predist_v1|axis_sg_mux8_v3|qick2_ro_select)} $drc]"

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

# Gate for the long implementation run. Everything below must hold before impl.tcl is started.
set bad {}
set in 0
foreach l [split [read_file $here/reports/synth_timing.rpt] \n] {
  if {[string match "| Intra Clock Table*" $l]} { set in 1 } elseif {[string match "| Inter Clock Table*" $l]} { set in 0 }
  if {$in && [regexp {^\s*(\S+)\s+(-?\d+\.\d+)\s+(-?\d+\.\d+)\s+(\d+)\s+\d+\s+-?\d+\.\d+} $l -> c wns tns n]} {
    puts "@@CLOCK $c setup estimate $wns failing $n"
    if {$wns < 0} { lappend bad "setup $c $wns" }
  }
}
# Critical CDC findings that are understood: the stock QICK blocks have the same ones in v24, the two flux control bits
# are held by the update handshake, and rst_dac2 feeds one synchronizer in each of the two DAC tiles.
set known {
  {^axis_pfb_readout_v4_(\d) axis_pfb_readout_v4_\1 } {^axis_weighted_buffer_(\d+) axis_weighted_buffer_\1 }
  {^qick_processor_0 qick_processor_0 } {^qick_processor_0 mr_buffer_et_0 } {^mr_buffer_et_0 mr_buffer_et_0 } {^mr_buffer_et_0 axis_switch_mr }
  {^rst_dac2 usp_rf_data_converter_0 .*cdc_dac[23]_clk_valid_i} {^axis_flux_predist_v1_(\d) axis_flux_predist_v1_\1 .*r_ctrl_reg\[[12]\]}
}
foreach l [split [read_file $here/reports/synth_cdc_critical.rpt] \n] {
  if {![regexp {CDC-\d+\s+Critical.*\sd_1_i/([^/\s]+)(/\S+)\s+d_1_i/([^/\s]+)(/\S+)} $l -> b1 p1 b2 p2]} continue
  set ok 0
  foreach k $known { if {[regexp $k "$b1 $b2 $p1 $p2"]} { set ok 1; break } }
  if {$ok} { dict incr cdc "[regsub {_\d+$} $b1 {}] -> [regsub {_\d+$} $b2 {}]" } else { lappend bad "CDC $b1$p1 -> $b2$p2" }
}
if {[info exists cdc]} { dict for {k n} $cdc { puts "@@CDC_KNOWN $n $k" } }
if {[info exists nc]} { lappend bad "[llength $nc] registers without a clock" }
if {[regexp {(axis_flux_predist_v1|axis_sg_mux8_v3|qick2_ro_select)} $drc]} { lappend bad "DSP pipeline warnings in the new IP" }
foreach b $bad { puts "@@BAD $b" }
puts "@@SYNTH_GATE [expr {[llength $bad] ? {FAIL} : {PASS}}]"
puts "@@REPORT_OK"
