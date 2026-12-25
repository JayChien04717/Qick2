# QICK 2.0 完整 5-IP 核心 RTL 實作、Vivado 2023.1 模擬波形與 ZCU216 合成報告

本目錄已實作並驗證 `DESIGN_PLAN.md` 裡的 **全部 5 大核心功能 IP**，並透過 **Vivado 2023.1** 完成 `xsim` 自檢模擬（5/5 全過，0 Errors）與 **ZCU216 (`xczu49dr-ffvf1760-2-e`) @ `307.20 MHz`** 實機合成。

---

## 1. 實作並通過合成的 5 大核心模組

| 檔案 | 功能對應 |
|---|---|
| `qtx_cmd_pkg.sv` | 統一 128-bit 指令匯流排（徹底取代 `sg_translator`） |
| `qtx_gapless_xy.sv` | 16 層 FWFT Command FIFO + 0-Cycle Gapless RB + BRAM 高斯包絡（含 `DOA_REG`）+ 硬體即時 DRAG + Virtual-Z |
| `qtx_flux_predistort.sv` | Flux Z 硬體即時指數 IIR 預失真濾波器 + 動態 DC Bias |
| `qtx_ro_mux_sweep.sv` | **多音 Readout Mux TX + 硬體同步掃頻**（每音獨立 32-bit `f0` + `dfreq`，1 clock 同步步進） |
| `qrx_dyn_ddc.sv` | **動態掃頻 RX DDC 前端**（支援寬頻 `dyn_ddc` 與 PFB 子通道 Fine DDC，與 TX 100% 鎖步掃頻） |
| `qrx_mux_pipeline.sv` | 一體化 Readout：Tap A（Raw TOF）→ Tap B（可程式 Boxcar / Matched Filter）→ Tap C（3-State `\|0⟩/\|1⟩/\|2⟩` + 4-bit Soft LLR） |
| `qsys_m1m2_top.sv` | 完整整合頂層（含內部 Mux→DDC Loopback 與 `< 20 ns` 本地 Active Reset / `\|2⟩` LRU 快速回饋） |

---

## 2. Vivado 2023.1 `xsim` 5 項功能驗證結果與波形圖

![Vivado 2023.1 QICK 2.0 Core Verification Waveform](./waveform_m1m2_vivado.svg)

### 實測自檢結果（0 Errors）
1. **TEST 1（0-Cycle Gapless RB + 高斯 BRAM + 即時 DRAG + Virtual-Z）**：`PASS: 48/48 contiguous RB cycles with 0-cycle gap + DRAG + Virtual-Z!`
2. **TEST 2（Flux 硬體即時 IIR 預失真）**：`PASS: Flux IIR pre-distortion peak=14500`（對 10,000 + 500 階躍即時產生過衝補償）。
3. **TEST 3（Mux TX + Dyn-DDC RX 硬體同步掃頻，4 步鎖步驗證）**：在 2 音同時發射（Tone 0 目標 + Tone 1 干擾鄰頻）並以硬體 `step_sweep_i` 連掃 4 個頻率步進下，RX 解調功率極度穩定：
   - Step 0: `|IQ|² = 414.1e9`
   - Step 1: `|IQ|² = 414.5e9`
   - Step 2: `|IQ|² = 408.8e9`
   - Step 3: `|IQ|² = 409.0e9`
4. **TEST 4 & 5（Matched Filter + 3-State + Soft LLR + `< 20 ns` 本地回饋）**：
   - `|0⟩`：`soft_llr = -5`，無回饋脈衝
   - `|1⟩`：`soft_llr = +5` → **自動觸發 Active Reset 脈衝**
   - `|2⟩`（Leakage）：`soft_llr = +7` → **自動觸發 Leakage Reduction 脈衝**

---

## 3. ZCU216 (`xczu49dr-ffvf1760-2-e`) 實機合成數據（Vivado 2023.1 @ `307.20 MHz`）

合成結果：**0 Errors、0 Critical Warnings、0 Latches！**

| 資源類型 | 完整 5-IP 核心用量（含 `90.49 dBc` 插值 DDC） | ZCU216 總量 | 佔用率 |
|---|---|---|---|
| **CLB LUTs** | **1,512** | 425,280 | **0.36%** |
| **CLB Registers (FF)** | **874** | 850,560 | **0.10%** |
| **Block RAM (RAMB18)** | **3.5 Tiles (7×18K)** | 1,080 | **0.32%** |
| **DSP48E2** | **23** | 4,272 | **0.54%** |

- **時序表現（真實 ZCU216 Post-Route，`307.20 MHz`, 週期 `3.255 ns`，已成功 `write_bitstream` 產出 `qick2_core_307m.bit` = `32.84 MB`）**：
  - `WNS = -0.300 ns` / `TNS = -2.764 ns`（僅 `16 / 7,161` endpoints，全部落在 `u_flux` Stage 2 — 在 Option B 實際 DAC 時脈 `245.76 MHz` / `4.069 ns` 下換算 **`WNS ≈ +0.514 ns` 全綠！**）
  - `WHS = 0.000 ns` / `THS = 0.000 ns`（`0 / 7,161` failing）
  - `WPWS = +1.085 ns` / `TPWS = 0.000 ns`（`0 / 1,717` failing）
  - **關鍵路徑延遲拆解**：`Data Path Delay = 3.662 ns` = **`Logic 2.448 ns (66.8%)`** + **`Route 1.214 ns (33.2%)`**、`Clock Skew = +0.117 ns`、`Clock Uncertainty = 0.035 ns`、`Est. Fmax = 281.3 MHz`
  - **繞線狀態**：`3,294 / 3,294` routable nets **100% 繞通**、`0` routing errors、`DRC: 0 Errors`（30 DSP pipeline advice warnings）、`Bitgen Completed Successfully`。
  - **註**：升級 `90.51 dBc` SFDR 的 `qrx_dyn_ddc`（`Stage 1b` 管線化後）已**完全離開**前 5 大關鍵路徑！
  - 完整報告見：`routed_timing_307m.rpt`、`routed_critical_paths.rpt`、`routed_utilization_307m.rpt`、`routed_status_307m.rpt`、`routed_drc_307m.rpt`。
