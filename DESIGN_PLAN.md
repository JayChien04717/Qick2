# QICK 2.0 Master Design Plan（唯一規格來源）

**版本**：v3.0（2026-12-26；同日增補兩個 ADC tile、P1 繞線結論、flux 回授架構與 RFDC 設定）。v2.1 全文保留在 [archive/DESIGN_PLAN_v2.1.md](./archive/DESIGN_PLAN_v2.1.md)。  
**硬體**：AMD/Xilinx ZCU216（`xczu49dr-ffvf1760-2-e`，Gen 3 RFSoC）＋自製類比轉接板（取代 XM655）  
**工具**：Vivado 2023.1、PYNQ、QICK `0.2.436`  
**基底設計**：`v24/mux8_7864_n9_pfb226_weight`（已繞線，`WNS = +0.021 ns`；`v24/` 在上層 `qick-main` 工作目錄，不在本 repo）  

> [!IMPORTANT]
> 本文件與 `05`–`12` 有出入時，以本文件為準。文中的數字分成「實測」「計算／模擬」「待驗證」三類，對照表在第 10 節。

---

## 1. 需求與範圍

| 功能 | 需求 | 不做 |
| :--- | :--- | :--- |
| **Readout mux** | 只用於 resonator readout；一般設計在 `6–7 GHz`，偶爾低到 `5.5` 或高到 `7.5 GHz`；最多 8 tone，每個 pulse 可任選 1–8 個；掃頻只在初期找 resonator 時使用，不要求速度；ADC 端直接取樣解調 | 外部類比 mixer；mux 硬體掃頻 |
| **Qubit XY** | 掃頻 `50 MHz–8 GHz`（盡量涵蓋） | 即時 DRAG |
| **Flux** | DC pulse，搭配**高解析預失真**（最優先） | Crosstalk matrix（延到 Phase 2） |

### 相對 v2.1 的主要改變

| 項目 | v2.1 | v3.0 | 原因 |
| :--- | :--- | :--- | :--- |
| 基底 | 新建 `qick2_216_p1` | 改以 `v24` weight 版為底 | P1 繞線後 `WNS = −0.617 ns`；v24 已有 7 XY＋1 mux8＋PFB 且時序收斂 |
| Tile 分配 | 0–1 = Flux、2–3 = RF | **0–1 = RF、2–3 = Flux** | 沿用 v24 已收斂的 RF 部分。**轉接板必須跟著改** |
| 時脈 | 全部 `307.20 MHz` | RF `491.52`、Flux `245.76`、ADC `307.20 MHz` | Flux IIR 較容易收斂；RF 用 bypass 模式才有足夠頻寬 |
| Mux DAC 模式 | DUC＋NCO | Real bypass，`7.86432 GSPS` | 整段 `5.5–7.5 GHz` 都落在同一個 Nyquist zone |
| Readout ADC | 單一 tile，Zone 6 | **兩個 tile，各自設定取樣率** | 一顆 ADC 可用頻寬最多約 `0.98 GHz`，收不滿 `6–7 GHz` |
| Flux 濾波 | 2 極點 IIR＋FIR＋M×M crosstalk | **4 極點 IIR**；FIR 選配、crosstalk 延後 | 先把預失真精度做到位 |
| URAM | Phase 1 必用 | Phase 1 不需要 | DC pulse 只存邊緣波形，不需要大波形記憶體 |

---

## 2. 系統規格

### 2.1 通道與時脈

