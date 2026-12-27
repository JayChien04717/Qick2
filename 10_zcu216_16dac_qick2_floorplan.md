# 單元十（ZCU216 16-DAC 實作規格）：通道、時脈樹、記憶體與 v24 → v3.4 改動清單

> **版本狀態**：v3.4（2026-12-27，對齊 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md)；**定案維持單一 ADC `Tile 2 blk 2`**，不啟用第 2 顆 ADC `Tile 1`）。舊版保留在 [archive](./archive/10_zcu216_16dac_qick2_floorplan_v2.1.md)。

本單元說明如何把 `v24/mux8_7864_n9_pfb226_weight` 改成 v3.4。規格與理由以 `DESIGN_PLAN.md` 為準，這裡只寫實作細節。v24 是自行修改過的版本，只當施工起點；**和官方比較時一律以 `rfbv2_standard` 為準**（`DESIGN_PLAN.md` 1.1 節）。外部類比濾波器由硬體端另行處理，不在本文件範圍內。

---

## 一、通道對照

| 通道 | v24 現況 | v3.4 目標（主線 `1b`） |
| :--- | :--- | :--- |
| `DAC00..03` | `axis_signal_gen_v6` ×4（`7.86 GSPS`, `N=9`） | **升級 `9.58464 GSPS`（`599.04 MHz`）、`N=11`（`3.42 µs`）**（1a–1b 初版為 `7.86 GSPS, N=9`） |
| `DAC10` | `axis_sg_mux8_v1` | 1a 不變；1b 起換成 `qick2_sg_mux8` |
| `DAC11..13` | `axis_signal_gen_v6` ×3（`7.86 GSPS`, `N=9`） | 維持 `7.86432 GSPS`（共用 Tile 1 時脈），**`N=10`（`2.08 µs`）** |
| `DAC20..23`、`DAC30..33` | `axis_sg_int4_v2` ×8，`6.88128 GSPS` | **flux IP ×8，`3.93216 GSPS`，目標 `N=11`（`8.33 µs` 邊緣 RAM）** |
| ADC Tile 2（唯一 ADC） | `axis_pfb_readout_v4`＋`axis_dyn_readout_v1` ×1 | PFB ×1 ＋ **`axis_dyn_readout_v1` ×2（目標上限）**；`N_BUF=N_WGT=10/12` |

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
    A2["ADC Tile 2 (226)<br/>2.4576 GSPS"] -->|"clk_adc2 307.20 MHz"| RX["PFB / DDC×2 / buffer"]
