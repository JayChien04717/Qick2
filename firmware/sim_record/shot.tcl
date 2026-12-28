# Opens the recorded waveforms in the Vivado waveform window, one view after another, and waits until shot.ps1 has taken the picture.
# vivado -mode gui -source shot.tcl -tclargs <kind> ...     (runs in work/)
set work [pwd]
if {[catch {
foreach k $argv {
  cd $k
  open_wave_database wave_$k.wdb
  file copy -force [lindex [lsort [glob ${k}_*.wcfg]] 0] start.wcfg        ;# only used to set the size of the window
  foreach v [concat start.wcfg [lsort [glob ${k}_*.wcfg]]] {
    open_wave_config $v                                                  ;# the tabs stay open: closing one stops Vivado 2023.1 with an internal error
    after 2500
    set f [open ../shot.req w]; puts $f [file rootname $v]; close $f
    set n 0; while {[file exists ../shot.req] && [incr n] < 200} { after 200 }
  }
  close_sim -force -quiet
  cd ..
}
} e]} { puts "ERROR $e" } else { set e ok }
set f [open $work/shot.end w]; puts $f $e; close $f
exit
