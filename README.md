# ZCU216 FPGA Top-Down 學習筆記

以 QICK 官方 ZCU216 標準版專案（`firmware/projects/qick_tprocv2_216_standard`）為教材，由上而下（Top-Down）理解 FPGA 的系統架構、IP 製作、時脈約束與繞線流程。

---

## 核心架構審查文件 (Design Review Document)

- **[DESIGN_PLAN.md — QICK 2.0 Architecture & Engineering Design Plan (For Peer Review)](./DESIGN_PLAN.md)**

---

## 學習與設計目錄

- [單元一：拆解 ZCU216 官方 Block Design](./01_block_design_overview.md)
  - [番外篇：專業系統工程師如何構思 DAC / ADC RFSoC 架構？](./01b_system_architecture_thinking.md)
- [單元二：製作與打包自己的 IP](./02_custom_ip.md)
- [單元三：時脈與 `.xdc` 約束](./03_clocks_and_xdc.md)
- [單元四：佈局、繞線（Place & Route）與 Timing 報告實務](./04_place_route_and_timing.md)
- [單元五（進階系統架構）：從 ZCU216 優化到多板同步與 QEC-GPU 解碼](./05_quantum_qec_architecture.md)
- [單元六（前沿架構設計）：面向未來 5 年的 Advanced Superconducting Qubit FPGA 系統與 IP 藍圖](./06_nextgen_superconducting_fpga_ip.md)
- [單元七（真實實作規劃）：跳脫 QICK 框架的 10 顆核心自製 IP 藍圖](./07_custom_ip_architecture_plan.md)
- [單元八（軟體與編譯器架構）：保留 QICK 風格的後端設計、多核編譯與 Gapless 長 RB 實現](./08_compiler_and_gapless_rb.md)
- [實戰專案：M1 + M2 ZCU216 核心 RTL、Vivado 模擬波形與合成報告](./m1m2_zcu216_core/README.md)
- [單元九（架構總審視）：對標 SchusterLab / QubiC 2.0 與真正產出整顆 `qick2_216.bit` 路線圖](./09_qick2_audit_and_bitstream_roadmap.md)
- [單元十（ZCU216 全晶片 16-DAC 規格書）：1 路 Readout Mux + 半數 RF + 半數 Flux 的時脈與資源配置](./10_zcu216_16dac_qick2_floorplan.md)
- [單元十一（Phase 2 詳細設計）：分散式區域時序核、Ping-Pong 無限長 RB 與多核 Timeline IR 編譯器](./11_phase2_distributed_sequencer_and_compiler.md)

---

## Top-Down 五層全景圖（從 Python 到 `.bit`）

### 第 1 層：應用層（Python + `.bit` / `.hwh`）
你在 ZCU216 上跑 QICK 時，PYNQ 會載入一對檔案：
- **`qick_216.bit`**：燒進 FPGA 的硬體設定檔，決定晶片內可程式化邏輯與連線的實際狀態。
- **`qick_216.hwh`**：給 Python 看的硬體地圖，記錄有哪些 DAC/ADC、每顆 IP 的名稱與記憶體位址。

對應檔案：`firmware/projects/qick_tprocv2_216_standard/out/qick_216.bit`、`qick_216.hwh`

### 第 2 層：系統組裝層（Block Design = 積木電路圖）
ZCU216 是一顆 **RFSoC**，在同一顆晶片裡整合了：
1. **PS（Processing System）**：ARM CPU，跑 Linux 與 Python。
2. **PL（Programmable Logic）**：FPGA 區域，放 tProc、波形產生器、Readout、Buffer。
3. **RFDC（RF Data Converter）**：高速 DAC / ADC。

在 Vivado 裡像拼積木一樣把 IP 連起來，主要使用兩種匯流排：
- **AXI-Lite（控制線）**：CPU 讀寫各 IP 暫存器（慢但好控制）。
- **AXI-Stream / AXIS（資料高速公路）**：高速即時波形與 IQ 串流（不經過 CPU）。

對應檔案：`firmware/projects/qick_tprocv2_216_standard/bd_2023-1.tcl`、`proj.tcl`

### 第 3 層：IP 積木層（程式碼 + 包裝盒）
一顆 IP 的本質是「硬體程式碼 + 介面規格書 + GUI 設定檔」，例如 `firmware/ip/qick_vec2bit`：
- `src/`：Verilog / SystemVerilog / VHDL 原始碼。
- `component.xml`：定義 Port 介面與可調參數。
- `xgui/`：Vivado 畫布上雙擊該 IP 時顯示的設定視窗。

`proj.tcl` 會將整個 `firmware/ip` 資料夾掛載為 IP Repository，讓 Block Design 可以直接取用。

### 第 4 層：約束層（Constraints / `.xdc`）
告訴 Vivado 實體接腳與時序規則：
- **`ios.xdc`**：外部訊號對應到晶片哪一根實體腳位（例如 PMOD）。
- **`timing.xdc`**：定義多組時脈（`clk_axi`、`clk_core`、`clk_dac0/2`、`clk_adc2`、`clk_ddr4`）之間的非同步關係與例外路徑。

### 第 5 層：合成與繞線層（Synthesis → Place & Route → Bitstream）
1. **Synthesis（合成）**：把 IP 程式碼轉成 FPGA 基本元件（LUT、FF、DSP、BRAM）。
2. **Implementation（佈局 Place + 繞線 Route）**：把元件擺進晶片實體座標並連上金屬走線，檢查每條路徑是否都能在一個 clock 週期內跑完（Timing Closure，`WNS >= 0`）。
3. **Write Bitstream**：全部合法且時序過關後，輸出最終的 `.bit` 與 `.hwh`。
