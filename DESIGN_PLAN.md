# QICK 2.0 Final Master Design Plan: Full ZCU216 Bitstream (`.bit`) & Python (`qick2`) Upgrade Solution

**Status:** Finalized Architecture Specification for Peer Review  
**Target Hardware:** AMD/Xilinx ZCU216 (`xczu49dr-ffvf1760-2-e`, Gen 3 RFSoC)  
**Toolchain:** Vivado 2023.1 + PYNQ + Standalone `qickv2` Python Package (Direct Fork/Copy — Zero `import qick` Dependency)  

---

## 1. Final System Specification (All Requirements Unified)

| Category | Finalized QICK 2.0 Specification |
|---|---|
| **DAC Channel Density** | **16 / 16 Physical DACs Active**: `1 × Readout Mux` (runtime-selectable **1, 2, or up to 8 tones** via bitmask + full-scale dynamic-range scaling) + `7 or 8 × Qubit RF (XY)` + `8 or 7 × Fast Flux (Z)` |
| **Frequency Coverage (Mixer-Free)** | **Readout Mux (`5.5 – 7.5 GHz`)** + **Single-Tone Qubit XY (`0.10 – 6.00 GHz`, zero fold at 4.5–5.3 GHz transmon band!)** + **True DC – 1.6 GHz** Fast Flux + **Mixer-Free Direct ADC Readout (`5.5 – 7.5 GHz`)** |
| **Unified Clock Tree** | **All 16 DACs on ONE `245.76 MHz` (`4.07 ns`) Clock** (`7.86432 GSPS` RF/Mux : `3.93216 GSPS` DC Flux = `2 : 1`) + **`2.4576 GSPS` (`307.20 MHz`) ADC** (widest `1.23 GHz` mixer-free Nyquist window) |
| **Readout Modes (Single `.bit`)** | **Dual-Mode RX** (`2× Wideband Dyn-DDC` + `8× 2x-Oversampled PFB` with **Lockstep HW Frequency Sweep**) $\rightarrow$ **4-Tap Pipeline**: `Tap A` (Raw TOF) $\rightarrow$ `Tap B` (Boxcar / Complex Matched Filter) $\rightarrow$ `Tap C` (`\|0⟩/\|1⟩/\|2⟩` Leakage + 4-bit Soft LLR + `< 20 ns` local feedback) $\rightarrow$ `Tap D` (QEC Syndrome) |
| **Pulse & RB Capabilities** | **0-Cycle Gapless** FWFT Command FIFOs, BRAM envelopes, real-time **DRAG**, hardware **Virtual-Z**, **Look-Ahead Parallel IIR** Flux pre-distortion, and **Ping-Pong PMEM** for 10,000+ gate RB |
| **Multi-Board & QEC Path** | `< 20 ps` RFDC MTS + 25G SFP28/GTY fixed-latency mesh + 100G RoCEv2 / PCIe **GPUDirect RDMA** $\rightarrow$ Persistent CUDA QEC Decoder |
| **Python Compatibility** | **Fully standalone `qickv2/` package** (direct copy with zero `import qick`), auto-bound via PYNQ `.hwh` `bindto`, 100% preserving QICK `class / _initialize / _body` structure |

---

## 2. Part A — Complete `.bit` Firmware Solution (Hardware & Vivado Build)

### 2.1 Golden `245.76 MHz` DAC Clock Tree (`7.86432 / 3.93216 / 2.4576 GSPS`)

Why **`7.86432 GSPS` (`245.76 MHz × 32`, $f_s/2 = 3.932\text{ GHz}$)** is the exact sweet spot for `5.5–7.5 GHz` resonators + `0.1–6.0 GHz` qubits:
- **Zero conflict with `4.3 – 6.0 GHz` Transmons:** Moving $f_s/2$ down to `3.932 GHz` places the Nyquist fold in the empty gap between Fluxonium (`< 3.55 GHz`) and Transmon (`> 4.30 GHz`), so **all `4.30 – 6.00 GHz` qubits AND all `5.50 – 7.45 GHz` readout resonators sit dead-center in 2nd Nyquist (`Gen3 Mix-Mode`)**!
- **Ultra-Relaxed `245.76 MHz` (`4.069 ns`) Clock Across ALL 16 DACs:** Zero inter-DAC CDCs, effortless positive timing slack (`WNS > +0.8 ns`), and standard `0.1–8 GHz` baluns stay 100% within spec!

