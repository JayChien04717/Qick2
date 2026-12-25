# QICK 2.0 Architecture & Engineering Design Plan (ZCU216 RFSoC)

**Status:** Draft for Peer / Architecture Review  
**Target Platform:** AMD/Xilinx ZCU216 (`xczu49dr-ffvf1760-2-e`, Gen 3 RFSoC)  
**Toolchain:** Vivado 2023.1 + PYNQ / QICK-Compatible Python Stack  

---

## 1. Executive Summary & System Requirements

This document specifies the architecture and phased implementation plan for **QICK 2.0**, a next-generation superconducting quantum control and readout stack built on the ZCU216 Gen 3 RFSoC. While building upon the proven open-source foundations of **QICK (`openquantumhardware/qick`, `SchusterLab/qick`)** and drawing lessons from distributed architectures like **LBNL QubiC 2.0**, QICK 2.0 re-architects the FPGA data plane, clock tree, and compiler IR to meet modern (2026–2030) superconducting processor demands:

1. **Maximum Analog Channel Density (16/16 Physical DACs Active):**
   - **1 × Multi-Tone Readout Mux DAC** (8–16 simultaneous readout tones with dynamic envelopes for fast cavity depletion / CLEAR pulses).
   - **7 or 8 × Qubit RF (XY) Drive DACs** (**direct mixer-free RF synthesis up to 9.5 GHz**).
   - **8 or 7 × Qubit Fast Flux (Z) DACs** (**true DC-coupled baseband to >1.4 GHz** with real-time hardware IIR pre-distortion).
2. **100% Mixer-Free Direct-RF TX & RX:**
   - Direct 2nd/3rd Nyquist RF-DAC output up to **9.5 GHz** without external IQ mixers or LOs.
   - Direct higher-Nyquist undersampling RF-ADC readout at **~7 GHz** (e.g., 6th Nyquist zone @ `2.4576 GSPS`) without external analog down-conversion mixers.
3. **Single-Bitstream Multi-Mode Readout (Spectroscopy, Calibration & QEC):**
   - **Dual-Mode RX Front-End:** Combines **1–2 Wideband Dynamic-Frequency Sweep DDC lanes (`dyn_ddc`, like QICK `dyn_readout`)** for continuous, bin-edge-free hardware frequency sweeps across the full `1.2288 GHz` ADC Nyquist zone (resonator/qubit spectroscopy, punchout, 2D flux maps) **AND** **8–16 simultaneous PFB + fine-dynamic-NCO Mux lanes** for parallel multi-qubit tune-up and QEC.
   - Seamless register-controlled switching across **Raw/Decimated TOF Trace (`Tap A`)** $\rightarrow$ **Boxcar Integration Window (`Tap B`, weights=1)** $\rightarrow$ **Complex Matched Filter (`Tap B`, optimal weights)** $\rightarrow$ **3-State (`|0⟩`, `|1⟩`, `|2⟩` Leakage) + 4-bit Soft LLR Discriminator (`Tap C/D`)** without re-flashing `.bit`.
4. **0-Cycle Gapless Long RB & Fast Mid-Circuit Feedback:**
   - Look-ahead FWFT Command FIFOs for **0-cycle gapless** pulse-to-pulse transitions, hardware **Virtual-Z** + real-time **DRAG**, Ping-Pong PMEM streaming for multi-thousand-gate Randomized Benchmarking (RB), and **`< 200 ns` total loop latency** (`< 20 ns` digital routing) for Active Reset and `|2⟩` Leakage Reduction Units (LRU).
5. **Scalability to Multi-Board Sync & Real-Time GPU QEC Decoding:**
   - Deterministic multi-board phase synchronization (`< 20 ps` via RFDC MTS) + 25G SFP28/GTY bare-metal mesh + 100G RoCEv2 / PCIe **GPUDirect RDMA** zero-copy streaming into Persistent CUDA Kernels (`~1 μs` QEC cycle budget).

---

## 2. Architectural Audit: Why Evolve Beyond Stock QICK v2?

Inspection of the baseline ZCU216 design (`qick_tprocv2_216_standard/bd_2023-1.tcl`) highlights four structural bottlenecks when scaling channel count, frequency, and QEC capabilities:

| Bottleneck in Stock QICK v2 | Root Cause | QICK 2.0 Architectural Fix |
|---|---|---|
| **`599.04 MHz` Timing Wall & CDC Sprawl** | `DAC Tile 0` runs `9.58464 GSPS` @ `1x` real mode (`599.04 MHz` fabric clock), asynchronous to `Tiles 1–3` (`430.08 MHz`), requiring `axis_cdcsync` and heavy `register_slice` pipelining. | **Unified `307.20 MHz` (`4:2:1`) Synchronous Clock Tree** across all 16 DACs and ADCs using Gen3 RFDC hard DUCs (`9.8304 / 4.9152 / 2.4576 GSPS`). Zero inter-DAC CDCs. |
| **Interface Fragmentation (18× `sg_translator`)** | Legacy generators (`v6`, `int4`, `mixmux8`) and readouts expect incompatible command words. | **Unified 128-bit AXIS Command Packet** natively consumed by all TX/RX IPs (`0` translators). |
| **Fragmented RX & Buffer Switch Maze** | Separate `pfb_readout`, `dyn_readout`, `avg_buffer`, `mr_buffer_et`, `ddr4` wired via dozens of `axis_switch` / `broadcaster` blocks; lacks integrated 3-state leakage + Soft LLR output. | **Unified 4-Tap `qrx_mux_pipeline` + `qrx_capture_hub`** handling TOF, Boxcar, Matched Filter, 3-State (`\|0⟩/\|1⟩/\|2⟩`), and Soft LLR in one linear pipeline. |
| **Missing Cryogenic Flux & QEC Acceleration** | Flux distortion must be pre-computed in Python (breaks under dynamic branching/feedback); no native syndrome packer or low-latency GPU bridge. | **Hardware Look-Ahead Parallel IIR Flux Pre-distortion IP** + **Pauli Frame Tracker** + **GTY / GPUDirect RDMA QEC Bridge**. |

---

## 3. ZCU216 16-DAC Allocation & Direct-RF Clock/Frequency Plan

### 3.1 The `4 : 2 : 1` Unified `307.20 MHz` Clock Tree

Using the onboard CLK104 `245.76 MHz` low-jitter reference, all 4 DAC tiles and readout ADC tiles lock to an integer `4 : 2 : 1` sampling hierarchy that converges to a **single `307.20 MHz` (`3.255 ns`) FPGA fabric clock**:

```mermaid
flowchart LR
    REF["CLK104 Reference<br/>245.76 MHz + SYSREF<br/>(RFDC MTS < 20 ps)"]
    DAC_RF["RF XY & Readout Mux Tiles (8 DACs)<br/>fs = 9.8304 GSPS (x40)<br/>Gen3 Mix-Mode (2nd Nyquist) + Hard NCO"]
    DAC_3RD["Optional 9.5 GHz Sweet-Spot Tile<br/>fs = 7.86432 GSPS (x32)<br/>3rd Nyquist (8.2–11.4 GHz) + 8x DUC"]
    DAC_FLUX["Fast Flux DC Tiles (8 DACs)<br/>fs = 4.9152 GSPS (x20)<br/>Mixer Bypass (True DC ~ 2 GHz)"]
    ADC_RO["Readout ADC Tile (ADC2)<br/>fs = 2.4576 GSPS (x10)<br/>6th Nyquist Direct Undersampling (6.14–7.37 GHz)"]
    FAB["Unified FPGA Fabric Domain<br/>307.20 MHz (Zero Inter-Tile CDC)"]

    REF --> DAC_RF & DAC_FLUX & ADC_RO
    REF -.-> DAC_3RD
    DAC_RF -->|"8x DUC (4 IQ/clk, 128b)<br/>or 4x DUC (8 IQ/clk, 256b)"| FAB
    DAC_FLUX -->|"1x (16 real/clk, 256b)<br/>or 2x (8 real/clk, 128b)"| FAB
    ADC_RO -->|"8 real or 4 IQ/clk"| FAB
```

### 3.2 Direct-RF Physics & Analog Front-End Rules (Up to 9.5 GHz TX & 7 GHz Mixer-Free RX)

