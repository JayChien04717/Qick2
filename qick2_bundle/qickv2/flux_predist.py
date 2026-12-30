"""Coefficients for the flux pre-distortion hardware (axis_flux_predist_v1). Needs only numpy.

The flux line is described by its measured step response
    1 + sum_i A_i * exp(-t / tau_i)
and the hardware applies the inverse
    y = x + sum_k B_k * (x - s_k),    s_k = x through a one-pole low-pass with time constant tau_k.

The integer arithmetic matches firmware/ip/axis_flux_predist_v1/model/flux_predist_model.py bit for bit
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


def _project(t, y, x):
    """Best plateau and amplitudes for fixed time constants exp(x). Returns basis, coefficients, residual."""
    m = np.column_stack([np.ones_like(t)] + [np.exp(-t / np.exp(v)) for v in x])
    c = np.linalg.lstsq(m, y, rcond=None)[0]
    return m, c, y - m.dot(c)


def _refine(t, y, x, lo, hi, steps=60):
    """Levenberg-Marquardt on the logarithms of the time constants; the linear parameters are solved exactly."""
    x, mu = np.array(x, float), 1e-3
    r = _project(t, y, x)[2]
    for _ in range(steps):
        jac = np.column_stack([(_project(t, y, x + 1e-5 * e)[2] - r) / 1e-5 for e in np.eye(len(x))])
        a, g = jac.T.dot(jac), jac.T.dot(r)
        while mu < 1e8:
            new = np.clip(x - np.linalg.solve(a + mu * np.diag(np.diag(a) + 1e-30), g), lo, hi)
            rn = _project(t, y, new)[2]
            if rn.dot(rn) < r.dot(r):
                break
            mu *= 10
        else:
            break
        done = r.dot(r) - rn.dot(rn) < 1e-9 * r.dot(r)
        x, r, mu = new, rn, mu / 10
        if done:
            break
    return x, r.dot(r)


def fit_step_response(t, y, n=None, n_max=4):
    """Fit a measured step response with a plateau and up to n_max exponentials.

    Measure with the pre-distortion switched off. The points need not be evenly spaced: about the same number of points
    per decade of time works best, from the shortest time constant that matters to several times the longest one.

    Parameters
    ----------
    t : list of float
        Time after the step in us, all > 0
    y : list of float
        Response in any unit, proportional to the flux and 0 before the step
    n : int, optional
        Number of exponentials. By default as many as the data support: each one must improve the fit clearly (BIC) and
        have an amplitude of at least 4 standard errors.
    n_max : int
        Largest number to try. The hardware corrects 4.

    Returns
    -------
    dict
        line: [(A, tau in us), ...], to be passed to set_flux_predistortion().
        sigma: standard errors of these numbers, assuming independent noise of equal size on every point.
        plateau: response after a long time, in the unit of y.
        rms: rms difference between the data and the fit, relative to the plateau.
    """
    t, y = np.asarray(t, float), np.asarray(y, float)
    if t.shape != y.shape or t.ndim != 1 or not (np.isfinite(t).all() and np.isfinite(y).all()):
        raise ValueError("t and y must be two lists of numbers of the same length")
    tries = range(1, n + 1) if n is not None else range(1, n_max + 1)
    if len(t) < 2 * max(tries) + 4:
        raise ValueError("%d points are not enough to fit %d exponentials" % (len(t), max(tries)))
    if t.min() <= 0 or len(np.unique(t)) < len(t) // 2:
        raise ValueError("the times must be positive, and most of them different")
    scale = np.abs(y).max()
    if scale == 0:
        raise ValueError("the response is zero everywhere")
    lo, hi = np.log(t.min() / 3), np.log(3 * t.max())
    grid = np.linspace(np.log(t.min()), np.log(t.max()), 14)

    def bic(ss, k):
        return len(t) * np.log(max(ss / len(t), (1e-9 * scale) ** 2)) + (2 * k + 1) * np.log(len(t))

    def result(x):
        m, c, r = _project(t, y, x)
        full = np.column_stack([m] + [c[i + 1] * m[:, i + 1] * t / np.exp(v) for i, v in enumerate(x)])     # d/d log(tau)
        cov = np.linalg.pinv(full.T.dot(full)) * r.dot(r) / max(len(t) - full.shape[1], 1)
        se = np.sqrt(np.maximum(np.diag(cov), 0))
        order, k = np.argsort(x), len(x)
        return {'line': [(float(c[i + 1] / c[0]), float(np.exp(x[i]))) for i in order],
                'sigma': [(float(se[i + 1] / abs(c[0])), float(np.exp(x[i]) * se[k + 1 + i])) for i in order],
                'plateau': float(c[0]), 'rms': float(np.sqrt(r.dot(r) / len(t)) / abs(c[0]))}

    m0 = y - y.mean()
    best, best_bic, x = None, bic(m0.dot(m0), 0) - 10, np.zeros(0)
    for k in tries:
        # add one exponential to the best fit so far, from several starting points
        start = sorted((_project(t, y, np.append(x, g))[2] ** 2).sum() for g in grid)[:4]
        fits = [_refine(t, y, np.append(x, g), lo, hi) for g in grid if (_project(t, y, np.append(x, g))[2] ** 2).sum() in start]
        x, ss = min(fits, key=lambda v: v[1])
        r = result(x)
        if n is not None:
            best = r
        elif bic(ss, k) < best_bic - 10 and all(abs(a) > 4 * s for (a, _), (s, _) in zip(r['line'], r['sigma'])):
            best, best_bic = r, bic(ss, k)
    if best is None:
        return {'line': [], 'sigma': [], 'plateau': float(y.mean()), 'rms': float(y.std() / abs(y.mean()))}
    if best['line'][-1][1] > t.max():
        logger.warning("the longest time constant (%.3g us) is longer than the measurement (%.3g us): measure longer"
                       % (best['line'][-1][1], t.max()))
    return best