```mermaid
flowchart LR
    CLK["CLK104 245.76 MHz + SYSREF<br/>(RFDC MTS < 20 ps)"]
    T_MUX["8-Tone Readout Mux (1 DAC)<br/>fs = 7.86432 GSPS (x32), 4x Hard DUC<br/>5.5–7.5 GHz (~1.6 GHz BW, Zone 2 Mix-Mode)"]
    T_XY["Single-Tone Qubit XY (7..8 DACs)<br/>fs = 7.86432 GSPS (x32), 8x Hard DUC<br/>0.10–3.55 GHz (Zone 1) & 4.30–6.00 GHz (Zone 2)"]
    T_FL["Fast Flux DC (8..7 DACs)<br/>fs = 3.93216 GSPS (x16), Mixer Bypass<br/>True DC – 1.6 GHz (8-lane Parallel IIR)"]
    T_AD["Readout ADC (ADC20..21)<br/>fs = 2.4576 GSPS (x10) @ 307.20 MHz<br/>Direct Undersampling: Zone 5/6/7 (1.23 GHz/zone)"]
    FAB["All 16 DACs Unified Fabric Domain<br/>245.76 MHz (4.07 ns, Zero Inter-DAC CDC)"]

    CLK --> T_MUX & T_XY & T_FL & T_AD
    T_MUX -->|"4x DUC (8 IQ/clk, 256b)"| FAB
    T_XY -->|"8x DUC (4 IQ/clk, 128b)"| FAB
    T_FL -->|"1x (16 real) / 2x (8 real)"| FAB
```

- **Zero-Hole `0.10 – 7.50 GHz` Coverage:** `0.10 – 3.55 GHz` (Zone 1) and `4.30 – 7.50 GHz` (Zone 2) run natively at `7.86432 GSPS` with zero PLL changes; if a qubit ever sits inside `3.55 – 4.30 GHz`, `qickv2.rf_sweep` automatically shifts that tile via `DynamicPLLConfig` to `9.8304 GSPS` (Zone 1) for seamless coverage.
- **16-DAC Allocation — LOCKED on Option B (`7 RF XY + 8 Fast Flux + 1 × 1/2/8-Tone Readout Mux = 16 DACs`):**
  - **Tiles 0–1 (`DAC00..03`, `DAC10..13`) — 8 DACs:** Purely **DC-coupled Fast Flux (Z)** (`3.93216 GSPS @ 245.76 MHz`).
  - **Tiles 2–3 (`DAC20..23`, `DAC30..33`) — 8 DACs:** Purely **AC-coupled Microwave RF** (`7 × Qubit XY` + `1 × 1/2/8-Tone Readout Mux`, `7.86432 GSPS @ 245.76 MHz`).
  - **ADC Tile 2 (`ADC20..21`) — LOCKED on `2.4576 GSPS @ 307.20 MHz`** (widest `1.2288 GHz` mixer-free Nyquist window; Zone 6 = `6.144 – 7.373 GHz`).

### 2.2 Complete 10-IP Hardware Architecture

```mermaid
flowchart TB
    subgraph CTRL["Control & Sync Plane (Phase 1: tProc v2 Shell → Phase 2: Distributed)"]
        HUB["1. qctrl_sync_hub<br/>48b t_global + MTS + SYNC_BARRIER"]
        SEQ["2. qctrl_local_seq (x5, Tile-Local)<br/>8-Instr 128b ISA + Ping-Pong PMEM<br/>+ HW Sweep + Pauli Frame"]
        FBR["3. qctrl_feedback_router<br/>2-clk (~8 ns) 32-bit State Bus (1 tiny CDC from ADC)"]
        HUB --> SEQ
        FBR --> SEQ
    end

    subgraph TX["SSR Vectorized TX Plane (16 DACs @ 245.76 MHz)"]
        XY["4. qtx_xy_drive (x7, Tiles 2–3)<br/>FWFT Gapless FIFO + 4 IQ/clk Env<br/>+ Real-Time DRAG + Virtual-Z"]
        FLUX["5. qtx_flux_drive (x8, Tiles 0–1)<br/>Dynamic DC + 8/16-Lane Look-Ahead<br/>Parallel State-Space IIR"]
        MUX["6. qtx_ro_mux (x1, Tile 2/3)<br/>1/2/8-Tone Dynamic Mux + CLEAR<br/>+ Lockstep HW Freq Sweep (8 IQ/clk)"]
    end

    subgraph RX["Unified Dual-Mode 4-Tap RX Plane (ADC @ 307.20 MHz)"]
        DDC["7a. 2× qrx_dyn_ddc + 8× Oversampled PFB<br/>(1024-pt Quarter-Wave Interp ROM, >80 dBc SFDR)"]
        PIPE["7b. qrx_mux_pipeline<br/>Tap A (Raw TOF) → Tap B (Boxcar / Matched Filter)<br/>→ Tap C (|0>/|1>/|2> + 4b Soft LLR, fb_en gated)"]
        CAP["8. qrx_capture_hub<br/>Packetized AXI-DMA / DDR4 Ring Buffer"]
        DDC --> PIPE
        PIPE -->|"Tap A / Tap B"| CAP
        PIPE -->|"Tap C (<20 ns)"| FBR
    end

    subgraph SCALE["Phase 3–4: Multi-Board & GPU QEC"]
        GTY["9. qlink_gty_mesh (25G SFP28 Bare Link)"]
        QEC["10. qec_stream_bridge (Hub FPGA → 100G GPUDirect RDMA)"]
    end

    SEQ -->|"Unified 128-bit Cmd"| XY & FLUX & MUX & DDC
    PIPE -->|"Tap D"| GTY
    FBR <--> GTY
    GTY <--> QEC
```