| Tile | 用途 | 取樣率 | Fabric 介面 | 耦合 |
| :--- | :--- | :--- | :--- | :--- |
| DAC Tile 0（`DAC00..03`） | XY ×4 | `7.86432 GSPS` real bypass；Phase 1c 改以 `9.58464 GSPS` 編譯 | 16 real/clk @ `491.52 MHz`（1c：`599.04 MHz`） | AC |
| DAC Tile 1（`DAC10`） | Readout mux ×1 | `7.86432 GSPS` real bypass | 16 real/clk @ `491.52 MHz` | AC |
| DAC Tile 1（`DAC11..13`） | XY ×3 | 同上 | 同上 | AC |
| DAC Tiles 2–3（`DAC20..23`、`DAC30..33`） | Flux ×8 | `3.93216 GSPS`（RFDC DUC 路徑、real→real、2× 內插） | 8 real/clk @ `245.76 MHz` | **DC** |
| ADC Tile 2（ADC B） | Readout | 以 `2.4576 GSPS` 編譯，可往下調 | ≤ `307.20 MHz` | AC |
| 另一個 ADC tile（ADC A，Phase 1c） | Readout 第二頻段 | 以 `2.4576 GSPS` 編譯，獨立往下調 | ≤ `307.20 MHz`，獨立時脈 | AC |

### 2.2 時脈規則

1. **編譯時用最高取樣率。** QICK 驅動只允許把取樣率往下調，不能往上；而且只能在初始化時設定，不能在程式執行中切換。
2. **共用時脈的 tile 必須同比例縮放。** v24 的 Tile 0 和 Tile 1 目前共用 `clk_dac0`，所以 Tile 0 無法單獨切換。Phase 1a 就要把 Tile 1 改接自己的 `clk_dac1`。
3. **tProc 的 `t_clk` 維持 `430.08 MHz`。** v24 直接取自 Tile 2 的 `clk_dac2`，換成 flux 後該時脈會變成 `245.76 MHz`。改由 `clk_core` MMCM 產生：`245.76 × 3.5 = 860.16 MHz`（VCO），`÷2 = 430.08`（`t_clk`）、`÷4 = 215.04`（`c_clk`）。
4. **Flux 的起始時間落在 `4.069 ns` 格點上**，這由 flux 的 fabric 時脈決定。更細的時間位置由邊緣波形處理，取樣點間隔為 `0.509 ns`。
5. **MTS 目前沒有。** v24 的 `Multi_Tile_Sync = false`，QICK 驅動也沒有 MTS 流程。沒有 MTS 時，每次重新初始化後 XY 與 flux 的相對延遲都可能改變，需重新校正。若要加入，SYSREF 選 `3.84 MHz` 可相容本計畫所有取樣率。

### 2.3 自製轉接板需求

| 路徑 | 需求 |
| :--- | :--- |
| XY（Tile 0、`DAC11..13`） | 寬頻 balun，目標 `50 MHz–8 GHz`；可切換濾波器：低於 `3.5 GHz`／`4.3–7.5 GHz`（Tile 0 上到 8 GHz 時另加一段） |
| Mux（`DAC10`） | `5.5–7.5 GHz` 帶通或高通，濾掉 `0.36–2.36 GHz` 的鏡像 |
| Flux（Tiles 2–3） | 主動差動轉單端 DC 驅動，**不可用磁性 balun**；AVTT、VOP、共模電壓依 PG269／DS926 核對；RFDC 的 `Link_Coupling` 改為 DC |
| ADC 分路 | 讀取回波要分給 ADC A、B 兩個輸入。可用雙工器，或功分器（每路至少損失 3 dB，放在放大器之後） |
| ADC A、B 的 BPF | 各自可更換，通帶對應 3.2 節的設定，阻帶 `>40–60 dB`。通帶邊緣到混疊鏡像只有約 `0.22–0.25 GHz`，濾波器要在這段內滾降完成 |

---

## 3. Readout mux（5.5–7.5 GHz、1–8 tone、免 mixer）

### 3.1 發射端

