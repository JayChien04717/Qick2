# 單元十（ZCU216 全晶片 16-DAC 規格書）：統一 `307.20 MHz` 時脈、通道分配、記憶體分層與資源基準

> **版本狀態**：v2.1（2026-12-26 統一為單一 Single Source of Truth：移除舊版 `430.08 MHz` 衝突方案、修正 `Mix-Mode` 區段與 `x8`/`x10` 數學、更新自製轉接板規範、納入 URAM / `mr_buffer_et` / `ddr4_0` 策略與 `v24` 真實基準）

目標：針對 **`qick2_216.bit`（16-DAC 主力量子控制版）**，鎖定 **Option B（`8 × DC Fast Flux` + `7 × RF XY` + `1 × 1/2/8-Tone Readout Mux` = 16 DACs）**。  
*(註：`4–8 GHz` 單頻 `≤ 1 ns` 光發射偵測已獨立拆為未來的 **`emission_1dac.bit`**，不塞入此顆 `.bit`。)*

---

## 一、唯一鎖定時脈樹：`307.20 MHz`（`4 : 2 : 1` 整數比，零 TX↔RX CDC！）

以板載 `CLK104 245.76 MHz`（＋ `SYSREF` 供 RFDC MTS）為共同參考，讓 **16 路 DAC 與 ADC2 全部匯聚在同一個 `307.20 MHz`（週期 `3.255 ns`）同步時脈域**：

| 區域 | 採樣率 $f_s$（`245.76 MHz` 倍頻） | RFDC 類比/混頻模式（**嚴格依 PG269**） | FPGA 介面寬度 | Fabric 時脈 |
| :--- | :--- | :--- | :--- | :---: |
| **Tiles 2–3：RF XY (7 DACs) + Readout Mux (1 DAC)** | **`9.8304 GSPS`**（`×40`） | • **Zone 1 (`0.10–4.50 GHz`)：`Normal Mode`**<br>• **Zone 2 (`5.20–8.00+ GHz`)：`Mix-Mode`** *(嚴禁在 Zone 1 用 Mix-Mode！)*<br>• **折返缺口 (`4.50–5.20 GHz`)**：該 Tile 動態切 **`7.86432 GSPS`** (`Mix-Mode`) | `8x` DUC: 4 I/Q (`128b`) 或 `4x` DUC: 8 I/Q (`256b`) | **`307.20 MHz`** |
| *(選配) 9.5 GHz 3rd-Nyquist Tile* | *`7.86432 GSPS`*（`×32`） | `Mix-Mode` + `8x` DUC（Zone 3 `8.2–11.4 GHz`），通帶遠離 `9.34 GHz` 濾波邊界 | `128b` (4 I/Q) | *`245.76 MHz`* *(獨立 CDC)* |
| **Tiles 0–1：DC Fast Flux (8 DACs)** | **`4.9152 GSPS`**（`×20`, 精確 `1/2`） | **Mixer Bypass（True DC–`~2.0 GHz`）** | `1x`: 16 real (`256b`) 或 `2x`: 8 real (`128b`) | **`307.20 MHz`** |
| **ADC Tile 2 (`ADC20..21`)** | **`2.4576 GSPS`**（`×10`, 精確 `1/4`） | Direct Undersampling（Zone 6 = `6.144–7.373 GHz`）或低頻 Zone 1 | `1x`: 8 real (`128b`) 或 `2x`: 4 I/Q (`128b`) | **`307.20 MHz`** |

> **備案時脈（僅當 Phase 0 OOC 證實 `8/16-lane Parallel IIR` 無法過 `307.20 MHz` 時啟用）：**  
> 所有 DAC 退回 **`245.76 MHz`**（`7.86432 GSPS` RF/Mux : `3.93216 GSPS` DC Flux = `2:1`），ADC 維持 **`307.20 MHz`**（`2.4576 GSPS ÷ 8`，**不是 `x10`**），並補 1 組嚴格驗證的 `307.20 ↔ 245.76 MHz` CDC。

---

## 二、16 路 DAC 與類比前端分區（Option B ＋ 自製轉接板）

因會自行重做 **Carlisle CoreHC2 類比轉接板**（取代 XM655 原廠 sub-6 GHz Balun），高頻與 DC 依 Tile 乾淨隔離：

- **Tiles 0–1（`DAC00..03`, `DAC10..13` — 8 DACs，DC-Coupled Fast Flux）**
  - FPGA：`8 × qtx_flux_drive`（純實數基頻 + Crosstalk + Parallel IIR + 短 FIR）。
  - 自製板 PCB：**不可接磁性 Balun**；依 AMD **PG269** 差動電流源規範設計主動差動轉單端 DC 放大器、終端電阻網路與共模電壓，並遵守 `DAC_Link_Coupling = DC` 的 VOP 上限。
