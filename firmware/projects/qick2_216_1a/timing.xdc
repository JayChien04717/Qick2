# Clocks. All RF tiles run from one reference, but without MTS their phases are unknown, so every
# crossing below goes through a FIFO or a synchronizer and is treated as asynchronous.
set clk_axi  [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */usp_rf_data_converter_0/s_axi_aclk}]]]
set clk_core [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */clk_core/clk_out1}]]]
set clk_time [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */clk_core/clk_out2}]]]
set clk_adc2 [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */usp_rf_data_converter_0/clk_adc2}]]]
set clk_dac0 [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */usp_rf_data_converter_0/clk_dac0}]]]
set clk_dac1 [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */usp_rf_data_converter_0/clk_dac1}]]]
set clk_dac2 [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */usp_rf_data_converter_0/clk_dac2}]]]
set clk_ddr4 [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */ddr4/ddr4_0/c0_ddr4_ui_clk}]]]

# Registers and DMA to every data clock
set_clock_groups -name clk_axi_to_adc2 -asynchronous -group $clk_axi -group $clk_adc2
set_clock_groups -name clk_axi_to_dac0 -asynchronous -group $clk_axi -group $clk_dac0
set_clock_groups -name clk_axi_to_dac1 -asynchronous -group $clk_axi -group $clk_dac1
set_clock_groups -name clk_axi_to_dac2 -asynchronous -group $clk_axi -group $clk_dac2
set_clock_groups -name clk_axi_to_core -asynchronous -group $clk_axi -group $clk_core
set_clock_groups -name clk_axi_to_time -asynchronous -group $clk_axi -group $clk_time
set_clock_groups -name clk_axi_to_ddr4 -asynchronous -group $clk_axi -group $clk_ddr4

# tProc timing clock (430.08 MHz) to the generators and the readout
set_clock_groups -name clk_time_to_dac0 -asynchronous -group $clk_time -group $clk_dac0
set_clock_groups -name clk_time_to_dac1 -asynchronous -group $clk_time -group $clk_dac1
set_clock_groups -name clk_time_to_dac2 -asynchronous -group $clk_time -group $clk_dac2
set_clock_groups -name clk_time_to_adc2 -asynchronous -group $clk_time -group $clk_adc2

# tProc core clock to its timing clock, and to the readouts that feed tProc inputs
set_clock_groups -name clk_core_to_time -asynchronous -group $clk_core -group $clk_time
set_clock_groups -name clk_core_to_adc2 -asynchronous -group $clk_core -group $clk_adc2

# Readout to DDR4
set_clock_groups -name clk_ddr4_to_adc2 -asynchronous -group $clk_ddr4 -group $clk_adc2

# readout triggers
set_false_path -through [get_pins -hier -filter {name =~ */qick_processor_0/trig_*_o}]

# Resets, as in v24. rst_dac2 now only serves the 245.76 MHz flux logic, so it stays timed.
set_false_path -through [get_pins -hier -filter {name =~ */rst_tproc/peripheral_aresetn[0]}]
set_false_path -through [get_pins -hier -filter {name =~ */rst_dac0/peripheral_aresetn[0]}]
set_false_path -through [get_pins -hier -filter {name =~ */rst_dac1/peripheral_aresetn[0]}]
