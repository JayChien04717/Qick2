"""
QickV2Program: 100% preserves QICK's familiar class / _initialize(self, cfg) / _body(self, cfg)
structure while adding native QICK 2.0 hardware extension methods.
"""
from .asm_v2 import AveragerProgramV2


class QickV2Program(AveragerProgramV2):
    """
    Drop-in replacement for AveragerProgramV2 with QICK 2.0 hardware hooks:
      - set_readout_mode(ch, mode, delay, length, weights, th_01, th_12)
      - set_flux_iir(ch, tau_cycles, amp, dc_offset)
      - config_mux_sweep(ch, f0_words, dfreq_words, gains)
    Users keep writing standard `class MyExp(QickV2Program)` with `_initialize` and `_body`.
    """

    def __init__(self, soccfg, reps, final_delay, initial_delay=1.0, cfg=None):
        self._qick2_rx_cfg = {}
        self._qick2_flux_cfg = {}
        self._qick2_mux_cfg = {}
        super().__init__(soccfg, reps=reps, final_delay=final_delay, initial_delay=initial_delay, cfg=cfg)

    def set_readout_mode(self, ch, mode="boxcar", delay=4, length=16, weights=None, th_01=None, th_12=None, fb_en=False):
        """Record QICK 2.0 4-Tap Readout configuration for channel `ch` (applied before acquire)."""
        self._qick2_rx_cfg[ch] = {
            "mode": mode,
            "delay": delay,
            "length": length,
            "weights": weights,
            "th_01": th_01,
            "th_12": th_12,
            "fb_en": fb_en,
        }

    def set_flux_iir(self, ch, tau_cycles, amp, dc_offset=0, enable=True):
        """Record QICK 2.0 hardware Flux IIR pre-distortion parameters for channel `ch`."""
        self._qick2_flux_cfg[ch] = {
            "tau_cycles": tau_cycles,
            "amp": amp,
            "dc_offset": dc_offset,
            "enable": enable,
        }

    def config_mux_sweep(self, ch, f0_words, dfreq_words, gains, mask=None):
        """Record QICK 2.0 lockstep multi-tone Mux hardware frequency sweep parameters."""
        self._qick2_mux_cfg[ch] = {
            "f0_words": f0_words,
            "dfreq_words": dfreq_words,
            "gains": gains,
            "mask": mask,
        }

    def apply_qick2_hw(self, soc):
        """Push recorded QICK 2.0 AXI-Lite settings to hardware drivers on `soc`."""
        for ch, c in self._qick2_rx_cfg.items():
            drv = getattr(soc, f"qrx_{ch}", None)
            if drv is not None:
                drv.set_mode(mode=c["mode"], delay=c["delay"], length=c["length"], fb_en=c["fb_en"])
                if c["weights"] is not None:
                    drv.load_matched_weights(c["weights"])
                if c["th_01"] is not None and c["th_12"] is not None:
                    drv.set_3state_thresholds(c["th_01"], c["th_12"])

        for ch, c in self._qick2_flux_cfg.items():
            drv = getattr(soc, f"qflux_{ch}", None)
            if drv is not None:
                drv.set_iir(c["tau_cycles"], c["amp"], c["dc_offset"], c["enable"])

        for ch, c in self._qick2_mux_cfg.items():
            drv = getattr(soc, f"qmux_{ch}", None)
            if drv is not None:
                drv.config_tones(c["f0_words"], c["dfreq_words"], c["gains"], c["mask"])

    def acquire(self, soc, *args, **kwargs):
        """Apply QICK 2.0 hardware configs, then execute standard QICK acquire."""
        self.apply_qick2_hw(soc)
        return super().acquire(soc, *args, **kwargs)
