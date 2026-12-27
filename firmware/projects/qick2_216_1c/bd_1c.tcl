# Phase 1c: a second ADC tile with its own sampling rate and filter bank. Each of the 8 readout buffers can use either.
# Runs on the open block design d_1 after the 1a and 1b scripts, and uses the procedures of bd_1a.tcl.
#
#   vin22 -> ADC tile 2 (ADC B, up to 2.4576 GSPS)  -> axis_pfb_readout_v4_0 -> sb_k \
#                                                                                     qick2_ro_select_0 -> buffer k
#   vin12 -> ADC tile 1 (ADC A, up to 2.33472 GSPS) -> axis_pfb_readout_v4_1 -> sa_k /
set pfb axis_pfb_readout_v4_1
set sel qick2_ro_select_0

# 1. ADC tile 1, block 2: same data format as block 2 of tile 2. Tile 2 forwards the 245.76 MHz reference clock, and
#    tile 1 multiplies it with its own PLL, so the two rates are independent. Software can only lower the rate set here;
#    2.33472 GSPS is the highest rate that the plan needs on ADC A.
set_property -dict [list CONFIG.ADC1_Enable 1 CONFIG.ADC1_PLL_Enable true CONFIG.ADC1_Refclk_Freq 245.760 \
  CONFIG.ADC1_Sampling_Rate 2.33472 CONFIG.ADC1_Outclk_Freq 291.840 CONFIG.ADC_Slice12_Enable true \
  CONFIG.ADC_Data_Type12 1 CONFIG.ADC_Mixer_Type12 1 CONFIG.ADC_Mixer_Mode12 0 CONFIG.ADC_Coarse_Mixer_Freq12 2 \
  CONFIG.ADC_Decimation_Mode12 2 CONFIG.ADC_Data_Width12 8] [get_bd_cells $rf]
set_property -dict [list CONFIG.ADC2_Clock_Dist 1 CONFIG.ADC1_Clock_Source 2] [get_bd_cells $rf]
foreach {p v} {ADC1_Clock_Source 2 ADC2_Clock_Dist 1 ADC1_PLL_Enable true ADC2_PLL_Enable true} {
  if {![string equal -nocase [get_property CONFIG.$p [get_bd_cells $rf]] $v]} { error "RFDC $p is [get_property CONFIG.$p [get_bd_cells $rf]], expected $v" }
}
foreach p {Data_Type Mixer_Type Mixer_Mode Coarse_Mixer_Freq Decimation_Mode Data_Width} {
  set a [get_property CONFIG.ADC_${p}12 [get_bd_cells $rf]];  set b [get_property CONFIG.ADC_${p}22 [get_bd_cells $rf]]
  if {$a ne $b} { error "ADC block 12 and 22 differ in $p: $a, $b" }
}
create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin12_0
connect_bd_intf_net [get_bd_intf_ports vin12_0] [get_bd_intf_pins $rf/vin12]

# 2. Clock and reset of ADC A
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_adc1
set_property -dict [list CONFIG.RESET_BOARD_INTERFACE {Custom} CONFIG.USE_BOARD_FLOW {true}] [get_bd_cells rst_adc1]
connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_resetn0] [get_bd_pins rst_adc1/ext_reset_in]

# 3. Second filter bank, and the selector in front of the 8 broadcasters that feed the buffers
create_bd_cell -type ip -vlnv QICK:QICK:axis_pfb_readout_v4:1.0 $pfb
create_bd_cell -type ip -vlnv QICK2:QICK2:qick2_ro_select:1.0 $sel
connect_bd_intf_net [get_bd_intf_pins $rf/m12_axis] [get_bd_intf_pins $pfb/s_axis]
for {set k 0} {$k < 8} {incr k} {
  set to [get_bd_intf_pins axis_broadcaster_[expr {$k + 2}]/S_AXIS]
  set net [get_bd_intf_nets -of_objects $to]
  if {[lsearch [get_bd_intf_pins -of_objects $net] /axis_pfb_readout_v4_0/m${k}_axis] < 0} { error "broadcaster [expr {$k + 2}] is not driven by output $k of the filter bank" }
  delete_bd_objs $net
  connect_bd_intf_net [get_bd_intf_pins axis_pfb_readout_v4_0/m${k}_axis] [get_bd_intf_pins $sel/sb${k}_axis]
  connect_bd_intf_net [get_bd_intf_pins $pfb/m${k}_axis]                  [get_bd_intf_pins $sel/sa${k}_axis]
  connect_bd_intf_net [get_bd_intf_pins $sel/m${k}_axis]                  $to
}
connect_bd_net [get_bd_pins $rf/clk_adc1] [get_bd_pins $rf/m1_axis_aclk] [get_bd_pins rst_adc1/slowest_sync_clk] \
  [get_bd_pins $pfb/aclk] [get_bd_pins $sel/a_aclk]
connect_bd_net [get_bd_pins rst_adc1/peripheral_aresetn] [get_bd_pins $rf/m1_axis_aresetn] [get_bd_pins $pfb/aresetn] [get_bd_pins $sel/a_aresetn]
connect_bd_net [get_bd_pins $rf/clk_adc2]                [get_bd_pins $sel/aclk]
connect_bd_net [get_bd_pins rst_adc2/peripheral_aresetn] [get_bd_pins $sel/aresetn]

# 4. Registers
set n [get_property CONFIG.NUM_MI [get_bd_cells ps8_0_axi_periph]]
set_property CONFIG.NUM_MI [expr {$n + 2}] [get_bd_cells ps8_0_axi_periph]
foreach c [list $pfb $sel] {
  set m [format M%02d $n];  incr n
  connect_bd_intf_net [get_bd_intf_pins ps8_0_axi_periph/${m}_AXI] [get_bd_intf_pins $c/s_axi]
  connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_clk0]   [get_bd_pins ps8_0_axi_periph/${m}_ACLK]    [get_bd_pins $c/s_axi_aclk]
  connect_bd_net [get_bd_pins rst_100/peripheral_aresetn]  [get_bd_pins ps8_0_axi_periph/${m}_ARESETN] [get_bd_pins $c/s_axi_aresetn]
  assign_bd_address -target_address_space [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] [get_bd_addr_segs $c/s_axi/reg0]
}
expect "clk_adc1 loads" [loads $rf/clk_adc1] [list $rf/m1_axis_aclk rst_adc1/slowest_sync_clk $pfb/aclk $sel/a_aclk]
