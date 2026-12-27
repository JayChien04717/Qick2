# In addition to timing.xdc of 1a. ADC A runs from its own PLL: registers cross through synchronizers, samples through
# the FIFO in qick2_ro_select.
set clk_axi  [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */usp_rf_data_converter_0/s_axi_aclk}]]]
set clk_adc1 [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */usp_rf_data_converter_0/clk_adc1}]]]
set clk_adc2 [get_clocks -of_objects [get_nets -of_objects [get_pins -hier -filter {name =~ */usp_rf_data_converter_0/clk_adc2}]]]
set_clock_groups -name clk_axi_to_adc1  -asynchronous -group $clk_axi  -group $clk_adc1
set_clock_groups -name clk_adc2_to_adc1 -asynchronous -group $clk_adc2 -group $clk_adc1
