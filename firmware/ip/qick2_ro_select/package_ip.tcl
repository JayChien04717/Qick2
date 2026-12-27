# Package QICK2:QICK2:qick2_ro_select:1.0 (Vivado 2023.1)
set ip_dir   [file dirname [file normalize [info script]]]
set pkg_proj "$ip_dir/_pkg_proj"
file delete -force $pkg_proj
create_project pkg_ro_select $pkg_proj -part xczu49dr-ffvf1760-2-e -force
add_files [concat [glob $ip_dir/src/*.sv] [glob $ip_dir/src/*.v]]
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
set_property top qick2_ro_select [current_fileset]
update_compile_order -fileset sources_1

ipx::package_project -root_dir $ip_dir -vendor QICK2 -library QICK2 -taxonomy /QICK2 -force
set core [ipx::current_core]
set_property name         qick2_ro_select $core
set_property version      1.0 $core
set_property display_name "QICK 2.0 readout selector, 8 channels, 2 ADCs" $core
set_property description  "Connects each of 8 readout buffers to one of two filter banks that run at different sample rates" $core
foreach {c rst list} {s_axi_aclk s_axi_aresetn s_axi  a_aclk a_aresetn sa  aclk aresetn {sb m}} {
  set l {}
  if {$list eq "s_axi"} { set l s_axi } else { foreach p $list { foreach k {0 1 2 3 4 5 6 7} { lappend l ${p}${k}_axis } } }
  foreach i $l { ipx::associate_bus_interfaces -busif $i -clock $c $core }
  set bi [ipx::get_bus_interfaces $c -of_objects $core]
  foreach {k v} [list ASSOCIATED_BUSIF [join $l :] ASSOCIATED_RESET $rst] {
    if {![llength [ipx::get_bus_parameters -quiet $k -of_objects $bi]]} { ipx::add_bus_parameter $k $bi }
    set_property value $v [ipx::get_bus_parameters $k -of_objects $bi]
  }
}
ipx::create_xgui_files $core
ipx::update_checksums  $core
set bad [ipx::check_integrity $core]
ipx::save_core $core
close_project
file delete -force $pkg_proj
puts "@@PACKAGED qick2_ro_select integrity=$bad"
exit
