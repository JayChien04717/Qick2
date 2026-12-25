"""
QICK 2.0 Python Usage Demo (Standalone `qickv2` — Zero `import qick`!)

Shows BOTH:
  1. Standard QICK-style `class MyExp(QickV2Program)` with `_initialize` / `_body`
     (including `final_wait`, `reps_innermost`, QICK 2.0 4-Tap Readout, Flux IIR, 1/2/8-tone Mux)
  2. Wideband 0.10 - 7.50 GHz sweep planner (Option B: 16 DACs @ 245.76 MHz, ADC @ 307.20 MHz)

Runs directly on ANY PC without a ZCU216 board by passing `--dry-run` (default)!
On a real ZCU216 board, pass `--bit qick2_216_p1.bit` to execute on hardware.
"""
import argparse
import os
import sys
import numpy as np

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from qickv2 import QickV2Program, plan_wideband_sweep


class Qick2ReadoutAndFluxDemo(QickV2Program):
    """
    Identical `class / _initialize / _body` workflow as original QICK AveragerProgramV2!
    Add QICK 2.0 hardware hooks cleanly inside `_initialize`.
    """

    def _initialize(self, cfg):
        # 1. Standard QICK declarations (unchanged!)
        self.declare_gen(ch=cfg["xy_ch"], nqz=2)
        self.declare_gen(ch=cfg["ro_mux_ch"], nqz=2)
        self.declare_readout(ch=cfg["ro_ch"], length=cfg["ro_len"])

        # 2. [NEW QICK 2.0] Choose 1, 2, or 8 simultaneous readout tones (no .bit re-flash!)
        self.config_mux_sweep(
            ch=cfg["ro_mux_ch"],
            f0_words=cfg["mux_f0_words"],
            dfreq_words=cfg["mux_df_words"],
            gains=cfg["mux_gains"],
            mask=cfg["mux_mask"],          # e.g. 0b0000_0001 (1 tone), 0b0000_0011 (2), 0b1111_1111 (8)
            auto_scale=True,               # Auto 1/N scaling prevents clipping in 8-tone mode
        )

        # 3. [NEW QICK 2.0] Real-time hardware Flux IIR pre-distortion + DC bias
        self.set_flux_iir(
            ch=cfg["flux_ch"],
            tau_cycles=cfg["flux_tau_cycles"],
            amp=cfg["flux_iir_amp"],
            dc_offset=cfg["flux_dc_lsb"],
            enable=True,
        )

        # 4. [NEW QICK 2.0] Single-bitstream 4-Tap Readout progression:
        #    mode = "raw"     -> Tap A only (TOF alignment)
        #    mode = "boxcar"  -> Tap A + Tap B (weights auto-set to 1+0j)
        #    mode = "matched" -> Tap A + Tap B (custom complex Matched Filter weights)
        #    mode = "state"   -> Tap A + Tap B + Tap C (|0>, |1>, |2> Leakage + 4b Soft LLR)
        self.set_readout_mode(
            ch=cfg["ro_ch"],
            mode=cfg["ro_mode"],
            delay=cfg["win_delay"],
            length=cfg["win_len"],
            weights=cfg.get("matched_weights"),
            th_01=cfg.get("th_01"),
            th_12=cfg.get("th_12"),
            fb_en=cfg.get("fb_en", False),
        )

        self.add_gauss(ch=cfg["xy_ch"], name="pi_pulse", sigma=cfg["sigma"], length=cfg["pulse_len"])
        self.add_loop("shots", cfg["reps"])

    def _body(self, cfg):
        # Standard QICK _body!
        self.pulse(ch=cfg["xy_ch"], name="pi_pulse", t=0)
        self.trigger(ros=[cfg["ro_ch"]], t=0)