- **Tiles 2–3（`DAC20..23`, `DAC30..33` — 8 DACs，AC-Coupled RF）**
  - FPGA：`7 × qtx_xy_drive` + `1 × qtx_ro_mux`（單一 1/2/8/16-Tone 多工讀取）。
  - 自製板 PCB：選用**相位與振幅平衡度佳**的寬頻 Balun（涵蓋目標 6–7.5 GHz 或至 10 GHz，壓低 HD2 / 偶次諧波），差動等長控阻抗。
- **ADC Tile 2（`ADC20..21`）**：
  - 自製板 PCB：**寬頻 Balun 擋不住帶外雜訊**，ADC 輸入端務必預留**陡峭的外部類比帶通濾波器（>40–60 dB 阻帶）**，擋掉 Zones 1–5 寬頻熱雜訊摺疊。

### ADC Zone 6（`6.144–7.373 GHz`）直接欠採樣必查 3 件事
1. **孔徑抖動（Aperture Jitter）**：在 `7 GHz` 下僅 `100 fs` RMS jitter 就會把單點 SNR 上限壓到 `~47.1 dB`（需靠外部低相噪時脈 + 後續積分降取樣增益補回）。
2. **所有奈奎斯特區雜訊摺疊**：沒有陡峭 BPF，底噪會被 Zones 1–5 灌爆。
3. **超規格矽晶片實測**：Gen3 RF-ADC 標稱至 6.0 GHz，6–7.5 GHz 的滾降、回波損耗與 SFDR 上板後須優先用 **Tap A raw pre-mixer** 做 FFT 實測確認。

---

## 三、三層記憶體與 Buffer 取捨（BRAM / URAM / `mr_buffer_et` / `ddr4_0`）

- **BRAM（`1,080` tiles）**：`INIT` ROM（`1024-pt` 插值 LUT）、PFB FIR 係數、雙時脈小 FIFO、短基底包絡。
- **URAM（`80` blocks / `22.5 Mb`，僅單時脈、無 `INIT`、`4K×72b`）**：`PMEM` / `DMEM` / `WMEM`（`168b` 剛好 3×72b）、大累積 `avg_buffer`、壓縮 RB `Gate-ID + VZ` 表、raw burst buffer。
- **舊 `mr_buffer_et` + `axi_dma_mr` + `axis_switch_mr`**：**刪除舊積木**，但在 `qrx_capture_hub` 內**保留一條全速 pre-mixer raw ADC 抓取通道**（存 URAM），方便驗自製板與 SFDR。
- **PL `ddr4_0`（約 `25.5` tiles BRAM MIG 開銷）**：
  - 精簡版 Phase 1 MVP（只靠 URAM + PS DMA）→ **可先拔掉**省資源與編譯時間。
  - 若需長時間連續抓波或百萬級 RB 串流 → **保留 `ddr4_0` 控制器**，但拆掉舊 `axis_buffer_ddr` + `axis_switch_ddr` 迷宮，改成**單一統一 DDR4 DMA 引擎**。

---

## 四、資源預算（錨定真實 `v24` 繞線報告，拒絕紙上低估）

ZCU216（`xczu49dr`）：`4,272` DSP48E2、`1,080` BRAM36、`80` URAM（`22.5 Mb`）、`425,280` LUT。

| 項目 | LUTs | DSP48E2 | BRAM36 | URAM | 備註 |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **`v24/mux8_7864_n9_pfb226`（實測基準）** | **156,662 (36.8%)** | **2,124 (49.7%)** | **1,041 (96.4%)** | **0 (0.0%)** | `WNS = +0.004 ns` |
| **QICK 2.0 估算區間（含 PS/DMA/SmartConnect/升級 PFB/Parallel IIR/選配 DDR4/`XCOM`）** | **`~140k–210k` (33–49%)** | **`~1,100–1,600` (26–37%)** | **`~200–350` (19–32%)** | **`~20–50` (25–63%)** | **待 Phase 0 SSR OOC 實測鎖定！** |

> 提醒：舊版估計 `~860–1,032 DSP / ~116–136 BRAM / ~95k–110k LUT` 未充分計入 PS/DDR4 MIG/AXI SmartConnect、2× OS-PFB（12–16+ taps）、與 8/16-lane 多極點 Parallel IIR；未來每次加 IP 都應對標 `v24` 實測值更新。