- `7.86432 GSPS` 的 Zone 2 為 `3.93–7.86 GHz`，涵蓋整段目標。mix-mode 的理想響應在 `5.5–7.5 GHz` 內起伏小於 1 dB。
- **1–8 tone 已由 mask 支援**，可任選組合。
- **要修的是振幅縮放。** `sg_mux8.v` 依 tone 數做粗略右移，3、5、6、7 tone 時分別損失 `2.5`、`4.1`、`2.5`、`1.2 dB`。改成全精度相加後飽和，由軟體設定每個 tone 的 gain，總和不超過滿刻度。
- **精簡架構**：每 tone 一個 DDS，再乘上 16 組固定相位旋轉，取代每 tone 16 個 DDS。從 `256 BRAM / 432 DSP` 降到 `4.5 BRAM / 292 DSP`（單獨繞線實測）。旋轉係數由硬體依 `PINC` 與 `GAIN` 計算，寫 `WE_REG` 後約 0.55 µs 在同一個樣本切換，暫存器表與 `axis_sg_mux8_v1` 相容。
- **換用時的差異**：gain 不再依 tone 數自動縮小，8 個等振幅 tone 時每個最多設 1/8；脈衝長度為 `nsamp`（舊 IP 是 `nsamp + 2`）；命令到輸出固定 32 clk（65 ns），readout 觸發時間要重新校正。
- 加上 8 tone 共用的上升／下降邊緣窗，降低旁瓣。

### 3.2 接收端

直接取樣可行，但一顆 ADC 的一個 Nyquist zone 最多只有 `1.229 GHz`，扣掉兩側各 10% 後約 `0.98 GHz`，收不滿 `6–7 GHz`。因此用**兩個 ADC tile 各接一組 PFB**，初始化時選擇設定：

| 設定 | ADC A | ADC B | 同時涵蓋 | 重疊 |
| :--- | :--- | :--- | :--- | :---: |
| **L：一般／偏低頻** | `2.1504 GSPS`，Zone 6：`5.48–6.34 GHz` | `2.4576 GSPS`，Zone 6：`6.27–7.25 GHz` | **`5.48–7.25 GHz`** | `0.08 GHz` |
| **H：偏高頻** | `2.33472 GSPS`，Zone 6：`5.95–6.89 GHz` | `2.21184 GSPS`，Zone 7：`6.75–7.63 GHz` | **`5.95–7.63 GHz`** | `0.14 GHz` |

- 兩種設定都完整涵蓋 `6–7 GHz`。切換時要重新初始化，並更換兩個 BPF。
- 每個 tone 由軟體指定給 ADC A 或 B；落在重疊區的 tone 兩邊都可以。
- **限制**：同一顆晶片若同時有接近 `5.5` 和 `7.5 GHz` 的 resonator，兩種設定都無法同時收滿。
- **Phase 1c 之前只有一顆 ADC**：resonator 全落在 `6.11–7.07 GHz`（`2.39616 GSPS`）或 `5.95–6.89 GHz`（`2.33472 GSPS`）內時即可使用。
- Zone 6 的頻譜方向是反的，Zone 7 是正的，由驅動處理。
- **不採用**一顆 ADC 配 2 GHz 寬 BPF：相鄰 zone 的雜訊會摺疊進來，最多差 3 dB，tone 也可能互相重疊。

> [!WARNING]
> DS926 列出 ZU4xDR 的 ADC 滿功率頻寬（−3 dB）典型值為 `6 GHz`，`6–7.5 GHz` 在規格之外。另外，`100 fs` RMS 抖動在 `7.5 GHz` 會把單點 SNR 限制在約 `46.5 dB`。**必須先用現有 v24 接訊號源實測，再定案轉接板。**

### 3.3 Resonator 掃頻：用軟體

掃頻只在初期量 resonator 頻譜時需要，因此**由 Python 逐點設定頻率**，沿用 v24 現有功能，不需要為掃頻改動 mux 或 PFB 的 RTL。

- 每個頻率點重設一次 mux 與 PFB，8 個 resonator 可同時掃。
- mux 與 PFB 的頻率是分開寫入的，各點之間的相位不保證連續。找 resonator 以**振幅**為主；若需要連續相位，先實測確認。
- 每段掃頻都要落在所屬 ADC 的可用頻段內（3.2 節）。
- 需要較快的單 tone 掃頻時，v24 的 `signal_gen_v6`＋`dyn_readout` 已支援硬體掃頻，但走 XY 的 DAC 與另一個 ADC 輸入。

