# Phase 1a: v24 block design -> 8 DC flux channels with pre-distortion on DAC tiles 2-3.
# Runs on the open block design d_1 made by bd_v24_base.tcl. See 10_zcu216_16dac_qick2_floorplan.md.

proc loads {src} {
  set out {}
  foreach p [get_bd_pins -of_objects [get_bd_nets -of_objects [get_bd_pins $src]]] {
    set n [string trimleft $p /]
    if {$n ne $src} { lappend out $n }
  }
  return [lsort $out]
}
proc move_to {src pins} {
  foreach p $pins {
    disconnect_bd_net [get_bd_nets -of_objects [get_bd_pins $p]] [get_bd_pins $p]
    connect_bd_net [get_bd_pins $src] [get_bd_pins $p]
  }
}
proc expect {what got want} {
  if {[lsort $got] ne [lsort $want]} { error "$what:\n  got  [lsort $got]\n  want [lsort $want]" }
}

set rf usp_rf_data_converter_0
# tProc wave port k -> translator -> old int4 generator, in DAC order 20..23, 30..33
set int4   {3 4 5 6 7 8 9 10}
set trans  {8 9 10 11 12 13 14 15}
set dac    {20 21 22 23 30 31 32 33}
set axi_mi {29 30 32 33 34 35 36 37}

# 1. Remove the 8 int4 generators, remembering their register addresses.
set seg_base {}
foreach i $int4 {
  set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] -filter "NAME =~ *axis_sg_int4_v2_${i}_*"]
  if {[llength $seg] != 1} { error "int4 $i: address segment not found: $seg" }
  lappend seg_base [get_property OFFSET $seg]
}
foreach i $int4 { delete_bd_objs [get_bd_cells axis_sg_int4_v2_$i] }

# 2. DAC tiles 2-3: 3.93216 GSPS, real in and out, 2x interpolation, 8 samples per 245.76 MHz clock, DC coupled.
set cfg {}
foreach t {2 3} {
  lappend cfg CONFIG.DAC${t}_Sampling_Rate 3.93216 CONFIG.DAC${t}_Outclk_Freq 245.760 CONFIG.DAC${t}_Link_Coupling 1
  foreach s {0 1 2 3} {
    lappend cfg CONFIG.DAC_Mode${t}$s 0 CONFIG.DAC_Data_Type${t}$s 0 CONFIG.DAC_Mixer_Type${t}$s 1 \
                CONFIG.DAC_Mixer_Mode${t}$s 2 CONFIG.DAC_Interpolation_Mode${t}$s 2 CONFIG.DAC_Data_Width${t}$s 8
  }
}
set_property -dict $cfg [get_bd_cells $rf]

# 3. clk_core: 245.76 MHz in; c_clk 215.04 MHz as before, plus t_clk 430.08 MHz.
set_property -dict [list CONFIG.PRIM_IN_FREQ {245.760} CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {215.040} \
  CONFIG.CLKOUT2_USED {true} CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {430.080} CONFIG.JITTER_SEL {Min_O_Jitter}] [get_bd_cells clk_core]

# 4. Resets for the two new clock domains.
foreach {name clk} [list rst_tproc clk_core/clk_out2 rst_dac1 $rf/clk_dac1] {
  create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 $name
  set_property -dict [list CONFIG.RESET_BOARD_INTERFACE {Custom} CONFIG.USE_BOARD_FLOW {true}] [get_bd_cells $name]
  connect_bd_net [get_bd_pins $clk] [get_bd_pins $name/slowest_sync_clk]
  connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_resetn0] [get_bd_pins $name/ext_reset_in]
}
connect_bd_net [get_bd_pins clk_core/locked] [get_bd_pins rst_tproc/dcm_locked]

# 5. The tProc timing domain moves from clk_dac2 to the MMCM.
set tcell {}
foreach i {4 5 6 7 8 9 10 11 12 13 14 15} { lappend tcell sg_translator_$i/aclk sg_translator_$i/aresetn }
lappend tcell axis_tmux_v1_0/aclk axis_tmux_v1_0/aresetn qick_processor_0/t_clk_i qick_processor_0/t_resetn
foreach c {axis_cdcsync_v1_0 axis_cdcsync_v1_2 axis_v6_cmd_cdc_0 axis_v6_cmd_cdc_1 axis_v6_cmd_cdc_2 axis_mux8_cmd_cdc} {
  lappend tcell $c/s_axis_aclk $c/s_axis_aresetn
}
move_to clk_core/clk_out2            [lsearch -all -inline -regexp $tcell {(aclk|t_clk_i)$}]
move_to rst_tproc/peripheral_aresetn [lsearch -all -inline -regexp $tcell {resetn$}]