```

各時脈域都來自同一個參考時脈，但沒有 MTS，因此彼此之間一律當成**非同步**處理，`491.52 / 245.76` 雖然剛好是 2 也一樣。**tProc 與 flux 共用同一條 `clk_dac2`，兩者之間沒有跨時脈電路**；`t_clk` 選 `245.76 MHz` 的理由、代價與驗證步驟見 `DESIGN_PLAN.md` 2.2 節。**只使用單一 ADC（`Tile 2`，bank 226）**，不需要轉送參考時脈到其他 ADC Tile。

---

## 三、Phase 1a 的 Block Design 改動清單

1. **RFDC Tiles 2–3**：取樣率改 `3.93216 GSPS`、`DAC_Mode = DUC 0 to Fs/2`（代碼 0）、real 資料、Mixer Mode `Real->Real`（代碼 2，Mixer Type 要選 `Coarse`，代碼 1）、2× 內插、8 samples/clk、`Link_Coupling` 改 DC。這組設定已用 RFDC IP 確認合法；`No DUC`（代碼 3）不能搭配 2× 內插。改完後確認 IP 要求的 `s2/s3_axis_aclk` 是 `245.76 MHz`，且與實際接上的時脈一致。P1 就是這一步差了 2 倍。
2. **移除 8 顆 `axis_sg_int4_v2`，換上 `qick2_flux_predist`**（忙線保護已補上並重新驗證）。對應的 8 顆 `sg_translator` **保留**，因為 flux IP 沿用 `signal_gen_v6` 的 160-bit 命令格式。邊緣波形沿用 `axis_switch_gen` 的 `M07–M14` 載入。**`s0_axis` 格式已確認相容**：`axis_switch_gen` 與 flux IP 都是 32-bit，QICK 每個取樣打包成 `{Q[31:16], I[15:0]}`，flux IP 只取低 16-bit 的 I，Q 會被忽略。
3. **Flux 命令不需要 CDC。** tProc、`sg_translator`、`axis_tmux_v1` 與 flux IP 都在 `clk_dac2`，接法與 v24 的 int4 相同。flux IP 內建 16 筆命令佇列。到 XY、mux、readout 的 CDC 全部保留。
4. **`clk_core`**：輸入改為 `245.76 MHz`，只輸出 `c_clk = 215.04 MHz`（`×6.125`、`÷7`，VCO `1505.28 MHz`）。`t_clk` 留在 `clk_dac2`，不經過 MMCM。
5. **Tile 1 改接 `clk_dac1`**：包含 `s1_axis_aclk`、mux、`DAC11..13` 的三顆 `signal_gen_v6`、它們的 `axis_clock_converter`，並新增一顆 `proc_sys_reset`。
6. **`timing.xdc`**：`clk_dac2` 仍是 tProc 時脈，另外為 `clk_dac1` 補上非同步群組。`clk_dac2 ↔ clk_dac0／clk_dac1` 一定要設成非同步：頻率比是整數，漏掉的話 Vivado 會把它們當成同步路徑去收斂。

**Readout 埠數提醒**：`qick_processor` 的 `IN_PORT_QTY` 與 `axis_switch` 的 slave 埠上限都是 `16`。維持單一 ADC（8 路 PFB）再加目標 2 路 `dyn_readout` 共 10 路（`IN_PORT_QTY = 11 ≤ 16`、`ps8_0_axi_periph = 46 ≤ 64`），完全放得下（見 `DESIGN_PLAN.md` 6.2 節）。外部類比濾波器另行處理，不在本文件範圍內。

**Phase 1b 的改動與 v3.4 目標**（腳本是 [`bd_1b.tcl`](./firmware/projects/qick2_216_1b/bd_1b.tcl)，接在 1a 之後執行）：

- **1b 初版（已合成）**：`axis_sg_mux8_v1_0` 換成 `qick2_sg_mux8_0`，位址、時脈與命令路徑不變；維持單一 ADC（`Tile 2`）。
- **繞線前待補齊（v3.4 目標，尚未做）**：見 `DESIGN_PLAN.md` 6.3 節——(1) 8 個 PFB buffer `N_BUF/N_WGT: 8 → 10`（`26.7 µs`）、`dyn_readout` `11 → 12`（`13.3 µs`）；(2) 新增第 2 路 `axis_dyn_readout_v1`＋`weighted_buffer`（`IN_PORT_QTY = 11`、`ps8_0_axi_periph ≈ 46`）；(3) 8 路 flux `N: 9 → 11`（`8.33 µs` 邊緣 RAM）；(4) 3 路 Tile 1 XY `N: 9 → 10`（`2.08 µs`）；(5) 4 路 Tile 0 XY 升級 `9.58464 GSPS`（`599.04 MHz`）、`N: 9 → 11`（`3.42 µs`）。
- *（原雙 ADC 方案 `bd_1c.tcl` / `qick2_ro_select` 已封存，不列入主線。）*

**1a 完成後的檢查**：`report_cdc` 沒有未處理的項目、`report_clock_interaction` 沒有意外的同步路徑、`WNS ≥ 0`，且 QICK 能載入 `.hwh` 並列出全部 16 個產生器。

**目前結果（2026-12-27）**：前三項已通過（`WNS = 0.000 ns`、繞線錯誤 0），RFDC 時脈與 `f_time` 也已從 `.hwh` 核對。**「列出 16 個產生器」已用 `python/qickv2` 離線確認**（真正的 `.hwh`、假的 PYNQ 環境），還沒在板子上載入。數字見[專案說明](./firmware/projects/qick2_216_1a/README.md)。**1b 初版合成關卡也已通過，尚未繞線**（[1b](./firmware/projects/qick2_216_1b/README.md)）。

---

## 四、記憶體配置

v24 用掉 `1,042 / 1,080` BRAM，1a 實測各單體 BRAM（見 `routed_utilization_hier.rpt`）與 v3.4 處理：

| 模組 | BRAM（1a 實測） | v3.4 處理 |
| :--- | :---: | :--- |
| `axis_signal_gen_v6` ×7（`N=9`） | 336（`48`/路） | 改加大以達 `≥ 2 µs`（Tile 1 `N=10`；Tile 0 `N=10` 或 `11`） |
| `axis_sg_mux8_v1` ×1 | 256 | 1b 換成 `qick2_sg_mux8`，降到 4.5 |
| `axis_weighted_buffer` ×9 | 142.5（`dyn` `18.5`, `pfb` `15.5`/路） | `N_BUF/N_WGT` 加大至 `10/12`（`+12 BRAM`）；1b v3.4 再加第 2 路 `dyn`（`~+22.5 BRAM`） |
| `axis_dyn_readout_v1` | 16（1 路） | 1b v3.4 加到 2 路（`+16 BRAM`） |
| `qick2_flux_predist` ×8（`N=9`） | 16（`2`/路） | 目標 `N=11`（`8.33 µs`），共 `64 BRAM`（`+48 BRAM`） |
| `qick_processor` | 96.5 | 保留（`IN_PORT_QTY` `10 → 11`） |
| `ddr4` | 29.5 | 保留；不需要長時間連續擷取時可移除 |
| `mr_buffer_et` | 8 | **保留**，量測 ADC 原始訊號用 |

以上改動不需要 URAM（保守估算總 BRAM 約 `838.5–894.5 / 1,080`，DSP 約 `~1,933 / 4,272`）。之後若要放長 RB 序列或加深擷取長度，再依 [`12`](./12_uram_analysis_and_md_review.md) 的原則使用。

---

## 五、ADC 直接取樣檢查備註（Phase 0c）

1. **頻率響應與底噪**：DS926 的 −3 dB 典型值是 `6 GHz`，`100 fs` RMS 抖動下的**單樣本（全 Nyquist 頻寬）**SNR 上限在 `5.5 / 6.5 / 7.5 GHz` 分別為 `49.2 / 47.8 / 46.5 dB`（若抖動是白雜訊，`1 µs` 解調積分約可補回 `30 dB`）；近端相位雜訊要量 LMK04828 參考時脈加 tile 內部 PLL 這條路徑（QICK 在 ZCU216 沒有用 LMX2594）。可直接以平常在用的官方韌體或 `v24` 量測。
2. **取樣率切換**：確認 `2.4576`、`2.39616`、`2.33472`、`2.21184`、`2.1504 GSPS` 都能鎖定，且頻率讀值正確（偶數 zone 頻譜反轉、奇數 zone 正向）。
3. **頻段邊緣**：量各取樣率在 zone 邊界兩側的響應，確認 `DESIGN_PLAN.md` 3.2 節的保護帶（兩側各 10%）是否準確。
