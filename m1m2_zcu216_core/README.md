# QICK 2.0 5-IP 核心 **1-sample/clk 原型** RTL、Vivado 2023.1 模擬波形與合成報告

> **狀態標註（2026-12-26 校對）**：本目錄為 **Phase 0 之前的 `1-sample/clk` 邏輯原型**（驗證演算法與控制語意用），**尚未升級為全晶片 RFDC 所需的 SSR（8/16 samples/clk）向量化版本**；正式全晶片規劃請見 [DESIGN_PLAN.md](../docs/DESIGN_PLAN.md)（v3.4；`qick2_216_p1` 已停用不可上板）。

本目錄已實作並驗證 5 大核心功能的 1-sample/clk 邏輯原型，透過 **Vivado 2023.1** 完成 `xsim` 自檢模擬（5/5 全過，0 Errors）與 **ZCU216 (`xczu49dr-ffvf1760-2-e`) @ `307.20 MHz`** 單體繞線。

---

## 1. 目前實作的原型模組與待升級項目

| 檔案 | 功能對應 | Phase 0 待升級項目 |
| :--- | :--- | :--- |
| `qtx_cmd_pkg.sv` | 統一 128-bit 指令匯流排（取代 `sg_translator`） | 對齊 32-bit 壓縮 RB `Gate-ID + VZ` 介面 |
| `qtx_gapless_xy.sv` | 16 層 FWFT FIFO + 0-Cycle Gapless RB + `256`-sample BRAM + 即時 DRAG + Virtual-Z | **升為 SSR `4 IQ/clk` + Convergent Rounding / TPDF Dither** |
| `qtx_flux_predistort.sv` | Flux Z 單極點 IIR 預失真 + 動態 DC Bias | **重寫為 8 lane、4 極點高解析 IIR @ `245.76 MHz`（最優先項目 `axis_flux_predist_v1`；Crosstalk 先移除）** |
| `qtx_ro_mux_sweep.sv` | 多音 Readout Mux TX + 硬體同步掃頻（目前使用 **`256-entry` ROM `~48 dBc`**） | **升為 SSR `4/8 IQ/clk` + `1024-pt` 插值 ROM (`>90 dBc` 數位) + 共享邊緣窗 + 原子 `WE_REG`** |
| `qrx_dyn_ddc.sv` | `1024-pt` 插值動態掃頻 RX DDC（`90.49 dBc` 為 **`xsim` 數位模擬 SFDR**，非類比迴路） | 串接升級版 PFB（`12–16+` taps、`18–24b`、`pkt_align`） |
| `qrx_mux_pipeline.sv` | Tap A (Raw) → Tap B (Boxcar/MF) → Tap C (3-State `\|0⟩/\|1⟩/\|2⟩` + 4b Soft LLR) | 補入 Tap A **全速 pre-mixer raw ADC** 路徑 |
| `qsys_m1m2_top.sv` | 整合頂層（內部純數位決策回饋 `< 20 ns`；**實體 Active Reset round-trip 約 `~200–400 ns`**） | 接進官方 ZCU216 PS/CLK104/RFDC 外殼 |

---

## 2. Vivado 2023.1 `xsim` 5 項功能驗證結果與波形圖

Vivado 波形視窗的截圖（說明在 [Vivado 模擬紀錄](../firmware/vivado_sim/README.md)第 7 節）：

![五項測試的全貌](../firmware/vivado_sim/fig/m1m2_1_all_tests.png)
![三個無縫 XY 脈衝](../firmware/vivado_sim/fig/m1m2_2_gapless_pulses.png)

1. **TEST 1（0-Cycle Gapless RB + 高斯 BRAM + DRAG + VZ）**：`PASS: 48/48 contiguous RB cycles with 0-cycle gap + DRAG + Virtual-Z!`
2. **TEST 2（Flux IIR 預失真）**：`PASS: Flux IIR pre-distortion peak=14500`
3. **TEST 3（Mux TX + Dyn-DDC RX 4 步硬體同步掃頻）**：`|IQ|²` = `414.1e9` / `414.5e9` / `408.8e9` / `409.0e9`
4. **TEST 4 & 5（Matched Filter + 3-State + Soft LLR + 純數位 `< 20 ns` 觸發）**：`|0⟩` (`llr=-5`)、`|1⟩` (`llr=+5`, Active Reset)、`|2⟩` (`llr=+7`, LRU)

---

## 3. ZCU216 (`xczu49dr-ffvf1760-2-e`) 實際繞線報告數據（Vivado 2023.1 @ `307.20 MHz`）

以下數字直接核對自 `routed_utilization_307m.rpt` 與 `routed_timing_307m.rpt`（已修正先前 README 寫成 `1,512` LUTs 的文字漂移）：

| 資源類型 | 實際用量（`routed_utilization_307m.rpt`） | ZCU216 總量 | 佔用率 |
| :--- | :---: | :---: | :---: |
| **CLB LUTs** | **1,490** | 425,280 | **0.35%** |
| **Block RAM (RAMB18)** | **3.5 Tiles (7×18K)** | 1,080 | **0.32%** |
| **URAM** | **0** | 80 | **0.00%** |
| **DSP48E2** | **23** | 4,272 | **0.54%** |

- **Post-Route Timing（`307.20 MHz`, 週期 `3.255 ns`）**：
  - **`WNS = -0.300 ns` / `TNS = -2.764 ns`**（**未收斂**；`16 / 7,161` failing endpoints，全落在 `u_flux` Stage 2，估計 `Fmax ≈ 281.3 MHz`）。
  - `WHS = 0.000 ns` / `THS = 0.000 ns`（`0 / 7,161` failing）；`WPWS = +1.085 ns`。
  - **切勿線性外推到全晶片！** 0.35% LUT 單體原型無法代表 16-DAC + PS + DDR4 + PFB + SSR 8/16-lane IIR 的真實擁塞；請以 [DESIGN_PLAN.md](../docs/DESIGN_PLAN.md) 的 Phase 0 SSR OOC 合成與 `v24` 真實基準（`mux8_7864_n9_pfb226_weight`：`1,042 BRAM / 2,160 DSP / 159,660 LUT / WNS +0.021 ns`）為準。
  - 完整報告見：`routed_timing_307m.rpt`、`routed_critical_paths.rpt`、`routed_utilization_307m.rpt`、`routed_status_307m.rpt`、`routed_drc_307m.rpt`。
