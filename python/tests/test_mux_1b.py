"""Checks qickv2 against the Phase 1b firmware without a board.   usage: python tests/test_mux_1b.py [design.hwh]

QickSoc starts from the real .hwh file with a stand-in for PYNQ (fake_pynq.py). The register writes and commands that
qickv2 produces for the readout mux are fed to the reference model of the IP, which matches the RTL bit for bit.
"""
import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
sys.path[:0] = [os.path.join(HERE, ".."), HERE, os.path.join(ROOT, "firmware", "ip", "axis_sg_mux8_v3", "model")]
import numpy as np
import fake_pynq

fake_pynq.install()
import mux8_model as M
from qickv2 import QickConfig, QickProgramV2, QickV2Program
from qickv2.qick import QickSoc

PROJ = os.path.join(ROOT, "firmware", "projects", "qick2_216_1b")
FOUND = [p for g in ("release/qick2_216_1b.hwh", "top/top.gen/sources_1/bd/d_1/hw_handoff/d_1.hwh") for p in glob.glob(os.path.join(PROJ, *g.split("/")))]
HWH = sys.argv[1] if len(sys.argv) > 1 else (FOUND or [None])[0]
MUX = 4
FS = 7864.32
FREQS = [5512.3, 5790.1, 6103.7, 6250.0, 6444.4, 6710.9, 7003.3, 7488.8]
GAINS = [0.05, 0.1, 0.125, 0.15, 0.125, 0.2, 0.05, 0.2]
PHASES = [0, 45, 90, 180, 270, 300, -30, 359]


def raises(what, f, *a, **kw):
    try:
        f(*a, **kw)
    except (RuntimeError, ValueError) as e:
        assert what in str(e), "wrong message: %s" % e
        return
    raise AssertionError("no error, expected: %s" % what)


def registers(gen):
    """What the hardware uses, from the register writes: tones and window."""
    r = gen.mmio.array
    tones = [(int(r[t]), int(r[8 + t]), (int(r[16 + t]) & 0xFFFF ^ 0x8000) - 0x8000) for t in range(8)]
    start = max([i for i, (a, _) in enumerate(gen.mmio.log) if a == 26] or [0])
    win = [v for a, v in gen.mmio.log[start:] if a == 27]
    table = [w for v in win for w in (int(v) & 0xFFFF, int(v) >> 16 & 0xFFFF)]
    assert len(table) == 16 * int(r[25])
    return tones, table


def command(prog, name):
    """(mask, nsamp) as sg_translator passes them on (OUT_TYPE 2)."""
    (w,) = prog.pulses[name].waveforms
    raw = prog.waves[prog.wave2idx[w if isinstance(w, str) else w.name]].compile().tobytes()
    return raw[20], int.from_bytes(raw[16:20], "little")


def load(prog, soc):
    """The generator part of config_all(). (config_all() itself needs the 64-bit C long of the board's Linux.)"""
    prog.load_envelopes(soc)
    prog.config_gens(soc)


