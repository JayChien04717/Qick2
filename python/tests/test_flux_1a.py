"""Checks qickv2 against the Phase 1a and 1b firmware without a board.   usage: python tests/test_flux_1a.py [design.hwh]

QickSoc starts from the real .hwh file with a stand-in for PYNQ (fake_pynq.py). Pulses are then followed all the way:
the register writes, envelope data and waveform words that qickv2 produces are fed to the reference model of the flux IP,
which matches the RTL bit for bit.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
sys.path[:0] = [os.path.join(HERE, ".."), HERE, os.path.join(ROOT, "firmware", "ip", "axis_flux_predist_v1", "model")]
import numpy as np
import fake_pynq

fake_pynq.install()
import flux_predist_model as M
from qickv2 import QickConfig, QickProgramV2, QickV2Program, flux_predist as F
from qickv2.asm_v2 import QickSweep1D
from qickv2.qick import QickSoc

HWH = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "firmware", "projects", "qick2_216_1a", "release", "qick2_216_1a.hwh")
LINE = [(-0.05, 0.008), (0.03, 0.06), (-0.02, 1.0), (0.015, 30.0)]        # test case of the plan, section 5.3
FLUX = 8                                                                    # first flux generator


def raises(what, f, *a, **kw):
    try:
        f(*a, **kw)
    except (RuntimeError, ValueError) as e:
        assert what in str(e), "wrong message: %s" % e
        return
    raise AssertionError("no error, expected: %s" % what)


def s(v, bits):
    v = int(v) & ((1 << bits) - 1)
    return v - (1 << bits) if v >> (bits - 1) else v


def coefs_from_registers(reg, n_fast, n_slow):
    """What the hardware uses, from the register contents."""
    c = lambda a: s(reg[a], 18)
    e = lambda a: int(reg[a]) >> 20 & 15
    fast = [dict(w11=c(b), w21=c(b + 1), w22=c(b + 2), w4=[c(b + 3 + k) for k in range(4)], a=[c(b + 7 + k) for k in range(8)],
                 la1=c(b + 15), la2=c(b + 16), g=c(b + 17), e=e(b + 17), b=c(b + 18)) for b in range(16, 16 + 20 * n_fast, 20)]
    slow = [dict(la1=c(b), la2=c(b + 1), g=c(b + 2), e=e(b + 2), b=c(b + 3)) for b in range(64, 64 + 4 * n_slow, 4)]
    assert s(reg[6], 18) == sum(v["b"] for v in slow)
    return fast, slow


def commands(prog, names):
    """Waveform words of these pulses, translated like sg_translator does (OUT_TYPE 0)."""
    out = []
    for name in names:
        for w in prog.pulses[name].waveforms:
            raw = prog.waves[prog.wave2idx[w if isinstance(w, str) else w.name]].compile().tobytes()
            f = lambda lo, n: int.from_bytes(raw[lo:lo + n], "little")
            conf = f(20, 2)
            out.append(dict(freq=f(0, 4), phase=f(4, 4), addr=f(8, 3) & 0xFFFF, gain=s(f(12, 4), 16), nsamp=f(16, 4) & 0xFFFF,
                            outsel=conf & 3, stdy_zero=conf >> 3 & 1))
    return out


def envelope(gen):
    """Envelope memory after all DMA transfers. (Only valid while no other generator has loaded an envelope.)"""
    mem, start, sent = np.zeros(gen["maxlen"], np.int64), 0, list(gen.dma.sent)
    for a, v in gen.mmio.log:
        if a == 1:
            start = v
        if (a, v) == (2, 1):
            data = np.frombuffer(sent.pop(0), np.int32)
            mem[start:start + len(data)] = (data & 0xFFFF).astype(np.uint16).view(np.int16)
    assert not sent
    return mem


def make(soccfg, ch=FLUX, **kw):
    prog = QickProgramV2(soccfg)
    prog.declare_gen(ch=ch, nqz=1)
    n = 128
    edge = 0.5 * (1 + np.tanh((np.arange(n // 2) - n / 4 + 0.5) / 2.0)) * soccfg.get_maxv(ch)
    prog.add_envelope(ch, "edge", idata=np.concatenate([edge, edge[::-1]]))
    prog.add_pulse(ch=ch, name="flat", style="flat_top", envelope="edge", gain=0.8, length=20.0)
    prog.add_envelope(ch, "saw", idata=np.linspace(-1, 1, 48) * soccfg.get_maxv(ch))
    prog.add_pulse(ch=ch, name="arb", style="arb", envelope="saw", gain=0.8)
    prog.add_pulse(ch=ch, name="const", style="const", gain=0.8, length=1.0, **kw)
    prog.pulse(ch=ch, name="flat", t=0)
    prog.pulse(ch=ch, name="arb", t=40)
    prog.pulse(ch=ch, name="const", t=50)
    prog.end()
    prog.compile()
    return prog


def load(prog, soc):
    """The generator part of config_all(). (config_all() itself needs the 64-bit C long of the board's Linux.)"""
    prog.load_envelopes(soc)
    prog.config_gens(soc)


def main():
    soc = QickSoc(HWH)
    gens = [g["type"] for g in soc["gens"]]
    assert gens[4] in ("axis_sg_mux8_v1", "axis_sg_mux8_v3")
    assert gens[:4] + gens[5:] == ["axis_signal_gen_v6"] * 4 + ["axis_signal_gen_v6"] * 3 + ["axis_flux_predist_v1"] * 8, gens
    assert [g["dac"] for g in soc["gens"]] == ["%d%d" % (t, b) for t in range(4) for b in range(4)]
    assert abs(soc["tprocs"][0]["f_time"] - 245.76) < 1e-9
    g = soc["gens"][FLUX]
    assert (g["samps_per_clk"], g["f_fabric"], g["n_fast"], g["n_slow"]) == (8, 245.76, 1, 3) and g["maxlen"] in (4096, 16384)
    print("ok  16 generators: 7 XY, 1 mux, 8 flux; %d readouts; f_time = 245.76 MHz" % len(soc["readouts"]))

    flux = soc.gens[FLUX]
    assert {a for a, _ in flux.mmio.log} == {1, 2}, "start-up must not touch the bias or the pre-distortion"
    d = dict(flux.description)
    d["parameters"] = dict(d["parameters"], N_FAST="2")
    keep = fake_pynq.PRESET.pop(d["type"])
    raises("do not belong together", type(flux), d)
    fake_pynq.PRESET[d["type"]] = keep
    print("ok  start-up leaves the flux bias alone; a .bit that does not match the .hwh is refused")

    # Coefficients: same integers as the model that the RTL was verified against
    rng = np.random.RandomState(1)
    n = 0
    for _ in range(300):
        nf, ns = [(1, 3), (2, 2)][rng.randint(2)]
        k = rng.randint(1, nf + ns + 1)
        line = [(a, t) for a, t in zip(rng.uniform(-.06, .06, k), np.sort(np.exp(rng.uniform(np.log(0.003), np.log(100), k))))]
        try:
            want = M.inverse_poles([(a, t * 1e-6) for a, t in line])
            got = F.inverse_poles(line)
        except ValueError:
            continue
        assert np.allclose([v for p in got for v in p], [v for b, t in want for v in (b, t * 1e6)], rtol=1e-9)
        nf_used = min(nf, k)
        a = dict(F.register_writes([F.fast_coefs(1966.08, *p) for p in got[:nf_used]], [F.slow_coefs(1966.08, *p) for p in got[nf_used:]], nf, ns))
        b = M.register_writes([M.fast_coefs(B, t * 1e-6) for B, t in got[:nf_used]], [M.slow_coefs(B, t * 1e-6) for B, t in got[nf_used:]])
        for addr, v in b:
            if addr not in (0, 3):
                assert a.pop(addr) == v
                n += 1
        assert not any(a.values()), "unused poles must have amplitude 0"
    print("ok  %d coefficients identical to the RTL reference model" % n)
    raises("at most 4", soc.set_flux_predistortion, FLUX, [(0.01, t) for t in (0.01, 0.1, 1, 10, 100)])
    raises("no inverse", soc.set_flux_predistortion, FLUX, [(-1.2, 1.0)])
    raises("all different", soc.set_flux_predistortion, FLUX, [(0.01, 1.0), (0.02, 1.0)])
    raises("not a flux generator", soc.set_flux_predistortion, 0, LINE)
    raises("between -1 and 1", soc.set_flux_dc, FLUX, 1.5)

    # From the user's pulse to the samples in front of the DAC
    for label, cfg in (("on the board", soc), ("remote", QickConfig(soc.get_cfg()))):
        info = soc.set_flux_predistortion(FLUX, LINE)
        soc.set_flux_dc(FLUX, 0.1)
        prog = make(cfg)
        load(prog, soc)
        reg = flux.mmio.array
        assert reg[0] & 1
        fast, slow = coefs_from_registers(reg, 1, 3)
        env = envelope(flux)
        cmds = commands(prog, ["flat"])
        assert [(c["outsel"], c["gain"]) for c in cmds] == [(2, 26212), (1, 26212), (2, 26212)] and not any(c["freq"] or c["phase"] for c in cmds)
        x = M.play(cmds, env, 512)
        peak = 0.8 * 32766 * 32766 / 32768
        assert abs(x.max() / 16 - peak) < 1, "flat_top reaches %.1f, expected %.1f" % (x.max() / 16, peak)
        n_flat = cmds[1]["nsamp"] * 8
        for i in (64, 64 + n_flat):
            assert abs(x[i] - x[i - 1]) / 16 < 1, "step between a ramp and the flat part"
        x = np.concatenate([x, np.zeros(8 * 740, np.int64)])
        y, sat = M.predistort(x, fast, slow, s(reg[3], 16))
        assert not sat.any()
        dc = round(0.1 * 32766)
        err = lambda v: 100 * np.abs(M.line_response(v, [(a, t * 1e-6) for a, t in LINE]) - x / 16) / peak
        top, tail = slice(74, len(x) - 8 * 740 - 64), slice(len(x) - 8 * 740 + 10, None)
        e, raw = err(y - dc), err(x / 16)
        print("ok  flat_top at gain 0.8, %-12s flat part %.4f%% (uncorrected %.2f%%), tail %.4f%% (%.2f%%)" % (
            label + ":", e[top].max(), raw[top].max(), e[tail].max(), raw[tail].max()))
        assert max(e[top].max(), e[tail].max()) < 0.02
        assert np.abs(M.play(commands(prog, ["const"]), env, 512) / 16 - peak).max() < 1
        # up to 1 from truncating the gain and 0.5 from rounding the envelope
        assert np.abs(M.play(commands(prog, ["arb"]), env, 512) / 16 - np.linspace(-peak, peak, 48)).max() < 2
    print("ok  gain means the same level for const, arb and flat_top")
    assert soc.get_flux_status(FLUX) == {"predistortion": True, "dc": dc / 32766, "saturated": False}
    assert 0.9 < info["max_gain"] <= 1 and len(info["fast"]) == 1 and len(info["slow"]) == 3
    x = M.play([dict(outsel=1, gain=int(info["max_gain"] * 32766), nsamp=30000)], env, 512)
    assert not M.predistort(x, fast, slow, 0)[1].any(), "max_gain saturates"
    soc.set_flux_predistortion(FLUX, None)
    assert soc.get_flux_status(FLUX)["predistortion"] is False and s(flux.mmio.array[3], 16) == dc
    print("ok  status, max_gain; switching the correction off keeps the bias")

    # Things that must be refused or accepted at compile time
    prog = QickProgramV2(soc)
    prog.declare_gen(ch=FLUX, nqz=1)
    raises("no DDS", prog.add_pulse, ch=FLUX, name="f", style="const", gain=0.1, length=0.1, freq=100, phase=0)
    prog.add_pulse(ch=FLUX, name="old", style="const", gain=0.1, length=0.1, freq=0, phase=0)
    raises("no DC output", soc.set_nyquist, FLUX, 2)

    class Sweep(QickV2Program):
        def _initialize(self, cfg):
            self.declare_gen(ch=0, nqz=1)
            self.declare_gen(ch=4, nqz=2, mux_freqs=[6000, 6100], mux_gains=[0.5, 0.5])
            self.declare_gen(ch=FLUX, nqz=1)
            self.add_loop("amp", 11)
            self.add_gauss(ch=0, name="g", sigma=0.01, length=0.04)
            self.add_cosine(ch=FLUX, name="ramp", length=0.0325521, even_length=True)
            self.add_pulse(ch=0, name="pi", style="arb", envelope="g", freq=5000, phase=0, gain=0.5)
            self.add_pulse(ch=4, name="ro", style="const", length=1.0, mask=[0, 1])
            self.add_pulse(ch=FLUX, name="z", style="flat_top", envelope="ramp", gain=QickSweep1D("amp", -0.5, 0.5), length=0.1)
            self.add_pulse(ch=FLUX, name="hold", style="const", gain=0.2, length=0.1, stdysel="last")

        def _body(self, cfg):
            self.pulse(ch=0, name="pi", t=0)
            self.pulse(ch=FLUX, name="z", t=0.05)
            self.pulse(ch=FLUX, name="hold", t=0.5)
            self.pulse(ch=4, name="ro", t=1.0)

    prog = Sweep(soc, reps=1, final_delay=1.0)
    prog.compile()
    load(prog, soc)
    c = commands(prog, ["z", "hold"])
    assert [v["gain"] for v in c] == [-16383] * 3 + [6553] and [v["stdy_zero"] for v in c] == [1, 1, 1, 0]
    steps = prog.get_pulse_param("z", "gain", as_array=True)
    assert np.allclose(steps, np.linspace(-0.5, 0.5, 11), atol=1e-3)
    print("ok  XY, mux and a swept flux pulse in one program")

    class Old(QickV2Program):
        def _initialize(self, cfg):
            self.set_flux_iir(ch=0, tau_cycles=8, amp=0.4)

        def _body(self, cfg):
            pass

    raises("no qick2_flux_drive_0", Old(soc, reps=1, final_delay=1.0).apply_qick2_hw, soc)
    assert "qick" not in sys.modules
    print("ok  a setting for hardware that is not in this firmware is an error\nALL PASSED")


if __name__ == "__main__":
    if not os.path.exists(HWH):
        sys.exit("SKIPPED: %s not found (impl.tcl creates it)" % os.path.normpath(HWH))
    main()
