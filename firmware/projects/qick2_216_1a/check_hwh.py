"""Clock checks on the exported hardware description. Exit code 1 if any of them fails.

usage: python check_hwh.py <design>.hwh [expected t_clk in MHz, default 245.76]

1. Every RFDC tile gets the fabric clock it needs.
2. Every command path from the tProc to a generator or readout: both ends of each link use the same clock net, so
   clocks only change inside a clock-crossing block. The flux path has no crossing, the XY and mux paths have one.
3. QICK's own metadata code reads the expected t_clk (skipped if the qick sources are not next to this repository).
"""
import os
import sys
import types
import xml.etree.ElementTree as ET

root = ET.parse(sys.argv[1]).getroot()
want = float(sys.argv[2]) if len(sys.argv) > 2 else 245.76
mods = {m.get("FULLNAME").lstrip("/"): m for m in root.findall("./MODULES/MODULE")}
port = {n: {p.get("NAME"): p for p in m.findall("./PORTS/PORT")} for n, m in mods.items()}
bus = {n: {b.get("NAME"): b.get("BUSNAME") for b in m.findall("./BUSINTERFACES/BUSINTERFACE")} for n, m in mods.items()}
kind = {n: m.get("MODTYPE") for n, m in mods.items()}
bad = 0


def report(ok, text):
    global bad
    bad += not ok
    print("%-8s %s" % ("ok" if ok else "FAIL", text))


# 1. RFDC tiles
rfname = [n for n in mods if kind[n] == "usp_rf_data_converter"][0]
par = {p.get("NAME"): p.get("VALUE") for p in mods[rfname].iter("PARAMETER")}
tiles = {"dac": {}, "adc": {}}
for t_kind, side in (("dac", "s"), ("adc", "m")):
    for t in range(4):
        up = t_kind.upper()
        if par.get("C_%s%d_Enable" % (up, t)) != "1":
            continue
        tiles[t_kind][t] = {"f_out": float(par["C_%s%d_Outclk_Freq" % (up, t)])}
        need = float(par["C_%s%d_Fabric_Freq" % (up, t)])
        p = port[rfname]["%s%d_axis_aclk" % (side, t)]
        have = float(p.get("CLKFREQUENCY")) / 1e6
        report(abs(need - have) < 1e-3, "%s tile %d at %s GSPS needs %.3f MHz, has %.3f MHz (%s)" % (
            up, t, par["C_%s%d_Sampling_Rate" % (up, t)], need, have, p.get("SIGNAME")))

# 2. Command paths. For each block type: input bus, clock of that input, clock of the output.
CROSS = {"axis_clock_converter": "S_AXIS", "axis_cdcsync_v1": None}
PASS = {"axis_register_slice": "S_AXIS", "sg_translator": "s_tproc_axis", "axis_tmux_v1": "s_axis"}
ENDS = {"axis_signal_gen_v6": ("s1_axis", 1), "axis_sg_mux8_v1": ("s_axis", 1), "axis_dyn_readout_v1": ("s0_axis", 1),
        "axis_flux_predist_v1": ("s1_axis", 0), "axis_sg_mux8_v3": ("s_axis", 1)}
driver = {}
for n in mods:
    for b in mods[n].findall("./BUSINTERFACES/BUSINTERFACE"):
        if b.get("TYPE") in ("INITIATOR", "MASTER"):
            driver[b.get("BUSNAME")] = (n, b.get("NAME"))


def net(n, p):
    return port[n][p].get("SIGNAME"), float(port[n][p].get("CLKFREQUENCY", 0)) / 1e6


for n in sorted(mods, key=lambda x: (kind[x], len(x), x)):
    if kind[n] not in ENDS:
        continue
    b, crossings = ENDS[kind[n]]
    clk, f_end = net(n, "aclk")
    here, names, ok = n, [], True
    while True:
        here, out = driver[bus[here][b]]
        k = kind[here]
        if k == "qick_processor":
            src, f_src = net(here, "t_clk_i")
            ok &= src == clk
            break
        if k in CROSS:
            ok &= net(here, "m_axis_aclk")[0] == clk
            clk = net(here, "s_axis_aclk")[0]
            names.append(here)
            b = CROSS[k] or "s" + out[1:]
        elif k in PASS:
            ok &= net(here, "aclk")[0] == clk
            b = PASS[k]
        else:
            raise SystemExit("unknown block %s (%s) in the command path of %s" % (here, k, n))
    ok &= len(names) == crossings
    report(ok, "tProc %-8s %.2f MHz -> %.2f MHz %-24s %s" % (
        out, f_src, f_end, n, "through " + ", ".join(names) if names else "same net " + src))

# 3. QICK's view of the tProc clocks
tproc = [n for n in mods if kind[n] == "qick_processor"][0]
ip = os.path.join(os.path.dirname(os.path.abspath(__file__)), *[".."] * 4 + ["qick_lib", "qick", "ip.py"])
if os.path.exists(ip):
    for name, attrs in (("pynq", {}), ("pynq.overlay", {"DefaultIP": object}), ("qick", {"obtain": None})):
        sys.modules[name] = types.ModuleType(name)
        sys.modules[name].__dict__.update(attrs)
    qick_ip = types.ModuleType("qick_ip")
    exec(compile(open(ip, encoding="utf-8").read(), ip, "exec"), qick_ip.__dict__)

    class Soc(dict):
        parser = types.SimpleNamespace(root=root)

    meta = qick_ip.QickMetadata(Soc(rf={"tiles": tiles}))
    core, time = (meta.trace_clk_back(tproc, p) for p in ("c_clk_i", "t_clk_i"))      # same calls as Axis_QickProcessor
    report(abs(time["f_clk"] - want) < 1e-6, "QICK f_time = %r MHz from %s" % (time["f_clk"], time["source"]))
    report(core["f_clk"] <= time["f_clk"], "QICK f_core = %r MHz from %s, not above f_time" % (core["f_clk"], core["source"]))
else:
    print("skipped  QICK f_time: %s not found" % os.path.normpath(ip))
sys.exit(bad > 0)
