"""Compare the fabric clock every RFDC tile needs with the clock that is connected to it.

usage: python check_hwh.py <design>.hwh        exit code 1 if a tile gets the wrong clock
"""
import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.argv[1]).getroot()
rf = [m for m in root.iter("MODULE") if m.get("MODTYPE") == "usp_rf_data_converter"][0]
par = {p.get("NAME"): p.get("VALUE") for p in rf.iter("PARAMETER")}
clk = {p.get("NAME"): p for p in rf.iter("PORT") if p.get("NAME", "").endswith("axis_aclk")}
bad = 0
for kind, side in (("DAC", "s"), ("ADC", "m")):
    for t in range(4):
        if par.get("C_%s%d_Enable" % (kind, t)) != "1":
            continue
        need = float(par["C_%s%d_Fabric_Freq" % (kind, t)])
        port = clk["%s%d_axis_aclk" % (side, t)]
        have = float(port.get("CLKFREQUENCY")) / 1e6
        ok = abs(need - have) < 1e-3
        bad += not ok
        print("%s tile %d  %8s GSPS  needs %.3f MHz, has %.3f MHz (%s)  %s" % (
            kind, t, par["C_%s%d_Sampling_Rate" % (kind, t)], need, have, port.get("SIGNAME"), "ok" if ok else "MISMATCH"))
sys.exit(bad > 0)