1. **Direct 7 GHz Mux Readout (TX + RX, Zero Analog Mixers):**
   - **TX (`1 DAC`):** At $f_s = 9.8304\text{ GSPS}$ in Gen3 `Mix-Mode`, `7.0 GHz` ($0.71 f_s$) sits near the peak of the 2nd-Nyquist analog $\text{sinc}$ envelope. With `4x` Hard DUC (`2.4576 GComplex/s` input = `~2.0 GHz` usable instantaneous bandwidth), 8–16 readout tones are synthesized in baseband at `307.20 MHz` and up-converted by the RFDC Hard NCO for free (**0 FPGA DSPs** for carrier mixing).
   - **RX (`ADC20 @ 2.4576 GSPS`):** Although the 5G telecom datasheet table lists 6.0 GHz, the `xczu49dr` Gen 3 ADC track-and-hold switch exhibits smooth roll-off (~6–10 dB at 7 GHz), easily compensated by the fridge TWPA/HEMT + room-temp LNA chain (+60–75 dB). `7.0 GHz` resides cleanly in the **6th Nyquist Zone (`6.144 – 7.373 GHz`)**, folding directly to `372.8 MHz` digital IF.
   - *Design Rule:* All multiplexed resonators on one feedline must lie within a single `1.2288 GHz` ADC Nyquist zone (e.g., `6.20 – 7.30 GHz`) protected by an external `6.2–7.3 GHz` analog bandpass filter.
2. **Direct Qubit RF Drive up to `9.5 GHz` (`7 or 8 DACs`):**
   - **5.0 – 9.34 GHz:** Directly covered by `9.8304 GSPS` Gen3 `Mix-Mode` + Hard DUC (`0.95 f_s = 9.34 GHz` digital DUC passband edge).
   - **9.35 – 9.50 GHz:** Above `0.95 f_s`, the internal DUC half-band filter rolls off and the 3rd-Nyquist image (`10.16 GHz`) approaches within `660 MHz`. For channels requiring full power at `9.35 – 9.50 GHz` without external mixers, configuring that 4-DAC Tile to **`7.86432 GSPS` (`245.76 MHz × 32`) in the 3rd Nyquist Zone (`8.2 – 11.4 GHz`)** places `9.5 GHz` dead-center in the digital passband (>1.6 GHz image separation) with an easy `245.76 MHz` (8x DUC) fabric clock, requiring only an external `8–10 GHz` BPF + LNA.
   - *Balun Warning:* Stock XM655 board baluns roll off steeply above ~8 GHz; channels operating at `8.0 – 9.5 GHz` must route via the raw Carlisle differential header to external **6–12 GHz wideband baluns** (e.g., Marki `BAL-0010`).
3. **16-DAC Channel Split Options:**
   - **Option A (`8 RF XY + 7 Fast Flux + 1 Readout Mux = 16 DACs`):** Full 8-qubit XY control on Tiles 2–3; 7 DC Flux on Tile 0 + `DAC10..12`; 1 Readout Mux on `DAC13`.
   - **Option B (`7 RF XY + 8 Fast Flux + 1 Readout Mux = 16 DACs`):** Cleanest physical tile separation — Tiles 0–1 (8 DACs) purely DC-coupled Fast Flux; Tiles 2–3 (8 DACs) purely AC-coupled Microwave RF.

---

## 4. Custom IP Catalog & Micro-Architecture

All data-plane IPs consume a **Unified 128-bit Command Packet** (`t_start[31:0]`, `length[15:0]`, `gain[15:0]`, `phase[15:0]`, `freq_or_beta[15:0]`, `env_addr[15:0]`, `flags[15:0]`) and operate as **Super-Sample Rate (SSR)** vectorized engines at `307.20 MHz`:

