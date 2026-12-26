# qick2_216_1a：v24 換上 8 路 DC flux（Phase 1a）

以 `v24/mux8_7864_n9_pfb226_weight` 的 Block Design 為底，把 8 顆 `axis_sg_int4_v2` 換成 [`qick2_flux_predist`](../../ip/qick2_flux_predist/README.md)。規格見 [`DESIGN_PLAN.md`](../../../DESIGN_PLAN.md) 第 2、5、7 節，改動清單見[文件 10](../../../10_zcu216_16dac_qick2_floorplan.md)。

## 時脈

| 時脈 | 頻率 | 用途 |
| :--- | :--- | :--- |
| `clk_dac0` | 491.52 MHz | XY ×4（Tile 0） |
| `clk_dac1` | 491.52 MHz | mux ×1、XY ×3（Tile 1，1a 起獨立） |
| `clk_dac2` | 245.76 MHz | flux ×8（Tiles 2–3），並驅動 `clk_core` |
| `clk_core/clk_out2` | 430.08 MHz | tProc `t_clk` |
| `clk_core/clk_out1` | 215.04 MHz | tProc `c_clk` |
| `clk_adc2` | 307.20 MHz | readout |

## 建置

需要 Vivado 2023.1。本 repo 要放在 `qick` 原始碼的下一層，因為官方 IP 取自外層的 `firmware/ip`。

```bash
vivado -mode batch -source proj.tcl                    # 建立 ./top，並驗證 Block Design
vivado -mode batch -source synth.tcl -tclargs 3        # 只跑合成，參數是同時執行的工作數
vivado -mode batch -source report.tcl                  # 資源、時脈、CDC、DSP 檢查，輸出到 ./reports
python check_hwh.py <d_1.hwh>                          # RFDC 需要的時脈與實際接上的時脈是否一致
```

| 檔案 | 內容 |
| :--- | :--- |
| `bd_v24_base.tcl` | 從 v24 專案匯出的 Block Design，不要修改 |
| `bd_1a.tcl` | Phase 1a 的全部改動；結尾會檢查有沒有電路留在改過的時脈上 |
| `timing.xdc`、`ios.xdc` | 跨時脈約束與腳位 |

## 合成結果（2026-12-26，Vivado 2023.1）

合成通過，沒有錯誤，也沒有 critical warning。**尚未布局繞線，沒有 `.bit`，也還沒上板。**

| 項目 | 結果 |
| :--- | :--- |
| LUT／FF | 202,729（47.7%）／339,250（39.9%） |
| DSP | 1,920（44.9%），其中 flux 472 |
| BRAM | 935（86.6%） |
| RFDC 時脈 | 5 個啟用的 tile，需要的頻率與實際接上的都一致 |
| 不同時脈之間 | 沒有意外的同步路徑 |
| Setup 估計（布局前） | 所有時脈都是正值；最小是 `clk_dac1` 的 `+0.304 ns`、`t_clk` 為 `+0.825 ns`、flux 的 `clk_dac2` 為 `+1.905 ns` |
| flux 的 DSP pipeline 警告 | 0 |
| 沒有時脈的暫存器 | 沒有意外的項目：265 個在 DDR4 校正的除錯電路（`dbg_hub` 要到實作階段才展開），8 個是 PS 未使用的 EMIO 時脈輸出 |

Setup 數字是布局前的估計，**不代表繞線後會收斂**。

`report_cdc` 的 critical 項目，除下列兩類外都在 v24 原有的 IP 內：

- flux 每路 2 個 `CDC-1`（`CTRL[1]`、`CTRL[2]`），屬於設計內的行為，見該 IP 的說明。
- `rst_dac2` 有 2 個 `CDC-11`：同一個 reset 分別進入 RFDC Tile 2 與 Tile 3 各自的同步器，彼此不需要對齊。
