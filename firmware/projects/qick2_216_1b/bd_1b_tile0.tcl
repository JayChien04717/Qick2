# DAC tile 0 (4 XY channels) at 9.58464 GSPS, 599.04 MHz fabric, as in the official rfbv2_standard firmware.
# Runs after bd_1b.tcl. Tile 1 keeps its own 7.86432 GSPS (it shares its clock with the mux).
set_property -dict [list CONFIG.DAC0_Sampling_Rate 9.58464 CONFIG.DAC0_Outclk_Freq 599.040] [get_bd_cells $rf]
foreach i {0 1 2 3} { set_property CONFIG.N {11} [get_bd_cells axis_signal_gen_v6_$i] }      ;# 2^11 clocks = 3.42 us
foreach {p v} {DAC0_Sampling_Rate 9.58464 DAC0_Outclk_Freq 599.040 DAC1_Sampling_Rate 7.86432 DAC1_Outclk_Freq 491.520} {
  if {[get_property CONFIG.$p [get_bd_cells $rf]] != $v} { error "RFDC $p is [get_property CONFIG.$p [get_bd_cells $rf]], expected $v" }
}
