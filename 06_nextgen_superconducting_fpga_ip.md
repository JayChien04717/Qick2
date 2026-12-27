# 單元六（前沿架構設計）：面向未來 5 年的 Advanced Superconducting Qubit FPGA 系統與 IP 藍圖

> **版本狀態**：v3.3（2026-12-27，衝突處已對齊 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md)）。IP 群組 1、3–5 是長期藍圖，不等於 Phase 1 範圍；一般 Active Reset 已可先由官方 `tProc v2`（`read_and_jump`）完成。

量子計算近十年已從「幾顆 Qubit 手動調參數（Rabi / Ramsey）」演進到「多顆 Qubit 全自動校正、Mid-Circuit Measurement、洩漏態（Leakage）抑制、與即時容錯解碼（Real-Time QEC）」。若要設計面向未來的超導量子 FPGA 控制架構，五大核心需求與對應 IP 設計如下。

---

## 一、未來 5 年的 5 大需求轉折

1. **自動化快速校正（相容 `slab_qick_calib`）**：免重燒 `.bit` 切換「Raw Bring-up → Boxcar → Matched Filter → State」，搭配硬體原生掃頻（Hardware Sweep）大幅縮短校正時間。
2. **多態與洩漏管理（`|0⟩/|1⟩/|2⟩` + Soft Info）**：即時偵測 `|2⟩` Leakage 並觸發重置，同時提供 4-bit Soft LLR 給 QEC 解碼器。
3. **Mid-Circuit Measurement（MCM）與 Dynamic Circuits**：目標在 **~200–400 ns 實體 round-trip**（其中 FPGA 內部純數位判斷 `< 20 ns`）完成「讀取 → 解調 → 分類 → 回饋脈衝」。
4. **多板卡叢集化**：先復用官方 **`XCOM`**（`< 100 ps` / `62–185 ns`，5–15 板），遠期再擴展至 GTY 光纖網。
5. **持續串流式 QEC 解碼（遠期 Phase 4）**：每輪 QEC cycle 約 **~1 μs**，透過**獨立 Hub FPGA**（100G QSFP28 / PCIe P2P）繞過 CPU/Linux 直通 GPU。

---

## 二、五大核心 IP 群組設計

### IP 群組 1：一體化多模式 Readout 引擎（4-Tap 免重燒 `.bit`）

```mermaid
flowchart LR
    ADC["高速 ADC (2.4576 GSPS)"] --> PFB["Stage 1: 升級版 PFB (12–16+ taps, 18–24b)<br/>/ 2× Dynamic DDC + pkt_align"]
    PFB -->|"Tap A: Raw Pre-Mixer / Trace"| BUF_RAW["URAM Burst Buffer / Capture Hub<br/>(驗自製板、SFDR、TOF)"]
    PFB --> WIN["Stage 2: Programmable Weighted<br/>Integration Window (Matched Filter)"]
    WIN -->|"Tap B: I/Q 散點"| BUF_IQ["URAM Avg / Shot Buffer<br/>(畫 Blob / 算權重 / 訓 GMM)"]
    WIN --> DISC["Stage 3: 3-State GMM/超平面<br/>+ 4-bit Soft LLR (fb_en 閘控)"]
    DISC -->|"Tap C: 數位 &lt;20 ns<br/>(實體 ~200–400 ns)"| SEQ["本板 Sequencer<br/>(Active Reset / |2⟩ LRU)"]
    DISC -->|"Tap D: 壓縮 + XOR"| PACK["Syndrome Packer<br/>→ XCOM / Hub FPGA"]
```

- **Tap A（關鍵修改）**：除了降採樣 trace，**保留一條全速 pre-mixer raw ADC 抓取模式**（取代舊 `mr_buffer_et`），方便驗證自製 Balun 轉接板、Zone 6 外部帶通濾波器與 HD2/HD3 SFDR。
- **Stage 1（PFB）**：修正官方 `axis_pfb_readout_v4` 的 7-tap 限制、16-bit 內寬與 `ddsprod.sv` 純截斷；拉高至 `12–16+` taps/branch、`18–24 bit` 內寬、加上 `pkt_align`。
- **Stage 2 / 3**：權重填 `1` = Boxcar；填入最佳化權重 = Matched Filter；雙緩衝零死區；分類器輸出 2-bit 硬判決 + 4-bit Soft LLR（並受 `fb_en` 閘控避免校正期誤觸發）。

