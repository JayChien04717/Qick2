# Real ZCU216 (xczu49dr-ffvf1760-2-e) Physical Constraints for QICK 2.0 Core Bitstream
# Source: Xilinx ZCU216 board part0_pins.xml & firmware/projects/qick_tprocv2_216_standard/ios.xdc

# Differential user Si570 clock constrained to 307.20 MHz (3.255 ns, QICK 2.0 ADC fabric clock!)
set_property PACKAGE_PIN AR20 [get_ports sysclk_p]
set_property PACKAGE_PIN AR19 [get_ports sysclk_n]
set_property IOSTANDARD  DIFF_SSTL12 [get_ports {sysclk_p sysclk_n}]
create_clock -name aclk -period 3.255 [get_ports sysclk_p]

# PMOD1_0_LS input (reset/trigger)
set_property PACKAGE_PIN L17      [get_ports rst_trig_in]
set_property IOSTANDARD  LVCMOS18 [get_ports rst_trig_in]
set_false_path -from [get_ports rst_trig_in]

# PMOD0_0..7_LS outputs (folded signature pins)
set_property PACKAGE_PIN G15      [get_ports {status_out[0]}]
set_property PACKAGE_PIN G16      [get_ports {status_out[1]}]
set_property PACKAGE_PIN H14      [get_ports {status_out[2]}]
set_property PACKAGE_PIN H15      [get_ports {status_out[3]}]
set_property PACKAGE_PIN G13      [get_ports {status_out[4]}]
set_property PACKAGE_PIN H13      [get_ports {status_out[5]}]
set_property PACKAGE_PIN J13      [get_ports {status_out[6]}]
set_property PACKAGE_PIN J14      [get_ports {status_out[7]}]
set_property IOSTANDARD  LVCMOS18 [get_ports {status_out[*]}]
set_false_path -to [get_ports {status_out[*]}]