```mermaid
flowchart TB
    subgraph CTRL["Control & Timing Plane"]
        SYNC["1. qctrl_sync_hub<br/>64b t_global + MTS SYSREF"]
        SEQ["2. qctrl_local_seq<br/>Tile-Local Sequencer + Ping-Pong PMEM<br/>+ HW Sweep + Pauli Frame"]
        FBR["3. qctrl_feedback_router<br/><20 ns Local & GTY State Switch"]
        SYNC --> SEQ
        FBR --> SEQ
    end

    subgraph TX["SSR Vectorized TX Plane (16 DACs @ 307.2 MHz)"]
        XY["4. qtx_xy_drive (x7..8)<br/>FWFT Gapless FIFO + 4-Lane Envelope<br/>+ Real-Time DRAG + CORDIC Virtual-Z"]
        FLUX["5. qtx_flux_drive (x8..7)<br/>Dynamic DC + 8/16-Lane Parallel<br/>State-Space IIR Pre-distortion"]
        MUX["6. qtx_ro_mux (x1)<br/>8–16 Tone Dynamic Mux + CLEAR Envelope"]
    end

    subgraph RX["Unified 4-Tap RX Plane (307.2 MHz)"]
        PIPE["7. qrx_mux_pipeline (2x Dyn-DDC + 8..16x PFB)<br/>Wideband Dyn Sweep / PFB Mux → Tap A (Raw TOF)<br/>→ Stage 2 Weighted Window / Tap B (IQ)<br/>→ Stage 3 3-State (|0>/|1>/|2>) + 4b Soft LLR"]
        CAP["8. qrx_capture_hub<br/>Packetized AXI-DMA / DDR4 Ring Buffer"]
        PIPE -->|"Tap A / Tap B"| CAP
        PIPE -->|"Tap C (<20 ns)"| FBR
    end

    subgraph SCALE["Multi-Board & QEC-GPU Plane (Phase 3–4)"]
        GTY["9. qlink_gty_mesh<br/>25G SFP28 Fixed-Latency Bare Link"]
        QEC["10. qec_stream_bridge (Hub FPGA)<br/>Round Aligner + XOR Events +<br/>100G RoCEv2 GPUDirect RDMA → GPU"]
    end

    SEQ -->|"128-bit Unified Cmd"| XY & FLUX & MUX
    PIPE -->|"Tap D"| GTY
    FBR <--> GTY
    GTY <--> QEC
```

### Key Micro-Architectural Highlights
- **SSR Look-Ahead Parallel IIR for Fast Flux (`qtx_flux_drive`):** Because 8 (or 16) real samples arrive every `307.20 MHz` clock, a serial recursion $s[n] = \alpha s[n-1] + (1-\alpha)x[n]$ cannot execute 8 times in `3.25 ns`. We unroll the state update via **Block State-Space Look-Ahead** ($s[n+8] = \alpha^8 s[n] + \sum_{k=0}^{7} \alpha^{7-k}(1-\alpha)x[n+k]$), computing all 8 pre-distorted samples in parallel in 1 pipelined clock per exponential pole.
- **4-Tap Calibration-to-QEC Readout + Lockstep Dynamic Frequency Sweep (`qrx_mux_pipeline`):**
  - *Wideband Hardware Frequency Sweep (`dyn_ddc`, 1–2 lanes):* Directly consumes per-shot 32-bit frequency + phase updates from the **Unified 128-bit Command Bus** (`qctrl_local_seq` Hardware Sweep Loop) on the full `2.4576 GSPS` ADC stream. Enables ultra-fast, zero-Python-overhead continuous sweeps across the entire `1.2288 GHz` Nyquist zone (resonator spectroscopy, punchout, 2D flux-vs-frequency maps) with **zero PFB bin-edge artifacts**, stepping in lockstep with TX frequency.
  - *Parallel Multi-Tone Hardware Frequency Sweep (`qtx_ro_mux` + `pfb_mux` in Lockstep):* Both the 8–16 tone `qtx_ro_mux` TX NCOs and the 8–16 oversampled-PFB RX fine-DDC NCOs include per-tone `f0[k]` + `dfreq[k]` hardware step accumulators (`freq[k] <= freq[k] + dfreq[k]` on every `STEP_SWEEP` pulse, costing < 0.2% LUTs and 0 extra DSPs). This unlocks two **8×–16× faster** hardware-swept calibration modes with zero Python overhead:
    1. **Parallel Local Tune-Up Sweep:** Simultaneously sweep all 8–16 resonators across their local `±50–100 MHz` windows (parallel spectroscopy, punchout, dispersive-shift, and flux-map calibration).
    2. **Parallel Segmented Full-Band Blind Sweep:** Assign each of the 8–16 tones to cover one adjacent oversampled PFB sub-band (e.g., `153.6 MHz` per tone), scanning the entire `1.2288 GHz` Nyquist window in parallel **8×–16× faster** than single-tone sweeping!
  - *Pre-calibration:* `Tap A` streams raw decimated waveforms for TOF alignment; `Stage 2` weights initialized to `1 + 0j` act as a programmable Boxcar integrator (`Tap B`).
  - *Post-calibration:* Loading optimal complex weights $w[k] \propto (\mu_1[k]-\mu_0[k])^* / \sigma^2$ converts `Stage 2` into a zero-dead-time hardware **Matched Filter**.
  - *Mid-Circuit & QEC:* `Stage 3` classifies **`|0⟩`, `|1⟩`, and `|2⟩` (Leakage)** for instant local Active Reset / LRU via `Tap C`, while emitting **4-bit Soft LLR confidence** via `Tap D` to boost QEC decoder thresholds.

