# 單元十（ZCU216 16-DAC 實作規格）：通道、時脈樹、記憶體與 v24 → v3.1 改動清單

> **版本狀態**：v3.1（2026-12-26，對齊 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md)）。舊版「統一 `307.20 MHz`、Tiles 0–1 = Flux」的方案保留在 [archive](./archive/10_zcu216_16dac_qick2_floorplan_v2.1.md)。

本單元說明如何把 `v24/mux8_7864_n9_pfb226_weight` 改成 v3.1。規格與理由以 `DESIGN_PLAN.md` 為準，這裡只寫實作細節。

---

## 一、通道對照

| DAC | v24 現況 | v3.1 |
| :--- | :--- | :--- |
| `DAC00..03` | `axis_signal_gen_v6` ×4 | 不變（XY） |
| `DAC10` | `axis_sg_mux8_v1` | 1a 不變；1b 換成 `qick2_sg_mux8` |
| `DAC11..13` | `axis_signal_gen_v6` ×3 | 不變（XY） |
| `DAC20..23`、`DAC30..33` | `axis_sg_int4_v2` ×8，`6.88128 GSPS` | **flux IP ×8，`3.93216 GSPS`** |
| ADC Tile 2（ADC B） | `axis_pfb_readout_v4`＋`axis_dyn_readout_v1` | 不變 |
| 另一個 ADC tile（ADC A） | 未使用 | 1c 新增，接第二組 PFB，使用自己的 `clk_adc` |

---

## 二、時脈樹

```mermaid
flowchart LR
    REF["CLK104 參考<br/>245.76 MHz"] --> D0 & D1 & D2 & A2
    D0["DAC Tile 0<br/>7.86432 GSPS"] -->|"clk_dac0 491.52 MHz"| XY0["XY ×4"]
    D1["DAC Tile 1<br/>7.86432 GSPS"] -->|"clk_dac1 491.52 MHz<br/>(1a 新接)"| MX["mux ×1 + XY ×3"]
    D2["DAC Tiles 2–3<br/>3.93216 GSPS"] -->|"clk_dac2 245.76 MHz"| FL["Flux ×8"]
    D2 -->|"clk_dac2 245.76 MHz"| TT["tProc t_clk"]
    D2 --> MM["clk_core MMCM<br/>VCO 1505.28 MHz (×6.125)"]
    MM -->|"÷7 = 215.04 MHz"| TC["tProc c_clk"]
    A2["ADC Tile 2 (226)<br/>2.4576 GSPS"] -->|"clk_adc2 307.20 MHz"| RX["PFB / DDC / buffer"]
```

各時脈域都來自同一個參考時脈，但沒有 MTS，因此彼此之間一律當成**非同步**處理，`491.52 / 245.76` 雖然剛好是 2 也一樣。**tProc 與 flux 共用同一條 `clk_dac2`，兩者之間沒有跨時脈電路**；`t_clk` 選 `245.76 MHz` 的理由、代價與驗證步驟見 `DESIGN_PLAN.md` 2.2 節。Phase 1c 雙 ADC 若要跑不同 `fs`，必須由 `ADC2_Clock_Dist` **轉送 `245.76 MHz` refclk（非採樣時脈）** 給**相鄰**的 ADC Tile 1 或 3（CLK104 的參考時脈只接 Tile 226），並啟用各自獨立的 PLL。代碼用 `1`（Input Refclk），不可用 `2`（PLL output）。

---

## 三、Phase 1a 的 Block Design 改動清單

1. **RFDC Tiles 2–3**：取樣率改 `3.93216 GSPS`、`DAC_Mode = DUC 0 to Fs/2`（代碼 0）、real 資料、Mixer Mode `Real->Real`（代碼 2，Mixer Type 要選 `Coarse`，代碼 1）、2× 內插、8 samples/clk、`Link_Coupling` 改 DC。這組設定已用 RFDC IP 確認合法；`No DUC`（代碼 3）不能搭配 2× 內插。改完後確認 IP 要求的 `s2/s3_axis_aclk` 是 `245.76 MHz`，且與實際接上的時脈一致。P1 就是這一步差了 2 倍。
2. **移除 8 顆 `axis_sg_int4_v2`，換上 `qick2_flux_predist`**（忙線保護已補上並重新驗證）。對應的 8 顆 `sg_translator` **保留**，因為 flux IP 沿用 `signal_gen_v6` 的 160-bit 命令格式。邊緣波形沿用 `axis_switch_gen` 的 `M07–M14` 載入。**`s0_axis` 格式已確認相容**：`axis_switch_gen` 與 flux IP 都是 32-bit，QICK 每個取樣打包成 `{Q[31:16], I[15:0]}`，flux IP 只取低 16-bit 的 I，Q 會被忽略。
3. **Flux 命令不需要 CDC。** tProc、`sg_translator`、`axis_tmux_v1` 與 flux IP 都在 `clk_dac2`，接法與 v24 的 int4 相同。flux IP 內建 16 筆命令佇列。到 XY、mux、readout 的 CDC 全部保留。
4. **`clk_core`**：輸入改為 `245.76 MHz`，只輸出 `c_clk = 215.04 MHz`（`×6.125`、`÷7`，VCO `1505.28 MHz`）。`t_clk` 留在 `clk_dac2`，不經過 MMCM。
5. **Tile 1 改接 `clk_dac1`**：包含 `s1_axis_aclk`、mux、`DAC11..13` 的三顆 `signal_gen_v6`、它們的 `axis_clock_converter`，並新增一顆 `proc_sys_reset`。
6. **`timing.xdc`**：`clk_dac2` 仍是 tProc 時脈，另外為 `clk_dac1` 補上非同步群組。`clk_dac2 ↔ clk_dac0／clk_dac1` 一定要設成非同步：頻率比是整數，漏掉的話 Vivado 會把它們當成同步路徑去收斂。

