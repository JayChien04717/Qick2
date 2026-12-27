"""Coefficients for the flux pre-distortion hardware (qick2_flux_predist). Needs only numpy.

The flux line is described by its measured step response
    1 + sum_i A_i * exp(-t / tau_i)
and the hardware applies the inverse
    y = x + sum_k B_k * (x - s_k),    s_k = x through a one-pole low-pass with time constant tau_k.

The integer arithmetic matches firmware/ip/qick2_flux_predist/model/flux_predist_model.py bit for bit
(tests/test_flux_1a.py compares the two). Times are in us, like everywhere else in QICK.
"""
import logging
import numpy as np

logger = logging.getLogger(__name__)

LANES = 8           # samples per fabric clock
LOOK = 4            # look-ahead of the state loops, in clocks
CF = 17             # fractional bits of every coefficient (18-bit signed)
EMAX = 15           # largest right shift of the loop gain
FAST_BELOW = 0.02   # us. A slow pole is updated once per clock, which is too coarse below this


def _coef(v, name):
    r = int(round(v * (1 << CF)))
    if not -(1 << CF) <= r < (1 << CF):
        raise ValueError("pre-distortion %s = %g is outside the hardware range of +-1" % (name, v))
    return r


def _block(fs, tau):
    lam = np.exp(-LANES / (fs * tau))
    g, e = 1.0 - lam ** LOOK, 0
    while g * 2 < 1.0 - 2.0 ** -(CF + 1) and e < EMAX:
        g, e = g * 2, e + 1
    m = min(int(round(g * (1 << CF))), (1 << CF) - 1)
    if m < 1 << (CF - 4):
        raise ValueError("a time constant of %g us is too long for the hardware" % tau)
    return dict(la1=_coef(lam / (1 + lam), "coefficient"), la2=_coef(lam ** 2 / (1 + lam ** 2), "coefficient"), g=m, e=e)


def fast_coefs(fs, amp, tau):
    """Pole that is computed exactly on every sample. fs in MHz, tau in us."""
    a = np.exp(-1 / (fs * tau))

    def w(old, new):
        return _coef(a ** new * (1 - a ** old) / (1 - a ** (old + new)), "coefficient")
    c = _block(fs, tau)
    c.update(b=_coef(amp, "amplitude"), w11=w(1, 1), w21=w(2, 1), w22=w(2, 2),
             w4=[w(4, k) for k in (1, 2, 3, 4)], a=[_coef(a ** k, "coefficient") for k in range(1, 9)])
    return c


def slow_coefs(fs, amp, tau):
    """Pole that is computed once per clock and interpolated in between."""
    c = _block(fs, tau)
    c["b"] = _coef(amp, "amplitude")
    return c


def inverse_poles(line):
    """Measured step response [(A, tau), ...] -> pre-distortion terms [(B, tau), ...], shortest tau first."""
    line = [(float(a), float(t)) for a, t in line if a != 0]
    if not line:
        return []
    if any(t <= 0 for _, t in line) or len(set(t for _, t in line)) != len(line):
        raise ValueError("the time constants must be positive and all different")
    p = np.array([1.0 / t for _, t in line])
    den = np.poly(-p)
    num = den.copy()
    for i, (a, _) in enumerate(line):
        num = np.polyadd(num, a * np.polymul([1, 0], np.poly(-np.delete(p, i))))
    out = []
    for z in np.roots(num):
        if abs(np.imag(z)) > 1e-6 * abs(z) or np.real(z) >= 0:
            raise ValueError("this step response has no inverse made of decaying exponentials, check the fit: %s" % (line,))
        z = np.real(z)
        out.append((float(np.polyval(den, z) / np.polyval(np.polyder(num), z) / z), float(-1 / z)))
    return sorted(out, key=lambda v: v[1])


def split_poles(poles, n_fast, n_slow):
    """Decide which pole goes to which kind of hardware pole. Short time constants need a fast one."""
    if len(poles) > n_fast + n_slow:
        raise ValueError("the line has %d time constants, the hardware corrects at most %d" % (len(poles), n_fast + n_slow))
    poles = sorted(poles, key=lambda v: v[1])
    n = max(sum(t < FAST_BELOW for _, t in poles), len(poles) - n_slow)
    if n > n_fast:
        n = n_fast
        logger.warning("only %d fast pole(s) in this firmware: %.1f ns will be corrected less accurately, "
                       "below %.0f ns use a build with more fast poles" % (n_fast, poles[n][1] * 1e3, FAST_BELOW * 1e3))
    return poles[:n], poles[n:]


def max_gain(poles):
    """Largest pulse gain (with no DC bias) whose corrected step still fits into the DAC range."""
    if not poles:
        return 1.0
    t = np.concatenate([[0.0], np.logspace(-4, 5, 2000)])
    return float(1 / max(1.0, (1 + sum(b * np.exp(-t / tau) for b, tau in poles)).max()))


def register_writes(fast, slow, n_fast, n_slow):
    """[(word address, value), ...] for all coefficients. They take effect with the next write to CTRL."""
    bs = sum(c["b"] for c in slow)
    if not -(1 << CF) <= bs < (1 << CF):
        raise ValueError("the slow pre-distortion amplitudes add up to more than +-1")

    def u(v):
        return int(v) & 0x3FFFF
    w = [(6, u(bs))]
    for i in range(n_fast):         # unused poles get amplitude 0
        if i < len(fast):
            c = fast[i]
            v = [c["w11"], c["w21"], c["w22"]] + c["w4"] + c["a"] + [c["la1"], c["la2"], c["g"], c["b"]]
            w += [(16 + 20 * i + k, u(x) | (c["e"] << 20 if k == 17 else 0)) for k, x in enumerate(v)]
        else:
            w.append((16 + 20 * i + 18, 0))
    for i in range(n_slow):
        if i < len(slow):
            c = slow[i]
            v = [c["la1"], c["la2"], c["g"], c["b"]]
            w += [(64 + 4 * i + k, u(x) | (c["e"] << 20 if k == 2 else 0)) for k, x in enumerate(v)]
        else:
            w.append((64 + 4 * i + 3, 0))
    return w