---

## 5. ZCU216 Resource Budget & Prototype Verification Results

### 5.1 Full-Chip 16-DAC + 16-Ch Mux RX Resource Estimate (`xczu49dr`)

| Subsystem | Instances | DSP48E2 | BRAM36 | Est. LUTs |
|---|---|---|---|---|
| `qtx_xy_drive` (4-lane complex + DRAG + VZ) | 8 | ~128 | 16 | ~18k |
| `qtx_flux_drive` (8-lane SSR + 2-pole Parallel IIR) | 8 | ~384 | 16 | ~24k |
| `qtx_ro_mux` (16-tone dynamic mux, 4-lane complex) | 1 | ~256 | 16 | ~14k |
| `2× Dyn-DDC + PFB + 16× qrx_mux_pipeline + Capture Hub` | 1 (2 Dyn + 16 Mux) | ~264 | 26 | ~26k |
| Control Core + PS/AXI/DMA/RFDC Infrastructure Shell | 1 | ~40 | 64 | ~35k |
| **Estimated Full-Chip Total** | **16 DAC + 18 RX** | **~1,072 / 4,272 (25.1%)** | **~138 / 1,080 (12.8%)** | **~117k / 425k (27.5%)** |

All metrics sit comfortably below the **30% mark** (vs. the 70% congestion ceiling), guaranteeing fast Place & Route (~30–45 min) and generous headroom at `307.20 MHz`.

### 5.2 Completed Vivado 2023.1 Single-Lane Core Verification (`m1m2_zcu216_core/`)

A functional SystemVerilog prototype integrating the **128-bit Command Bus**, **0-Cycle Gapless FWFT FIFO + Gaussian BRAM + Real-Time DRAG + Virtual-Z**, **Real-Time Flux IIR Pre-distortion**, **Matched Filter + 3-State/Soft-LLR Readout**, and **`< 20 ns` Auto Active-Reset/LRU Feedback** has already been verified in **Vivado 2023.1 `xsim`** and synthesized on **`xczu49dr-ffvf1760-2-e`**:

- **Simulation (`xsim`):** 0 errors across 48/48 contiguous 0-gap RB cycles, Flux IIR step overshoot compensation, and 3-state (`|0⟩`/`|1⟩`/`|2⟩`) auto-feedback triggers.
- **ZCU216 OOC Synthesis (`xczu49dr-2`):** **0 Errors, 0 Critical Warnings, 0 Latches** — `626 LUTs (0.15%)`, `328 FFs (0.04%)`, `9 DSP48E2 (0.21%)`, `0.5 BRAM36 (0.05%)`, `WHS = +0.049 ns`.

![Verified Vivado 2023.1 Prototype Waveforms](./m1m2_zcu216_core/waveform_m1m2_vivado.svg)

---

## 6. Software & Compiler Architecture (QICK-Compatible 4-Layer Stack)

To preserve existing laboratory scripts while supporting multi-core sequencing, gapless RB, and multi-mode readout:

1. **Layer 1 — QICK-Compatible Python API:** Retains `declare_gen`, `add_pulse`, `pulse`, `measure`, `delay`, extended with `set_readout_mode('raw' | 'boxcar' | 'matched' | 'state')`, `set_flux_iir(poles)`, and native `virtual_z(angle)`.
2. **Layer 2 — Hardware-Agnostic Timeline IR:** Performs compile-time **Virtual-Z folding** (zero hardware latency), **gapless clock-grid alignment checks**, and **automatic partitioning** of a single user program across distributed `qctrl_local_seq` cores with auto-inserted `SYNC_BARRIER` instructions.
3. **Layer 3 — Target Assembler:** Emits 128-bit command streams, Ping-Pong PMEM DMA chunks (for arbitrarily long RB sequences), and Matched Filter weight tables.
4. **Layer 4 — PYNQ `.hwh` Auto-Discovery HAL:** Thin `SocIp` Python drivers automatically bound via Vivado `.hwh` metadata.

---

## 7. Phased Rollout Plan (De-Risked "Shell-First" Strategy)

Rather than rebuilding ZCU216 PS/CLK104/RFDC/DMA plumbing from scratch, QICK 2.0 adopts an incremental **Shell-First** rollout so every milestone produces a bootable, hardware-testable `qick2_216.bit` + `.hwh`:

- **Phase 1 — ZCU216 Unified-Clock Shell + 4-Tap RX & SSR TX/Flux IPs (Weeks 1–4):**
  - Reconfigure official ZCU216 BD (`bd_2023-1.tcl`) to the **`307.20 MHz` (`9.8304 / 4.9152 / 2.4576 GSPS`)** unified clock tree while keeping `tProc v2` as the initial command source.
  - Package and integrate `qrx_mux_pipeline` (1-sample/clk post-PFB, ready immediately), `qtx_flux_drive` (8-lane parallel IIR), and `qtx_xy_drive` (4-lane complex DRAG/VZ).
  - *Deliverable:* Bootable `qick2_216_p1.bit` + `.hwh` + Python `SocIp` drivers verified on physical ZCU216 + oscilloscope/spectrum analyzer.
- **Phase 2 — Tile-Local Sequencers, Ping-Pong Long RB & `< 200 ns` Local Feedback (Weeks 5–8):**
  - Replace central `tProc` bottleneck with `qctrl_sync_hub` + per-tile `qctrl_local_seq` + `qctrl_feedback_router` + Layer 2 Timeline IR compiler.
  - *Deliverable:* Verified 10,000+ gate gapless RB, `< 200 ns` Active Reset, and `|2⟩` Leakage Reduction on qubits.
- **Phase 3 — Multi-Board Deterministic Sync (`qlink_gty_mesh` + MTS) (Weeks 9–11):**
  - Enable multi-ZCU216 `< 20 ps` RFDC MTS + 25G SFP28 fixed-latency inter-board syndrome/trigger mesh.
- **Phase 4 — Streaming QEC-to-GPU Bridge (`qec_stream_bridge`) (Weeks 12–16):**
  - Central Hub FPGA syndrome framing + XOR detection events $\rightarrow$ 100G RoCEv2 / PCIe **GPUDirect RDMA** into Persistent CUDA Decoder Kernel.

---

## 8. Open Questions for Reviewers

We welcome feedback from hardware, RF, and quantum experiment reviewers on the following decisions before freezing Phase 1 RTL interfaces:

1. **16-DAC Split Preference:** Should Phase 1 freeze on **Option A (`8 RF XY + 7 Flux + 1 Readout Mux`)** or **Option B (`7 RF XY + 8 Flux + 1 Readout Mux`, clean tile separation)**?
2. **8.0–9.5 GHz Analog Breakout:** For channels above 8 GHz, will we use the **3rd-Nyquist `7.86432 GSPS` tile (`8.2–11.4 GHz` BPF + LNA)** or **`9.8304 GSPS` 2nd-Nyquist** via Carlisle headers + external 6–12 GHz baluns?
3. **Flux IIR Pole Count:** Are **2 parallel real-time exponential IIR poles + 1 short FIR tap** per Flux channel sufficient for our cryostat Bias-T / line transfer function, or do we require **3–4 IIR poles** (adds ~24 DSPs/pole/ch — easily within ZCU216's 4,272 DSP budget)?
4. **Soft-Info Bit Width for QEC:** Is **2-bit hard state (`|0⟩/|1⟩/|2⟩`) + 4-bit signed Soft LLR** per readout shot sufficient for our target GPU decoder?
