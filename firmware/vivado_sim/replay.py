"""From Python to the RTL: qickv2 compiles a program for the released hardware description, its register writes and command words are played
through the stock sg_translator into the IP, and the RTL output is compared with the bit-exact model.

  replay.py gen|check mux|flux <dir> [design.hwh]
"""
import os
import sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
mode, kind, out = sys.argv[1:4]
hwh = sys.argv[4] if len(sys.argv) > 4 else os.path.join(HERE, "..", "projects", "qick2_216_1b", "release", "qick2_216_1b.hwh")
sys.argv = [sys.argv[0], hwh]
sys.path.insert(0, os.path.join(HERE, "..", "..", "python", "tests"))


def words(p, name):
    """168-bit command words of a pulse as they are in the wave memory (without the DMA padding)."""
    for w in p.pulses[name].waveforms:
        raw = p.waves[p.wave2idx[w if isinstance(w, str) else w.name]].compile().tobytes()
        yield int.from_bytes(raw[:11] + raw[12:22], "little")


def write(lines):
    open(os.path.join(out, "stim.txt"), "w").write("\n".join(lines) + "\n")


def rows():
    r = [l.split() for l in open(os.path.join(out, "dump.txt"))]
    assert not any("x" in v or "z" in v for l in r for v in l[2:]), "unknown bits in the dump"
    return r


