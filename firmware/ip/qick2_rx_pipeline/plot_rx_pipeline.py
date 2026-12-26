import csv
import math
import os

sim_dir = os.path.join(os.path.dirname(__file__), "sim_work")
wave_csv = os.path.join(sim_dir, "rx_fixed_wave.csv")
sfdr_csv = os.path.join(sim_dir, "ddc_sfdr_samples.csv")
out_svg  = os.path.join(os.path.dirname(__file__), "waveform_rx_pipeline_fixed.svg")

# -------------------------------------------------------------------------
# 1. Measure real DDC NCO SFDR from 2048-point Vivado xsim samples (pure stdlib DFT/FFT!)
# -------------------------------------------------------------------------
samples = []
with open(sfdr_csv, "r") as f:
    for r in csv.DictReader(f):
        samples.append(complex(int(r["bb_i"]), int(r["bb_q"])))

N = 2048
samples = samples[:N]
# Blackman-Harris 4-term window (sidelobe < -92 dB so we measure true NCO SFDR!)
w = [
    0.35875 - 0.48829 * math.cos(2 * math.pi * n / (N - 1))
    + 0.14128 * math.cos(4 * math.pi * n / (N - 1))
    - 0.01168 * math.cos(6 * math.pi * n / (N - 1))
    for n in range(N)
]
xw = [samples[n] * w[n] for n in range(N)]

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

spec = fft_radix2(list(xw))
mags = [abs(z) for z in spec]
peak_idx = max(range(N), key=lambda k: mags[k])
peak_mag = mags[peak_idx]
# Exclude ±8 bins around main carrier lobe (Blackman-Harris main-lobe width)
spur_mags = [mags[k] for k in range(N) if min((k - peak_idx) % N, (peak_idx - k) % N) > 8]
max_spur = max(spur_mags) if spur_mags else 1e-12
sfdr_db = 20.0 * math.log10(max(peak_mag, 1e-12) / max(max_spur, 1e-12))
print(f"Measured Vivado xsim DDC NCO SFDR (2048-pt Blackman-Harris FFT): {sfdr_db:.2f} dBc (peak bin={peak_idx})")

# -------------------------------------------------------------------------
# 2. Render crisp dark-mode SVG screenshot (Waveforms + FFT Spectrum Panel!)
# -------------------------------------------------------------------------
rows = []
with open(wave_csv, "r") as f:
    for r in csv.DictReader(f):
        rows.append({k: int(v) for k, v in r.items()})

# Show cycles 0..380 (covers Test 1 edge-detect, Test 2 mode gating, Test 3 atomic CDC!)
rows_w = [r for r in rows if r["cyc"] <= 460]
t_ns = [r["cyc"] * 3.255 for r in rows_w]  # 307.20 MHz
freq_hi = [r["freq_hi"] for r in rows_w]
tapa_v = [r["tapa_v"] for r in rows_w]
tapb_v = [r["tapb_v"] for r in rows_w]
tapc_v = [r["tapc_v"] for r in rows_w]
adc_i  = [r["adc_i"] for r in rows_w]

W, H = 1140, 820
ML, MR = 80, 30
PW = W - ML - MR
t_min, t_max = t_ns[0], t_ns[-1]

def sx(t):
    return ML + (t - t_min) / max(1e-9, (t_max - t_min)) * PW

def step_pts(xs, ys, y_top, y_h, ymin, ymax):
    pts = []
    for i in range(len(xs)):
        x0 = sx(xs[i])
        v = max(ymin, min(ymax, ys[i]))
        y0 = y_top + y_h - (v - ymin) / max(1e-9, (ymax - ymin)) * y_h
        pts.append(f"{x0:.1f},{y0:.1f}")
        if i + 1 < len(xs):
            pts.append(f"{sx(xs[i+1]):.1f},{y0:.1f}")
    return " ".join(pts)

svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">',
    f'<rect width="{W}" height="{H}" fill="#0f172a"/>',
    f'<text x="{W/2:.0f}" y="28" text-anchor="middle" fill="#f8fafc" font-family="Segoe UI, Arial, sans-serif" font-size="16" font-weight="bold">Vivado 2023.1 Verification: FIXED qick2_rx_pipeline (Dual-Clk 100M / 307.2M) + {sfdr_db:.1f} dBc DDC SFDR</text>',
]

def draw_panel(title, y_top, y_h, ymin, ymax, traces):
    svg.append(f'<rect x="{ML}" y="{y_top}" width="{PW}" height="{y_h}" fill="#1e293b" stroke="#475569" stroke-width="1"/>')
    svg.append(f'<text x="{ML+6}" y="{y_top-6}" fill="#e2e8f0" font-family="Segoe UI, Arial, sans-serif" font-size="12" font-weight="bold">{title}</text>')
    for frac in (0.0, 0.5, 1.0):
        gy = y_top + y_h * (1.0 - frac)
        val = ymin + (ymax - ymin) * frac
        svg.append(f'<line x1="{ML}" y1="{gy:.1f}" x2="{ML+PW}" y2="{gy:.1f}" stroke="#334155" stroke-dasharray="4,4"/>')
        svg.append(f'<text x="{ML-8}" y="{gy+4:.1f}" text-anchor="end" fill="#94a3b8" font-family="Consolas, monospace" font-size="10">{val:.0f}</text>')
    for idx, (ys, col, lbl) in enumerate(traces):
        svg.append(f'<polyline fill="none" stroke="{col}" stroke-width="1.9" points="{step_pts(t_ns, ys, y_top, y_h, ymin, ymax)}"/>')
        svg.append(f'<text x="{ML+PW-10}" y="{y_top+16+idx*15}" text-anchor="end" fill="{col}" font-family="Segoe UI, Arial, sans-serif" font-size="11" font-weight="bold">{lbl}</text>')