**不做 8-tone 硬體掃頻**：PFB 必須加入自動換 channel 與 DAC／ADC 同步步進，複雜度高，也會增加 readout 路徑的時序風險，對初期掃頻的幫助不大。

---

## 4. Qubit XY（掃頻 50 MHz–8 GHz）

沿用 v24 的 `axis_signal_gen_v6`，不使用 P1 的 `qick2_xy_drive`。需要 DRAG 時直接寫進 I/Q 波形。

| 取樣率 | Zone 1 | Zone 2 | 可用時間 |
| :--- | :--- | :--- | :--- |
| `7.86432 GSPS` | `0.05–3.54 GHz` | `4.33–7.47 GHz` | Phase 1a，7 路全部 |
| `9.58464 GSPS` | `0.05–4.31 GHz` | `5.27–9.10 GHz` | Phase 1c，只有 Tile 0 的 4 路 |

- **每一段可用一次硬體掃頻完成**；換 zone 或換取樣率要由軟體重新設定。
- **`3.54–4.33 GHz` 在 Phase 1a 仍能輸出**，但鏡像離得太近（小於 `0.79 GHz`），難以用濾波器去除。若有 qubit 落在這裡，要等 Phase 1c，或用下面的雙取樣率比對。
- **鏡像會造成假 qubit。** 驅動 `3.0 GHz` 時，`4.86 GHz` 會同時出現只低約 `4 dB` 的鏡像；用 Zone 2 時也有同樣情況。處理方式二選一：
  1. 轉接板上的可切換濾波器。
  2. 用兩種取樣率各掃一次：真的共振頻率不變，鏡像造成的會移動。
- **Tile 0 上 `599.04 MHz` 的風險**：v24 最緊的路徑就在 `signal_gen_v6` 的相位計算（`491.52 MHz` 時只剩 `+0.021 ns`），需要額外加 pipeline。

---

## 5. Flux（DC pulse＋高解析預失真）

### 5.1 架構

```mermaid
flowchart LR
    CMD["DC pulse 指令<br/>上升緣 / 平台值 / 下降緣"] --> EDGE["邊緣波形 RAM<br/>512 clk ≈ 2.08 µs / 路"]
    EDGE --> SUM["x"]
    SUM --> FAST["快極點 ×1<br/>8 lane 逐點精確計算<br/>4-clk look-ahead"]
    SUM --> SLOW["慢極點 ×3<br/>每 clk 更新 + 線性內插<br/>4-clk look-ahead"]
    FAST & SLOW --> ADD["y = x + Σ Bᵢ·(x − sᵢ)"]
    XT["Crosstalk matrix<br/>(Phase 2 預留介面)"] -.-> SUM
    ADD --> FIR["短 FIR<br/>(選配)"] --> SAT["+ DC bias<br/>rounding / 飽和旗標"] --> DAC["RFDC 2× 內插<br/>3.93216 GSPS"]
```

### 5.2 數值規格

| 項目 | 規格 | 說明 |
| :--- | :--- | :--- |
| 極點 | 每路 4 個：1 快（`τ < 20 ns`）＋3 慢（`τ ≥ 20 ns`） | 正負振幅皆可 |
| 係數 | 18-bit 尾數＋指數位移 | 長 `τ` 不會被捨入成 0 |
| 狀態 | 48-bit | 避免長尾累積誤差 |
| 回授迴路 | **4-clk look-ahead**：`S[m] = S[m−4] + G·(ū[m] − S[m−4])` | 數學上與單拍等價，但迴路內可放 4 級 pipeline；4 組狀態交錯，每 clk 仍更新一次 |
| 洩漏係數 | **必須等於該極點輸入權重的總和** | 確保穩態補償量回到 0；P1 的 IIR 就是錯在這裡。上式的 `ū` 是權重總和恆為 1 的平均，因此自動成立 |
| 輸出 | 16-bit，convergent rounding | DAC 為 14-bit，不加 dither |
| 溢位 | 飽和，並保留可讀回的旗標 | 不允許靜默溢位 |
| 狀態清除 | 由軟體明確下指令 | 線路本身有記憶，pulse 之間不可自動清零 |

