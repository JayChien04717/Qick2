# Phase 1b: replaces the stock 8-tone mux on DAC 10 by the slim one with edge windows. Everything else stays as in 1a.
# Runs on the open block design d_1 after bd_v24_base.tcl and bd_1a.tcl, and uses the procedures of bd_1a.tcl.
set old axis_sg_mux8_v1_0
set mx  axis_sg_mux8_v3_0

set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] -filter "NAME =~ *${old}_*"]
if {[llength $seg] != 1} { error "$old: address segment not found: $seg" }
set base [get_property OFFSET $seg]
delete_bd_objs [get_bd_cells $old]

create_bd_cell -type ip -vlnv QICK2:QICK2:axis_sg_mux8_v3:1.0 $mx
connect_bd_intf_net [get_bd_intf_pins axis_mux8_cmd_cdc/M_AXIS]    [get_bd_intf_pins $mx/s_axis]
connect_bd_intf_net [get_bd_intf_pins $mx/m_axis]                  [get_bd_intf_pins $rf/s10_axis]
connect_bd_intf_net [get_bd_intf_pins ps8_0_axi_periph/M04_AXI]    [get_bd_intf_pins $mx/s_axi]
connect_bd_net [get_bd_pins $rf/clk_dac1]                          [get_bd_pins $mx/aclk]
connect_bd_net [get_bd_pins rst_dac1/peripheral_aresetn]           [get_bd_pins $mx/aresetn]
connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_clk0]             [get_bd_pins $mx/s_axi_aclk]
connect_bd_net [get_bd_pins rst_100/peripheral_aresetn]            [get_bd_pins $mx/s_axi_aresetn]
assign_bd_address -offset $base -range 0x00001000 \
  -target_address_space [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] [get_bd_addr_segs $mx/s_axi/reg0] -force

# Same loads on the tile 1 clock as in 1a, with the new mux in place of the old one.
expect "clk_dac1 loads" [loads $rf/clk_dac1] [concat [lsearch -all -inline -not -exact $t1clk $old/aclk] $mx/aclk]
if {[llength [get_bd_cells -quiet -filter {NAME =~ axis_sg_mux8_v1*}]]} { error "the old mux is still there" }

# ---- Plan v3.4, section 6.3 ----
# Envelope and readout memories. 7.86432 GSPS XY: 2^10 clocks = 2.08 us. Flux: 2^11 clocks = 8.33 us.
# Readout: 1024 points = 26.7 us on the 8 filter bank channels, 4096 points = 13.3 us on the dynamic readouts.
foreach i {0 1 2 3 4 5 6} { set_property CONFIG.N {10} [get_bd_cells axis_signal_gen_v6_$i] }
foreach k {0 1 2 3 4 5 6 7} { set_property CONFIG.N {11} [get_bd_cells axis_flux_predist_v1_$k] }
foreach i {2 3 4 5 6 7 8 9} { set_property -dict {CONFIG.N_BUF {10} CONFIG.N_WGT {10}} [get_bd_cells axis_weighted_buffer_$i] }
set_property -dict {CONFIG.N_BUF {12} CONFIG.N_WGT {12}} [get_bd_cells axis_weighted_buffer_0]

# Second dynamic readout, on ADC tile 2 block 1 (vin21). The base design left a gap here: port 2 of the tProc
# multiplexer and the names with index 1 are free. It is readout channel 9 in Python, after the 8 filter bank channels.
#   tProc output 4 -> axis_tmux port 2 -> axis_cdcsync_v1_2 -> sg_translator_17 -> axis_dyn_readout_v1_1
#   vin21 -> axis_dyn_readout_v1_1 -> axis_broadcaster_1 -> axis_weighted_buffer_1 -> tProc input 10, DMA switches
proc copy_cell {from to} {
  set v [get_property VLNV [get_bd_cells $from]]
  create_bd_cell -type ip -vlnv $v $to
  set cfg {}
  foreach p [list_property [get_bd_cells $from] -regexp {CONFIG\..*}] {
    if {[string match "user*" [string tolower [get_property ${p}.VALUE_SRC [get_bd_cells $from]]]]} { lappend cfg $p [get_property $p [get_bd_cells $from]] }
  }
  if {[llength $cfg]} { set_property -dict $cfg [get_bd_cells $to] }
}
set dyn axis_dyn_readout_v1_1
set buf axis_weighted_buffer_1

