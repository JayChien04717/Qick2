"""Checks the step-response fit for the flux pre-distortion. Needs only numpy.   usage: python tests/test_flux_fit.py"""
import importlib.util
import os
import numpy as np

# loaded on its own, so that this also runs where the rest of the package cannot be imported
P = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "qickv2", "flux_predist.py")
spec = importlib.util.spec_from_file_location("flux_predist", P)
F = importlib.util.module_from_spec(spec)
spec.loader.exec_module(F)

LINE = [(-0.05, 0.008), (0.03, 0.06), (-0.02, 1.0), (0.015, 30.0)]       # test case of the plan, section 5.3


def response(line, t):
    return np.ones_like(t) + sum([a * np.exp(-t / tau) for a, tau in line])


def corrected(line, fit, t):
    """Exact step response of the line behind the correction computed from the fit."""
    out = response(line, t)
    for b, tb in F.inverse_poles(fit):
        e = np.exp(-t / tb)
        out += b * e
        for a, ta in line:
            out += a * b * ((tb * np.exp(-t / ta) - ta * e) / (tb - ta) if abs(tb - ta) > 1e-9 * ta else np.exp(-t / ta) * (1 - t / ta))
    return out


def raises(what, f, *a, **kw):
    try:
        f(*a, **kw)
    except ValueError as e:
        assert what in str(e), "wrong message: %s" % e
        return
    raise AssertionError("no error, expected: %s" % what)


rng = np.random.RandomState(0)
check = np.logspace(np.log10(0.005), 2, 400)
for name, line, noise, points, t_max, limit in (
        ("plan line", LINE, 1e-5, 400, 150, 0.002), ("plan line", LINE, 1e-4, 400, 150, 0.02), ("plan line", LINE, 1e-3, 400, 150, 0.2),
        ("two terms", [(0.03, 0.05), (-0.02, 2.0)], 1e-3, 200, 20, 0.1), ("one term", [(0.02, 1.0)], 1e-3, 200, 20, 0.1),
        ("perfect line", [], 1e-3, 200, 20, 0.1)):
    t = np.logspace(np.log10(0.002), np.log10(t_max), points)
    worst = 0
    for _ in range(10):
        r = F.fit_step_response(t, -0.37 * (response(line, t) + noise * rng.randn(points)))
        assert len(r["line"]) == len(line), (name, r)
        assert abs(r["plateau"] + 0.37) < 0.37 * 5 * noise and abs(r["rms"] / noise - 1) < 0.3
        for (a, tau), (sa, st), (a0, tau0) in zip(r["line"], r["sigma"], line):
            assert abs(a - a0) < 6 * sa and abs(tau - tau0) < 6 * st, (name, r)
        worst = max(worst, 100 * np.abs(corrected(line, r["line"], check) - 1).max())
    print("ok  %-12s noise %.3f%% per point: %.4f%% left after the correction (before: %.2f%%)" % (
        name, 100 * noise, worst, 100 * np.abs(response(line, check) - 1).max()))
    assert worst < limit

t = np.linspace(0.004, 40, 5000)
r = F.fit_step_response(t, response(LINE[1:], t) + 1e-4 * rng.randn(len(t)), n=3)
assert len(r["line"]) == 3 and np.allclose([v[1] for v in r["line"]], [v[1] for v in LINE[1:]], rtol=0.1)
print("ok  evenly spaced points, fixed number of terms")
raises("not enough", F.fit_step_response, [1, 2, 3], [1, 1, 1])
raises("must be positive", F.fit_step_response, np.arange(20.0), np.ones(20))
raises("same length", F.fit_step_response, np.arange(1, 21.0), np.ones(19))
raises("zero everywhere", F.fit_step_response, np.arange(1, 21.0), np.zeros(20))
raises("lists of numbers", F.fit_step_response, np.arange(1, 21.0), np.full(20, np.nan))
print("ok  unusable data is refused\nALL PASSED")