### 2.3 Full-Chip Resource Budget & Verified Prototype Evidence (`xczu49dr`)

- **Full 16-DAC + 8-Tone Mux RX ZCU216 Estimate:** `~860 / 4,272 DSP48E2 (20.1%)`, `~116 / 1,080 BRAM36 (10.7%)`, `~95k / 425k LUTs (22.3%)` — ultra-light footprint with massive timing headroom at `245.76 MHz`.
- **Already Verified in Vivado 2023.1 (`m1m2_zcu216_core/`):**
  - All 5 core functions (Gapless RB + DRAG + VZ, Flux IIR, 4-tone Lockstep Mux TX + Dyn-DDC RX HW Sweep, Matched Filter, 3-State `|0⟩/|1⟩/|2⟩` + Soft LLR + `< 20 ns` Active Reset/LRU) passed **5/5 self-checking `xsim` tests (0 errors)** and synthesized on **`xczu49dr-ffvf1760-2-e`** with **0 errors, 0 critical warnings, 0 latches** (`1,292 LUTs / 0.30%`, `21 DSPs / 0.49%`, `3.5 BRAM / 0.32%`).

![Verified Vivado 2023.1 QICK 2.0 Core Waveforms](./m1m2_zcu216_core/waveform_m1m2_vivado.svg)

### 2.4 Reproducible `.bit` + `.hwh` Vivado Build Pipeline (Tcl-Driven)

```text
Qick2/
├── firmware/
│   ├── ip/
│   │   ├── qick2_xy_drive/        (SSR RTL + AXI-Lite wrapper + package_ip.tcl → component.xml)
│   │   ├── qick2_flux_predistort/ (8-lane Parallel IIR + AXI-Lite wrapper)
│   │   ├── qick2_ro_mux_sweep/    (8–16 tone Mux TX + HW sweep + AXI-Lite wrapper)
│   │   ├── qick2_rx_pipeline/     (Dyn-DDC + 4-Tap Matched Filter + 3-State/LLR)
│   │   └── qick2_local_seq/       (Phase 2: qctrl_sync_hub + qctrl_local_seq + feedback_router)
│   └── projects/
│       └── qick2_216/
│           ├── proj.tcl           (Mounts firmware/ip + board_part zcu216)
│           ├── bd_qick2_216.tcl   (ZCU216 Option B: 16 DACs @ 245.76 MHz, ADC @ 307.20 MHz)
│           ├── ios.xdc & timing.xdc
│           └── build_bit.tcl      (One-command batch: synth → impl → write_bitstream → export .bit/.hwh)
```

---

## 3. Part B — Complete Python Solution (`python/qickv2/` Standalone Package)

**Golden Rule: Completely Self-Contained `qickv2/` — Zero `import qick`!**  
`python/qickv2/` is a clean, independent copy of QICK's Python stack with all internal imports rewritten to `qickv2` (verified 0 top-level `qick` leaks via AST check) and all QICK 2.0 hardware drivers integrated directly in `qickv2/drivers/qick2_drivers.py`.

### 3.1 Implemented Package Structure (`python/qickv2/`)

```text
python/
├── pyproject.toml                  # pip install -e . (standalone qickv2)
├── tests/test_qickv2.py            # Verified standalone unit test (0 qick dependency)
└── qickv2/
    ├── __init__.py                 # Exports QickV2Program, AveragerProgramV2, plan_wideband_sweep
    ├── qick.py                     # QickSoc (auto-imports qick2_drivers)
    ├── qickv2_program.py           # QickV2Program (preserves class / _initialize / _body!)
    ├── rf_sweep.py                 # 0.10–7.50 GHz zero-hole Two-Tier Relay Sweep planner
    └── drivers/
        ├── qick2_drivers.py        # QrxMuxPipeline, QtxFluxDrive, QtxXyDrive, QtxRoMuxSweep
        └── (generator / readout / tproc / peripherals / xcom)
```

### 3.2 User-Facing Python Experience (100% Preserving QICK `class` / `_initialize` / `_body` Structure)