### 5.3 模擬結果

線路模型為 `8 ns`、`60 ns`、`1 µs`、`30 µs` 四段失真（振幅 −5%、3%、−2%、1.5%），播放 `20 µs` DC pulse。數字為相對平台值的最大誤差：

| | 邊緣後 5–40 ns | 40 ns–1 µs | 15–20 µs | 關閉後的尾巴 |
| :--- | :---: | :---: | :---: | :---: |
| 不補償 | 1.31% | 1.08% | 0.91% | 0.81% |
| P1 現有數值格式 | 0.12% | 0.054% | 0.14% | 0.16% |
| **v3.0（含 14-bit DAC）** | **0.014%** | **0.013%** | **0.012%** | **0.012%** |

Look-ahead 架構另以逐位元整數模型驗證：同一條線路、`8 µs` DC pulse、16-bit 輸出（不含 DAC 量化），最大誤差 `0.007%`。

這是理想線路模型下的數位誤差。實際上限取決於線路步階響應量得多準，因此校正流程（量步階響應 → 擬合指數 → 換算反向極點）要和 IP 一起交付。

### 5.4 實作風險

- **單拍回授不可行，已改架構。** 把回授迴路單獨在 `245.76 MHz` 繞線的結果：

  | 回授結構 | slack | 每個迴路的 DSP |
  | :--- | :---: | :---: |
  | 48-bit 狀態、單拍（v3.0 原設計） | **`−0.479 ns`** | 3 |
  | 27-bit 狀態、單拍 | `+0.622 ns` | 1 |
  | 48-bit 狀態、每 2 clk 更新 | `+0.898 ns` | 3 |
  | **48-bit 狀態、4-clk look-ahead（採用）** | **`+1.100 ns`** | **1** |

  這是只有迴路本身的結果；look-ahead 另需 2 顆 DSP 做輸入的加權平均。整顆 IP 的結果見第 7 節 0a。
- **固定延遲**：從命令到輸出固定 45 clk（`183 ns`）。它不影響波形，但 XY 與 flux 的相對延遲校正要把它算進去。
- **RFDC 設定**：已用 Vivado 確認（見第 7 節 0b）。Real 資料走 `No DUC` 時只接受 1×、16 samples/clk，所以原本的「bypass＋2×」和備案「`1.96608 GSPS`、1×、8 samples/clk」都不合法。改用 `DUC 0 to Fs/2`、Real→Real、2×、8 samples/clk，fabric 時脈同樣是 `245.76 MHz`。
- **過陡的邊緣**：2× 內插濾波器的通帶約到 `0.79 GHz`（以 80% Nyquist 估計），邊緣波形要先限頻寬，否則會有 ringing。

---

## 6. 資源預算

### 6.1 真實基準

| 設計 | LUT（/425,280） | DSP（/4,272） | BRAM（/1,080） | URAM | 時序 |
| :--- | :---: | :---: | :---: | :---: | :--- |
| `v24/mux8_7864_n9` | 156,330 | 2,124 | 1,041 | 0 | `+0.004 ns` |
| `v24/mux8_7864_n9_pfb226` | 156,662 | 2,124 | 1,041 | 0 | **`−0.316 ns`，未收斂** |
| **`v24/mux8_7864_n9_pfb226_weight`（本計畫基底）** | **159,660** | **2,160** | **1,042** | **0** | **`+0.021 ns`** |
| `qick2_216_p1`（停用，繞線後） | 176,988 | 3,167 | 868.5 | 0 | **`−0.617 ns`，未收斂** |

