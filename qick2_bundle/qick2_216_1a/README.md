# qick2_216_1a：Phase 1a 里程碑韌體（8 路 DC Flux）

> **狀態**：Vivado 2023.1 全晶片繞線與時序檢查通過（`2026-12-27`），已產生 `.bit` / `.hwh`；**尚未上板**。日常建議優先使用主線 [`../qick2_216_1b/`](../qick2_216_1b/README.md)。

## 檔案清單

| 檔案 / 資料夾 | 說明 |
| :--- | :--- |
| `qick2_216_1a.bit` | FPGA 燒錄檔（34,437,473 B） |
| `qick2_216_1a.hwh` | 硬體描述檔（2,805,670 B） |
| `xdc/ios.xdc`、`xdc/timing.xdc` | 腳位、時脈與 CDC 約束 |
| `bd/` | `bd_v24_base.tcl`、`bd_1a.tcl` |
| `reports/` | `routed_result.txt`、`routed_timing_summary.rpt`、`routed_critical_paths.rpt`、`routed_clock_interaction.rpt`、`routed_utilization*.rpt`、`routed_cdc*.rpt`、`routed_route_status.rpt`、`routed_drc.rpt` |

## 這個 `.bit` 的功能

以 `v24/mux8_7864_n9_pfb226_weight` 為底，將 Tiles 2–3 的 8 顆 `axis_sg_int4_v2` 換成自製 8 路 `axis_flux_predist_v1`（4 極點高解析預失真）：

| 通道 / 模組 | 數量 | 備註 |
| :--- | :---: | :--- |
| XY 0–3（Tile 0） | 4 | `7.86432 GSPS`（`clk_dac0 = 491.52 MHz`），`1.04 µs` |
| Readout Mux（ch 4, Tile 1） | 1 | 舊版 `axis_sg_mux8_v1` |
| XY 5–7（Tile 1） | 3 | `7.86432 GSPS`（`clk_dac1 = 491.52 MHz`），`1.04 µs` |
| DC Flux 8–15（Tiles 2–3） | 8 | `axis_flux_predist_v1`（`clk_dac2 = 245.76 MHz`），`2.08 µs` |
| PFB Readout | 8 | `256` 點（`6.7 µs`），`clk_adc2 = 307.20 MHz` |
| Dynamic Readout | 1 | `vin20`，`2,048` 點 |
| tProc | 1 | `t_clk = 245.76 MHz`（與 flux 同步無 CDC），`c_clk = 215.04 MHz` |

## 繞線與時序摘要（`reports/routed_result.txt`）

`WNS 0.000 ns (0 failing)  WHS +0.010 ns (0 failing)  WPWS 0.000 ns (0 failing)  routing errors 0`

| 時脈 | Setup 最差 | 用途 |
| :--- | :---: | :--- |
| `clk_dac1` | `0.000 ns` | mux、XY ×3 |
| `clk_dac0` | `+0.009 ns` | XY ×4 |
| `clk_dac2` | `+0.027 ns` | flux ×8、tProc `t_clk` |
| `clk_core` | `+0.042 ns` | tProc `c_clk` |
| `clk_adc2` | `+0.080 ns` | readout |
| DDR4 | `+0.093 ns` | PL DDR4 控制器 |

**資源用量（繞線後）**：LUT `173,314 (40.8%)`、FF `309,632 (36.4%)`、DSP `1,904 (44.6%)`、BRAM `930 (86.1%)`、估算功耗 `30.6 W`。

## 與 `1b` 的主要差異

- `1b` 已將 mux 升級為 `axis_sg_mux8_v3`（獨立每 tone gain + 邊緣窗）、Tile 0 拉高至 `9.58464 GSPS`（`3.42 µs`）、XY 5–7 加長至 `2.08 µs`、flux 加長至 `8.33 µs`、PFB 擴至 `1,024` 點、`dyn_readout` 擴至 `2` 路各 `4,096` 點。
- 不可使用 `TIME updt` / `time_update()`；`flat_top` 上升緣與同通道命令間隔至少 `12.21 ns`。
