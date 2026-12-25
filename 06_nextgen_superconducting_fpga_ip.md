# 單元六（前沿架構設計）：面向未來 5 年的 Advanced Superconducting Qubit FPGA 系統與 IP 藍圖

量子計算近十年已從「幾顆 Qubit 手動調參數（Rabi / Ramsey）」演進到「百顆以上 Qubit 全自動校正、Mid-Circuit Measurement、洩漏態（Leakage）抑制、與即時容錯解碼（Real-Time QEC）」。若要從頭設計一套**面向未來的超導量子 FPGA 控制架構**，底層 IP 必須針對這些新趨勢重新設計。

---

## 一、先看未來 5 年的 5 大需求轉折（決定 IP 怎麼設計）

1. **百顆 Qubit 全自動快速校正（Fast Autonomous Tune-up）**：不能為了從「看原始波形」切換到「單發讀取」就重燒 `.bit`，且需要硬體原生掃描（Hardware Sweep）把校正時間從幾十分鐘壓到秒級。
2. **從二態（`|0⟩/|1⟩`）走向多態與洩漏管理（`|0⟩/|1⟩/|2⟩` + Soft Info）**：超導 QEC 必須即時偵測跳到 `|2⟩` 的 Leakage 並觸發重置；同時新世代解碼器需要 **Soft Information（信心度 / LLR）** 來大幅壓低邏輯錯誤率。
3. **Mid-Circuit Measurement（MCM）與 Dynamic Circuits**：測量變成實驗中途的條件分支，要求 **< 300–500 ns** 完成「讀取 → 解調 → 分類 → 回饋脈衝（Active Reset / LRU）」。
4. **多板卡叢集化（Deterministic Cluster Fabric）**：單板 16 通道遠遠不夠，板間必須具備 ps 級相位同步與百 ns 級光纖回饋網。
5. **持續串流式 QEC 解碼（Zero-Backlog Streaming Decode）**：每輪 QEC cycle 僅約 **~1 μs**，必須徹底繞過 CPU / Linux OS，將壓縮後的 syndrome 零拷貝送進 GPU（或混合解碼器）。

---

## 二、五大核心 IP 群組重新設計

### IP 群組 1：多模式、多工 Readout 引擎（涵蓋「校正前」到「QEC 階段」）

核心思想：**同一條硬體流水線，透過 4 個分接點（Tap A–D）動態切換，免重燒 `.bit`！**

```mermaid
flowchart LR
    ADC["高速 ADC"] --> PFB["Stage 1: PFB / Dynamic DDC Mux<br/>(1 拆 8~16 頻率通道)"]
    PFB -->|"Tap A: 校正前 Raw/Decimated Trace"| BUF_RAW["Ring Buffer / DMA<br/>(調 TOF / 看腔體響應)"]
    PFB --> WIN["Stage 2: Programmable Weighted<br/>Integration Window (Matched Filter)"]
    WIN -->|"Tap B: I/Q 散點"| BUF_IQ["Avg / Shot Buffer<br/>(畫 Blob / 算權重 / 訓分類器)"]
    WIN --> DISC["Stage 3: Multi-State Discriminator<br/>+ Soft-Info (LLR) Engine"]
    DISC -->|"Tap C: <200 ns 本地回饋"| SEQ["本板 Sequencer<br/>(Active Reset / |2⟩ LRU)"]
    DISC -->|"Tap D: 壓縮 + XOR"| PACK["Syndrome Packer<br/>→ 跨板 / GPU QEC"]
```

- **Stage 1（PFB / Dynamic DDC Mux）**：單一 ADC 同時拆出 8–16 路讀取通道。未校正前可從 **Tap A** 直接抓取解調後的時域波形（Decimated Trace），用來對齊 TOF 與觀察腔體上升/下降時間。
- **Stage 2（可程式化加權積分窗 IP — Matched Filter）**：
  - 每路獨立設定起始延遲 `t_start`、窗長 `L`、以及存於 BRAM 的複數權重表 `w[k]`。
  - **校正初期**：權重表全部填 `1`（等價於普通 Boxcar 積分窗），配合 Tap B 掃描最佳積分區間。
  - **校正完成後**：寫入最佳化權重 $w(t) \propto (\mu_1(t) - \mu_0(t)) / \sigma^2(t)$，立刻變身硬體 Matched Filter，極大化單發讀取 SNR。
  - 採用雙緩衝設計，支援連續背靠背測量（Zero Dead-Time）。
- **Stage 3（多態分類器 ＋ Soft-Info 引擎）**：
  - 支援多條線性超平面或小型 LUT，同時區分 **`|0⟩`、`|1⟩`、`|2⟩`（Leakage）**，一旦判到 `|2⟩` 經 **Tap C** 立刻觸發本地 Leakage Reduction 脈衝。
  - 除了輸出 2-bit 硬判決，可選配輸出 4-bit **Soft LLR（對數似然比）**，餵給 GPU 解碼器顯著提升 QEC 門檻。

---

### IP 群組 2：特化型 TX 波形與預失真引擎