class _MockRegIP:
    """Tiny offline mock so you can inspect every AXI-Lite register write on a laptop."""

    def __init__(self, name):
        self.name = name
        self.log = []

    def set_mode(self, **kw):
        self.log.append(("set_mode", kw))

    def load_matched_weights(self, w):
        self.log.append(("load_matched_weights", f"len={len(w)}, peak={np.max(np.abs(w)):.2f}"))

    def set_3state_thresholds(self, th01, th12):
        self.log.append(("set_3state_thresholds", (th01, th12)))

    def set_iir(self, tau, amp, dc, en):
        self.log.append(("set_iir", f"tau={tau}, amp={amp}, dc={dc}, en={en}"))

    def config_tones(self, f0, df, gains, mask=None, auto_scale=False):
        self.log.append(("config_tones", f"n={len(f0)}, mask=0b{mask:08b}, auto_scale={auto_scale}"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--bit", default=None, help="Real ZCU216 bitfile path (omit for offline dry-run)")
    args = parser.parse_args()

    # Build a realistic Option B config (8 Flux, 7 XY, 1x 1/2/8-tone Mux @ 245.76 MHz; ADC @ 307.20 MHz)
    matched_w = np.exp(-0.5 * ((np.arange(16) - 7.5) / 3.5) ** 2).astype(np.complex64)
    cfg = {
        "xy_ch": 0,
        "flux_ch": 0,
        "ro_mux_ch": 0,
        "ro_ch": 0,
        "ro_len": 16,
        "sigma": 0.02,
        "pulse_len": 0.1,
        "reps": 1000,
        # Mux tones: choose 1 (0x01), 2 (0x03), or all 8 (0xFF) at runtime!
        "mux_f0_words": [0x0800_0000 + k * 0x0500_0000 for k in range(8)],
        "mux_df_words": [0x0040_0000] * 8,
        "mux_gains": [28000] * 8,
        "mux_mask": 0b0000_0011,  # 2-tone demo (switch to 0x01 or 0xFF anytime!)
        # Flux IIR
        "flux_tau_cycles": 8.0,
        "flux_iir_amp": 0.40,
        "flux_dc_lsb": 500,
        # 4-Tap RX
        "ro_mode": "state",
        "win_delay": 6,
        "win_len": 16,
        "matched_weights": matched_w,
        "th_01": 100000,
        "th_12": 280000,
        "fb_en": True,
    }

    print("=== 1. Wideband 0.10 - 7.50 GHz Relay Sweep Plan (Option B: 7.86432 GSPS) ===")
    for i, seg in enumerate(plan_wideband_sweep(0.10, 7.50, duc_bw_ghz=1.6)):
        print(f"  [{i}] {seg.f_start_ghz:.2f} -> {seg.f_stop_ghz:.2f} GHz | fs={seg.dac_fs_gsps} GSPS | Zone {seg.nyquist_zone} | NCO={seg.nco_center_ghz:.3f} GHz")

    if args.bit is None:
        print("\n=== 2. Offline Dry-Run: QickV2Program Hardware Hook Calls ===")
        # Bypass AveragerProgramV2.compile() when no real soccfg is attached
        prog = object.__new__(Qick2ReadoutAndFluxDemo)
        prog._qick2_rx_cfg, prog._qick2_flux_cfg, prog._qick2_mux_cfg = {}, {}, {}
        prog.set_readout_mode(
            ch=cfg["ro_ch"], mode=cfg["ro_mode"], delay=cfg["win_delay"], length=cfg["win_len"],
            weights=cfg["matched_weights"], th_01=cfg["th_01"], th_12=cfg["th_12"], fb_en=cfg["fb_en"],
        )
        prog.set_flux_iir(ch=cfg["flux_ch"], tau_cycles=cfg["flux_tau_cycles"], amp=cfg["flux_iir_amp"], dc_offset=cfg["flux_dc_lsb"])
        prog.config_mux_sweep(ch=cfg["ro_mux_ch"], f0_words=cfg["mux_f0_words"], dfreq_words=cfg["mux_df_words"], gains=cfg["mux_gains"], mask=cfg["mux_mask"], auto_scale=True)

        class _MockSoc:
            qrx_0 = _MockRegIP("qrx_0")
            qflux_0 = _MockRegIP("qflux_0")
            qmux_0 = _MockRegIP("qmux_0")

        soc = _MockSoc()
        prog.apply_qick2_hw(soc)
        for drv in (soc.qrx_0, soc.qflux_0, soc.qmux_0):
            print(f"  {drv.name}:")
            for entry in drv.log:
                print(f"    -> {entry[0]}({entry[1]})")
        print("\nTip: On ZCU216 hardware, run: python demo_qickv2_usage.py --bit qick2_216_p1.bit")
    else:
        from qickv2 import QickSoc

        soc = QickSoc(args.bit)
        prog = Qick2ReadoutAndFluxDemo(
            soc,
            reps=cfg["reps"],
            final_delay=10.0,
            final_wait=0.0,
            reps_innermost=False,  # Forwarded cleanly to AveragerProgramV2!
            cfg=cfg,
        )
        iq_list = prog.acquire(soc, soft_avgs=1)
        print("Acquired shape:", [np.shape(x) for x in iq_list])
        if hasattr(soc, "qrx_0"):
            print("Last atomic snapshot (I, Q, state, soft_llr):", soc.qrx_0.read_last_result())


if __name__ == "__main__":
    main()
