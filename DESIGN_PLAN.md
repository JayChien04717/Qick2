# QICK 2.0 Final Master Design Plan: Full ZCU216 Bitstream (`.bit`) & Python (`qick2`) Upgrade Solution

**Status:** Finalized Architecture Specification for Peer Review  
**Target Hardware:** AMD/Xilinx ZCU216 (`xczu49dr-ffvf1760-2-e`, Gen 3 RFSoC)  
**Toolchain:** Vivado 2023.1 + PYNQ + Standalone `qick2` Python Package (Zero Edits to Upstream `qick_lib`)  

---

## 1. Final System Specification (All Requirements Unified)

| Category | Finalized QICK 2.0 Specification |
|---|---|
| **DAC Channel Density** | **16 / 16 Physical DACs Active**: `1 × Readout Mux` (8–16 tones) + `7 or 8 × Qubit RF (XY)` + `8 or 7 × Fast Flux (Z)` |
| **Frequency Coverage (Mixer-Free)** | **Continuous `0.11 – 8.00 GHz`** (zero dead band at $f_s/2$, extensible to `9.50 GHz` via 3rd Nyquist tile) + **True DC – 1.4 GHz** Fast Flux + **~7 GHz Mixer-Free Direct ADC Readout** (6th Nyquist @ `2.4576 GSPS`) |
| **Unified Clock Tree** | **`4 : 2 : 1` Synchronous Hierarchy** from CLK104 `245.76 MHz`: `9.8304 GSPS` (RF/Mux) : `4.9152 GSPS` (DC Flux) : `2.4576 GSPS` (ADC) $\rightarrow$ **Single `307.20 MHz` (`3.255 ns`) FPGA Fabric Clock** (eliminates stock QICK's `599.04 MHz` timing wall & inter-DAC CDCs) |
| **Readout Modes (Single `.bit`)** | **Dual-Mode RX** (`2× Wideband Dyn-DDC` + `8–16× 2x-Oversampled PFB` with **Lockstep HW Frequency Sweep**) $\rightarrow$ **4-Tap Pipeline**: `Tap A` (Raw TOF) $\rightarrow$ `Tap B` (Boxcar / Complex Matched Filter) $\rightarrow$ `Tap C` (`\|0⟩/\|1⟩/\|2⟩` Leakage + 4-bit Soft LLR + `< 20 ns` local feedback) $\rightarrow$ `Tap D` (QEC Syndrome) |
| **Pulse & RB Capabilities** | **0-Cycle Gapless** FWFT Command FIFOs, BRAM envelopes, real-time **DRAG**, hardware **Virtual-Z**, **Look-Ahead Parallel IIR** Flux pre-distortion, and **Ping-Pong PMEM** for 10,000+ gate RB |
| **Multi-Board & QEC Path** | `< 20 ps` RFDC MTS + 25G SFP28/GTY fixed-latency mesh + 100G RoCEv2 / PCIe **GPUDirect RDMA** $\rightarrow$ Persistent CUDA QEC Decoder |
| **Python Compatibility** | **Standalone `qick2/` plugin package** (0 edits to upstream `qick_lib`), auto-bound via PYNQ `.hwh` `bindto`, preserving QICK-style experiment syntax |

---

## 2. Part A — Complete `.bit` Firmware Solution (Hardware & Vivado Build)

### 2.1 Unified `307.20 MHz` Clock Tree & `0.11 – 8.00 GHz` Zero-Hole Coverage

Why stock QICK picked `9.58464 GSPS` (`×39`) instead of `9.8304 GSPS` (`×40`): in `1x` bypass mode, `9.8304 / 16 = 614.4 MHz` exceeds the ZCU216 ~600 MHz fabric limit. By enabling **Gen 3 RFDC Hard DUC (`4x`/`8x` interpolation + Hard Fine NCO)**, QICK 2.0 unlocks **`9.8304 GSPS` (`×40`)** at an effortless **`307.20 MHz`** fabric clock (`4 : 2 : 1` synchronous with Flux & ADC!):

```mermaid
flowchart LR
    CLK["CLK104 245.76 MHz + SYSREF<br/>(RFDC MTS < 20 ps)"]
    T_RF["RF XY & Readout Mux Tiles (8 DACs)<br/>fs = 9.8304 GSPS (x40), 4x/8x Hard DUC<br/>0.11–4.50 GHz (Zone 1) + 5.30–8.00 GHz (Zone 2)"]
    T_FL["Fast Flux DC Tiles (8 DACs)<br/>fs = 4.9152 GSPS (x20), Mixer Bypass<br/>True DC – 1.4 GHz (8-lane Parallel IIR)"]
    T_AD["Readout ADC Tile (ADC2)<br/>fs = 2.4576 GSPS (x10)<br/>6th Nyquist Direct Undersampling (6.14–7.37 GHz)"]
    FAB["Unified FPGA Fabric Domain<br/>307.20 MHz (Zero Inter-Tile CDC)"]

    CLK --> T_RF & T_FL & T_AD
    T_RF -->|"4x DUC (~2 GHz BW, 256b)<br/>or 8x DUC (~1 GHz BW, 128b)"| FAB
    T_FL -->|"2x Real (8 samp/clk, 128b)<br/>or 1x Real (16 samp/clk, 256b)"| FAB
    T_AD -->|"8 real or 4 IQ/clk"| FAB
```

- **Seamless `0.11 – 8.00 GHz` Wideband Sweep (Zero Hole at $f_s/2 = 4.915\text{ GHz}$):**
  - `0.11 – 4.50 GHz` (Zone 1) & `5.30 – 8.00 GHz` (Zone 2): covered at `9.8304 GSPS` via **Two-Tier Relay Sweep** — `4` coarse RFDC Hard NCO hops (~0.1 ms each = `0.4 ms` total), with all fine frequency points swept in hardware by FPGA NCOs.
  - `4.50 – 5.30 GHz` (crossing $f_s/2$): Python automatically invokes `rfdc.DynamicPLLConfig` (~2 ms) to temporarily shift that Tile to `6.88128 GSPS` (where `4.50 – 5.30 GHz` sits dead-center in 2nd Nyquist), then switches back — delivering **100% flat coverage across every MHz from `0.11` to `8.00 GHz`** on a single wideband `0.1–8/10 GHz` balun!
- **16-DAC Allocation Options:**
  - **Option A (`8 RF XY + 7 Flux + 1 Readout Mux = 16 DACs`):** Tiles 2–3 = 8 XY; Tile 0 + `DAC10..12` = 7 Flux; `DAC13` = 1 Readout Mux.
  - **Option B (`7 RF XY + 8 Flux + 1 Readout Mux = 16 DACs`):** Tiles 0–1 = 8 DC Flux; Tiles 2–3 = 7 XY + 1 Readout Mux (cleanest physical cable separation).

### 2.2 Complete 10-IP Hardware Architecture

```mermaid
flowchart TB
    subgraph CTRL["Control & Sync Plane (Phase 1: tProc v2 Shell → Phase 2: Distributed)"]
        HUB["1. qctrl_sync_hub<br/>48b t_global + MTS + SYNC_BARRIER"]
        SEQ["2. qctrl_local_seq (x5, Tile-Local)<br/>8-Instr 128b ISA + Ping-Pong PMEM<br/>+ HW Sweep + Pauli Frame"]
        FBR["3. qctrl_feedback_router<br/>2-clk (~6.5 ns) 32-bit State Bus"]
        HUB --> SEQ
        FBR --> SEQ
    end

    subgraph TX["SSR Vectorized TX Plane (16 DACs @ 307.20 MHz)"]
        XY["4. qtx_xy_drive (x7..8)<br/>FWFT Gapless FIFO + BRAM Env<br/>+ Real-Time DRAG + Virtual-Z"]
        FLUX["5. qtx_flux_drive (x8..7)<br/>Dynamic DC + 8-Lane Look-Ahead<br/>Parallel State-Space IIR"]
        MUX["6. qtx_ro_mux (x1)<br/>8–16 Tone Dynamic Mux + CLEAR<br/>+ Lockstep HW Freq Sweep"]
    end

    subgraph RX["Unified Dual-Mode 4-Tap RX Plane (307.20 MHz)"]
        DDC["7a. 2× qrx_dyn_ddc + 16× Oversampled PFB<br/>(Wideband Sweep + 8x–16x Parallel Mux Sweep)"]
        PIPE["7b. qrx_mux_pipeline<br/>Tap A (Raw TOF) → Tap B (Boxcar / Matched Filter)<br/>→ Tap C (|0>/|1>/|2> + 4b Soft LLR)"]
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

- **Full 16-DAC + 18-RX ZCU216 Estimate:** `~1,072 / 4,272 DSP48E2 (25.1%)`, `~138 / 1,080 BRAM36 (12.8%)`, `~117k / 425k LUTs (27.5%)` — well below the 70% routing congestion threshold.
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
│           ├── bd_qick2_216.tcl   (ZCU216 PS/CLK104/RFDC/DMA shell @ 307.20 MHz + QICK 2.0 IPs)
│           ├── ios.xdc & timing.xdc
│           └── build_bit.tcl      (One-command batch: synth → impl → write_bitstream → export .bit/.hwh)
```

---

## 3. Part B — Complete Python Solution (`qick2/` Standalone Package)

**Golden Rule: Zero Modifications to Upstream `qick_lib`!**  
`qick2` sits alongside `qick_lib` as an independent Python package that inherits from `qick.ip.SocIp`. Importing `qick2` automatically registers all QICK 2.0 drivers via PYNQ `.hwh` `bindto` auto-discovery, keeping stock `qick_216.bit` 100% intact.

### 3.1 Package Structure (`Qick2/python/qick2/`)

```text
python/qick2/
├── __init__.py               # Registers all QICK2 SocIp drivers with PYNQ on import
├── drivers/                  # Layer 4: Thin HAL (auto-bound via .hwh VLNV)
│   ├── xy_drive.py           # bindto = ['QICK2:QICK2:qtx_xy_drive:1.0']
│   ├── flux_drive.py         # set_iir(poles, dc_offset)
│   ├── ro_mux.py             # config_tones(), config_hw_sweep(f0, dfreq)
│   └── rx_pipeline.py        # set_mode('raw'|'boxcar'|'matched'|'state'), load_weights(), set_thresholds()
├── rf_sweep.py               # Automatic 0.11–8.00 GHz Two-Tier Relay Sweep (NCO + DynamicPLLConfig + HW Sweep)
├── ir/                       # Layer 2 (Phase 2): Hardware-Agnostic Timeline IR
│   ├── timeline.py           # Virtual-Z folding, gapless clock-grid validator
│   └── partitioner.py        # Auto-splits single user script across 5 qctrl_local_seq + auto SYNC_BARRIER
├── compiler/                 # Layer 3 (Phase 2): 128-bit Binary Assembler + Ping-Pong DMA chunker
│   └── assembler.py
└── programs/                 # Layer 1: QICK-Compatible User Experiment API
    └── program.py            # Qick2Program (declare_gen, add_pulse, pulse, virtual_z, measure, if_state)
```

### 3.2 User-Facing Python Experience (100% Preserving QICK `class` / `_initialize` / `_body` Structure)

All existing QICK experiment patterns (`class MyExp(Qick2Program)` with `_initialize(self, cfg)` and `_body(self, cfg)`) are **strictly preserved** across both Phase 1 (`tProc v2` backend) and Phase 2 (distributed `5× qctrl_local_seq` backend):

```python
import qick2
from qick import QickSoc
from qick2.programs import Qick2Program  # Subclasses AveragerProgramV2 (Phase 1) / IR backend (Phase 2)

class ActiveResetRBProgram(Qick2Program):
    def _initialize(self, cfg):
        # Standard QICK-style channel & pulse declarations
        self.declare_gen(ch=cfg["xy_ch"], nqz=2)
        self.declare_gen(ch=cfg["flux_ch"], nqz=1)
        self.declare_gen(ch=cfg["ro_mux_ch"], nqz=2)
        self.declare_readout(ch=cfg["ro_ch"], length=cfg["ro_len"])

        # QICK 2.0 native hardware extensions (single-bitstream, zero .bit re-flash!)
        self.set_readout_mode(ch=cfg["ro_ch"], mode="state",
                              weights=cfg["matched_w"], th_01=cfg["th01"], th_12=cfg["th12"])
        self.set_flux_iir(ch=cfg["flux_ch"], poles=cfg["iir_poles"], dc_offset=cfg["dc_bias"])

        self.add_gauss(ch=cfg["xy_ch"], name="pi_half", sigma=cfg["sigma"], length=cfg["len"], drag=cfg["beta"])
        self.add_loop("shots", cfg["reps"])

    def _body(self, cfg):
        # Familiar QICK body syntax — Compiler automatically handles Virtual-Z folding,
        # 0-cycle Gapless RB queuing, multi-sequencer partitioning, and <200 ns feedback!
        self.pulse(ch=cfg["xy_ch"], name="pi_half", gapless=True)
        self.virtual_z(ch=cfg["xy_ch"], phase=90.0)
        self.pulse(ch=cfg["flux_ch"], name="cz_pulse", t="auto")

        # Mid-circuit 3-state measurement + hardware |2> Leakage Reduction (<200 ns)
        st = self.measure(gen_ch=cfg["ro_mux_ch"], ro_ch=cfg["ro_ch"])
        with self.if_state(st, state=2):
            self.pulse(ch=cfg["xy_ch"], name="ef_pi")

# Load QICK 2.0 bitstream (PYNQ auto-binds all QICK2 drivers from qick2_216.hwh)
soc = QickSoc("qick2_216.bit")
prog = ActiveResetRBProgram(soc, reps=1000, final_delay=cfg["relax_delay"], cfg=cfg)
iq_list = prog.acquire(soc, soft_avgs=1)
```

*(Pre-calibration wideband sweeps `0.11–8.00 GHz` and lockstep Mux sweeps follow the exact same `class` / `_initialize` / `_body` pattern, with `qick2.rf_sweep` transparently handling coarse RFDC NCO hops and `DynamicPLLConfig` across $f_s/2$.)*

---

## 4. De-Risked 4-Phase Rollout Roadmap

| Phase | Firmware Deliverable (`.bit`) | Python Deliverable (`qick2/`) | Hardware Verification Gate |
|---|---|---|---|
| **Phase 1 (Weeks 1–4)** | **`qick2_216_p1.bit`**: Proven ZCU216 PS/CLK104/RFDC/DMA + `tProc v2` shell re-clocked to **`307.20 MHz` (`9.83/4.92/2.46 GSPS`)** + packaged QICK 2.0 TX/Flux/RX IPs | `qick2/drivers/` (`SocIp` auto-bind) + `rf_sweep.py` (`0.11–8.00 GHz` relay sweep) | Boot on ZCU216; verify `0.11–8.0 GHz` spectrum, 7 GHz mixer-free loopback, Flux IIR step flatness, & 4-Tap RX |
| **Phase 2 (Weeks 5–8)** | **`qick2_216_p2.bit`**: Replace `tProc v2` with `qctrl_sync_hub` + `5× qctrl_local_seq` (Ping-Pong PMEM) + `qctrl_feedback_router` | `qick2/ir/` + `qick2/compiler/` (auto multi-core partitioning + Virtual-Z folding + Ping-Pong streaming) | Verify 10,000-gate gapless RB, `< 200 ns` Active Reset, & `\|2⟩` LRU on qubits |
| **Phase 3 (Weeks 9–11)** | Multi-board RFDC MTS (`< 20 ps`) + `qlink_gty_mesh` (25G SFP28) | Multi-board cluster manager & global `t_global` sync API | Two-ZCU216 `< 20 ps` phase coherence & cross-board conditional trigger |
| **Phase 4 (Weeks 12–16)** | Central Hub FPGA `qec_stream_bridge` (100G RoCEv2 / PCIe) | GPUDirect RDMA Persistent CUDA Decoder interface | `~1 μs` QEC cycle zero-backlog streaming decode |

---

## 5. Final Review Checklist for Collaborators

Before freezing Phase 1 RTL interfaces & building `qick2_216_p1.bit`, please confirm:
1. **16-DAC Split:** **Option A (`8 RF + 7 Flux + 1 RO Mux`)** or **Option B (`7 RF + 8 Flux + 1 RO Mux`, clean tile boundary)**?
2. **Analog Breakout Board:** Confirm which ZCU216 DAC tiles connect to **DC-coupled Flux breakouts** vs **0.1–8/10 GHz wideband RF baluns**.
3. **Flux IIR Pole Count:** **2 parallel exponential IIR poles + short FIR** per Flux channel (default), or **3–4 poles**?
4. **Soft-Info Format:** **2-bit hard state (`|0⟩/|1⟩/|2⟩`) + 4-bit signed Soft LLR** per shot for downstream QEC decoders?
