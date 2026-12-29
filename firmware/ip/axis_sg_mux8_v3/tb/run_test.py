"""Bit-exact check of axis_sg_mux8_v3 against the Python model.

  run_test.py gen   <dir>    writes stim.txt
  run_test.py check <dir>    compares dump.txt with the model
"""
import os, sys
import numpy as np
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "model"))
import mux8_model as M

LAT_PHASE, LAT_CMD = 36, 32         # accumulator to output, command to output


def cases():
    """Each case: tones, window table, bursts (lists of (mask, nsamp) that play without a gap)."""
    rng = np.random.RandomState(11)
    f = [5512.3, 5790.1, 6103.7, 6250.0, 6444.4, 6710.9, 7003.3, 7488.8]
    tones = lambda g: [(M.freq2reg(v), int(rng.randint(0, 2 ** 32, dtype=np.int64)), int(g)) for v in f]
    rnd = lambda: [(int(rng.randint(0, 2 ** 32, dtype=np.int64)), int(rng.randint(0, 2 ** 32, dtype=np.int64)),
                    int(rng.randint(-4090, 4090))) for _ in range(8)]
    noise = lambda r: rng.randint(0, 65536, 16 * r)
    order = rng.permutation(8)
    subsets = [int(sum(1 << b for b in order[:n])) for n in range(1, 9)]
    out = [dict(name="1 to 8 tones, no window", tones=tones(4095), table=noise(0), bursts=[[(m, 40)] for m in subsets]),
           dict(name="all 255 tone combinations", tones=tones(4095), table=None, bursts=[[(m, 3 + m % 5) for m in range(1, 256)]]),
           dict(name="1 tone, full scale", tones=[(M.freq2reg(6000.0), 0, 32766)], table=None, bursts=[[(1, 600)]]),
           dict(name="cosine window, 32 ns edges", tones=tones(4095), table=M.raised_cosine(16),
                bursts=[[(255, 500)], [(129, 32)], [(255, 33), (3, 31), (12, 7)]]),
           dict(name="random window, short pulses", tones=rnd(), table=noise(5),
                bursts=[[(255, n)] for n in range(1, 14)] + [[(255, n) for n in range(13, 1, -1)]]),
           dict(name="longest window", tones=rnd(), table=noise(64), bursts=[[(255, n)] for n in (2, 63, 127, 128, 129, 300)]),
           dict(name="saturation", tones=[(p, o, 32767) for p, o, _ in tones(0)], table=M.raised_cosine(4), sat=True, bursts=[[(255, 200)]]),
           dict(name="most negative gain, edge phases", table=noise(0), bursts=[[(1 << t, 20) for t in range(8)]],
                tones=[(0, 0, -32768), (0, 2 ** 31, -32768), (2 ** 31, 0, 32767), (2 ** 30, 0, 32767), (2 ** 32 - 1, 0, 32767),
                       (1, 2 ** 30, 32767), (0x3FFFFFFF, 0x7FFFFFFF, -32767), (0xC0000001, 0xFFFFFFFF, 32767)]),
           dict(name="retune during a pulse", tones=rnd(), table=noise(3), bursts=[[(255, 1500)]], retune=rnd()),
           dict(name="three quick updates", tones=rnd(), table=None, bursts=[[(255, 2500)]], quick=[111, -2222, 3333])]
    for k in range(6):
        out.append(dict(name="random %d" % k, tones=rnd(), table=noise(int(rng.randint(0, 65))),
                        bursts=[[(int(rng.randint(1, 256)), int(rng.randint(3, 300))) for _ in range(rng.randint(1, 9))] for _ in range(3)]))
    return out


def updates(cs):
    """Tone settings in the order in which they become active."""
    out = []
    for c in cs:
        c["first"] = len(out)
        out.append(c["tones"])
        if "retune" in c: out.append(c["retune"])
        if "quick" in c:                    # the second and third request arrive during the first one
            q = [[(p, o, g) if t == 0 else c["tones"][t] for t, (p, o, _) in enumerate(c["tones"])] for g in c["quick"]]
            out += [q[0], q[2]]
    return [(v + [(0, 0, 0)] * 8)[:8] for v in out]