# 6. DAC tile 1 gets its own clock, so tile 0 can change its sampling rate alone later on.
set t1 [list $rf/s1_axis_aclk $rf/s1_axis_aresetn axis_sg_mux8_v1_0/aclk axis_sg_mux8_v1_0/aresetn \
             axis_mux8_cmd_cdc/m_axis_aclk axis_mux8_cmd_cdc/m_axis_aresetn]
foreach i {0 1 2} { lappend t1 axis_v6_cmd_cdc_$i/m_axis_aclk axis_v6_cmd_cdc_$i/m_axis_aresetn }
foreach i {4 5 6} { lappend t1 axis_signal_gen_v6_$i/aclk axis_signal_gen_v6_$i/aresetn }
move_to $rf/clk_dac1                [lsearch -all -inline -regexp $t1 {aclk$}]
move_to rst_dac1/peripheral_aresetn [lsearch -all -inline -regexp $t1 {resetn$}]

# 7. Flux channels: translator (t_clk) -> clock crossing -> flux IP (clk_dac2) -> RFDC.
set fclk {}; set frst {}
for {set k 0} {$k < 8} {incr k} {
  set fx qick2_flux_predist_$k
  set cc axis_flux_cmd_cdc_$k
  create_bd_cell -type ip -vlnv QICK2:QICK2:qick2_flux_predist:1.0 $fx
  set_property -dict [list CONFIG.N {9} CONFIG.N_FAST {1} CONFIG.N_SLOW {3}] [get_bd_cells $fx]
  create_bd_cell -type ip -vlnv xilinx.com:ip:axis_clock_converter:1.1 $cc
  set_property -dict [list CONFIG.SYNCHRONIZATION_STAGES {3} CONFIG.TDATA_NUM_BYTES {20}] [get_bd_cells $cc]

  connect_bd_intf_net [get_bd_intf_pins sg_translator_[lindex $trans $k]/m_gen_v6_axis] [get_bd_intf_pins $cc/S_AXIS]
  connect_bd_intf_net [get_bd_intf_pins $cc/M_AXIS] [get_bd_intf_pins $fx/s1_axis]
  connect_bd_intf_net [get_bd_intf_pins $fx/m_axis] [get_bd_intf_pins $rf/s[lindex $dac $k]_axis]
  connect_bd_intf_net [get_bd_intf_pins axis_switch_gen/[format M%02d_AXIS [expr {7 + $k}]]] [get_bd_intf_pins $fx/s0_axis]
  connect_bd_intf_net [get_bd_intf_pins ps8_0_axi_periph/[format M%02d_AXI [lindex $axi_mi $k]]] [get_bd_intf_pins $fx/s_axi]

  connect_bd_net [get_bd_pins clk_core/clk_out2]            [get_bd_pins $cc/s_axis_aclk]
  connect_bd_net [get_bd_pins rst_tproc/peripheral_aresetn] [get_bd_pins $cc/s_axis_aresetn]
  connect_bd_net [get_bd_pins $rf/clk_dac2]                 [get_bd_pins $cc/m_axis_aclk] [get_bd_pins $fx/aclk]
  connect_bd_net [get_bd_pins rst_dac2/peripheral_aresetn]  [get_bd_pins $cc/m_axis_aresetn] [get_bd_pins $fx/aresetn]
  connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_clk0]    [get_bd_pins $fx/s_axi_aclk] [get_bd_pins $fx/s0_axis_aclk]
  connect_bd_net [get_bd_pins rst_100/peripheral_aresetn]   [get_bd_pins $fx/s_axi_aresetn] [get_bd_pins $fx/s0_axis_aresetn]
  lappend fclk $cc/m_axis_aclk $fx/aclk
  lappend frst $cc/m_axis_aresetn $fx/aresetn

  assign_bd_address -offset [lindex $seg_base $k] -range 0x00001000 \
    -target_address_space [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] [get_bd_addr_segs $fx/s_axi/reg0] -force
}

# 8. Nothing else may be left on the clocks that changed.
expect "clk_dac2 loads" [loads $rf/clk_dac2] [concat $fclk $rf/s2_axis_aclk $rf/s3_axis_aclk rst_dac2/slowest_sync_clk clk_core/clk_in1]
expect "rst_dac2 loads" [loads rst_dac2/peripheral_aresetn] [concat $frst $rf/s2_axis_aresetn $rf/s3_axis_aresetn]
set t0 [list $rf/s0_axis_aclk rst_dac0/slowest_sync_clk axis_cdcsync_v1_0/m_axis_aclk]
foreach i {0 1 2 3} { lappend t0 axis_signal_gen_v6_$i/aclk axis_register_slice_$i/aclk axis_register_slice_[expr {$i + 4}]/aclk sg_translator_$i/aclk }
expect "clk_dac0 loads" [loads $rf/clk_dac0] $t0