> v2.1 把 `+0.004 ns` 記在 `pfb226` 上，那其實是 `mux8_7864_n9` 的結果。

### 6.2 v3.0 估算

| 階段 | DSP | BRAM |
| :--- | :---: | :---: |
| 1a：8 路 int4 換成 flux | ~1,900（45%） | ~930（86%） |
| 1b：加上精簡 mux | **~1,760（41%）** | **~680（63%）** |
| 1c：再加第二組 ADC＋PFB | **~2,010（47%）** | **~820（76%）** |
| 1c＋每路 8-tap FIR | ~2,530（59%） | ~820（76%） |
| 1c＋每路 16-tap FIR | ~3,040（71%） | ~820（76%） |

Flux 以每路 59 DSP、2 BRAM 計，這是 0a 單獨繞線的實際用量（1 快＋3 慢）。若改用 2 快＋2 慢，每路 86 DSP，8 路共多 216 DSP。第二組 PFB 已確定要做，而 P1 在 74% DSP 時沒有收斂，因此 **FIR 上限先定為每路 8 tap**，且要等 1c 收斂後才評估。

若 BRAM 吃緊：總 tone 數最多 8，兩組 PFB 可共用 8 組 readout buffer，約省 `127` BRAM。代價是要多做跨時脈與選擇邏輯，驅動也要跟著改。

---

## 7. 開發階段

| 階段 | 工作 | 通過條件 |
| :--- | :--- | :--- |
| **0a（通過）** | 新 flux IP [`qick2_flux_predist`](./firmware/ip/qick2_flux_predist/README.md)：RTL、逐位元 Python 模型、testbench、單獨繞線腳本 | 逐位元一致（約 14.8 萬個樣本）；5.3 節測例誤差 `0.0048%`（規格 `0.02%`，16-bit 輸出）；`245.76 MHz` 單獨繞線 `WNS = +1.576 ns`（規格 `+0.2 ns`） |
| **0b（IP 設定已確認）** | Flux tile：`DUC 0 to Fs/2`、Real→Real、2×、8 samples/clk、DC coupling → `245.76 MHz`；ADC 五種取樣率（real、1×、8 samples/clk）與 Tile 0 `9.58464 GSPS` → `599.04 MHz` 也都合法 | 剩下的檢查併入 1a：BD 實際接上的時脈與 IP 要求一致 |
| **0c** | 用現有 v24 量 ADC 在 `5.5–7.5 GHz` 的增益、SNR、SFDR | 有實測曲線，可定案轉接板的分路與 BPF |
| **1a** | v24 換上 8 路 flux；Tile 1 改接 `clk_dac1`；`t_clk` 改由 MMCM 產生 | 全晶片 `WNS ≥ 0`；上板後 XY、mux、readout 與 v24 表現一致；flux 步階響應通過 |
| **1b** | 精簡 mux [`qick2_sg_mux8`](./firmware/ip/qick2_sg_mux8/README.md)、每 tone gain、邊緣窗。**IP 單獨驗證已通過**，尚未放進全晶片 | IP：255 種 tone 組合與模型逐位元一致；數位 SFDR 最差 `97 dBc`（規格 `80 dBc`）；`491.52 MHz` 單獨繞線 `WNS = +0.351 ns`（規格 `+0.2 ns`）。全晶片：`WNS ≥ 0`、BRAM ≤ 70% |
| **1c** | 第二個 ADC tile＋第二組 PFB；視需要將 Tile 0 改以 `9.58464 GSPS` 編譯 | `WNS ≥ 0`；L、H 兩種設定都能鎖定；重疊區的 tone 在兩顆 ADC 量到相同頻率；Tile 0 能在兩種取樣率間切換 |
| **2a** | Crosstalk matrix（8×8、8 lane 全速約 512 DSP，先評估稀疏版本）、選配 FIR | 依 1c 實測資源決定範圍 |
| **2b** | 分散式 sequencer、`XCOM`（見 [`11`](./11_phase2_distributed_sequencer_and_compiler.md)） | 開工前依 v3.0 時脈重算 |
| **3** | `emission_1dac.bit`：獨立專案 | 不變 |
| **4** | Hub FPGA＋GPU QEC 解碼：遠期研發 | 不變 |

