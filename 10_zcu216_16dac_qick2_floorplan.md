# 單元十（ZCU216 全晶片 16-DAC 規格書）：1 路 Readout Mux + 半數 RF XY + 半數 Fast Flux 的最佳時脈與通道配置

針對你的真實硬體需求：
- **榨乾 ZCU216 最多 DAC 通道數（全部 16 路實體 DAC 全開！）**
- **1 路多工 Readout Mux DAC**（單條讀取線同時讀 8~16 顆 Qubit）
- **其餘 15 路單通道 DAC 對半分給 Qubit RF (XY) Drive 與 Qubit Flux (Z) Pulse**

以下給出專為 ZCU216（`xczu49dr`）量身設計的 **QICK 2.0 黃金時脈樹、Tile 分配表與 DSP/BRAM 資源預算**。

---

## 一、最關鍵的架構突破：消滅 599 MHz，全晶片 16 路 DAC 統一跑在同一個 `430.08 MHz` 時脈！

在官方 `qick_tprocv2_216_standard` 裡，`DAC Tile 0` 設成 `9.58464 GSPS (1x)`，逼迫 FPGA 跑在極限的 **599.04 MHz**，且跟 `Tile 1~3`（430.08 MHz）不同步，必須塞一堆 `cdcsync` 與 `register_slice`，只要一改設計就容易 Timing Violation。

在 **QICK 2.0**，我們利用 ZCU216 Gen3 RFDC 內建的硬體升降頻與內插器，讓 **4 個 DAC Tile 全部鎖在同一個採樣率 $f_s = 6.88128\text{ GSPS}$（參考時脈 `245.76 MHz × 28`）與同一個 FPGA 時脈 `430.08 MHz`**：

| 通道用途 | RFDC 硬體設定 ($f_s = 6.88128\text{ GSPS}$) | FPGA 介面寬度 (@ `430.08 MHz`) | 物理優勢 |
|---|---|---|---|
| **Qubit RF (XY)** | **4x 內插 + RFDC Hard Fine NCO** (Complex I/Q → Real RF) | **128-bit** (`4 組 I/Q / clk`，等效 `1.72 GSPS` 複數基頻) | GHz 載波混頻由 RFDC 硬體免費完成（**0 顆 FPGA DSP**），直接打到 4–7 GHz！ |
| **Readout Mux (8~16 音)** | **4x 內插 + RFDC Hard Fine NCO** (Complex I/Q → Real RF) | **128-bit** (`4 組 I/Q / clk`，瞬時頻寬達 `~1.4 GHz`) | 在 FPGA 內用 430 MHz 合成 8~16 音基頻梳狀波，由 RFDC NCO 整包搬移到 `6.0~7.5 GHz`，DSP 省一半、不需跑 599 MHz！ |
| **Fast Flux (Z)** | **2x 內插（或 1x）+ Mixer Bypass** (**True DC 直出** Real Mode) | **128-bit** (`8 個實數點 / clk` @ 3.44 GSPS) 或 256-bit (1x) | **保留純正 DC 到 ~1.4 GHz 頻寬**（遠超 500 MHz Flux 需求），且與所有 XY / Readout 共享同一個 `430.08 MHz` 時脈！ |

> **巨大好處**：**全晶片 16 路 DAC 零跨時脈（0 顆 `axis_cdcsync`）**，搭配 RFDC **MTS（Multi-Tile Sync）**，XY 閘、Flux CZ 閘與 Readout 之間具備天生 ps 級確定性相位關係！

---

## 二、16 路 DAC 通道分配方案（二選一）

ZCU216 共有 **4 個 DAC Tile（Tile 0 ~ Tile 3），每個 Tile 有 4 路 DAC，總共 16 路**：

### 方案 A：`8 路 XY RF` + `7 路 Fast Flux` + `1 路 Readout Mux` = **16 DACs**（單板完整控制 8 顆可調頻 Qubit！）
- **Tile 2 (`DAC20..23`) + Tile 3 (`DAC30..33`) — 共 8 路**：**`8 × qtx_xy_drive`**（8 顆 Qubit 的獨立 XY 微波控制，接高頻 AC Balun）。
- **Tile 0 (`DAC00..03`) + Tile 1 前三路 (`DAC10..12`) — 共 7 路**：**`7 × qtx_flux_drive`**（7 條 DC-coupled Fast Flux + 8-lane 平行硬體 IIR 預失真，可用於 7 顆可調 Qubit 或 Qubit + Tunable Coupler 組合）。
- **Tile 1 第四路 (`DAC13`) — 1 路**：**`1 × qtx_ro_mux`**（8~16 音動態多工 Readout + 快速清腔包絡；RFDC 支援同一 Tile 內單獨對 `DAC13` 開啟 4x 內插 + Hard NCO，依然維持 `430.08 MHz` 同源時脈！）。

