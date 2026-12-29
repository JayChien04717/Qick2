"""Bit-exact reference model of the QICK 2.0 flux pre-distortion datapath.

Every operation is an integer operation that maps 1:1 to the RTL. No floating point is
used after coefficient quantisation, so RTL and model must match on every output bit.

    y[n] = x[n] + sum_i B_i * (x[n] - s_i[n]) + dc
    s_i[n] = a_i * s_i[n-1] + (1 - a_i) * x[n],   a_i = exp(-1 / (fs * tau_i))

Block = 8 samples = 1 fabric clock.
  fast pole : s is computed exactly on every lane.
  slow poles: s is computed once per block and linearly interpolated over the lanes.
All state loops use a 4-block look-ahead, so each loop has 4 pipeline registers.
"""
import numpy as np

LANES = 8
LOOK = 4            # look-ahead, in blocks (= pipeline registers in the state loop)
FS = 1.96608e9      # sample rate at the IP output (RFDC then interpolates by 2)
XF = 4              # fractional bits of x (21-bit signed)
DF = 8              # fractional bits in the averaging network (25-bit signed)
CF = 17             # fractional bits of every coefficient (18-bit signed)
SF = 30             # fractional bits of the 48-bit pole state
QF = 12             # fractional bits kept before slow-pole interpolation
EMAX = 15           # largest right shift of the loop gain

i64 = np.int64


def _coef(v, name):
    r = int(round(v * (1 << CF)))
    if not -(1 << CF) <= r < (1 << CF):
        raise ValueError("%s = %g is outside the 18-bit coefficient range" % (name, v))
    return r


def _loop_gain(lam4, name):
    """(mantissa, shift) with gain = mantissa / 2**(CF + shift), mantissa normalised."""
    g, e = 1.0 - lam4, 0
    while g * 2 < 1.0 - 2.0 ** -(CF + 1) and e < EMAX:
        g, e = g * 2, e + 1
    m = min(int(round(g * (1 << CF))), (1 << CF) - 1)
    if m < 1 << (CF - 4):
        raise ValueError("%s: tau is too long for the state loop" % name)
    return m, e


def _block(tau, name):
    lam = np.exp(-LANES / (FS * tau))
    m, e = _loop_gain(lam ** LOOK, name)
    return dict(la1=_coef(lam / (1 + lam), name), la2=_coef(lam ** 2 / (1 + lam ** 2), name), g=m, e=e)


def fast_coefs(amp, tau):
    a = np.exp(-1 / (FS * tau))
    w = lambda old, new: _coef(a ** new * (1 - a ** old) / (1 - a ** (old + new)), "fast")
    c = _block(tau, "fast")
    c.update(b=_coef(amp, "amp"), w11=w(1, 1), w21=w(2, 1), w22=w(2, 2),
             w4=[w(4, k) for k in (1, 2, 3, 4)], a=[_coef(a ** k, "fast") for k in range(1, 9)])
    return c


def slow_coefs(amp, tau):
    c = _block(tau, "slow")
    c["b"] = _coef(amp, "amp")
    return c


def pulse_sample(env, gain, half):
    """env, gain: signed 16 bit -> x, signed 21 bit with XF fractional bits (round half up)."""
    sh = 15 - XF + (1 if half else 0)
    return (np.asarray(env, i64) * int(gain) + (1 << (sh - 1))) >> sh


def _wmean(new, old, w):
    """new + w * (old - new), round half up. One DSP48E2 with all registers used."""
    return ((new << CF) + (old - new) * w + (1 << (CF - 1))) >> CF


def _dly(v, n):
    return np.concatenate([np.zeros((n,) + v.shape[1:], i64), v])[:len(v)]


def _state(u, c):
    """Look-ahead state loop on block means u (DF fractional bits). Returns S per block (SF bits)."""
    u2 = _wmean(u, _dly(u, 1), c["la1"])
    u4 = _wmean(u2, _dly(u2, 2), c["la2"])
    s = [0] * LOOK
    out = np.empty(len(u), i64)
    up = SF - DF - CF
    for m, v in enumerate(u4.tolist()):
        p = (v - (s[m % LOOK] >> (SF - DF))) * c["g"]
        s[m % LOOK] += (p << up) >> c["e"]
        out[m] = s[m % LOOK]
    return out


