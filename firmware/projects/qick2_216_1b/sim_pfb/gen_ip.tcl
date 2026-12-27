# Simulation models of the FIR and DDS IP inside the stock axis_pfb_readout_v4:  vivado -mode batch -source gen_ip.tcl
# Runs in the current folder on imported copies. (Adding the stock .xci files directly loses the FIR settings and
# writes the output to a folder outside of the project.)
set src [file normalize [file dirname [file normalize [info script]]]/../../../../../firmware/ip/axis_pfb_readout_v4/src]
create_project -force p ./p -part xczu49dr-ffvf1760-2-e
file mkdir ./p/p.srcs/sources_1/ip/coef
file copy {*}[glob $src/pfb/fir/coef/fir_?.coe] ./p/p.srcs/sources_1/ip/coef/
import_ip [concat [glob $src/pfb/fir/fir_?/fir_?.xci] $src/dds/dds_0/dds_0.xci]
upgrade_ip [get_ips]
foreach p [get_ips fir_?] {
  foreach {k v} {Coefficient_Sets 8 Number_Channels 8 DATA_Has_TLAST Vector_Framing Output_Width 16} {
    if {[get_property CONFIG.$k $p] ne $v} { error "$p lost its settings: $k is [get_property CONFIG.$k $p], expected $v" }
  }
}
generate_target simulation [get_ips]
puts "@@IP_OK [llength [glob ./p/p.gen/sources_1/ip/*/sim/*.vhd]]"
