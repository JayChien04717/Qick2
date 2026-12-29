"""Bit-exact check of axis_flux_predist_v1 against the Python model.

  run_test.py gen   <dir> <n_fast> <n_slow> [n]    writes stim.txt
  run_test.py check <dir> <n_fast> <n_slow> [n]    compares dump.txt with the model

<n> is the size of the envelope memory, 2^n clocks (default 11, as in the full design).
"""
import os, sys
import numpy as np
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "model"))
import flux_predist_model as M

WORDS = 2 ** (int(sys.argv[5]) if len(sys.argv) > 5 else 11)
LINE = [(-0.05, 8e-9), (0.03, 60e-9), (-0.02, 1e-6), (0.015, 30e-6)]


def cases(nf, ns):
    rng = np.random.RandomState(7)
    edge = 0.5 * (1 + np.tanh((np.arange(64) - 31.5) / (0.7e-9 * M.FS)))
    env = np.zeros(WORDS * 8, np.int64)
    env[0:64] = np.round(edge * 32766); env[64:128] = env[0:64][::-1]
    env[128:4096] = rng.randint(-32768, 32768, 4096 - 128)
    env[4096:] = np.random.RandomState(8).randint(-32768, 32768, WORDS * 8 - 4096)     # the part above 512 clocks
    split = lambda inv: ([M.fast_coefs(*v) for v in inv[:nf]], [M.slow_coefs(*v) for v in inv[nf:nf + ns]])
    ramp = lambda g, n, z=1: [dict(outsel=0, gain=g, nsamp=8, addr=0), dict(outsel=1, gain=g // 2, nsamp=n),
                              dict(outsel=0, gain=g, nsamp=8, addr=8, stdy_zero=z)]
    plan = split(M.inverse_poles(LINE))
    out = [dict(name="bypass", fast=plan[0], slow=plan[1], dc=-321, enable=False, cmds=ramp(20000, 40)),
           dict(name="plan line, 20 us DC pulse", fast=plan[0], slow=plan[1], dc=0, cmds=ramp(32000, 4899), line=LINE, wait=900),
           dict(name="negative, hold last, dc", fast=plan[0], slow=plan[1], dc=1234,
                cmds=ramp(-30000, 300)[:2] + [dict(outsel=2, gain=-29999, nsamp=3, addr=5, stdy_zero=0)]),
           dict(name="full scale, saturating", fast=plan[0], slow=plan[1], dc=3000, sat=True,
                cmds=[dict(outsel=2, gain=32767, nsamp=400, addr=16), dict(outsel=1, gain=32767, nsamp=50),
                      dict(outsel=1, gain=-32768, nsamp=50), dict(outsel=2, gain=-32768, nsamp=100, addr=WORDS - 62)])]
    for k in range(6):       # random poles and random data; covers short and long time constants
        t = np.sort(np.exp(rng.uniform(np.log(1.0), np.log(60), nf))) * 1e-9
        u = np.sort(np.exp(rng.uniform(np.log(20), np.log(3e5), ns))) * 1e-9
        inv = [(rng.uniform(-.12, .12), v) for v in np.concatenate([t, u])]
        f, s = split(inv)
        c = [dict(outsel=int(rng.choice([0, 1, 2, 3])), gain=int(rng.randint(-28000, 28000)), nsamp=int(rng.randint(1, 260)),
                  addr=int(rng.randint(0, WORDS)), stdy_zero=int(rng.randint(0, 2))) for _ in range(12)]
        if k == 5: c[0].update(repeat=3, nsamp=40, outsel=2)     # periodic until the next command arrives
        out.append(dict(name="random %d" % k, fast=f, slow=s, dc=int(rng.randint(-2000, 2000)), cmds=c))
    # one envelope that fills the memory, then a second one that starts in the middle and wraps around
    out.append(dict(name="whole memory", fast=plan[0], slow=plan[1], dc=77,
                    cmds=[dict(outsel=2, gain=16000, nsamp=WORDS, addr=0), dict(outsel=2, gain=-9000, nsamp=WORDS, addr=WORDS // 2 + 3)]))
    return env, out


def gen(d, nf, ns):
    env, cs = cases(nf, ns)
    L = ["R 5 %x" % (0x46580100 | nf << 4 | ns), "W 1 0", "W 2 1", "D 20 0"]
    L += ["E 0 %x" % (int(v) & 0xFFFF) for v in env] + ["D 20 0", "W 2 0"]
    for i, c in enumerate(cs):
        L += ["C 0 %x" % M.command_word(dict(outsel=3, gain=0, nsamp=2)), "D 100 0"]        # back to zero
        w = M.register_writes(c["fast"], c["slow"], c["dc"], c.get("enable", True), clear=True)
        # The last write is CTRL. New values that follow it at once belong to the next update, not to this one.
        late = [(3, 0x5555), (6, 0x15555)] + [(v[0], v[1] ^ 0x2AAAA) for v in w[:-1] if v[0] >= 16]
        L += ["W %x %x" % v for v in w[:-1]] + ["Q %x %x" % w[-1]] + ["Q %x %x" % v for v in (late if i % 2 else late[::-1])]
        L += ["M 14 0", "D 100 0", "D 100 0", "P %x 0" % (i + 1)]
        for x in c["cmds"]:
            L += ["C 0 %x" % M.command_word(x)] + (["D %x 0" % (int(x["nsamp"] * (x["repeat"] - 0.5)))] if "repeat" in x else [])
        n = sum(x["nsamp"] * x.get("repeat", 1) for x in c["cmds"])
        L += ["D %x 0" % (n + c.get("wait", 200)), "R 4 %x" % (2 | int(c.get("sat", False)))]
        L += ["R %x %x" % v for v in late[2:5]] + ["P 0 0"]
    # Two updates in a row: the second must win. Then two updates with a stopped fabric clock: no hang, none lost.
    L += ["C 0 %x" % M.command_word(dict(outsel=3, gain=0, nsamp=2)), "D 100 0", "Q 3 111", "Q 0 0", "Q 3 222", "Q 0 0", "D 40 0", "Y 222 0"]
    L += ["S 0 0", "Q 3 333", "Q 0 0", "Q 3 444", "Q 0 0", "M 46 0", "R 4 0", "S 1 0", "D 40 0", "R 4 2", "Y 444 0"]
    open(os.path.join(d, "stim.txt"), "w").write("\n".join(L) + "\n")


def check(d, nf, ns):
    env, cs = cases(nf, ns)
    ph, acc, xs, ys = [], [], [], []
    for l in open(os.path.join(d, "dump.txt")):
        p, a, x, y = l.split()
        if p == "0": continue
        ph.append(int(p)); acc.append(a == "1"); xs.append(x); ys.append(y)
    if any("x" in v.lower() or "z" in v.lower() for v in xs + ys): sys.exit("FAIL: unknown bits in the dump")
    X = np.array([[int(v[6 * (7 - j):6 * (8 - j)], 16) for j in range(8)] for v in xs], np.int64)
    X = np.where(X >= 1 << 20, X - (1 << 21), X)
    Y = np.array([[int(v[4 * (7 - j):4 * (8 - j)], 16) for j in range(8)] for v in ys], np.int64)
    Y = np.where(Y >= 1 << 15, Y - (1 << 16), Y)
    ph, acc = np.array(ph), np.array(acc); lat, bad, total, lats = 35 + nf, 0, 0, set()
    for i, c in enumerate(cs):
        k = np.where(ph == i + 1)[0]; x, y, first = X[k], Y[k], np.where(acc[k])[0][0]
        want = M.play(c["cmds"], env, WORDS).reshape(-1, 8); n = len(want)
        t0 = [t for t in range(first, first + 20) if np.array_equal(x[t:t + n], want)]
        tail = 0 if c["cmds"][-1].get("stdy_zero", 1) else want[-1, 7]
        okx = len(t0) == 1 and not x[:t0[0]].any() and (x[t0[0] + n:t0[0] + n + 60] == tail).all()
        en = c.get("enable", True)
        zero = lambda q: dict(q, b=0)
        f, s = (c["fast"], c["slow"]) if en else ([zero(q) for q in c["fast"]], [zero(q) for q in c["slow"]])
        m, sat = M.predistort(x.ravel(), f, s, c["dc"])
        m = m.reshape(-1, 8).astype(np.int64)
        e = int((m[:-lat] != y[lat:]).sum()); bad += e + (not okx); total += m[:-lat].size
        if okx: lats.add(t0[0] - first)
        note = "saturated samples %d" % sat.sum() if sat.any() else ""
        if "line" in c and okx:
            # plan section 5.3: flat top from 5 ns after the edge, tail from 5 ns after switch-off
            m0 = t0[0] + lat; o = y[m0:m0 + n + 740].ravel()
            w = np.concatenate([want.ravel(), np.zeros(len(o) - n * 8)]) / 16.0
            r, u = [100 * np.abs(M.line_response(v, c["line"]) - w) / np.abs(w).max() for v in (o, w)]
            top, tail_ = slice(74, n * 8 - 64), slice(n * 8 + 10, len(o))
            note = "flat top %.4f%% (uncorrected %.2f%%), tail %.4f%% (%.2f%%)" % (r[top].max(), u[top].max(), r[tail_].max(), u[tail_].max())
            bad += max(r[top].max(), r[tail_].max()) > 0.02
        print("%-28s x %s  y mismatches %d of %d  %s" % (c["name"], "ok" if okx else "BAD", e, m[:-lat].size, note))
    print("command to x: %s clocks, x to y: %d clocks" % (sorted(int(v) for v in lats), lat))
    if len(lats) != 1: bad += 1
    print("RESULT %s  %d samples compared" % ("PASS" if not bad else "FAIL", total)); return bad


if __name__ == "__main__":
    a = (sys.argv[2], int(sys.argv[3]), int(sys.argv[4]))
    sys.exit(gen(*a) if sys.argv[1] == "gen" else int(bool(check(*a))))
