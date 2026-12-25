# One-click Vivado 2023.1 IP Packager for QICK2:QICK2:qick2_rx_pipeline:1.0
set ip_dir   [file dirname [file normalize [info script]]]
set core_dir [file normalize "$ip_dir/../../../m1m2_zcu216_core"]

# Copy core RTL sources into local src/ so the IP is 100% self-contained
file copy -force "$core_dir/qrx_dyn_ddc.sv"      "$ip_dir/src/qrx_dyn_ddc.sv"
file copy -force "$core_dir/qrx_mux_pipeline.sv" "$ip_dir/src/qrx_mux_pipeline.sv"

create_project -in_memory -part xczu49dr-ffvf1760-2-e
add_files [list \
    "$ip_dir/src/qrx_dyn_ddc.sv" \
    "$ip_dir/src/qrx_mux_pipeline.sv" \
    "$ip_dir/src/qick2_rx_pipeline.sv" \
]
set_property top qick2_rx_pipeline [current_fileset]
update_compile_order -fileset sources_1

ipx::package_project -root_dir $ip_dir -vendor QICK2 -library QICK2 -taxonomy /QICK2 -force
set core [ipx::current_core]
set_property name         qick2_rx_pipeline $core
set_property display_name "QICK 2.0 Unified 4-Tap Dynamic Sweep Readout Pipeline" $core
set_property version      1.0 $core
set_property description  "Dynamic DDC + 4-Tap (Raw TOF / Boxcar / Matched Filter / 3-State + Soft LLR) Readout IP" $core

# Bind clocks to their respective AXI interfaces cleanly (no BD validation warnings!)
ipx::associate_bus_interfaces -busif s_axi       -clock s_axi_aclk $core
ipx::associate_bus_interfaces -busif s_axis      -clock aclk       $core
ipx::associate_bus_interfaces -busif m_axis_tapa -clock aclk       $core
ipx::associate_bus_interfaces -busif m_axis_tapb -clock aclk       $core

ipx::create_xgui_files $core
ipx::update_checksums  $core
ipx::check_integrity   $core
ipx::save_core         $core

puts "=========================================================================="
puts " PACKAGED VIVADO IP SUCCESSFULLY: QICK2:QICK2:qick2_rx_pipeline:1.0"
puts " component.xml written to: $ip_dir/component.xml"
puts "=========================================================================="
exit
