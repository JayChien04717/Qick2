# 單元七（真實實作規劃）：跳脫 QICK 框架的 10 顆核心自製 IP 藍圖

QICK 是一套非常優秀的開源教學與中小型實驗框架，但若從「現代超導量子電腦真實工程實作」的角度審視，QICK 現有 IP 實作有 4 個明顯的歷史包袱與瓶頸：

1. **介面碎片化**：為了相容不同世代的 Generator/Readout，官方 ZCU216 竟然塞了 **18 顆 `sg_translator`** 做格式翻譯，徒增邏輯與繞線負擔。
2. **單一集中式 tProc 造成繞線與時脈瓶頸**：一顆 `qick_processor` 拉十幾條線飛越整顆晶片，被迫插大量 `cdcsync` 與 `register_slice`，通道一多或拉高頻率就容易 Timing 爆掉。
3. **Readout 與 Buffer 過度割裂**：`dyn_readout`、`pfb_readout`、`avg_buffer`、`mr_buffer_et`、`ddr4` 之間塞滿 `axis_switch` 與 `broadcaster`，且缺乏原生「校正前 Raw/Boxcar → 校正後 Matched Filter → 3-State + Soft LLR」的一體化流水線。
4. **缺少現代超導核心硬體加速 IP**：缺少 **Flux 即時預失真（IIR/FIR）**、**硬體原生掃描**、以及 **GTY 多板低延遲網路 / QEC-GPU 橋樑**。

---

## 一、寫第一行 RTL 前先鎖死的兩條設計鐵律

1. **全系統統一指令封包格式（Unified 128-bit AXIS Command Bus）**：所有 TX / RX IP 吃同一種指令格式，**徹底消滅 `sg_translator`**。
2. **Tile-Local 時脈分區（能同源就同源）**：每個 RFDC Tile 旁配自己的輕量核心，把跨晶片長走線與跨時脈點壓到最少。

---

## 二、真實實作的 10 顆核心自製 IP 清單

```mermaid
flowchart TB
    subgraph CTRL["A. 控制與同步層 (3 顆)"]
        HUB["1. qctrl_sync_hub<br/>全域 64-bit 時基 / MTS / 同步"]
        SEQ["2. qctrl_local_seq (每 Tile 1 顆)<br/>區域時序 / 硬體掃描 / Pauli Frame"]
        FBR["3. qctrl_feedback_router<br/><5 ns 本地與跨板狀態路由"]
        HUB --> SEQ
        FBR --> SEQ
    end

    subgraph TX["B. 發射層 TX (3 顆，全吃統一 128-bit 指令)"]
        XY["4. qtx_xy_drive<br/>基頻 + 即時 DRAG + Virtual-Z"]
        FLUX["5. qtx_flux_drive<br/>動態 DC + 硬體 IIR/FIR 預失真"]
        ROMUX["6. qtx_ro_mux<br/>8~16 音動態多工 + 快速清腔"]
    end

    subgraph RX["C. 接收層 RX (2 顆，一體化四模式)"]
        ROPIPE["7. qrx_mux_pipeline<br/>PFB → 加權積分窗 → 3-State/LLR"]
        CAP["8. qrx_capture_hub<br/>統一 Raw / IQ / Avg DMA 匯聚"]
        ROPIPE -->|"Tap A/B"| CAP
        ROPIPE -->|"Tap C (<200 ns)"| FBR
    end

    subgraph QEC["D. 多板與 QEC-GPU 層 (2 顆)"]
        GTY["9. qlink_gty_mesh<br/>25G 固定延遲裸光纖互連"]
        BRIDGE["10. qec_stream_bridge (Hub FPGA)<br/>Round 對齊 + XOR + 100G RDMA/PCIe"]
    end

    SEQ --> XY & FLUX & ROMUX
    ROPIPE -->|"Tap D"| GTY
    FBR <--> GTY
    GTY <--> BRIDGE
```

### A. 控制與同步層（3 顆）
1. **`qctrl_sync_hub`（全域時基與 MTS 同步核心）**
   - **職責**：維護全系統 64-bit `t_global` 計數器、協調 RFDC MTS `SYSREF` 對齊、收發板間同步脈衝、統一送出零偏移 `arm / start / stop`。
   - **效益**：把「時間基準」與「執行緒」解耦，擴展到多核或多板時時間依然嚴格一致。
2. **`qctrl_local_seq`（輕量區域時序核，每個 RFDC Tile 配 1 顆）**
   - **職責**：貼近對應 Tile 擺放（局部繞線輕鬆跑 500 MHz+），只管旁邊的 4 路 DAC 或 1 組 Readout；支援精準 `wait(t)`、硬體參數掃描迴圈（自動掃頻/振幅/延遲/積分窗）、條件分支、以及內建 **Pauli Frame Register**。
