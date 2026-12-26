"""Report figures for qick2_sg_mux8, drawn from the RTL simulation output.

  make_figures.py gen  <dir>              writes stim.txt for the figure simulation
  make_figures.py draw <dir> <out_dir>    reads dump.txt, writes *.svg
make_figures.sh runs both steps, the simulation and the PNG conversion.
"""
import os, sys
import numpy as np
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "model"))
import mux8_model as M

FS, TCLK = 7864.32, 1e3 / 491.52                    # MHz, ns
F8 = [5550.0, 5830.0, 6110.0, 6390.0, 6670.0, 6950.0, 7230.0, 7470.0]
POFF = [0, 1610612736, 3221225472, 805306368, 2415919104, 4026531840, 268435456, 1879048192]
T8 = [(M.freq2reg(f), p, 4095) for f, p in zip(F8, POFF)]
T1 = [(M.freq2reg(6390.0), 0, 32766)]
RAMP = 16
#        name     tones table                   commands (mask, clocks, gap after)
CASES = [("wave", T8, M.raised_cosine(RAMP), [(0xFF, 98, 60), (0x09, 60, 60)]),
         ("rect", T1, None, [(1, 246, 60)]),
         ("cos", T1, M.raised_cosine(RAMP), [(1, 246, 60)]),
         ("sfdr", T8, None, [(0xFF, 8192, 60)])] + \
        [("n%d" % n, T8, None, [((1 << n) - 1, 1024, 60)]) for n in range(1, 9)]

INK, INK2, GRID, BLUE, ORANGE = "#191919", "#666666", "#e4e4e4", "#257de0", "#f47230"


def gen(d):
    L = []
    for i, (_, tones, table, cmds) in enumerate(CASES):
        L += ["W %x %x" % v for v in M.register_writes(tones, table if table is not None else [])] + ["D 200 0", "P %x 0" % (i + 1), "D a 0"]
        for m, n, gap in cmds: L += ["C 0 %x" % (m << 32 | n), "D %x 0" % (n + gap)]
        L += ["P 0 0"]
    open(os.path.join(d, "stim.txt"), "w").write("\n".join(L) + "\n")


def load(d):
    out = {}
    rows = [l.split() for l in open(os.path.join(d, "dump.txt"))]
    ph = np.array([int(r[0]) for r in rows])
    for i, c in enumerate(CASES):
        r = [rows[k] for k in np.flatnonzero(ph == i + 1)]
        y = np.frombuffer(bytes.fromhex("".join(v[5] for v in r)), ">i2").reshape(-1, 16)[:, ::-1].astype(np.int64)
        out[c[0]] = dict(m=np.array([int(v[1]) for v in r], np.int64), acc=np.array([v[3] == "1" for v in r]),
                         en=np.array([v[4] == "1" for v in r]), y=y, mask=np.array([int(v[6], 16) for v in r]), case=c)
    return out


class Fig:
    def __init__(s, w, h, title, sub):
        s.w, s.h, s.o = w, h, []
        s.text(32, 40, title, 20, INK, weight=600)
        for i, l in enumerate(sub if isinstance(sub, list) else [sub]): s.text(32, 64 + 20 * i, l, 13, INK2)

    def text(s, x, y, t, size=12, fill=INK2, anchor="start", weight=400):
        t = str(t).replace("&", "&amp;").replace("<", "&lt;")
        s.o.append('<text x="%.1f" y="%.1f" font-size="%d" fill="%s" text-anchor="%s" font-weight="%d">%s</text>' % (x, y, size, fill, anchor, weight, t))

    def line(s, x0, y0, x1, y1, col=GRID, w=1, dash=""):
        s.o.append('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" stroke-width="%s"%s/>' % (x0, y0, x1, y1, col, w, ' stroke-dasharray="%s"' % dash if dash else ""))

    def path(s, xs, ys, col=BLUE, w=2):
        s.o.append('<polyline fill="none" stroke="%s" stroke-width="%s" stroke-linejoin="round" stroke-linecap="round" points="%s"/>'
                   % (col, w, " ".join("%.2f,%.2f" % v for v in zip(xs, ys))))

    def area(s, xs, lo, hi, col=BLUE):
        p = ["%.2f,%.2f" % v for v in zip(xs, hi)] + ["%.2f,%.2f" % v for v in zip(xs[::-1], lo[::-1])]
        s.o.append('<polygon fill="%s" points="%s"/>' % (col, " ".join(p)))

    def dots(s, xs, ys, col=ORANGE, r=4):
        for x, y in zip(xs, ys): s.o.append('<circle cx="%.2f" cy="%.2f" r="%s" fill="%s" stroke="#ffffff" stroke-width="1.5"/>' % (x, y, r, col))

    def save(s, p):
        open(p, "w", encoding="utf-8").write('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" '
            'font-family="\'Segoe UI\',\'Microsoft JhengHei\',sans-serif"><rect width="100%%" height="100%%" fill="#ffffff"/>%s</svg>' % (s.w, s.h, s.w, s.h, "\n".join(s.o)))


