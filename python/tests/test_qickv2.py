import os
import sys

# Ensure we only import standalone qickv2, never upstream qick
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

# Optional mock for tqdm on minimal host Python environments
import types
try:
    import tqdm  # noqa: F401
except ModuleNotFoundError:
    fake_tqdm = types.ModuleType("tqdm")
    fake_tqdm_auto = types.ModuleType("tqdm.auto")
    fake_tqdm_auto.tqdm = lambda x, *a, **kw: x
    fake_tqdm.auto = fake_tqdm_auto
    sys.modules["tqdm"] = fake_tqdm
    sys.modules["tqdm.auto"] = fake_tqdm_auto

import qickv2
from qickv2 import QickV2Program, plan_wideband_sweep

assert "qick" not in sys.modules, "ERROR: upstream 'qick' was accidentally imported!"

# 1. Verify 0.10 - 7.50 GHz zero-hole wideband sweep planner (7.86432 GSPS golden plan)
segs = plan_wideband_sweep(0.10, 7.50, duc_bw_ghz=1.6)
print(f"Wideband 0.10 - 7.50 GHz sweep segments ({len(segs)} total):")
for i, s in enumerate(segs):
    print(f"  [{i}] {s.f_start_ghz:.2f} -> {s.f_stop_ghz:.2f} GHz | fs={s.dac_fs_gsps} GSPS | Zone {s.nyquist_zone} | NCO={s.nco_center_ghz:.3f} GHz")

assert abs(segs[0].f_start_ghz - 0.10) < 1e-6
assert abs(segs[-1].f_stop_ghz - 7.50) < 1e-6
for i in range(len(segs) - 1):
    assert abs(segs[i].f_stop_ghz - segs[i + 1].f_start_ghz) < 1e-6, "Gap detected between segments!"
assert any(s.dac_fs_gsps == 9.83040 for s in segs), "Missing 9.8304 GSPS bridge across fs/2=3.932 GHz!"

# 2. Verify QickV2Program inherits AveragerProgramV2 and keeps _initialize / _body API
class DemoExp(QickV2Program):
    def _initialize(self, cfg):
        self.set_readout_mode(ch=0, mode="state", delay=4, length=16, th_01=100000, th_12=280000, fb_en=True)
        self.set_flux_iir(ch=0, tau_cycles=8.0, amp=0.40, dc_offset=500)

    def _body(self, cfg):
        pass

assert hasattr(DemoExp, "_initialize") and hasattr(DemoExp, "_body")
assert hasattr(DemoExp, "set_readout_mode") and hasattr(DemoExp, "set_flux_iir")
import inspect
sig = inspect.signature(QickV2Program.__init__)
for arg in ("final_wait", "reps_innermost", "before_reps", "after_reps"):
    assert arg in sig.parameters, f"Missing AveragerProgramV2 arg: {arg}"

# 3. Verify qick2_drivers.py syntax, bindto tags & new helpers (mock pynq on x86 host)
fake_pynq = types.ModuleType("pynq")
fake_pynq_overlay = types.ModuleType("pynq.overlay")
fake_pynq_overlay.DefaultIP = object
fake_pynq.DefaultIP = object
fake_pynq.overlay = fake_pynq_overlay
sys.modules.setdefault("pynq", fake_pynq)
sys.modules.setdefault("pynq.overlay", fake_pynq_overlay)

from qickv2.drivers.qick2_drivers import QrxMuxPipeline, QtxFluxDrive, QtxXyDrive, QtxRoMuxSweep
assert QrxMuxPipeline.bindto == ['QICK2:QICK2:qick2_rx_pipeline:1.0']
assert QtxFluxDrive.bindto   == ['QICK2:QICK2:qick2_flux_drive:1.0']
assert QtxXyDrive.bindto     == ['QICK2:QICK2:qick2_xy_drive:1.0']
assert QtxRoMuxSweep.bindto  == ['QICK2:QICK2:qick2_ro_mux:1.0']
assert hasattr(QrxMuxPipeline, "step_sweep") and hasattr(QrxMuxPipeline, "read_last_result")

assert "qick" not in sys.modules, "ERROR: upstream 'qick' leaked into sys.modules!"
print("ALL qickv2 STANDALONE PYTHON TESTS PASSED! (0 dependency on upstream qick)")
