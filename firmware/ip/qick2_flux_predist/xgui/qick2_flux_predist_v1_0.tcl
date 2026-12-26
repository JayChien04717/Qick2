# Definitional proc to organize widgets for parameters.
proc init_gui { IPINST } {
  ipgui::add_param $IPINST -name "Component_Name"
  #Adding Page
  set Page_0 [ipgui::add_page $IPINST -name "Page 0"]
  ipgui::add_param $IPINST -name "N" -parent ${Page_0}
  ipgui::add_param $IPINST -name "N_FAST" -parent ${Page_0}
  ipgui::add_param $IPINST -name "N_SLOW" -parent ${Page_0}


}

proc update_PARAM_VALUE.N { PARAM_VALUE.N } {
	# Procedure called to update N when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.N { PARAM_VALUE.N } {
	# Procedure called to validate N
	return true
}

proc update_PARAM_VALUE.N_FAST { PARAM_VALUE.N_FAST } {
	# Procedure called to update N_FAST when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.N_FAST { PARAM_VALUE.N_FAST } {
	# Procedure called to validate N_FAST
	return true
}

proc update_PARAM_VALUE.N_SLOW { PARAM_VALUE.N_SLOW } {
	# Procedure called to update N_SLOW when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.N_SLOW { PARAM_VALUE.N_SLOW } {
	# Procedure called to validate N_SLOW
	return true
}


proc update_MODELPARAM_VALUE.N { MODELPARAM_VALUE.N PARAM_VALUE.N } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.N}] ${MODELPARAM_VALUE.N}
}

proc update_MODELPARAM_VALUE.N_FAST { MODELPARAM_VALUE.N_FAST PARAM_VALUE.N_FAST } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.N_FAST}] ${MODELPARAM_VALUE.N_FAST}
}

proc update_MODELPARAM_VALUE.N_SLOW { MODELPARAM_VALUE.N_SLOW PARAM_VALUE.N_SLOW } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.N_SLOW}] ${MODELPARAM_VALUE.N_SLOW}
}

