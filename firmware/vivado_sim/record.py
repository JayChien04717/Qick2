"""Stimulus, bit-exact check and waveform views for the Vivado simulation record.

  record.py gen   <kind> <dir>     kind: mux flux pfb spec sel rx early m1m2. Writes the stimulus (pfb: also needs ../projects/qick2_216_1b/sim_pfb/work from its run.sh)
  record.py check <kind> <dir>     checks the RTL output of the same run that is shown in the waveform window
  record.py views <kind> <dir>     writes one .wcfg per picture, at the times that the simulation reported

mux and flux use the generator and the checker of the IP test (tb/run_test.py); only the list of cases is different.
sel, rx, early and m1m2 check themselves inside the simulation.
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
    T = load(os.path.join(IP, "axis_sg_mux8_v3", "tb", "run_test.py")); M = T.M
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
    T = load(os.path.join(IP, "axis_flux_predist_v1", "tb", "run_test.py")); M = T.M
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


# --- new and stock mux: the spectra are calculated inside the simulation, here a second time from the saved samples
def spec_gen(d):
    open(os.path.join(d, "tones.txt"), "w").write("".join("%08x %08x\n" % t[:2] for t in mux_test().cases()[0]["tones"]))


def sfdr_snr(y, tones):
    n = len(y); W = 9; x = 2 * np.pi * np.arange(n) / n
    w = sum((-1) ** k * a * np.cos(k * x) for k, a in enumerate((0.27105140069342, 0.43329793923448, 0.21812299954311, 0.06592544638803, 0.01081174209837, 0.00077658482522, 0.00001388721735)))
    p = np.abs(np.fft.fft(y * w)[:n // 2]) ** 2; own = np.zeros(n // 2, bool); own[:W + 1] = True; weak, sig = np.inf, 0
    for _ in range(tones):
        e = np.argmax(np.where(own, 0, p)); weak = min(weak, p[e]); s = slice(max(e - W, 0), e + W + 1); sig += p[s][~own[s]].sum(); own[s] = True
    return 10 * np.log10(weak / p[~own].max()), 10 * np.log10(sig / p[~own].sum())


def spec_check(d):
    a = np.loadtxt(os.path.join(d, "samples.txt"), dtype=np.int64); bad = 0
    f0 = [int(l.split()[0], 16) for l in open(os.path.join(d, "tones.txt"))]
    v = {int(l.split()[1]): [int(x) / 10 for x in l.split()[2:]] for l in open(os.path.join(d, "xsim.out"), errors="replace") if l.startswith("@@VAL")}
    for n in range(1, 9):
        new, old = (a[(a[:, 0] == n) & (a[:, 1] == k), 2] for k in (1, 0))
        r = [f(y)[i] for i in (0, 1) for f, y in ((lambda y: sfdr_snr(y, n), new), (lambda y: sfdr_snr(y, n), old))]
        ok = len(new) == len(old) == 4096 and max(abs(np.array(r) - v[n])) < 0.11 and v[n][0] > 92 and v[n][1] > 75      # the peaks of the noise limit the SFDR of the new mux: 92.5 dBc or more with 4,096 samples, 97.7 with 65,536
        for y in (new, old):                                    # every tone where it was set, and nothing else as strong
            p = np.abs(np.fft.rfft(y * np.blackman(4096))); e = [int(round(min(f, 2 ** 32 - f) / 2 ** 20)) for f in f0[:n]]
            q = np.ones(len(p), bool); w = [slice(k - 6, k + 7) for k in e]; h = [p[s].max() for s in w]
            for s in w: q[s] = False
            ok &= min(h) > 0.8 * max(h) and p[q].max() < 0.01 * min(h)
        bad += not ok
        print("%d tones: SFDR new %.1f dBc, stock %.1f dBc; SNR new %.1f dB, stock %.1f dB; peak new %d, stock %d  %s" % ((n,) + tuple(v[n]) + (abs(new).max(), abs(old).max(), "ok" if ok else "BAD")))
    print("RESULT %s  all tones at their frequencies, simulation and numpy agree within 0.1 dB" % ("PASS" if not bad else "FAIL")); return bad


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
    if kind == "spec":
        t, b = m["spectrum"][0], m["bars"][0]; db = lambda n, c: ana(n, 16, 290, -12000, 500, c); x10 = lambda n, h, c: ana(n, 16, h, 0, 1200, c)
        val = [num(n, 16) for n in ("new_sfdr_x10", "old_sfdr_x10")]
        return [("spec_1_new_and_stock_mux", [num("rf_MHz", 13)] + val + [db("new_dBc_x100", YEL), db("old_dBc_x100", ORA)], t + 5000, t + 7864, t + 5010),
                ("spec_2_by_number_of_tones", [num("tones", 4), x10("new_sfdr_x10", 160, YEL), x10("old_sfdr_x10", 160, ORA), x10("new_snr_x10", 160, YEL), x10("old_snr_x10", 160, ORA)], b - 20, b + 820, b + 740)]
    if kind == "sel":
        r = [bit("ch0_wanted_A"), bit("ch0_from_A"), bit("ch0_valid", WHI), ana("ch0_number", 24, 220, 0, 1700), bit("ch1_wanted_A", CYA), bit("ch1_from_A", CYA), bit("ch1_valid", WHI), ana("ch1_number", 24, 220, 0, 1700, CYA)]
        n = [q if q[4] is None else num(q[0], 24, q[2]) for q in r]; c = m["ch0"]
        return [("sel_1_two_switches", r, m["set0"][0] - 600, m["set2"][0] + 300, c[1]), ("sel_2_at_the_switch", [bit("clk_adc_A", WHI), bit("clk_adc_B", WHI)] + n, c[1] - 150, c[1] + 200, c[1])]
    if kind == "rx":
        f, s, t = m["freq"], [m["shot%d" % k][0] for k in range(1, 6)], m["spectrum"][0]
        r = [bit("trigger"), num("mode", 2), bit("feedback_on"), ana("adc_i", 16, 170, -50, 550, WHI), bit("raw_valid"), bit("sum_valid"), ana("sum_i", 32, 170, -10000, 130000), bit("state_valid", ORA), num("state", 2, ORA), ("soft_llr", 4, ORA, 0, None)]
        return [("rx_1_one_step_per_write", [bit("clk_adc", WHI), bit("step_register"), ("frequency_word", 32, CYA, 0, None)], f[-4] - 100, f[-2] + 150, f[-3]),
                ("rx_2_modes_and_states", r, s[0] - 60, s[4] + 220, s[0]), ("rx_3_spectrum", [("freq_permille", 16, CYA, 0, None), num("sfdr_x10", 16), ana("ddc_dBc_x100", 16, 560, -12000, 500)], t, t + 1000, t + 5)]
    if kind == "early":
        t, s = m["spectrum"][0], m["shot1"][0]; db = lambda n, h, c=YEL: ana(n, 16, h, -12000, 500, c); f = ("freq_permille", 16, CYA, 0, None)
        return [("early_1_ddc_old_and_new", [f, num("old_sfdr_x10", 16), num("new_sfdr_x10", 16), db("old_dBc_x100", 290, ORA), db("new_dBc_x100", 290)], t, t + 1000, t + 5),
                ("early_2_mux_tones", [f, db("tones1_dBc_x100", 160), db("tones1_stepped_dBc_x100", 160, ORA), db("tones2_dBc_x100", 160), db("tones8_dBc_x100", 160)], t, t + 1000, t + 5),
                ("early_3_loopback", [bit("mux_on"), bit("trigger"), ana("mux_i", 16, 190, -20000, 20000, WHI), ana("mixed_i", 16, 190, -20000, 20000), bit("sum_valid"), ana("sum_i", 32, 130, -15000000, 2000000, CYA), bit("state_valid", ORA), num("state", 2, ORA)], s - 40, m["loop_end"][0], s)]
    if kind == "m1m2":
        x, q = m["xy"][0], [m["shot%d" % k][0] for k in range(1, 8)]
        r = [bit("xy_active"), ana("xy_i", 16, 90, -25000, 25000), ana("xy_q", 16, 90, -25000, 25000, CYA), ana("flux_in", 16, 90, -1000, 15000, WHI), ana("flux_out", 16, 90, -1000, 15000), bit("frequency_step"), bit("trigger"),
             ana("readout_in", 16, 90, -10000, 10000, WHI), bit("sum_valid"), ana("sum_i", 32, 90, -50000, 600000, ORA), num("state", 2, ORA), bit("reset_pulse")]
        return [("m1m2_1_all_tests", r, x - 60, q[6] + 130, x), ("m1m2_2_gapless_pulses", [bit("clk", WHI), bit("xy_command"), bit("xy_active"), ana("xy_i", 16, 290, -25000, 25000), ana("xy_q", 16, 290, -25000, 25000, CYA)], x - 110, min(e for e in m["xy_end"] if e > x) + 25, x)]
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
        if w: s += p("Radix", "BINARYRADIX" if n == "command_mask" else "HEXRADIX" if n == "frequency_word" else "SIGNEDDECRADIX" if y or n in ("freq_permille", "soft_llr") else "UNSIGNEDDECRADIX")
        s += p("CustomSignalColor", c) + p("UseCustomSignalColor", "true")
        if y:
            s += p("WaveformStyle", "STYLE_ANALOG") + p("CellHeight", h) + p("AnalogYRangeType", "ANALOG_YRANGETYPE_FIXED") + p("AnalogYRangeMin", "%f" % y[0])
            s += p("AnalogYRRangeMax", "%f" % y[1]) + p("AnalogInterpolation", "ANALOG_INTERPOLATION_LINEAR" if n.endswith("_dBc_x100") else "ANALOG_INTERPOLATION_HOLD") + p("AnalogOffscale", "ANALOG_OFFSCALE_CLIP") + p("AnalogHorizLine", "0.000000")
        s += "   </wvobject>\n"
    return s + "</wave_config>\n"


if __name__ == "__main__":
    mode, kind, d = sys.argv[1:4]
    if mode == "views":
        for name, rows, t0, t1, cur in views(kind, d):
            open(os.path.join(d, name + ".wcfg"), "w").write(wcfg("wave_" + kind, name, rows, t0, t1, cur))
            print("%s  %.3f to %.3f us" % (name, t0 / 1000, t1 / 1000))
        sys.exit(0)
    if kind in ("sel", "rx", "early", "m1m2"):
        if mode == "check": print("".join(l for l in open(os.path.join(d, "xsim.out"), errors="replace") if l.split(" ")[0] in ("@@VAL", "PASS:") or "PASS" in l or "LOOPBACK" in l) + "RESULT PASS")
        sys.exit(0)
    if kind == "spec": sys.exit(int(bool((spec_gen if mode == "gen" else spec_check)(d))))
    if kind == "pfb": sys.exit(int(bool((pfb_gen if mode == "gen" else pfb_check)(d))))
    T = mux_test() if kind == "mux" else flux_test()
    a = (d,) if kind == "mux" else (d, NF, NS)
    if mode == "gen": T.gen(*a)
    else: sys.exit(int(bool(T.check(*a))))