**每次建置都要通過的關卡**（來自 P1 的教訓）：

1. 每顆新 IP 先單獨繞線，`WNS ≥ +0.2 ns` 才能放進全晶片；一次只換一顆。
2. 建置腳本遇到 `WNS < 0` 或 `WHS < 0` 必須報錯停止，不輸出 `.bit`。
3. 新 IP 的 `DPIP-2`、`DPOP-3`、`DPOP-4` 警告要是 0，或逐條說明原因。
4. 從最終 `.hwh` 比對 RFDC 每個 tile 需要的 fabric 時脈與實際接上的時脈。

Phase 1a 的 `.hwh` 與上游 `qick` 相容，建議先用上游套件，只為 flux 與新 mux 增加驅動。是否維持 v2.1 的獨立套件 `python/qickv2/` 見第 11 節。長 RB 的 32-bit 壓縮格式（見 [`08`](./08_compiler_and_gapless_rb.md)）維持為後續選項，不擋 Phase 1。

---

## 8. 上游 QICK 的已知問題與處理

| 問題（已對照原始碼） | v3.0 處理 |
| :--- | :--- |
| `signal_gen.v` 以截斷取代 rounding | Phase 1a 不動；確認時序有餘裕後再修 |
| `sg_mux8.v` 粗略縮放、無邊緣窗；`dds_top.v` 的 `GAIN_REG` 沒有與 `WE_REG` 同步 | 已在 `qick2_sg_mux8` 修正，Phase 1b 換上 |
| mux 與 PFB 的頻率不受 tProc 控制 | 不改；初期掃頻用軟體即可（3.3 節） |
| `axis_pfb_readout_v4` 只有 7 taps/branch，且內部截斷 | 先量鄰近 tone 的實際串擾，不足再升級 |
| `PMEM`／`WMEM`／`DMEM` 預設偏小，長 RB 編譯失敗 | 後續改用壓縮 RB 或加大記憶體 |
| 17 顆 `sg_translator` | flux IP 直接接 tProc 格式可省 8 顆；其餘留到 Phase 2b |

---

## 9. `qick2_216_p1` 的處置

**停用，`.bit` 不可上板。** 除了時序沒過，RFDC 的 Tiles 2/3 需要 `122.88 MHz`，BD 卻給 `245.76 MHz`；這是兩個獨立的問題。

### 9.1 繞線完成後的結果

`write_bitstream` 於 2026-12-26 完成，492,949 條 net 全部繞通。但 setup 沒過：`WNS = −0.617 ns`、`TNS = −595.4 ns`，4,974 個失敗端點全在 `RFDAC2_CLK`（`245.76 MHz`）；hold 與其他時脈都有過。

| 失敗端點來源 | 數量 | 最差 slack |
| :--- | :---: | :---: |
| flux IP 內部 | 4,321 | `−0.617 ns` |
| `signal_gen_v6` → flux IP 輸入 | 471 | `−0.410 ns` |
| flux IP → RFDC | 5 | `−0.135 ns` |
| 與 flux 無關（`signal_gen_v6` 125、`int4` 25、tProc 21、mux 3、reset 3） | 177 | `−0.295 ns` |