def gen(d):
    L = ["R 1d 4d583810", "R 1c 2"]
    for i, c in enumerate(cases()):
        w = M.register_writes(c["tones"], c["table"] if c["table"] is not None else [])
        L += ["W %x %x" % v for v in w] + ["D 200 0", "R 1c 2", "R 19 %x" % (len(c["table"]) // 16 if c["table"] is not None else 0)]
        L += ["R %x %x" % (a, v if a < 16 or v < 32768 else v | 0xFFFF0000) for a, v in w[:24][i % 3::5]] + ["P %x 0" % (i + 1)]
        for b in c["bursts"]:
            L += ["C 0 %x" % (m << 32 | n) for m, n in b]
            if "retune" in c: L += ["D 60 0"] + ["W %x %x" % v for v in M.register_writes(c["retune"])]
            if "quick" in c: L += ["D 60 0"] + ["W %x %x" % v for g in c["quick"] for v in ((16, g & 0xFFFF), (24, 1), (24, 0))] + ["R 1c 0"]
            L += ["D %x 0" % (sum(n for _, n in b) + 60)]
        L += ["R 1c %x" % (2 | int(c.get("sat", False))), "P 0 0"]
    open(os.path.join(d, "stim.txt"), "w").write("\n".join(L) + "\n")


def check(d):
    cs = cases(); up = updates(cs)
    rows = [l.split() for l in open(os.path.join(d, "dump.txt"))]
    if any("x" in r[5].lower() or "z" in r[5].lower() for r in rows): sys.exit("FAIL: unknown bits in the dump")
    ph, mc = np.array([int(r[0]) for r in rows]), np.array([int(r[1]) for r in rows], np.int64)
    sw, acc, en = [np.array([r[k] == "1" for r in rows]) for k in (2, 3, 4)]
    Y = np.frombuffer(bytes.fromhex("".join(r[5] for r in rows)), ">i2").reshape(-1, 16)[:, ::-1].astype(np.int64)
    ev = mc[sw] + 1                         # first block with the new settings
    bad = total = 0
    if len(ev) != len(up): print("BAD: %d updates, expected %d" % (len(ev), len(up))); bad += 1
    block = mc - LAT_PHASE
    which = np.searchsorted(ev, block, side="right") - 1
    if Y[~en].any(): print("BAD: output not zero between pulses"); bad += 1
    lats = set()
    for i, c in enumerate(cs):
        k = np.where(ph == i + 1)[0]; e = en[k]
        edge = np.flatnonzero(np.diff(np.concatenate([[0], e.astype(int), [0]])))
        runs = list(zip(k[edge[::2]], edge[1::2] - edge[::2]))
        want = [sum(n for _, n in b) for b in c["bursts"]]
        if [n for _, n in runs] != want: print("BAD pulse lengths", c["name"], [n for _, n in runs][:8], want[:8]); bad += 1; continue
        table = c["table"] if c["table"] is not None else []
        err = cnt = nsat = 0; used = set()
        a = np.flatnonzero(acc[k]) + k[0]; j = 0
        for (r0, n), b in zip(runs, c["bursts"]):
            lats.add(int(r0 - a[j])); j += len(b)
            mask = np.concatenate([np.full(v, m) for m, v in b])
            w = np.concatenate([M.window(v, len(table) // 16, table) for _, v in b])
            r = np.arange(r0, r0 + n); tot = np.zeros((n, 16), np.int64)
            for u in np.unique(which[r]):
                s = which[r] == u; tot[s] = M.tone_sum(block[r][s], up[u], mask[s]); used.add(int(u) - c["first"])
            y, sat = M.output(tot, w)
            err += int((y != Y[r]).sum()); cnt += y.size; nsat += int(sat.sum())
        exp = {0, 1} if "retune" in c else {0, 1, 2} if "quick" in c else {0}
        ok = used == exp and (nsat > 0) == bool(c.get("sat"))
        bad += err + (not ok); total += cnt
        print("%-34s %s  mismatches %d of %d%s" % (c["name"], "ok " if ok and not err else "BAD", err, cnt, "  saturated %d" % nsat if nsat else ""))
    print("command to output: %s clocks" % sorted(lats)); bad += lats != {LAT_CMD}
    print("RESULT %s  %d samples compared" % ("PASS" if not bad else "FAIL", total)); return bad


if __name__ == "__main__":
    sys.exit(gen(sys.argv[2]) if sys.argv[1] == "gen" else int(bool(check(sys.argv[2]))))
