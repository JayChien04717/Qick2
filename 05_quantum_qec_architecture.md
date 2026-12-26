# 單元五（進階系統架構）：從 ZCU216 優化到多板同步與 QEC-GPU 解碼

> **版本狀態**：v3.0（2026-12-26，衝突處已對齊 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md)）。多板同步與 QEC 屬於 Phase 2b 之後的規劃。

如果站在量子硬體系統架構師的角度，要以 QICK / ZCU216 為基礎重新設計並升級成可擴展至 **多板卡同步** 與 **即時量子錯誤更正（QEC）** 的控制系統，核心架構演進如下。

---

## 1. DAC / ADC 通道特化分工 ＋ 雙 Bitstream 策略

不同物理控制線的需求差異極大，若全部塞同一種 Signal Generator 會浪費大量 DSP 與 BRAM，應拆成三種特化鏈：

### ① Readout Mux 鏈（多工讀取核心）
- **TX 端（Dynamic Mux）**：升級 `mixmux8` / `mux8`，加入 **per-tone 硬體掃頻**、**共享輕量邊緣窗（降旁瓣）**、**`1024-pt` 插值 ROM**、與多段式 **CLEAR 快速清腔**，並修正 `GAIN_REG` 同步鎖存與 `qsel` 粗暴右移。
- **RX 端（升級版 PFB + 硬體狀態分類器）**：升級 `axis_pfb_readout`（`12–16+` taps/branch、`18–24 bit` 內部精度、`pkt_align`、修 `ddsprod.sv` 截斷），後接 **Single-Shot Discriminator IP**（硬體做旋轉／GMM／超平面判定，壓縮為 2-bit `|0⟩/|1⟩/|2⟩` + 4-bit Soft LLR），頻寬需求下降 **16–64 倍**。

### ② Qubit RF Drive 鏈（XY 脈衝，搭配自製寬頻 Balun 轉接板）
- RFDC 用 real bypass 模式直接合成：`7.86432 GSPS` 可用 `0.05–3.54` 與 `4.33–7.47 GHz`；Tile 0 之後改以 `9.58464 GSPS` 編譯，補到 `8 GHz`。
- 兩個 Nyquist zone 都會有鏡像，掃頻時要用可切換濾波器，或以兩種取樣率比對，避免誤判成 qubit。
- FPGA 邏輯專注基頻包絡、**單一基底 $\pi/2$ 波重用 + Virtual-Z（借鏡 QubiC 2.0）**。DRAG 直接寫進 I/Q 波形；官方 `signal_gen.v` 的截斷問題等時序有餘裕再修。

### ③ Qubit Flux Drive 鏈（Z 脈衝，DC ~ 2 GHz）
- **硬體層**：搭配自製 **DC-coupled** 轉接板（主動差動轉單端放大＋符合 PG269 `DAC_Link_Coupling = DC` 共模/VOP 規範，**不可接磁性 Balun**）。
- **FPGA 層（`qtx_flux_drive`）**：去掉 DDS（純實數基頻），Phase 1 先做 **4 極點高解析 IIR**（18-bit 係數、48-bit 狀態），短 FIR 為選配，**M×M Crosstalk 矩陣延到 Phase 2**，無論動態分支怎麼跑都能維持平整脈衝。

### ④ 獨立第二顆 Bitstream（之後再做）
- 若需要 **`4–8 GHz` 單頻、`≤ 1 ns` 時間解析度、最低雜訊底的光發射偵測**，**獨立做 `emission_1dac.bit`**（只開 1 DAC + 1 ADC、關閉其餘 Tile 與邏輯，免類比 Mixer 靠雙時脈 `2.4576 / 2.21184 GSPS` + 外部 BPF + RFDC Fine NCO + `÷2` 高阻帶 FIR），不要混進 16-DAC 量子控制 `.bit` 裡。

---

## 2. tProcessor 與記憶體分層升級

- **控制核心演進**：
  - **Phase 1**：沿用 `tProc v2` 外殼（降低風險、快速驗證新資料面），記憶體沿用 v24 的 BRAM 配置；需要長 RB 時再把 **`PMEM` / `DMEM` / `WMEM`** 搬進 **URAM**。
  - **Phase 2**：拆成 **1 顆 `qctrl_sync_hub` + 多顆貼近各 Tile 的 `qctrl_local_seq` + `qctrl_feedback_router`**（借鏡 QubiC 2.0），時脈依 v3.0 重新規劃（RF `491.52`、flux `245.76`、ADC `307.20 MHz`）。
- **三層記憶體分工**：**BRAM**（需 `INIT` ROM、雙時脈 FIFO、短包絡） / **URAM**（單時脈大記憶體、壓縮 RB `Gate-ID + VZ` 表、大 `avg_buffer`、raw burst） / **PL `ddr4_0`**（選配：統一成單一 DDR4 DMA 引擎，拔除舊 `axis_buffer_ddr` + `axis_switch_ddr` 迷宮）。

---

## 3. 多板卡同步：兩層務實路線

1. **Tier 1（Phase 2–3，優先沿用官方現成成果）：`XCOM`（`arXiv:2603.18977`）**
   - 直接複用本 repo 已有完整文件與驅動的 **`XCOM`**（FMC LVDS Data-Strobe 全網狀拓撲），達成 **`< 100 ps` 無漂移同步** 與 **`62–185 ns` 確定性全對全通訊**（支援 5–15 張 ZCU216），不用從零重造板間協定！
2. **Tier 2（遠期 QEC 擴展，獨立多季專案）：GTY 25G + 外部 Hub FPGA**
   - 依 **UG1390**，ZCU216 板載 **`4× zSFP+/SFP28`（25G/28G GTY，無原生 100G QSFP28）**，因此未來百板級擴展時由 ZCU216 經 25G 裸框光纖匯聚到**獨立的中央 Hub FPGA**（具備 100G QSFP28 / PCIe Gen4/5）。

---

## 4. QEC 階段：低延遲送往 GPU 解碼（遠期 Phase 4）

超導 QEC 單輪僅約 **~1 μs**，不能走 `DMA → ARM Linux → TCP/IP → GPU`。

```mermaid
flowchart LR
    ADC["多張 ZCU216 ADC"] --> PFB["升級版 PFB +<br/>硬體 GMM / 3-State + Soft LLR"]
    PFB --> PACK["Bit-Packing +<br/>XOR Detection Event"]
    PACK -->|Tier 1: XCOM (&lt;185 ns)<br/>Tier 2: 25G GTY 裸光纖| AGG["中央匯聚 Hub FPGA"]
    AGG -->|L1 簡易錯誤<br/>直接硬體解碼| FB["廣播 Pauli Frame /<br/>條件回饋給各板"]
    AGG -->|Hub FPGA: 100G RoCEv2 / PCIe P2P<br/>GPUDirect 繞過 CPU| GPU["GPU 解碼器<br/>(Persistent CUDA Kernel)"]
    GPU -->|修正決策 / Pauli Frame| AGG
```

- **延遲口徑提醒**：FPGA 內部純數位判斷僅 `< 20 ns`，但**實體 Active Reset round-trip**（含 RF 纜線、諧振腔 ringdown、RFDC/PFB 管線與 CDC）約 **`~200–400 ns`**；至於 `100G RoCEv2 + GPUDirect RDMA + Persistent CUDA Kernel` 屬於獨立的多個月期研發階段，不列入 Phase 1–2 的基礎時程。