- **主因是 flux IP**：96% 的失敗端點與它有關。乘法和加法擠在同一拍，DSP 內建的 pipeline 暫存器沒用到。DRC 的 `DPIP-2`／`DPOP-3`／`DPOP-4` 共 1,887／1,074／1,389 條，其中 flux 占 1,671／1,059／1,096；v24 只有 195／4／166。
- **拿掉 flux 的路徑後，這次布局仍有 `−0.295 ns`**。`signal_gen_v6` 與 tProc 在 v24 以更高的時脈（`491.52` 與 `430.08 MHz`）都有收斂，因此推測是布局與繞線資源被 flux 擠壓，而不是電路本身太慢；沒有重新布局驗證。
- **跨時脈**：`report_cdc` 列出 `clk_pl_0 → RFDAC2_CLK` 有 36,013 個端點，其中 19,985 個標為 unsafe。flux IP 的係數暫存器沒有同步就直接使用，是已確認的來源之一；沒有逐一歸類，v24 也沒有同樣的報告可以對照。
- **壅塞**：P1 為 level 6（64×64），v24 為 level 5（32×32）。
- **流程缺少把關**：flux IP 沒有單獨繞線過就進全晶片，建置腳本遇到負的 WNS 也照樣輸出 `.bit`。第 7 節已加入對應規則。

### 9.2 重用程式碼前要先處理

| 元件 | 問題 |
| :--- | :--- |
| `qick2_flux_drive` | 係數用 `32767` 而非 `32768`，穩態會殘留補償量；設定暫存器跨時脈沒有同步；乘加路徑沒有 pipeline。由 Phase 0a 的新 IP 取代 |
| `qick2_xy_drive` | DRAG 接在相位旋轉之後且只加到 Q，Virtual-Z 不為 0°／180° 時就錯 |
| `qick2_ro_mux` | `step_sweep_i` 沒有邊緣偵測，一次觸發會跳約 10 步 |
| `qick2_rx_pipeline` | 忽略 `tvalid`、積分窗最長 63 clk、觸發訊號沒有同步 |
| `python/qickv2` | `trace_forward` 不認得新 IP；`QtxXyDrive` 的暫存器表與 RTL 不符 |

---

## 10. 證據狀態

| 類別 | 內容 |
| :--- | :--- |
| **實測**（Vivado 報告、HWH、原始碼） | 6.1 節全部數字；9.1 節 P1 繞線結果；5.4 節回授迴路、0a flux IP 與 1b mux IP 的單獨繞線；RFDC IP 接受的 flux、ADC、Tile 0 設定（0b）；v24 的 tile 時脈接法與 `Multi_Tile_Sync`；取樣率只能調降；mux 與 PFB 頻率由 AXI 暫存器設定；第 8、9 節的 RTL 問題 |
| **計算／模擬** | 頻段與鏡像、L／H 兩種 ADC 設定、mix-mode 響應、tone 縮放損失、flux 誤差（逐位元模型）、mux 數位 SFDR、6.2 節資源估算 |
| **待驗證** | ADC 在 `6–7.5 GHz` 的表現（0c）；bypass 模式的可用頻段比例（取 `0–0.45` 與 `0.55–0.95 Fs`，PG269 原文未能逐字核對）；flux IP 與 mux IP 在全晶片中的時序（1a、1b）；RFDC 2× 內插濾波器的實際通帶；軟體掃頻時各點之間的相位連續性；Tile 0 在 `599.04 MHz` 收斂（1c） |

---

## 11. 待決定

1. **讀取回波用雙工器還是功分器分給兩顆 ADC？** 雙工器損失小，但分頻點固定，L 與 H 設定要各做一組；功分器兩種設定都能用，但每路至少少 3 dB。
2. **是否有 qubit 落在 `3.54–4.33 GHz`？** 若有，Phase 1c 的 Tile 0 升級要提前。
3. **能否接受每次初始化後重新校正 XY 與 flux 的相對延遲？** 不能的話，MTS 要排進 Phase 1。
4. **線路步階響應的最短與最長時間常數？** 決定 4 個極點夠不夠，以及是否需要硬體 FIR。
5. **Python 套件維持獨立的 `python/qickv2/`，還是改成在上游 `qick` 外加驅動？** 建議後者：`qickv2` 目前幾乎是上游的整份複製，之後每次上游修正都要手動搬。