draw_panel("1. FIX #1 — Edge-Detected AXI-Lite Sweep Step (cur_freq[31:20]: exact 1-step jumps 256 -> 272 -> 288)",
           58, 120, 0, 320, [(freq_hi, "#fbbf24", "cur_freq_o >> 20")])
draw_panel("2. ADC Input Shots (mode=raw | mode=state+fb_off | mode=state+fb_on: |0>, |1>, |2>)",
           212, 115, -50, 600, [(adc_i, "#34d399", "s_axis_tdata (I)")])
draw_panel("3. FIX #3 — Mode &amp; fb_en Output Gating (Tap A / Tap B / Tap C Valid Pulses)",
           362, 120, -0.1, 1.35, [
               (tapa_v, "#60a5fa", "Tap A valid (always in window)"),
               (tapb_v, "#a78bfa", "Tap B valid (gated off in raw)"),
               (tapc_v, "#f87171", "Tap C valid (only state + fb_en=1)"),
           ])

# X-axis ticks for panels 1-3
t_tick = 0.0
while t_tick <= t_max:
    gx = sx(t_tick)
    svg.append(f'<text x="{gx:.1f}" y="500" text-anchor="middle" fill="#cbd5e1" font-family="Consolas, monospace" font-size="10">{t_tick:.0f} ns</text>')
    t_tick += 250.0

# Panel 4: FFT SFDR Spectrum of 1024-pt Quarter-Wave Interpolated DDC!
sp_top, sp_h = 540, 225
svg.append(f'<rect x="{ML}" y="{sp_top}" width="{PW}" height="{sp_h}" fill="#1e293b" stroke="#475569" stroke-width="1"/>')
svg.append(f'<text x="{ML+6}" y="{sp_top-7}" fill="#e2e8f0" font-family="Segoe UI, Arial, sans-serif" font-size="12" font-weight="bold">4. UPGRADE #4 — DDC NCO Output Spectrum (2048-pt FFT, 1024-pt Quarter-Wave Linear Interp): Measured SFDR = {sfdr_db:.2f} dBc!</text>')
db_min, db_max = -110.0, 5.0
for db_tick in (0, -25, -50, -75, -100):
    gy = sp_top + sp_h - (db_tick - db_min) / (db_max - db_min) * sp_h
    svg.append(f'<line x1="{ML}" y1="{gy:.1f}" x2="{ML+PW}" y2="{gy:.1f}" stroke="#334155" stroke-dasharray="4,4"/>')
    svg.append(f'<text x="{ML-8}" y="{gy+4:.1f}" text-anchor="end" fill="#94a3b8" font-family="Consolas, monospace" font-size="10">{db_tick} dB</text>')

fft_pts = []
for k in range(N):
    # FFT shift so -fs/2 .. +fs/2
    idx = (k + N // 2) % N
    db = 20.0 * math.log10(max(mags[idx], 1e-12) / max(peak_mag, 1e-12))
    db = max(db_min, min(db_max, db))
    px = ML + (k / (N - 1)) * PW
    py = sp_top + sp_h - (db - db_min) / (db_max - db_min) * sp_h
    fft_pts.append(f"{px:.1f},{py:.1f}")
svg.append(f'<polyline fill="none" stroke="#38bdf8" stroke-width="1.3" points="{" ".join(fft_pts)}"/>')

# Mark -48 dBc (old 256-pt ROM) reference line vs new floor
gy_old = sp_top + sp_h - (-48.0 - db_min) / (db_max - db_min) * sp_h
svg.append(f'<line x1="{ML}" y1="{gy_old:.1f}" x2="{ML+PW}" y2="{gy_old:.1f}" stroke="#ef4444" stroke-width="1.4" stroke-dasharray="6,4"/>')
svg.append(f'<text x="{ML+PW-10}" y="{gy_old-5:.1f}" text-anchor="end" fill="#fca5a5" font-family="Segoe UI, Arial, sans-serif" font-size="10.5" font-weight="bold">Old 256-pt ROM spur level (~ -48 dBc)</text>')

svg.append(f'<text x="{ML+PW/2:.0f}" y="{H-20}" text-anchor="middle" fill="#e2e8f0" font-family="Segoe UI, Arial, sans-serif" font-size="12">Normalized Frequency (-0.5 fs  to  +0.5 fs)</text>')
svg.append("</svg>")

with open(out_svg, "w", encoding="utf-8") as f:
    f.write("\n".join(svg))
print(f"Saved waveform & SFDR screenshot to: {out_svg}")