| 通道類型 | 專用 IP 設計 | 優化重點 |
|---|---|---|
| **Readout Mux TX** | `axis_dyn_mux16` | 16 音獨立頻率、相位、包絡表與開關，支援多段式 **快速腔體清空（CLEAR / Fast Depletion）**，壓縮測量時間至 300–500 ns。 |
| **Qubit RF Drive (XY)** | `axis_xy_gen` | 上變頻交給 RFDC 硬體 NCO；FPGA 內建 **硬體 Virtual-Z 相位累加器** ＋ **即時 DRAG 微分器**（只存高斯主波，微分項硬體即算，省一半 BRAM）。 |
| **Qubit Flux Drive (Z)** | `axis_flux_gen` + `axis_flux_iir_predistort` | 串接 **4–6 階並聯硬體 IIR ＋ 短 FIR 預失真濾波器** 於 DAC 前，即時消除 Bias-T 與低溫線路的指數拖尾；支援即時動態切換 DC 偏壓。 |

---

### IP 群組 3：分散式事件驅動時序核心（Next-Gen tProc）

1. **Tile-Local Sequencer + Global Master**：
   - 把單一集中式 tProc 拆成「1 顆中央協調核 ＋ 多顆緊貼各 DAC/ADC Tile 的區域小核心」，消除跨晶片長走線（Timing 輕鬆跑 500 MHz+），並提升多通道指令發射吞吐量。
2. **硬體原生參數掃描（Hardware Sweep Engine）**：
   - 內建硬體迴圈直接自動更新頻率、振幅、延遲、積分窗起點，把百顆 Qubit 的日常校正速度拉升 100 倍。
3. **硬體 Pauli Frame Tracker（PFT IP）**：
   - 收到 QEC 解碼器回傳的 Pauli X/Z 修正時，不打物理脈衝，直接在硬體暫存器中更新該 Qubit 的 Pauli Frame，於下次非 Clifford 閘或測量時自動修正相位與判讀。

---

### IP 群組 4：多板卡同步與互連方案（三層解耦 Fabric）

```mermaid
flowchart TB
    CLK["中央低抖動時脈源 + SYSREF 分配器<br/>(RFDC MTS 相位鎖定 < 20 ps)"]
    HUB["中央匯聚節點<br/>(Hub FPGA / PCIe Versal / Alveo)"]
    B1["ZCU216 #1"]
    B2["ZCU216 #2"]
    BN["ZCU216 #N"]
    GPU["GPU 解碼伺服器<br/>(Persistent CUDA Kernel)"]

    CLK -.->|"等長時脈 / SYSREF"| B1 & B2 & BN
    B1 & B2 & BN <==>|"GTY 25G 裸光纖<br/>(固定延遲同步 + Syndrome 匯聚)"| HUB
    HUB <==>|"100G RoCEv2 (GPUDirect RDMA)<br/>或 PCIe Gen5 P2P"| GPU
```

1. **物理時脈層（Timing & Phase）**：共用低抖動主時脈＋樹狀等長分配器進各板 CLK104，啟用 **RFDC MTS + SYSREF**，將所有板卡 DAC/ADC 相位鎖定在 **< 20 ps**。
2. **即時控制與回饋網（Deterministic Feedback Mesh）**：利用板上的 **SFP28 / QSFP28（GTY 25G SerDes）** 跑固定延遲無重傳協定（如客製 64b/66b 裸框），星狀/樹狀連到中央 Hub FPGA，負責：① 全域時間戳 `t_global` 同步；② ~100–200 ns 內匯聚所有 ancilla syndrome；③ 廣播全域分支指令。
3. **管理與大量資料面（Management Ethernet）**：一般 1G/10G 乙太網專門負責 Python 下載程式與校正期抓取 Raw Trace（Tap A/B），與即時 QEC 通道徹底物理隔離。

---

### IP 群組 5：FPGA-to-GPU QEC 解碼橋樑（Streaming QEC Bridge）

1. **硬體對齊與壓縮（Syndrome Framer IP）**：
   - 中央 Hub FPGA 依 `Round_ID` 把各板卡的測量結果對齊打包：`[Round_ID | Hard_Syndrome_Bits | Optional_Soft_LLR | XOR_Detection_Mask]`，並直接算出與上一輪的 `XOR` 差異事件。
2. **繞過 CPU / OS 的零拷貝傳輸**：
   - **機房擴展方案（100G RoCEv2 / Raw UDP + GPUDirect RDMA）**：中央 FPGA 內建硬體 `100G CMAC + UDP/RDMA IP`，光纖直連 NVIDIA ConnectX 網卡，透過 **GPUDirect RDMA** 直接寫入 GPU VRAM 的 Ring Buffer（端對端 ~1–3 μs）。
   - **極致低延遲方案（PCIe Gen4/5 + GPUDirect P2P）**：中央 Hub FPGA 直接以 PCIe 卡插在 GPU 主機上，透過 PCIe DMA 直寫 GPU VRAM（可壓至 **< 1 μs**）。
   - **GPU 端關鍵配合**：必須跑 **Persistent CUDA Kernel**（常駐輪詢 VRAM 裡的 `Round_ID` 旗標），避免每輪從 CPU 啟動 CUDA Kernel 的 ~5–10 μs 額外延遲。
3. **分層混合解碼（L1 FPGA + L2 GPU）**：
   - 簡單孤立錯誤在中央 Hub FPGA 內以硬體快速解碼 IP（如 Union-Find / LUT）於 **< 200 ns** 消化；複雜錯誤鏈再交由 GPU 結合 Soft-Info 跑高精度 MWPM / 神經網路解碼器。
