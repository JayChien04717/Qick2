# 單元七（真實實作規劃）：跳脫 QICK 框架的 10 顆核心自製 IP 藍圖

> **版本狀態**：v3.4（2026-12-27，衝突處已對齊 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md)）。本單元的 10 顆 IP 是長期藍圖；Phase 1 只做 flux IP 與精簡 mux，其餘沿用 v24（Active Reset 先沿用官方 `tProc v2` `read_and_jump`）。

QICK 是極佳的開源起點，但在 ZCU216 16-DAC 全開時存在 4 個真實瓶頸（已由本 repo 原始碼與 `v24` 實測報告確認）：

1. **介面碎片化**：官方 ZCU216 標準版塞了 **18 顆 `sg_translator`**（`rfbv2_standard` 為 19 顆）做格式翻譯。
2. **BRAM 爆滿、URAM 閒置**：真實 `v24/mux8_7864_n9_pfb226_release` 繞線結果為 **`1,041 / 1,080 BRAM (96.39%)`**、**`0 / 80 URAM (0.00%)`**。
3. **Buffer 過度割裂**：`dyn_readout`、`pfb_readout`、`avg_buffer`、`mr_buffer_et`、`ddr4` 之間塞滿 `axis_switch` 與 `broadcaster`，且 `signal_gen.v` / `ddsprod.sv` / `sg_mux8.v` 有截斷與 `GAIN_REG` 不同步瑕疵。
4. **缺少關鍵硬體加速**：缺少 **Flux 即時預失真（4 極點 Look-Ahead Parallel IIR）**、**Mux 邊緣窗**、以及（長期選配）**統一 4-Tap 3-State + Soft LLR Pipeline**。

---

## 一、三條寫 RTL 前鎖死的設計鐵律

1. **全系統統一 128-bit AXIS 指令封包**：所有 TX / RX IP 原生相容，**徹底消滅 `sg_translator`**。
2. **依功能分時脈域**：RF `491.52 MHz`、flux `245.76 MHz`、ADC `307.20 MHz`，全部來自同一個參考時脈。沒有 MTS 時一律當成非同步，跨域都要有 CDC 與約束。
3. **三層記憶體分層（`MEM_PRIM` 參數化）**：
   - **BRAM**：`INIT` LUT/ROM、FIR 係數、雙時脈小 FIFO、基底短波。
   - **URAM（單時脈、無 `INIT`、`4K×72b`）**：`PMEM`/`DMEM`/`WMEM`、大 `avg_buffer`、壓縮 RB `Gate-ID + VZ` 表、raw bring-up burst buffer。
   - **PL `ddr4_0`（選配，`~25.5` BRAM tiles MIG）**：保留最多**單一統一 DDR4 DMA 引擎**，刪除舊 `axis_buffer_ddr` + `axis_switch_ddr` 迷宮。

---

## 二、10 顆核心 IP 清單

```mermaid
flowchart TB
    subgraph CTRL["A. 控制與同步層 (3 顆)"]
        HUB["1. qctrl_sync_hub<br/>48b t_global / MTS / SYNC_BARRIER / XCOM"]
        SEQ["2. qctrl_local_seq (每 Tile 1 顆)<br/>72/128b ISA / 壓縮 RB / Pauli Frame"]
        FBR["3. qctrl_feedback_router<br/>2-clk (~6.5 ns) 32b 狀態匯流排"]
        HUB --> SEQ
        FBR --> SEQ
    end

    subgraph TX["B. 發射層 TX (3 顆，RF 491.52 / flux 245.76 MHz)"]
        XY["4. qtx_xy_drive (×7)<br/>Phase 1 沿用 signal_gen_v6"]
        FLUX["5. qtx_flux_drive (×8)<br/>純實數 8 lane + 4 極點 IIR<br/>(FIR 選配，Crosstalk 先移除)"]
        ROMUX["6. qtx_ro_mux (×1)<br/>1024-pt ROM + 邊緣窗 + CLEAR"]
    end

    subgraph RX["C. 接收層 RX (2 顆，取代 mr_buf/avg_buf 迷宮)"]
        ROPIPE["7. qrx_mux_pipeline<br/>升級版 PFB (12–16+ taps, 18–24b) → MF → 3-State/LLR"]
        CAP["8. qrx_capture_hub<br/>URAM Raw Pre-Mixer + 統一 DMA (+ 選配單一 DDR4)"]
        ROPIPE -->|"Tap A/B"| CAP
        ROPIPE -->|"Tap C (數位 &lt;20 ns)"| FBR
    end

    subgraph NET["D. 多板與遠期 QEC 層 (2 顆)"]
        XCOM["9. XCOM (Tier 1) / qlink_gty_mesh (Tier 2)<br/>FMC LVDS (&lt;185 ns) / 25G zSFP+"]
        BRIDGE["10. qec_stream_bridge (外部 Hub FPGA)<br/>Round 對齊 + XOR + 100G RoCEv2/PCIe P2P"]
    end

    SEQ --> XY & FLUX & ROMUX & ROPIPE
    ROPIPE -->|"Tap D"| XCOM
    FBR <--> XCOM
    XCOM <--> BRIDGE
```

### 各模組重點差異（相較舊版規劃）
- **`qtx_xy_drive`**：Phase 1 不做，沿用 `axis_signal_gen_v6`。之後若重做，DRAG 要接在相位旋轉之前。
- **`qtx_flux_drive`**：最優先。每路 1 個快極點逐點計算、3 個慢極點每 clk 更新一次，先單獨跑過 `245.76 MHz`。規格見 `DESIGN_PLAN.md` 第 5 節。
- **`qtx_ro_mux`**：Phase 1b 已由 [`axis_sg_mux8_v3`](../firmware/ip/axis_sg_mux8_v3/README.md) 取代（數位 SFDR `97.3 dBc`、共享邊緣窗、設定同時切換），`qtx_ro_mux_sweep.sv` 不再使用。CLEAR 快速清腔留作長期選項。
- **`qrx_capture_hub`**（長期；Phase 1 保留 `mr_buffer_et` 供 ADC 量測）：**移除舊 `mr_buffer_et` + `axi_dma_mr` + `axis_switch_mr`**，改內建一條**全速 pre-mixer raw ADC 抓取模式**（存 URAM），方便驗自製 Balun 轉接板與 SFDR。
- **第 9 顆**：優先直接對接官方已驗證的 **`XCOM`（`arXiv:2603.18977`）**；`qlink_gty_mesh`（25G `zSFP+/SFP28`）與第 10 顆 `qec_stream_bridge`（外部 Hub FPGA）列為遠期專案。

---

## 三、務實 4 階段 Milestone（對標 `v24` 真實基準）

> **`v24` 實測基準（`mux8_7864_n9_pfb226_weight`）**：`1,042 BRAM (96.5%)`、`0 URAM`、`2,160 DSP (50.6%)`、`159,660 LUT (37.5%)`、`WNS = +0.021 ns`。

各階段的工作與通過條件以 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md) 第 7 節為準。與本單元 IP 的對應：

1. **Phase 0–1a**：第 5 顆（flux）。
2. **Phase 1b**：第 6 顆（mux，先做精簡版）。
3. **Phase 2a**：選配短 FIR（依 1b v3.4 實測資源決定）；Crosstalk matrix 先移除，等單路預失真穩定後再視需要新增。
4. **Phase 2b**：第 1–3、7–9 顆。
5. **Phase 3／4**：`emission_1dac.bit` 為獨立專案；第 10 顆為遠期 QEC。