def predistort(x, fast, slow, dc=0):
    """x: signed 21-bit integers (XF fractional bits). Returns (y int16, saturated flag per sample)."""
    X = np.asarray(x, i64).reshape(-1, LANES) << (DF - XF)
    acc = X << CF
    for c in fast:
        l1 = X.copy(); l1[:, 1::2] = _wmean(X[:, 1::2], X[:, 0::2], c["w11"])
        l2 = l1.copy()
        for b in (0, 4):
            l2[:, b + 2] = _wmean(l1[:, b + 2], l1[:, b + 1], c["w21"])
            l2[:, b + 3] = _wmean(l1[:, b + 3], l1[:, b + 1], c["w22"])
        l3 = l2.copy()
        for k in range(4):
            l3[:, 4 + k] = _wmean(l2[:, 4 + k], l2[:, 3], c["w4"][k])
        prev = _dly(_state(l3[:, 7], c), 1) >> (SF - DF)
        for j in range(LANES):
            s = _wmean(l3[:, j], prev, c["a"][j])
            acc[:, j] += (X[:, j] - s) * c["b"]
    if slow:
        mean = X.sum(1) >> 3
        bs = sum(c["b"] for c in slow)
        if not -(1 << CF) <= bs < (1 << CF):
            raise ValueError("sum of the slow amplitudes must stay inside +-1")
        q = sum((_state(mean, c) >> (SF - DF)) * c["b"] for c in slow) >> (DF + CF - QF)
        q0 = _dly(q, 1); d = q - q0
        acc += X * bs
    acc >>= DF + CF - (QF + 3)
    if slow:
        for j in range(LANES):
            acc[:, j] -= (q0 << 3) + (j + 1) * d
    f = QF + 3
    acc += int(dc) << f
    r = (acc + (1 << (f - 1))) >> f                                     # round half up ...
    r -= ((acc & ((1 << f) - 1)) == (1 << (f - 1))) & (r & 1)           # ... ties to even
    y = np.clip(r, -32768, 32767)
    return y.ravel().astype(np.int16), (y != r).ravel()


def play(cmds, env, words):
    """Pulse player: list of command dicts -> x, 21-bit integers. env is the envelope memory."""
    out = []
    for c in cmds:
        n = max(1, c["nsamp"])
        idx = (np.arange(n * LANES) + c.get("addr", 0) * LANES) % (words * LANES)
        e = {0: env[idx], 1: np.full(n * LANES, 32766), 2: env[idx], 3: np.zeros(n * LANES, i64)}[c["outsel"]]
        out.append(np.tile(pulse_sample(e, c["gain"], c["outsel"] == 0), c.get("repeat", 1)))
    return np.concatenate(out)


def command_word(c):
    """160-bit command, same fields as sg_translator OUT_TYPE 0."""
    return ((c.get("stdy_zero", 1) << 147) | (int("repeat" in c) << 146) | (c["outsel"] << 144) |
            (c["nsamp"] << 128) | ((c["gain"] & 0xFFFF) << 96) | (c.get("addr", 0) << 64))


def register_writes(fast, slow, dc=0, enable=True, clear=False):
    """(word address, value) pairs; CTRL comes last because it activates everything."""
    u = lambda v: v & 0x3FFFF
    w = [(3, dc & 0xFFFF), (6, u(sum(c["b"] for c in slow)))]
    for i, c in enumerate(fast):
        v = [c["w11"], c["w21"], c["w22"]] + c["w4"] + c["a"] + [c["la1"], c["la2"], c["g"], c["b"]]
        w += [(16 + 20 * i + k, u(x) | (c["e"] << 20 if k == 17 else 0)) for k, x in enumerate(v)]
    for i, c in enumerate(slow):
        v = [c["la1"], c["la2"], c["g"], c["b"]]
        w += [(64 + 4 * i + k, u(x) | (c["e"] << 20 if k == 2 else 0)) for k, x in enumerate(v)]
    return w + [(0, int(enable) | (2 if clear else 0) | 4)]


def inverse_poles(line):
    """Line step response 1 + sum A exp(-t/tau) -> pre-distortion terms (B, tau), fastest first."""
    p = np.array([1.0 / t for _, t in line])
    den = np.poly(-p); num = den.copy()
    for i, (A, _) in enumerate(line):
        num = np.polyadd(num, A * np.polymul([1, 0], np.poly(-np.delete(p, i))))
    out = []
    for z in np.roots(num):
        r = np.polyval(den, z) / np.polyval(np.polyder(num), z)
        out.append((float(np.real(r / z)), float(np.real(-1 / z))))
    return sorted(out, key=lambda v: v[1])


def line_response(y, line):
    """Exact float model of the line, for checking the end-to-end error."""
    out = y.astype(float).copy()
    for A, tau in line:
        a, s = np.exp(-1 / (FS * tau)), 0.0
        lp = np.empty(len(y))
        for i, v in enumerate(y.tolist()):
            s = a * s + (1 - a) * v
            lp[i] = s
        out += A * (y - lp)
    return out