set cfg [list CONFIG.ADC_Slice21_Enable {true}]
foreach p {Data_Type Mixer_Type Mixer_Mode Coarse_Mixer_Freq Decimation_Mode Data_Width} {
  lappend cfg CONFIG.ADC_${p}21 [get_property CONFIG.ADC_${p}20 [get_bd_cells $rf]]
}
set_property -dict $cfg [get_bd_cells $rf]
foreach p {Slice Data_Type Mixer_Type Mixer_Mode Coarse_Mixer_Freq Decimation_Mode Data_Width} {
  set q [expr {$p eq "Slice" ? "_Enable" : ""}]
  set a [get_property CONFIG.ADC_${p}20$q [get_bd_cells $rf]];  set b [get_property CONFIG.ADC_${p}21$q [get_bd_cells $rf]]
  if {$a ne $b} { error "ADC block 20 and 21 differ in $p: $a, $b" }
}
create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin21_0
connect_bd_intf_net [get_bd_intf_ports vin21_0] [get_bd_intf_pins $rf/vin21]

copy_cell axis_dyn_readout_v1_0  $dyn
copy_cell axis_weighted_buffer_0 $buf
copy_cell axis_broadcaster_0     axis_broadcaster_1
copy_cell axis_clk_cnvrt_avg_0   axis_clk_cnvrt_avg_1
copy_cell sg_translator_16       sg_translator_17
foreach {c p n} {axis_cdcsync_v1_2 N 2  axis_switch_mr NUM_SI 2  axis_switch_ddr NUM_SI 10  axis_switch_avg NUM_SI 10
                 axis_switch_buf NUM_SI 10  axis_switch_wgt NUM_MI 10  qick_processor_0 IN_PORT_QTY 11  qick_processor_0 OUT_TRIG_QTY 21} {
  set_property CONFIG.$p $n [get_bd_cells $c]
}
foreach {a b} [list axis_tmux_v1_0/m2_axis axis_cdcsync_v1_2/s1_axis  axis_cdcsync_v1_2/m1_axis sg_translator_17/s_tproc_axis \
    sg_translator_17/m_readout_v3_axis $dyn/s0_axis  $rf/m21_axis $dyn/s1_axis  $dyn/m0_axis axis_switch_mr/S01_AXIS \
    $dyn/m1_axis axis_broadcaster_1/S_AXIS  axis_broadcaster_1/M00_AXIS $buf/s_axis  axis_broadcaster_1/M01_AXIS axis_switch_ddr/S09_AXIS \
    $buf/m0_axis axis_switch_avg/S09_AXIS  $buf/m1_axis axis_switch_buf/S09_AXIS  axis_switch_wgt/M09_AXIS $buf/s1_axis_weights \
    $buf/m2_axis axis_clk_cnvrt_avg_1/S_AXIS  axis_clk_cnvrt_avg_1/M_AXIS qick_processor_0/s10_axis] {
  connect_bd_intf_net [get_bd_intf_pins $a] [get_bd_intf_pins $b]
}
connect_bd_net [get_bd_pins qick_processor_0/trig_20_o] [get_bd_pins $buf/trigger]
# Clocks and resets: every pin of a new block goes where the same pin of the block it was copied from goes.
foreach {old new} [list axis_dyn_readout_v1_0 $dyn axis_weighted_buffer_0 $buf axis_broadcaster_0 axis_broadcaster_1 \
    axis_clk_cnvrt_avg_0 axis_clk_cnvrt_avg_1 sg_translator_16 sg_translator_17] {
  foreach p [get_bd_pins -of_objects [get_bd_cells $old] -filter {(TYPE == clk || TYPE == rst) && DIR == I}] {
    connect_bd_net -net [get_bd_nets -of_objects $p] [get_bd_pins $new/[file tail $p]]
  }
}
set n [get_property CONFIG.NUM_MI [get_bd_cells ps8_0_axi_periph]]
set_property CONFIG.NUM_MI [expr {$n + 1}] [get_bd_cells ps8_0_axi_periph]
set m [format M%02d $n]
connect_bd_intf_net [get_bd_intf_pins ps8_0_axi_periph/${m}_AXI] [get_bd_intf_pins $buf/s_axi]
connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_clk0]  [get_bd_pins ps8_0_axi_periph/${m}_ACLK]
connect_bd_net [get_bd_pins rst_100/peripheral_aresetn] [get_bd_pins ps8_0_axi_periph/${m}_ARESETN]
assign_bd_address -offset 0x000400070000 -range 0x00010000 -target_address_space [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] [get_bd_addr_segs $buf/s_axi/reg0] -force

# No pin of the new blocks may be left open, except outputs that the first dynamic readout does not use either.
foreach {old new} [list axis_dyn_readout_v1_0 $dyn axis_weighted_buffer_0 $buf axis_broadcaster_0 axis_broadcaster_1 \
    axis_clk_cnvrt_avg_0 axis_clk_cnvrt_avg_1 sg_translator_16 sg_translator_17] {
  foreach {cmd net} {get_bd_pins get_bd_nets get_bd_intf_pins get_bd_intf_nets} {
    foreach p [$cmd -of_objects [get_bd_cells $old]] {
      set q $new/[file tail $p]
      if {[llength [$net -quiet -of_objects $p]] != [llength [$net -quiet -of_objects [$cmd $q]]]} { error "$q: not connected like $p" }
    }
  }
}