---

### IP 群組 2：特化型 TX 波形與預失真引擎（RF `491.52 MHz`／flux `245.76 MHz`）

| 通道類型 | 專用 IP | 核心優化重點 |
| :--- | :--- | :--- |
| **Readout Mux TX** | `qick2_sg_mux8`（IP 已完成） | 數位 SFDR 最差 `97.3 dBc`、**共享輕量邊緣窗**（消 sinc 旁瓣）、每 tone gain、頻率相位 gain 同時切換；**CLEAR 快速清腔**留作長期選項 |
| **Qubit RF Drive (XY)** | `axis_signal_gen_v6`（沿用 v24） | Real bypass 直接合成，`7.86432 GSPS`；Tile 0 之後可切 `9.58464 GSPS`（官方 `rfbv2_standard` 的 XY 就是這個取樣率），掃頻涵蓋 `50 MHz–8 GHz`；DRAG 寫進波形 |
| **Qubit Flux Drive (Z)** | `qick2_flux_predist` | `3.93216 GSPS` 純實數、DC-coupled；DC pulse＋**4 極點高解析 IIR**；短 FIR 選配，**Crosstalk 矩陣先移除（穩定後再評估）** |

---

### IP 群組 3：控制核心與記憶體分層（`BRAM / URAM / DDR4`）

- **Phase 1**：沿用 v24 的 `tProc v2` 與 BRAM 配置；長 RB 需要時再改掛 **URAM**。
- **Phase 2**：演進為 **Tile-Local `qctrl_local_seq` + `qctrl_sync_hub` + `qctrl_feedback_router`**（借鏡 QubiC 2.0 `distributed_processor` + `FPROC`），內建硬體迴圈、掃頻步進、與 **Pauli Frame Tracker**。
- **長 RB 解法**：採用 **32-bit 壓縮 `Gate-ID + Virtual-Z` 陣列**（存於 URAM 或統一 PL DDR4 引擎），搭配硬體 `underrun` 計數器。

---

### IP 群組 4：多板卡同步（區分 Tier 1 與 Tier 2）

```mermaid
flowchart TB
    CLK["中央低抖動時脈源 + SYSREF 分配器<br/>(RFDC MTS 相位鎖定)"]
    subgraph T1["Tier 1 (Phase 2–3): 官方現成 XCOM"]
        XC["XCOM FMC LVDS Full Mesh<br/>(&lt;100 ps 同步 / 62–185 ns 通訊, 5–15 板)"]
    end
    subgraph T2["Tier 2 (遠期 Phase 4, 獨立專案)"]
        HUB["獨立中央 Hub FPGA<br/>(具 100G QSFP28 / PCIe Gen4/5)"]
        GPU["GPU 解碼伺服器<br/>(Persistent CUDA Kernel)"]
        HUB <==>|"100G RoCEv2 (GPUDirect RDMA)<br/>或 PCIe P2P"| GPU
    end
    B1["ZCU216 #1..#N<br/>(板載 4× zSFP+/SFP28, 無原生 100G)"]
    CLK -.-> B1
    B1 <--> XC
    B1 -.->|"25G GTY 裸框光纖"| HUB
```

> **硬體查核（UG1390）**：ZCU216 板載的是 **4 個 `zSFP+/SFP28`（25G/28G GTY，Quad 128/129）**，**沒有原生 100G QSFP28**，因此 100G RoCEv2 必須放在獨立的中央 Hub FPGA 上。

---

### IP 群組 5：FPGA-to-GPU QEC 解碼橋樑（遠期 Phase 4，多個月期 R&D）

1. **硬體對齊與壓縮**：Hub FPGA 依 `Round_ID` 對齊 Hard Bits + Soft LLR，硬體 `XOR` 產生 Detection Events。
2. **零拷貝傳輸**：`100G CMAC + UDP/RoCEv2` 搭 NVIDIA ConnectX（GPUDirect RDMA），或 PCIe Gen4/5 P2P 直寫 GPU VRAM，GPU 端跑 **Persistent CUDA Kernel**。
3. **分層混合解碼**：簡單孤立錯誤由 Hub FPGA 的 L1 硬體解碼器消化，複雜錯誤交由 GPU 結合 Soft-Info 解碼。
