# `QICK2:QICK2:qick2_rx_pipeline:1.0` — Fixed & Verified Vivado 2023.1 IP

Unified Dual-Mode 4-Tap Readout IP matching `qickv2.drivers.qick2_drivers.QrxMuxPipeline` (`0x00..0x28`).

## Verification Screenshot (Dual-Clock `100 MHz` AXI-Lite / `307.20 MHz` ADC + FFT SFDR)

![Fixed qick2_rx_pipeline Vivado Verification & 90.49 dBc SFDR](./waveform_rx_pipeline_fixed.svg)

## All 4 Verified Upgrades & Fixes (0 Errors)
1. **Rising-edge CDC sweep step (`FIX #1`):** Holding `reg_ctrl[3]=1` for ~31 fast ADC clocks increments frequency **EXACTLY 1 step** (`0x10000000 → 0x11000000 → 0x12000000`).
2. **Atomic toggle-handshake CDC snapshot (`FIX #2`):** `(I, Q, state, soft_llr)` are latched atomically and transferred to `s_axi_aclk` via toggle handshake — zero multi-bit data tearing (`|0⟩: I=10400, llr=-1`, `|1⟩: I=41600, llr=+1`, `|2⟩: I=104000, llr=+5`).
3. **Wired `mode` & `fb_en` gating (`FIX #3`):**
   - `mode=raw`: `Tap A` active (`21`), `Tap B=0`, `Tap C=0`
   - `mode=state, fb_en=0`: `Tap B=1`, `Tap C=0` (prevents accidental Active Reset during calibration!)
   - `mode=state, fb_en=1`: `Tap B=1`, `Tap C=1`
4. **High-SFDR `1024`-pt quarter-wave interpolated DDC (`UPGRADE #4`):** Measured **`90.49 dBc` SFDR** (2048-pt Blackman-Harris FFT on real Vivado `xsim` samples, **+42 dB** better than old 256-pt ROM `~48 dBc`, costing only **+2 DSP48E2** & **0 extra BRAM**).
5. **Clean Verilog-2001 top wrapper (`qick2_rx_pipeline_top.v`):** `ipx::check_integrity` passed with **0 Warnings / 0 Critical Warnings / 0 Errors**!
