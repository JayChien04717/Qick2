"""Stimulus, bit-exact check and waveform views for the Vivado simulation record.

  record.py gen   mux|flux|pfb <dir>     writes the stimulus (pfb: also needs ../projects/qick2_216_1b/sim_pfb/work from its run.sh)
  record.py check mux|flux|pfb <dir>     checks the RTL output of the same run that is shown in the waveform window
  record.py views mux|flux|pfb <dir>     writes one .wcfg per picture, at the times that the simulation reported

mux and flux use the generator and the checker of the IP test (tb/run_test.py); only the list of cases is different.
"""
import importlib.util
import json
import os
import sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
IP = os.path.join(HERE, "..", "ip")
PFB = os.path.join(HERE, "..", "projects", "qick2_216_1b", "sim_pfb")
N, NF, NS = 11, 1, 3                                    # flux settings of qick2_216_1b


def load(path):
    argv, sys.argv = sys.argv, [path, "", "", str(NF), str(NS), str(N)]
    spec = importlib.util.spec_from_file_location("t_" + os.path.basename(os.path.dirname(os.path.dirname(path))), path)
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); sys.argv = argv
    return m


def mux_test():
    T = load(os.path.join(IP, "qick2_sg_mux8", "tb", "run_test.py")); M = T.M
    f = [5550.0, 5830.0, 6110.0, 6390.0, 6670.0, 6950.0, 7230.0, 7490.0]
    rng = np.random.RandomState(5)
    ph = [int(rng.randint(0, 2 ** 32, dtype=np.int64)) for _ in f]
    tones = lambda g: [(M.freq2reg(v), o, int(x)) for v, o, x in zip(f, ph, g)]
    cases = [dict(name="1 to 8 tones without a gap", tones=tones([4095] * 8), table=np.zeros(0, int), bursts=[[(2 ** n - 1, 40) for n in range(1, 9)]]),
             dict(name="8 / 3 / 1 tones, 32 ns cosine edges", tones=tones([4095] * 8), table=M.raised_cosine(16), bursts=[[(255, 120)], [(7, 120)], [(1, 120)]]),
             dict(name="one gain per tone", tones=tones(32766 * np.arange(8, 0, -1) // 8), table=np.zeros(0, int), bursts=[[(1 << t, 40) for t in range(8)]])]
    T.cases = lambda: cases
    return T


def flux_test():
    T = load(os.path.join(IP, "qick2_flux_predist", "tb", "run_test.py")); M = T.M
    env = np.zeros(T.WORDS * 8, np.int64)
    edge = 0.5 * (1 + np.tanh((np.arange(64) - 31.5) / (0.7e-9 * M.FS)))
    env[0:64] = np.round(edge * 32766); env[64:128] = env[0:64][::-1]
    n = T.WORDS - 16                                                        # one shape over the rest of the memory
    t = (np.arange(n * 8) + 0.5) / (n * 8)
    env[128:] = np.round(32766 * np.sin(2 * np.pi * t) * (0.35 + 0.65 * np.sin(np.pi * t) ** 2))
    inv = M.inverse_poles(T.LINE)
    c = dict(fast=[M.fast_coefs(*v) for v in inv[:NF]], slow=[M.slow_coefs(*v) for v in inv[NF:NF + NS]], dc=0)
    g = 32000
    pulse = [dict(outsel=0, gain=g, nsamp=8, addr=0), dict(outsel=1, gain=g // 2, nsamp=1229), dict(outsel=0, gain=g, nsamp=8, addr=8)]
    cases = [dict(c, name="5 us pulse, correction off", enable=False, cmds=pulse, wait=900),
             dict(c, name="5 us pulse, correction on", cmds=pulse, line=T.LINE, wait=900),
             dict(c, name="8.27 us envelope", cmds=[dict(outsel=2, gain=16000, nsamp=n, addr=16)], wait=300)]
    T.cases = lambda nf, ns: (env, cases)
    return T


# --- filter bank: the tones and registers of the 2457.6 MSPS case, but the tones start one after another
STEP, FIRST, LEN = 0.75, 0.75, 7.5                                          # us


def pfb_info():
    return json.load(open(os.path.join(PFB, "work", "fs_2457.60", "info.json")))


def pfb_gen(d):
    i = pfb_info(); fs, amp = i["fs"], 3600
    n = np.arange(int(LEN * fs) // 32 * 32)
    x = np.round(sum(amp * np.cos(2 * np.pi * (f / fs * n + k / 8)) * (n >= (FIRST + STEP * k) * fs) for k, f in enumerate(i["tones"])))
    Z = np.fft.fft(x * np.array([1, -1j, -1, 1j])[n % 4]); q = len(n) // 4
    z = np.fft.ifft(np.concatenate([Z[:q], Z[-q:]]))                        # fs/4 mixer and 2x decimation of the converter
    w = ((np.round(z.imag).astype(np.int64) & 0xFFFF) << 16 | np.round(z.real).astype(np.int64) & 0xFFFF).reshape(-1, 4)
    open(os.path.join(d, "in.txt"), "w").write("".join("%08x%08x%08x%08x\n" % tuple(r[::-1]) for r in w))
    open(os.path.join(d, "cfg.txt"), "w").write(open(os.path.join(PFB, "work", "fs_2457.60", "cfg.txt")).read())


def pfb_check(d):
    i = pfb_info(); amp = 3600
    rows = [l.strip() for l in open(os.path.join(d, "out.txt"))]
    rows = [l if "x" not in l.lower() else "0" * 64 for l in rows]
    m = np.array([[int(l[8 * j:8 * j + 8], 16) for j in range(8)] for l in rows], np.int64)[:, ::-1]
    s16 = lambda v: v - ((v & 0x8000) << 1)
    s = s16(m & 0xFFFF) + 1j * s16(m >> 16)
    k0 = marks(d); delay = round((k0["out"][0] - k0["in"][0]) / 3.2)            # clocks before the first output; 8 converter samples per clock
    t = (delay + 8 * np.arange(len(s))) * 8 / i["fs"]; bad = 0              # us, one output every 8 clocks
    # a tone that switches on at once disturbs every channel from about 0.42 to 0.80 us later; compare outside of these times
    quiet = np.all([(t < FIRST + STEP * j + 0.42) | (t > FIRST + STEP * j + 0.80) for j in range(8)], axis=0)
    for k, p in enumerate(i["ports"]):
        a = np.abs(s[:, p]); on = t[np.argmax(a > amp / 2)]; start = FIRST + STEP * k
        before, after = a[quiet & (t < start)], a[quiet & (t > start + 0.8)]
        leak = 20 * np.log10(max(before.max() if len(before) else 0, 0.5) / amp)
        gain = after / amp; ok = leak < -30 and abs(gain - 1).max() < 0.05; bad += not ok
        print("channel %d, tone %.1f MHz: on after %.2f us, amplitude %.3f to %.3f, before its own tone at most %.1f dB  %s" % (
            p, i["tones"][k], on - start, gain.min(), gain.max(), leak, "ok" if ok else "BAD"))
    print("RESULT %s  %d outputs of 8 channels" % ("PASS" if not bad else "FAIL", len(s)))
    return bad


# --- waveform views
YEL, CYA, GRN, ORA, MAG, WHI = "#FFFF00", "#00FFFF", "#00FF00", "#FFA500", "#FF80FF", "#FFFFFF"
bit = lambda n, c=GRN: (n, None, c, 0, None)
num = lambda n, w, c=CYA: (n, w, c, 0, None)
ana = lambda n, w, h, lo, hi, c=YEL: (n, w, c, h, (lo, hi))


def marks(d):
    out = {}
    for l in open(os.path.join(d, "xsim.out"), errors="replace"):
        if l.startswith("@@MARK"): _, k, t = l.split(); out.setdefault(k, []).append(float(t))
    return out


def views(kind, d):
    m = marks(d)
    if kind == "mux":
        rows = [bit("clk_491M52", WHI), bit("command_accept"), num("command_mask", 8), num("tones_on", 4), bit("output_valid")]
        dac = lambda h: ana("dac_sample", 16, h, -33000, 33000)
        on, off = (lambda p: m["valid1_%d" % p]), (lambda p: m["valid0_%d" % p])
        return [("mux_1_tone_count", rows[1:] + [dac(610)], m["cmd1"][0] - 20, off(1)[-1] + 30, on(1)[0]),
                ("mux_2_cosine_edges", rows[1:] + [dac(610)], m["cmd2"][0] - 20, off(2)[-1] + 30, on(2)[0]),
                ("mux_3_latency", rows + [dac(580)], m["cmd2"][0] - 6, on(2)[0] + 44, on(2)[0]),
                ("mux_4_gain_per_tone", rows[1:] + [dac(610)], m["cmd3"][0] - 20, off(3)[-1] + 30, on(3)[0])]
    if kind == "flux":
        r = [bit("command_accept"), bit("correction_on")]
        err = lambda h, v: ana("error_ppm", 32, h, -v, v, ORA)
        w = lambda h: [ana(n, 16, h, 15000, 16800, k) for n, k in (("ideal", WHI), ("dac_sample", YEL), ("at_chip", CYA))]     # top of the pulse, 15,999 LSB
        a, b, c = m["cmd1"][0], m["cmd2"][0], m["cmd3"][0]
        full = [ana(n, 16, 222, -17500, 17500, k) for n, k in (("ideal", WHI), ("dac_sample", YEL), ("at_chip", CYA))]
        return [("flux_1_off_and_on", r + w(120) + [err(160, 30000), err(150, 300)], a - 500, b + 9000, a),
                ("flux_2_edge_off", r + w(150) + [err(220, 30000)], a - 20, a + 500, a),
                ("flux_3_edge_on", r + w(120) + [err(160, 30000), err(150, 300)], b - 20, b + 500, b),
                ("flux_4_long_envelope", r + full, c - 200, c + 9300, c)]
    r = [ana("adc_i", 16, 90, -32768, 32767, WHI)]
    for k in range(8): r += [ana("ch%d_i" % k, 16, 40, -4000, 4000, YEL), ana("ch%d_q" % k, 16, 40, -4000, 4000, CYA)]
    t, us = m["in"][0], 307.2 * 3.2                                         # the test bench clock is 3.2 ns; the real one is 3.255 ns
    return [("pfb_1_eight_tones", r, t, t + LEN * us, t + FIRST * us)]


OPEN, FULL = 119, 1482                                  # Vivado applies the zoom while a new pane is 119 pixels wide; shot.ps1 shows 1482 pixels


def wcfg(top, name, rows, t0, t1, cur):
    t1 = t0 + (t1 - t0) * OPEN / FULL
    p = lambda k, v: '      <obj_property name="%s">%s</obj_property>\n' % (k, v)
    s = '<?xml version="1.0" encoding="UTF-8"?>\n<wave_config>\n   <wave_state>\n   </wave_state>\n   <db_ref_list>\n      <db_ref path="%s.wdb" id="1">\n' % top
    s += '         <top_modules>\n            <top_module name="%s" />\n         </top_modules>\n      </db_ref>\n   </db_ref_list>\n   <zoom_setting>\n' % top
    s += "".join('      <%s time="%.6f us"></%s>\n' % (k, v / 1000, k) for k, v in (("ZoomStartTime", t0), ("ZoomEndTime", t1), ("Cursor1Time", cur)))
    s += '   </zoom_setting>\n   <column_width_setting>\n      <NameColumnWidth column_width="190"></NameColumnWidth>\n      <ValueColumnWidth column_width="80"></ValueColumnWidth>\n'
    s += '   </column_width_setting>\n   <WVObjectSize size="%d" />\n' % len(rows)
    for n, w, c, h, y in rows:
        full = n if w is None else "%s[%d:0]" % (n, w - 1)
        s += '   <wvobject type="%s" fp_name="/%s/%s">\n' % ("logic" if w is None else "array", top, n) + p("ElementShortName", full) + p("ObjectShortName", full)
        if w: s += p("Radix", "BINARYRADIX" if n == "command_mask" else "SIGNEDDECRADIX" if y else "UNSIGNEDDECRADIX")
        s += p("CustomSignalColor", c) + p("UseCustomSignalColor", "true")
        if y:
            s += p("WaveformStyle", "STYLE_ANALOG") + p("CellHeight", h) + p("AnalogYRangeType", "ANALOG_YRANGETYPE_FIXED") + p("AnalogYRangeMin", "%f" % y[0])
            s += p("AnalogYRRangeMax", "%f" % y[1]) + p("AnalogInterpolation", "ANALOG_INTERPOLATION_HOLD") + p("AnalogOffscale", "ANALOG_OFFSCALE_CLIP") + p("AnalogHorizLine", "0.000000")
        s += "   </wvobject>\n"
    return s + "</wave_config>\n"


if __name__ == "__main__":
    mode, kind, d = sys.argv[1:4]
    if mode == "views":
        for name, rows, t0, t1, cur in views(kind, d):
            open(os.path.join(d, name + ".wcfg"), "w").write(wcfg("wave_" + kind, name, rows, t0, t1, cur))
            print("%s  %.3f to %.3f us" % (name, t0 / 1000, t1 / 1000))
        sys.exit(0)
    if kind == "pfb": sys.exit(int(bool((pfb_gen if mode == "gen" else pfb_check)(d))))
    T = mux_test() if kind == "mux" else flux_test()
    a = (d,) if kind == "mux" else (d, NF, NS)
    if mode == "gen": T.gen(*a)
    else: sys.exit(int(bool(T.check(*a))))