**Phase 1c 前置提醒**：`qick_processor` 的 `IN_PORT_QTY` 與 `axis_switch` 的 slave 埠上限都是 `16`。v24 已有 8 路 PFB＋1 路 `dyn_readout`，第二組 PFB 若各自配 buffer 就是 17 路，因此鎖定**兩組 PFB 共用 8 組 readout buffer**；備案與埠數對照見 `DESIGN_PLAN.md` 6.2 節。轉接板信號順序為 **`LNA → 分路器/雙工器 → 各自獨立 SMA BPF_A / BPF_B → ADC A / ADC B`**。

**1a 完成後的檢查**：`report_cdc` 沒有未處理的項目、`report_clock_interaction` 沒有意外的同步路徑、`WNS ≥ 0`，且 QICK 能載入 `.hwh` 並列出全部 16 個產生器。

**目前結果（2026-12-27）**：前三項已通過（`WNS = 0.000 ns`、繞線錯誤 0），RFDC 時脈與 `f_time` 也已從 `.hwh` 核對。**「列出 16 個產生器」已用 `python/qickv2` 離線確認**（真正的 `.hwh`、假的 PYNQ 環境），還沒在板子上載入。數字見[專案說明](./firmware/projects/qick2_216_1a/README.md)。

---

## 四、記憶體配置

v24 用掉 `1,042 / 1,080` BRAM，主要用在這些地方：

| 模組 | BRAM | v3.1 處理 |
| :--- | :---: | :--- |
| `axis_signal_gen_v6` ×7 | 336 | 保留；XY 只做掃頻時可縮短波形長度，再省一部分 |
| `axis_sg_mux8_v1` ×1 | 256 | 1b 換成 `qick2_sg_mux8`，降到 4.5 |
| `axis_weighted_buffer` ×9 | 142.5 | 保留；1c 兩組 PFB 共用其中 8 組，不增加 |
| `axis_sg_int4_v2` ×8 | 128 | 換成 flux 後約 16 |
| `qick_processor` | 96.5 | 保留 |
| `ddr4` | 29.5 | 保留；不需要長時間連續擷取時可移除 |
| `mr_buffer_et` | 8 | **保留**，Phase 0c 量 ADC 時會用到 |

以上改動不需要 URAM。之後若要放長 RB 序列或加深擷取長度，再依 [`12`](./12_uram_analysis_and_md_review.md) 的原則使用。

---

## 五、ADC 直接取樣的檢查項目（Phase 0c）

1. **頻率響應**：在 `5.5–7.5 GHz` 每 100 MHz 量一點，記錄增益與回波損耗。DS926 的 −3 dB 典型值是 `6 GHz`，之後會繼續滾降。
2. **SNR 與抖動**：`100 fs` RMS 抖動下的**單樣本（全 Nyquist 頻寬）**SNR 上限，`5.5 / 6.5 / 7.5 GHz` 分別為 `49.2 / 47.8 / 46.5 dB`（若抖動是白雜訊，`1 µs` 解調積分約可補回 `30 dB`）。積分補不回來的近端相位雜訊才是重點，要量 LMK04828 參考時脈加 tile 內部 PLL 這條路徑；QICK 在 ZCU216 沒有用 LMX2594。
3. **雜訊摺疊**：比較加與不加 BPF 的底噪。
4. **取樣率切換**：確認 `2.4576`、`2.39616`、`2.33472`、`2.21184`、`2.1504 GSPS` 都能鎖定，且頻率讀值正確。Zone 6 的頻譜方向是反的，Zone 7 是正的。
5. **頻段邊緣**：量 `DESIGN_PLAN.md` 3.2 節 L、H 兩種設定的邊緣與重疊區，確認 10% 保護帶是否足夠。
