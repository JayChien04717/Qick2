# QICK 2.0 Master Design Plan (Unified Single Source of Truth)

**Revision:** v2.1 (Reconciled after RTL / PG269 / DS889 / UG1390 / `v24` Audit — 2026-12-26)  
**Target Hardware:** AMD/Xilinx ZCU216 (`xczu49dr-ffvf1760-2-e`, Gen 3 RFSoC) + **Custom Analog Breakout Board** (replaces XM655)  
**Toolchain:** Vivado 2023.1 + PYNQ + Standalone `python/qickv2/` Package (Zero `import qick` Dependency)  
**References:** Upstream QICK / `SchusterLab` (`tProc v2`, `XCOM` `arXiv:2603.18977`, `slab_qick_calib`) & LBNL **QubiC 2.0** (`arXiv:2309.10333`, `distributed-processor`, `QubiC-IR`, `qubic_emulator`)

> [!IMPORTANT]
> **Two-Bitstream Strategy:**  
> 1. **`qick2_216.bit`（本計畫主軸）**：16-DAC 全功能超導量子控制與多工讀出。  
> 2. **`emission_1dac.bit`（另開獨立專案，之後再做）**：1-DAC + 1-ADC、`4–8 GHz` 單頻、`≤ 1 ns` 時間解析度、低雜訊底光發射偵測（免類比 Mixer，雙時脈 `2.4576 / 2.21184 GSPS` + 外部 BPF + RFDC Fine NCO + `÷2` 高阻帶 FIR），避免與 16-DAC 數位開關雜訊及 BRAM 爭搶。

---

## 1. Unified System Specification

