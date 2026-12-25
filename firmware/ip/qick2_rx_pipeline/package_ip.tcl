# One-click Vivado 2023.1 IP Packager for QICK2:QICK2:qick2_rx_pipeline:1.0
# Uses Verilog-2001 top wrapper (qick2_rx_pipeline_top.v) + clean clock-bus associations
set ip_dir   [file dirname [file normalize [info script]]]
set core_dir [file normalize "$ip_dir/../../../m1m2_zcu216_core"]
set pkg_proj "$ip_dir/_pkg_proj"

# Copy updated core RTL sources into local src/ so the IP is 100% self-contained
file copy -force "$core_dir/qrx_dyn_ddc.sv"      "$ip_dir/src/qrx_dyn_ddc.sv"
file copy -force "$core_dir/qrx_mux_pipeline.sv" "$ip_dir/src/qrx_mux_pipeline.sv"

file delete -force $pkg_proj
create_project pkg_qick2_rx $pkg_proj -part xczu49dr-ffvf1760-2-e -force
add_files [list \
    "$ip_dir/src/qrx_dyn_ddc.sv" \
    "$ip_dir/src/qrx_mux_pipeline.sv" \
    "$ip_dir/src/qick2_rx_pipeline.sv" \
    "$ip_dir/src/qick2_rx_pipeline_top.v" \
]
set_property top qick2_rx_pipeline_top [current_fileset]
update_compile_order -fileset sources_1

ipx::package_project -root_dir $ip_dir -vendor QICK2 -library QICK2 -taxonomy /QICK2 -force
set core [ipx::current_core]
set_property name         qick2_rx_pipeline $core
set_property display_name "QICK 2.0 Unified 4-Tap Dynamic Sweep Readout Pipeline" $core
set_property version      1.0 $core
set_property description  "High-SFDR (>80 dBc) Dynamic DDC + 4-Tap Readout IP with edge-detect sweep & atomic CDC snapshot" $core

# Clean single-clock associations (no duplicate s_axi clock warning!)
ipx::associate_bus_interfaces -busif s_axi       -clock s_axi_aclk $core
ipx::associate_bus_interfaces -busif s_axis      -clock aclk       $core
ipx::associate_bus_interfaces -busif m_axis_tapa -clock aclk       $core
ipx::associate_bus_interfaces -busif m_axis_tapb -clock aclk       $core
# Remove any duplicate s_axi association inferred on aclk by Vivado
set aclk_bif [ipx::get_bus_interfaces aclk -of_objects $core]
set aclk_ab  [ipx::get_bus_parameters ASSOCIATED_BUSIF -of_objects $aclk_bif]
if {[llength $aclk_ab] > 0} {
    set_property value "s_axis:m_axis_tapa:m_axis_tapb" $aclk_ab
}

# Set default FREQ_HZ hints (PS=100 MHz, ADC=307.20 MHz)
ipx::add_bus_parameter FREQ_HZ [ipx::get_bus_interfaces s_axi_aclk -of_objects $core]
set_property value 100000000 [ipx::get_bus_parameters FREQ_HZ -of_objects [ipx::get_bus_interfaces s_axi_aclk -of_objects $core]]
ipx::add_bus_parameter FREQ_HZ [ipx::get_bus_interfaces aclk -of_objects $core]
set_property value 307200000 [ipx::get_bus_parameters FREQ_HZ -of_objects [ipx::get_bus_interfaces aclk -of_objects $core]]

ipx::create_xgui_files $core
ipx::update_checksums  $core
ipx::check_integrity   $core
ipx::save_core         $core

close_project
file delete -force $pkg_proj

puts "=========================================================================="
puts " PACKAGED CLEAN VIVADO IP: QICK2:QICK2:qick2_rx_pipeline:1.0"
puts "=========================================================================="
exit