3. **`qctrl_feedback_router`（超低延遲回饋交換器）**
   - **職責**：在 1–2 個 clock（< 5 ns）內把本板 Readout 的 2-bit 狀態（`|0⟩/|1⟩/|2⟩`）路由給所有 `qctrl_local_seq`（做 Active Reset / Leakage Reduction），並同步送往光纖。

### B. 發射層 TX（3 顆，全部相容統一指令格式）
4. **`qtx_xy_drive`（Qubit XY RF 專用產生器）**
   - **職責**：讀 BRAM 基頻包絡 → **硬體即時產生 DRAG 微分項**（省一半記憶體）→ **硬體 Virtual-Z 相位旋轉** → 交給 RFDC Hard NCO 上變頻。
5. **`qtx_flux_drive`（Qubit Flux Z 專用產生器 ＋ 即時預失真）**
   - **職責**：DC~500 MHz 基頻脈衝 ＋ 動態 DC 偏壓（避開 TLS）→ 串接 **4–6 階並聯硬體 IIR 指數補償 ＋ 短 FIR**，無論前面如何動態分支，輸出至低溫線路的永遠是補償後的平整方波。
6. **`qtx_ro_mux`（動態 8~16 音 Readout 產生器）**
   - **職責**：每音獨立控制頻率、相位、開關與多段包絡，支援快速腔體清空（CLEAR / Fast Depletion）。

### C. 接收層 RX（2 顆，徹底消滅 `axis_switch` 迷宮）
7. **`qrx_mux_pipeline`（一體化多工 Readout 引擎）**
   - **Stage 1（PFB / Dynamic DDC）**：1 拆 8~16 路 → **Tap A** 直接抓原始/降採樣波形調 TOF。
   - **Stage 2（可程式化加權積分窗）**：每路獨立 `t_start`、窗長 `L`、BRAM 複數權重 `w[k]`（校正前填 `1` = 普通 Boxcar 窗；校正後填最佳權重 = Matched Filter），雙緩衝零死區 → **Tap B** 輸出 I/Q 散點。
   - **Stage 3（3-State + Soft LLR 分類器）**：即時分辨 `|0⟩ / |1⟩ / |2⟩` 並輸出 4-bit Soft LLR → **Tap C** 本地回饋、**Tap D** 送 QEC。
8. **`qrx_capture_hub`（統一資料擷取與 DMA 匯聚器）**
   - **職責**：取代零散的 `avg_buffer` / `mr_buffer_et` / `ddr4_buffer`，依模式將 Tap A/B 資料加上封包標頭，經單一高頻寬 AXI-DMA / DDR4 Ring Buffer 回傳 Python。

### D. 互連與 QEC 層（2 顆）
9. **`qlink_gty_mesh`（固定延遲板間光纖鏈路 IP）**
   - **職責**：跑在 ZCU216 的 SFP28 / GTY（25G）上，無重傳、固定拍數的輕量 64b/66b 裸框協定，同時承載時間同步、跨板回饋與 Syndrome 上傳。
10. **`qec_stream_bridge`（中央 Hub FPGA 專用 QEC-GPU 橋樑）**
    - **職責**：依 `Round_ID` 對齊多板 Hard Bits + Soft LLR → 硬體 `XOR` 產生 Detection Events → 經 **100G CMAC + 硬體 RoCEv2/UDP（GPUDirect RDMA）** 或 **PCIe P2P** 直寫 GPU VRAM（配合 GPU Persistent Kernel），並廣播修正結果。

---

## 三、真實工程落地的 4 個階段（Milestone）

1. **Milestone 1（單板基礎閉環）**：只做 `qctrl_sync_hub` + 1 顆 `qctrl_local_seq` + `qtx_ro_mux` + `qrx_mux_pipeline` (Tap A/B) + `qrx_capture_hub` → 跑通「TOF → Boxcar 積分窗 → 畫 I/Q Blob → 升級 Matched Filter」。
2. **Milestone 2（完整單板量子控制＋本地回饋）**：補上 `qtx_xy_drive`、`qtx_flux_drive`（IIR 預失真）、`qrx_mux_pipeline` Stage 3 與 `qctrl_feedback_router` → 驗證 < 300 ns Active Reset 與 `|2⟩` Leakage Reduction。
3. **Milestone 3（多板同步）**：加入 `qlink_gty_mesh` + RFDC MTS → 驗證雙板 ZCU216 < 20 ps 相位同步與跨板條件觸發。
4. **Milestone 4（QEC-GPU 串流閉環）**：架上中央 Hub FPGA 與 `qec_stream_bridge` → 打通 1 μs cycle 級別的 GPUDirect RDMA + Persistent CUDA Kernel 解碼。