| Category | Canonical QICK 2.0 Specification (`qick2_216.bit`) |
| :--- | :--- |
| **DAC Allocation (Option B, 16/16 Active)** | **Tiles 0–1 (`DAC00..03`, `DAC10..13`)**: `8 × DC-Coupled Fast Flux (Z)`<br>**Tiles 2–3 (`DAC20..23`, `DAC30..33`)**: `7 × RF Qubit (XY)` + `1 × 1/2/8-Tone Readout Mux` |
| **Custom Analog Breakout Board** | Bypass XM655 stock sub-6 GHz baluns via Carlisle CoreHC2:<br>• **Tiles 0–1 (Z)**: Active DC-coupled diff-to-SE driver + PG269 `DAC_Link_Coupling=DC` termination/VOP network (NO magnetic baluns)<br>• **Tiles 2–3 (XY/Mux) & ADC2**: Wideband high-balance baluns (up to 7.5–10 GHz) + **steep external analog BPF (`>40–60 dB`)** before ADC |
| **Primary Clock Tree (4:2:1, Zero TX↔RX CDC)** | **All 16 DACs + ADC2 on ONE `307.20 MHz` (`3.255 ns`) domain** (`CLK104 245.76 MHz` + `SYSREF`/MTS):<br>• RF XY & Mux: **`9.8304 GSPS` (`×40`)** — Zone 1 (`0.10–4.50 GHz`) **`Normal Mode`**, Zone 2 (`5.20–8.00+ GHz`) **`Mix-Mode`** *(do NOT use Mix-Mode in Zone 1!)*; `4.50–5.20 GHz` fold handled by switching tile to `7.86432 GSPS`<br>• DC Fast Flux: **`4.9152 GSPS` (`×20`)**, Mixer Bypass (True DC–`~2.0 GHz`)<br>• Readout ADC: **`2.4576 GSPS` (`×10`, `x8` real or `2x` decimation `4` I/Q @ `307.20 MHz`)** — Zone 6 = `6.144–7.373 GHz`<br>*(Fallback if Parallel IIR misses timing: DACs @ `245.76 MHz` [`7.86432 / 3.93216 GSPS`] + ADC @ `307.20 MHz` [`2.4576 GSPS ÷ 8`, **NOT `x10`**] with 1 clean RX CDC)* |
| **Readout Modes (Single `.bit`)** | Upgraded **Parameterized PFB** (`12–16+` taps/branch, `18–24 bit` internal, rounded, `pkt_align`) + `2× Dyn-DDC` → **4-Tap Pipeline**:<br>• `Tap A`: Raw / **full-rate pre-mixer ADC capture** (replaces legacy `mr_buffer_et`, vital for custom board & SFDR bring-up)<br>• `Tap B`: Boxcar / Complex Weighted Matched Filter<br>• `Tap C`: `\|0⟩/\|1⟩/\|2⟩` GMM/hyperplane + 4-bit Soft LLR (`< 20 ns` *digital decision*; `~200–400 ns` *physical* Active Reset round-trip)<br>• `Tap D`: QEC Syndrome / `XCOM` export |
| **3-Tier Memory Policy** | • **BRAM (`1,080` tiles)**: `INIT` ROMs (`1024-pt` interp LUT), PFB FIR coeffs, small dual-clock FWFT FIFOs, short base envelopes<br>• **URAM (`80` blocks / `22.5 Mb`, single-clock only, NO `INIT`)**: `PMEM`/`DMEM`/`WMEM` (`168b` WMEM → 3×72b URAM), big accumulated `avg_buffer`s, **compressed RB `Gate-ID + VZ` table**, bring-up raw burst buffer (`MEM_PRIM="block"\|"ultra"`)<br>• **PL `ddr4_0` (`~25.5` BRAM MIG)**: Optional — **drop** for lean MVP; **keep as ONE unified DMA engine** (remove legacy `axis_buffer_ddr` + `axis_switch_ddr` maze) only for long continuous capture / multi-million-gate RB streaming |
| **Pulse & Long-RB Strategy** | FWFT Gapless Command FIFOs + **QubiC-style single base $\pi/2$ envelope + Virtual-Z** (10× less BRAM) + **real-time DRAG** + **Convergent Rounding/TPDF Dither** + **Look-Ahead Parallel IIR** Flux pre-distortion + **32-bit Compressed `Gate-ID + VZ` RB Streaming** (eliminates compile failures & cuts 5-core streaming BW from `4,000 MB/s` down to `~1,000 MB/s`!) |
| **Multi-Board & QEC Path** | • **Tier 1 (Phase 2–3)**: Reuse official **`XCOM`** (`arXiv:2603.18977`, FMC LVDS Data-Strobe, `< 100 ps` sync, `62–185 ns` all-to-all, 5–15 boards)<br>• **Tier 2 (Long-term R&D)**: ZCU216 `4× zSFP+/SFP28` (25G/28G GTY) → external Hub FPGA (100G QSFP28 RoCEv2 / PCIe P2P GPUDirect RDMA → Persistent CUDA Kernel) |
| **Python & Emulation** | Standalone **`python/qickv2/`** (zero `import qick`), PYNQ `.hwh` `bindto`, `QickProgramV2`/`AveragerProgramV2` UX + `QubiC-IR`-style timeline IR + `slab_qick_calib`-friendly API + Verilator/`xsim` cycle-accurate emulation |

---

## 2. Why Upgrade Upstream QICK? (RTL-Verified Bottlenecks & Fixes)

From direct inspection of `openquantumhardware/qick` (`0.2.436`), `qick_tprocv2_216_standard`, and `v24/mux8_7864_n9_pfb226_release`:

1. **`axis_signal_gen_v6/src/signal_gen.v` SFDR & SNR loss:**  
   L354 slices `[31:16]` (truncation + extra `÷2` = `-6 dB` SNR); L372 comment reads `// Rounding.` but actually truncates `[30 -: 16]`. → Fix with **Convergent Rounding + TPDF Dither** (note: DDS Compiler `.xci` is already `96 dB` SFDR; physical limit is 14-bit RF-DAC!).
2. **`axis_sg_mux8_v1` / `axis_sg_mixmux8_v1` limits:**  
   Accepts only `40-bit {mask, nsamp}` (no envelope → sinc sidelobes, no tProc-side freq/phase update, no HW sweep); `dds_top.v` L131 leaves `GAIN_REG` ungated by `WE_REG` and truncates `[30 -: 16]`; `sg_mux8.v` uses coarse `qsel` right-shifts (`>>0/1/2/3`). → Fix with **per-tone HW sweep (`f0 + df`)**, **shared edge window**, **atomic `WE_REG`**, **`1024-pt` interp ROM**, and **PAPR-aware scaling**.
