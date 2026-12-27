# Place, route and write the bitstream:  vivado -mode batch -source impl.tcl
# After a timing gate failure, "-tclargs resume" keeps the routed design and only repeats the last step (hook_close_timing.tcl).
# Run report.tcl first. Memory: 1a peaked at 24.5 GB (about 7 hours with 2 threads), so close other programs before starting.
set here [file dirname [file normalize [info script]]]
set_param general.maxThreads 2
open_project $here/top/top.xpr
set r [get_runs impl_1]
if {[get_property PROGRESS [get_runs synth_1]] ne "100%" || [get_property NEEDS_REFRESH [get_runs synth_1]]} { error "synth_1 is not up to date" }
if {"resume" in $argv} {
    if {![file exists $here/top/top.runs/impl_1/d_1_wrapper_postroute_physopt.dcp]} { error "nothing to resume" }
    reset_runs $r -from_step write_bitstream
} elseif {[get_property PROGRESS $r] ne "0%" || [string match "*ERROR*" [get_property STATUS $r]]} { reset_runs $r }

# Same directives that closed timing for v24
if {"resume" ni $argv} {
    set_property STEPS.OPT_DESIGN.ARGS.DIRECTIVE Explore $r
    set_property STEPS.PLACE_DESIGN.ARGS.DIRECTIVE ExtraNetDelay_high $r
    set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED true $r
    set_property STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore $r
    set_property STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE NoTimingRelaxation $r
    set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true $r
    set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore $r
}
# The hooks run inside the implementation process: thread limit first, reports and the timing gate last.
set_property STEPS.OPT_DESIGN.TCL.PRE $here/hook_threads.tcl $r
set_property STEPS.WRITE_BITSTREAM.TCL.PRE $here/hook_signoff.tcl $r

launch_runs impl_1 -to_step write_bitstream -jobs 1
wait_on_run impl_1
puts "@@IMPL [get_property STATUS $r] [get_property PROGRESS $r]"
set bit $here/top/top.runs/impl_1/d_1_wrapper.bit
if {[get_property PROGRESS $r] ne "100%" || ![file exists $bit]} { error "no bitstream: see ./reports/routed_*.rpt and top/top.runs/impl_1/runme.log" }
file mkdir $here/release
file copy -force $bit $here/release/qick2_216_1b.bit
file copy -force [lindex [glob $here/top/top.gen/sources_1/bd/d_1/hw_handoff/d_1.hwh] 0] $here/release/qick2_216_1b.hwh
close_project
puts "@@IMPL_OK"