def mux():
    import test_mux_1b as T
    M, soc = T.M, T.QickSoc(hwh)
    gen = soc.gens[T.MUX]
    cases = [(8, None, 0), (8, "cosine", 0.0325), (3, "cosine", 0.0325), (1, list(np.linspace(0, 1, 1024)), 64 / 491.52), (5, None, 0)]
    L, exp = ["R 1d 4d583810"], []
    for i, (n, shape, edge) in enumerate(cases):
        gen.mmio.log.clear()
        if shape is not None or edge == 0: soc.set_mux_edges(T.MUX, edge, shape or "cosine")
        table = [w for a, v in gen.mmio.log if a == 27 for w in (int(v) & 0xFFFF, int(v) >> 16)]
        p = T.QickProgramV2(soc)
        p.declare_gen(ch=T.MUX, nqz=2, mux_freqs=T.FREQS[:n], mux_gains=T.GAINS[:n], mux_phases=T.PHASES[:n], ro_ch=1)
        for k, m in enumerate([list(range(n)), [n - 1], list(range(0, n, 2))]):
            p.add_pulse(ch=T.MUX, name=str(k), style="const", length=[0.5, 0.31, 0.27][k], mask=m)
            p.pulse(ch=T.MUX, name=str(k), t="auto")
        p.end(); p.compile(); T.load(p, soc)
        L += ["W %x %x" % (a, int(v) & 0xFFFFFFFF) for a, v in gen.mmio.log] + ["D 200 0", "R 1c 2", "P %x 0" % (i + 1)]
        r = gen.mmio.array
        tones = [(int(r[t]), int(r[8 + t]), (int(r[16 + t]) & 0xFFFF ^ 0x8000) - 0x8000) for t in range(8)]
        cmds = [T.command(p, str(k)) for k in range(3)]
        L += ["C 0 %x" % w for k in range(3) for w in words(p, str(k))]
        L += ["D %x 0" % (sum(c[1] for c in cmds) + 60), "R 1c 2", "P 0 0"]
        exp.append((tones, table, cmds))
    if mode == "gen": return write(L)
    r = rows()
    ph, mc = np.array([int(v[0]) for v in r]), np.array([int(v[1]) for v in r], np.int64)
    en = np.array([v[4] == "1" for v in r])
    Y = np.frombuffer(bytes.fromhex("".join(v[5] for v in r)), ">i2").reshape(-1, 16)[:, ::-1].astype(np.int64)
    bad, total = int(Y[~en].any()), 0
    for i, (tones, table, cmds) in enumerate(exp):
        k = np.flatnonzero((ph == i + 1) & en); n = sum(c[1] for c in cmds)
        assert len(k) == n and k[-1] - k[0] == n - 1, "a gap or a wrong length"
        mask = np.concatenate([np.full(c[1], c[0]) for c in cmds])
        w = np.concatenate([M.window(c[1], len(table) // 16, table) for c in cmds])
        y, sat = M.output(M.tone_sum(mc[k] - 36, tones, mask), w)
        b = int((y != Y[k]).sum()); bad += b; total += y.size
        print("program %d: %d tones, 3 pulses, edge %3d clocks: %d of %d samples differ" % (i + 1, cases[i][0], len(table) // 16, b, y.size))
    return bad, total


def flux():
    import test_flux_1a as T
    M, FL, soc = T.M, T.FLUX, T.QickSoc(hwh)
    g = soc.gens[FL]; size = g["maxlen"]
    g.mmio.log.clear()
    soc.set_flux_predistortion(FL, T.LINE); soc.set_flux_dc(FL, -0.07)
    p = T.QickProgramV2(soc); p.declare_gen(ch=FL, nqz=1)
    rng = np.random.RandomState(3)
    p.add_envelope(FL, "pad", idata=rng.randint(-32766, 32767, 160))        # so that the edge does not start at address 0
    e = 0.5 * (1 + np.tanh((np.arange(64) - 31.5) / 2.0)) * 32766
    p.add_envelope(FL, "edge", idata=np.concatenate([e, e[::-1]]))
    p.add_envelope(FL, "long", idata=rng.randint(-32766, 32767, 8 * 1300))  # 5.3 us, longer than the memory of qick2_216_1a
    p.add_pulse(ch=FL, name="flat", style="flat_top", envelope="edge", gain=0.8, length=20.0)
    p.add_pulse(ch=FL, name="neg", style="flat_top", envelope="edge", gain=-0.6, length=0.0124)     # shortest flat part
    p.add_pulse(ch=FL, name="arb", style="arb", envelope="pad", gain=-0.37)
    p.add_pulse(ch=FL, name="long", style="arb", envelope="long", gain=0.4)
    p.add_pulse(ch=FL, name="hold", style="const", gain=0.45, length=0.05, stdysel="last")
    p.add_pulse(ch=FL, name="off", style="const", gain=0, length=0.05)
    names = ["flat", "neg", "arb", "long", "hold", "off"]
    for i, n in enumerate(names): p.pulse(ch=FL, name=n, t=30.0 * i)
    p.end(); p.compile(); T.load(p, soc)
    if mode == "gen":
        L, dma = [], [np.frombuffer(d, np.int32) for d in g.dma.sent]
        for a, v in g.mmio.log:
            L.append("W %x %x" % (a, v))
            if (a, v) == (2, 1): L += ["D 20 0"] + ["E 0 %x" % (int(x) & 0xFFFFFFFF) for x in dma.pop(0)] + ["D 20 0"]
        assert not dma
        L += ["D 100 0", "R 4 2", "P 1 0"]
        for n, wait in zip(names, (5400, 60, 90, 1400, 400, 900)): L += ["C 0 %x" % w for w in words(p, n)] + ["D %x 0" % wait]
        return write(L + ["R 4 2", "P 0 0"])
    fast, slow = T.coefs_from_registers(g.mmio.array, 1, 3); dc = T.s(g.mmio.array[3], 16)
    d = [v for v in rows() if v[0] == "1"]
    X = np.array([[T.s(int(v[2][6 * (7 - j):6 * (8 - j)], 16), 21) for j in range(8)] for v in d]).ravel()
    Y = np.array([[T.s(int(v[3][4 * (7 - j):4 * (8 - j)], 16), 16) for j in range(8)] for v in d]).ravel()
    env, lat, at, bad = T.envelope(g), 36 * 8, 0, 0
    for n in names:
        want = M.play(T.commands(p, [n]), env, size // 8); assert n == "off" or want.any()
        k = [t for t in range(at, min(at + 8 * 1200, len(X) - len(want) + 1), 8) if np.array_equal(X[t:t + len(want)], want)]
        bad += not k; print("pulse %-5s %6d input samples %s" % (n, len(want), "identical" if k else "DIFFERENT"))
        if k:
            if n == "flat": first, nflat = k[0], len(want)
            at = k[0] + len(want)
    y, sat = M.predistort(X, fast, slow, dc)
    b = int((y[:-lat] != Y[lat:]).sum()); print("output: %d of %d samples differ, saturated %d" % (b, len(y) - lat, sat.sum()))
    o = (Y[lat:].astype(float) - dc)[first:first + 8 * 5200]; w = X[first:first + 8 * 5200] / 16.0
    r = 100 * np.abs(M.line_response(o, [(a, t * 1e-6) for a, t in T.LINE]) - w) / w.max()
    print("20 us pulse behind the line: flat part %.4f%%, tail %.4f%%" % (r[74:nflat - 64].max(), r[nflat + 10:].max()))
    return bad + b + int(r[74:nflat - 64].max() > 0.02), len(y) - lat


res = (mux if kind == "mux" else flux)()
if mode == "check":
    print("RESULT %s  %d samples compared" % ("PASS" if not res[0] else "FAIL", res[1]))
    sys.exit(int(bool(res[0])))