### 方案 B：`7 路 XY RF` + `8 路 Fast Flux` + `1 路 Readout Mux` = **16 DACs**（類比接線最乾淨：高頻與 DC 按 Tile 完全分開！）
- **Tile 0 (`DAC00..03`) + Tile 1 (`DAC10..13`) — 共 8 路**：全為 **DC-Coupled Fast Flux（`8 × qtx_flux_drive`）**。
- **Tile 2 (`DAC20..23`) + Tile 3 (`DAC30..33`) — 共 8 路**：全為 **AC-Coupled 高頻微波（`7 × qtx_xy_drive` + `1 × qtx_ro_mux`）**。
- *優點*：外部轉接板（如 XM655 或客製 DC/RF 子卡）走線完全按 Tile 分區，DC 線與高頻 Balun 線零交錯。

### 接收端 ADC 配置（Tile 2 ADC，跑 `307.2 MHz` 或 `430.08 MHz`）
- **`ADC20`（主讀取線）**：接 **`axis_pfb_readout (1 拆 8 或 16)` → `8~16 × qrx_mux_pipeline`**（同時支援 Tap A Raw TOF、Tap B Boxcar/Matched Filter、Tap C `|0⟩/|1⟩/|2⟩` + Soft LLR + `<20 ns` 回饋）。
- **`ADC21..23`（預留擴充）**：可隨時再加第 2 條 Mux Readout 線或做為 XY/Flux 迴路校正監測通道。

---

## 三、全晶片 16-DAC 資源預算表（證實輕鬆塞進 ZCU216！）

ZCU216（`xczu49dr`）擁有 **4,272 顆 DSP48E2**、**1,080 塊 BRAM36**、**80 塊 URAM**、**425,280 個 LUT**：

| 子系統模組 | 數量 | 預估 DSP48E2 | 預估 BRAM36 | 備註 |
|---|---|---|---|---|
| `qtx_xy_drive` (4-lane complex + DRAG + CORDIC VZ) | 8 路 | ~128 | 16 | 載波 NCO 由 RFDC 硬體承擔 |
| `qtx_flux_drive` (8-lane SSR + 雙極點平行 Look-Ahead IIR) | 8 路 | ~384 | 16 | 每路 8 點平行即時預失真 |
| `qtx_ro_mux` (8~16 音動態多工, 4-lane complex) | 1 路 | ~128–256 | 16 | 1.4 GHz 瞬時多音頻寬 |
| `PFB + 8~16x qrx_mux_pipeline + Capture Hub` | 1 組 (16 通道) | ~224 | 24 | 含複數 Matched Filter + 3-State/LLR |
| 控制核心 (tProc v2 / 區域 Sequencers + PS/DMA 外殼) | 1 套 | ~40 | 64 | 含程式與波形緩衝記憶體 |
| **全系統總計** | **16 DAC + 16-ch RX** | **~904 – 1,032** | **~136** | **LUT 約 ~110k (26%)** |
| **佔 ZCU216 總資源比例** | — | **21% – 24%** | **12.6%** | **遠低於 70% 繞線安全線！** |

---

## 四、上 9.5 GHz 直出必讀：ZCU216 實體硬體極限與 `9.8304 GSPS` 升級版時脈樹

當你的高頻需求拉高到 **9.5 GHz** 時，必須同時滿足 **RFDC 奈奎斯特區物理限制**、**數位內插濾波器頻響**、以及 **外部類比前端（Balun / ADC 頻寬）** 三大條件：

### 1. 上 9.5 GHz 絕不能忽略的 3 個硬體物理真相

1. **DAC 採樣率與 `9.34 GHz` 數位濾波器邊界**：
   - ZCU216（`xczu49dr-2`）DAC 硬體上限為 **`9.85 GSPS`**；搭配板載 CLK104（`245.76 MHz`），最佳整數倍頻為 **`9.8304 GSPS`（`245.76 MHz × 40`）**。
   - 開啟 Gen3 **`Mix-Mode`（第 2 奈奎斯特區 `4.915 – 9.830 GHz`）** 可直接輸出高頻，但若開啟 RFDC 內建 High-Band DUC 內插濾波器（`DAC_Mode = 1`），數位通帶上限約在 **`0.95 × f_s ≈ 9.34 GHz`**（再往上至 `9.83 GHz` 會進入半帶濾波器過渡帶而衰減，且第 3 奈奎斯特鏡像 `10.16 GHz` 距離 `9.50 GHz` 僅 `660 MHz`）。
   - **打滿 `9.35 ~ 9.50 GHz` 的兩種實戰解法**：
     - **解法 A（免外接 Mixer，走第 3 奈奎斯特區甜區）**：將負責 `8.5 ~ 9.5 GHz` 的那個 DAC Tile 設為 **`7.86432 GSPS`（`245.76 MHz × 32`）** 開 DUC 走 **第 3 奈奎斯特區（`8.2 ~ 11.4 GHz`）**！此時 `9.5 GHz` 正好落在通帶正中央、鏡像遠在 >1.6 GHz 之外，只需在晶片外加一顆 `8–10 GHz` Bandpass Filter + 低雜訊放大器（補回第 3 區約 6–8 dB 滾降），而 FPGA 時脈只需跑 **`245.76 MHz`（8x DUC）或 `491.52 MHz`（4x DUC）**！
     - **解法 B（`9.8304 GSPS` Full-Nyquist `1x` Bypass 或外接混頻器）**：對需要極高純度的 9.5 GHz 通道，用 RFDC 輸出 `2.5 ~ 4.5 GHz` IF 經外部高線性 Mixer 上變頻（這也是官方 `qick_216_rfbv2` 射頻母板的路線）。
