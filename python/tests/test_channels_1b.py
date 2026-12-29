"""Checks every channel of the Phase 1b firmware (plan v3.4) without a board.   usage: python tests/test_channels_1b.py [design.hwh]

QickSoc starts from the real .hwh file with a stand-in for PYNQ (fake_pynq.py): which converter, clock, memory, tProc port,
trigger and DMA switch port belongs to each channel, whether the memories can be filled to the end, and whether both
dynamic readouts work next to the 8-tone readout.
"""
import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
sys.path[:0] = [os.path.join(HERE, ".."), HERE]
import numpy as np
import fake_pynq

fake_pynq.install()
from qickv2 import QickProgramV2
from qickv2.qick import QickSoc

PROJ = os.path.join(ROOT, "firmware", "projects", "qick2_216_1b")
FOUND = [p for g in ("release/qick2_216_1b.hwh", "top/top.gen/sources_1/bd/d_1/hw_handoff/d_1.hwh") for p in glob.glob(os.path.join(PROJ, *g.split("/")))]
HWH = sys.argv[1] if len(sys.argv) > 1 else (FOUND or [None])[0]
MUX, DYN, PFB = 4, [0, 9], list(range(1, 9))


def raises(what, f, *a, **kw):
    try:
        f(*a, **kw)
    except (RuntimeError, ValueError) as e:
        assert what in str(e), "wrong message: %s" % e
        return
    raise AssertionError("no error, expected: %s" % what)


def generators(soc):
    fast = abs(soc["gens"][0]["fs"] - 9584.64) < 1e-6
    # DAC, IP, sampling rate, fabric clock, envelope samples
    tile0 = (9584.64, 599.04, 32768) if fast else (7864.32, 491.52, 16384)
    want = [("0%d" % b, "axis_signal_gen_v6") + tile0 for b in range(4)] + [("10", "axis_sg_mux8_v3", 7864.32, 491.52, None)]
    want += [("1%d" % b, "axis_signal_gen_v6", 7864.32, 491.52, 16384) for b in (1, 2, 3)]
    want += [("%d%d" % (t, b), "axis_flux_predist_v1", 3932.16, 245.76, 16384) for t in (2, 3) for b in range(4)]
    for ch, (w, g) in enumerate(zip(want, soc["gens"])):
        got = (g["dac"], g["type"], round(g["fs"], 6), round(g["f_fabric"], 6), g.get("maxlen"))
        assert got == w, "generator %d: %s, expected %s" % (ch, got, w)
    assert len(soc["gens"]) == 16
    us = lambda ch: soc["gens"][ch]["maxlen"] / soc["gens"][ch]["samps_per_clk"] / soc["gens"][ch]["f_fabric"]
    assert min(us(ch) for ch in (0, 1, 2, 3, 5, 6, 7)) >= 2 and min(us(ch) for ch in range(8, 16)) >= 5
    print("ok  generators: XY 0-3 at %.2f MSPS with %.2f us, XY 5-7 with %.2f us, flux 8-15 with %.2f us of envelope" % (soc["gens"][0]["fs"], us(0), us(5), us(8)))

    # One envelope that fills the whole memory of every channel; one sample group more is refused.
    for ch in [c for c in range(16) if c != MUX]:
        g, gen = soc["gens"][ch], soc.gens[ch]
        ramp = np.round(np.linspace(-1, 1, g["maxlen"]) * soc.get_maxv(ch))
        p = QickProgramV2(soc)
        p.declare_gen(ch=ch, nqz=1)
        p.add_envelope(ch, "full", idata=ramp)
        p.add_pulse(ch=ch, name="full", style="arb", envelope="full", gain=1.0, **({} if ch > 7 else dict(freq=3000, phase=0)))
        p.pulse(ch=ch, name="full", t=0)
        p.end()
        p.compile()
        gen.dma.sent.clear()
        p.load_envelopes(soc)
        (sent,) = gen.dma.sent
        assert np.array_equal(np.frombuffer(sent, np.int32).astype(np.uint32) & 0xFFFF, ramp.astype(np.int64) & 0xFFFF)
        clocks = [int(np.frombuffer(p.waves[i].compile().tobytes()[16:20], np.uint32)[0]) for i in range(len(p.waves))]
        assert g["maxlen"] // g["samps_per_clk"] in clocks, clocks
        raises("samples or less", gen.load, np.zeros((g["maxlen"] + g["samps_per_clk"], 2), np.int16), 0)
    print("ok  15 envelope memories filled to the last sample; longer envelopes are refused")


