"""Eight readout tones in two Nyquist zones of one ADC, through the filter bank RTL with the registers that qickv2 wrote.

  tones.py prep <design.hwh> <dir>    chooses tones for each of the 5 ADC rates, writes registers and ADC samples
  tones.py check <dir>                every output must be its own tone at DC: constant, right amplitude, no other tone

The converter is modelled as ideal sampling at the real rate, 16-bit rounding, the fs/4 mixer and a 2x decimation filter.
Its analog bandwidth, noise and the roll-off of the real decimation filter near a zone edge are not in the model.
"""
import glob
import json
import os
import sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..", "..", "..")
RATES = [2457.6, 2396.16, 2334.72, 2211.84, 2150.4]
MUX, NCLK, EDGE = 4, 1700, 0.10          # EDGE: unusable share of a zone on each side


def fold(f, fs):
    h, r = fs / 2, f % fs
    return np.where(r > h, fs - r, r)


def choose(fs):
    """Eight tones around the zone edge nearest to 6.3 GHz, about 150 MHz apart except across the edge."""
    h = fs / 2
    e = round(6300 / h) * h
    below = min(4, 1 + int((e - EDGE * h - 5540) / 150))
    rng = np.random.RandomState(int(fs))
    for _ in range(200000):
        a = e - EDGE * h - rng.uniform(5, 60) - 150 * np.arange(below) + rng.uniform(-20, 20, below)
        b = e + EDGE * h + rng.uniform(5, 140) + 150 * np.arange(8 - below) + rng.uniform(-20, 20, 8 - below)
        f = np.sort(np.concatenate([a, b]))
        q = fold(f, fs)
        apart = np.abs(q[:, None] - q[None, :])[np.triu_indices(8, 1)].min()
        if f[0] > 5500 and f[-1] < 7500 and apart > 40 and (abs(q / h - 0.5) < 0.5 - EDGE).all():
            return f[rng.permutation(8)], e
    raise RuntimeError("no tones found for %.2f MHz" % fs)


def prep(hwh, out):
    sys.path[:0] = [os.path.join(ROOT, "python"), os.path.join(ROOT, "python", "tests")]
    import fake_pynq
    fake_pynq.install()
    from qickv2 import QickProgramV2
    from qickv2.qick import QickSoc
    for fs in RATES:
        soc = QickSoc(hwh, adc_sample_rates={2: fs})
        ros = [i for i, r in enumerate(soc["readouts"]) if "pfb_port" in r]
        assert len(ros) == 8 and len({soc["readouts"][i]["adc"] for i in ros}) == 1, "expected 8 channels on one ADC"
        f, edge = choose(fs)
        p = QickProgramV2(soc)
        p.declare_gen(ch=MUX, nqz=2, mux_freqs=list(f), mux_gains=[0.1] * 8, ro_ch=ros[0])
        for ch, x in zip(ros, f):
            p.declare_readout(ch=ch, length=1.0, freq=x, phase=0, gen_ch=MUX)
        p.add_pulse(ch=MUX, name="r", style="const", length=1.0, mask=range(8))
        p.pulse(ch=MUX, name="r", t=0)
        p.end()
        p.compile()
        p.config_readouts(soc)
        pfb = soc.avg_bufs[ros[0]].readout
        assert abs(pfb["fs"] - fs) < 1e-6
        d = os.path.join(out, "fs_%.2f" % fs)
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "cfg.txt"), "w") as h:
            for k in range(8):
                h.write("%04x %08x\n" % (int(getattr(pfb, "id%d_reg" % k)), int(getattr(pfb, "freq%d_reg" % k))))
        tones = [t["freq_rounded"] for t in p.gen_chs[MUX]["mux_tones"]]
        n = np.arange(NCLK * 8)
        amp = 1500 + 300 * np.arange(8)
        x = np.round(sum(a * np.cos(2 * np.pi * (t / fs * n + k / 8)) for k, (a, t) in enumerate(zip(amp, tones))))
        Z = np.fft.fft(x * np.array([1, -1j, -1, 1j])[n % 4])
        q = len(n) // 4
        z = np.fft.ifft(np.concatenate([Z[:q], Z[-q:]]))
        w = ((np.round(z.imag).astype(np.int64) & 0xFFFF) << 16 | np.round(z.real).astype(np.int64) & 0xFFFF).reshape(-1, 4)
        with open(os.path.join(d, "in.txt"), "w") as h:
            for r in w:
                h.write("%08x%08x%08x%08x\n" % tuple(r[::-1]))
        json.dump(dict(fs=fs, tones=tones, amp=[int(a) for a in amp], ports=[soc["readouts"][c]["pfb_port"] for c in ros]),
                  open(os.path.join(d, "info.json"), "w"))
        s = np.sort(tones)
        q = np.sort(fold(np.array(tones), fs))
        print("%.2f MSPS, zone edge %.1f MHz, tones %s, span %.0f MHz, closest after folding %.0f MHz" % (
            fs, edge, " ".join("%.0f" % v for v in s), s[-1] - s[0], np.diff(q).min()))


def check(out):
    bad, seen = 0, 0
    for d in sorted(glob.glob(os.path.join(out, "fs_*"))):
        i = json.load(open(os.path.join(d, "info.json")))
        rows = [l.strip() for l in open(os.path.join(d, "out.txt"))]
        rows = [l for l in rows if len(l) == 64 and "x" not in l.lower()]
        m = np.array([[int(l[8 * j:8 * j + 8], 16) for j in range(8)] for l in rows], np.int64)[:, ::-1]
        sign = lambda v: v - ((v & 0x8000) << 1)
        s = (sign(m & 0xFFFF) + 1j * sign(m >> 16))[-130:-14]        # settled, and before the input ends
        assert len(s) == 116, "too few output samples"
        mean = s.mean(0)
        ripple = 20 * np.log10(np.abs(s - mean).max(0) / np.maximum(np.abs(mean), 1e-9))
        gain = np.array([abs(mean[p]) / a for p, a in zip(i["ports"], i["amp"])])
        drift = np.array([np.angle(np.vdot(s[:58, k], s[58:, k])) for k in range(8)])
        ok = ripple.max() < -30 and gain.min() > 0 and gain.max() / gain.min() < 1.15 and np.abs(drift).max() < 5e-3
        bad, seen = bad + (not ok), seen + 1
        zones = sorted({int(t // (i["fs"] / 2)) + 1 for t in i["tones"]})
        print("%-4s %.2f MSPS, zones %s: ripple at most %.1f dB, output/input amplitude %.3f to %.3f, phase drift at most %.1e rad" % (
            "ok" if ok else "FAIL", i["fs"], zones, ripple.max(), gain.min(), gain.max(), np.abs(drift).max()))
    print("RESULT %s" % ("PASS" if not bad and seen == len(RATES) else "FAIL"))
    return bad or seen != len(RATES)


if __name__ == "__main__":
    sys.exit(prep(sys.argv[2], sys.argv[3]) if sys.argv[1] == "prep" else int(bool(check(sys.argv[2]))))