class Axes:
    """Plot area with linear axes, hairline grid and tick labels."""
    def __init__(s, f, x, y, w, h, xr, yr, xt=(), yt=(), xf="%g", yf="%g", xl="", yl=""):
        s.f, s.x, s.y, s.w, s.h, s.xr, s.yr = f, x, y, w, h, xr, yr
        for v in yt:
            f.line(x, s.Y(v), x + w, s.Y(v)); f.text(x - 8, s.Y(v) + 4, yf % v, 12, INK2, "end")
        for v in xt: f.text(s.X(v), y + h + 18, xf % v, 12, INK2, "middle")
        if xl: f.text(x + w, y + h + 38, xl, 12, INK2, "end")
        if yl: f.text(x - 44, y - 12, yl, 12, INK2)

    def X(s, v): return s.x + (np.asarray(v, float) - s.xr[0]) / (s.xr[1] - s.xr[0]) * s.w
    def Y(s, v): return s.y + s.h - (np.clip(v, *s.yr) - s.yr[0]) / (s.yr[1] - s.yr[0]) * s.h


def spectrum(y, pad=1, win=True):
    """Digital spectrum in dBFS (sine of amplitude 32768 = 0), mapped to the second Nyquist zone, in MHz."""
    n = len(y); w = np.blackman(n) ** 2 if win else np.ones(n)
    a = np.abs(np.fft.rfft(y * w, n * pad)) / (w.sum() / 2) / 32768
    return FS - np.arange(len(a)) * FS / (n * pad), 20 * np.log10(np.maximum(a, 1e-9))


def maxbin(x, y, n, lo, hi):
    """Keep the highest value per pixel column, so that no spur is hidden by drawing fewer points."""
    k = ((x - lo) / (hi - lo) * n).astype(int); ok = (k >= 0) & (k < n)
    out = np.full(n, -200.0); np.maximum.at(out, k[ok], y[ok])
    keep = out > -200
    return (lo + (np.arange(n) + 0.5) * (hi - lo) / n)[keep], out[keep]