3. **`axis_pfb_readout_v4` selectivity & truncation:**  
   Only **`7` taps/branch** (`8×8×7 = 448` prototype taps), `16-bit` internal FIR/FFT, pure truncation `[30 -: 16]` in `ddsprod.sv` L103–105, no `pkt_align`, and duplicated v3/v4 IP wrappers. → Fix with **`12–16+` taps/branch**, **`18–24 bit` internal width**, rounding, `pkt_align`, and one parameterized IP.
4. **Long RB `compile()` failures in `tProc v2`:**  
   All 6 official `qick_tprocv2_*_standard` BDs hardcode `PMEM_AW=12` (`4,096` instrs), `WMEM_AW=10` (`1,024` waves), `DMEM_AW=14` (`16,384` words), `LIFO DEPTH=8` (`_qproc_ips.sv`), and `asm_v2.py` L568 expands jumps into 2 instructions whenever `pmem_size > 2048`. → Fix immediately via **compressed `Gate-ID + VZ` playback** + **URAM-backed memories** + deeper `LIFO`.
5. **18× `sg_translator` + legacy buffer mazes + `96.4%` BRAM pressure:**  
   Real `v24` routed build hits **`1,041 / 1,080 BRAM (96.39%)`** and **`0 / 80 URAM`**. → Eliminate `sg_translator` via unified 128-bit command bus, drop legacy `mr_buffer_et` / `axis_buffer_ddr` switch mazes, and deploy URAM on single-clock deep buffers.

---

## 3. Unified 10-IP Hardware Architecture & Clock Tree

```mermaid
flowchart LR
    CLK["CLK104 245.76 MHz + SYSREF<br/>(RFDC MTS & XCOM &lt;100 ps)"]
    T_MUX["1× Readout Mux (DAC23/33)<br/>9.8304 GSPS, 4x/8x DUC<br/>Zone 1: Normal / Zone 2: Mix-Mode"]
    T_XY["7× Qubit XY (Tiles 2–3)<br/>9.8304 GSPS, 8x DUC (4 IQ/clk)<br/>4.5–5.2 GHz → 7.86432 GSPS"]
    T_FL["8× DC Fast Flux (Tiles 0–1)<br/>4.9152 GSPS, Mixer Bypass<br/>1x (16 real) / 2x (8 real)"]
    T_AD["Readout ADC (ADC20..21)<br/>2.4576 GSPS (x8 real / 2x 4 IQ)<br/>Zone 6: 6.144–7.373 GHz + Ext BPF"]
    FAB["Unified Fabric Clock Domain<br/>307.20 MHz (3.255 ns, 4:2:1 Ratio)<br/>Zero TX↔RX CDC"]

    CLK --> T_MUX & T_XY & T_FL & T_AD
    T_MUX & T_XY & T_FL & T_AD --> FAB
```

```mermaid
flowchart TB
    subgraph CTRL["Control & Sync (Phase 1: tProc v2 Shell → Phase 2: Distributed)"]
        HUB["1. qctrl_sync_hub<br/>48b t_global + MTS + SYNC_BARRIER<br/>+ XCOM Hooks (arXiv:2603.18977)"]
        SEQ["2. qctrl_local_seq (x5, Tile-Local)<br/>QubiC-like 72/128b ISA + HW Sweep<br/>+ Compressed RB Table (URAM) + Pauli Frame"]
        FBR["3. qctrl_feedback_router<br/>2-clk (~6.5 ns) 32-bit State Bus"]
        HUB --> SEQ
        FBR --> SEQ
    end

    subgraph TX["SSR Vectorized TX Plane (16 DACs @ 307.20 MHz)"]
        XY["4. qtx_xy_drive (x7, Tiles 2–3)<br/>FWFT Gapless FIFO + 4 IQ/clk<br/>+ DRAG + VZ + Rounding/TPDF"]
        FLUX["5. qtx_flux_drive (x8, Tiles 0–1)<br/>Real Baseband + M×M Crosstalk<br/>+ 8/16-lane Look-Ahead IIR + FIR"]
        MUX["6. qtx_ro_mux (x1, Tile 2/3)<br/>1/2/8/16-Tone + 1024-pt ROM (>90 dBc)<br/>+ Edge Window + CLEAR + HW Sweep"]
    end

    subgraph RX["Unified Dual-Mode 4-Tap RX Plane (ADC2 @ 307.20 MHz)"]
        DDC["7a. 2× Dyn-DDC + Upgraded PFB<br/>(12–16+ taps, 18–24b, pkt_align)"]
        PIPE["7b. qrx_mux_pipeline<br/>Tap A (Raw Pre-Mixer) → Tap B (Boxcar/MF)<br/>→ Tap C (|0>/|1>/|2> + 4b LLR, fb_en)"]
        CAP["8. qrx_capture_hub<br/>URAM Raw Burst + Unified DMA<br/>(+ Optional Single PL DDR4 Engine)"]
        DDC --> PIPE
        PIPE -->|"Tap A / B"| CAP
        PIPE -->|"Tap C (digital <20 ns)"| FBR
    end

    subgraph SCALE["Multi-Board & Long-Term QEC"]
        XCOM["9. XCOM / qlink_gty_mesh<br/>Tier 1: XCOM (FMC LVDS, &lt;185 ns)<br/>Tier 2: 4× zSFP+/SFP28 (25G GTY)"]
        QEC["10. qec_stream_bridge (External Hub FPGA)<br/>100G QSFP28 RoCEv2 / PCIe P2P → GPU"]
    end

    SEQ -->|"Unified 128-bit Cmd"| XY & FLUX & MUX & DDC
    PIPE -->|"Tap D"| XCOM
    FBR <--> XCOM
    XCOM <--> QEC
```

