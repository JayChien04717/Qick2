# Simulation model of the DDS inside the stock mux (../../../firmware/ip/axis_sg_mux8_v1), for the comparison with axis_sg_mux8_v3.
# vivado -mode batch -source gen_old_mux.tcl      (runs in work/old_mux, the stock files stay unchanged)
set src [file normalize [file dirname [info script]]/../../../firmware/ip/axis_sg_mux8_v1/src]
create_project -force p ./p -part xczu49dr-ffvf1760-2-e
file mkdir ./dds_compiler_0
set f [open $src/dds_compiler_0/dds_compiler_0.xci]; set x [read $f]; close $f
regsub -all {"[./]*/projects/[^"]*/ip/dds_compiler_0"} $x {"."} x        ;# the stock file names a folder of another project
set f [open ./dds_compiler_0/dds_compiler_0.xci w]; puts -nonewline $f $x; close $f
add_files ./dds_compiler_0/dds_compiler_0.xci
upgrade_ip -quiet [get_ips]
generate_target simulation [get_ips]
if {[file exists ./dds_compiler_0/sim/dds_compiler_0.vhd]} { puts "@@IP_OK" }