2. **原廠 XM655 子卡的 Balun 頻寬只到 ~8 GHz！**
   - ZCU216 附贈的 XM655 子卡上，高頻被動 Balun 大多只保證到 **8 GHz**，到 9.5 GHz 插損會急遽上升。
   - **9.5 GHz 通道務必接 XM655 上的 Carlisle 高頻差動直出座 + 外接 6–12 GHz 寬頻 Balun（如 Marki `BAL-0010`）**。
3. **ZCU216 的 ADC 高階奈奎斯特區「免 Mixer 直收（Direct Undersampling）」實戰法則**：
   - 雖然 Xilinx 電信規格表（5G FR1）只保到 `6.0 GHz`，但 ZCU216（`xczu49dr` Gen3）ADC 取樣開關在實體矽晶片上是平滑滾降而非硬截斷！因為冰箱出來的讀取訊號已經過 **TWPA/HEMT + 室溫 LNA（+60~75 dB 增益）**，足以輕鬆補償 `7~8 GHz` 處約 6–10 dB 的輸入滾降。
   - 以 **`ADC = 2.4576 GSPS`** 為例，**`7.0 GHz` Readout Resonator** 正好落在 **第 6 奈奎斯特區（`[2.5 f_s, 3.0 f_s] = 6.144 ~ 7.373 GHz`）**，不需任何外部類比 IQ Mixer 與 LO，直接欠採樣摺疊進數位基頻（`7.3728 - 7.000 = 372.8 MHz`），完全消除類比混頻器的 LO 洩漏、鏡像邊帶與相位漂移！
   - **免 Mixer 多工讀取（Mux Readout）的兩個工程鐵律**：
     1. **所有 Mux Resonator 必須落在同一個奈奎斯特區內**（寬度 $f_{\text{ADC}}/2 = 1.2288\text{ GHz}$，例如全部排在 `6.20 ~ 7.30 GHz`），並加上對應的 **外部類比帶通濾波器（Bandpass Filter）** 擋掉其他奈奎斯特區的熱雜訊摺疊。
     2. 若某顆腔體剛好靠近奈奎斯特折返邊界（如 `7.37 GHz`），只需微調 `ADC_Sampling_Rate`（例如從 `2.4576` 微調至 `2.21184 GSPS`），就能把整個奈奎斯特窗平移開！

---

### 2. 升級版 `307.20 MHz` 全晶片統一時脈樹（支援 `9.8304 GSPS` 高頻 + `4.9152 GSPS` 純 DC Flux！）

當我們把高頻 DAC 拉到極限 **`9.8304 GSPS`** 時，反而能湊出一組比 430 MHz **更輕鬆、更容易過 Timing** 的 **`307.20 MHz` 全晶片統一時脈**：

| 區域 | 採樣率 $f_s$ (`245.76 MHz` 倍頻) | RFDC 模式 | FPGA 介面寬度 | FPGA 時脈 |
|---|---|---|---|---|
| **RF XY & Readout Mux Tiles** (8 DACs) | **`9.8304 GSPS`** (`×40`) | Gen3 `Mix-Mode` + Hard NCO (`8x` DUC @ 4 I/Q, 或 `4x` DUC @ 8 I/Q) | 128-bit / 256-bit | **`307.20 MHz`** |
| *(選配) 9.5 GHz 3rd-Nyquist Tile* | *`7.86432 GSPS` (`×32`)* | *Gen3 `Mix-Mode` + Hard NCO (`8x` DUC, 3rd Nyquist 8.2–11.4 GHz)* | *128-bit (4 I/Q)* | *`245.76 MHz`* |
| **Fast Flux DC Tiles** (8 DACs) | **`4.9152 GSPS`** (`×20`, 精確 1/2!) | **Mixer Bypass (True DC ~ 2 GHz)** (`1x` @ 16 點, 或 `2x` @ 8 點) | 256-bit / 128-bit | **`307.20 MHz`** |
| **ADC Readout Tile** | **`2.4576 GSPS`** (`×10`, 精確 1/4!) | Hard Mixer / PFB Readout | 128-bit | **`307.20 MHz`** |

> **這組數字有多漂亮？**  
> `9.8304 GSPS`（RF）、`4.9152 GSPS`（DC Flux）、`2.4576 GSPS`（ADC）呈完美的 **4 : 2 : 1** 整數比，且在 FPGA 內部**全部匯聚成同一顆 `307.20 MHz`（週期 `3.255 ns`）同步時脈**——比 430 MHz 或 599 MHz 多出將近 **30% ~ 95% 的時序餘裕**，16 路塞滿也能輕鬆一次繞線全綠！

