# qick2_216_1b：QICK 2.0 主線韌體（Phase 1b，計畫 v3.4）

> **狀態**：Vivado 2023.1 全晶片繞線與時序檢查通過（`2026-12-29`，IP 改名後重繞），已產生 `.bit` / `.hwh`；**尚未上板**。

## 檔案清單

| 檔案 / 資料夾 | 說明 |
| :--- | :--- |
| `qick2_216_1b.bit` | FPGA 燒錄檔（34,437,473 B） |
| `qick2_216_1b.hwh` | 硬體描述檔（2,882,304 B，`qickv2` 自動探索通道、位址與時脈用） |
| `xdc/ios.xdc`、`xdc/timing.xdc` | 腳位、時脈與 CDC 約束（與 `1a` 共用） |
| `bd/` | `bd_v24_base.tcl`、`bd_1a.tcl`、`bd_1b.tcl`、`bd_1b_tile0.tcl` |
| `reports/` | `routed_result.txt`、`routed_timing_summary.rpt`、`routed_critical_paths.rpt`、`routed_clock_interaction.rpt`、`routed_utilization*.rpt`、`routed_cdc*.rpt`、`routed_route_status.rpt`、`routed_drc.rpt` |

## 這個 `.bit` 的功能

以 ZCU216（`XCZU49DR`）+ `v24/mux8_7864_n9_pfb226_weight` 為基底升級：

| 通道 / 模組 | 數量 | 腳位 / Tile | IP | 取樣率 / 記憶體 |
| :--- | :---: | :--- | :--- | :--- |
| **XY 0–3** | 4 | `DAC00..03`（Tile 0） | `axis_signal_gen_v6` | **`9.58464 GSPS`**，envelope **`3.42 µs`** |
| **Readout Mux（ch 4）** | 1 | `DAC10`（Tile 1） | **`axis_sg_mux8_v3`** | **`7.86432 GSPS`**，1–8 tone、每 tone 獨立 gain、邊緣窗最長 `0.13 µs` |
| **XY 5–7** | 3 | `DAC11..13`（Tile 1） | `axis_signal_gen_v6` | `7.86432 GSPS`，envelope **`2.08 µs`** |
| **DC Flux 8–15** | 8 | Tiles 2–3 | **`axis_flux_predist_v1`** | 8-lane、4 極點高解析預失真、邊緣 / 任意波形 **`8.33 µs`** |
| **PFB Readout 1–8** | 8 | `vin22`（ADC Tile 2 blk 2） | `axis_pfb_readout_v4` | `2.4576 GSPS` 單 ADC，波形 / 權重 **`1,024` 點（`26.7 µs`）** |
| **Dynamic Readout 0, 9** | 2 | `vin20` / `vin21` | `axis_dyn_readout_v1` | 波形 / 權重各 **`4,096` 點（`13.3 µs`）** |
| **tProc** | 1 | — | `tProc v2` | `t_clk = 245.76 MHz`（與 flux 同步無 CDC），`c_clk = 215.04 MHz` |

## 繞線與時序摘要（`reports/routed_result.txt`）

`WNS +0.001 ns (0 failing)  WHS +0.007 ns (0 failing)  WPWS 0.000 ns (0 failing)  routing errors 0`

| 時脈 | 頻率 | 用途 | Setup 最差 | Hold 最差 |
| :--- | :---: | :--- | :---: | :---: |
| `RFDAC0_CLK` | `599.04 MHz` | XY 0–3 | **`+0.001 ns`** | `+0.010 ns` |
| `RFDAC1_CLK` | `491.52 MHz` | mux、XY 5–7 | `+0.007 ns` | `+0.007 ns` |
| `RFDAC2_CLK` | `245.76 MHz` | tProc `t_clk`、flux ×8 | `+0.069 ns` | `+0.010 ns` |
| `RFADC2_CLK` | `307.20 MHz` | readout | `+0.038 ns` | `+0.010 ns` |
| `c_clk` | `215.04 MHz` | tProc 核心 | `+0.052 ns` | `+0.018 ns` |
| DDR4 | `mmcm_clkout0` | PL DDR4 | `+0.130 ns` | `+0.011 ns` |
| `clk_pl_0` | — | AXI | `+0.613 ns` | `+0.010 ns` |

**資源用量（繞線後）**：DSP `1,925 (45.1%)`、BRAM `842 (78.0%)`、LUT `170,053 (40.0%)`、FF `291,071 (34.2%)`。

## 使用注意事項

- **IP 名稱已改為 QICK 風格**：`axis_sg_mux8_v3`、`axis_flux_predist_v1`，請搭配上一層 `qickv2/`（`main` `a91d8ed`）。
- **新 mux 不自動縮放 gain**：同時播放的 tone `sum(|gain|) ≤ 1`，超過會直接報錯；命令到輸出固定 `32 clock`（`65 ns`）；`set_mux_edges()` 僅能在無輸出時呼叫。
- **Tile 0 拍差**：`599.04 / 245.76` 不是整數，XY 0–3 相對 flux 與 XY 5–7 最多變動 `1.565 ns`（每 `65.1 ns` 重複）。需要精準對齊時，將起始時間排在 `65.1 ns` 整數倍或改用 XY 5–7。
- **不可使用** `TIME updt` 指令與 `time_update()`；`flat_top` 上升緣與同通道命令間隔至少 `12.21 ns`。
- **上板範例**：見 `../examples/demo_qickv2_usage.py` 與 `../examples/qick2_216_1b_demo.ipynb`。
