"""Generate crisp dark-mode SVG evidence charts from Vivado 2023.1 xsim CSV dumps:
1. sfdr_before_after.svg   : OLD 256-pt truncated ROM vs NEW 1024-pt linear-interp DDC (exact dBc!)
2. mux_tx_rx_verify.svg    : qick2_ro_mux 1/2/8-tone + HW sweep FFT + live TX->RX loopback!
"""
import csv, math, os

base = os.path.dirname(os.path.abspath(__file__))
sim = os.path.join(base, "_mux_sfdr_work")


def fft_radix2(a):
    n = len(a)
    j = 0
    for i in range(1, n):
        bit = n >> 1
        while j & bit:
            j ^= bit
            bit >>= 1
        j ^= bit
        if i < j:
            a[i], a[j] = a[j], a[i]
    length = 2
    while length <= n:
        ang = -2.0 * math.pi / length
        wlen = complex(math.cos(ang), math.sin(ang))
        for i in range(0, n, length):
            wn = 1 + 0j
            half = length // 2
            for k in range(half):
                u = a[i + k]
                v = a[i + k + half] * wn
                a[i + k] = u + v
                a[i + k + half] = u - v
                wn *= wlen
        length <<= 1
    return a


def bh_spectrum(samples):
    N = 2048
    s = samples[:N]
    w = [
        0.35875 - 0.48829 * math.cos(2 * math.pi * n / (N - 1))
        + 0.14128 * math.cos(4 * math.pi * n / (N - 1))
        - 0.01168 * math.cos(6 * math.pi * n / (N - 1))
        for n in range(N)
    ]
    spec = fft_radix2([s[n] * w[n] for n in range(N)])
    mags = [abs(z) for z in spec]
    pk_i = max(range(N), key=lambda k: mags[k])
    pk = max(mags[pk_i], 1e-12)
    spurs = [mags[k] for k in range(N) if min((k - pk_i) % N, (pk_i - k) % N) > 8]
    sfdr = 20.0 * math.log10(pk / max(max(spurs), 1e-12))
    # shifted dB array (-0.5 fs .. +0.5 fs)
    db = [20.0 * math.log10(max(mags[(k + N // 2) % N], 1e-12) / pk) for k in range(N)]
    freq_norm = [(k - N // 2) / N for k in range(N)]
    return freq_norm, db, sfdr, (pk_i - N // 2 if pk_i >= N // 2 else pk_i) / N


def read_iq(path):
    out = []
    with open(path, "r") as f:
        for r in csv.DictReader(f):
            out.append(complex(int(r["i"]), int(r["q"])))
    return out


# ---------------- CHART 1: SFDR BEFORE vs AFTER ----------------
old_s, new_s = [], []
with open(os.path.join(sim, "sfdr_compare.csv"), "r") as f:
    for r in csv.DictReader(f):
        old_s.append(complex(int(r["old_i"]), int(r["old_q"])))
        new_s.append(complex(int(r["new_i"]), int(r["new_q"])))

fn, old_db, old_sfdr, _ = bh_spectrum(old_s)
_,  new_db, new_sfdr, _ = bh_spectrum(new_s)
print(f"OLD 256-pt truncated ROM SFDR : {old_sfdr:.2f} dBc")
print(f"NEW 1024-pt linear-interp SFDR: {new_sfdr:.2f} dBc")
print(f"REAL MEASURED IMPROVEMENT     : +{new_sfdr - old_sfdr:.2f} dB")

W, H = 1140, 560
ML, MR, MT, MB = 78, 30, 62, 58
PW, PH = W - ML - MR, H - MT - MB
db_min, db_max = -115.0, 5.0

def sx_f(f): return ML + (f + 0.5) * PW
def sy_d(d): return MT + PH - (max(db_min, min(db_max, d)) - db_min) / (db_max - db_min) * PH

svg1 = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">',
    f'<rect width="{W}" height="{H}" fill="#0f172a"/>',
    f'<text x="{W/2:.0f}" y="28" text-anchor="middle" fill="#f8fafc" font-family="Segoe UI, Arial, sans-serif" font-size="17" font-weight="bold">Vivado 2023.1 xsim SFDR Proof: OLD 256-pt ROM vs NEW 1024-pt Linear-Interp DDC</text>',
    f'<text x="{W/2:.0f}" y="48" text-anchor="middle" fill="#94a3b8" font-family="Consolas, monospace" font-size="12">Same fractional freq F0 = 0x0507_1400 | 2048-pt Blackman-Harris FFT | Gain = +{new_sfdr-old_sfdr:.2f} dB!</text>',
    f'<rect x="{ML}" y="{MT}" width="{PW}" height="{PH}" fill="#1e293b" stroke="#475569"/>',
]
for dt in (0, -20, -40, -60, -80, -100):
    gy = sy_d(dt)
    svg1.append(f'<line x1="{ML}" y1="{gy:.1f}" x2="{ML+PW}" y2="{gy:.1f}" stroke="#334155" stroke-dasharray="4,4"/>')
    svg1.append(f'<text x="{ML-10}" y="{gy+4:.1f}" text-anchor="end" fill="#94a3b8" font-family="Consolas, monospace" font-size="11">{dt} dB</text>')
for ft in (-0.5, -0.25, 0.0, 0.25, 0.5):
    gx = sx_f(ft)
    svg1.append(f'<line x1="{gx:.1f}" y1="{MT}" x2="{gx:.1f}" y2="{MT+PH}" stroke="#334155" stroke-dasharray="3,5"/>')
    svg1.append(f'<text x="{gx:.1f}" y="{MT+PH+18}" text-anchor="middle" fill="#cbd5e1" font-family="Consolas, monospace" font-size="11">{ft:+.2f} fs</text>')

pts_old = " ".join(f"{sx_f(fn[i]):.1f},{sy_d(old_db[i]):.1f}" for i in range(len(fn)))
pts_new = " ".join(f"{sx_f(fn[i]):.1f},{sy_d(new_db[i]):.1f}" for i in range(len(fn)))
svg1.append(f'<polyline fill="none" stroke="#f87171" stroke-opacity="0.88" stroke-width="1.4" points="{pts_old}"/>')
svg1.append(f'<polyline fill="none" stroke="#38bdf8" stroke-width="1.5" points="{pts_new}"/>')

# Spur floor lines
gy_old = sy_d(-old_sfdr)
gy_new = sy_d(-new_sfdr)
svg1.append(f'<line x1="{ML}" y1="{gy_old:.1f}" x2="{ML+PW}" y2="{gy_old:.1f}" stroke="#ef4444" stroke-width="1.3" stroke-dasharray="7,4"/>')
svg1.append(f'<line x1="{ML}" y1="{gy_new:.1f}" x2="{ML+PW}" y2="{gy_new:.1f}" stroke="#22d3ee" stroke-width="1.3" stroke-dasharray="7,4"/>')

# Legend box
svg1.append(f'<rect x="{ML+PW-370}" y="{MT+14}" width="356" height="74" rx="6" fill="#0f172a" fill-opacity="0.92" stroke="#475569"/>')
svg1.append(f'<line x1="{ML+PW-355}" y1="{MT+34}" x2="{ML+PW-325}" y2="{MT+34}" stroke="#f87171" stroke-width="2.5"/>')
svg1.append(f'<text x="{ML+PW-316}" y="{MT+38}" fill="#fca5a5" font-family="Segoe UI, Arial" font-size="12" font-weight="bold">OLD 256-pt ROM (no interp): {old_sfdr:.2f} dBc</text>')
svg1.append(f'<line x1="{ML+PW-355}" y1="{MT+56}" x2="{ML+PW-325}" y2="{MT+56}" stroke="#38bdf8" stroke-width="2.5"/>')
svg1.append(f'<text x="{ML+PW-316}" y="{MT+60}" fill="#7dd3fc" font-family="Segoe UI, Arial" font-size="12" font-weight="bold">NEW 1024-pt interp DDC: {new_sfdr:.2f} dBc</text>')
svg1.append(f'<text x="{ML+PW-355}" y="{MT+78}" fill="#4ade80" font-family="Consolas, monospace" font-size="12" font-weight="bold">Real SFDR Improvement: +{new_sfdr-old_sfdr:.2f} dB</text>')
svg1.append(f'<text x="{W/2:.0f}" y="{H-14}" text-anchor="middle" fill="#e2e8f0" font-family="Segoe UI, Arial" font-size="12">Normalized Frequency (-0.5 fs  to  +0.5 fs)</text>')
svg1.append('</svg>')
p1 = os.path.join(base, "sfdr_before_after.svg")
with open(p1, "w", encoding="utf-8") as f: f.write("\n".join(svg1))
print("Saved:", p1)

# ---------------- CHART 2: MUX 1/2/8-TONE + HW SWEEP + RX LOOPBACK ----------------
m1 = read_iq(os.path.join(sim, "mux_1tone.csv"))
m2 = read_iq(os.path.join(sim, "mux_2tone.csv"))
m8 = read_iq(os.path.join(sim, "mux_8tone.csv"))
ms = read_iq(os.path.join(sim, "mux_sweep.csv"))

fn, d1, sf1, p_f1 = bh_spectrum(m1)
_,  d2, _,   _    = bh_spectrum(m2)
_,  d8, _,   _    = bh_spectrum(m8)
_,  ds, _,   p_fs = bh_spectrum(ms)
print(f"MUX 1-tone peak={p_f1:+.4f} fs (SFDR={sf1:.2f} dBc) | AFTER HW SWEEP peak={p_fs:+.4f} fs (delta={p_fs-p_f1:+.4f} fs)")

# Read loopback CSV
l_cyc, l_tx, l_bb, l_bv, l_bi, l_sv, l_st = [], [], [], [], [], [], []
with open(os.path.join(sim, "mux_rx_loopback.csv"), "r") as f:
    for r in csv.DictReader(f):
        l_cyc.append(int(r["cyc"]))
        l_tx.append(int(r["tx_i"]))
        l_bb.append(int(r["rx_bb_i"]))
        l_bv.append(int(r["tapb_v"]))
        l_bi.append(int(r["tapb_i"]))
        l_sv.append(int(r["state_v"]))
        l_st.append(int(r["state"]))

W2, H2 = 1160, 780
svg2 = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W2}" height="{H2}" viewBox="0 0 {W2} {H2}">',
    f'<rect width="{W2}" height="{H2}" fill="#0f172a"/>',
    f'<text x="{W2/2:.0f}" y="28" text-anchor="middle" fill="#f8fafc" font-family="Segoe UI, Arial, sans-serif" font-size="17" font-weight="bold">Vivado 2023.1 xsim: qick2_ro_mux (1 / 2 / 8-Tone + HW Sweep) &amp; Live TX &#x2192; RX Loopback</text>',
]

def draw_fft_panel(x0, y0, pw, ph, title, db_arr, col, extra_arr=None, extra_col="#fbbf24", legend=""):
    svg2.append(f'<rect x="{x0}" y="{y0}" width="{pw}" height="{ph}" fill="#1e293b" stroke="#475569"/>')
    svg2.append(f'<text x="{x0+6}" y="{y0-7}" fill="#e2e8f0" font-family="Segoe UI, Arial" font-size="12" font-weight="bold">{title}</text>')
    lo, hi = -95.0, 5.0
    for dt in (0, -30, -60, -90):
        gy = y0 + ph - (dt - lo) / (hi - lo) * ph
        svg2.append(f'<line x1="{x0}" y1="{gy:.1f}" x2="{x0+pw}" y2="{gy:.1f}" stroke="#334155" stroke-dasharray="3,4"/>')
        svg2.append(f'<text x="{x0-6}" y="{gy+4:.1f}" text-anchor="end" fill="#94a3b8" font-family="Consolas, monospace" font-size="10">{dt}</text>')
    def pstr(arr):
        return " ".join(f"{x0 + (i/(len(arr)-1))*pw:.1f},{y0 + ph - (max(lo, min(hi, arr[i])) - lo)/(hi - lo)*ph:.1f}" for i in range(len(arr)))
    svg2.append(f'<polyline fill="none" stroke="{col}" stroke-width="1.35" points="{pstr(db_arr)}"/>')
    if extra_arr is not None:
        svg2.append(f'<polyline fill="none" stroke="{extra_col}" stroke-width="1.35" stroke-opacity="0.9" points="{pstr(extra_arr)}"/>')
    if legend:
        svg2.append(f'<text x="{x0+pw-8}" y="{y0+16}" text-anchor="end" fill="{extra_col if extra_arr else col}" font-family="Consolas, monospace" font-size="10.5">{legend}</text>')

draw_fft_panel(64, 62, 505, 195, "1. 1-Tone (mask=0x01) + HW Sweep Jump (yellow)", d1, "#38bdf8", ds, "#fbbf24", f"jump={p_fs-p_f1:+.4f} fs")
draw_fft_panel(625, 62, 505, 195, "2. 2-Tone (mask=0x03) — Exact 2 Carriers", d2, "#a78bfa", None, "", "2 active tones")
draw_fft_panel(64, 300, 1066, 200, "3. 8-Tone Simultaneous Mux TX (mask=0xFF, 256-bit @ 245.76 MHz -> 7.86432 GSPS 4x DUC)", d8, "#34d399", None, "", "8 active tones")

# Panel 4: TX -> RX Loopback Time Domain
lx, ly, lw, lh = 64, 545, 1066, 185
svg2.append(f'<rect x="{lx}" y="{ly}" width="{lw}" height="{lh}" fill="#1e293b" stroke="#475569"/>')
svg2.append(f'<text x="{lx+6}" y="{ly-7}" fill="#e2e8f0" font-family="Segoe UI, Arial" font-size="12" font-weight="bold">4. Live TX &#x2192; RX Loopback: qick2_ro_mux (tone 0) &#x2192; qick2_rx_pipeline DDC (green=demod I, red=Tap C state_valid)</text>')
ym, yM = -22000, 22000
def tx_pt(arr):
    return " ".join(f"{lx + (i/(len(arr)-1))*lw:.1f},{ly + lh - (max(ym, min(yM, arr[i])) - ym)/(yM - ym)*lh:.1f}" for i in range(len(arr)))
svg2.append(f'<line x1="{lx}" y1="{ly+lh/2:.1f}" x2="{lx+lw}" y2="{ly+lh/2:.1f}" stroke="#334155" stroke-dasharray="4,4"/>')
svg2.append(f'<polyline fill="none" stroke="#64748b" stroke-width="1.2" points="{tx_pt(l_tx)}"/>')
svg2.append(f'<polyline fill="none" stroke="#34d399" stroke-width="1.9" points="{tx_pt(l_bb)}"/>')
for i, v in enumerate(l_sv):
    if v:
        px = lx + (i / (len(l_sv) - 1)) * lw
        svg2.append(f'<line x1="{px:.1f}" y1="{ly}" x2="{px:.1f}" y2="{ly+lh}" stroke="#f87171" stroke-width="2.4"/>')
        svg2.append(f'<text x="{px+6:.1f}" y="{ly+20}" fill="#fca5a5" font-family="Consolas, monospace" font-size="11" font-weight="bold">Tap-C |{l_st[i]}&gt; (cyc {l_cyc[i]})</text>')

svg2.append(f'<text x="{lx+lw-10}" y="{ly+lh-10}" text-anchor="end" fill="#94a3b8" font-family="Segoe UI, Arial" font-size="11">Gray = Mux TX RF | Green = Demodulated DC I | Red bar = Tap-C State Output</text>')
svg2.append('</svg>')
p2 = os.path.join(base, "mux_tx_rx_verify.svg")
with open(p2, "w", encoding="utf-8") as f: f.write("\n".join(svg2))
print("Saved:", p2)