---

## 4. Realistic Resource Baseline & Verified Prototype Status (`xczu49dr`)

> [!WARNING]
> Do **not** linearly extrapolate standalone 1-sample/clk prototype timing to a full 16-DAC chip. Always benchmark against the real routed `v24` build below!

| Design / Build | LUTs (`/425,280`) | DSP48E2 (`/4,272`) | BRAM36 (`/1,080`) | URAM (`/80`) | Timing Status |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **`v24/mux8_7864_n9_pfb226` (Actual Routed)** | **156,662 (36.8%)** | **2,124 (49.7%)** | **1,041 (96.4%)** | **0 (0.0%)** | `WNS = +0.004 ns` (tight!) |
| **`m1m2_zcu216_core` (1-sample/clk Prototype)** | **1,490 (0.35%)** | **23 (0.54%)** | **3.5 (0.32%)** | **0 (0.0%)** | `WNS = -0.300 ns` @ `307.2 MHz` (`u_flux`, est. `281.3 MHz`) |
| **Full QICK 2.0 `qick2_216.bit` (Planning Est.)** | `~140k–210k (33–49%)` | `~1,100–1,600 (26–37%)` | `~200–350 (19–32%)` | `~20–50 (25–63%)` | **TBD — requires SSR OOC synth!** |

**Note on `qick2_rx_pipeline` (`90.49 dBc`):** That SFDR is the **digital NCO/DDC simulation SFDR** in Vivado `xsim`, not end-to-end analog loopback through ZCU216's 14-bit DAC/ADC.

![Verified Vivado 2023.1 QICK 2.0 1-sample/clk Prototype Waveforms](../../firmware/vivado_sim/fig/m1m2_1_all_tests.png)

**Current Prototype Gaps to Close First (Phase 0):**
1. `qtx_flux_predistort.sv`: upgrade from `1-sample/clk` (`WNS = -0.300 ns`) → **`8/16-lane Look-Ahead Parallel IIR` + short FIR + M×M crosstalk**, verify OOC `WNS ≥ 0` @ `307.20 MHz`.
2. `qtx_ro_mux_sweep.sv`: upgrade from `1-sample/clk` + `256-entry` ROM (`~48 dBc`) → **SSR `4/8 IQ/clk` + `1024-pt` interpolated ROM (`>90 dBc`) + shared edge window + atomic `WE_REG`**.
3. `qtx_gapless_xy.sv`: upgrade from `1-sample/clk` + `256-sample` BRAM → **SSR `4 IQ/clk` + Convergent Rounding + TPDF Dither**.

---

## 5. Standalone Python Stack (`python/qickv2/`)

