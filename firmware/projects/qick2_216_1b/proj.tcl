# Create the Phase 1b project in ./top (Vivado 2023.1):
#   vivado -mode batch -source proj.tcl [-tclargs <GSPS of DAC tile 0>]      9.58464 (default) or 7.86432
# The block design is built from the 1a scripts plus bd_1b.tcl. Constraints are those of 1a.
set here [file dirname [file normalize [info script]]]
set base [file normalize $here/../qick2_216_1a]
set_param general.maxThreads 4
set tile0 [expr {$argc > 0 ? [lindex $argv 0] : 9.58464}]
if {$tile0 != 9.58464 && $tile0 != 7.86432} { error "DAC tile 0: 9.58464 or 7.86432 GSPS, got $tile0" }
create_project top $here/top -part xczu49dr-ffvf1760-2-e -force
set p [current_project]
set_property board_part xilinx.com:zcu216:part0:2.0 $p
set_property default_lib xil_defaultlib $p
set_property enable_vhdl_2008 1 $p
set_property ip_cache_permissions {read write} $p
# Blocks that did not change come from the IP cache of the 1a project, if it is there.
set cache $base/top/top.cache/ip
set_property ip_output_repo [expr {[file isdirectory $cache] ? $cache : "$here/top/top.cache/ip"}] $p
set_property simulator_language Mixed $p

# Stock QICK IP (outer repository, not modified), the flux IP and the slim mux IP
set_property ip_repo_paths [list [file normalize $here/../../../../firmware/ip] [file normalize $here/../../ip/axis_flux_predist_v1] \
  [file normalize $here/../../ip/axis_sg_mux8_v3]] [get_filesets sources_1]
update_ip_catalog -rebuild
add_files -fileset constrs_1 [list $base/timing.xdc $base/ios.xdc]

source $base/bd_v24_base.tcl
cr_bd_d_1 ""
puts "@@BASE_OK"
open_bd_design [get_files d_1.bd]
source $base/bd_1a.tcl
puts "@@1A_OK"
source $here/bd_1b.tcl
if {$tile0 == 9.58464} { source $here/bd_1b_tile0.tcl }
puts "@@CHANGES_OK tile 0 at $tile0 GSPS"
regenerate_bd_layout
validate_bd_design
save_bd_design
puts "@@VALIDATED"

add_files -norecurse [make_wrapper -files [get_files d_1.bd] -top]
set_property top d_1_wrapper [current_fileset]
update_compile_order -fileset sources_1
# Same strategies as v24
set_property strategy Flow_PerfOptimized_high [get_runs synth_1]
set_property strategy Performance_NetDelay_high [get_runs impl_1]
close_project
puts "@@PROJECT_OK"
