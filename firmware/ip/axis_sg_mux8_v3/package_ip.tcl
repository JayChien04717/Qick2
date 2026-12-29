# Package QICK2:QICK2:axis_sg_mux8_v3:1.0 (Vivado 2023.1)
set ip_dir   [file dirname [file normalize [info script]]]
set pkg_proj "$ip_dir/_pkg_proj"
file delete -force $pkg_proj
create_project pkg_sg_mux8 $pkg_proj -part xczu49dr-ffvf1760-2-e -force
add_files [concat [glob $ip_dir/src/*.sv] [glob $ip_dir/src/*.v]]
set_property top axis_sg_mux8_v3 [current_fileset]
update_compile_order -fileset sources_1

ipx::package_project -root_dir $ip_dir -vendor QICK2 -library QICK2 -taxonomy /QICK2 -force
set core [ipx::current_core]
set_property name         axis_sg_mux8_v3 $core
set_property version      1.0 $core
set_property display_name "QICK 2.0 readout generator, 8 tones" $core
set_property description  "8-tone direct RF readout generator with edge window, 16 real samples per clock at 491.52 MHz" $core
foreach {b c} {s_axi s_axi_aclk s_axis aclk m_axis aclk} {
  ipx::associate_bus_interfaces -busif $b -clock $c $core
}
# The packager also guesses aclk for the AXI-Lite bus; keep only the right ones.
set_property value "s_axis:m_axis" [ipx::get_bus_parameters ASSOCIATED_BUSIF -of_objects [ipx::get_bus_interfaces aclk -of_objects $core]]
ipx::create_xgui_files $core
ipx::update_checksums  $core
set bad [ipx::check_integrity $core]
ipx::save_core $core
close_project
file delete -force $pkg_proj
puts "@@PACKAGED axis_sg_mux8_v3 integrity=$bad"
exit