- **Zero `import qick` dependency**, PYNQ `.hwh` `bindto` auto-binding, preserves `QickProgramV2` / `AveragerProgramV2` (`_initialize` / `_body`).
- **4-Layer Backend (inspired by `QubiC-IR` + `slab_qick_calib`):**
  1. `qickv2` Frontend (`declare_gen`, `set_readout_mode`, `set_flux_iir`, `add_loop`, `QickSweep1D`).
  2. Lightweight **Timeline IR** (Virtual-Z folding, overlap/alignment checks, auto-partitioning for Phase 2, **32-bit compressed `Gate-ID + VZ` RB compiler**).
  3. Target Assembler & `underrun`-aware DMA packer.
  4. Thin PYNQ HAL + Verilator/`xsim` cycle-accurate emulator.

---

## 6. De-Risked Rollout Roadmap

| Phase | Firmware Deliverable | Python / Verification Deliverable | Exit Gate |
| :--- | :--- | :--- | :--- |
| **Phase 0 (OOC Gate)** | Upgrade `qtx_flux_predistort`, `qtx_ro_mux_sweep`, `qtx_gapless_xy` to SSR + `1024-pt` ROM; confirm `MEM_PRIM="ultra"` wrappers | `xsim`/Verilator SSR testbenches + SFDR FFT checks | Every SSR IP hits **`WNS ≥ 0` @ `307.20 MHz`** OOC (else invoke `245.76 MHz` DAC fallback) |
| **Phase 1 (Shell + New Data Plane)** | **`qick2_216_p1.bit`**: Official ZCU216 PS/CLK104/RFDC/DMA + `tProc v2` (URAM `PMEM`/`DMEM`/`WMEM`) + Option B 16-DAC + 4-Tap RX (incl. raw pre-mixer Tap A) + optional single `ddr4_0` engine | Standalone `python/qickv2/` (`qick2_drivers.py`, `rf_sweep.py`, compressed `Gate-ID + VZ` RB player) | Bring up custom breakout board; verify analog SFDR/HD2/HD3, Zone 6 BPF, Flux step flatness, 10,000+ gate RB |
| **Phase 2 (Distributed Core + `XCOM`)** | **`qick2_216_p2.bit`**: Replace `tProc v2` with `qctrl_sync_hub` + `5× qctrl_local_seq` + `qctrl_feedback_router` + compressed RB streaming + `underrun` counter + `XCOM` interface | Timeline IR auto-partitioning + `SYNC_BARRIER` insertion + `qubic_emulator`-style sim | 10,000+ gate gapless RB (`0` underruns), `~200–400 ns` physical Active Reset, `< 100 ps` / `< 185 ns` two-board `XCOM` |
| **Phase 3 (Separate Bitstream)** | **`emission_1dac.bit`**: 1-DAC + 1-ADC, `4–8 GHz` single-freq `≤ 1 ns` (`2.4576 / 2.21184 GSPS` dual-rate, RFDC Fine NCO, `÷2` high-stopband FIR, real-time `⟨I⟩/⟨Q⟩/⟨I²+Q²⟩`) | Emission control & FFT/power-trace notebook | Verified noise floor & `0.81–0.90 ns` time resolution on custom board |
| **Phase 4 (Long-Term R&D, Multi-Quarter)** | `4× zSFP+/SFP28` (25G GTY) → External Hub FPGA with 100G QSFP28 RoCEv2 / PCIe P2P | GPUDirect RDMA + Persistent CUDA Kernel QEC decoder | Separate multi-month milestone (NOT a 4-week sprint!) |

---

## 7. Open Decisions Before Phase 1 Tape-Out

1. **PL `ddr4_0` in Phase 1:** Keep a **single unified `ddr4_0` engine** (for multi-second continuous capture / multi-million-gate RB), or **drop it** in Phase 1 MVP to save `~25.5` BRAM tiles and compile time?
2. **Flux IIR Pole Count:** Default **2 parallel exponential IIR poles + short FIR + M×M crosstalk** per channel (benchmark DSP/WNS in Phase 0), or 3–4 poles?
3. **Custom Breakout Board Check:** Confirm PG269 `DAC_Link_Coupling = DC` common-mode/VOP network on Tiles 0–1, wideband high-balance baluns on Tiles 2–3/ADC2, and swappable steep BPF (`>40–60 dB`) footprint before ADC2.
4. **Soft-Info Format:** Lock **2-bit hard state (`|0⟩/|1⟩/|2⟩`) + 4-bit signed Soft LLR** per shot.
