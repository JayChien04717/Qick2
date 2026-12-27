# Runs before the reports and the timing gate, on the routed design. Does nothing when timing is already met.
# Tile 0 at 599.04 MHz can end a few ps short, so this reroutes the failing nets and repeats the optimizers.
# It never changes a constraint: hook_signoff.tcl still decides whether a bitstream is written.
set_param general.maxThreads 2

proc q2_fail {type} { return [get_timing_paths -quiet -delay_type $type -slack_lesser_than 0 -max_paths 500 -nworst 1] }
proc q2_open {tag} {
    set p [get_timing_paths -delay_type max -max_paths 1]; set h [get_timing_paths -delay_type min -max_paths 1]
    set ns [llength [q2_fail max]]; set nh [llength [q2_fail min]]; set full [report_route_status -boolean_check ROUTED_FULLY]
    puts "@@CLOSE $tag: setup [get_property SLACK $p] ($ns failing)  hold [get_property SLACK $h] ($nh failing)  fully routed $full"
    return [expr {$ns > 0 || $nh > 0 || !$full}]
}
# One net at a time, most critical first: routing several with -delay together can create overlaps
proc q2_reroute {} {
    set done {}
    foreach p [q2_fail max] {
        foreach n [get_nets -quiet -of_objects $p] {
            if {[get_property TYPE $n] ne "SIGNAL" || [get_property ROUTE_STATUS $n] ne "ROUTED" || $n in $done} { continue }
            lappend done $n
            route_design -unroute -nets $n
            route_design -nets $n -delay
        }
    }
    puts "@@CLOSE rerouted [llength $done] nets: $done"
    if {![report_route_status -boolean_check ROUTED_FULLY]} { route_design }
}

if {[q2_open start]} {
    foreach {tag cmd} {
        "reroute failing nets"    q2_reroute
        "phys_opt"                {phys_opt_design -directive AggressiveExplore}
        "tns_cleanup"             {route_design -tns_cleanup}
        "phys_opt 2"              {phys_opt_design -directive AggressiveExplore}
        "reroute failing nets 2"  q2_reroute
        "full reroute"            {route_design -directive AggressiveExplore}
        "phys_opt 3"              {phys_opt_design -directive AggressiveExplore}
    } {
        if {[catch $cmd msg]} { puts "@@CLOSE $tag stopped: $msg" }
        if {![q2_open $tag]} { break }
    }
    write_checkpoint -force d_1_wrapper_closed.dcp
}
