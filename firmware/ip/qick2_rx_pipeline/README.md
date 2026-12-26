# `QICK2:QICK2:qick2_rx_pipeline:1.0` — Fixed & Verified Vivado 2023.1 IP

Unified Dual-Mode 4-Tap Readout IP matching `qickv2.drivers.qick2_drivers.QrxMuxPipeline` (`0x00..0x28`).

## Verification Screenshots (Dual-Clock `100 MHz` AXI-Lite / `307.20 MHz` ADC + FFT SFDR)

- **Head-to-Head SFDR Proof (`54.34 dBc → 91.66 dBc`, `+37.32 dB`):** [sfdr_before_after.png](../sfdr_before_after.png) ([SVG](../sfdr_before_after.svg))
- **Mux TX (1/2/8-tone + HW Sweep) & Live TX→RX Loopback:** [mux_tx_rx_verify.png](../mux_tx_rx_verify.png) ([SVG](../mux_tx_rx_verify.svg))
- **Dual-Clock Fixed Pipeline Capture:** [waveform_rx_pipeline_fixed.png](./waveform_rx_pipeline_fixed.png) *(note: top trace window stops at `cyc <= 460` before trigger shot arrives; see `mux_tx_rx_verify.png` Panel 4 for full active loopback pulses).*

## Known v3.1 Review Notes (Before Full-Chip Reuse)
- In `qick2_rx_pipeline`, `s_axis_tvalid` is currently ignored, `trig_i` relies on XDC `set_false_path` rather than a 2-FF synchronizer, and the integration window is capped at `63` clocks.
- Upstream `tProc v2` already supports basic single-threshold Active Reset (`read_and_jump`); Phase 1 uses `v24`'s stock readout chain and defers this 4-Tap IP until `|2⟩` leakage or Soft LLR is required.

## All 4 Verified Upgrades & Fixes (0 Errors)
1. **Rising-edge CDC sweep step (`FIX #1`):** Holding `reg_ctrl[3]=1` for ~31 fast ADC clocks increments frequency **EXACTLY 1 step** (`0x10000000 → 0x11000000 → 0x12000000`).
2. **Atomic toggle-handshake CDC snapshot (`FIX #2`):** `(I, Q, state, soft_llr)` are latched atomically and transferred to `s_axi_aclk` via toggle handshake — zero multi-bit data tearing (`|0⟩: I=10400, llr=-1`, `|1⟩: I=41600, llr=+1`, `|2⟩: I=104000, llr=+5`).
3. **Wired `mode` & `fb_en` gating (`FIX #3`):**
   - `mode=raw`: `Tap A` active (`21`), `Tap B=0`, `Tap C=0`
   - `mode=state, fb_en=0`: `Tap B=1`, `Tap C=0` (prevents accidental Active Reset during calibration!)
   - `mode=state, fb_en=1`: `Tap B=1`, `Tap C=1`
4. **High-SFDR `1024`-pt quarter-wave interpolated DDC (`UPGRADE #4`):** Measured **`90.49 dBc` SFDR** (2048-pt Blackman-Harris FFT on real Vivado `xsim` samples, **+42 dB** better than old 256-pt ROM `~48 dBc`, costing only **+2 DSP48E2** & **0 extra BRAM**).
5. **Clean Verilog-2001 top wrapper (`qick2_rx_pipeline_top.v`):** `ipx::check_integrity` passed with **0 Warnings / 0 Critical Warnings / 0 Errors**!