def readouts(soc):
    r = soc["readouts"]
    assert len(r) == 10
    for ch in range(10):
        dyn = ch in DYN
        want = ("axis_dyn_readout_v1" if dyn else "axis_pfb_readout_v4", {0: "20", 9: "21"}.get(ch, "22"), 8192, 4096 if dyn else 1024)
        got = (r[ch]["ro_type"], r[ch]["adc"], r[ch]["avg_maxlen"], r[ch]["buf_maxlen"])
        assert got == want, "readout %d: %s, expected %s" % (ch, got, want)
        assert r[ch]["wgt_maxlen"] == r[ch]["buf_maxlen"]
        assert abs(r[ch]["fs"] - 2457.6) < 1e-6 and abs(r[ch]["f_output"] - (307.2 if dyn else 38.4)) < 1e-6
    assert [r[ch]["pfb_port"] for ch in PFB] == list(range(8))
    assert [r[ch]["tmux_ch"] for ch in DYN] == [1, 2] and len({r[ch]["tproc_ctrl"] for ch in DYN}) == 1
    for what, get in (("tProc inputs", lambda ch: r[ch]["tproc_ch"]), ("triggers", lambda ch: (r[ch]["trigger_type"], r[ch]["trigger_port"], r[ch]["trigger_bit"])),
                      ("switch ports", lambda ch: soc.avg_bufs[ch].switch_ch), ("weight ports", lambda ch: soc.avg_bufs[ch].switch_wgt_ch)):
        v = [get(ch) for ch in range(10)]
        assert len(set(v)) == 10 and -1 not in v, "%s are not all different: %s" % (what, v)
    assert (r[9]["tproc_ch"], r[9]["trigger_port"], soc.avg_bufs[9].switch_ch, soc.avg_bufs[9].switch_wgt_ch) == (10, 20, 9, 9)
    dur = lambda ch: r[ch]["buf_maxlen"] / r[ch]["f_output"]
    print("ok  readouts: 1-8 on ADC 22 with %.1f us, dynamic 0 on ADC 20 and 9 on ADC 21 with %.1f us; every one feeds back to the tProc" % (dur(1), dur(0)))

    # Weights: fill the memory of each buffer
    for ch in range(10):
        n = r[ch]["wgt_maxlen"]
        w = np.stack([np.arange(n) - n // 2, 7 * np.arange(n) % 30000], 1).astype(np.int16)
        buf = soc.avg_bufs[ch]
        buf.dma_wgt.sent.clear()
        soc.load_weights(ch, w.tolist())
        (sent,) = buf.dma_wgt.sent
        assert np.array_equal(np.frombuffer(sent, np.int16).reshape(-1, 2), w)
        raises("exceeds the buffer size", soc.load_weights, ch, np.zeros((n + 1, 2), np.int16).tolist())
    print("ok  10 weight memories filled to the last point; longer weights are refused")


def program(soc):
    """Both dynamic readouts with their own frequency, next to the 8-tone readout, each with a jump on its result."""
    p = QickProgramV2(soc)
    f = [6290.0 + 130 * i for i in range(8)]
    p.declare_gen(ch=MUX, nqz=2, mux_freqs=f, mux_gains=[1 / 8] * 8, ro_ch=PFB[0])
    p.add_pulse(ch=MUX, name="ro", style="const", length=1.0, mask=range(8))
    for ch, x in zip(PFB, f):
        p.declare_readout(ch=ch, length=1.0, freq=x, phase=0, gen_ch=MUX)
    tone = {0: (1, 900.0), 9: (2, 750.0)}
    for ch, (gen, x) in tone.items():
        p.declare_gen(ch=gen, nqz=1)
        p.declare_readout(ch=ch, length=13.0)
        p.add_readoutconfig(ch=ch, name="ro%d" % ch, freq=x, phase=0, gen_ch=gen)
        p.add_pulse(ch=gen, name="probe%d" % ch, style="const", length=13.0, freq=x, phase=0, gain=0.5, ro_ch=ch)
        p.send_readoutconfig(ch=ch, name="ro%d" % ch, t=0)
        p.pulse(ch=gen, name="probe%d" % ch, t=0.1)
    p.pulse(ch=MUX, name="ro", t=0.1)
    p.trigger(ros=list(range(10)), t=0.3)
    p.wait(14.0)
    for ch in DYN:
        p.read_and_jump(ro_ch=ch, component="I", threshold=5, test="<", label="end%d" % ch)
        p.label("end%d" % ch)
    p.end()
    p.compile()
    p.load_envelopes(soc)
    p.config_gens(soc)
    p.config_readouts(soc)
    r = soc["readouts"]
    assert [int(i["DST"]) for i in p.prog_list if i.get("CMD") == "DPORT_RD"] == [r[ch]["tproc_ch"] for ch in DYN]
    # the word that each configuration sends: the multiplexer port is in bits 8-15 of the last field
    for ch, (gen, x) in tone.items():
        (name,) = p.pulses["ro%d" % ch].waveforms
        raw = p.waves[p.wave2idx[name if isinstance(name, str) else name.name]].compile().tobytes()
        conf = int.from_bytes(raw[20:22], "little")
        assert conf >> 8 == r[ch]["tmux_ch"], "readout %d would configure multiplexer port %d" % (ch, conf >> 8)
        down = int.from_bytes(raw[0:4], "little") / 2 ** 32 * r[ch]["fs"]
        assert min(abs(s * down - x + k * r[ch]["fs"]) for s in (1, -1) for k in (-1, 0, 1)) < 1e-3, (ch, down)
    assert p.ro_chs[9]["length"] == p.ro_chs[0]["length"] == round(13.0 * 307.2)
    print("ok  one program with 8 tones and 2 dynamic readouts of 13 us at 900 and 750 MHz, with a jump on each result")


if __name__ == "__main__":
    if not HWH:
        sys.exit("SKIPPED: no .hwh of qick2_216_1b found (proj.tcl and synth.tcl create it)")
    s = QickSoc(HWH)
    generators(s)
    readouts(s)
    program(s)
    assert "qick" not in sys.modules
    print("ALL PASSED")