```python
from qickv2 import QickSoc, QickV2Program, plan_wideband_sweep

class ActiveResetRBProgram(QickV2Program):
    def _initialize(self, cfg):
        self.declare_gen(ch=cfg["xy_ch"], nqz=2)
        self.declare_gen(ch=cfg["flux_ch"], nqz=1)
        self.declare_gen(ch=cfg["ro_mux_ch"], nqz=2)
        self.declare_readout(ch=cfg["ro_ch"], length=cfg["ro_len"])

        # QICK 2.0 native hardware extensions (single-bitstream, zero .bit re-flash!)
        self.set_readout_mode(ch=cfg["ro_ch"], mode="state",
                              weights=cfg["matched_w"], th_01=cfg["th01"], th_12=cfg["th12"], fb_en=True)
        self.set_flux_iir(ch=cfg["flux_ch"], tau_cycles=8.0, amp=0.40, dc_offset=500)

        self.add_gauss(ch=cfg["xy_ch"], name="pi_half", sigma=cfg["sigma"], length=cfg["len"])
        self.add_loop("shots", cfg["reps"])

    def _body(self, cfg):
        self.pulse(ch=cfg["xy_ch"], name="pi_half", t=0)
        self.pulse(ch=cfg["ro_mux_ch"], name="ro_pulse", t="auto")
        self.trigger(ros=[cfg["ro_ch"]], t=0)

soc = QickSoc("qick2_216.bit")
prog = ActiveResetRBProgram(soc, reps=1000, final_delay=cfg["relax_delay"], cfg=cfg)
iq_list = prog.acquire(soc, soft_avgs=1)
```

---

## 4. De-Risked 4-Phase Rollout Roadmap

| Phase | Firmware Deliverable (`.bit`) | Python Deliverable (`qick2/`) | Hardware Verification Gate |
|---|---|---|---|
| **Phase 1 (Weeks 1–4)** | **`qick2_216_p1.bit`**: Proven ZCU216 PS/CLK104/RFDC/DMA + `tProc v2` shell, **Option B 16 DACs @ `245.76 MHz` (`7.86432 / 3.93216 GSPS`) + ADC `2.4576 GSPS @ 307.20 MHz`** + packaged QICK 2.0 TX/Flux/RX IPs | `qickv2` standalone (`QickV2Program`, `qick2_drivers.py`, `rf_sweep.py` `0.10–7.50 GHz`) | Boot on ZCU216; verify `0.10–6.00 GHz` XY, `5.5–7.45 GHz` mixer-free `1/2/8`-tone Mux loopback, Flux IIR step flatness, & 4-Tap RX |
| **Phase 2 (Weeks 5–8)** | **`qick2_216_p2.bit`**: Replace `tProc v2` with `qctrl_sync_hub` + `5× qctrl_local_seq` (Ping-Pong PMEM) + `qctrl_feedback_router` | `qick2/ir/` + `qick2/compiler/` (auto multi-core partitioning + Virtual-Z folding + Ping-Pong streaming) | Verify 10,000-gate gapless RB, `< 200 ns` Active Reset, & `\|2⟩` LRU on qubits |
| **Phase 3 (Weeks 9–11)** | Multi-board RFDC MTS (`< 20 ps`) + `qlink_gty_mesh` (25G SFP28) | Multi-board cluster manager & global `t_global` sync API | Two-ZCU216 `< 20 ps` phase coherence & cross-board conditional trigger |
| **Phase 4 (Weeks 12–16)** | Central Hub FPGA `qec_stream_bridge` (100G RoCEv2 / PCIe) | GPUDirect RDMA Persistent CUDA Decoder interface | `~1 μs` QEC cycle zero-backlog streaming decode |

---

## 5. Locked Decisions & Remaining Review Items

**Locked Decisions:**
- **16-DAC Split:** **Option B (`8 × Fast Flux` on Tiles 0–1 + `7 × RF XY` + `1 × 1/2/8-Tone Readout Mux` on Tiles 2–3, all 16 DACs @ `245.76 MHz`)**.
- **Readout ADC:** **`2.4576 GSPS @ 307.20 MHz`** (widest `1.2288 GHz` mixer-free Nyquist window; Zone 6 = `6.144 – 7.373 GHz`).
- **Python Stack:** Standalone `python/qickv2/` (0 `import qick`), preserving `class` / `_initialize` / `_body` (`AveragerProgramV2` compatible).

**Remaining Open Items for Collaborators:**
1. **Analog Breakout Board:** Confirm physical cabling on Tiles 0–1 (**DC-coupled Flux**) vs Tiles 2–3 (**`0.1–8 GHz` wideband RF baluns**).
2. **Flux IIR Pole Count:** **2 parallel exponential IIR poles + short FIR** per Flux channel (default), or **3–4 poles**?
3. **Soft-Info Format:** **2-bit hard state (`|0⟩/|1⟩/|2⟩`) + 4-bit signed Soft LLR** per shot for downstream QEC decoders?