def draw(d, od):
    R = load(d); info = {}
    os.makedirs(od, exist_ok=True)

    # ---- 1: waveform view -------------------------------------------------------------------------
    r = R["wave"]; n = len(r["m"]); a = np.flatnonzero(r["acc"]); t0 = a[0]; t = (np.arange(n) - t0) * TCLK
    e = np.flatnonzero(np.diff(np.concatenate([[0], r["en"].astype(int)])) == 1)
    lat = [(int(v - u), (v - u) * TCLK) for u, v in zip(a, e)]; info["latency"] = lat
    xr = (-20, 560); f = Fig(1200, 560, "Mux 產生器 RTL 模擬波形：先播 8 tone，再播 2 tone",
        "Vivado xsim 的 RTL 輸出，491.52 MHz × 16 samples/clk。餘弦邊緣 32.6 ns。藍色區域是每個 clock 內 16 個樣本的最大與最小值。")
    x0, w = 190, 970
    for v in range(0, 561, 80):
        X = x0 + (v - xr[0]) / (xr[1] - xr[0]) * w
        f.line(X, 96, X, 500); f.text(X, 520, v, 12, INK2, "middle")
    f.text(x0 + w, 542, "時間（ns，0 = 第一個命令被接收）", 12, INK2, "end")
    X = lambda v: x0 + (np.asarray(v, float) - xr[0]) / (xr[1] - xr[0]) * w
    vis = (t >= xr[0]) & (t <= xr[1])
    def digital(sig, y, h=26):
        s = sig[vis].astype(int); tt = t[vis]
        f.path(np.repeat(X(np.append(tt, tt[-1] + TCLK)), 2)[1:-1], np.repeat(y + h - s * h, 2), BLUE, 2)
    f.text(32, 126, "s_axis 命令接收", 13, INK); digital(r["acc"], 108)
    f.text(32, 176, "命令 mask", 13, INK)
    for u in a: f.text(float(X(t[u])), 176, "0x%02X（%d tone）" % (r["mask"][u], bin(r["mask"][u]).count("1")), 13, INK)
    f.text(32, 226, "m_axis_tvalid", 13, INK); digital(r["en"], 208)
    f.text(32, 366, "m_axis_tdata", 13, INK); f.text(32, 386, "（16-bit，實數）", 12, INK2)
    mid, amp = 372, 105
    y = r["y"][vis] / 32768.0; tt = t[vis]
    f.area(X(tt), mid - y.min(1) * amp, mid - y.max(1) * amp)
    f.path(X(tt), mid - y.max(1) * amp, BLUE, 1); f.path(X(tt), mid - y.min(1) * amp, BLUE, 1)
    for v, s in ((1, "+1.0"), (0, "0"), (-1, "−1.0")): f.text(x0 - 8, mid - v * amp + 4, s, 12, INK2, "end")
    yl = 254; f.line(X(0), yl, X(t[e[0]]), yl, INK2, 1.5)
    for v in (0, t[e[0]]): f.line(X(v), yl - 5, X(v), yl + 5, INK2, 1.5)
    f.text(X(t[e[0]]) + 8, yl + 4, "延遲 %d clk = %.1f ns" % lat[0], 12, INK)
    f.save(os.path.join(od, "fig1_waveform.svg"))

    # ---- 2: full-scale spectrum ---------------------------------------------------------------------
    y = R["sfdr"]["y"][R["sfdr"]["en"]].ravel().astype(float); fx, s = spectrum(y)
    keep = np.ones(len(s), bool); lv = []; hw = 20 * FS / len(y)
    for v in F8:
        near = np.abs(fx - v) < hw; keep &= ~near; lv.append(s[near].max())
    keep &= (fx < FS - hw)
    spur = s[keep].max(); fs_ = fx[keep][s[keep].argmax()]; sf = min(lv) - spur
    info["sfdr"] = (sf, spur, fs_, min(lv), max(lv), len(y))
    f = Fig(1200, 560, "8 tone 同時輸出的數位頻譜：最大雜散比 tone 低 %.1f dB" % sf,
            "RTL 模擬輸出 %d 個樣本的 FFT，換算到第二 Nyquist zone。只含數位誤差，不含 DAC 類比失真。" % len(y))
    A = Axes(f, 84, 112, 1076, 380, (3932.16, 7864.32), (-140, 0), range(4000, 7801, 400), range(-140, 1, 20), xl="輸出頻率（MHz）", yl="dBFS")
    gx, gy = maxbin(fx, s, 1076, 3932.16, 7864.32)
    f.line(A.x, A.Y(min(lv) - 80), A.x + A.w, A.Y(min(lv) - 80), INK2, 1.5, "6 4")
    f.path(A.X(gx), A.Y(gy), BLUE, 1.5)
    f.text(A.x + 8, A.Y(min(lv) - 80) - 8, "規格：雜散低於 tone 80 dB", 12, INK)
    f.dots([float(A.X(fs_))], [float(A.Y(spur))], ORANGE, 5)
    f.text(float(A.X(fs_)), float(A.Y(spur)) - 28, "最大雜散", 12, INK, "middle")
    f.text(float(A.X(fs_)), float(A.Y(spur)) - 12, ("%.1f dBFS" % spur).replace("-", "−"), 12, INK, "middle")
    f.save(os.path.join(od, "fig2_spectrum_8tone.svg"))

    # ---- 3: one to eight tones --------------------------------------------------------------------
    f = Fig(1200, 610, "tone 數可由每個命令的 mask 選擇，已開啟的 tone 振幅不變", "RTL 模擬輸出的數位頻譜，1 到 8 tone，每 tone gain = 1/8。縱軸 dBFS，橫軸 GHz；低於 −120 dBFS 的部分畫在底線上。")
    info["levels"] = []
    for n in range(1, 9):
        r = R["n%d" % n]; fx, s = spectrum(r["y"][r["en"]].ravel().astype(float))
        k = n - 1; A = Axes(f, 76 + (k % 4) * 284, 126 + (k // 4) * 256, 236, 170, (5300, 7700), (-120, 0), (), (-120, -80, -40, 0) if k % 4 == 0 else ())
        if k % 4:
            for v in (-120, -80, -40, 0): f.line(A.x, A.Y(v), A.x + A.w, A.Y(v))
        for v in (5500, 6500, 7500): f.text(float(A.X(v)), A.y + A.h + 18, "%.1f" % (v / 1000), 12, INK2, "middle")
        gx, gy = maxbin(fx, s, 236, 5300, 7700); f.path(A.X(gx), A.Y(gy), BLUE, 1.5)
        f.text(A.x, A.y - 10, "%d tone" % n, 13, INK, weight=600)
        info["levels"].append([float(s[np.abs(fx - v) < 5].max()) for v in F8[:n]])
    f.save(os.path.join(od, "fig3_tone_select.svg"))

    # ---- 4: edge window --------------------------------------------------------------------------
    f = Fig(1200, 560, "餘弦邊緣降低脈衝旁瓣", "RTL 模擬輸出：500 ns、6390 MHz 單 tone 脈衝。頻譜對各自的峰值正規化。")
    A = Axes(f, 84, 128, 1076, 360, (-100, 100), (-100, 0), range(-100, 101, 25), range(-100, 1, 20), xl="與 tone 的頻率差（MHz）", yl="dB")
    info["side"] = {}
    for name, col, lab, lx in (("rect", ORANGE, "矩形脈衝", 84), ("cos", BLUE, "餘弦邊緣 32.6 ns", 190)):
        y = R[name]["y"][R[name]["en"]].ravel().astype(float); fx, s = spectrum(y, 32, False); s = s - s.max(); dx = fx - 6390.0
        gx, gy = maxbin(dx, s, 1076, -100, 100); f.path(A.X(gx), A.Y(gy), col, 2)
        f.line(lx + 0, 96, lx + 22, 96, col, 3); f.text(lx + 28, 100, lab, 13, INK)
        info["side"][name] = [float(s[(np.abs(dx) > v) & (np.abs(dx) < 100)].max()) for v in (20, 50)]
    f.save(os.path.join(od, "fig4_edge_window.svg"))

    # ---- 5: RTL against the model --------------------------------------------------------------------
    r = R["wave"]; k = np.flatnonzero(r["en"]); k = k[:98]; block = r["m"][k] - 36
    w = M.window(98, RAMP, M.raised_cosine(RAMP)); md, _ = M.output(M.tone_sum(block, T8, 0xFF), w)
    rt = r["y"][k]; diff = (rt - md).ravel(); info["diff"] = (int(np.abs(diff).max()), diff.size)
    i0, i1 = 16 * 30, 16 * 30 + 64; tn = np.arange(i0, i1) / FS * 1e3
    f = Fig(1200, 600, "RTL 輸出與 Python 模型逐位元相同", "8 tone 脈衝中的 64 個樣本（上），以及整個脈衝 %s 個樣本的差值（下）。" % format(diff.size, ","))
    A = Axes(f, 96, 132, 1064, 250, (tn[0], tn[-1]), (-30000, 30000), range(62, 70), range(-30000, 30001, 15000), yf="%d", yl="DAC 碼", xl="脈衝開始後的時間（ns）")
    f.path(A.X(tn), A.Y(md.ravel()[i0:i1]), BLUE, 2); f.dots(A.X(tn), A.Y(rt.ravel()[i0:i1]))
    f.line(840, 100, 862, 100, BLUE, 3); f.text(868, 104, "Python 模型", 13, INK)
    f.dots([986], [100]); f.text(996, 104, "RTL（xsim）", 13, INK)
    B = Axes(f, 96, 462, 1064, 80, (0, diff.size / FS * 1e3), (-1, 1), range(0, 200, 25), (-1, 0, 1), xl="脈衝開始後的時間（ns）", yl="RTL − 模型（LSB）")
    tt = np.arange(diff.size) / FS * 1e3; f.path(B.X(tt), B.Y(diff), BLUE, 2)
    f.save(os.path.join(od, "fig5_rtl_vs_model.svg"))
    for k, v in info.items(): print(k, v)


if __name__ == "__main__":
    gen(sys.argv[2]) if sys.argv[1] == "gen" else draw(sys.argv[2], sys.argv[3])
