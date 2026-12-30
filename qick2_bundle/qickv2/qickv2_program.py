"""
QickV2Program: 100% preserves QICK's familiar class / _initialize(self, cfg) / _body(self, cfg)
structure and ALL AveragerProgramV2 constructor arguments while adding QICK 2.0 hardware hooks.
"""
from .asm_v2 import AveragerProgramV2


class QickV2Program(AveragerProgramV2):
    """
    Drop-in replacement for AveragerProgramV2 with QICK 2.0 hardware hooks:
      - set_readout_mode(ch, mode, delay, length, weights, th_01, th_12, fb_en)
      - set_flux_iir(ch, tau_cycles, amp, dc_offset, enable)
      - config_mux_sweep(ch, f0_words, dfreq_words, gains, mask, auto_scale)
    Users keep writing standard `class MyExp(QickV2Program)` with `_initialize` and `_body`,
    and can pass every standard AveragerProgramV2 argument (final_wait, reps_innermost,
    before_reps, after_reps, etc.).
    """

    def __init__(
        self,
        soccfg,
        reps,
        final_delay,
        final_wait=0,
        initial_delay=1.0,
        reps_innermost=False,
        before_reps=None,
        after_reps=None,
        cfg=None,
        **kwargs,
    ):
        self._qick2_rx_cfg = {}
        self._qick2_flux_cfg = {}
        self._qick2_mux_cfg = {}
        super().__init__(
            soccfg,
            reps=reps,
            final_delay=final_delay,
            final_wait=final_wait,
            initial_delay=initial_delay,
            reps_innermost=reps_innermost,
            before_reps=before_reps,
            after_reps=after_reps,
            cfg=cfg,
            **kwargs,
        )

    @staticmethod
    def _find_driver(soc, aliases, ch):
        """Locate QICK 2.0 SocIp driver regardless of Vivado BD instance naming. It is an error if there is none."""
        for prefix in aliases:
            drv = getattr(soc, f"{prefix}_{ch}", None)
            if drv is not None:
                return drv
        raise RuntimeError("this firmware has no %s_%s, so the setting made for it in the program cannot be applied" % (aliases[-1], ch))

    def set_readout_mode(
        self,
        ch,
        mode="boxcar",
        delay=4,
        length=16,
        weights=None,
        th_01=None,
        th_12=None,
        fb_en=False,
        ddc_bypass=False,
    ):
        """Record QICK 2.0 4-Tap Readout configuration for channel `ch` (applied before acquire)."""
        self._qick2_rx_cfg[ch] = {
            "mode": mode,
            "delay": delay,
            "length": length,
            "weights": weights,
            "th_01": th_01,
            "th_12": th_12,
            "fb_en": fb_en,
            "ddc_bypass": ddc_bypass,
        }

    def set_flux_iir(self, ch, tau_cycles, amp, dc_offset=0, enable=True):
        """Record the settings of the retired qick2_flux_drive IP for channel `ch`.
        For axis_flux_predist_v1 (qick2_216_1a and later) use QickSoc.set_flux_predistortion() and set_flux_dc() instead."""
        self._qick2_flux_cfg[ch] = {
            "tau_cycles": tau_cycles,
            "amp": amp,
            "dc_offset": dc_offset,
            "enable": enable,
        }

    def config_mux_sweep(self, ch, f0_words, dfreq_words, gains, mask=None, auto_scale=False):
        """Record QICK 2.0 lockstep 1/2/8-tone Mux hardware frequency sweep parameters."""
        self._qick2_mux_cfg[ch] = {
            "f0_words": f0_words,
            "dfreq_words": dfreq_words,
            "gains": gains,
            "mask": mask,
            "auto_scale": auto_scale,
        }

    def apply_qick2_hw(self, soc):
        """Push recorded QICK 2.0 AXI-Lite settings to hardware drivers on `soc`."""
        for ch, c in self._qick2_rx_cfg.items():
            drv = self._find_driver(soc, ("qrx", "qick2_rx_pipeline"), ch)
            drv.set_mode(
                mode=c["mode"],
                delay=c["delay"],
                length=c["length"],
                ddc_bypass=c["ddc_bypass"],
                fb_en=c["fb_en"],
            )
            if c["weights"] is not None:
                drv.load_matched_weights(c["weights"])
            if c["th_01"] is not None and c["th_12"] is not None:
                drv.set_3state_thresholds(c["th_01"], c["th_12"])

        for ch, c in self._qick2_flux_cfg.items():
            drv = self._find_driver(soc, ("qflux", "qick2_flux_drive"), ch)
            drv.set_iir(c["tau_cycles"], c["amp"], c["dc_offset"], c["enable"])

        for ch, c in self._qick2_mux_cfg.items():
            drv = self._find_driver(soc, ("qmux", "qick2_ro_mux"), ch)
            drv.config_tones(
                c["f0_words"],
                c["dfreq_words"],
                c["gains"],
                mask=c["mask"],
                auto_scale=c["auto_scale"],
            )

    def acquire(self, soc, *args, **kwargs):
        """Apply QICK 2.0 hardware configs, then execute standard QICK acquire."""
        self.apply_qick2_hw(soc)
        return super().acquire(soc, *args, **kwargs)
