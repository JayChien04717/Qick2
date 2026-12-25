import csv
import os

csv_path = os.path.join(os.path.dirname(__file__), "sim_work", "sim_waveforms.csv")
out_svg  = os.path.join(os.path.dirname(__file__), "waveform_m1m2_vivado.svg")

rows = []
with open(csv_path, "r") as f:
    for r in csv.DictReader(f):
        rows.append({k: int(v) for k, v in r.items()})

t_ns     = [r["cyc"] * 2.5 for r in rows]
xy_i     = [r["xy_i"] for r in rows]
xy_q     = [r["xy_q"] for r in rows]
xy_act   = [r["xy_active"] for r in rows]
flux_in  = [r["flux_in"] for r in rows]
flux_out = [r["flux_out"] for r in rows]
adc_i    = [r["adc_i"] for r in rows]
fb_event = [r["fb_event"] for r in rows]

W, H = 1120, 760
ML, MR = 80, 30
PW = W - ML - MR
t_min, t_max = t_ns[0], t_ns[-1]

def sx(t):
    return ML + (t - t_min) / max(1e-9, (t_max - t_min)) * PW

def step_points(xs, ys, y_top, y_h, ymin, ymax):
    pts = []
    for i in range(len(xs)):
        x0 = sx(xs[i])
        v = max(ymin, min(ymax, ys[i]))
        y0 = y_top + y_h - (v - ymin) / max(1e-9, (ymax - ymin)) * y_h
        pts.append(f"{x0:.1f},{y0:.1f}")
        if i + 1 < len(xs):
            x1 = sx(xs[i + 1])
            pts.append(f"{x1:.1f},{y0:.1f}")
    return " ".join(pts)

panels = [
    ("1. XY DAC: 0-Cycle Gapless RB + Real-Time DRAG + Virtual-Z + Auto Feedback Pulses",
     60, 140, -28000, 28000,
     [(xy_i, "#38bdf8", "XY I (Gaussian + VZ)"), (xy_q, "#f472b6", "XY Q (Real-Time DRAG + VZ)")]),
    ("2. Flux Z DAC: Ideal Step vs Real-Time Hardware IIR Pre-distortion (+DC Bias)",
     235, 130, -2000, 16000,
     [(flux_in, "#94a3b8", "Ideal Step"), (flux_out, "#fbbf24", "IIR Pre-distorted Output")]),
    ("3. RX ADC Input: Matched Filter Shots (|0>, |1>, |2> Leakage)",
     400, 120, -200, 2200,
     [(adc_i, "#34d399", "ADC Input (|0>, |1>, |2>)")]),
    ("4. Control & Fast Local Feedback (<20 ns Trigger)",
     555, 115, -0.1, 1.35,
     [(xy_act, "#60a5fa", "XY Pulse Active (Gapless)")]),
]

svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">',
    f'<rect width="{W}" height="{H}" fill="#0f172a"/>',
    f'<text x="{W/2:.0f}" y="30" text-anchor="middle" fill="#f8fafc" font-family="Segoe UI, Arial, sans-serif" font-size="16" font-weight="bold">Vivado 2023.1 xsim Verification (ZCU216 400 MHz Core): Gapless RB + DRAG + Flux IIR + 3-State Feedback</text>',
]

for title, y_top, y_h, ymin, ymax, traces in panels:
    svg.append(f'<rect x="{ML}" y="{y_top}" width="{PW}" height="{y_h}" fill="#1e293b" stroke="#475569" stroke-width="1"/>')
    svg.append(f'<text x="{ML+6}" y="{y_top-7}" fill="#e2e8f0" font-family="Segoe UI, Arial, sans-serif" font-size="12" font-weight="bold">{title}</text>')
    # Horizontal zero/mid gridlines
    for frac in (0.0, 0.5, 1.0):
        gy = y_top + y_h * (1.0 - frac)
        val = ymin + (ymax - ymin) * frac
        svg.append(f'<line x1="{ML}" y1="{gy:.1f}" x2="{ML+PW}" y2="{gy:.1f}" stroke="#334155" stroke-dasharray="4,4"/>')
        svg.append(f'<text x="{ML-8}" y="{gy+4:.1f}" text-anchor="end" fill="#94a3b8" font-family="Consolas, monospace" font-size="10">{val:.0f}</text>')
    # Vertical gridlines every 100 ns
    t_tick = 0.0
    while t_tick <= t_max:
        gx = sx(t_tick)
        svg.append(f'<line x1="{gx:.1f}" y1="{y_top}" x2="{gx:.1f}" y2="{y_top+y_h}" stroke="#334155" stroke-dasharray="3,4"/>')
        t_tick += 100.0
    # Traces
    lx = ML + PW - 10
    for idx, (ys, color, label) in enumerate(traces):
        pts = step_points(t_ns, ys, y_top, y_h, ymin, ymax)
        dash = ' stroke-dasharray="5,3"' if color == "#94a3b8" else ""
        svg.append(f'<polyline fill="none" stroke="{color}" stroke-width="1.8"{dash} points="{pts}"/>')
        ly = y_top + 16 + idx * 15
        svg.append(f'<text x="{lx}" y="{ly}" text-anchor="end" fill="{color}" font-family="Segoe UI, Arial, sans-serif" font-size="11" font-weight="bold">{label}</text>')

# Overlay feedback trigger markers on Panel 4
p4_top, p4_h = 555, 115
for i, e in enumerate(fb_event):
    if e in (1, 2):
        gx = sx(t_ns[i])
        col = "#facc15" if e == 1 else "#ef4444"
        lbl = "Active Reset (|1>)" if e == 1 else "LRU (|2> Leakage)"
        svg.append(f'<line x1="{gx:.1f}" y1="{p4_top+5}" x2="{gx:.1f}" y2="{p4_top+p4_h}" stroke="{col}" stroke-width="2.4"/>')
        svg.append(f'<text x="{gx+4:.1f}" y="{p4_top+18}" fill="{col}" font-family="Segoe UI, Arial, sans-serif" font-size="10" font-weight="bold">{lbl}</text>')

# X-axis ticks
t_tick = 0.0
while t_tick <= t_max:
    gx = sx(t_tick)
    svg.append(f'<text x="{gx:.1f}" y="{p4_top+p4_h+18}" text-anchor="middle" fill="#cbd5e1" font-family="Consolas, monospace" font-size="10">{t_tick:.0f} ns</text>')
    t_tick += 100.0
svg.append(f'<text x="{ML+PW/2:.0f}" y="{H-20}" text-anchor="middle" fill="#e2e8f0" font-family="Segoe UI, Arial, sans-serif" font-size="12">Simulation Time (ns) — 400 MHz ZCU216 Fabric Clock (2.5 ns / cycle)</text>')
svg.append("</svg>")

with open(out_svg, "w", encoding="utf-8") as f:
    f.write("\n".join(svg))
print(f"Saved crisp vector waveform screenshot to: {out_svg}")
