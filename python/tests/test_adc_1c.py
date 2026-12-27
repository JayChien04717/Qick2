"""Checks qickv2 against the Phase 1c firmware (two ADC rates) without a board.   usage: python tests/test_adc_1c.py [design.hwh]

QickSoc starts from the real .hwh file with a stand-in for PYNQ (fake_pynq.py), once for each of the two sampling rate
settings of the plan, section 3.2.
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
from qickv2 import QickConfig, QickProgramV2
from qickv2.qick import QickSoc

PROJ = os.path.join(ROOT, "firmware", "projects", "qick2_216_1c")
FOUND = [p for g in ("release/qick2_216_1c.hwh", "top/top.gen/sources_1/bd/d_1/hw_handoff/d_1.hwh") for p in glob.glob(os.path.join(PROJ, *g.split("/")))]
HWH = sys.argv[1] if len(sys.argv) > 1 else (FOUND or [None])[0]
MUX, A, B = 4, "12", "22"
# setting: rate of ADC A and B in MHz, band of each in MHz, 8 tones and the ADC that has to receive each of them
SETTINGS = {
    "L": (2150.4, 2457.6, {A: (5480, 6340), B: (6270, 7250)}, [5512.3, 5790.1, 6103.7, 6250.0, 6444.4, 6710.9, 7003.3, 7200.5], [A] * 4 + [B] * 4),
    "H": (2334.72, 2211.84, {A: (5950, 6890), B: (6750, 7630)}, [6012.3, 6190.1, 6303.7, 6450.0, 6644.4, 6910.9, 7203.3, 7588.8], [A] * 5 + [B] * 3)}


def raises(what, f, *a, **kw):
    try:
        f(*a, **kw)
    except (RuntimeError, ValueError) as e:
        assert what in str(e), "wrong message: %s" % e
        return
    raise AssertionError("no error, expected: %s" % what)


def main():
    for name, (fa, fb, band, freqs, adcs) in SETTINGS.items():
        soc = QickSoc(HWH, adc_sample_rates={1: fa, 2: fb})
        ros = [i for i, r in enumerate(soc["readouts"]) if r["ro_type"] == "axis_pfb_readout_v4"]
        assert len(ros) == 8 and all(soc["readouts"][i]["adc"] == B for i in ros), "ADC B must be the default"
        sel = soc.avg_bufs[ros[0]].selector
        assert int(sel.sel_reg) == 0
        for ch, adc in zip(ros, adcs):
            soc.set_readout_adc(ch, adc)
        want = sum(1 << soc["readouts"][ch]["pfb_port"] for ch, adc in zip(ros, adcs) if adc == A)
        assert int(sel.sel_reg) == want
        cfg = QickConfig(soc.get_cfg())
        for ch, adc in zip(ros, adcs):
            r = cfg["readouts"][ch]
            fs = fa if adc == A else fb
            assert r["adc"] == adc and abs(r["fs"] - fs) < 1e-6 and abs(r["f_output"] - fs / 64) < 1e-6, r
            assert r["avgbuf_fullpath"] == soc.avg_bufs[ch]["fullpath"]
        one = [ros[adcs.index(A)], ros[adcs.index(B)]]

        prog = QickProgramV2(cfg)
        prog.declare_gen(ch=MUX, nqz=2, mux_freqs=freqs, mux_gains=[0.1] * 8, ro_ch=one)
        for ch, f in zip(ros, freqs):
            prog.declare_readout(ch=ch, length=1.0, freq=f, phase=0, gen_ch=MUX)
        prog.add_pulse(ch=MUX, name="ro", style="const", length=1.0, mask=range(8))
        prog.pulse(ch=MUX, name="ro", t=0)
        prog.trigger(ros=ros, t=0.3)
        prog.end()
        prog.compile()
        prog.config_gens(soc)
        prog.config_readouts(soc)
        tones = prog.gen_chs[MUX]["mux_tones"]
        for i, (ch, adc, f) in enumerate(zip(ros, adcs, freqs)):
            r, regs, fs = cfg["readouts"][ch], prog.ro_chs[ch]["ro_config"], fa if adc == A else fb
            lo, hi = band[adc]
            assert lo <= f <= hi, "tone %.1f MHz is outside the band of its ADC" % f
            assert abs(tones[i]["freq_rounded"] - f) < 0.001
            # exact in integers: the tone, folded into the first Nyquist zone of its ADC, is what the filter bank mixes with
            gen_hz = tones[i]["freq_int"] / 2 ** 32 * 7864.32
            gen_hz += round((tones[i]["freq_rounded"] - gen_hz) / 7864.32) * 7864.32
            folded = gen_hz % fs
            folded = fs - folded if int(gen_hz // (fs / 2)) % 2 else folded
            mix = (regs["pfb_ch"] - r["pfb_ch_offset"]) % r["pfb_nch"] * r["f_dds"] / 2 + ((regs["f_int"] + 2 ** 31) % 2 ** 32 - 2 ** 31) / 2 ** 32 * r["f_dds"]
            err = min(abs((s * mix - folded + fs / 2) % fs - fs / 2) for s in (1, -1))
            assert err < 1e-9, "readout %d is %.3g MHz off" % (ch, err)
            assert prog.us2cycles(1.0, ro_ch=ch) == round(fs / 64)
        # without the list, the tones that go to the other ADC are not exact
        prog = QickProgramV2(cfg)
        prog.declare_gen(ch=MUX, nqz=2, mux_freqs=freqs, mux_gains=[0.1] * 8, ro_ch=one[1])
        step = cfg.calc_fstep([cfg["gens"][MUX]] + [cfg["readouts"][ch] for ch in one])
        off = max(abs(t["freq_rounded"] / step - round(t["freq_rounded"] / step)) for t in prog.gen_chs[MUX]["mux_tones"])
        assert off > 1e-3
        print("ok  setting %s: ADC A %.2f, ADC B %.2f MHz; 8 tones from %.2f to %.2f GHz, each on its ADC and exactly on frequency (grid %.1f Hz)"
              % (name, fa, fb, min(freqs) / 1000, max(freqs) / 1000, step * 1e6))

    sel.mmio.array[1] = 3
    assert soc.get_readout_adc_status(ros[0]) == {"lost": True, "receiving": True}
    soc.set_readout_adc(ros[0], A)
    assert soc.get_readout_adc_status(ros[0]) == {"lost": False, "receiving": False}
    raises("can use ADC 22 or 12, not 20", soc.set_readout_adc, ros[0], "20")
    dyn = [i for i in range(len(soc["readouts"])) if i not in ros][0]
    raises("always connected", soc.set_readout_adc, dyn, A)
    raises("always connected", soc.get_readout_adc_status, dyn)
    print("ok  wrong ADC and wrong channel are refused")
    assert "qick" not in sys.modules
    print("ALL PASSED")


if __name__ == "__main__":
    if HWH is None:
        sys.exit("SKIPPED: no .hwh of qick2_216_1c found (proj.tcl and synth.tcl create it)")
    main()