def main():
    soc = QickSoc(HWH)
    gens = [g["type"] for g in soc["gens"]]
    assert gens == ["axis_signal_gen_v6"] * 4 + ["axis_sg_mux8_v3"] + ["axis_signal_gen_v6"] * 3 + ["axis_flux_predist_v1"] * 8, gens
    g, mux = soc["gens"][MUX], soc.gens[MUX]
    assert (g["dac"], g["n_tones"], round(g["fs"], 6), round(g["f_fabric"], 6)) == ("10", 8, FS, 491.52)
    assert abs(soc["tprocs"][0]["f_time"] - 245.76) < 1e-9
    assert registers(mux) == ([(0, 0, 0)] * 8, []), "the output must be silent and the edges off after start-up"
    print("ok  16 generators: 7 XY, slim mux, 8 flux; %d readouts" % len(soc["readouts"]))
    d = dict(mux.description)
    keep = fake_pynq.PRESET.pop(d["type"])
    raises("do not belong together", type(mux), d)
    fake_pynq.PRESET[d["type"]] = keep

    edge = soc.set_mux_edges(MUX, 0.0325)
    assert edge == 16 / g["f_fabric"] and registers(mux)[1] == list(M.raised_cosine(16))
    assert soc.get_mux_status(MUX) == {"edge": edge, "saturated": False}
    ro_chs = [i for i, r in enumerate(soc["readouts"]) if r["ro_type"].startswith("axis_pfb_readout")]
    assert len(ro_chs) == 8
    for label, cfg in (("on the board", soc), ("remote", QickConfig(soc.get_cfg()))):
        for n in range(1, 9):
            prog = QickProgramV2(cfg)
            prog.declare_gen(ch=MUX, nqz=2, mux_freqs=FREQS[:n], mux_gains=GAINS[:n], mux_phases=PHASES[:n], ro_ch=ro_chs[0])
            for ch, f in zip(ro_chs, FREQS[:n]):
                prog.declare_readout(ch=ch, length=1.0, freq=f, phase=0, gen_ch=MUX)
            masks = {"all": list(range(n)), "last": [n - 1], "odd": list(range(0, n, 2))}
            for k, m in masks.items():
                prog.add_pulse(ch=MUX, name=k, style="const", length=0.5, mask=m)
                prog.pulse(ch=MUX, name=k, t="auto")
            prog.end()
            prog.compile()
            load(prog, soc)
            tones, table = registers(mux)
            assert mux.mmio.log[-1] == (24, 0) and (24, 1) in mux.mmio.log[-3:]
            for t in range(n):
                f = prog.gen_chs[MUX]["mux_tones"][t]["freq_rounded"]
                assert abs(f - FREQS[t]) < 0.05
                assert abs((tones[t][0] / 2 ** 32 * FS - f + FS / 2) % FS - FS / 2) < 2e-5, "tone %d has the wrong frequency" % t
                assert abs((tones[t][1] / 2 ** 32 * 360 - PHASES[t] + 180) % 360 - 180) < 1e-5
                assert tones[t][2] == round(GAINS[t] * 32766)
            assert tones[n:] == [(tones[t][0], tones[t][1], 0) for t in range(n, 8)], "unused tones must be off"
            for k, m in masks.items():
                mask, nsamp = command(prog, k)
                assert (mask, nsamp) == (sum(1 << i for i in m), 246)
                y, sat = M.output(M.tone_sum(np.arange(1000, 1000 + nsamp), tones, mask), M.window(nsamp, 16, table))
                t = (16 * 1000 + np.arange(16 * nsamp)) / FS
                w = np.ones(16 * nsamp)
                w[:256] = np.sin(np.pi / 2 * (np.arange(256) + 0.5) / 256) ** 2
                w[-256:] = w[255::-1]
                ideal = w * sum(tones[i][2] * np.cos(2 * np.pi * (tones[i][0] / 2 ** 32 * FS * t + PHASES[i] / 360)) for i in m)
                assert np.abs(y.ravel() - ideal).max() < 1.5 and not sat.any(), "wrong output"
        print("ok  1 to 8 tones from 5.5 to 7.5 GHz, %s: output within 1.5 of 32767 of the ideal sum" % label)

    prog = QickProgramV2(soc)
    prog.declare_gen(ch=MUX, nqz=2, mux_freqs=FREQS, mux_gains=[1 / 8] * 8)
    prog.add_pulse(ch=MUX, name="a", style="const", length=0.5, mask=range(8))
    prog = QickProgramV2(soc)
    prog.declare_gen(ch=MUX, nqz=2, mux_freqs=FREQS[:2])            # the default gain is 1
    prog.add_pulse(ch=MUX, name="a", style="const", length=0.5, mask=[1])
    raises("add up to 2.000", prog.add_pulse, ch=MUX, name="b", style="const", length=0.5, mask=[0, 1])
    print("ok  tones that would clip together are refused, one tone may use the full scale")

    shape = np.linspace(0, 1, 64 * 16)
    assert soc.set_mux_edges(MUX, 64 / 491.52, shape) == 64 / g["f_fabric"]
    assert registers(mux)[1] == [min(int(round(65536 * v)), 65535) for v in shape]
    assert soc.set_mux_edges(MUX, 0) == 0 and registers(mux)[1] == []
    raises("can be 0 to 0.1302 us", soc.set_mux_edges, MUX, 0.14)
    raises("needs 256 values", soc.set_mux_edges, MUX, 0.0325, [0, 1])
    raises("must be 'cosine'", soc.set_mux_edges, MUX, 0.0325, "triangle")
    raises("no edge window", soc.set_mux_edges, 0, 0.0325)
    mux.set_tones([6000.0, 6100.0], [0.5, 0.25], [0, 90])
    assert [t[2] for t in registers(mux)[0]] == [16383, 8192] + [0] * 6
    print("ok  edge lengths and shapes")

    class All(QickV2Program):
        def _initialize(self, cfg):
            self.declare_gen(ch=0, nqz=1)
            self.declare_gen(ch=MUX, nqz=2, mux_freqs=FREQS, mux_gains=GAINS, ro_ch=ro_chs[0])
            self.declare_gen(ch=8, nqz=1)
            for ch, f in zip(ro_chs, FREQS):
                self.declare_readout(ch=ch, length=1.0, freq=f, phase=0, gen_ch=MUX)
            self.add_gauss(ch=0, name="g", sigma=0.01, length=0.04)
            self.add_pulse(ch=0, name="pi", style="arb", envelope="g", freq=5000, phase=0, gain=0.5)
            self.add_pulse(ch=8, name="z", style="const", gain=0.2, length=0.5)
            self.add_pulse(ch=MUX, name="ro", style="const", length=1.0, mask=range(8))

        def _body(self, cfg):
            self.pulse(ch=0, name="pi", t=0)
            self.pulse(ch=8, name="z", t=0.05)
            self.pulse(ch=MUX, name="ro", t=0.6)
            self.trigger(ros=ro_chs, pins=[0], t=0.7)

    prog = All(soc, reps=1, final_delay=1.0)
    prog.compile()
    load(prog, soc)
    prog.config_readouts(soc)
    assert "qick" not in sys.modules
    print("ok  XY, flux, 8-tone readout and 8 readout channels in one program\nALL PASSED")


if __name__ == "__main__":
    if HWH is None:
        sys.exit("SKIPPED: no .hwh of qick2_216_1b found (proj.tcl and synth.tcl create it)")
    main()
