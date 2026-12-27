"""Checks the software sweep for resonators without a board.   usage: python tests/test_resonator_sweep.py [design.hwh ...]

The measurement is replaced by a calculated line with 8 resonators. It takes the frequencies from the registers that the
program wrote to the mux and to the filter bank of the selected ADC, so wrong settings give a wrong spectrum.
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
from qickv2.qick import QickSoc
from qickv2.resonator_sweep import SweepStep, split, sweep_resonators

HWH = sys.argv[1:]
for n in ("1b", "1c"):
    built = [p for g in ("release/*.hwh", "top/top.gen/sources_1/bd/d_1/hw_handoff/d_1.hwh")
             for p in glob.glob(os.path.join(ROOT, "firmware", "projects", "qick2_216_" + n, *g.split("/")))]
    if not sys.argv[1:]:
        HWH += built[:1]
MUX, FS = 4, 7864.32
F0, KAPPA = np.array([5601.0, 5907.3, 6204.4, 6433.7, 6702.2, 6850.9, 7050.5, 7199.1]), 1.5


def line(f):
    return np.prod([1 - 0.8 / (1 + 2j * (f - f0) / KAPPA) for f0 in F0]) * np.exp(-2j * np.pi * f * 0.05)


class Simulated(SweepStep):
    steps = []

    def acquire(self, soc, progress=False):
        self.config_gens(soc)
        self.config_readouts(soc)
        mux, out = soc.gens[MUX], []
        for i, ch in enumerate(self.cfg["ro_chs"][:len(self.cfg["freqs"])]):
            f = int(getattr(mux, "pinc%d_reg" % i)) / 2 ** 32 * FS         # second Nyquist zone of the DAC
            ro = soc.avg_bufs[ch].readout
            port, fs, fd = soc["readouts"][ch]["pfb_port"], ro["fs"], ro["f_dds"]
            sel, dds = int(getattr(ro, "id%d_reg" % port)), int(getattr(ro, "freq%d_reg" % port))
            pfb_ch = (sel >> 8) + 8 * (sel & 255)
            tuned = (pfb_ch - 32) % 64 * fd / 2 + ((dds + 2 ** 31) % 2 ** 32 - 2 ** 31) / 2 ** 32 * fd      # in the first zone of this ADC
            seen = f % fs if int(f // (fs / 2)) % 2 == 0 else -f % fs
            on = abs((seen - tuned + fs / 2) % fs - fs / 2) < 1e-6
            out.append([[line(f).real, line(f).imag] if on else [0, 0]])
        self.steps.append((soc["readouts"][ch]["adc"], len(self.cfg["freqs"])))
        return np.array(out)


def raises(what, f, *a, **kw):
    try:
        f(*a, **kw)
    except RuntimeError as e:
        assert what in str(e), "wrong message: %s" % e
        return
    raise AssertionError("no error, expected: %s" % what)


def main():
    s = split(np.arange(0, 100, 1.0), 8, 20)
    assert len(s[0]) == 5 and min(np.diff(x).min() for x in s) >= 20 and sorted(np.concatenate(s)) == list(range(100))
    assert [len(x) for x in split(np.array([1.0, 2.0]), 8, 20)] == [1, 1]
    for hwh in HWH:
        dual = "qick2_ro_select" in open(hwh, encoding="utf-8").read()
        soc = QickSoc(hwh, adc_sample_rates={1: 2150.4} if dual else None)
        lo, hi = (5490, 7240) if dual else (6280, 7240)
        bands = {"12": (5480, 6340), "22": (6270, 7250)} if dual else None
        freqs = np.arange(lo, hi, 0.5)
        Simulated.steps = []
        r = sweep_resonators(soc, freqs, bands=bands, program=Simulated)
        assert len(r["freq"]) == len(freqs) and np.abs(r["freq"] - freqs).max() < 0.001
        assert np.abs(r["iq"] - [line(f) for f in r["freq"]]).max() < 1e-6, "a readout is not on the frequency of its tone"
        m = np.abs(r["iq"])
        dips = r["freq"][1:-1][(m[1:-1] < m[:-2]) & (m[1:-1] <= m[2:]) & (m[1:-1] < 0.5)]
        want = F0[F0 > lo]
        assert len(dips) == len(want) and np.abs(dips - want).max() <= 0.25 + 1e-3, dips
        assert all(r["adc"][i] == ("12" if f <= 6340 else "22") for i, f in enumerate(freqs)) if dual else set(r["adc"]) == {"22"}
        chs = [ro for ro in soc["readouts"] if "pfb_port" in ro]
        assert all(ro["adc"] == "22" for ro in chs), "the ADC selection must be put back"
        print("ok  %s: %d resonators found in %.2f-%.2f GHz, %d points in %d steps, up to %d tones at once" % (
            "two ADCs" if dual else "one ADC", len(dips), lo / 1000, hi / 1000, len(freqs), len(Simulated.steps), max(n for _, n in Simulated.steps)))
        raises("too high for 8 tones", sweep_resonators, soc, freqs, bands=bands, gain=0.2, program=Simulated)
        if dual:
            raises("give the band", sweep_resonators, soc, freqs, program=Simulated)
            raises("outside the bands", sweep_resonators, soc, [7400.0], bands=bands, program=Simulated)
            raises("this firmware has", sweep_resonators, soc, freqs, bands={"10": (5000, 8000)}, program=Simulated)
        else:
            raises("too close to a multiple", sweep_resonators, soc, [6150.0], program=Simulated)
    print("ALL PASSED")


if __name__ == "__main__":
    if not HWH:
        sys.exit("SKIPPED: no .hwh of qick2_216_1b or 1c found (proj.tcl and synth.tcl create it)")
    main()
