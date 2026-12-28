# ZCU216 FPGA Top-Down 學習筆記與 QICK 2.0 設計計畫

以 QICK 官方 ZCU216 標準版專案（`firmware/projects/qick_tprocv2_216_standard`）為教材，並整合 **SchusterLab / Upstream QICK（含 `XCOM`）**、**LBNL QubiC 2.0** 與真實 `v24` 繞線報告，規劃完整 **QICK 2.0（`qick2_216.bit` + `python/qickv2/`）**。

---

## 核心架構審查文件 (Single Source of Truth)

- **[DESIGN_PLAN.md — QICK 2.0 Master Design Plan (v3.4)](./DESIGN_PLAN.md)**
  - **升級門檻**：以官方 `qick_tprocv2_216_rfbv2_standard` 為比較基準，**定案維持單一 ADC（`Tile 2 blk 2`）**；目標補齊 readout `1,024 / 4,096` 點、`2` 路 `dyn_readout`、flux `N=11`（`8.33 µs`）、XY `≥ 2 µs` 與 Tile 0 `9.58464 GSPS`（`2.5–4.31 GHz` 避開 Nyquist 鏡像）。
  - **目前方向**：以 `v24/mux8_7864_n9_pfb226_weight`（自行修改的版本，已收斂，`WNS = +0.021 ns`）為施工起點，Tiles 0–1 保留 7 路 XY＋1 路 `qick2_sg_mux8`（`4.5 BRAM / 292 DSP / 97.3 dBc`），Tiles 2–3 換成 8 路 `qick2_flux_predist`（4 極點高解析預失真；**Flux Crosstalk 先移除，等單路穩定後再評估**）。[Phase 1a](./firmware/projects/qick2_216_1a/README.md) 已完成全晶片繞線（`WNS = 0.000 ns`，符合時序但沒有餘裕）；**[Phase 1b](./firmware/projects/qick2_216_1b/README.md)（主線 v3.4，新 mux ＋ 單一 ADC ＋ Tile 0 `9.58 GSPS`）全晶片繞線通過（`WNS +0.002 ns`），已產生 `.bit`，還沒上板**。原雙 ADC 方案 [Phase 1c](./firmware/projects/qick2_216_1c/README.md) 與 `qick2_ro_select` 已封存（不列入主線）。**依計畫，所有功能離線測試完才上板。**Active Reset 先沿用官方 `tProc v2` 內建 `read_and_jump`。`qick2_216_p1` 已停用（`WNS = -0.617 ns` 且 Tiles 2/3 時脈差 2×，不可上板）；`emission_1dac.bit` 仍是之後的獨立專案。
  - 舊版 v2.1 保留在 [`archive/`](./archive/)。

---

## 學習與設計目錄

### 基礎教材（官方 ZCU216 導讀）
- [單元一：拆解 ZCU216 官方 Block Design](./01_block_design_overview.md)
  - [番外篇：專業系統工程師如何構思 DAC / ADC RFSoC 架構？](./01b_system_architecture_thinking.md)
- [單元二：製作與打包自己的 IP](./02_custom_ip.md)
- [單元三：時脈與 `.xdc` 約束](./03_clocks_and_xdc.md)
- [單元四：佈局、繞線（Place & Route）實務與報告判讀](./04_place_route_and_timing.md)

### QICK 2.0 升級計畫（以 DESIGN_PLAN.md v3.4 為準）
- [單元五（進階系統架構）：多板同步（`XCOM` / GTY）與遠期 QEC-GPU 解碼](./05_quantum_qec_architecture.md)
- [單元六（前沿架構設計）：超導量子 FPGA 系統與五大 IP 群組藍圖](./06_nextgen_superconducting_fpga_ip.md)
- [單元七（真實實作規劃）：跳脫 QICK 框架的 10 顆核心自製 IP 藍圖](./07_custom_ip_architecture_plan.md)
- [單元八（軟體與編譯器架構）：`python/qickv2/`、QubiC-IR 啟發多核編譯與壓縮版長 RB](./08_compiler_and_gapless_rb.md)
- [單元九（架構總審視）：對標 SchusterLab / Upstream QICK 與 QubiC 2.0 路線圖](./09_qick2_audit_and_bitstream_roadmap.md)
- [單元十（ZCU216 16-DAC 實作規格）：通道、時脈樹、記憶體與 `v24` → v3.4 改動清單](./10_zcu216_16dac_qick2_floorplan.md)
- [單元十一（Phase 2 詳細設計）：分散式 `qctrl_local_seq`、壓縮版無限長 RB 與多核 IR 編譯器](./11_phase2_distributed_sequencer_and_compiler.md)
- [單元十二（URAM 深度分析）：為什麼官方 QICK 不用 URAM，以及何時適合用](./12_uram_analysis_and_md_review.md)

### 原型實作與驗證
- [實戰專案：`m1m2_zcu216_core` 1-sample/clk 邏輯原型、Vivado 模擬波形與繞線報告](./m1m2_zcu216_core/README.md)
- [已封裝 IP：`qick2_rx_pipeline`（雙時脈 CDC 修正與 `90.49–91.66 dBc` 數位 DDC 驗證）](./firmware/ip/qick2_rx_pipeline/README.md)
- [已驗證 IP：`qick2_flux_predist`（8-lane 4 極點高解析預失真，`WNS = +1.417 ns`）](./firmware/ip/qick2_flux_predist/README.md)
- [已驗證 IP：`qick2_sg_mux8`（精簡 8-tone Mux，`4.5 BRAM / 97.3 dBc`）](./firmware/ip/qick2_sg_mux8/README.md)
- 全晶片專案：[Phase 1a（8 路 flux，已繞線）](./firmware/projects/qick2_216_1a/README.md)｜**[Phase 1b（主線 v3.4，已繞線）](./firmware/projects/qick2_216_1b/README.md)**｜*已封存*：[Phase 1c（雙 ADC 紀錄）](./firmware/projects/qick2_216_1c/README.md)・[`qick2_ro_select`](./firmware/ip/qick2_ro_select/README.md)
- **[Vivado 模擬紀錄（1b 主線，波形視窗截圖）](./firmware/sim_record/README.md)**：mux、flux 預失真、8-tone readout，以及 Python 驅動到 RTL 的比對結果
- 早期 IP 的模擬結果圖（用 xsim 輸出的數據繪製，不是 Vivado 截圖；這些 IP 沒有用在 1b）：[SFDR 升級前後對照 (`+37.32 dB`)](./firmware/ip/sfdr_before_after.png)｜[Mux 1/2/8-tone + TX→RX Loopback](./firmware/ip/mux_tx_rx_verify.png)

---

## Top-Down 五層全景圖（從 Python 到 `.bit`）

1. **應用層（Python + `.bit` / `.hwh`）**：`python/qickv2/` 透過 `.hwh` 自動探索硬體、設定位址與時脈；`.bit` 為燒進 FPGA 的二進位組態檔。
2. **系統組裝層（Block Design）**：整合 PS（ARM/Linux）、PL（FPGA 邏輯）與 RFDC（高速 DAC/ADC）；控制面走 **AXI-Lite**、資料面走 **AXI-Stream + DMA**。
3. **IP 積木層**：`src/` + `component.xml` + `xgui/`。
4. **約束層（`.xdc`）**：實體腳位（`ios.xdc`）與時脈/CDC 約束（`timing.xdc`）。
5. **合成與繞線層**：Synthesis → Place & Route（Timing Closure `WNS ≥ 0`）→ Write Bitstream。
