# Create the Phase 1a project in ./top (Vivado 2023.1):
#   vivado -mode batch -source proj.tcl
set here [file dirname [file normalize [info script]]]
set_param general.maxThreads 4
create_project top $here/top -part xczu49dr-ffvf1760-2-e -force
set p [current_project]
set_property board_part xilinx.com:zcu216:part0:2.0 $p
set_property default_lib xil_defaultlib $p
set_property enable_vhdl_2008 1 $p
set_property ip_cache_permissions {read write} $p
set_property ip_output_repo $here/top/top.cache/ip $p
set_property simulator_language Mixed $p

# Stock QICK IP (outer repository, not modified) and the flux IP
set_property ip_repo_paths [list [file normalize $here/../../../../firmware/ip] [file normalize $here/../../ip/axis_flux_predist_v1]] [get_filesets sources_1]
update_ip_catalog -rebuild
add_files -fileset constrs_1 [list $here/timing.xdc $here/ios.xdc]

source $here/bd_v24_base.tcl
cr_bd_d_1 ""
puts "@@BASE_OK"
open_bd_design [get_files d_1.bd]
source $here/bd_1a.tcl
puts "@@CHANGES_OK"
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
