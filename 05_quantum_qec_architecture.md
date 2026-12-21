# 單元五（進階系統架構）：從 ZCU216 優化到多板同步與 QEC-GPU 解碼

如果站在量子硬體系統架構師的角度，要以 QICK / ZCU216 為基礎重新設計並升級成可擴展至 **多板卡同步** 與 **即時量子錯誤更正（QEC）** 的控制系統，以下是最核心的四大架構演進方向。

---

## 1. DAC / ADC 通道特化分工（不要一顆萬用 IP 撐全部）

不同物理控制線的需求差異極大，若全部塞同一種 Signal Generator 會浪費大量 DSP 與 BRAM，應拆成三種特化鏈：

### ① Readout Mux 鏈（多工讀取核心）
- **TX 端（Dynamic Mux）**：升級 `mixmux8` / `mixmux16`，讓每個 tone 具備獨立的振幅包絡與相位控制（支援多段式快速腔體清空 Cavity Reset）。
- **RX 端（PFB + 硬體狀態分類器）**：在 `axis_pfb_readout` 後方直接串接一顆 **Single-Shot Discriminator IP**（硬體做旋轉 + 門檻判定，將 64-bit I/Q 直接壓縮成 1-bit `0/1` 或 2-bit `|0>/|1>/|2>`）。
  - **關鍵效益**：對 QEC 與即時回饋來說，頻寬需求直接下降 **32–64 倍**，延遲也大幅縮減。

### ② Qubit RF Drive 鏈（XY 脈衝，4–6 GHz）
- 需要高時間解析度、DRAG 修正與 Virtual-Z 相位追蹤。
- **優化策略**：盡量善用 **RFDC 內建的硬體 NCO 與內插器（Hard Mixer）** 做上變頻，FPGA 邏輯只負責低速的**基頻包絡（Baseband Envelope）＋ Virtual-Z 相位累加**，大幅省下 FPGA 的 DSP 與 LUT 資源。

### ③ Qubit Flux Drive 鏈（Z 脈衝，DC ~ 500 MHz）
- 物理痛點完全不同：不需要 GHz 載波，但極度需要 **DC 偏壓穩定** 與 **低溫線路失真補償（Pre-distortion）**。
- **必加新 IP — `axis_flux_predistort`（硬體即時 IIR + FIR 濾波器）**：
  - 傳統做法在 Python 預先算好補償波形，但在動態回饋或長時間 QEC 實驗下無法事先算死。
  - 將多組並聯指數衰減 IIR 濾波器直接做成硬體 IP 串在 Flux DAC 前，無論前面 tProc 怎麼動態發射脈衝，輸出都能即時保持平整。

---

## 2. tProcessor 架構升級：從「單一中央大核」到「主從分散式微核心」

當通道數擴大，單一顆 `qick_processor` 會遇到兩大瓶頸：**指令發射頻寬不足**、以及**控制線拉滿整顆晶片導致繞線 Timing 爆掉**。

- **優化架構（Master + Tile-Local Sequencers）**：
  - 拆成 **1 顆中央協調核心（Global Branch / Sync Controller）** ＋ **多顆貼近各 DAC/ADC Tile 擺放的小型本地核心（Local Sequencer）**。
  - **好處**：高速走線全部侷限在局部區域（Timing 輕鬆收斂），各組 Qubit 可平行獨立運作，只在需要跨區同步或 QEC 分支時與中央核心對齊。

---

## 3. 多板卡同步（Multi-Board Synchronization）

從 1 張 ZCU216 擴展到數十張板卡，必須同時解決三個層次的同步：

1. **類比時脈與相位同步（RF Phase Sync — RFDC MTS）**：
   - 所有板子共用同一組低抖動參考時脈（經由分配器進各板 CLK104）與共用的 `SYSREF` 脈衝，開啟 Xilinx **MTS（Multi-Tile Synchronization）**，將所有板卡 DAC/ADC 的分頻相位鎖死在數十 ps 內。
2. **數位時間戳同步（Global Counter Sync）**：
   - 利用 ZCU216 的 **SFP28 / GTY 高速光纖收發器（10–25 Gbps）** 組成星狀或樹狀拓撲，透過固定延遲鏈路同步所有板卡的 tProc 全域計時器 `t_global`。
3. **板間低延遲回饋匯流（Inter-Board Syndrome Bus）**：
   - 走 GTY 裸協定光纖直連，**完全不經過 ARM CPU 或 Linux 網路堆疊**，在 ~100–200 ns 內將各板卡的測量結果匯聚到中央節點。

---

## 4. QEC 階段：如何把資料低延遲送給 GPU 做 Decode？

超導量子位元的 QEC 單一週期僅約 **1 μs**，絕對不能走傳統的 `DMA → ARM Linux → Python → TCP/IP → GPU`（光是作業系統與網路堆疊就會耗掉數十～數百 μs）。

```mermaid
flowchart LR
    ADC["多張 ZCU216 ADC"] --> PFB["PFB Readout +<br/>硬體 1-bit 分類器"]
    PFB --> PACK["Bit-Packing +<br/>XOR Detection Event"]
    PACK -->|GTY 光纖匯聚<br/>~100-200 ns| AGG["中央匯聚 FPGA"]
    AGG -->|L1 簡易錯誤<br/>直接硬體解碼| FB["即時回饋廣播<br/>給各板 tProc"]
    AGG -->|25G/100G UDP/RDMA<br/>GPUDirect 繞過 CPU| GPU["GPU 解碼器<br/>(MWPM / ML Decoder)"]
    GPU -->|修正決策 /<br/>Pauli Frame 更新| AGG
```

### 三大關鍵設計
1. **FPGA 端極致壓縮（Syndrome Extraction on FPGA）**：
   - ADC → PFB → **硬體 1-bit 狀態分類器** → **Bit-Packing IP**（64 個 ancilla 測量結果壓成 1 個 64-bit word）→ 硬體直接與上一輪做 `XOR` 產生 **Detection Event**，只送出最精簡的錯誤徵兆。
2. **繞過 CPU / OS 的超低延遲通道**：
   - **方案 A（機房主流）：FPGA 裸光纖 UDP / RoCEv2 → NVIDIA ConnectX → GPUDirect RDMA**，封包直接寫入 GPU VRAM，完全繞過 Linux Kernel 與主機 CPU（延遲可壓在 ~1–3 μs）。
   - **方案 B（直連極速）：PCIe Gen4/Gen5 + GPUDirect P2P**，中央匯聚 FPGA 直接透過 PCIe DMA 寫進同主機板的 GPU 記憶體（延遲可 < 1 μs）。
   - **方案 C（分層混合解碼）**：簡單孤立錯誤在中央 FPGA 上用硬體解碼 IP（如 Union-Find）於 < 200 ns 內解掉；複雜錯誤才送 GPU 跑高精度解碼。
3. **回饋與 Pauli Frame 管理**：
   - Surface Code 中多數 Pauli 錯誤只需更新 **Pauli Frame**，不必每輪都打物理修正脈衝；僅在非 Clifford 閘（如 T gate）需要條件分支時，才由 GPU 經同一條低延遲通道將決策寫回中央 FPGA，廣播給各板 tProc 執行。
